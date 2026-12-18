# (Makro-Falle: DL_INSERT wertet next_node mehrfach aus; ein Ausdruck wie ptr->next ist nach dem ersten Schritt schon der neue Knoten -> Schleife,
#  free()-Abbruch. Darum eine Hilfsvariable.)
# ClokeOS: utlists DL_INSERT(head, x, add) fügt add VOR x ein. Darling übergab den Bereich, NACH dem der neue kommen muss:
# Die Bereichsliste wurde unsortiert (z. B. {4-5, 11, 10} nach addIndex: 4, 5, 10, 11), containsIndex: und Auszählen gingen daneben
# (Fundus: Gummiband-Auswahl, gefunden am 14.11.2026). Gilt für addIndexesInRange und für das Aufteilen in removeIndexesInRange.
s/DL_INSERT\(MULTIPLE_RANGE_DATA\(self\), ptr, newRange\);/{ RangeList *clk_nx = ptr->next; DL_INSERT(MULTIPLE_RANGE_DATA(self), clk_nx, newRange); }/
s/DL_INSERT\(MULTIPLE_RANGE_DATA\(self\), ptr, second\);/{ RangeList *clk_nx = ptr->next; DL_INSERT(MULTIPLE_RANGE_DATA(self), clk_nx, second); }/

# ClokeOS: Logic Pros Bounce ändert ein NSIndexSet aus einer NSOperationQueue, während der Hauptthread es liest; Darlings Bereichsliste ist nicht
# thread-sicher (free()-Abbruch in _mergeOverlappingRanges…, dann zerstörte Liste). Alle ändernden Methoden laufen unter einer rekursiven
# Sperre (eine für alle Mengen; Mengen sind klein und die Zugriffe kurz).
/^#import <stdlib.h>$/s//#include <pthread.h>\
static pthread_mutex_t clk_is_mu; static pthread_once_t clk_is_once;\
static void clk_is_init(void) { pthread_mutexattr_t a; pthread_mutexattr_init(\&a); pthread_mutexattr_settype(\&a, PTHREAD_MUTEX_RECURSIVE); pthread_mutex_init(\&clk_is_mu, \&a); }\
static inline int clk_is_lock(void) { pthread_once(\&clk_is_once, clk_is_init); pthread_mutex_lock(\&clk_is_mu); return 0; }\
static inline void clk_is_unlock(int *x) { pthread_mutex_unlock(\&clk_is_mu); }\
#define CLK_ISLOCK() __attribute__((cleanup(clk_is_unlock), unused)) int clk_is_l = clk_is_lock()\
#import <stdlib.h>/
/^(static inline void addIndexesInRange\(NSIndexSet|- \(void\)(addIndexes:|removeIndexes:|removeAllIndexes|addIndex:|removeIndex:|addIndexesInRange:|removeIndexesInRange:|shiftIndexesStartingAtIndex:|_mergeOverlappingRangesStartingAtIndex:|_setContentToContentFromIndexSet:|dealloc))/{
n
s/^\{/{ CLK_ISLOCK();/
}

# ClokeOS: auch lesende Methoden unter die Sperre: sie bauen den Cache (CLEAR_CACHE/NSIndexSetBuildCache) lazy auf und liefen gleichzeitig mit
# einer Änderung aus einem anderen Thread (free()-Abbruch war nicht deterministisch). Block-Enumeratoren bleiben frei (ein Block könnte warten).
/^- \(/{
/enumerate|Block/!{
n
s/^\{$/{ CLK_ISLOCK();/
}
}
