// tux – Linux-Programme (ELF, gleiche Architektur) auf ClokeOS (Darwin/XNU) ausführen.
//
// Ablauf: tux lädt die ELF-Datei (und bei dynamischen Programmen den Lader, z. B. musls
// ld-musl-*.so.1) in den eigenen Adressraum, baut Stapel und Hilfsvektor wie ein Linux-Kernel und
// springt hinein. Jeder Systemaufruf-Befehl des Programms wird beim Laden durch einen Haltepunkt
// ersetzt (binäres Umschreiben, Wege dafür siehe README); der Signal-Handler übersetzt den Aufruf
// in einen Darwin-Aufruf (sys.c) und setzt das Programm hinter dem Befehl fort.
#include "tux.h"
#include <sys/resource.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <dlfcn.h>
#include "x86dec.h"

size_t tux_page;
char tux_root[PATH_MAX] = "/TUX";
char tux_cwd[PATH_MAX] = "/";
char tux_exe[PATH_MAX];
char tux_self[PATH_MAX];
int tux_trace;
int tux_trace_nr_on;
uint8_t tux_trace_nr[512];   // TUX_TRACE_NR=46,47,...: nur diese Aufrufe protokollieren
int tux_fork_child;
uint64_t tux_stack_lo;   // unteres Ende des Hauptstapels (mremap in sys.c)

#define AT_NULL 0
#define AT_PHDR 3
#define AT_PHENT 4
#define AT_PHNUM 5
#define AT_PAGESZ 6
#define AT_BASE 7
#define AT_FLAGS 8
#define AT_ENTRY 9
#define AT_UID 11
#define AT_EUID 12
#define AT_GID 13
#define AT_EGID 14
#define AT_PLATFORM 15
#define AT_HWCAP 16
#define AT_CLKTCK 17
#define AT_SECURE 23
#define AT_RANDOM 25
#define AT_HWCAP2 26
#define AT_EXECFN 31

typedef struct {
	unsigned char ident[16];
	uint16_t type, machine;
	uint32_t version;
	uint64_t entry, phoff, shoff;
	uint32_t flags;
	uint16_t ehsize, phentsize, phnum, shentsize, shnum, shstrndx;
} Ehdr;
typedef struct {
	uint32_t type, flags;
	uint64_t offset, vaddr, paddr, filesz, memsz, align;
} Phdr;
#define PT_LOAD 1
#define PT_INTERP 3
#define PT_PHDR 6
#define PT_GNU_STACK 0x6474e551
#ifdef TUX_ARM64
#define TUX_THREAD_STACK (8UL << 20)
#else
#define TUX_THREAD_STACK (2UL << 20)
#endif

typedef struct {
	uint64_t entry, phdr, phnum, phent, base;
	char interp[PATH_MAX];
} elfinfo;

static void die(const char *fmt, ...) __attribute__((noreturn, format(printf, 1, 2)));
#include <stdarg.h>
static void die(const char *fmt, ...)
{
	va_list ap;
	fprintf(stderr, "tux: ");
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
	_exit(127);
}

// ---------------------------------------------------------------------------------------------
// Thread-Zeiger (TLS). Der Kern von PureDarwin setzt TPIDR_EL0 bei jedem Taskwechsel auf 0, ein
// Linux-Programm kann ihn also nicht behalten; stattdessen liegt der Wert in einem Darwin-TSD-Platz
// (pthread_setspecific), den man mit zwei Befehlen über TPIDRRO_EL0 lesen kann.
static pthread_key_t tp_key;

extern void tux_ldt_init(void);
void tux_set_tp(uint64_t tp) { pthread_setspecific(tp_key, (void *)tp); }
uint64_t tux_get_tp(void) { return (uint64_t)pthread_getspecific(tp_key); }

void *tux_mmap(void *want, size_t len, int prot, int flags)
{
#ifdef TUX_X86_64
	static uintptr_t cur = 0x10000000UL;
	if (!want && !(flags & MAP_FIXED)) {
		for (int i = 0; i < 64 && cur + len < 0xf0000000UL; i++) {
			void *p = mmap((void *)cur, len, prot, flags, -1, 0);
			if (p == MAP_FAILED) return p;
			if ((uintptr_t)p >= 0x10000000UL && (uintptr_t)p + len <= 0xf0000000UL) {
				cur = ((uintptr_t)p + len + 0xffff) & ~0xffffUL;
				return p;
			}
			munmap(p, len);
			cur += 0x1000000UL;
		}
	}
#elif defined(TUX_LOW)
	// tux-low: unter 4 GiB liegt nur, was das Programm ausdrücklich dort haben will (ART legt seinen Heap dorthin);
	// Darwin nähme sonst immer den untersten freien Platz und machte den Bereich voll
	if (!want && !(flags & MAP_FIXED)) want = (void *)0x100000000UL;
#endif
	return mmap(want, len, prot, flags, -1, 0);
}

// ---------------------------------------------------------------------------------------------
// Systemaufruf-Befehle umschreiben
// Systemaufrufe laufen in einem Signal-Handler; dessen Rückkehr stellt die Signalmaske vom Eintritt wieder her. Damit
// sigprocmask & Co. des Gastes wirken, wird die aktuelle Maske in den Kontext übernommen.
static void keep_mask(ucontext_t *uc)
{
	sigset_t cur;
	if (pthread_sigmask(SIG_BLOCK, NULL, &cur) == 0) uc->uc_sigmask = cur;
}

#ifdef TUX_X86_64
// `syscall` mit Linux-Nummer tut in PureDarwins Kern nichts; darum wird jeder Systemaufruf-Befehl (0f 05) zu int3 + nop (cc 90).
// (ud2 ginge auch, aber PureDarwins Kern schreibt bei jedem #UD einen langen Diagnoseblock auf die Konsole: unter Emulation sehr langsam.)
// Befehlsgrenzen kommen aus einem Längendecoder, weil 0f 05 auch in Konstanten vorkommt.
void tux_patch_range(void *addr, size_t len)
{
	uint8_t *p = addr;
	size_t i = 0;
	while (i < len) {
		size_t l = x86_len(p + i, len - i);
		if (!l) l = 1;
		if (l == 2 && p[i] == 0x0f && p[i + 1] == 0x05) { p[i] = 0xcc; p[i + 1] = 0x90; }
		i += l;
	}
}

// Register laden und weiterlaufen: rdi = Threadzustand (Darwin-Reihenfolge rax rbx rcx rdx rdi rsi rbp rsp r8-r15 rip rflags),
// rsi = FXSAVE-Bereich; dazu der FS-Selektor (LDT-Eintrag des Gast-TLS, den nur sigreturn sonst zurückholt). rip und rflags liegen kurz unter der Rotzone (128 Byte) des Gaststapels, ret $128 räumt sie weg.
__asm__(".text\n.globl _tux_resume_fork\n_tux_resume_fork:\n"
	"	fxrstor (%rsi)\n	mov 152(%rdi), %rax\n	mov %ax, %fs\n	mov 56(%rdi), %rsp\n	lea -128(%rsp), %rsp\n	push 128(%rdi)\n	push 136(%rdi)\n"
	"	mov 0(%rdi), %rax\n	mov 8(%rdi), %rbx\n	mov 16(%rdi), %rcx\n	mov 24(%rdi), %rdx\n	mov 40(%rdi), %rsi\n"
	"	mov 48(%rdi), %rbp\n	mov 64(%rdi), %r8\n	mov 72(%rdi), %r9\n	mov 80(%rdi), %r10\n	mov 88(%rdi), %r11\n"
	"	mov 96(%rdi), %r12\n	mov 104(%rdi), %r13\n	mov 112(%rdi), %r14\n	mov 120(%rdi), %r15\n	mov 32(%rdi), %rdi\n"
	"	popfq\n	ret $128\n");
extern void tux_resume_fork(void *state, void *fx) __attribute__((noreturn));

