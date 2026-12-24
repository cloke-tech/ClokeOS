/* Ersatz für Methoden, die Apples Header nennen und wir (noch) nicht haben: Tabelle aus ios/gen.py. Jede meldet sich einmal auf stderr. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include "UKMissing.h"
extern void uk_missing(const char *what);
typedef struct { double a, b; } Z; typedef struct { double a, b, c, d; } R; typedef struct { double a, b, c, d, e, f; } T; typedef struct { long a, b; } N;
static void note(id self, SEL s) { char b[256]; Class c = object_getClass(self); snprintf(b, sizeof b, "%c[%s %s]", class_isMetaClass(c) ? '+' : '-', class_getName(c), sel_getName(s)); uk_missing(b); }
static long mi(id s, SEL c) { note(s, c); return 0; } static double md(id s, SEL c) { note(s, c); return 0; } static Z mz(id s, SEL c) { note(s, c); return (Z){0}; } static R mr(id s, SEL c) { note(s, c); return (R){0}; }
static T mt(id s, SEL c) { note(s, c); return (T){1, 0, 0, 1, 0, 0}; } static N mn(id s, SEL c) { note(s, c); return (N){0}; }
__attribute__((constructor)) static void fill(void) {
    const char *last = NULL; Class k = Nil;
    for (const uk_entry *e = uk_table; e->cls; e++) {
        if (!last || strcmp(last, e->cls)) { last = e->cls; k = objc_lookUpClass(e->cls); }
        if (!k) continue; SEL s = sel_registerName(e->sel); Class t = e->scope == '+' ? object_getClass(k) : k; if (class_getInstanceMethod(t, s)) continue;
        IMP i = (IMP)mi; const char *y = "@@:"; switch (e->ret) { case 'd': i = (IMP)md; y = "d@:"; break; case 'z': i = (IMP)mz; y = "{CGSize=dd}@:"; break; case 'r': i = (IMP)mr; y = "{CGRect={CGPoint=dd}{CGSize=dd}}@:"; break; case 't': i = (IMP)mt; y = "{CGAffineTransform=dddddd}@:"; break; case 'n': i = (IMP)mn; y = "{_NSRange=QQ}@:"; break; }
        class_addMethod(t, s, i, y);
    }
}
