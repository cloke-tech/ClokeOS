// Signale: Nummern und Strukturen von Linux auf Darwin abbilden, Handler des Programms aufrufen.
#include "tux.h"
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>

// In welcher Datei liegt pc? Region und ihr Anfang; die erste Region derselben Datei ist die Ladeadresse
static void tux_where(unsigned long long pc)
{
	char fn[1024];
	uint64_t off;
	const char *g = tux_map_find(pc, &off);
	if (g) { fprintf(stderr, "tux:   in %s, Dateiabstand %llx\n", g, (unsigned long long)off); return; }
	if (proc_regionfilename(getpid(), pc, fn, sizeof fn) > 0) {
		mach_vm_address_t a = 0, base = 0;
		mach_vm_size_t sz;
		vm_region_basic_info_data_64_t info;
		mach_msg_type_number_t cnt;
		mach_port_t obj;
		char f2[1024];
		for (;; a += sz) {
			cnt = VM_REGION_BASIC_INFO_COUNT_64;
			if (mach_vm_region(mach_task_self(), &a, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) != KERN_SUCCESS || a > pc) break;
			if (!base && proc_regionfilename(getpid(), a, f2, sizeof f2) > 0 && !strcmp(f2, fn)) base = a;
		}
		fprintf(stderr, "tux:   in %s, Ladeadresse %llx, Abstand %llx\n", fn, (unsigned long long)base, pc - (unsigned long long)base);
	}
}

static const int l2d[65] = {[0] = 0, 1, 2, 3, 4, 5, 6, 10, 8, 9, 30, 11, 31, 13, 14, 15, -1, 20, 19, 17, 18, 21, 22, 16, 24,
    25, 26, 27, 28, 23, -1, 12};

int tux_sig_l2d(int s) { return s > 0 && s < 32 ? l2d[s] : -1; }

int tux_sig_d2l(int s)
{
	for (int i = 1; i < 32; i++) if (l2d[i] == s) return i;
	return s;
}

// Linux-Maske (Bit n-1 = Signal n) -> Darwin; SIGTRAP und SIGILL sind für tux reserviert
void tux_guest_to_host_sigset(uint64_t l, sigset_t *d)
{
	sigemptyset(d);
	for (int i = 1; i < 32; i++) {
		int ds = l2d[i];
		if (ds > 0 && (l >> (i - 1) & 1) && ds != SIGTRAP && ds != SIGILL) sigaddset(d, ds);
	}
}

static uint64_t host_to_guest_set(const sigset_t *d)
{
	uint64_t l = 0;
	for (int i = 1; i < 32; i++) {
		int ds = l2d[i];
		if (ds > 0 && sigismember(d, ds)) l |= 1ULL << (i - 1);
	}
	return l;
}

struct gact { uint64_t handler, flags, mask; };
static struct gact acts[65];
#define L_SA_RESTART 0x10000000

#ifdef TUX_LOW
// Echtzeitsignale (32-64) kennt Darwin nicht. Sie stehen als Bits am Thread, und eines von zwei Darwin-Signalen ohne
// Gegenstück in Linux weckt ihn: SIGEMT, wenn der Handler unterbrochene Aufrufe fortsetzt, sonst SIGINFO.
#define RT_BITS 0xffffffff80000000ULL
int tux_rt_carrier(int sig)
{
	struct gact *g = &acts[sig];
	return g->handler <= 1 ? 0 : g->flags & L_SA_RESTART ? SIGEMT : SIGINFO;
}
void tux_rt_recheck(tux_thr *t)
{
	uint64_t p = __atomic_load_n(&t->rt_pend, __ATOMIC_SEQ_CST) & ~t->rt_mask;
	int c = p ? tux_rt_carrier(__builtin_ctzll(p) + 1) : 0;
	if (c) pthread_kill(pthread_self(), c);
}
static int rt_take(tux_thr *t)   // nächstes zustellbares Signal, 0 = keines
{
	uint64_t p = t ? __atomic_load_n(&t->rt_pend, __ATOMIC_SEQ_CST) & ~t->rt_mask : 0;
	if (!p) return 0;
	int b = __builtin_ctzll(p);
	__atomic_fetch_and(&t->rt_pend, ~(1ULL << b), __ATOMIC_SEQ_CST);
	return b + 1;
}
#endif