__attribute__((used)) void tux_on_trap(int sig, siginfo_t *si, void *ucv)
{
	ucontext_t *uc = ucv;
	_STRUCT_X86_THREAD_STATE64 *ss = &uc->uc_mcontext->__ss;
	uint8_t *ip = (uint8_t *)ss->__rip;
	// nach int3 zeigt rip auf das Füll-Nop dahinter
	if (sig != SIGTRAP || ip[-1] != 0xcc || ip[0] != 0x90) {
		Dl_info di;
		if (dladdr(ip, &di) && di.dli_fname)   // Absturz in einer Darwin-Bibliothek (z. B. nach fork): wo genau
			fprintf(stderr, "tux: Signal %d bei rip=%llx (%s, %s+%#lx)\n", sig, ss->__rip, di.dli_fname,
				di.dli_sname ? di.dli_sname : "?", (unsigned long)(ip - (uint8_t *)(di.dli_saddr ? di.dli_saddr : di.dli_fbase)));
		else
			fprintf(stderr, "tux: Signal %d bei rip=%llx\n", sig, ss->__rip);
		_exit(128 + sig);
	}
	tux_regs r;
	r.nr = ss->__rax;
	r.a[0] = ss->__rdi; r.a[1] = ss->__rsi; r.a[2] = ss->__rdx; r.a[3] = ss->__r10; r.a[4] = ss->__r8; r.a[5] = ss->__r9;
	uint64_t ret = 0;
	r.ret = &ret;
	r.sp = (uint64_t *)&ss->__rsp;
	r.pc = (uint64_t *)&ss->__rip;
	r.uc = uc;
	if (tux_trace) fprintf(stderr, "tux: rsp=%llx [rsp]=%llx rip=%llx\n", ss->__rsp, *(unsigned long long *)ss->__rsp, ss->__rip);
	long v = tux_syscall(&r);
	ss->__rax = (uint64_t)v;
	keep_mask(uc);
	ss->__rcx = ss->__rip + 1;   // wie der echte Befehl
	ss->__r11 = ss->__rflags;
	ss->__rip += 1;
	if (tux_fork_child) {
		// Im Kind nach fork() geht die Rückkehr über sigreturn nicht: XNU 12377 prüft dabei ein Token, das im Kind nicht
		// mehr zum Signalrahmen des Elternprozesses passt (_sigtramp endet mit ud2, SIGILL). Darum Maske und Register
		// selbst laden und direkt ins Programm springen; der Rahmen des Handlers bleibt unbenutzt unter dem Stapel.
		tux_fork_child = 0;
		static _STRUCT_X86_THREAD_STATE64 st;
		static uint8_t fx[512] __attribute__((aligned(16)));
		st = *ss;
		memcpy(fx, tux_host_fxsave(uc), sizeof fx);
		sigprocmask(SIG_SETMASK, &uc->uc_sigmask, NULL);
		tux_gs_guest();   // ab hier nichts mehr aus libSystem
		tux_resume_fork(&st, fx);
	}
}

#define ENTER_ASM \
	".text\n.globl _tux_enter\n_tux_enter:\n" \
	"	mov %rsi, %rsp\n	mov %rdi, %rax\n" \
	"	xor %ebx, %ebx\n	xor %ecx, %ecx\n	xor %edx, %edx\n	xor %esi, %esi\n	xor %edi, %edi\n	xor %ebp, %ebp\n" \
	"	xor %r8d, %r8d\n	xor %r9d, %r9d\n	xor %r10d, %r10d\n	xor %r11d, %r11d\n	xor %r12d, %r12d\n" \
	"	xor %r13d, %r13d\n	xor %r14d, %r14d\n	xor %r15d, %r15d\n	jmp *%rax\n"
#endif

#ifdef TUX_ARM64
#define BRK(imm) (0xd4200000u | ((uint32_t)(imm) << 5))
#define IMM_SVC 0x7100
#define IMM_MRS 0x7200   // + Zielregister: mrs xN, tpidr_el0
#define IMM_MSR 0x7300   // + Quellregister: msr tpidr_el0, xN
#define IMM_CTR 0x7400   // + Zielregister: mrs xN, ctr_el0 (löst im Gast SIGILL aus; JIT-Code und Cache-Flush lesen es)
#define TUX_CTR_EL0 0x8444c004ull   // wie Apple-Silizium: 64-Byte-Zeilen
extern void tux_resume_fork(void *state, void *q) __attribute__((noreturn));
__asm__(".text\n.globl _tux_resume_fork\n_tux_resume_fork:\n"
	"	ldp q0, q1, [x1, #0]\n	ldp q2, q3, [x1, #32]\n	ldp q4, q5, [x1, #64]\n	ldp q6, q7, [x1, #96]\n"
	"	ldp q8, q9, [x1, #128]\n	ldp q10, q11, [x1, #160]\n	ldp q12, q13, [x1, #192]\n	ldp q14, q15, [x1, #224]\n"
	"	ldp q16, q17, [x1, #256]\n	ldp q18, q19, [x1, #288]\n	ldp q20, q21, [x1, #320]\n	ldp q22, q23, [x1, #352]\n"
	"	ldp q24, q25, [x1, #384]\n	ldp q26, q27, [x1, #416]\n	ldp q28, q29, [x1, #448]\n	ldp q30, q31, [x1, #480]\n"
	"	ldr x2, [x0, #264]\n	msr nzcv, x2\n	b _tux_resume\n");

#ifndef TUX_LOW
// Den Thread-Zeiger liest Linux-Code ständig (jeder OpenGL-Aufruf in Mesa, jede Zahl in Python). Ein Haltepunkt mit Signal kostet dafür mehrere
// Mikrosekunden; deshalb wird aus dem Befehl ein Sprung zu einem eigenen Stück Code in der Nähe (b reicht 128 MiB weit), das denselben TSD-Platz
// liest wie tux_get_tp, nur das Zielregister anfasst und zurückspringt. Nicht in tux-low: ART legt seine Bereiche selbst an feste Adressen.
#define TLS_STUB 4   // Befehle je Stück
static void tls_stub(uint32_t *c, unsigned rt)
{
	c[0] = 0xd53bd060u | rt;                                             // mrs xN, tpidrro_el0
	c[1] = 0x927df000u | rt << 5 | rt;                                   // and xN, xN, #~7 (unten steht die Nummer des Prozessors)
	c[2] = 0xf9400000u | (uint32_t)tp_key << 10 | rt << 5 | rt;          // ldr xN, [xN, #tp_key * 8]
}

