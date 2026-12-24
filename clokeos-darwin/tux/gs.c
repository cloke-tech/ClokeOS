// tux – GS-Basis für Linux-Programme (x86_64): arch_prctl(ARCH_SET_GS/ARCH_GET_GS).
//
// Firefox' RLBox-Sandkästen (wasm2c mit „Segue“) legen die Basis ihres Wasm-Speichers in GS und greifen mit
// %gs:-Präfix darauf zu. Darwin benutzt GS selbst: die Basis zeigt auf die Thread-Daten (TSD) von libSystem.
// Lösung: solange Gastcode läuft, ist die GS-Basis des Threads die des Gastes (thread_fast_set_cthread_self, der
// Kern stellt sie auch nach jedem Threadwechsel wieder her). Jeder Signal-Handler von tux läuft über einen
// Vorbau in Assembler, der zuerst die Darwin-Basis zurücksetzt und beim Verlassen wieder die des Gastes; der
// Vorbau kann dafür nichts aus libSystem benutzen (die braucht GS) und findet den Thread über thread_selfid.
// Ohne ARCH_SET_GS (fast alle Programme) prüft der Vorbau nur eine Variable.
#include "tux.h"
#include <errno.h>
#include <signal.h>
#include <stddef.h>
#include <pthread.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>

#ifdef TUX_X86_64
#define NGS 128
struct gsent { uint64_t tid, host, guest, frei; };   // Aufbau fest: der Vorbau rechnet mit 32 Bytes
struct gsent tux_gs_tab[NGS];
int tux_gs_used;
extern struct gsent *tux_gs_find(void);
static pthread_mutex_t gs_m = PTHREAD_MUTEX_INITIALIZER;

// Vorbau: _tux_gs_find liefert in rax den Eintrag des laufenden Threads oder 0 (verändert rcx, rdx, r11)
__asm__(".text\n.p2align 4\n.globl _tux_gs_find\n_tux_gs_find:\n"
	"	mov $0x2000174, %eax\n"   // SYS_thread_selfid
	"	syscall\n"
	"	lea _tux_gs_tab(%rip), %rdx\n"
	"	mov $128, %ecx\n"
	"1:	cmp (%rdx), %rax\n"
	"	je 2f\n"
	"	add $32, %rdx\n"
	"	dec %ecx\n"
	"	jnz 1b\n"
	"	xor %eax, %eax\n"
	"	ret\n"
	"2:	mov %rdx, %rax\n"
	"	ret\n");

// Vorbau für einen Handler (sig, info, uc): GS auf Darwin, Handler, GS wieder auf den Gast. Threads mit LDT (tux setzt
// FS so) bekommen von Darwin den vollen Registerzustand samt GS-Basis im Signal-Kontext: uc_mcsize 744 ohne AVX, 1064 mit
// AVX, 2664 mit AVX-512, __gsbase immer bei Abstand 208 in uc_mcontext (in den kurzen Kontexten 712/1032/2632 liegt dort
// schon der Fließkomma-Teil); sigreturn stellt sie wieder her. Darum steht die Basis des Gastes auch dort, nicht nur
// in cthread_self (die gilt nach Threadwechseln).
_Static_assert(sizeof(struct __darwin_mcontext64_full) == 744 && sizeof(struct __darwin_mcontext_avx64_full) == 1064 &&
    sizeof(struct __darwin_mcontext_avx512_64_full) == 2664 && offsetof(struct __darwin_mcontext64_full, __ss.__gsbase) == 208 &&
    offsetof(struct __darwin_mcontext_avx64_full, __ss.__gsbase) == 208 &&
    offsetof(struct __darwin_mcontext_avx512_64_full, __ss.__gsbase) == 208, "Signal-Kontext");
