// tux – Threads des Linux-Programms: jeder Linux-Thread ist ein Darwin-pthread. Hier liegen die Thread-Tabelle,
// futex (Wartelisten mit Bedingungsvariablen), das Beenden eines Threads und tgkill.
#include "tux.h"
#include <errno.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t tl = PTHREAD_MUTEX_INITIALIZER;   // schützt die Thread-Liste
static tux_thr *threads;
static int nthreads, next_tid;
static __thread tux_thr *self;

tux_thr *tux_cur(void) { return self; }

static void add_thread(tux_thr *t)
{
	pthread_mutex_lock(&tl);
	t->next = threads;
	threads = t;
	nthreads++;
	pthread_mutex_unlock(&tl);
}

// Zustand eines Threads für /proc/self/task/<tid>/stat: R, S oder 0 (gibt es nicht)
char tux_thread_state(int tid)
{
	char c = 0;
	pthread_mutex_lock(&tl);
	for (tux_thr *t = threads; t; t = t->next) {
		if (t->tid != tid) continue;
		struct thread_basic_info bi;
		mach_msg_type_number_t n = THREAD_BASIC_INFO_COUNT;
		c = 'R';
		if (t->pt && thread_info(pthread_mach_thread_np(t->pt), THREAD_BASIC_INFO, (thread_info_t)&bi, &n) == KERN_SUCCESS && bi.run_state != TH_STATE_RUNNING) c = 'S';
		break;
	}
	pthread_mutex_unlock(&tl);
	return c;
}

void tux_threads_init(void)
{
	self = calloc(1, sizeof *self);
	self->tid = getpid();
	self->ldt_idx = -1;
	self->pt = pthread_self();
	next_tid = self->tid + 1;
	add_thread(self);
}

// Im Kind nach fork(): nur der aufrufende Thread lebt weiter
int tux_pdeath_sig, tux_forked;
__thread int tux_pdeath_vf;
static pid_t pdeath_parent;

// Darwin kennt kein solches Signal. Einmal je Sekunde nach dem Elternprozess sehen: ein kqueue ginge ohne Warten, sein
// Deskriptor wäre aber für das Programm sichtbar, und close_range schlösse ihn.
static void *pdeath_thread(void *arg)
{
	(void)arg;
	while (getppid() == pdeath_parent) sleep(1);
	int s = tux_pdeath_sig ? tux_sig_l2d(tux_pdeath_sig) : 0;
	if (s > 0) kill(getpid(), s);
	return NULL;
}

void tux_pdeath_start(int sig, pid_t parent)
{
	static int running;
	tux_pdeath_sig = sig;
	if (!sig || running) return;
	running = 1;
	pdeath_parent = parent;
	sigset_t all, old;
	sigfillset(&all);
	pthread_sigmask(SIG_SETMASK, &all, &old);
	pthread_t t;
	if (!pthread_create(&t, NULL, pdeath_thread, NULL)) pthread_detach(t);
	pthread_sigmask(SIG_SETMASK, &old, NULL);
}

long tux_pdeath_set(int sig)
{
	if (sig < 0 || sig > 64) return -tux_errno(EINVAL);
	// nach fork folgt fast immer execve, dort beginnt die Wache; ohne execve bleibt es dann ohne Wirkung
	if (tux_forked) tux_pdeath_sig = sig;
	else tux_pdeath_start(sig, getppid());
	return 0;
}

void tux_threads_after_fork(void)
{
#ifdef TUX_P4K
	tux_p4k_after_fork();
#endif
	tux_gs_after_fork();
	tux_forked = 1;
	tux_pdeath_sig = 0;
	tux_fork_child = 1;   // tux.c: Rückkehr aus dem Handler ohne sigreturn
	tux_sock_after_fork();   // sock.c: festgehaltene Socket-Kopien
	pthread_mutex_init(&tl, NULL);
	self->tid = getpid();
	self->next = NULL;
	threads = self;
	nthreads = 1;
	next_tid = self->tid + 1;
}

tux_thr *tux_thread_new(void)
{
	tux_thr *t = calloc(1, sizeof *t);
	pthread_mutex_lock(&tl);
	t->tid = next_tid++;
	t->ldt_idx = -1;
	if (self) t->rt_mask = self->rt_mask;
	pthread_mutex_unlock(&tl);
	return t;
}

