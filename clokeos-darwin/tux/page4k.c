// 4-KiB-Seiten für Linux-Programme auf einem Darwin-Kern mit 16-KiB-Seiten (nur tux-low, docs/android-apps.md).
//
// Androids ART ist fest auf 4096 Byte übersetzt und bricht sonst beim Start ab, und viele Bibliotheken in APKs haben Segmente, die
// nur auf 4 KiB ausgerichtet sind. Darwin kann Rechte nur je 16 KiB vergeben. Diese Datei merkt sich für jede "gemischte"
// Darwin-Seite den Zustand ihrer vier Linux-Seiten (belegt, Rechte); die Darwin-Seite bekommt die Vereinigung der Rechte und
// wird erst freigegeben, wenn keine der vier mehr belegt ist. Seiten ohne Eintrag sind einheitlich, dort gilt, was Darwin sagt.
//
// Grenzen: Eine Schutzseite von 4 KiB neben beschreibbaren Daten in derselben Darwin-Seite löst keinen Fehler aus; geteilte
// beschreibbare Dateiabbildungen gehen nur auf 16 KiB ausgerichtet.
//
// Neuere PureDarwin-Kerne geben einem Programm mit kleiner Seite 0, also tux-low, selbst 4-KiB-Seiten. H ist darum die Seite, die der
// Prozess wirklich hat: Dann ist jede Darwin-Seite genau eine Linux-Seite, und keine ist gemischt.
#include "tux.h"
#ifdef TUX_P4K
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define G 4096UL                      // Linux-Seite
#define H ((uint64_t)tux_page)        // Darwin-Seite: 16 KiB oder 4 KiB
#define HMAX 16384UL
#define N ((int)(H / G))              // Linux-Seiten je Darwin-Seite
#define ON 8                          // belegt; die unteren drei Bit sind PROT_READ/WRITE/EXEC
#define DOWN(x, a) ((uint64_t)(x) & ~((a) - 1))
#define UP(x, a) DOWN((uint64_t)(x) + (a) - 1, a)

typedef struct ent { uint64_t page; struct ent *next; uint8_t sub[4]; } ent;
#define NB 4096
static ent *tab[NB], *freelist;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
void tux_p4k_after_fork(void) { pthread_mutex_init(&mu, NULL); }