long tux_sigprocmask(long how, const uint64_t *set, uint64_t *old, size_t size)
{
	if (size != 8) return -tux_errno(EINVAL);
	sigset_t cur, ns;
	if (pthread_sigmask(SIG_BLOCK, NULL, &cur)) return -tux_errno(EINVAL);
	if (old) *old = host_to_guest_set(&cur);
#ifdef TUX_LOW
	tux_thr *t = tux_cur();
	uint64_t om = t ? t->rt_mask : 0, in = set ? *set & RT_BITS : 0;
	if (old) *old |= om;
#endif
	if (!set) return 0;
	int h;
	switch (how) {
	case 0: h = SIG_BLOCK; break;
	case 1: h = SIG_UNBLOCK; break;
	case 2: h = SIG_SETMASK; break;
	default: return -tux_errno(EINVAL);
	}
	tux_guest_to_host_sigset(*set, &ns);
	if (pthread_sigmask(h, &ns, NULL)) return -tux_errno(EINVAL);
#ifdef TUX_LOW
	if (t) {
		t->rt_mask = how == 0 ? om | in : how == 1 ? om & ~in : in;
		tux_rt_recheck(t);
	}
#endif
	return 0;
}

// Darwin hat sigwait, aber keine Fassung mit Frist: dann alle 10 ms nachsehen, ob ein Signal ansteht
long tux_sigtimedwait(const uint64_t *set, void *info, const struct timespec *to, size_t size)
{
	if (size != 8) return -tux_errno(EINVAL);
	sigset_t w, p;
	tux_guest_to_host_sigset(*set, &w);
	if (to) {
		int64_t left = to->tv_sec * 1000 + to->tv_nsec / 1000000;
		for (;; left -= 10) {
			if (sigpending(&p)) return -tux_errno(errno);
			int hit = 0;
			for (int i = 1; i < 32; i++) hit |= sigismember(&w, i) == 1 && sigismember(&p, i) == 1;
			if (hit) break;
			if (left <= 0) return -tux_errno(EAGAIN);
			usleep(left < 10 ? (useconds_t)left * 1000 : 10000);
		}
	}
	int d = 0, e = sigwait(&w, &d);
	if (e) return -tux_errno(e);
	if (info) { memset(info, 0, 128); *(int32_t *)info = tux_sig_d2l(d); }
	return tux_sig_d2l(d);
}

#define L_SA_SIGINFO 4
#define L_SA_NODEFER 0x40000000
#define L_SA_RESETHAND 0x80000000UL
#define L_SA_NOCLDSTOP 1

struct gcall { uint64_t h; int info, ls; void *lsi, *luc; };
static void guest_handler(void *p)
{
	struct gcall *c = p;
	if (c->info) ((void (*)(int, void *, void *))c->h)(c->ls, c->lsi, c->luc);
	else ((void (*)(int))c->h)(c->ls);
}

