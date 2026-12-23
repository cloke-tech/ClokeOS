// ucstela.c – Ausführung von Stelas übersetzten arm64-Basisblöcken hinter der Unicorn-Schnittstelle von a64run.
//
// Stela übersetzt je Basisblock nach x86_64 (RDI = Gastzustand, Ausgang an den Verteiler mit nächstem pc und Art). Hier liegen
// der Übersetzungsspeicher, die Verkettung der Blöcke untereinander, die Verteilerschleife, die Fehlerbehandlung bei Speicherzugriffen und die wenigen Befehle, die Stela im
// Benutzermodus ablehnt (exklusive Lade-/Speicherbefehle, dsb/wfe/clrex, dc/ic, einige mrs) oder als Ausgang meldet (svc, brk, mrs tpidrro).
// Alle Aufrufe laufen unter a64runs globaler Sperre: Übersetzungsspeicher und Tabelle brauchen keine eigene.
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include "ucstela.h"

typedef struct { uint32_t code_len, source_bytes; uint64_t error_at; char message[160]; } Res;
static char last_error[160];
struct State_;
int stela_numeric(void *state, uint32_t word);
int stela_translate(const uint8_t *src, size_t len, uint64_t pc, uint8_t *out, size_t cap, uint32_t *map, Res *res);

// Aufbau von stela_compiler::GuestState (928 Byte, ABI x86_64-sysv-guest-state-v15)
typedef struct {
	uint64_t x[31], sp;
	uint32_t nzcv, exclusive_bytes;
	uint8_t v[32][16];
	uint32_t fpcr, fpsr;
	uint8_t rest[24];
	uint64_t unreachable;
	uint8_t rest2[88];
	uint64_t exit_rsp;
	uint8_t rest3[16];
} State;
_Static_assert(sizeof(State) == 928 && __builtin_offsetof(State, fpcr) == 776 && __builtin_offsetof(State, unreachable) == 808 && __builtin_offsetof(State, exit_rsp) == 904, "GuestState");

typedef struct { uint64_t next, kind; } Exit;
Exit stela_enter(State *s, const void *code);
__asm__(".globl _stela_enter\n_stela_enter:\n movq %rsp, 904(%rdi)\n jmpq *%rsi\n");

struct uc_struct {
	State s;
	uint64_t pc, tpidrro, tpidr;
	uint64_t excl_addr, excl_val[2]; int excl_size;
	volatile int stop;
	void (*intr)(uc_engine *, uint32_t, void *);
	void (*block)(uc_engine *, uint64_t, uint32_t, void *);
	bool (*fault)(uc_engine *, uc_mem_type, uint64_t, int, int64_t, void *);
};

