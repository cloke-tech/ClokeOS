// Prüft dispatch_sync auf umkämpften Warteschlangen unter a64run (Workloops: kevent_id mit SYNC_WAIT/SYNC_WAKE, Besitzer, Übergabe async -> sync).
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <unistd.h>
static dispatch_queue_t q; static long n; static int inside, bad;
static void work(void) { if (__atomic_add_fetch(&inside, 1, __ATOMIC_SEQ_CST) != 1) bad++; n++; if (n % 7 == 0) usleep(200); __atomic_sub_fetch(&inside, 1, __ATOMIC_SEQ_CST); }
static void *syncer(void *a) { for (int i = 0; i < 300; i++) dispatch_sync(q, ^{ work(); }); return a; }
static void *mixer(void *a) { for (int i = 0; i < 300; i++) { dispatch_async(q, ^{ work(); }); if (i % 3 == 0) dispatch_sync(q, ^{ work(); }); } dispatch_sync(q, ^{}); return a; }
static void run(const char *name, void *(*f)(void *), void *(*g)(void *), long want) {
	n = 0; pthread_t t[4]; for (int i = 0; i < 4; i++) pthread_create(&t[i], 0, i & 1 ? g : f, 0);
	for (int i = 0; i < 4; i++) pthread_join(t[i], 0);
	dispatch_sync(q, ^{}); printf("%s: %ld von %ld%s\n", name, n, want, bad ? ", nicht ausgeschlossen" : ""); if (n != want || bad) exit(1);
}
int main(void) {
	setvbuf(stdout, 0, _IONBF, 0); alarm(60);
	q = dispatch_queue_create("wl", DISPATCH_QUEUE_SERIAL);
	run("sync", syncer, syncer, 1200); run("async+sync", mixer, mixer, 1600); run("gemischt", syncer, mixer, 1400);
	q = dispatch_queue_create("wl2", dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_CONCURRENT, DISPATCH_AUTORELEASE_FREQUENCY_INHERIT));
	__block long r = 0; for (int i = 0; i < 100; i++) { dispatch_barrier_async(q, ^{ r++; }); dispatch_sync(q, ^{}); dispatch_barrier_sync(q, ^{ r++; }); }
	printf("barrier: %ld von 200\n", r); if (r != 200) return 1;
	q = dispatch_queue_create("wl3", DISPATCH_QUEUE_SERIAL); __block int late = 0; dispatch_semaphore_t s = dispatch_semaphore_create(0);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), q, ^{ late = 1; dispatch_semaphore_signal(s); }); dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
	printf("a64-wl ok (%d)\n", late); return 0;
}