//
// Ob der Handler Gastcode oder tux selbst unterbrochen hat (Signal mitten in einem anderen Handler), sagt __gsbase im Kontext:
// steht dort die Darwin-Basis, obwohl der Gast eine eigene hat (r13 = 1), bleibt es beim Verlassen dabei. Ein eigener Zähler
// dafür reicht nicht: Darwin stellt Signale gern beim Rücksprung aus einem Systemaufruf zu, also genau zwischen dem Umstellen
// der Basis und dem Zählen.
#define GSFULL(yes) "	mov 40(%rdx), %rax\n	cmp $1064, %rax\n	je " yes "\n	cmp $744, %rax\n	je " yes "\n	cmp $2664, %rax\n	je " yes "\n"
#define GSWRAP(w, t) __asm__(".text\n.p2align 4\n.globl _" w "\n_" w ":\n" \
	"	push %rbp\n	mov %rsp, %rbp\n	push %r12\n	push %r13\n	push %rdi\n	push %rsi\n	push %rdx\n	sub $8, %rsp\n" \
	"	xor %r12d, %r12d\n	xor %r13d, %r13d\n" \
	"	cmpl $0, _tux_gs_used(%rip)\n	je 1f\n" \
	"	call _tux_gs_find\n	mov %rax, %r12\n	test %rax, %rax\n	je 1f\n" \
	"	mov 8(%r12), %rdi\n	cmpq $0, 16(%r12)\n	je 4f\n" \
	"	mov -40(%rbp), %rdx\n" GSFULL("2f") "	jmp 4f\n" \
	"2:	mov 48(%rdx), %rdx\n	cmp %rdi, 208(%rdx)\n	jne 4f\n	mov $1, %r13d\n" \
	"4:	mov $0x3000003, %eax\n	syscall\n" \
	"1:	mov -24(%rbp), %rdi\n	mov -32(%rbp), %rsi\n	mov -40(%rbp), %rdx\n" \
	"	call _" t "\n" \
	"	cmpl $0, _tux_gs_used(%rip)\n	je 9f\n" \
	"	test %r12, %r12\n	jne 6f\n" \
	"	call _tux_gs_find\n	mov %rax, %r12\n	test %rax, %rax\n	je 9f\n" \
	"6:	mov 8(%r12), %rdi\n	test %r13d, %r13d\n	jne 7f\n" \
	"	mov 16(%r12), %rax\n	test %rax, %rax\n	cmovne %rax, %rdi\n" \
	"7:	mov -40(%rbp), %rdx\n" GSFULL("3f") "	jmp 8f\n" \
	"3:	mov 48(%rdx), %rdx\n	mov %rdi, 208(%rdx)\n" \
	"8:	mov $0x3000003, %eax\n	syscall\n" \
	"9:	add $8, %rsp\n	pop %rdx\n	pop %rsi\n	pop %rdi\n	pop %r13\n	pop %r12\n	pop %rbp\n	ret\n")
GSWRAP("tux_gs_on_trap", "tux_on_trap");
GSWRAP("tux_gs_tramp", "tux_tramp");
GSWRAP("tux_gs_crash", "tux_crash");

static void set_base(uint64_t v)
{
	long nr = 0x3000003;   // thread_fast_set_cthread_self
	__asm__ volatile("syscall" : "+a"(nr) : "D"(v) : "rcx", "r11", "memory");
}

static uint64_t self_tid(void)
{
	uint64_t t = 0;
	pthread_threadid_np(NULL, &t);
	return t;
}

// Basis der Darwin-Thread-Daten: ein eigener Schlüssel mit bekanntem Wert, dann im pthread nach ihm suchen
static uint64_t host_base(void)
{
	static pthread_key_t k;
	static int init;
	if (!init) { pthread_key_create(&k, NULL); init = 1; }
	const uint64_t magic = 0x7475782d67736221ULL;
	pthread_setspecific(k, (void *)magic);
	uint64_t *p = (uint64_t *)pthread_self(), base = 0;
	for (int i = 0; i < 2048; i++)
		if (p[i] == magic) { base = (uint64_t)&p[i] - (uint64_t)k * 8; break; }
	uint64_t chk = 0;
	if (base) __asm__ volatile("mov %%gs:(%1), %0" : "=r"(chk) : "r"((uint64_t)k * 8));
	pthread_setspecific(k, NULL);
	return chk == magic ? base : 0;
}

