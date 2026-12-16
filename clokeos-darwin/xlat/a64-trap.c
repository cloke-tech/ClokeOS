// a64-trap.c – eingeschaltete Gleitkomma-Ausnahme (FPCR.DZE) und die Uhr aus clock_get_time (Mach). Dynamisch gegen libSystem.
// Die Ausnahme kommt nur, wenn der Prozessor Traps kann (Apple Silicon: ja); sonst liest sich das Bit als 0.
#include <mach/clock.h>
#include <mach/mach.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
static sigjmp_buf jb;
static void h(int s) { siglongjmp(jb, s); }  // macOS auf arm64 meldet Gleitkomma-Ausnahmen als SIGILL
int main(void) {
	int fails = 0;
	signal(SIGFPE, h); signal(SIGILL, h);
	volatile double one = 1.0, zero = 0.0, q = 0;
	uint64_t fpcr = 1u << 9; volatile uint64_t got;
	{ uint64_t v; __asm__ volatile("msr fpcr, %1; mrs %0, fpcr" : "=r"(v) : "r"(fpcr)); got = v; }
	int r = sigsetjmp(jb, 1);
	if (r == 0) { q = one / zero; if (got & (1u << 9)) { puts("a64-trap: FEHLER, keine Ausnahme"); fails++; } }
	else if (r != SIGILL) {printf("a64-trap: FEHLER, Signal %d\n", r); fails++; }
	__asm__ volatile("msr fpcr, xzr");
	clock_serv_t c; mach_timespec_t a = {0}, b = {0};
	host_get_clock_service(mach_host_self(), SYSTEM_CLOCK, &c);
	if (clock_get_time(c, &a) || clock_get_time(c, &b) || (b.tv_sec == a.tv_sec && b.tv_nsec < a.tv_nsec) || (!a.tv_sec && !a.tv_nsec)) { puts("a64-trap: FEHLER, Uhr"); fails++; }
	printf("a64-trap: %s (Trap %s, FPCR %#llx)\n", fails ? "FEHLER" : "ok", got & (1u << 9) ? "vorhanden" : "nicht vorhanden", (unsigned long long)got);
	return fails;
}