// Stimmt die Annahme über den Aufbau der TSD-Plätze? Einmal mit einem Probewert nachsehen
static bool tls_fast(void)
{
	static int ok = -1;
	if (ok >= 0) return ok;
	ok = 0;
	if (tp_key >= 4096 || getenv("TUX_NO_TLSFAST")) return false;
	uint32_t *c = mmap(NULL, 16384, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (c == MAP_FAILED) return false;
	tls_stub(c, 0);
	c[3] = 0xd65f03c0u;   // ret
	__builtin___clear_cache((char *)c, (char *)(c + 4));
	if (mprotect(c, 16384, PROT_READ | PROT_EXEC) == 0) {
		uint64_t old = tux_get_tp();
		tux_set_tp(0x1234567890abcdefull);
		ok = ((uint64_t (*)(void))c)() == 0x1234567890abcdefull;
		tux_set_tp(old);
	}
	munmap(c, 16384);
	return ok;
}

// Platz für n Stücke, von [a, e) aus erreichbar; NULL, wenn es keinen gibt
static uint32_t *tls_room(uintptr_t a, uintptr_t e, size_t bytes)
{
	const uintptr_t far = 120ul << 20;
	uintptr_t hint[2] = { (e + 16383) & ~16383ul, a > (64ul << 20) ? (a - (64ul << 20)) & ~16383ul : 0 };
	for (int i = 0; i < 2; i++) {
		if (!hint[i]) continue;
		void *m = mmap((void *)hint[i], bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
		if (m == MAP_FAILED) continue;
		uintptr_t u = (uintptr_t)m, lo = u < a ? u : a, hi = u + bytes > e ? u + bytes : e;
		if (hi - lo < far) return m;
		munmap(m, bytes);
	}
	return NULL;
}

static void patch_tls(uint32_t *p, uint32_t *e)
{
	size_t n = 0;
	for (uint32_t *q = p; q + 1 <= e; q++) n += (*q & 0xffffffe0u) == 0xd53bd040u && (*q & 31) != 31;
	if (!n || !tls_fast()) return;
	size_t bytes = (n * TLS_STUB * 4 + 16383) & ~16383ul;
	uint32_t *room = tls_room((uintptr_t)p, (uintptr_t)e, bytes), *c = room;
	if (!room) return;
	for (uint32_t *q = p; q + 1 <= e; q++) {
		if ((*q & 0xffffffe0u) != 0xd53bd040u || (*q & 31) == 31) continue;
		tls_stub(c, *q & 31);
		c[3] = 0x14000000u | (uint32_t)((q + 1) - (c + 3)) & 0x3ffffff;
		*q = 0x14000000u | (uint32_t)(c - q) & 0x3ffffff;
		c += TLS_STUB;
	}
	__builtin___clear_cache((char *)room, (char *)c);
	mprotect(room, bytes, PROT_READ | PROT_EXEC);
}
#endif

void tux_patch_range(void *addr, size_t len)
{
	uint32_t *p = (uint32_t *)(((uintptr_t)addr + 3) & ~3UL), *e = (uint32_t *)((uintptr_t)addr + len);
#ifndef TUX_LOW
	patch_tls(p, e);
#endif
	for (; p + 1 <= e; p++) {
		uint32_t w = *p;
		if (w == 0xd4000001u) *p = BRK(IMM_SVC);
		else if ((w & 0xffffffe0u) == 0xd53bd040u) *p = BRK(IMM_MRS | (w & 31));
		else if ((w & 0xffffffe0u) == 0xd51bd040u) *p = BRK(IMM_MSR | (w & 31));
		else if ((w & 0xffffffe0u) == 0xd53b0020u) *p = BRK(IMM_CTR | (w & 31));
	}
	__builtin___clear_cache((char *)addr, (char *)addr + len);
}

// Darwins sigreturn setzt x18 (reserviert) auf 0 zurück; Linux-Code (musl dlsym, clang) hält aber Werte darin.
// Ein Sprungpunkt setzt x18 per Direktwerten und springt mit einem direkten b zurück: so bleibt jedes andere Register
// unberührt (ein Sprung über Register würde x16/x17 des Programms zerstören). Liefert die neue pc.
//
// Jeder Thread hat Seiten mit je 512 Plätzen, belegt nach (Ziel, x18): derselbe Systemaufruf findet seinen Platz wieder,
// ohne mprotect. Früher gab es einen einzigen Platz. Ein Signal mitten im Schreiben (Xwaylands Zeitgeber) machte die Seite
// unter dem äußeren Aufruf wieder schreibgeschützt, eines mitten im Sprungpunkt überschrieb den Code, zu dem es zurückkehrte.
#define X18_SLOTS 512
#define X18_PAGES 8
#define X18_CODE 16384
struct x18_page { uint32_t code[X18_SLOTS][8]; struct { uint64_t target, v; } key[X18_SLOTS]; };
_Static_assert(offsetof(struct x18_page, key) == X18_CODE, "Schutz gilt nur für die Codeseite");
static __thread struct x18_page *x18_pages[X18_PAGES];
static __thread unsigned x18_next;

static bool x18_near(uint64_t target, const struct x18_page *p)
{
	return llabs((int64_t)target - (int64_t)(uintptr_t)p) < (100 << 20);   // b reicht 128 MiB weit
}

uint64_t tux_x18_stub(uint64_t target, uint64_t v)
{
	unsigned h = (unsigned)(((target >> 2) ^ (target >> 13) ^ (v * 0x9e3779b97f4a7c15ull >> 48)) & (X18_SLOTS - 1));
	for (int i = 0; i < X18_PAGES; i++) {
		struct x18_page *p = x18_pages[i];
		if (p && p->key[h].target == target && p->key[h].v == v && x18_near(target, p)) return (uint64_t)(uintptr_t)p->code[h];
	}
	sigset_t all, old;
	sigfillset(&all);
	pthread_sigmask(SIG_BLOCK, &all, &old);
	struct x18_page *p = NULL;
	for (int i = 0; i < X18_PAGES && !p; i++) if (x18_pages[i] && x18_near(target, x18_pages[i])) p = x18_pages[i];
	if (!p) {
		void *m = mmap((void *)((target & ~16383UL) - (32 << 20)), sizeof *p, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
		if (m != MAP_FAILED && !x18_near(target, m)) { munmap(m, sizeof *p); m = MAP_FAILED; }
		if (m != MAP_FAILED) {
			struct x18_page **slot = &x18_pages[x18_next++ % X18_PAGES];
			if (*slot) munmap(*slot, sizeof **slot);
			*slot = p = m;
		}
	}
	uint64_t ret = target;
	if (p) {
		uint32_t *c = p->code[h];
		p->key[h].target = 0;
		mprotect(p->code, X18_CODE, PROT_READ | PROT_WRITE);
		c[0] = 0xd2800012u | (uint32_t)((v & 0xffff) << 5);
		c[1] = 0xf2a00012u | (uint32_t)(((v >> 16) & 0xffff) << 5);
		c[2] = 0xf2c00012u | (uint32_t)(((v >> 32) & 0xffff) << 5);
		c[3] = 0xf2e00012u | (uint32_t)(((v >> 48) & 0xffff) << 5);
		int64_t d = ((int64_t)target - (int64_t)(uintptr_t)&c[4]) >> 2;
		c[4] = 0x14000000u | (uint32_t)(d & 0x3ffffff);
		__builtin___clear_cache((char *)c, (char *)(c + 5));
		mprotect(p->code, X18_CODE, PROT_READ | PROT_EXEC);
		p->key[h].v = v;
		p->key[h].target = target;
		ret = (uint64_t)(uintptr_t)c;
	}
	pthread_sigmask(SIG_SETMASK, &old, NULL);
	return ret;
}

// Ende eines Threads (thr.c)
void tux_x18_free(void)
{
	for (int i = 0; i < X18_PAGES; i++)
		if (x18_pages[i]) { munmap(x18_pages[i], sizeof *x18_pages[i]); x18_pages[i] = NULL; }
}

__attribute__((used)) void tux_on_trap(int sig, siginfo_t *si, void *ucv)
{
	ucontext_t *uc = ucv;
	_STRUCT_ARM_THREAD_STATE64 *ss = &uc->uc_mcontext->__ss;
	uint32_t insn = *(uint32_t *)ss->__pc;
	if ((insn & 0xffe0001fu) != 0xd4200000u) {
		// kein Haltepunkt von uns: echter Fehler des Programms
		fprintf(stderr, "tux: Signal %d bei pc=%llx (unbekannter Befehl %08x)\n", sig, ss->__pc, insn);
		_exit(128 + sig);
	}
	unsigned imm = (insn >> 5) & 0xffff;
	{   // Ringpuffer der letzten Haltepunkte (Absturzdiagnose in sig.c)
		extern __thread struct tux_ring { uint64_t pc, x8, x0, x1; uint16_t imm; } tux_ring[32];
		extern __thread unsigned tux_ring_n;
		struct tux_ring *e = &tux_ring[tux_ring_n++ & 31];
		e->pc = ss->__pc; e->x8 = ss->__x[8]; e->x0 = ss->__x[0]; e->x1 = ss->__x[1]; e->imm = imm;
	}
	if (imm == IMM_SVC) {
		tux_regs r;
		r.nr = ss->__x[8];
		for (int i = 0; i < 6; i++) r.a[i] = ss->__x[i];
		uint64_t ret = 0;
		r.ret = &ret;
		r.sp = (uint64_t *)&ss->__sp;
		r.pc = (uint64_t *)&ss->__pc;
		r.uc = uc;
		ret = ss->__x[0];
		long v = tux_syscall(&r);
		ss->__x[0] = (uint64_t)v;
		keep_mask(uc);
	} else if ((imm & 0xff00) == IMM_MRS) {
		unsigned rt = imm & 31;
		if (rt < 29) ss->__x[rt] = tux_get_tp();
		else if (rt == 29) ss->__fp = tux_get_tp();
		else if (rt == 30) ss->__lr = tux_get_tp();
	} else if ((imm & 0xff00) == IMM_CTR) {
		unsigned rt = imm & 31;
		uint64_t v = TUX_CTR_EL0;
		if (rt < 29) ss->__x[rt] = v;
		else if (rt == 29) ss->__fp = v;
		else if (rt == 30) ss->__lr = v;
	} else if ((imm & 0xff00) == IMM_MSR) {
		unsigned rt = imm & 31;
		uint64_t v = rt < 29 ? ss->__x[rt] : rt == 29 ? ss->__fp : rt == 30 ? ss->__lr : 0;
		tux_set_tp(v);
	} else {
		fprintf(stderr, "tux: unbekannter Haltepunkt %x bei pc=%llx\n", imm, ss->__pc);
		_exit(127);
	}
	ss->__pc += 4;
	if (ss->__x[18] && !tux_fork_child) ss->__pc = tux_x18_stub(ss->__pc, ss->__x[18]);
	if (tux_fork_child) {
		// Wie auf x86_64: im Kind nach fork() lehnt XNU das sigreturn ab (_sigtramp endet dann mit brk #1, das hier als
		// "unbekannter Haltepunkt 1" ankäme). Maske, Register und NEON-Zustand selbst laden und ins Programm springen.
		tux_fork_child = 0;
		static __thread uint64_t st[34];
		static __thread uint8_t q[512] __attribute__((aligned(16)));
		for (int i = 0; i < 29; i++) st[i] = ss->__x[i];
		st[29] = ss->__fp; st[30] = ss->__lr; st[31] = ss->__sp; st[32] = ss->__x[18] ? tux_x18_stub(ss->__pc, ss->__x[18]) : ss->__pc; st[33] = ss->__cpsr & 0xf0000000u;   // Bedingungsflags
		memcpy(q, &uc->uc_mcontext->__ns.__v[0], sizeof q);
		sigprocmask(SIG_SETMASK, &uc->uc_sigmask, NULL);
		tux_resume_fork(st, q);
	}
}

#define ENTER_ASM \
	".text\n.globl _tux_enter\n_tux_enter:\n" \
	"	mov sp, x1\n	mov x16, x0\n" \
	"	mov x0, xzr\n	mov x1, xzr\n	mov x2, xzr\n	mov x3, xzr\n	mov x4, xzr\n	mov x5, xzr\n" \
	"	mov x6, xzr\n	mov x7, xzr\n	mov x8, xzr\n	mov x9, xzr\n	mov x10, xzr\n	mov x11, xzr\n" \
	"	mov x12, xzr\n	mov x13, xzr\n	mov x14, xzr\n	mov x15, xzr\n	mov x17, xzr\n	mov x18, xzr\n" \
	"	mov x19, xzr\n	mov x20, xzr\n	mov x21, xzr\n	mov x22, xzr\n	mov x23, xzr\n	mov x24, xzr\n" \
	"	mov x25, xzr\n	mov x26, xzr\n	mov x27, xzr\n	mov x28, xzr\n	mov x29, xzr\n	mov x30, xzr\n" \
	"	br x16\n"
#endif

__asm__(ENTER_ASM);
extern void tux_enter(uint64_t entry, uint64_t sp) __attribute__((noreturn));

// ---------------------------------------------------------------------------------------------
// Threads: clone(CLONE_THREAD) startet einen pthread, der mit den Registern des Aufrufers (Ergebnis 0, neuer Stapel)
// hinter dem Systemaufruf-Befehl weiterläuft.
#ifdef TUX_X86_64
typedef struct { uint64_t rax, rbx, rcx, rdx, rsi, rdi, rbp, rsp, r8, r9, r10, r11, r12, r13, r14, r15, rip; } gregs;
__asm__(".text\n.globl _tux_resume\n_tux_resume:\n"
	"	mov %rdi, %r11\n	mov 0(%r11), %rax\n	mov 8(%r11), %rbx\n	mov 24(%r11), %rdx\n	mov 32(%r11), %rsi\n"
	"	mov 40(%r11), %rdi\n	mov 48(%r11), %rbp\n	mov 64(%r11), %r8\n	mov 72(%r11), %r9\n	mov 80(%r11), %r10\n"
	"	mov 96(%r11), %r12\n	mov 104(%r11), %r13\n	mov 112(%r11), %r14\n	mov 120(%r11), %r15\n"
	"	mov 56(%r11), %rsp\n	mov 128(%r11), %rcx\n	mov 88(%r11), %r11\n	jmp *%rcx\n"
	".globl _tux_on_stack\n_tux_on_stack:\n"
	"	mov %rdi, %rax\n	mov %rsi, %rdi\n	mov %rdx, %rsp\n	and $-16, %rsp\n	call *%rax\n	ud2\n");
static void capture(gregs *g, ucontext_t *uc, uint64_t sp)
{
	_STRUCT_X86_THREAD_STATE64 *s = &uc->uc_mcontext->__ss;
	g->rax = 0; g->rbx = s->__rbx; g->rcx = s->__rip + 1; g->rdx = s->__rdx; g->rsi = s->__rsi; g->rdi = s->__rdi;
	g->rbp = s->__rbp; g->rsp = sp ? sp : s->__rsp; g->r8 = s->__r8; g->r9 = s->__r9; g->r10 = s->__r10; g->r11 = s->__rflags;
	g->r12 = s->__r12; g->r13 = s->__r13; g->r14 = s->__r14; g->r15 = s->__r15; g->rip = s->__rip + 1;
}
#else
typedef struct { uint64_t x[31], sp, pc; } gregs;
__asm__(".text\n.globl _tux_resume\n_tux_resume:\n"
	"	mov x16, x0\n	ldr x1, [x16, #248]\n	mov sp, x1\n	ldr x17, [x16, #256]\n"
	"	ldp x0, x1, [x16, #0]\n	ldp x2, x3, [x16, #16]\n	ldp x4, x5, [x16, #32]\n	ldp x6, x7, [x16, #48]\n"
	"	ldp x8, x9, [x16, #64]\n	ldp x10, x11, [x16, #80]\n	ldp x12, x13, [x16, #96]\n	ldp x14, x15, [x16, #112]\n"
	"	ldr x19, [x16, #152]\n	ldp x20, x21, [x16, #160]\n	ldp x22, x23, [x16, #176]\n	ldp x24, x25, [x16, #192]\n"
	"	ldp x26, x27, [x16, #208]\n	ldp x28, x29, [x16, #224]\n	ldr x30, [x16, #240]\n	br x17\n"
	".globl _tux_on_stack\n_tux_on_stack:\n"
	"	mov x16, x0\n	mov x0, x1\n	mov sp, x2\n	blr x16\n	brk #1\n");
static void capture(gregs *g, ucontext_t *uc, uint64_t sp)
{
	_STRUCT_ARM_THREAD_STATE64 *s = &uc->uc_mcontext->__ss;
	for (int i = 0; i < 29; i++) g->x[i] = s->__x[i];
	g->x[29] = s->__fp; g->x[30] = s->__lr;
	g->x[0] = 0;
	g->sp = sp ? sp : s->__sp;
	g->pc = s->__pc + 4;
}
#endif
extern void tux_resume(gregs *g) __attribute__((noreturn));

typedef struct { tux_thr *t; gregs g; unsigned long fl; uint64_t ctid, tls; } thr_start;

static void *thread_main(void *arg)
{
	thr_start s = *(thr_start *)arg;
	free(arg);
	char probe;
	s.t->host_sp = (void *)(((uintptr_t)&probe - 1024) & ~15UL);
	tux_thread_attach(s.t);
	if (s.t->vf) tux_vfork_altstack(s.t);
	else tux_thread_altstack(s.t);
	if (s.fl & 0x80000) tux_tls_new(s.tls);   // CLONE_SETTLS
	else tux_tls_new(0);
	if ((s.fl & 0x1000000) && s.ctid) *(int *)s.ctid = s.t->tid;       // CLONE_CHILD_SETTID
	tux_resume(&s.g);
}

long tux_thread_spawn(tux_regs *r, unsigned long fl, uint64_t stack, uint64_t ptid, uint64_t ctid, uint64_t tls)
{
	thr_start *s = calloc(1, sizeof *s);
	s->t = tux_thread_new();
	s->t->vf = tux_pending_vf;   // vfork-Kind (vfork.c), sonst NULL
	s->fl = fl;
	s->ctid = ctid;
	s->tls = tls;
	int tid = s->t->tid;
	capture(&s->g, r->uc, stack);
	if ((fl & 0x200000) && ctid) s->t->clear_tid = ctid;                // CLONE_CHILD_CLEARTID
	if ((fl & 0x100000) && ptid) *(int *)ptid = s->t->tid;              // CLONE_PARENT_SETTID
	pthread_attr_t at;
	pthread_attr_init(&at);
	pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
	pthread_attr_setstacksize(&at, 64 << 10);
	pthread_t pt;
	int e = pthread_create(&pt, &at, thread_main, s);
	pthread_attr_destroy(&at);
	if (e) {
		free(s->t);
		free(s);
		return -tux_errno(EAGAIN);
	}
	return tid;
}

static void install_trap(void)
{
	struct sigaction sa;
	memset(&sa, 0, sizeof sa);
#ifdef TUX_X86_64
	extern void tux_gs_on_trap(int, siginfo_t *, void *);
	sa.sa_sigaction = tux_gs_on_trap;   // Vorbau für die GS-Basis (gs.c)
#else
	sa.sa_sigaction = tux_on_trap;
#endif
	// Haltepunkte kommen auch innerhalb eines anderen Handlers vor: nichts sperren
	// SA_ONSTACK: alle Threads außer dem Hauptthread haben einen eigenen Signalstapel (thr.c, vfork.c)
	sa.sa_flags = SA_SIGINFO | SA_NODEFER | SA_ONSTACK;
	sigemptyset(&sa.sa_mask);
	sigaction(SIGTRAP, &sa, NULL);
	sigaction(SIGILL, &sa, NULL);
}

// ---------------------------------------------------------------------------------------------
// ELF laden
static size_t align_up(size_t v, size_t a) { return (v + a - 1) & ~(a - 1); }

// Code aus einer ELF-Datei umschreiben. Alpines arm64-Bibliotheken haben Code und Konstanten im selben Segment: nur die Abschnitte
// mit Code anfassen. Sonst trifft es auch Daten, die zufällig wie ein svc aussehen (Pythons eingefrorenes Modul site).
void tux_patch_file(int fd, uint64_t off, void *addr, size_t len)
{
#ifdef TUX_ARM64
	uint8_t eh[64];
	uint64_t shoff;
	uint16_t es, n;
	if (pread(fd, eh, 64, 0) == 64 && !memcmp(eh, "\177ELF\2", 5)) {
		memcpy(&shoff, eh + 40, 8);
		memcpy(&es, eh + 58, 2);
		memcpy(&n, eh + 60, 2);
		size_t sz = (size_t)n * 64;
		uint8_t *sh = shoff && es == 64 && n ? malloc(sz) : NULL;
		bool ok = sh && pread(fd, sh, sz, (off_t)shoff) == (ssize_t)sz;
		int hit = 0;
		for (int i = 0; ok && i < n; i++) {
			uint64_t fl, so, ss;
			uint32_t type;
			memcpy(&type, sh + i * 64 + 4, 4);
			memcpy(&fl, sh + i * 64 + 8, 8);
			memcpy(&so, sh + i * 64 + 24, 8);
			memcpy(&ss, sh + i * 64 + 32, 8);
			if (!(fl & 4) || type == 8) continue;   // SHF_EXECINSTR, SHT_NOBITS
			hit = 1;
			uint64_t a = so > off ? so : off, b = so + ss < off + len ? so + ss : off + len;
			if (a < b) tux_patch_range((uint8_t *)addr + (a - off), b - a);
		}
		free(sh);
		if (hit) return;
	}
#endif
	tux_patch_range(addr, len);
}

static int map_elf(const char *hostpath, elfinfo *ei)
{
	int fd = open(hostpath, O_RDONLY);
	if (fd < 0) return -errno;
	Ehdr eh;
	if (pread(fd, &eh, sizeof eh, 0) != sizeof eh || memcmp(eh.ident, "\177ELF", 4) != 0) {
		close(fd);
		return -tux_errno(ENOEXEC);
	}
	if (eh.ident[4] != 2 || eh.ident[5] != 1 || eh.machine != TUX_EM || (eh.type != 2 && eh.type != 3) ||
	    eh.phentsize != sizeof(Phdr)) {
		fprintf(stderr, "tux: kein %s-Linux-Programm (Klasse %d, Maschine %d, Typ %d)\n", TUX_NAME, eh.ident[4],
		    eh.machine, eh.type);
		close(fd);
		return -tux_errno(ENOEXEC);
	}
	Phdr *ph = malloc(eh.phnum * sizeof(Phdr));
	if (pread(fd, ph, eh.phnum * sizeof(Phdr), eh.phoff) != (ssize_t)(eh.phnum * sizeof(Phdr))) die("Programmkopf unlesbar");
	uint64_t lo = ~0ULL, hi = 0, maxalign = tux_page;
	ei->interp[0] = 0;
	ei->phdr = 0;
	for (int i = 0; i < eh.phnum; i++) {
		if (ph[i].type == PT_LOAD) {
			if (ph[i].vaddr < lo) lo = ph[i].vaddr;
			if (ph[i].vaddr + ph[i].memsz > hi) hi = ph[i].vaddr + ph[i].memsz;
			if (ph[i].align > maxalign && ph[i].align <= (1 << 20)) maxalign = ph[i].align;
		} else if (ph[i].type == PT_INTERP && ph[i].filesz < PATH_MAX) {
			if (pread(fd, ei->interp, ph[i].filesz, ph[i].offset) < 0) die("PT_INTERP unlesbar");
		}
	}
	if (lo == ~0ULL) die("%s: keine ladbaren Segmente", hostpath);
	lo &= ~(tux_page - 1);
	hi = align_up(hi, tux_page);
	uint8_t *base;
	if (eh.type == 3) {
		uint8_t *m = tux_mmap(NULL, hi - lo + maxalign, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE);
		if (m == MAP_FAILED) die("Speicher für %s fehlt: %s", hostpath, strerror(errno));
		base = (uint8_t *)align_up((uintptr_t)m, maxalign) - lo;
		ei->base = (uint64_t)base;
	} else {
		void *m = mmap((void *)lo, hi - lo, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
		if (m == MAP_FAILED) {
			fprintf(stderr,
			    "tux: %s will bei Adresse 0x%llx laden (nicht-PIE): %s. Auf arm64 lässt Darwin Programmen erst ab 4 GiB Platz.\n",
			    hostpath, (unsigned long long)lo, strerror(errno));
			_exit(127);
		}
		base = 0;
		ei->base = 0;
	}
	for (int i = 0; i < eh.phnum; i++) {
		if (ph[i].type == PT_PHDR) ei->phdr = (uint64_t)base + ph[i].vaddr;
		if (ph[i].type != PT_LOAD) continue;
		if (ph[i].filesz && pread(fd, base + ph[i].vaddr, ph[i].filesz, ph[i].offset) != (ssize_t)ph[i].filesz)
			die("%s: Segment unlesbar", hostpath);
		if (!ei->phdr && ph[i].offset <= eh.phoff && eh.phoff < ph[i].offset + ph[i].filesz)
			ei->phdr = (uint64_t)base + ph[i].vaddr + (eh.phoff - ph[i].offset);
		if (ph[i].flags & 1) tux_patch_file(fd, ph[i].offset, base + ph[i].vaddr, ph[i].filesz);
	}
	// musl gibt Threads 128 KiB Stapel, außer PT_GNU_STACK des Hauptprogramms verlangt mehr (memsz, höchstens 8 MiB). Für
	// Bibliotheken per dlopen gilt deren Wunsch nicht: lavapipe braucht in seinem LLVM-Thread > 200 KiB und lief über.
	// Darum hier so viel wie bei glibc; auf x86_64 weniger, weil Stapel mit dem FS-Zeiger unter 4 GiB liegen müssen.
	if (ei->phdr)
		for (int i = 0; i < eh.phnum; i++) {
			Phdr *m = (Phdr *)ei->phdr + i;
			if (m->type == PT_GNU_STACK && m->memsz < TUX_THREAD_STACK) m->memsz = TUX_THREAD_STACK;
		}
	// Schutz je Seite: Vereinigung der Segmente, die sie berühren (Seiten sind größer als bei Linux)
	size_t npages = (hi - lo) / tux_page;
	uint8_t *prot = calloc(npages, 1);
	for (int i = 0; i < eh.phnum; i++) {
		if (ph[i].type != PT_LOAD) continue;
		uint64_t s = ph[i].vaddr & ~(tux_page - 1), e = align_up(ph[i].vaddr + ph[i].memsz, tux_page);
		int p = ((ph[i].flags & 4) ? PROT_READ : 0) | ((ph[i].flags & 2) ? PROT_WRITE : 0) | ((ph[i].flags & 1) ? PROT_EXEC : 0);
		for (uint64_t a = s; a < e; a += tux_page) prot[(a - lo) / tux_page] |= p;
	}
	for (size_t i = 0; i < npages; i++) {
		int p = prot[i];
		if (!p) p = PROT_NONE;
		if (mprotect(base + lo + i * tux_page, tux_page, p) != 0 && tux_trace)
			fprintf(stderr, "tux: mprotect %p: %s\n", base + lo + i * tux_page, strerror(errno));
		else tux_touch(base + lo + i * tux_page, tux_page, p);
	}
	free(prot);
	ei->entry = (uint64_t)base + eh.entry;
	ei->phnum = eh.phnum;
	ei->phent = eh.phentsize;
	free(ph);
	close(fd);
	return 0;
}

// Stapel nach der System-V-ABI für den Programmstart aufbauen
static uint64_t build_stack(elfinfo *prog, elfinfo *interp, const char *execfn, char **argv, char **envp)
{
	size_t stack_size = 8UL << 20;
	uint8_t *lo = tux_mmap(NULL, stack_size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE);
	if (lo == MAP_FAILED) die("Stapel: %s", strerror(errno));
	uint8_t *top = lo + stack_size;
	tux_stack_lo = (uint64_t)lo;
	uint8_t *sp = top - 64;
	char *argp[1024], *envpp[4096];
	int argc = 0, envc = 0;
#define PUSH_STR(s, out) do { size_t _n = strlen(s) + 1; sp -= _n; memcpy(sp, s, _n); out = (char *)sp; } while (0)
	char *execfn_s, *platform_s;
	PUSH_STR(execfn, execfn_s);
	PUSH_STR(TUX_NAME, platform_s);
	for (int i = 0; argv[i] && argc < 1023; i++) PUSH_STR(argv[i], argp[argc++]);
	for (int i = 0; envp[i] && envc < 4095; i++) PUSH_STR(envp[i], envpp[envc++]);
	sp -= 16;
	uint8_t *rnd = sp;
	if (getentropy(rnd, 16) != 0) memset(rnd, 0x5a, 16);
	sp = (uint8_t *)((uintptr_t)sp & ~15UL);
	uint64_t aux[40], *a = aux;
#define AUX(t, v) do { *a++ = (t); *a++ = (uint64_t)(v); } while (0)
	AUX(AT_PHDR, prog->phdr);
	AUX(AT_PHENT, prog->phent);
	AUX(AT_PHNUM, prog->phnum);
	AUX(AT_PAGESZ, TUX_GPAGE);
	AUX(AT_BASE, interp ? interp->base : 0);
	AUX(AT_FLAGS, 0);
	AUX(AT_ENTRY, prog->entry);
	AUX(AT_UID, getuid());
	AUX(AT_EUID, geteuid());
	AUX(AT_GID, getgid());
	AUX(AT_EGID, getegid());
	AUX(AT_PLATFORM, platform_s);
#ifdef TUX_ARM64
	AUX(AT_HWCAP, 0x3);   // FP und ASIMD
#else
	AUX(AT_HWCAP, 0x178bfbff);
#endif
	AUX(AT_HWCAP2, 0);
	AUX(AT_CLKTCK, 100);
	AUX(AT_SECURE, 0);
	AUX(AT_RANDOM, rnd);
	AUX(AT_EXECFN, execfn_s);
	AUX(AT_NULL, 0);
	size_t words = 1 + argc + 1 + envc + 1 + (a - aux);
	sp -= words * 8;
	sp = (uint8_t *)((uintptr_t)sp & ~15UL);
	uint64_t *w = (uint64_t *)sp;
	*w++ = argc;
	for (int i = 0; i < argc; i++) *w++ = (uint64_t)argp[i];
	*w++ = 0;
	for (int i = 0; i < envc; i++) *w++ = (uint64_t)envpp[i];
	*w++ = 0;
	for (uint64_t *p = aux; p < a; p++) *w++ = *p;
	return (uint64_t)sp;
}

// Lädt eine Linux-Datei (Gastpfad) und startet sie; kehrt nur bei Fehlern zurück (negativer Linux-Fehler).
int tux_exec(const char *guest_path, char **argv, char **envp, int depth)
{
	char host[PATH_MAX], canon[PATH_MAX];
	int r = tux_resolve(-100, guest_path, 1, host, canon);
	if (r < 0) return r;
	struct stat st;
	if (stat(host, &st) != 0) return -tux_errno(errno);
	if (S_ISDIR(st.st_mode)) return -21;
	// Skripte mit #!
	char head[256];
	int fd = open(host, O_RDONLY);
	if (fd < 0) return -tux_errno(errno);
	ssize_t n = pread(fd, head, sizeof head - 1, 0);
	close(fd);
	if (n >= 2 && head[0] == '#' && head[1] == '!') {
		if (depth > 4) return -40;
		head[n] = 0;
		char *nl = strchr(head, '\n');
		if (nl) *nl = 0;
		char *interp = head + 2;
		while (*interp == ' ' || *interp == '\t') interp++;
		char *arg = interp;
		while (*arg && *arg != ' ' && *arg != '\t') arg++;
		if (*arg) { *arg++ = 0; while (*arg == ' ' || *arg == '\t') arg++; }
		char *nargv[1030];
		int k = 0;
		nargv[k++] = interp;
		if (*arg) nargv[k++] = arg;
		nargv[k++] = (char *)canon;
		for (int i = 1; argv[i] && k < 1028; i++) nargv[k++] = argv[i];
		nargv[k] = NULL;
		return tux_exec(interp, nargv, envp, depth + 1);
	}
	elfinfo prog, interp;
	memset(&interp, 0, sizeof interp);
	r = map_elf(host, &prog);
	if (r < 0) return r;
	elfinfo *ip = NULL;
	uint64_t entry = prog.entry;
	if (prog.interp[0]) {
		char ihost[PATH_MAX];
		if (tux_resolve(-100, prog.interp, 1, ihost, NULL) < 0) die("Lader %s fehlt in %s", prog.interp, tux_root);
		r = map_elf(ihost, &interp);
		if (r < 0) die("Lader %s lässt sich nicht laden", prog.interp);
		ip = &interp;
		entry = interp.entry;
	}
	strlcpy(tux_exe, canon, sizeof tux_exe);
	tux_proc_setargs(argv, envp);
	tux_seq_scan();   // geerbte SEQPACKET-Sockets wiedererkennen (sock.c)
	{
		// Linux startet Programme mit 1024 offenen Dateien, Darwin mit 256; tux legt eigene Deskriptoren oberhalb
		// der Gastnummern ab (eventfd-Pipes, festgehaltene Sockets) und braucht den Platz
		struct rlimit rl;
		if (!getrlimit(RLIMIT_NOFILE, &rl) && rl.rlim_cur < 1024 && rl.rlim_max >= 1024) {
			rl.rlim_cur = 1024;
			setrlimit(RLIMIT_NOFILE, &rl);
		}
	}
	uint64_t sp = build_stack(&prog, ip, canon, argv, envp);
	if (tux_trace && getenv("TUX_TRACE_ENV")) {
		for (int i = 0; argv[i]; i++) fprintf(stderr, "tux:   argv[%d]=%.120s\n", i, argv[i]);
		for (int i = 0; envp && envp[i]; i++) fprintf(stderr, "tux:   env %.140s\n", envp[i]);
		for (int f = 0; f < 16; f++) if (fcntl(f, F_GETFD) >= 0) fprintf(stderr, "tux:   fd %d offen\n", f);
	}
	if (tux_trace) fprintf(stderr, "tux: starte %s entry=%llx sp=%llx base=%llx\n", canon, (unsigned long long)entry,
	    (unsigned long long)sp, (unsigned long long)prog.base);
	tux_enter(entry, sp);
}

static void usage(void)
{
	fprintf(stderr,
	    "Aufruf: tux [-r Wurzel] [-C Ordner] [-0 argv0] [-t] Programm [Argumente...]\n"
	    "  Führt ein Linux-Programm (%s-ELF) aus. Wurzel ist /TUX, wenn nichts anderes (-r oder TUX_ROOT) angegeben ist.\n",
	    TUX_NAME);
	_exit(2);
}

extern char **environ;

// Linux-Programm als Mac-App (tux-app legt sie an): eine Kopie von tux liegt in X.app/Contents/MacOS, die Befehlszeile
// steht in Contents/Resources/tux-command (ein Argument je Zeile). Dock und Launchpad erkennen das Programm so am
// Prozesspfad wie jede App. Kinder des Programms kommen mit -r usw. zurück und laufen normal.
static void bundle_mode(int *argcp, char ***argvp)
{
	char exe[PATH_MAX], real[PATH_MAX];
	uint32_t sz = sizeof exe;
	extern int _NSGetExecutablePath(char *, uint32_t *);
	if (*argcp > 1 && (*argvp)[1][0] == '-' && strncmp((*argvp)[1], "-psn", 4)) return;
	if (_NSGetExecutablePath(exe, &sz) || !realpath(exe, real)) return;
	char *m = strstr(real, ".app/Contents/MacOS/");
	if (!m) return;
	char cf[PATH_MAX];
	snprintf(cf, sizeof cf, "%.*s.app/Contents/Resources/tux-command", (int)(m - real), real);
	FILE *f = fopen(cf, "r");
	if (!f) return;
	char **nv = calloc((size_t)*argcp + 70, sizeof *nv);
	int n = 0;
	nv[n++] = (*argvp)[0];
	char line[4096];
	int first = 1;
	while (n < 64 && fgets(line, sizeof line, f)) {
		line[strcspn(line, "\n")] = 0;
		if (!line[0]) continue;
		if (first && !strcmp(line, "-r")) {   // anderer Linux-Baum (Android-Apps: /TUX-android), der Pfad steht in der nächsten Zeile
			nv[n++] = "-r";
			if (fgets(line, sizeof line, f)) { line[strcspn(line, "\n")] = 0; nv[n++] = strdup(line); }
			first = 0;
			nv[n++] = "--";
			continue;
		}
		if (first) { nv[n++] = "--"; first = 0; }
		nv[n++] = strdup(line);
	}
	fclose(f);
	for (int k = 1; k < *argcp; k++) if (strncmp((*argvp)[k], "-psn", 4)) nv[n++] = (*argvp)[k];   // Dateien zum Öffnen
	nv[n] = NULL;
	// Umgebung wie tux-run; aus Launchpad oder Dock gestartet fehlt sonst die Wayland-Sitzung
	const char *h = getenv("HOME");
	if (!h || (strncmp(h, "/Users/", 7) && strncmp(h, "/tmp", 4))) setenv("HOME", "/root", 1);
	if (!getenv("TERM")) setenv("TERM", "xterm", 1);
	setenv("SHELL", "/bin/sh", 1);
	if (!getenv("WAYLAND_DISPLAY")) {
		char rt[64], sock[128];
		snprintf(rt, sizeof rt, "/var/run/user/%d", (int)getuid());
		snprintf(sock, sizeof sock, "%s/wayland-0", getenv("XDG_RUNTIME_DIR") ? getenv("XDG_RUNTIME_DIR") : rt);
		if (!access(sock, F_OK)) {
			if (!getenv("XDG_RUNTIME_DIR")) setenv("XDG_RUNTIME_DIR", rt, 1);
			setenv("WAYLAND_DISPLAY", "wayland-0", 1);
		} else if (!access("/var/run/user/0/wayland-0", F_OK))
			setenv("WAYLAND_DISPLAY", "/var/run/user/0/wayland-0", 1);   // der Compositor läuft als root, sein Socket liegt in dessen Verzeichnis
	}
	// Sitzungsdienste (D-Bus, PulseAudio) für Programme aus Launchpad und Dock: tux-session startet, was im Linux-Baum
	// installiert ist, und kehrt zurück, sobald die Sockets da sind (ohne installierte Dienste sofort)
	if (!access("/usr/bin/tux-session", X_OK) && system("/usr/bin/tux-session ensure") == 0) {
		const char *rt = getenv("XDG_RUNTIME_DIR");
		char rtb[64], path[160];
		if (!rt) { snprintf(rtb, sizeof rtb, "/var/run/user/%d", (int)getuid()); rt = rtb; }
		snprintf(path, sizeof path, "%s/bus", rt);
		if (!access(path, F_OK)) { snprintf(path, sizeof path, "unix:path=%s/bus", rt); setenv("DBUS_SESSION_BUS_ADDRESS", path, 0); }
		snprintf(path, sizeof path, "%s/pulse/native", rt);
		if (!access(path, F_OK)) { snprintf(path, sizeof path, "unix:%s/pulse/native", rt); setenv("PULSE_SERVER", path, 0); }
		// X11: tux-session schreibt die Anzeige der X11-Brücke (Xwayland) dorthin
		snprintf(path, sizeof path, "%s/x11-display", rt);
		FILE *xf = fopen(path, "r");
		char disp[32] = "";
		if (xf) { if (fgets(disp, sizeof disp, xf)) disp[strcspn(disp, "\n")] = 0; fclose(xf); }
		if (disp[0] == ':') setenv("DISPLAY", disp, 0);
		snprintf(path, sizeof path, "%s/x11-resources", rt);   // Kopieren und Einfügen in XTerm (tux-session)
		if (!access(path, F_OK)) setenv("XENVIRONMENT", path, 0);
	}
	if (getenv("WAYLAND_DISPLAY")) {   // mit DISPLAY wählen SDL2 und Qt 5 sonst X11, auch wenn sie Wayland könnten
		setenv("XDG_SESSION_TYPE", "wayland", 0);
		setenv("SDL_VIDEODRIVER", "wayland,x11", 0);
		setenv("QT_QPA_PLATFORM", "wayland;xcb", 0);
		// Menüs in die ClokeOS-Leiste (tux/menu). gtk-modules in settings.ini reicht nicht: sind GNOMEs Schemas installiert (libsoup3 bringt
		// sie mit), überschreibt GTK den Wert daraus mit nichts
		char mod[1100];
		snprintf(mod, sizeof mod, "%s/usr/lib/gtk-3.0/modules/libappmenu-gtk-module.so", tux_root);
		if (!access(mod, F_OK)) setenv("GTK_MODULES", "appmenu-gtk-module", 0);
	}
	// Grafik: zeichnet der Compositor auf einer Karte, nimmt Mesa dieselbe (gpu.c). Sonst soll sie gleich die Software-Wege (llvmpipe,
	// lavapipe) gehen statt erst GBM/Zink zu probieren (das kostet Zeit und gibt Warnungen aus). Wer eine andere Wahl trifft, behält sie.
	const char *gr = getenv("XDG_RUNTIME_DIR");
	if (!tux_gpu_usable(gr ? gr : "/var/run/user/0") && !tux_gpu_usable("/var/run/user/0")) setenv("LIBGL_ALWAYS_SOFTWARE", "1", 0);
	setenv("__GLX_VENDOR_LIBRARY_NAME", "mesa", 0);
	*argcp = n;
	*argvp = nv;
}

int main(int argc, char **argv)
{
	tux_page = (size_t)sysconf(_SC_PAGESIZE);
	bundle_mode(&argc, &argv);
	int i = 1;
	const char *argv0 = NULL, *cwd = NULL;
	int pd_sig = 0, pd_parent = 0;
	if (getenv("TUX_ROOT")) strlcpy(tux_root, getenv("TUX_ROOT"), sizeof tux_root);
	if (getenv("TUX_TRACE")) tux_trace = atoi(getenv("TUX_TRACE"));
	if (getenv("TUX_TRACE_NR")) {
		char *e = getenv("TUX_TRACE_NR");
		while (*e) {
			long n = strtol(e, &e, 10);
			if (n >= 0 && n < 512) tux_trace_nr[n] = 1;
			if (*e) e++;
		}
		tux_trace_nr_on = 1;
	}
	if (tux_trace || tux_trace_nr_on || getenv("TUX_LOG")) {
		// Meldungen von tux auf eine eigene Kopie von stderr: Programme leiten fd 2 oft nach /dev/null um (gfxtest)
		// TUX_LOG=<Ordner>: je Prozess eine Datei tux-<pid>.log (auch für Kinder, deren stderr umgeleitet ist)
		char lp[PATH_MAX];
		int fd = -1;
		if (getenv("TUX_LOG")) {
			snprintf(lp, sizeof lp, "%s/tux-%d.log", getenv("TUX_LOG"), (int)getpid());
			int l = open(lp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			if (l >= 0) { fd = fcntl(l, F_DUPFD_CLOEXEC, 200); close(l); }
		}
		if (fd < 0) fd = fcntl(2, F_DUPFD_CLOEXEC, 200);
		FILE *f = fd >= 0 ? fdopen(fd, "w") : NULL;
		if (f) { setvbuf(f, NULL, _IONBF, 0); __stderrp = f; }
	}
	for (; i < argc && argv[i][0] == '-' && argv[i][1]; i++) {
		if (!strcmp(argv[i], "--")) { i++; break; }
		else if (!strcmp(argv[i], "-r") && i + 1 < argc) strlcpy(tux_root, argv[++i], sizeof tux_root);
		else if (!strcmp(argv[i], "-C") && i + 1 < argc) cwd = argv[++i];
		else if (!strcmp(argv[i], "-0") && i + 1 < argc) argv0 = argv[++i];
		else if (!strcmp(argv[i], "-P") && i + 1 < argc) sscanf(argv[++i], "%d:%d", &pd_sig, &pd_parent);   // Signal:Elternprozess
		else if (!strcmp(argv[i], "-t")) tux_trace = 1;
		else usage();
	}
	if (i >= argc) usage();
	if (tux_trace > 1 && getenv("TUX_TRACE_ARG")) {
		// volle Ablaufverfolgung nur für Prozesse, in deren Argumenten der Text vorkommt (sonst Stufe 1)
		// mehrere Texte mit | getrennt
		int hit = 0;
		char pat[512];
		strlcpy(pat, getenv("TUX_TRACE_ARG"), sizeof pat);
		for (char *sv = NULL, *t = strtok_r(pat, "|", &sv); t && !hit; t = strtok_r(NULL, "|", &sv))
			for (int k = i; k < argc && !hit; k++) hit = strstr(argv[k], t) != NULL;
		if (!hit) tux_trace = 1;
	}
	size_t rl = strlen(tux_root);
	while (rl > 1 && tux_root[rl - 1] == '/') tux_root[--rl] = 0;
	// Pfad dieses Programms für execve des Gastes
	{
		char tmp[PATH_MAX];
		uint32_t sz = sizeof tmp;
		extern int _NSGetExecutablePath(char *, uint32_t *);
		if (_NSGetExecutablePath(tmp, &sz) == 0 && realpath(tmp, tux_self)) {}
		else strlcpy(tux_self, argv[0], sizeof tux_self);
	}
	if (pthread_key_create(&tp_key, NULL) != 0) die("pthread_key_create");
	tux_sys_init();
	tux_threads_init();
	tux_ldt_init();
	install_trap();
	tux_signals_init();
	if (!pd_sig && getenv("TUX_PDEATHSIG")) { pd_sig = atoi(getenv("TUX_PDEATHSIG")); pd_parent = getppid(); }   // bwrap-Hülle (tux-app)
	if (pd_sig) tux_pdeath_start(pd_sig, pd_parent);
	{
		// Arbeitsordner des Aufrufers: unterhalb der Wurzel gilt der Linux-Pfad, bei /tmp, /Users usw. der des Macs
		char hc[PATH_MAX];
		if (getcwd(hc, sizeof hc)) {
			size_t n = strlen(tux_root);
			if (!strncmp(hc, tux_root, n) && (hc[n] == '/' || hc[n] == 0)) strlcpy(tux_cwd, hc[n] ? hc + n : "/", sizeof tux_cwd);
			else if (!strncmp(hc, "/tmp", 4) || !strncmp(hc, "/private/tmp", 12) || !strncmp(hc, "/Users", 6) ||
			    !strncmp(hc, "/Volumes", 8))
				strlcpy(tux_cwd, hc, sizeof tux_cwd);
		}
	}
	if (cwd) strlcpy(tux_cwd, cwd, sizeof tux_cwd);
	char *prog = argv[i];
	char *nargv[1030];
	int k = 0;
	nargv[k++] = (char *)(argv0 ? argv0 : prog);
	for (int j = i + 1; j < argc && k < 1028; j++) nargv[k++] = argv[j];
	nargv[k] = NULL;
	// Gast-Umgebung: wie der Aufrufer, aber PATH nur mit Linux-Ordnern, wenn der Aufrufer keinen gesetzt hat
	// (TUX_* gehört tux)
	char *genv[4096];
	int ne = 0, have_path = 0;
	for (char **e = environ; *e && ne < 4090; e++) {
		// TUX_TRACE, TUX_TRACE_ARG, TUX_LOG und TUX_DUMP bleiben: Kinder des Programms (über execve) sollen ebenso protokollieren
		if (!strncmp(*e, "TUX_", 4) && strncmp(*e, "TUX_TRACE", 9) && strncmp(*e, "TUX_LOG=", 8) && strncmp(*e, "TUX_DUMP=", 9)) continue;
		if (!strncmp(*e, "PATH=", 5)) have_path = 1;
		genv[ne++] = *e;
	}
	(void)have_path;
	genv[ne] = NULL;
	if (!strchr(prog, '/')) {
		// Name ohne Pfad: in den Linux-Ordnern suchen
		static const char *dirs[] = {"/usr/local/bin", "/usr/bin", "/bin", "/usr/local/sbin", "/usr/sbin", "/sbin"};
		static char found[PATH_MAX];
		for (size_t d = 0; d < sizeof dirs / sizeof *dirs; d++) {
			char gp[PATH_MAX], h[PATH_MAX];
			snprintf(gp, sizeof gp, "%s/%s", dirs[d], prog);
			if (tux_resolve(-100, gp, 1, h, NULL) == 0 && access(h, X_OK) == 0) {
				strlcpy(found, gp, sizeof found);
				prog = found;
				break;
			}
		}
	}
	int r = tux_exec(prog, nargv, genv, 0);
	fprintf(stderr, "tux: %s: %s\n", prog, tux_errstr(-r));
	return 127;
}
