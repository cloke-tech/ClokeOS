# ClokeOS: Starke Tabellen hielten jeden Eintrag doppelt fest (Acquire-Funktion und dazu objc_storeStrong), gaben ihn aber nur einmal frei.
# Jede NSMapTable/NSHashTable mit starkem Speicher war so ein Leck; eine geladene Nib hielt ihren Besitzer für immer (Logic Pro: das
# Startfenster schließt sich im dealloc seines Besitzers und blieb deshalb stehen). Was die Acquire-Funktion schon hält, wird nur abgelegt.
/^#import "NSConcreteHashTableInternal.h"$/a\
static inline void *clk_pfAcquire(PFInfo *PF, void **dst, void *src) {\
    if (PF->acquireFunction == 0 || !memoryType(PF->options, NSPointerFunctionsStrongMemory))\
        return pointerFunctionsAcquire(PF, dst, src);\
    src = (*PF->acquireFunction)(src, PF->sizeFunction, PF->options & NSPointerFunctionsCopyIn ? YES : NO);\
    *dst = src;\
    return src;\
}\
#define pointerFunctionsAcquire clk_pfAcquire
