/* Schwache Verweise: delegate, dataSource, target und windowController.
 * Unter macOS werden sie von selbst nil, wenn das Ziel freigegeben wird; Programme verlassen sich seit Jahren darauf und setzen sie vor dem Freigeben nicht
 * mehr zurück. Cocotron merkt sich nur den Zeiger. Logic Pro stürzte so ab: „Abbrechen“ im ersten „Neue Spur“-Blatt schließt das Projekt, die nächste
 * Menüprüfung fragte den schon freigegebenen Delegate des Fensters.
 * Die Laufzeit führt die Adresse der Instanzvariable als schwachen Verweis und leert sie; gelesen wird weiter direkt. Ein angehängtes Objekt meldet die
 * Adressen beim Freigeben des Besitzers wieder ab. Eingesetzt über patches/darling-cocotron/AppKit/ (jede Zuweisung an diese Variablen). */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

extern id objc_storeWeakOrNil(id *location, id obj);
extern void objc_destroyWeak(id *location);

@interface ClkWeakSlots : NSObject {
@public
    id *_slot[4];
    int _count;
}
@end
@implementation ClkWeakSlots
- (void) dealloc {
    for (int i = 0; i < _count; i++) objc_destroyWeak(_slot[i]);
    [super dealloc];
}
@end

void ClkWeakStore(id owner, id *slot, id value) {
    static char key;
    ClkWeakSlots *slots = objc_getAssociatedObject(owner, &key);
    BOOL known = NO;
    for (int i = 0; slots && i < slots->_count; i++) known |= slots->_slot[i] == slot;
    /* nicht angemeldet: frisch, über NSCopyObject kopiert oder ein Ziel ohne Unterstützung */
    if (!known) *slot = nil;
    static SEL allows;
    if (allows == NULL) allows = sel_registerName("allowsWeakReference");
    if (value == nil || class_getInstanceMethod(object_getClass(value), allows) == NULL || (!known && slots && slots->_count == 4)) {
        if (known) objc_storeWeakOrNil(slot, nil);
        *slot = value;
        return;
    }
    if (!known) {
        if (slots == nil) {
            slots = [ClkWeakSlots new];
            objc_setAssociatedObject(owner, &key, slots, OBJC_ASSOCIATION_RETAIN);
            [slots release];
        }
        slots->_slot[slots->_count++] = slot;
    }
    objc_storeWeakOrNil(slot, value);   /* nil, wenn das Ziel gerade freigegeben wird */
}