#ifdef TUX_ARM64
extern uint64_t tux_x18_stub(uint64_t target, uint64_t v);
#endif
void tux_crash(int sig, siginfo_t *si, void *uc);
#if defined(TUX_LOW) && defined(TUX_X86_64)
// FXSAVE-Bereich im Darwin-Kontext. Threads mit LDT (tux setzt FS so) bekommen den "vollen" Aufbau: zwischen den Registern und
// dem Fließkomma-Teil stehen dort noch ds, es, ss und gsbase, erkennbar nur an der Größe.
static void *host_fxsave(ucontext_t *uc)
{
	size_t n = uc->uc_mcsize;
	int full = n == sizeof(struct __darwin_mcontext64_full) || n == sizeof(struct __darwin_mcontext_avx64_full) || n == sizeof(struct __darwin_mcontext_avx512_64_full);
	return full ? (void *)&((struct __darwin_mcontext64_full *)uc->uc_mcontext)->__fs.__fpu_fcw : (void *)&uc->uc_mcontext->__fs.__fpu_fcw;
}
#endif
__attribute__((used)) void tux_tramp(int dsig, siginfo_t *si, void *uc)
{
#ifdef TUX_ARM64
	// Auch bei asynchronen Signalen setzt Darwins sigreturn x18 auf 0 zurück; Linux-Code (musl dlsym) hält Werte darin.
	// Darum den unterbrochenen Code über den x18-Sprungpunkt fortsetzen (tux_x18_stub, tux.c).
	uint64_t keep18 = uc ? ((ucontext_t *)uc)->uc_mcontext->__ss.__x[18] : 0;
#endif
	int ls = tux_sig_d2l(dsig);
#ifdef TUX_LOW
	tux_thr *rt_t = dsig == SIGEMT || dsig == SIGINFO ? tux_cur() : NULL;
	uint64_t rt_old = rt_t ? rt_t->rt_mask : 0;
	if (dsig == SIGEMT || dsig == SIGINFO) {
		if (!(ls = rt_take(rt_t))) goto done;
		rt_t->rt_mask |= (acts[ls].mask & RT_BITS) | 1ULL << (ls - 1);
	}
#endif
	struct gact g = acts[ls];
	// Linux-siginfo: signo, errno, code, dann je nach Art pid/uid oder Fehleradresse
	struct { int32_t signo, err, code, pad; uint64_t a, b; uint8_t rest[96]; } lsi;
	memset(&lsi, 0, sizeof lsi);
	lsi.signo = ls;
	lsi.code = si ? si->si_code : 0;
	if (si) {
		if (dsig == SIGSEGV || dsig == SIGBUS || dsig == SIGILL || dsig == SIGFPE) lsi.a = (uint64_t)si->si_addr;
		else { lsi.a = (uint32_t)si->si_pid | ((uint64_t)(uint32_t)si->si_uid << 32); }
	}
#ifdef TUX_LOW
	// Registerstand im Aufbau von Linux: ART liest pc, sp und die Register und setzt sie um, um aus einem Zugriff auf null eine
	// NullPointerException zu machen. Auf dem Stapel, weil Handler sich verschachteln.
#ifdef TUX_ARM64
	struct { uint64_t flags, link, ssp, ssfl, sssz, mask[17]; uint64_t fault, x[31], sp, pc, pstate, pad;
		uint32_t magic, size, fpsr, fpcr; uint8_t v[512]; uint32_t end[4]; uint8_t rest[256]; } luc_s __attribute__((aligned(16)));
	_Static_assert(offsetof(typeof(luc_s), fault) == 176 && offsetof(typeof(luc_s), magic) == 464, "ucontext wie in Linux");
#else
	struct { uint64_t flags, link, ssp, ssfl, sssz, r[23], fpregs, res[8], mask[16], fp[64]; } luc_s __attribute__((aligned(16)));
	_Static_assert(offsetof(typeof(luc_s), r) == 40 && offsetof(typeof(luc_s), mask) == 296, "ucontext wie in Linux");
#endif
	void *luc = &luc_s;
	memset(luc, 0, sizeof luc_s);
	_STRUCT_MCONTEXT64 *mc = uc ? ((ucontext_t *)uc)->uc_mcontext : NULL;
	if (mc) {
		luc_s.mask[0] = host_to_guest_set(&((ucontext_t *)uc)->uc_sigmask) | (rt_t ? rt_old : tux_cur() ? tux_cur()->rt_mask : 0);
#ifdef TUX_ARM64
		luc_s.fault = si ? (uint64_t)si->si_addr : 0;
		memcpy(luc_s.x, mc->__ss.__x, 29 * 8);
		luc_s.x[29] = mc->__ss.__fp; luc_s.x[30] = mc->__ss.__lr; luc_s.sp = mc->__ss.__sp; luc_s.pc = mc->__ss.__pc; luc_s.pstate = mc->__ss.__cpsr;
		luc_s.magic = 0x46508001; luc_s.size = 528; luc_s.fpsr = mc->__ns.__fpsr; luc_s.fpcr = mc->__ns.__fpcr;
		memcpy(luc_s.v, mc->__ns.__v, 512);
#else
#define GREGS(X) X(0, r8) X(1, r9) X(2, r10) X(3, r11) X(4, r12) X(5, r13) X(6, r14) X(7, r15) X(8, rdi) X(9, rsi) X(10, rbp) \
	X(11, rbx) X(12, rdx) X(13, rax) X(14, rcx) X(15, rsp) X(16, rip) X(17, rflags)
#define X(i, n) luc_s.r[i] = mc->__ss.__##n;
		GREGS(X)
#undef X
		luc_s.r[19] = mc->__es.__err; luc_s.r[20] = mc->__es.__trapno; luc_s.r[22] = si ? (uint64_t)si->si_addr : 0;   // err, trapno, cr2
		luc_s.fpregs = (uint64_t)luc_s.fp;
		memcpy(luc_s.fp, host_fxsave(uc), sizeof luc_s.fp);   // beide im Aufbau von FXSAVE
#endif
	}
#else
	static __thread uint8_t luc[4096] __attribute__((aligned(16)));
	memset(luc, 0, sizeof luc);
#endif
	if (g.flags & L_SA_RESETHAND && ls < 32) {
		struct sigaction sa;
		memset(&sa, 0, sizeof sa);
		sa.sa_handler = SIG_DFL;
		sigaction(dsig, &sa, NULL);
	}
#ifdef TUX_X86_64
	{
		// Beim Eintritt in den Handler ist FS zurückgesetzt; glibc liest den Stapelschutzwert aus %fs:0x28 (Abstürze bei Adresse 0x28)
		int idx = tux_cur()->ldt_idx;
		if (idx >= 0) {
			unsigned short sel = (unsigned short)((idx << 3) | 7);
			__asm__ volatile("mov %0, %%fs" :: "r"(sel));
		}
	}
#endif
	// TUX_CRASH=1: Absturzbericht von tux, bevor das Programm (ART, Breakpad) den Fehler selbst abfängt
	if ((dsig == SIGSEGV || dsig == SIGBUS) && uc && getenv("TUX_CRASH")) tux_crash(dsig, si, uc);
	if (tux_trace && (dsig == SIGSEGV || dsig == SIGBUS || dsig == SIGFPE) && uc) {
		ucontext_t *u = uc;
#ifdef TUX_ARM64
		unsigned long long pc = u->uc_mcontext->__ss.__pc;
#else
		unsigned long long pc = u->uc_mcontext->__ss.__rip;
#endif
		fprintf(stderr, "tux: Signal %d an den Handler des Programms (Adresse %p, pc=%llx)\n", dsig, si ? si->si_addr : NULL, pc);
		tux_where(pc);
#ifdef TUX_ARM64
		for (int r = 0; r < 29; r++)   // Register und, falls Zeiger in Abbildungen, wohin sie zeigen
			fprintf(stderr, "tux:   x%d=%llx%s\n", r, u->uc_mcontext->__ss.__x[r], "");
		fprintf(stderr, "tux:   x29=%llx x30=%llx sp=%llx\n", u->uc_mcontext->__ss.__fp, u->uc_mcontext->__ss.__lr, u->uc_mcontext->__ss.__sp);
#endif
	}
	if (g.handler > 1) {
		struct gcall c = {g.handler, g.flags & L_SA_SIGINFO, ls, &lsi, luc};
		tux_gs_guest_call(guest_handler, &c);   // mit der GS-Basis des Gastes (gs.c)
	}
#ifdef TUX_LOW
	if (mc && g.handler > 1) {
		sigset_t ns;
		tux_guest_to_host_sigset(luc_s.mask[0], &ns);
		((ucontext_t *)uc)->uc_sigmask = ns;
#ifdef TUX_ARM64
		memcpy(mc->__ss.__x, luc_s.x, 29 * 8);
		mc->__ss.__fp = luc_s.x[29]; mc->__ss.__lr = luc_s.x[30]; mc->__ss.__sp = luc_s.sp; mc->__ss.__pc = luc_s.pc;
		mc->__ss.__cpsr = (uint32_t)luc_s.pstate;
		mc->__ns.__fpsr = luc_s.fpsr; mc->__ns.__fpcr = luc_s.fpcr;
		memcpy(mc->__ns.__v, luc_s.v, 512);
		keep18 = mc->__ss.__x[18];
#else
#define X(i, n) mc->__ss.__##n = luc_s.r[i];
		GREGS(X)
#undef X
		memcpy(host_fxsave(uc), luc_s.fp, sizeof luc_s.fp);
#endif
	}
	if (rt_t) { rt_t->rt_mask = mc ? luc_s.mask[0] & RT_BITS : rt_old; tux_rt_recheck(rt_t); }
done:;
#endif
#ifdef TUX_ARM64
	if (keep18 && uc) {
		_STRUCT_ARM_THREAD_STATE64 *ss = &((ucontext_t *)uc)->uc_mcontext->__ss;
		if (ss->__x[18] == keep18) ss->__pc = tux_x18_stub(ss->__pc, keep18);   // x18 ist im Kontext erhalten, geht aber beim Rücksprung verloren
	}
#endif
}

