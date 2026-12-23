// Regressionstest für a64run: os_unfair_lock und malloc unter Last aus pthreads und libdispatch. Mit geraden Thread-Port-Nummern gingen Weckrufe verloren (Hänger).
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <os/lock.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
static os_unfair_lock L = OS_UNFAIR_LOCK_INIT; static long cnt;
static void work(int n) {
	void *p[32] = {0};
	for (int i = 0; i < n; i++) {
		int k = i & 31; free(p[k]); p[k] = malloc(64 + (i * 37) % 900); memset(p[k], i, 64);
		os_unfair_lock_lock(&L); cnt++; if (i % 50 == 0) usleep(100); os_unfair_lock_unlock(&L);
	}
	for (int k = 0; k < 32; k++) free(p[k]);
}
static void *th(void *a) { (void)a; work(1500); return 0; }
// ldapur (FEAT_LRCPC2), auch über eine 8-Byte-Grenze: Swifts Laufzeit benutzt es, Stela lehnte es ohne AVX ab
static int ldapur(void) {
	unsigned char b[32] __attribute__((aligned(16))); for (int i = 0; i < 32; i++) b[i] = i;
	unsigned long want, got; int bad = 0; const unsigned char *p = b;
	__asm__("mov x9, %1\n.inst 0xd9408120\nmov %0, x0" : "=r"(got) : "r"(p) : "x0", "x9", "memory");  // ldapur x0, [x9, #8]
	__builtin_memcpy(&want, b + 8, 8); bad += got != want;
	__asm__("mov x9, %1\n.inst 0xd9405120\nmov %0, x0" : "=r"(got) : "r"(p) : "x0", "x9", "memory");  // ldapur x0, [x9, #5]
	__builtin_memcpy(&want, b + 5, 8); bad += got != want;
	return bad;
}
int main(void) {
	if (ldapur()) { printf("a64-lock: FEHLER ldapur\n"); return 1; }
	pthread_t t[4]; dispatch_group_t g = dispatch_group_create();
	for (int i = 0; i < 4; i++) pthread_create(&t[i], 0, th, 0);
	for (int i = 0; i < 20; i++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ work(150); });
	work(1500);
	for (int i = 0; i < 4; i++) pthread_join(t[i], 0);
	dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
	int ok = cnt == 1500 * 5 + 20 * 150; printf("a64-lock: %s (%ld)\n", ok ? "ok" : "FEHLER", cnt); return !ok;
}
