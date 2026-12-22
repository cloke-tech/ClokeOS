# ClokeOS: Schnelle Aufzählung liefert nur lebende Einträge und genau so viele, wie sie in den Puffer schreibt. GSIMaps Fassung
# zählt vorab nodeCount und lässt Lücken (Müll im Puffer), wenn schwache Einträge unterwegs wegfallen; Logic Pros
# MAUISyncManager stürzt dabei in objc_msgSend ab.
/^- \(NSUInteger\) countByEnumeratingWithState: \(NSFastEnumerationState\*\)state[[:space:]]*$/,/^\}$/{
/^  return GSIMapCountByEnumeratingWithStateObjectsCount$/c\
  {\
    struct clk_part { GSIMapNode node; uintptr_t bucket; } *part = (struct clk_part *)state->extra;\
    GSIMapEnumerator_t e;\
    NSUInteger n = 0;\
    if (state->state == 0)\
      e = GSIMapEnumeratorForMap(self);\
    else\
      {\
        if (part->node == 0)\
          return 0;\
        e.map = self;\
        e.node = part->node;\
        e.bucket = part->bucket;\
      }\
    while (n < len)\
      {\
        GSIMapNode node = GSIMapEnumeratorNextNode(&e);\
        if (node == 0)\
          break;\
        id o = (id)GSI_MAP_READ_KEY(self, &node->key).addr;\
        if (o != nil)\
          stackbuf[n++] = o;\
      }\
    part->node = e.node;\
    part->bucket = e.bucket;\
    state->state = 1;\
    state->itemsPtr = stackbuf;\
    return n;\
  }
/^    \(self, state, stackbuf, len\);$/d
}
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
#define pointerFunctionsAcquire clk_pfAcquire\
static inline void clk_pfPlace(PFInfo *PF, void **dst, void *src) {\
    if (PF->acquireFunction != 0 && memoryType(PF->options, NSPointerFunctionsStrongMemory))\
        *dst = src;\
    else\
        pointerFunctionsAssign(PF, dst, src);\
}
# dieselbe Doppelung beim Ablegen des Schlüssels (in NSConcreteMapTable.m schon von GNUstep behoben)
s/^(\t *)pointerFunctionsAssign(\(&M->cb.pf, \(void\*\*\)addr, \(x\).obj\);)$/\1clk_pfPlace\2/