// Erste Handlung im neuen pthread
void tux_thread_attach(tux_thr *t)
{
	t->pt = pthread_self();
	self = t;
	add_thread(t);
}

// Unter Linux kostet ein Systemaufruf keinen Platz auf dem Stapel des Programms, tux' Handler braucht dort aber ~20 KiB.
// musl-Threads haben nur 128 KiB: lavapipe (LLVM übersetzt Shader in einem Thread) lief über den Stapel hinaus, und XNU
// beendet einen Prozess ohne Platz für den Signalrahmen wortlos mit SIGILL. Darum bekommt jeder Thread einen Signalstapel.
#define THR_ALTSZ (256 << 10)
void tux_thread_altstack(tux_thr *t)
{
	void *m = mmap(NULL, THR_ALTSZ, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	if (m == MAP_FAILED) return;   // dann wie der Hauptthread auf dem Gaststapel
	stack_t ss = {.ss_sp = m, .ss_size = THR_ALTSZ, .ss_flags = 0};
	if (sigaltstack(&ss, NULL)) { munmap(m, THR_ALTSZ); return; }
	t->altstack = m;
}

static void thread_finish(void *arg)
{
	tux_thr *t = arg;
	if (t->clear_tid) {
		__atomic_store_n((uint32_t *)t->clear_tid, 0, __ATOMIC_SEQ_CST);
		tux_futex((uint32_t *)t->clear_tid, 1, INT_MAX, NULL, NULL, 0);
	}
#ifdef TUX_P4K
	if (t->defer_len) tux_p4k_munmap(t->defer_addr, t->defer_len);
#else
	if (t->defer_len) munmap((void *)t->defer_addr, t->defer_len);
#endif
	tux_tls_free();
#ifdef TUX_ARM64
	extern void tux_x18_free(void);
	tux_x18_free();
#endif
	if (t->vf) tux_vfork_end(t);   // vfork-Kind: Elternprozess weiterlaufen lassen (Gaststapel wird nicht mehr benutzt)
	if (t->altstack) {   // hier läuft schon alles auf dem Stapel des pthreads
		stack_t ss = {.ss_flags = SS_DISABLE};
		sigaltstack(&ss, NULL);
		munmap(t->altstack, THR_ALTSZ);
	}
	free(t);
	pthread_exit(NULL);
}

extern void tux_on_stack(void (*fn)(void *), void *arg, void *sp) __attribute__((noreturn));

// Linux-`exit`: beendet nur diesen Thread; der letzte beendet den Prozess. Der Rest läuft auf dem Stapel des
// pthreads, weil der Stapel des Gastes nach dem Löschen von clear_tid schon von pthread_join freigegeben sein kann.
void tux_thread_exit(int code)
{
	tux_thr *t = self;
	pthread_mutex_lock(&tl);
	for (tux_thr **p = &threads; *p; p = &(*p)->next)
		if (*p == t) { *p = t->next; break; }
	int left = --nthreads;
	pthread_mutex_unlock(&tl);
	if (left <= 0) _exit(code);
	tux_gs_thread_gone();
	if (t->host_sp) tux_on_stack(thread_finish, t, t->host_sp);
	thread_finish(t);
	__builtin_unreachable();
}

// membarrier: jeder andere Thread muss eine Speicherbarriere hinter sich haben. Darwin hat keinen solchen Aufruf; den
// Registerstand eines Threads abzufragen hält ihn an und wirkt genauso (so machen es auch die .NET- und Go-Laufzeiten).
// Ohne den Aufruf schickt musl bei dlopen Signal 34 an alle Threads und wartet auf deren Antwort.
long tux_membarrier(long cmd, long flags)
{
	if (flags) return -tux_errno(EINVAL);
	switch (cmd) {
	case 0: return 1 | 8 | 16;             // Abfrage: GLOBAL, PRIVATE_EXPEDITED, REGISTER_PRIVATE_EXPEDITED
	case 16: return 0;
	case 1: case 8: break;
	default: return -tux_errno(EINVAL);
	}
	thread_act_array_t th;
	mach_msg_type_number_t n = 0;
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	if (task_threads(mach_task_self(), &th, &n) != KERN_SUCCESS) return -tux_errno(ENOMEM);
	thread_t me = mach_thread_self();
	for (mach_msg_type_number_t i = 0; i < n; i++) {
		if (th[i] != me) {
#ifdef TUX_ARM64
			arm_thread_state64_t st;
			mach_msg_type_number_t c = ARM_THREAD_STATE64_COUNT;
			thread_get_state(th[i], ARM_THREAD_STATE64, (thread_state_t)&st, &c);
#else
			x86_thread_state64_t st;
			mach_msg_type_number_t c = x86_THREAD_STATE64_COUNT;
			thread_get_state(th[i], x86_THREAD_STATE64, (thread_state_t)&st, &c);
#endif
		}
		mach_port_deallocate(mach_task_self(), th[i]);
	}
	mach_port_deallocate(mach_task_self(), me);
	vm_deallocate(mach_task_self(), (vm_address_t)th, n * sizeof *th);
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	return 0;
}

long tux_tgkill(long pid, long tid, long sig)
{
	int s = sig ? tux_sig_l2d((int)sig) : 0;
#ifdef TUX_LOW
	int rt = sig > 31 && sig < 65;
	if (rt) { s = tux_rt_carrier((int)sig); if (!s) return 0; }
#endif
	if (sig && s < 0) return -tux_errno(EINVAL);
	if (pid > 0 && pid != getpid()) return kill((pid_t)pid, s) ? -tux_errno(errno) : 0;
	pthread_t pt = 0;
	pthread_mutex_lock(&tl);
	for (tux_thr *t = threads; t; t = t->next)
		if (t->tid == tid) {
			pt = t->pt;
#ifdef TUX_LOW
			if (rt) __atomic_fetch_or(&t->rt_pend, 1ULL << (sig - 1), __ATOMIC_SEQ_CST);
#endif
			break;
		}
	pthread_mutex_unlock(&tl);
	if (!pt) return -tux_errno(ESRCH);
	if (!s) return 0;
	int e = pthread_kill(pt, s);
	return e ? -tux_errno(e) : 0;
}

// ---------------------------------------------------------------------------------------------
// futex
typedef struct waiter {
	uint32_t *addr;
	uint32_t mask;
	int woken;
	pthread_cond_t cv;
	struct waiter *next;
} waiter;
static pthread_mutex_t fm = PTHREAD_MUTEX_INITIALIZER;
static waiter *wq, *wq_tail;

static void wq_remove(waiter *w)
{
	waiter *prev = NULL;
	for (waiter *x = wq; x; prev = x, x = x->next)
		if (x == w) {
			if (prev) prev->next = x->next; else wq = x->next;
			if (wq_tail == w) wq_tail = prev;
			return;
		}
}

static int wake_locked(uint32_t *addr, int n, uint32_t mask)
{
	int c = 0;
	for (waiter *w = wq; w && c < n; w = w->next)
		if (w->addr == addr && !w->woken && (w->mask & mask)) {
			w->woken = 1;
			pthread_cond_signal(&w->cv);
			c++;
		}
	return c;
}

// Futex zwischen Prozessen: Die Warteliste oben kennt nur die eigenen Threads. Liegt das Wort in einer gemeinsamen Abbildung (Xwayland und seine
// Programme gleichen so ihre Bilder ab, DRI3), wartet der Thread stattdessen im Kern, der den Speicher und nicht die Adresse vergleicht.
// Privater Speicher bleibt bei der Liste: Nach einem fork kann sein Kernobjekt wechseln, ein Wecken ginge dann verloren.
extern int __ulock_wait(uint32_t op, void *addr, uint64_t val, uint32_t us);
extern int __ulock_wake(uint32_t op, void *addr, uint64_t val);
#define UL_SHARED   3u            // UL_COMPARE_AND_WAIT_SHARED
#define UL_WAKE_ALL 0x100u
#define UL_NO_ERRNO 0x1000000u    // Fehler als negativer Rückgabewert

static bool in_shared_map(void *addr)
{
	mach_vm_address_t a = (mach_vm_address_t)addr;
	mach_vm_size_t len;
	vm_region_basic_info_data_64_t bi;
	mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64;
	mach_port_t obj;
	return !mach_vm_region(mach_task_self(), &a, &len, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&bi, &n, &obj) &&
	    a <= (mach_vm_address_t)addr && bi.inheritance == VM_INHERIT_SHARE;
}

static long shared_wait(uint32_t *addr, uint32_t val, const struct timespec *rel)
{
	struct timespec now;
	uint64_t end = 0;
	if (rel) {
		clock_gettime(CLOCK_MONOTONIC, &now);
		end = (uint64_t)(now.tv_sec + rel->tv_sec) * 1000000 + (uint64_t)(now.tv_nsec + rel->tv_nsec) / 1000;
	}
	if (__atomic_load_n(addr, __ATOMIC_SEQ_CST) != val) return -tux_errno(EAGAIN);
	for (;;) {
		uint32_t us = 0;
		if (rel) {
			clock_gettime(CLOCK_MONOTONIC, &now);
			uint64_t t = (uint64_t)now.tv_sec * 1000000 + (uint64_t)now.tv_nsec / 1000;
			if (t >= end) return -tux_errno(ETIMEDOUT);
			us = end - t > 1000000000 ? 1000000000 : (uint32_t)(end - t);
		}
		int e = __ulock_wait(UL_SHARED | UL_NO_ERRNO, addr, val, us);
		if (e >= 0) return 0;                       // geweckt, oder der Wert hat sich schon geändert
		if (e == -EFAULT) {                         // Seite gerade nicht da: anfassen und noch einmal
			if (__atomic_load_n(addr, __ATOMIC_SEQ_CST) != val) return 0;
			continue;
		}
		if (e != -ETIMEDOUT && e != -EINTR) return -tux_errno(-e);
	}
}

static int shared_wake(uint32_t *addr, int n, bool all)
{
	int c = 0;
	if (all || n > 64) return __ulock_wake(UL_SHARED | UL_NO_ERRNO | UL_WAKE_ALL, addr, 0) >= 0;
	while (c < n && __ulock_wake(UL_SHARED | UL_NO_ERRNO, addr, 0) >= 0) c++;
	return c;
}

static long futex_wait(uint32_t *addr, uint32_t val, const struct timespec *to, int abs, int clk, uint32_t mask, bool shared)
{
	struct timespec rel;
	if (to) {
		rel = *to;
		if (abs) {
			struct timespec now;
			clock_gettime(clk, &now);
			rel.tv_sec -= now.tv_sec;
			rel.tv_nsec -= now.tv_nsec;
			if (rel.tv_nsec < 0) { rel.tv_nsec += 1000000000L; rel.tv_sec--; }
			if (rel.tv_sec < 0) { rel.tv_sec = 0; rel.tv_nsec = 0; }
		}
	}
	if (shared && in_shared_map(addr)) return shared_wait(addr, val, to ? &rel : NULL);
	waiter w = {addr, mask, 0, PTHREAD_COND_INITIALIZER, NULL};
	pthread_mutex_lock(&fm);
	if (__atomic_load_n(addr, __ATOMIC_SEQ_CST) != val) {
		pthread_mutex_unlock(&fm);
		return -tux_errno(EAGAIN);
	}
	if (wq_tail) wq_tail->next = &w; else wq = &w;
	wq_tail = &w;
	long ret = 0;
	while (!w.woken) {
		int e = to ? pthread_cond_timedwait_relative_np(&w.cv, &fm, &rel) : pthread_cond_wait(&w.cv, &fm);
		if (e == ETIMEDOUT && !w.woken) { ret = -tux_errno(ETIMEDOUT); break; }
	}
	wq_remove(&w);
	pthread_mutex_unlock(&fm);
	pthread_cond_destroy(&w.cv);
	return ret;
}

long tux_futex(uint32_t *uaddr, int op, uint32_t val, const struct timespec *to, uint32_t *uaddr2, uint32_t val3)
{
	int cmd = op & 0x7f;
	bool shared = !(op & 128);   // ohne FUTEX_PRIVATE_FLAG
	switch (cmd) {
	case 0: return futex_wait(uaddr, val, to, 0, CLOCK_MONOTONIC, ~0u, shared);                          // WAIT
	case 9: return futex_wait(uaddr, val, to, 1, (op & 256) ? CLOCK_REALTIME : CLOCK_MONOTONIC, val3, shared);   // WAIT_BITSET
	case 1: case 10: {                                                                           // WAKE, WAKE_BITSET
		pthread_mutex_lock(&fm);
		int c = wake_locked(uaddr, (int)val, cmd == 10 ? val3 : ~0u);
		pthread_mutex_unlock(&fm);
		if (shared && c < (int)val) c += shared_wake(uaddr, (int)val - c, cmd == 10 && val3 != ~0u);
		return c;
	}
	case 3: case 4: {                                                                            // REQUEUE, CMP_REQUEUE
		pthread_mutex_lock(&fm);
		if (cmd == 4 && __atomic_load_n(uaddr, __ATOMIC_SEQ_CST) != val3) {
			pthread_mutex_unlock(&fm);
			return -tux_errno(EAGAIN);
		}
		int c = wake_locked(uaddr, (int)val, ~0u);
		long max = (long)(uintptr_t)to;   // bei REQUEUE steht hier die Höchstzahl
		for (waiter *w = wq; w && max > 0; w = w->next)
			if (w->addr == uaddr && !w->woken) { w->addr = uaddr2; max--; c++; }
		pthread_mutex_unlock(&fm);
		if (shared) c += shared_wake(uaddr, 0, true);   // umhängen kann der Kern nicht: alle wecken, sie prüfen selbst
		return c;
	}
	case 5: {                                                                                    // WAKE_OP
		int opc = (val3 >> 28) & 0xf, cmp = (val3 >> 24) & 0xf;
		int oparg = ((int)(val3 << 8) >> 20), cmparg = ((int)(val3 << 20) >> 20);   // je 12 Bit mit Vorzeichen
		if (opc & 8) { opc &= 7; oparg = 1 << (oparg & 31); }
		uint32_t old, nw;
		do {
			old = __atomic_load_n(uaddr2, __ATOMIC_SEQ_CST);
			switch (opc) {
			case 0: nw = oparg; break;
			case 1: nw = old + oparg; break;
			case 2: nw = old | oparg; break;
			case 3: nw = old & ~oparg; break;
			case 4: nw = old ^ oparg; break;
			default: return -tux_errno(ENOSYS);
			}
		} while (!__atomic_compare_exchange_n(uaddr2, &old, nw, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST));
		pthread_mutex_lock(&fm);
		int c = wake_locked(uaddr, (int)val, ~0u);
		int o = (int)old, hit;
		switch (cmp) {
		case 0: hit = o == cmparg; break;
		case 1: hit = o != cmparg; break;
		case 2: hit = o < cmparg; break;
		case 3: hit = o <= cmparg; break;
		case 4: hit = o > cmparg; break;
		case 5: hit = o >= cmparg; break;
		default: hit = 0;
		}
		if (hit) c += wake_locked(uaddr2, (int)(uintptr_t)to, ~0u);
		pthread_mutex_unlock(&fm);
		if (shared) {
			c += shared_wake(uaddr, (int)val, false);
			if (hit) c += shared_wake(uaddr2, (int)(uintptr_t)to, false);
		}
		return c;
	}
	// Prioritätsvererbende Mutexe (PulseAudio, SDL und andere): der Wert am Futex ist die Thread-ID des Besitzers,
	// Bit 31 heißt "es wartet jemand". Ohne Vererbung der Priorität, aber mit der gleichen Zusage nach außen.
	case 6: case 8: {                                                                            // LOCK_PI, TRYLOCK_PI
		uint32_t me = (uint32_t)tux_cur()->tid;
		for (;;) {
			uint32_t v = 0;
			if (__atomic_compare_exchange_n(uaddr, &v, me, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) return 0;
			if ((v & 0x3fffffff) == me) return -tux_errno(EDEADLK);
			if (cmd == 8) return -tux_errno(EAGAIN);
			if (!(v & 0x80000000u)) {
				if (!__atomic_compare_exchange_n(uaddr, &v, v | 0x80000000u, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) continue;
				v |= 0x80000000u;
			}
			long r = futex_wait(uaddr, v, to, 1, CLOCK_REALTIME, ~0u, !(op & 128));
			if (r == -tux_errno(ETIMEDOUT)) return r;
		}
	}
	case 7: {                                                                                    // UNLOCK_PI
		if ((__atomic_load_n(uaddr, __ATOMIC_SEQ_CST) & 0x3fffffff) != (uint32_t)tux_cur()->tid) return -tux_errno(EPERM);
		__atomic_store_n(uaddr, 0, __ATOMIC_SEQ_CST);
		pthread_mutex_lock(&fm);
		int c = wake_locked(uaddr, 1, ~0u);
		pthread_mutex_unlock(&fm);
		if (shared && !c) shared_wake(uaddr, 1, false);
		return 0;
	}
	default: return -tux_errno(ENOSYS);
	}
}