static ent **slot(uint64_t page)
{
	ent **p = &tab[(page / H * 0x9E3779B97F4A7C15ULL) >> 52];
	while (*p && (*p)->page != page) p = &(*p)->next;
	return p;
}
static void drop(uint64_t page)
{
	ent **p = slot(page), *e = *p;
	if (e) { *p = e->next; e->next = freelist; freelist = e; }
}
static void drop_range(uint64_t a, uint64_t b)
{
	if ((b - a) / H > NB) {          // großer Bereich: lieber die Tabelle durchgehen
		for (int i = 0; i < NB; i++)
			for (ent **p = &tab[i]; *p;) {
				ent *e = *p;
				if (e->page >= a && e->page < b) { *p = e->next; e->next = freelist; freelist = e; }
				else p = &e->next;
			}
		return;
	}
	for (; a < b; a += H) drop(a);
}
// Rechte einer Darwin-Seite, -1 wenn dort nichts liegt
static int host_prot(uint64_t page)
{
	mach_vm_address_t a = page;
	mach_vm_size_t s = 0;
	vm_region_basic_info_data_64_t in;
	mach_msg_type_number_t c = VM_REGION_BASIC_INFO_COUNT_64;
	mach_port_t o = MACH_PORT_NULL;
	if (mach_vm_region(mach_task_self(), &a, &s, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&in, &c, &o) != KERN_SUCCESS || a > page) return -1;
	return in.protection & 7;
}
static ent *entry(uint64_t page, int create_empty)
{
	ent **p = slot(page);
	if (*p) return *p;
	int pr = host_prot(page);
	if (pr < 0 && !create_empty) return NULL;
	ent *e = freelist;
	if (e) freelist = e->next;
	else {
		ent *m = mmap(NULL, H, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);   // kein malloc: läuft im Signalhandler
		if (m == MAP_FAILED) return NULL;
		for (size_t i = 1; i < H / sizeof *m; i++) { m[i].next = freelist; freelist = &m[i]; }
		e = m;
	}
	e->page = page;
	memset(e->sub, pr < 0 ? 0 : ON | pr, 4);
	e->next = *p;
	*p = e;
	return e;
}
// Darwin-Seite auf Rechte setzen. Schreiben und Ausführen zugleich gibt es auf arm64 nur mit MAP_JIT: dann Inhalt umziehen
static int set_prot(uint64_t page, int prot)
{
	if (mprotect((void *)page, H, prot) == 0) return 0;
	if ((prot & (PROT_WRITE | PROT_EXEC)) != (PROT_WRITE | PROT_EXEC)) return -1;
	static uint8_t save[HMAX];          // unter mu
	if (mprotect((void *)page, H, PROT_READ) != 0) return -1;
	memcpy(save, (void *)page, H);
	munmap((void *)page, H);
	void *p = mmap((void *)page, H, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_JIT, -1, 0);
	if (p != (void *)page) {         // Platz weg oder kein MAP_JIT: wenigstens die Daten retten
		if (tux_trace) fprintf(stderr, "tux: page4k: keine RWX-Seite bei %llx\n", (unsigned long long)page);
		if (p != MAP_FAILED) munmap(p, H);
		p = mmap((void *)page, H, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
		if (p == MAP_FAILED) return -1;
	}
	memcpy((void *)page, save, H);
	__builtin___clear_cache((char *)page, (char *)page + H);
	return 0;
}
static int apply(ent *e)
{
	int u = 0;
	for (int i = 0; i < N; i++) u |= e->sub[i];
	uint64_t page = e->page;
	if (!u) { drop(page); return munmap((void *)page, H); }
	int r = set_prot(page, u & 7);
	if (r == 0) tux_touch((void *)page, H, u & 7);
	int mixed = 0;
	for (int i = 1; i < N; i++) mixed |= e->sub[i] != e->sub[0];
	if (!mixed) drop(page);
	return r;
}
static int subs(uint64_t page, uint64_t a, uint64_t b, int *last)   // erste und letzte Linux-Seite von [a, b) in page
{
	*last = b >= page + H ? N : (int)((b - page) / G);
	return a <= page ? 0 : (int)((a - page) / G);
}

// [a, b) freigeben (4 KiB genau)
static int unmap(uint64_t a, uint64_t b)
{
	uint64_t f = UP(a, H), l = DOWN(b, H);
	int r = 0;
	if (f < l) { drop_range(f, l); r = munmap((void *)f, l - f); }
	for (int k = 0; k < 2; k++) {
		uint64_t page = k ? l : DOWN(a, H);
		if (k ? (b == l || l < f || l == DOWN(a, H)) : a == f) continue;   // kein Rand oder derselbe wie vorn
		ent *e = entry(page, 0);
		if (!e) continue;
		int last, i = subs(page, a, b, &last);
		for (; i < last; i++) e->sub[i] = 0;
		r |= apply(e);
	}
	return r;
}
long tux_p4k_munmap(uint64_t a, uint64_t len)
{
	if (a & (G - 1) || !len) return -tux_errno(EINVAL);
	pthread_mutex_lock(&mu);
	int r = unmap(a, UP(a + len, G)), e = errno;
	pthread_mutex_unlock(&mu);
	return r ? -tux_errno(e) : 0;
}

static int protect(uint64_t a, uint64_t b, int prot)
{
	int r = 0;
	uint64_t run = 0;                // Lauf einheitlicher ganzer Seiten: ein mprotect
	for (uint64_t page = DOWN(a, H); page < b; page += H) {
		int last, i = subs(page, a, b, &last), whole = i == 0 && last == N;
		if (whole && !*slot(page)) { if (!run) run = page; if (page + H < b) continue; page += H; }
		if (run) {
			uint64_t end = whole && page >= b ? page : page;
			if (mprotect((void *)run, end - run, prot) != 0) {
				if ((prot & 6) == 6) for (uint64_t q = run; q < end; q += H) r |= set_prot(q, prot);
				else r = -1;
			} else tux_touch((void *)run, end - run, prot);
			run = 0;
			if (page >= b) break;
		}
		ent *e = entry(page, 0);
		if (!e) { errno = ENOMEM; r = -1; continue; }
		for (; i < last; i++) if (e->sub[i]) e->sub[i] = ON | prot;
		r |= apply(e);
	}
	return r;
}
long tux_p4k_mprotect(uint64_t a, uint64_t len, int prot)
{
	if (a & (G - 1)) return -tux_errno(EINVAL);
	uint64_t b = UP(a + len, G);
	prot &= 7;
	pthread_mutex_lock(&mu);
	if (prot & PROT_EXEC) {          // Code, der erst jetzt ausführbar wird, umschreiben
		protect(a, b, PROT_READ | PROT_WRITE);
		tux_patch_range((void *)a, b - a);
	}
	int r = protect(a, b, prot), e = errno;
	pthread_mutex_unlock(&mu);
	return r ? -tux_errno(e) : 0;
}

// Linux-Seiten [a, b) innerhalb einer Darwin-Seite neu belegen: leer oder mit Dateiinhalt
static long fill(uint64_t a, uint64_t b, int prot, int flags, int fd, int64_t off)
{
	uint64_t page = DOWN(a, H);
	ent *e = entry(page, 1);
	if (!e) return -tux_errno(ENOMEM);
	int used = 0, u = 0, last, i = subs(page, a, b, &last);
	for (int k = 0; k < N; k++) { used |= e->sub[k]; u |= e->sub[k] & 7; }
	if (!used) {
		if (mmap((void *)page, H, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) == MAP_FAILED) { int er = errno; drop(page); return -tux_errno(er); }
	} else if (set_prot(page, PROT_READ | PROT_WRITE | (u & PROT_EXEC)) != 0) return -tux_errno(errno);
	memset((void *)a, 0, b - a);
	if (!(flags & 0x20)) {
		size_t got = 0;
		while (got < b - a) {
			ssize_t n = pread(fd, (char *)a + got, b - a - got, off + got);
			if (n < 0) return -tux_errno(errno);
			if (!n) break;
			got += n;
		}
		if (prot & PROT_EXEC) tux_patch_file(fd, (uint64_t)off, (void *)a, got);
	}
	for (; i < last; i++) e->sub[i] = ON | (prot & 7);
	return apply(e) ? -tux_errno(errno) : 0;
}
static int range_free(uint64_t a, uint64_t b)
{
	for (uint64_t page = DOWN(a, H); page < b; page += H) {
		ent *e = *slot(page);
		if (!e) { if (host_prot(page) >= 0) return 0; continue; }
		int last, i = subs(page, a, b, &last);
		for (; i < last; i++) if (e->sub[i]) return 0;
	}
	return 1;
}

long tux_p4k_mmap(uint64_t addr, uint64_t len, int prot, int flags, int fd, int64_t off)
{
	if (!len || off & (G - 1)) return -tux_errno(EINVAL);
	len = UP(len, G);
	int file = !(flags & 0x20), shw = file && (flags & 1) && (prot & PROT_WRITE);
	long r;
	pthread_mutex_lock(&mu);
	if (flags & 0x100000) {          // MAP_FIXED_NOREPLACE
		if (!range_free(addr, UP(addr + len, G))) { r = -tux_errno(EEXIST); goto out; }
		flags = (flags & ~0x100000) | 0x10;
	}
	if (!(flags & 0x10)) {           // Adresse frei wählbar: ganze Darwin-Seiten, am Ende womöglich unbelegte Linux-Seiten
		r = tux_host_mmap(UP(addr, H), len, prot, flags, fd, off);
		if (r > 0 || r < -4095) {
			drop_range((uint64_t)r, UP((uint64_t)r + len, H));
			uint64_t end = (uint64_t)r + len;
			if (end & (H - 1)) {
				ent *e = entry(DOWN(end, H), 1);
				if (e) for (int i = 0; i < N; i++) e->sub[i] = DOWN(end, H) + i * G < end ? ON | (prot & 7) : 0;
			}
		}
		goto out;
	}
	if (addr & (G - 1)) { r = -tux_errno(EINVAL); goto out; }
	uint64_t b = addr + len, f = UP(addr, H), l = DOWN(b, H);
	if (shw) {                       // muss Darwin selbst abbilden, das geht nur ausgerichtet
		if (addr & (H - 1) || off & (H - 1) || (b != l && !range_free(b, l + H))) {
			if (tux_trace) {
				char fn[1024] = "?";
				fcntl(fd, F_GETPATH, fn);
				fprintf(stderr, "tux: page4k: geteilte Abbildung bei %llx+%llx, Versatz %llx nicht möglich (%s)\n", (unsigned long long)addr, (unsigned long long)len, (unsigned long long)off, fn);
			}
			r = -tux_errno(EINVAL); goto out;
		}
		r = tux_host_mmap(addr, len, prot, flags, fd, off);
		if (r > 0) {
			drop_range(addr, UP(b, H));
			if (b != l) { ent *e = entry(l, 0); for (int i = 0; e && i < N; i++) if (l + i * G >= b) e->sub[i] = 0; }
		}
		goto out;
	}
	r = 0;
	if (f > l || (f == l && (addr != f || b != l) && DOWN(addr, H) == DOWN(b - 1, H))) r = fill(addr, b, prot, flags, fd, off);
	else {
		if (addr != f) r = fill(addr, f, prot, flags, fd, off);
		if (r == 0 && f < l) {
			drop_range(f, l);
			r = tux_host_mmap(f, l - f, prot, flags, fd, off + (int64_t)(f - addr));
			if (r > 0 && (uint64_t)r != f) { munmap((void *)r, l - f); r = -tux_errno(ENOMEM); }   // MAP_JIT nimmt die Adresse nur als Wunsch
			if (r > 0) r = 0;
		}
		if (r == 0 && b != l) r = fill(l, b, prot, flags, fd, off + (int64_t)(l - addr));
	}
	if (r == 0) r = (long)addr;
out:
	pthread_mutex_unlock(&mu);
	return r;
}

// MADV_DONTNEED muss privaten Speicher leeren: ART verlässt sich beim Aufräumen des Heaps darauf
long tux_p4k_dontneed(uint64_t a, uint64_t len)
{
	if (a & (G - 1)) return -tux_errno(EINVAL);
	uint64_t b = UP(a + len, G);
	pthread_mutex_lock(&mu);
	for (uint64_t page = DOWN(a, H); page < b;) {
		int last, i = subs(page, a, b, &last), pr;
		ent *e = *slot(page);
		if (!e && i == 0 && last == N && (pr = host_prot(page)) >= 0 && !(pr & PROT_EXEC)) {
			uint64_t end = page + H;
			while (end + H <= b && !*slot(end) && host_prot(end) == pr) end += H;
			mmap((void *)page, end - page, pr, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0);
			page = end;
			continue;
		}
		if (!e && host_prot(page) < 0) { page += H; continue; }
		e = entry(page, 0);
		for (; e && i < last; i++) if ((e->sub[i] & (ON | PROT_WRITE)) == (ON | PROT_WRITE)) memset((void *)(page + i * G), 0, G);
		page += H;
	}
	pthread_mutex_unlock(&mu);
	return 0;
}

int tux_p4k_mapped(uint64_t a, uint64_t len)   // alles belegt? (msync, mincore)
{
	int ok = 1;
	pthread_mutex_lock(&mu);
	for (uint64_t page = DOWN(a, H), b = UP(a + (len ? len : 1), G); page < b && ok; page += H) {
		ent *e = *slot(page);
		if (!e) { ok = host_prot(page) >= 0; continue; }
		int last, i = subs(page, DOWN(a, G), b, &last);
		for (; i < last; i++) if (!e->sub[i]) ok = 0;
	}
	pthread_mutex_unlock(&mu);
	return ok;
}

long tux_p4k_mremap(uint64_t a, uint64_t os, uint64_t ns, int flags, uint64_t to)
{
	os = UP(os, G); ns = UP(ns, G);
	if (a & (G - 1) || !ns) return -tux_errno(EINVAL);
	if (!tux_p4k_mapped(a, os ? os : G)) return -tux_errno(EFAULT);
	if (!(flags & 2)) {
		if (ns <= os) { if (ns < os) tux_p4k_munmap(a + ns, os - ns); return (long)a; }
		if (!(flags & 1)) {
			long r = tux_p4k_mmap(a + os, ns - os, PROT_READ | PROT_WRITE, 0x100022, -1, 0);
			return r == (long)(a + os) ? (long)a : -tux_errno(ENOMEM);
		}
	}
	int pr = host_prot(DOWN(a, H));
	long p = tux_p4k_mmap(flags & 2 ? to : 0, ns, PROT_READ | PROT_WRITE, flags & 2 ? 0x32 : 0x22, -1, 0);
	if (p < 0 && p > -4096) return p;
	memcpy((void *)p, (void *)a, os < ns ? os : ns);
	if (pr >= 0 && pr != (PROT_READ | PROT_WRITE)) tux_p4k_mprotect((uint64_t)p, ns, pr);
	tux_p4k_munmap(a, os);
	return p;
}
#endif