// --- Gastspeicher: ein reserviertes Fenster, darin MAP_FIXED; außerhalb nur, wenn die Adresse frei ist ---
#define WIN_LO 0x200000000ULL
#define WIN_HI 0x1000000000ULL           // bis 64 GiB: mmap vergibt Adressen nie erneut, die Commpage liegt darin
#define WIN_MIN 0x800000000ULL           // unter Rosetta ist darüber belegt
#define CACHE_BYTES (192u << 20)
#define JC_BITS 16
#define HEAD_BYTES (0x4000u + (16u << JC_BITS))   // Halt-Merker (eigene Seite) und Sprungtabelle vor dem Code
static uint8_t *cache; static size_t used = HEAD_BYTES;
volatile int *stela_stop;                // *stela_stop != 0: verkettete Blöcke kehren vor dem nächsten Block zum Verteiler zurück
static uint64_t win_hi;
static int in_window(uint64_t a, uint64_t n) { return a >= WIN_LO && a + n <= win_hi; }
// Die arm64-Commpage liegt fest bei 0xFFFFFC000. Ist die Adresse im Host belegt (Rosetta auf einem arm64-Mac: dort liegt die echte), steht die
// Gast-Commpage woanders; Zugriffe aus übersetztem Code korrigiert der Fehler-Handler (Adressregister ist ein Zwischenregister).
#define CP_LO 0xFFFFF0000ULL   // hier liegen beide Commpage-Seiten (0xFFFFF4000 nur lesbar, 0xFFFFFC000)
#define CP_LEN 0x10000ULL
static uint8_t *commalias;
static uint64_t host(uint64_t a) { return commalias && a - CP_LO < CP_LEN ? (uint64_t)commalias + (a - CP_LO) : a; }
__attribute__((constructor)) static void reserve_window(void) {
	cache = mmap(0, CACHE_BYTES, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (cache == MAP_FAILED) { perror("a64run: mmap RWX"); _exit(3); }
	stela_stop = (volatile int *)cache;
	for (uint64_t hi = WIN_HI; hi >= WIN_MIN; hi -= WIN_HI - WIN_MIN) {
		void *p = mmap((void *)WIN_LO, hi - WIN_LO, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
		if (p == (void *)WIN_LO) { win_hi = hi; return; }
		if (p != MAP_FAILED) munmap(p, hi - WIN_LO);
	}
	fprintf(stderr, "a64run: Gastfenster %#llx nicht frei\n", WIN_LO); _exit(3);
}
void *stela_guest_map(uint64_t addr, uint64_t size) {
	int in = in_window(addr, size);
	void *p = mmap((void *)addr, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | (in ? MAP_FIXED : 0), -1, 0);
	if (p == MAP_FAILED) return 0;
	if (p != (void *)addr) {
		munmap(p, size);
		if (addr - CP_LO >= CP_LEN || size > CP_LEN) return 0;
		if (!commalias) { void *q = mmap(0, CP_LEN, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0); if (q == MAP_FAILED) return 0; commalias = q; }
		return commalias + (addr - CP_LO);
	}
	return p;
}

// --- Übersetzungsspeicher ---
// Aufbau: Halt-Merker, Sprungtabelle (jc), dann je Block: Vorspann, Stelas Code, Ausstieg, Ersatzwege der dynamischen Ausgänge, Befehlstabelle.
// Der Vorspann ist das Ziel aller Verkettungen: rsp wie nach stela_enter, bei gesetztem Halt-Merker zum Ausstieg (gibt den eigenen pc an den
// Verteiler zurück). Wird ein Block verworfen, macht ein Sprung am Anfang des Vorspanns alle Wege zu ihm zum Ausstieg.
// Ein Ausgang beginnt mit 9 Byte NOP; dorthin kommt der Sprung: bei festem Ziel zum Vorspann des Zielblocks (sobald es ihn gibt), sonst zum
// Ersatzweg, der das Ziel in jc sucht. An den Ausgängen steht der ganze Gastzustand im Speicher, rax/rcx/rdx sind frei.
#define SLOTS (1u << 19)
#define MAXINS 256
#define PRE 20      // Länge des Vorspanns
typedef struct { uint64_t pc; const uint8_t *code; uint32_t len, nins; const uint32_t *map; uint32_t next; } Block;
static Block tab[SLOTS]; static unsigned ntab;
static uint32_t order[SLOTS]; static unsigned norder;   // Blöcke (Index in tab) nach Codeadresse, für den Fehler-Handler
typedef struct { uint64_t pc; const uint8_t *entry; } Jump;
#define JC ((Jump *)(cache + 0x4000))
#define JCI(pc) (((pc) >> 2) & ((1u << JC_BITS) - 1))
// Ausgänge mit festem Ziel, je Ziel eine Liste (offene Streuung). Sie bleiben auch verbunden darin: wird das Ziel verworfen und neu übersetzt,
// zeigen sie danach wieder direkt hin.
#define LINKS (1u << 20)
static struct { uint8_t *site; uint32_t next; } links[LINKS]; static unsigned nlinks;
static struct { uint64_t pc; uint32_t head; } want[LINKS];
// 16-KiB-Gastseiten mit übersetztem Code (offene Streuung, nr 0 = leer), je Seite die Liste ihrer Blöcke. Ein Block bleibt in seiner Seite.
#define PAGES (SLOTS / 4)
static struct { uint64_t nr; uint32_t head; } pages[PAGES]; static unsigned npages;  // head = Index in tab + 1
static unsigned long nblocks, nflush, ndrop, nemu, ndisp;
#define DEAD 1ULL   // verworfener Eintrag: ungerade, passt zu keinem pc, hält aber die Streukette zusammen
static void put32(uint8_t *at, int64_t v) { int32_t d = (int32_t)v; memcpy(at, &d, 4); }
static void jump(uint8_t *at, const uint8_t *to) { at[0] = 0xe9; put32(at + 1, to - (at + 5)); }
static unsigned page_find(uint64_t a) {
	a >>= 14; unsigned i = (unsigned)(a * 0x9E3779B1u) % PAGES;
	while (pages[i].nr && pages[i].nr != a) i = (i + 1) % PAGES;
	return i;
}
static unsigned want_find(uint64_t pc) {
	unsigned i = (unsigned)((pc >> 2) * 0x9E3779B1u) % LINKS;
	while (want[i].head && want[i].pc != pc) i = (i + 1) % LINKS;
	return i;
}
static void flush(void) {
	memset(tab, 0, sizeof tab); memset(pages, 0, sizeof pages); memset(want, 0, sizeof want); memset(JC, 0, sizeof(Jump) << JC_BITS);
	ntab = npages = norder = nlinks = 0; used = HEAD_BYTES; nflush++;
}
static void drop_page(unsigned i) {
	for (uint32_t k = pages[i].head; k; k = tab[k - 1].next) {
		Block *b = &tab[k - 1]; b->pc = DEAD; ndrop++;
		jump((uint8_t *)b->code - PRE, b->code + b->len);
	}
	if (pages[i].nr) pages[i].head = 0;
}
// Code in [a, a+n) wurde geändert oder entfernt: die Übersetzungen dieser Seiten verwerfen (der Speicher wird erst beim vollen Leeren frei)
static void flush_range(uint64_t a, uint64_t n) {
	if (!npages || !n) return;
	uint64_t lo = a >> 14, hi = (a + n - 1) >> 14;
	if (hi - lo > 64) { for (unsigned i = 0; i < PAGES; i++) if (pages[i].head && pages[i].nr >= lo && pages[i].nr <= hi) drop_page(i); return; }
	for (; lo <= hi; lo++) drop_page(page_find(lo << 14));
}
static Block *slot(uint64_t pc) {
	for (unsigned i = (unsigned)((pc >> 2) * 0x9E3779B1u) % SLOTS;; i = (i + 1) % SLOTS) if (!tab[i].code || tab[i].pc == pc) return &tab[i];
}
static const Block *block_at(uint64_t rip) {
	unsigned lo = 0, hi = norder;
	while (lo < hi) { unsigned m = (lo + hi) / 2; if ((uint64_t)tab[order[m]].code <= rip) lo = m + 1; else hi = m; }
	if (!lo) return 0;
	const Block *b = &tab[order[lo - 1]]; return rip < (uint64_t)b->code + b->len ? b : 0;
}
// Ausgänge im Code suchen (Form siehe stela-compiler, x86_64/chain.rs): 9 Byte NOP, [movabs rax, Ziel], mov edx, Art, mov rsp, [rdi+904], ret
static void connect(uint8_t *code, uint32_t len) {
	static const uint8_t room[9] = {0x0f, 0x1f, 0x44, 0, 0, 0x0f, 0x1f, 0x40, 0}, ret[8] = {0x48, 0x8b, 0xa7, 0x88, 0x03, 0, 0, 0xc3};
	for (uint32_t i = 0; i + 9 + 5 + 8 <= len; i++) {
		uint8_t *q = code + i; if (q[0] != 0x0f || memcmp(q, room, 9)) continue;
		int fixed = q[9] == 0x48 && q[10] == 0xb8; const uint8_t *e = q + 9 + (fixed ? 10 : 0);
		uint32_t kind; if (e + 13 > code + len || e[0] != 0xba || memcmp(e + 5, ret, 8)) continue;
		memcpy(&kind, e + 1, 4); if (kind > 4) continue;   // Fallthrough, Direct, Indirect, Call, Return
		if (fixed) {
			uint64_t t; memcpy(&t, q + 11, 8); if (t & 3) continue;
			unsigned w = want_find(t); want[w].pc = t; links[nlinks].site = q; links[nlinks].next = want[w].head; want[w].head = ++nlinks;
			Block *b = slot(t); if (b->code) jump(q, b->code - PRE);
		} else {
			uint8_t *o = cache + used; jump(q, o);
			static const uint8_t look[] = {0x89, 0xc1, 0x81, 0xe1, 0, 0, 0, 0, 0x48, 0x8d, 0x15, 0, 0, 0, 0,   // mov ecx, eax; and ecx, Maske; lea rdx, [jc]
				0x48, 0x39, 0x04, 0x8a, 0x75, 0x04, 0xff, 0x64, 0x8a, 0x08};                                  // cmp [rdx+rcx*4], rax; jne +4; jmp [rdx+rcx*4+8]
			memcpy(o, look, sizeof look); put32(o + 4, ((1u << JC_BITS) - 1) << 2); put32(o + 11, (uint8_t *)JC - (o + 15));
			jump(o + sizeof look, q + 9); used += sizeof look + 5;
		}
	}
}
// Übersetzt den Block bei pc. Lehnt Stela schon den ersten Befehl ab, entsteht ein Block, der ihn nur an emulate() meldet (Art 15): so wird die
// Übersetzung nicht bei jeder Ausführung neu versucht, und andere Blöcke können sich mit ihm verbinden.
static Block *translate(uint64_t pc) {
	if (used + (8u << 20) > CACHE_BYTES || ntab > SLOTS / 2 || npages > PAGES / 2 || nlinks > LINKS / 2) flush();
	size_t len = 0x4000 - (pc & 0x3fff); if (len > MAXINS * 4) len = MAXINS * 4;  // nicht über die Gastseite hinaus lesen
	uint32_t map[MAXINS]; Res r;
	static const uint8_t leave[23] = {0x48, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0xba, 0, 0, 0, 0, 0x48, 0x8b, 0xa7, 0x88, 0x03, 0, 0, 0xc3};   // movabs rax, pc; mov edx, 0; mov rsp, [rdi+904]; ret
	for (;;) {
		int rc = stela_translate((const uint8_t *)pc, len, pc, cache + used + PRE, CACHE_BYTES - used - PRE, map, &r);
		if (rc == 0) break;
		if (rc == 2) { flush(); continue; }
		if (r.error_at <= pc || r.error_at >= pc + len) {
			memcpy(last_error, r.message, sizeof last_error);
			uint8_t *c = cache + used + PRE; memcpy(c, leave, sizeof leave); memcpy(c + 2, &pc, 8); c[11] = 15;
			r.code_len = sizeof leave; r.source_bytes = 4; map[0] = 0; break;
		}
		len = r.error_at - pc;  // den Teil davor übersetzen; der Block endet an der Eingabegrenze
	}
	uint32_t n = r.source_bytes / 4;
	uint8_t *h = cache + used, *code = h + PRE, *x = code + r.code_len;
	static const uint8_t pre[PRE] = {0x48, 0x8b, 0xa7, 0x88, 0x03, 0, 0, 0x83, 0x3d, 0, 0, 0, 0, 0, 0x0f, 0x85};   // mov rsp, [rdi+904]; cmp dword [Halt], 0; jne Ausstieg
	memcpy(h, pre, PRE); put32(h + 9, cache - (h + 14)); put32(h + 16, x - code);
	memcpy(x, leave, sizeof leave); memcpy(x + 2, &pc, 8);
	used += PRE + r.code_len + sizeof leave;
	Block *b = slot(pc); unsigned pg = page_find(pc);
	if (!pages[pg].nr) { pages[pg].nr = pc >> 14; npages++; }
	*b = (Block){pc, code, r.code_len, n, 0, pages[pg].head}; pages[pg].head = (uint32_t)(b - tab) + 1; order[norder++] = (uint32_t)(b - tab); ntab++; nblocks++;
	connect(code, r.code_len);
	used = (used + 3) & ~(size_t)3; b->map = memcpy(cache + used, map, n * 4); used = (used + n * 4 + 15) & ~(size_t)15;
	unsigned w = want_find(pc);
	for (uint32_t k = want[w].head; k; k = links[k - 1].next) jump(links[k - 1].site, h);
	return b;
}

// --- Speicherzugriffsfehler: im übersetzten Code -> zurück zum Verteiler; in uc_mem_read/write -> Fehlerwert ---
static __thread sigjmp_buf run_jmp, copy_jmp;
static __thread volatile int in_run, in_copy;
static __thread uint64_t fault_va, fault_pc;
static void on_segv(int sig, siginfo_t *si, void *ctx) {
	uint64_t rip = ((ucontext_t *)ctx)->uc_mcontext->__ss.__rip;
	uint64_t fa = (uint64_t)si->si_addr;
	if (commalias && fa - CP_LO < CP_LEN) {  // nur Host-Test unter Rosetta: das Register mit der Commpage-Adresse umbiegen und wiederholen
		uint64_t *r = (uint64_t *)&((ucontext_t *)ctx)->uc_mcontext->__ss; int hit = 0;  // rax..r15
		for (int i = 0; i < 16; i++) if (i != 7 && r[i] - CP_LO < CP_LEN && fa - r[i] < 0x1000) { r[i] = host(r[i]); hit = 1; }
		if (hit) return;
	}
	if (in_copy) siglongjmp(copy_jmp, 1);
	const Block *cur = in_run ? block_at(rip) : 0;
	if (cur) {
		uint32_t off = (uint32_t)(rip - (uint64_t)cur->code), i = 0;
		while (i + 1 < cur->nins && cur->map[i + 1] <= off) i++;
		fault_pc = cur->pc + 4 * i; fault_va = (uint64_t)si->si_addr; siglongjmp(run_jmp, 1);
	}
	if (in_run) { fault_pc = 0; fault_va = (uint64_t)si->si_addr; siglongjmp(run_jmp, 1); }  // Zugriff aus emulate(): u->pc stimmt
	signal(sig, SIG_DFL);  // Fehler in a64run selbst: normal abstürzen
}
static int copy(void *d, const void *s, size_t n) {
	if (!n) return 0;
	if (sigsetjmp(copy_jmp, 0)) { in_copy = 0; return -1; }
	in_copy = 1; memcpy(d, s, n); in_copy = 0; return 0;
}

uc_err uc_open(int arch, int mode, uc_engine **out) {
	(void)arch; (void)mode;
	static int once;
	if (!once) {
		once = 1; struct sigaction sa; memset(&sa, 0, sizeof sa);
		sa.sa_sigaction = on_segv; sa.sa_flags = SA_SIGINFO | SA_NODEFER;
		sigaction(SIGSEGV, &sa, 0); sigaction(SIGBUS, &sa, 0);
	}
	uc_engine *u = calloc(1, sizeof *u); u->s.unreachable = 1ULL << 62; *out = u; return UC_ERR_OK;
}
uc_err uc_close(uc_engine *u) { free(u); return UC_ERR_OK; }
static void *regp(uc_engine *u, int reg, size_t *n) {
	*n = 8;
	if (reg >= UC_ARM64_REG_Q0) { *n = 16; return u->s.v[reg - UC_ARM64_REG_Q0]; }
	if (reg <= 30) return &u->s.x[reg];
	if (reg == UC_ARM64_REG_SP) return &u->s.sp;
	if (reg == UC_ARM64_REG_PC) return &u->pc;
	if (reg == UC_ARM64_REG_TPIDRRO_EL0) return &u->tpidrro;
	return 0;
}
uc_err uc_reg_read(uc_engine *u, int reg, void *v) {
	if (reg == UC_ARM64_REG_NZCV) { *(uint64_t *)v = u->s.nzcv; return UC_ERR_OK; }
	size_t n; void *p = regp(u, reg, &n); if (p) memcpy(v, p, n); else *(uint64_t *)v = 0; return UC_ERR_OK;
}
uc_err uc_reg_write(uc_engine *u, int reg, const void *v) {
	if (reg == UC_ARM64_REG_NZCV) { u->s.nzcv = (uint32_t)*(const uint64_t *)v & 0xf0000000u; return UC_ERR_OK; }
	size_t n; void *p = regp(u, reg, &n); if (p) memcpy(p, v, n); return UC_ERR_OK;
}
uc_err uc_mem_read(uc_engine *u, uint64_t a, void *b, size_t n) { (void)u; return copy(b, (void *)host(a), n) ? UC_ERR_READ_UNMAPPED : UC_ERR_OK; }
uc_err uc_mem_write(uc_engine *u, uint64_t a, const void *b, size_t n) { (void)u; flush_range(a, n); return copy((void *)host(a), b, n) ? UC_ERR_WRITE_UNMAPPED : UC_ERR_OK; }
uc_err uc_mem_map_ptr(uc_engine *u, uint64_t a, uint64_t n, uint32_t perms, void *p) { (void)u; (void)n; (void)perms; return (uint64_t)p == a || (commalias && (uint8_t *)p == commalias + (a - CP_LO)) ? UC_ERR_OK : UC_ERR_NOMEM; }
uc_err uc_mem_unmap(uc_engine *u, uint64_t a, uint64_t n) {
	(void)u; flush_range(a, n);
	if (in_window(a, n)) mmap((void *)a, n, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0); else munmap((void *)a, n);
	return UC_ERR_OK;
}
uc_err uc_hook_add(uc_engine *u, uc_hook *h, int type, void *cb, void *user, uint64_t begin, uint64_t end, ...) {
	(void)h; (void)user; (void)begin; (void)end;
	if (type == UC_HOOK_INTR) u->intr = cb; else if (type == UC_HOOK_BLOCK) u->block = cb; else if (type == UC_HOOK_MEM_UNMAPPED) u->fault = cb;
	return UC_ERR_OK;
}
uc_err uc_emu_stop(uc_engine *u) { u->stop = 1; return UC_ERR_OK; }
const char *uc_strerror(uc_err e) {
	static const char *s[] = {"OK", "kein Speicher", "Lesen nicht abgebildet", "Schreiben nicht abgebildet", "Sprung ins Leere", "Leseschutz", "Schreibschutz", "Ausführschutz", "unbekannter Befehl", "Ausnahme"};
	return e >= 0 && e < 10 ? s[e] : "?";
}

// --- Befehle, die der Verteiler selbst ausführt. Rückgabe: 0 = weiter, 1 = Ausnahmehaken gerufen, -1 = unbekannt ---
static uint64_t rd(uc_engine *u, int r) { return r == 31 ? 0 : u->s.x[r]; }
static void wr(uc_engine *u, int r, uint64_t v) { if (r != 31) u->s.x[r] = v; }
static uint64_t ns(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000ULL + t.tv_nsec; }
static uint64_t load(uint64_t a, int size) { a = host(a); switch (size) { case 0: return *(volatile uint8_t *)a; case 1: return *(volatile uint16_t *)a; case 2: return *(volatile uint32_t *)a; default: return *(volatile uint64_t *)a; } }
static int cas(uint64_t a, int size, uint64_t old, uint64_t nw) {
	switch (size) {
	case 0: return __sync_bool_compare_and_swap((uint8_t *)a, (uint8_t)old, (uint8_t)nw);
	case 1: return __sync_bool_compare_and_swap((uint16_t *)a, (uint16_t)old, (uint16_t)nw);
	case 2: return __sync_bool_compare_and_swap((uint32_t *)a, (uint32_t)old, (uint32_t)nw);
	default: return __sync_bool_compare_and_swap((uint64_t *)a, old, nw);
	}
}
// Exklusive (LDXR/STXR, auch Paare) und geordnete (LDAR/STLR) Zugriffe
static int exclusive(uc_engine *u, uint32_t w) {
	int size = w >> 30, o2 = (w >> 23) & 1, L = (w >> 22) & 1, pair = (w >> 21) & 1, rs = (w >> 16) & 31, rt2 = (w >> 10) & 31, rn = (w >> 5) & 31, rt = w & 31;
	uint64_t a = rn == 31 ? u->s.sp : u->s.x[rn];
	if (o2) { if (pair) return -1; if (L) wr(u, rt, load(a, size)); else { uint64_t v = rd(u, rt); __sync_synchronize(); memcpy((void *)a, &v, 1u << size); __sync_synchronize(); } return 0; }
	if (pair && size < 2) return -1;
	int el = 1 << size, total = pair ? 2 * el : el;
	if (L) {
		u->excl_addr = a; u->excl_size = total;
		if (pair && size == 3) { u->excl_val[0] = load(a, 3); u->excl_val[1] = load(a + 8, 3); wr(u, rt, u->excl_val[0]); wr(u, rt2, u->excl_val[1]); }
		else { uint64_t v = load(a, pair ? 3 : size); u->excl_val[0] = v; if (pair) { wr(u, rt, (uint32_t)v); wr(u, rt2, v >> 32); } else wr(u, rt, v); }
		return 0;
	}
	int ok = 0;
	if (u->excl_size == total && u->excl_addr == a) {
		if (pair && size == 3) {
			unsigned __int128 old = ((unsigned __int128)u->excl_val[1] << 64) | u->excl_val[0], nw = ((unsigned __int128)rd(u, rt2) << 64) | rd(u, rt);
			ok = __sync_bool_compare_and_swap((unsigned __int128 *)a, old, nw);
		} else ok = cas(a, pair ? 3 : size, u->excl_val[0], pair ? (uint32_t)rd(u, rt) | (rd(u, rt2) << 32) : rd(u, rt));
	}
	u->excl_size = 0; wr(u, rs, !ok); return 0;
}
static int emulate(uc_engine *u) {
	uint64_t pc = u->pc; uint32_t w; if (copy(&w, (void *)pc, 4)) { fault_va = pc; return -2; }
	int rt = w & 31; nemu++;
	if ((w & 0xffe0001f) == 0xd4000001) { u->pc = pc + 4; u->intr(u, 2, 0); return 1; }   // svc: pc steht schon dahinter
	if ((w & 0xffe0001f) == 0xd4200000) { u->intr(u, 7, 0); return 1; }                  // brk
	if ((w & 0x3f000000) == 0x08000000) { if (exclusive(u, w)) return -1; }
	else if ((w & 0xfffff01f) == 0xd503201f) {}                                         // Hinweise: nop, yield, wfe, BTI, PAC im Hint-Raum
	else if ((w & 0xfffff01f) == 0xd503301f) { if (((w >> 5) & 7) == 2) u->excl_size = 0; else __sync_synchronize(); }  // clrex, dsb, dmb, isb
	else if ((w & 0xffffffe0) == 0xd53bd060) wr(u, rt, u->tpidrro);
	else if ((w & 0xffffffe0) == 0xd53bd040) wr(u, rt, u->tpidr);
	else if ((w & 0xffffffe0) == 0xd51bd040) u->tpidr = rd(u, rt);
	else if ((w & 0xffffffe0) == 0xd53be040 || (w & 0xffffffe0) == 0xd53be020) wr(u, rt, ns());   // cntvct/cntpct in Nanosekunden
	else if ((w & 0xffffffe0) == 0xd53be000) wr(u, rt, 1000000000);                                // cntfrq
	else if ((w & 0xffffffe0) == 0xd53b00e0) wr(u, rt, 4);                                         // dczid: 64 Byte
	else if ((w & 0xffffffe0) == 0xd53b0020) wr(u, rt, 0x8444c004);                                // ctr
	else if ((w & 0xffffffe0) == 0xd50b7420) { uint64_t a = rd(u, rt) & ~63ULL; memset((void *)a, 0, 64); }  // dc zva
	else if ((w & 0xffffffe0) == 0xd50b7520) flush_range(rd(u, rt) & ~63ULL, 64);                  // ic ivau: nachgeladener/erzeugter Code
	else if ((w & 0xffffffe0) == 0xd50b7b20 || (w & 0xffffffe0) == 0xd50b7e20 || (w & 0xffffffe0) == 0xd50b7a20) {}  // dc cvau/civac/cvac
	else if ((w & 0xfffffbff) == 0xd65f0bff) { u->pc = u->s.x[30]; return 0; }                     // retaa/retab: ohne PAC
	// Zeigersignaturen (PD 26.5: dyld signiert auch in arm64-Programmen): der Gast hat keine Schlüssel, Zeiger bleiben unverändert
	else if ((w & 0xffff0000) == 0xdac10000 && ((w >> 10) & 63) < 18) {}                           // pac*/aut*/xpac*
	else if ((w & 0xffe0fc00) == 0x9ac03000) wr(u, rt, 0);                                         // pacga
	else if ((w & 0xfedff800) == 0xd61f0800) {                                                     // braa/brab/blraa/blrab (auch ...z)
		uint64_t t = rd(u, (w >> 5) & 31); if (w & 0x00200000) u->s.x[30] = pc + 4; u->pc = t; return 0; }
	else { int f = stela_numeric(&u->s, w);                                                // Gleitkomma/NEON, das der Block an die Laufzeit meldet
		if (f == 1) { u->intr(u, 1, 0); return 1; }                                        // eingeschaltete FPCR-Ausnahme: SIGILL wie macOS auf arm64
		if (f) { nemu--; return -1; } }
	u->pc = pc + 4; return 0;
}

uc_err uc_emu_start(uc_engine *u, uint64_t begin, uint64_t until, uint64_t timeout, size_t count) {
	(void)until; (void)timeout; (void)count;
	u->pc = begin; u->stop = 0;
	if (sigsetjmp(run_jmp, 0)) {
		in_run = 0; if (fault_pc) u->pc = fault_pc;
		if (u->fault) u->fault(u, 0, fault_va, 0, 0, 0);
		return UC_ERR_READ_UNMAPPED;
	}
	in_run = 1; uc_err e = UC_ERR_OK;
	while (!u->stop) {
		if (u->block) u->block(u, u->pc, 4, 0);
		if (u->stop) break;
		Jump *j = &JC[JCI(u->pc)]; const uint8_t *entry = j->pc == u->pc ? j->entry : 0;
		Block *b = 0;
		if (!entry || entry[0] == 0xe9) { b = slot(u->pc); entry = 0; }   // 0xe9: verworfen
		if (b && !b->code) {
			uint32_t w; if ((u->pc & 3) || copy(&w, (void *)u->pc, 4)) { fault_va = u->pc; if (u->fault) u->fault(u, 0, fault_va, 4, 0, 0); e = UC_ERR_FETCH_UNMAPPED; break; }
			b = translate(u->pc);
		}
		if (b) { *j = (Jump){u->pc, b->code - PRE}; entry = j->entry; }
		if (entry) {
			ndisp++;
			Exit x = stela_enter(&u->s, entry);
			if (x.kind <= 4) { u->pc = x.next; continue; }  // Fallthrough, Direct, Indirect, Call, Return
			u->pc = x.next;                                 // sonst: Adresse des noch nicht ausgeführten Befehls
			// Gleitkomma-Ausgang (häufig in Rechenschleifen): das Wort liegt in der eben übersetzten Seite, direkt rechnen
			if (x.kind == 9 && !stela_numeric(&u->s, *(const uint32_t *)x.next)) { u->pc += 4; nemu++; continue; }
		}
		int r = emulate(u);
		if (r == -2) { if (u->fault) u->fault(u, 0, fault_va, 4, 0, 0); e = UC_ERR_FETCH_UNMAPPED; break; }
		if (r < 0) { uint32_t w = 0; copy(&w, (void *)u->pc, 4); fprintf(stderr, "a64run: Befehl %08x bei %#llx wird nicht ausgeführt (%s)\n", w, (unsigned long long)u->pc, last_error); e = UC_ERR_INSN_INVALID; break; }
	}
	in_run = 0; return e;
}

__attribute__((destructor)) static void stats(void) {
	if (getenv("A64_STATS")) fprintf(stderr, "a64run/stela: %lu Blöcke übersetzt (%zu KiB), %lu Verteilerläufe, %lu Befehle im Verteiler, %lu Blöcke verworfen, %lu mal alles\n", nblocks, used >> 10, ndisp, nemu, ndrop, nflush);
}
