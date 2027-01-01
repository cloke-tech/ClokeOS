// AppKit im selben Prozess ist für Darlings QuartzCore geschrieben: Kategorien und Haken von dort (macapps/appkit: modernviews.m, softlayers.m)
// landen in unseren Klassen, weil beide über denselben Namen gelinkt sind, und rufen sich dann mit unseren Methoden im Kreis auf.
// Hier merkt sich QuartzCore beim Laden seine eigenen Methoden; UIKit stellt sie wieder her, sobald AppKit fertig geladen ist.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/getsect.h>
extern const struct mach_header_64 __dso_handle;
static struct own { Class cls; SEL sel; IMP imp; } *g_own; static int g_n, g_cap;

static void note(Class c, uintptr_t lo, uintptr_t hi) {
    unsigned n = 0; Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) {   // steht ein Name doppelt darin, ist der zweite der eigene
        IMP p = method_getImplementation(m[i]); if ((uintptr_t)p < lo || (uintptr_t)p >= hi) continue;
        if (g_n == g_cap) g_own = realloc(g_own, (size_t)(g_cap = g_cap ? g_cap * 2 : 1024) * sizeof *g_own);
        g_own[g_n++] = (struct own){c, method_getName(m[i]), p};
    }
    free(m);
}
// AppKit hängt von QuartzCore ab: seine Kategorien sind hier schon da, seine Konstruktoren laufen erst danach
__attribute__((constructor(101))) static void own_note(void) {
    unsigned long size = 0; uintptr_t lo = (uintptr_t)getsegmentdata(&__dso_handle, "__TEXT", &size); Dl_info me; if (!lo || !dladdr((void *)own_note, &me)) return;
    unsigned n = 0; const char **names = objc_copyClassNamesForImage(me.dli_fname, &n);
    for (unsigned i = 0; i < n; i++) { Class c = objc_getClass(names[i]); if (c) { note(c, lo, lo + size); note(object_getClass(c), lo, lo + size); } }
    free(names);
}
void clk_own_restore(void);
void clk_own_restore(void) {
    int hit = 0;
    for (int i = 0; i < g_n; i++) { struct own *o = &g_own[i];
        if (class_getMethodImplementation(o->cls, o->sel) != o->imp) { class_replaceMethod(o->cls, o->sel, o->imp, method_getTypeEncoding(class_getInstanceMethod(o->cls, o->sel))); hit++; } }
    if (hit && getenv("CLOKEOS_IOS_TRACE")) fprintf(stderr, "[clokeos-uikit] %d eigene CALayer-Methoden wiederhergestellt\n", hit);
    free(g_own); g_own = NULL; g_n = g_cap = 0;
}