#ifdef TUX_ARM64
__thread struct tux_ring { uint64_t pc, x8, x0, x1; uint16_t imm; } tux_ring[32];
__thread unsigned tux_ring_n;
#endif
__attribute__((used)) void tux_crash(int sig, siginfo_t *si, void *uc)
{
	ucontext_t *u = uc;
#ifdef TUX_ARM64
	unsigned long long pc = u->uc_mcontext->__ss.__pc, lr = u->uc_mcontext->__ss.__lr, sp = u->uc_mcontext->__ss.__sp;
#else
	unsigned long long pc = u->uc_mcontext->__ss.__rip, lr = 0, sp = u->uc_mcontext->__ss.__rsp;
#endif
	fprintf(stderr, "tux: Programm abgestürzt (Signal %d, Adresse %p, pc=%llx lr=%llx sp=%llx, code %d, von pid %d)\n", sig,
	    si->si_addr, pc, lr, sp, si->si_code, (int)si->si_pid);
	tux_where(pc);
	{   // Region von pc mit Schutzbits (anonymer Code = JIT) und der Befehl dort, dazu die Region von lr
		unsigned long long probe[3] = {pc, lr, sp - 16};
		for (int k = 0; k < 3; k++) {
			if (!probe[k]) continue;
			mach_vm_address_t a = probe[k];
			mach_vm_size_t sz = 0;
			vm_region_basic_info_data_64_t info;
			mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64;
			mach_port_t obj;
			if (mach_vm_region(mach_task_self(), &a, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj) == KERN_SUCCESS)
				fprintf(stderr, "tux:   %s %llx liegt %s%llx-%llx prot=%d max=%d%s\n", k == 2 ? "sp" : k ? "lr" : "pc", probe[k], a <= probe[k] ? "in " : "vor ",
				    (unsigned long long)a, (unsigned long long)(a + sz), info.protection, info.max_protection, info.shared ? " shared" : "");
		}
#ifdef TUX_ARM64
		{   // Rücksprungadressen entlang der Rahmenzeiger des Programms
			uint64_t *fp = (uint64_t *)u->uc_mcontext->__ss.__fp;
			fprintf(stderr, "tux:   x30 in %s\n", ({ uint64_t o; const char *g = tux_map_find(u->uc_mcontext->__ss.__lr, &o); g ? g : "?"; }));
			for (int k = 0; k < 8 && fp && !((uintptr_t)fp & 7) && (uintptr_t)fp > 0x100000000UL; k++) {
				uint64_t o = 0, ret = fp[1];
				const char *g = tux_map_find(ret, &o);
				fprintf(stderr, "tux:   Rahmen %d: %llx in %s +%llx\n", k, (unsigned long long)ret, g ? g : "?", (unsigned long long)o);
				if (!g) tux_where(ret);
				fp = (uint64_t *)fp[0];
			}
		}
#endif
#ifdef TUX_ARM64
		{   // Stapel nach Rücksprungadressen in ausführbaren Regionen absuchen (Rahmenzeiger sind bei Linux-Code unzuverlässig)
			uint64_t *sp0 = (uint64_t *)u->uc_mcontext->__ss.__sp;
			int shown = 0;
			for (int k = 0; k < 400 && shown < 14; k++) {
				uint64_t v = sp0[k];
				if (v < 0x100000000ULL || v > 0x7fffffffffffULL || (v & 3)) continue;
				mach_vm_address_t a2 = v; mach_vm_size_t sz = 0; vm_region_basic_info_data_64_t inf; mach_msg_type_number_t c2 = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t o2;
				if (mach_vm_region(mach_task_self(), &a2, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&inf, &c2, &o2) != KERN_SUCCESS || a2 > v || !(inf.protection & VM_PROT_EXECUTE)) continue;
				uint64_t o = 0; const char *g = tux_map_find(v, &o);
				fprintf(stderr, "tux:   Stapel[%d] %llx in %s +%llx\n", k, (unsigned long long)v, g ? g : "?", (unsigned long long)o);
				shown++;
			}
		}
#endif
#ifdef TUX_ARM64
		for (unsigned k = 0; k < 32; k++) {   // die letzten Haltepunkte, ältester zuerst
			struct tux_ring *e = &tux_ring[(tux_ring_n + k) & 31];
			if (e->pc) fprintf(stderr, "tux:   brk %04x pc=%llx x8=%llu x0=%llx x1=%llx\n", e->imm, (unsigned long long)e->pc, (unsigned long long)e->x8, (unsigned long long)e->x0, (unsigned long long)e->x1);
		}
#endif
#ifdef TUX_ARM64
		for (int r = 0; r < 29; r += 1)
			if (r < 3 || r == 7 || r == 14 || r == 18) fprintf(stderr, "tux:   x%d=%llx\n", r, u->uc_mcontext->__ss.__x[r]);
#endif
#ifdef TUX_ARM64
		if (pc && !(pc & 3)) fprintf(stderr, "tux:   Befehl bei pc: %08x\n", *(uint32_t *)pc);
#endif
	}
	signal(sig, SIG_DFL);
	raise(sig);
}

