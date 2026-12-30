// provides: CVDisplayLinkCreateWithActiveCGDisplays CVDisplayLinkCreateWithCGDisplay CVDisplayLinkCreateWithCGDisplays CVDisplayLinkGetNominalOutputVideoRefreshPeriod CVDisplayLinkGetActualOutputVideoRefreshPeriod CVDisplayLinkIsRunning CVDisplayLinkRelease CVDisplayLinkRetain CVDisplayLinkSetOutputCallback CVDisplayLinkSetOutputHandler CVDisplayLinkStart CVDisplayLinkStop CVDisplayLinkGetCurrentTime CVDisplayLinkSetCurrentCGDisplay CVDisplayLinkGetCurrentCGDisplay CVDisplayLinkGetTypeID CVDisplayLinkGetOutputVideoLatency
// Bildtakt: ein Thread je laufendem CVDisplayLink ruft 60-mal in der Sekunde zurück (kein echtes Bildende, der Compositor meldet es hier nicht).
// Kommt der Rückruf nicht nach, fallen Takte aus, wie am Mac.
#include <pthread.h>
#include <mach/mach_time.h>
#include <Block.h>
typedef struct { int64_t timeValue; int32_t timeScale; int32_t flags; } ClkCVTime;
typedef struct { uint32_t version; int32_t videoTimeScale; int64_t videoTime; uint64_t hostTime; double rateScalar; int64_t videoRefreshPeriod; char smpte[24]; uint64_t flags, reserved; } ClkCVStamp;
typedef int (*ClkCVCallback)(void *, const ClkCVStamp *, const ClkCVStamp *, uint64_t, uint64_t *, void *);
@interface ClkDisplayLink : NSObject { @public ClkCVCallback cb; void *ctx; int (^handler)(void *, const ClkCVStamp *, const ClkCVStamp *, uint64_t, uint64_t *); pthread_mutex_t m; pthread_cond_t c; int running, inside; unsigned gen; pthread_t thread; uint32_t display; }
@end
static mach_timebase_info_data_t clk_cvtb;
static uint64_t clk_cvticks(void) { if (!clk_cvtb.denom) mach_timebase_info(&clk_cvtb); return 1000000000ull * clk_cvtb.denom / clk_cvtb.numer / 60; }
static ClkCVStamp clk_cvstamp(uint64_t host) { ClkCVStamp s; memset(&s, 0, sizeof s); s.videoTimeScale = 60000; s.videoRefreshPeriod = 1000; s.hostTime = host; s.videoTime = (int64_t)(host / clk_cvticks()) * 1000; s.rateScalar = 1; s.flags = 1 | 2 | 8 | 16; return s; }
@implementation ClkDisplayLink
- (id)init { self = [super init]; if (self) { pthread_mutex_init(&m, 0); pthread_cond_init(&c, 0); display = 1; } return self; }
- (void)dealloc { if (handler) _Block_release(handler); pthread_mutex_destroy(&m); pthread_cond_destroy(&c); [super dealloc]; }
@end
static void *clk_cvrun(void *a) {
  ClkDisplayLink *l = (ClkDisplayLink *)a; uint64_t t = clk_cvticks(), next = mach_absolute_time() + t; pthread_setname_np("CVDisplayLink");
  pthread_mutex_lock(&l->m); unsigned gen = l->gen;
  while (l->running && l->gen == gen) {
    pthread_mutex_unlock(&l->m); mach_wait_until(next); pthread_mutex_lock(&l->m);
    if (!l->running || l->gen != gen) break;
    uint64_t now = mach_absolute_time(), flags = 0; if (now > next + t) next = now; ClkCVStamp n = clk_cvstamp(now), o = clk_cvstamp(next + t); next += t;
    l->inside = 1; pthread_mutex_unlock(&l->m);
    if (l->handler) l->handler(l, &n, &o, 0, &flags); else if (l->cb) l->cb(l, &n, &o, 0, &flags, l->ctx);
    pthread_mutex_lock(&l->m); l->inside = 0; pthread_cond_broadcast(&l->c);
  }
  pthread_mutex_unlock(&l->m); [l release]; return 0;
}
CLK_EXPORT int CVDisplayLinkCreateWithActiveCGDisplays(void **out) { if (!out) return -6661; *out = [ClkDisplayLink new]; return *out ? 0 : -6662; }
CLK_EXPORT int CVDisplayLinkCreateWithCGDisplay(uint32_t d, void **out) { int e = CVDisplayLinkCreateWithActiveCGDisplays(out); if (!e) ((ClkDisplayLink *)*out)->display = d; return e; }
CLK_EXPORT int CVDisplayLinkCreateWithCGDisplays(uint32_t *d, long n, void **out) { return n > 0 && d ? CVDisplayLinkCreateWithCGDisplay(d[0], out) : -6661; }
CLK_EXPORT int CVDisplayLinkSetOutputCallback(ClkDisplayLink *l, ClkCVCallback cb, void *ctx) { if (!l) return -6661; pthread_mutex_lock(&l->m); l->cb = cb; l->ctx = ctx; pthread_mutex_unlock(&l->m); return 0; }
CLK_EXPORT int CVDisplayLinkSetOutputHandler(ClkDisplayLink *l, id h) { if (!l) return -6661; id n = h ? (id)_Block_copy((void *)h) : 0; pthread_mutex_lock(&l->m); id o = (id)l->handler; l->handler = (void *)n; pthread_mutex_unlock(&l->m); if (o) _Block_release((void *)o); return 0; }
CLK_EXPORT int CVDisplayLinkStart(ClkDisplayLink *l) {
  if (!l) return -6661; pthread_mutex_lock(&l->m); if (l->running) { pthread_mutex_unlock(&l->m); return -6671; } if (!l->cb && !l->handler) { pthread_mutex_unlock(&l->m); return -6673; }
  l->running = 1; l->gen++; pthread_attr_t at; pthread_attr_init(&at); pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED); [l retain]; int e = pthread_create(&l->thread, &at, clk_cvrun, l); pthread_attr_destroy(&at); if (e) { l->running = 0; [l release]; }
  pthread_mutex_unlock(&l->m); return e ? -6662 : 0;
}
CLK_EXPORT int CVDisplayLinkStop(ClkDisplayLink *l) {   // wartet kurz auf einen laufenden Rückruf, damit er nicht auf freigegebene Dinge trifft
  if (!l) return -6661; pthread_mutex_lock(&l->m); if (!l->running) { pthread_mutex_unlock(&l->m); return -6672; } l->running = 0;
  if (!pthread_equal(l->thread, pthread_self())) { struct timespec ts; clock_gettime(CLOCK_REALTIME, &ts); ts.tv_nsec += 100000000; if (ts.tv_nsec >= 1000000000) { ts.tv_nsec -= 1000000000; ts.tv_sec++; } while (l->inside && !pthread_cond_timedwait(&l->c, &l->m, &ts)) ; }
  pthread_mutex_unlock(&l->m); return 0;
}
CLK_EXPORT unsigned char CVDisplayLinkIsRunning(ClkDisplayLink *l) { return l && l->running; }
CLK_EXPORT void *CVDisplayLinkRetain(ClkDisplayLink *l) { return [l retain]; }
CLK_EXPORT void CVDisplayLinkRelease(ClkDisplayLink *l) { if (l) { if ([l retainCount] == 1 + (l->running ? 1 : 0)) CVDisplayLinkStop(l); [l release]; } }
CLK_EXPORT ClkCVTime CVDisplayLinkGetNominalOutputVideoRefreshPeriod(ClkDisplayLink *l) { ClkCVTime t = {1000, 60000, 0}; return t; }
CLK_EXPORT double CVDisplayLinkGetActualOutputVideoRefreshPeriod(ClkDisplayLink *l) { return l && l->running ? 1.0 / 60 : 0; }
CLK_EXPORT ClkCVTime CVDisplayLinkGetOutputVideoLatency(ClkDisplayLink *l) { ClkCVTime t = {0, 60000, 0}; return t; }
CLK_EXPORT int CVDisplayLinkGetCurrentTime(ClkDisplayLink *l, ClkCVStamp *o) { if (!l || !o) return -6661; *o = clk_cvstamp(mach_absolute_time()); return 0; }
CLK_EXPORT int CVDisplayLinkSetCurrentCGDisplay(ClkDisplayLink *l, uint32_t d) { if (!l) return -6661; l->display = d; return 0; }
CLK_EXPORT uint32_t CVDisplayLinkGetCurrentCGDisplay(ClkDisplayLink *l) { return l ? l->display : 0; }
CLK_EXPORT unsigned long CVDisplayLinkGetTypeID(void) { return 0; }