static struct gsent *find(uint64_t tid)
{
	for (int i = 0; i < NGS; i++) if (tux_gs_tab[i].tid == tid) return &tux_gs_tab[i];
	return NULL;
}

// arch_prctl ARCH_SET_GS (0x1001) / ARCH_GET_GS (0x1004); läuft im Handler, also mit der Darwin-Basis
long tux_arch_gs(long code, uint64_t addr)
{
	uint64_t tid = self_tid();
	struct gsent *e = find(tid);
	if (code == 0x1004) { *(uint64_t *)addr = e ? e->guest : 0; return 0; }
	if (!e) {
		if (!addr) return 0;
		uint64_t hb = host_base();
		if (!hb) return -tux_errno(EINVAL);
		pthread_mutex_lock(&gs_m);
		e = find(0);
		if (e) { e->host = hb; e->guest = 0; e->tid = tid; }
		pthread_mutex_unlock(&gs_m);
		if (!e) return -tux_errno(ENOMEM);
		if (tux_trace) fprintf(stderr, "tux[%d]: GS-Basis für Thread %llu (Darwin %llx)\n", getpid(), (unsigned long long)tid,
		    (unsigned long long)hb);
		__atomic_store_n(&tux_gs_used, 1, __ATOMIC_SEQ_CST);
	}
	e->guest = addr;   // der Vorbau setzt sie beim Verlassen des Handlers
	return 0;
}

// Signal-Handler des Gastes aufrufen: der läuft mit der GS-Basis des Gastes (er kann auch per longjmp verlassen)
void tux_gs_guest_call(void (*fn)(void *), void *arg)
{
	struct gsent *e = tux_gs_used ? find(self_tid()) : NULL;
	if (e && e->guest) set_base(e->guest);
	fn(arg);
	// neu suchen (ohne libSystem, die braucht GS): der Handler kann ARCH_SET_GS selbst aufgerufen haben
	if (tux_gs_used && (e = tux_gs_find())) set_base(e->host);
}

// fork: der Thread hat im Kind eine neue Nummer, die anderen Threads gibt es dort nicht. Das Kind kehrt nicht über den Vorbau
// ins Programm zurück (tux.c), darum setzt tux_gs_guest die Basis des Gastes dort selbst.
static __thread struct gsent *fork_ent;
void tux_gs_before_fork(void) { fork_ent = tux_gs_used ? find(self_tid()) : NULL; }
void tux_gs_after_fork(void)
{
	if (tux_gs_used) for (int i = 0; i < NGS; i++) tux_gs_tab[i].tid = &tux_gs_tab[i] == fork_ent ? self_tid() : 0;
}
void tux_gs_guest(void)
{
	struct gsent *e = tux_gs_used ? tux_gs_find() : NULL;
	if (e && e->guest) set_base(e->guest);
}

// FXSAVE-Bereich im Darwin-Kontext: im vollen Aufbau stehen zwischen Registern und Fließkomma-Teil noch ds, es, ss und gsbase
void *tux_host_fxsave(ucontext_t *uc)
{
	size_t n = uc->uc_mcsize;
	int full = n == sizeof(struct __darwin_mcontext64_full) || n == sizeof(struct __darwin_mcontext_avx64_full) || n == sizeof(struct __darwin_mcontext_avx512_64_full);
	return full ? (void *)&((struct __darwin_mcontext64_full *)uc->uc_mcontext)->__fs.__fpu_fcw : (void *)&uc->uc_mcontext->__fs.__fpu_fcw;
}

// Thread endet: Eintrag freigeben
void tux_gs_thread_gone(void)
{
	if (!tux_gs_used) return;
	struct gsent *e = find(self_tid());
	if (e) e->tid = 0;
}
#else
long tux_arch_gs(long code, uint64_t addr) { return -tux_errno(EINVAL); }
void tux_gs_guest_call(void (*fn)(void *), void *arg) { fn(arg); }
void tux_gs_thread_gone(void) {}
void tux_gs_before_fork(void) {}
void tux_gs_after_fork(void) {}
#endif