void tux_signals_init(void)
{
	struct sigaction sa;
	memset(&sa, 0, sizeof sa);
#ifdef TUX_X86_64
	extern void tux_gs_crash(int, siginfo_t *, void *);
	sa.sa_sigaction = tux_gs_crash;
#else
	sa.sa_sigaction = tux_crash;
#endif
	sa.sa_flags = SA_SIGINFO | SA_NODEFER | SA_ONSTACK;   // sonst endet ein Stapelüberlauf im Thread ohne jede Meldung
	sigaction(SIGSEGV, &sa, NULL);
	sigaction(SIGBUS, &sa, NULL);
}

long tux_sigaction(long sig, const void *actp, void *oldp, size_t size)
{
	if (size != 8 || sig <= 0 || sig > 64) return -tux_errno(EINVAL);
	int ds = tux_sig_l2d((int)sig);
#ifdef TUX_LOW
	if (sig > 31) {   // Echtzeitsignale kennt Darwin nicht; siehe tux_rt_carrier
		const uint64_t *a = actp;
#ifdef TUX_ARM64
		const int mi = 2;
#else
		const int mi = 3;   // vor der Maske steht hier der restorer
#endif
		if (oldp) { ((uint64_t *)oldp)[0] = acts[sig].handler; ((uint64_t *)oldp)[1] = acts[sig].flags; ((uint64_t *)oldp)[mi] = acts[sig].mask; }
		if (a) {
			acts[sig] = (struct gact){a[0], a[1], a[mi]};
			struct sigaction sa;
			memset(&sa, 0, sizeof sa);
#ifdef TUX_X86_64
			extern void tux_gs_tramp(int, siginfo_t *, void *);
			sa.sa_sigaction = tux_gs_tramp;
#else
			sa.sa_sigaction = tux_tramp;
#endif
			for (int k = 0; k < 2; k++) {
				sa.sa_flags = SA_SIGINFO | (k ? 0 : SA_RESTART);
				sigaction(k ? SIGINFO : SIGEMT, &sa, NULL);
			}
		}
		return 0;
	}
#endif
	if (ds < 0) return actp ? (sig == 16 || sig == 30 ? 0 : -tux_errno(EINVAL)) : 0;
	if (sig == 9 || sig == 19) return actp ? -tux_errno(EINVAL) : 0;
	// Kernel-Aufbau: arm64 handler, flags, mask; x86_64 handler, flags, restorer, mask
	const uint64_t *a = actp;
	uint64_t *o = oldp;
	if (o) {
		o[0] = acts[sig].handler;
		o[1] = acts[sig].flags;
#ifdef TUX_ARM64
		o[2] = acts[sig].mask;
#else
		o[2] = 0;
		o[3] = acts[sig].mask;
#endif
	}
	if (!a) return 0;
	struct gact n;
	n.handler = a[0];
	n.flags = a[1];
#ifdef TUX_ARM64
	n.mask = a[2];
#else
	n.mask = a[3];
#endif
	acts[sig] = n;
	struct sigaction sa;
	memset(&sa, 0, sizeof sa);
	if (n.handler == 0) sa.sa_handler = SIG_DFL;
	else if (n.handler == 1) sa.sa_handler = SIG_IGN;
	else {
#ifdef TUX_X86_64
		extern void tux_gs_tramp(int, siginfo_t *, void *);
		sa.sa_sigaction = tux_gs_tramp;
#else
		sa.sa_sigaction = tux_tramp;
#endif
		sa.sa_flags = SA_SIGINFO;
		if (n.flags & L_SA_RESTART) sa.sa_flags |= SA_RESTART;
		if (n.flags & L_SA_NODEFER) sa.sa_flags |= SA_NODEFER;
#ifdef TUX_LOW
		if (n.flags & 0x08000000) sa.sa_flags |= SA_ONSTACK;   // Stapelüberlauf: ART fängt ihn auf dem Ersatzstapel
#endif
		tux_guest_to_host_sigset(n.mask, &sa.sa_mask);
	}
	if (n.flags & L_SA_NOCLDSTOP) sa.sa_flags |= SA_NOCLDSTOP;
	// SIGSEGV/SIGBUS behalten ihre eigene Behandlung, wenn das Programm nur SIG_DFL will
	if (ds == SIGSEGV || ds == SIGBUS) { if (n.handler == 0) { tux_signals_init(); return 0; } }
	// SIGTRAP und SIGILL gehören tux (Systemaufrufe als Haltepunkte): nur merken. Programme wie foot setzen beim Start
	// alle Signale auf SIG_DFL zurück; das löschte sonst tux' Handler und der nächste Systemaufruf endete als "trace trap".
	if (ds == SIGTRAP || ds == SIGILL) return 0;
	if (sigaction(ds, &sa, NULL)) return -tux_errno(EINVAL);
	return 0;
}
