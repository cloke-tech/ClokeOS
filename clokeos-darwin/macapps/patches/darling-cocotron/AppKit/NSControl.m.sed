# ClokeOS: Steuerelemente ohne Zelle (Logic Pros TransportDisplayMIDIDisplay) behalten ihre Schrift selbst, Vorgabe die Systemschrift (wie
# bei Apple). Vorher lieferte -font nil, weil es nur die Zelle fragte; Logic legte das ungeprüft in ein Attribut-Wörterbuch.
s/^(#import <AppKit\/NSControl.h>)$/\1\n#import <objc\/runtime.h>\nstatic char clk_cellless_font;/
/^- \(NSFont \*\) font \{$/,/^\}$/s/^    return \[_cell font\];$/    if (_cell == nil) {\n        NSFont *f = objc_getAssociatedObject(self, \&clk_cellless_font);\n        return f ? f : [NSFont systemFontOfSize: [NSFont systemFontSize]];\n    }\n    return [_cell font];/
/^- \(void\) setFont: \(NSFont \*\) font \{$/,/^\}$/s/^    \[_cell setFont: font\];$/    if (_cell == nil)\n        objc_setAssociatedObject(self, \&clk_cellless_font, font, OBJC_ASSOCIATION_RETAIN);\n    [_cell setFont: font];/
# ClokeOS: CLOKE_BUTTON_TRACE=1 meldet die ersten 400 drawRect: von Steuerelementen mit Knopfzelle (Klasse, Zelle, Rahmen, durchsichtig)
/^- \(void\) drawRect: \(NSRect\) rect \{$/,/^\}$/s/^    \[_cell drawWithFrame: _bounds inView: self\];$/    {\n        static int clk_t = -1, clk_n;\n        if (clk_t < 0) clk_t = getenv("CLOKE_BUTTON_TRACE") != NULL;\n        if (clk_t \&\& clk_n < 400 \&\& [_cell isKindOfClass: [NSButtonCell class]]) {\n            clk_n++;\n            NSLog(@"[clokeos-control] %@ %@ bounds=%@ transparent=%d pos=%ld image=%@", [self class], [_cell class], NSStringFromRect(_bounds), (int) [(NSButtonCell *) _cell isTransparent], (long) [(NSButtonCell *) _cell imagePosition], [(NSButtonCell *) _cell image] ? @"ja" : @"nil");\n        }\n    }\n    [_cell drawWithFrame: _bounds inView: self];/
# ClokeOS: setCellClass: gilt wie bei Apple auch für Unterklassen und für Klassen mit eigenem cellClass aus AppKit (Test ccl); Cocotron
# merkte sich den Wert nur unter dem Klassennamen. Logic Pros MAKitSegmentedControl setzt die Zelle in +initialize, Unterklassen bekamen
# sonst eine gewöhnliche NSSegmentedCell. (Ohne imp_implementationWithBlock: PureDarwin 26.5 hat dafür keine Trampoline.)
/^#import <AppKit\/NSApplication.h>$/i\
#import <objc/runtime.h>
s/^@implementation NSControl$/static char clk_cell_class, clk_cell_before;\
static Class clkCellClass(id c, SEL _cmd) {\
    Class me = c;\
    \/* Apples +[NSSegmentedControl initialize] setzt die Zellklasse für jede Unterklasse ohne eigenes +initialize; nur mit eigenem wird vererbt *\/\
    Class seg = NSClassFromString(@"NSSegmentedControl");\
    BOOL isSeg = [me isSubclassOfClass: seg];\
    while (me != nil \&\& objc_getAssociatedObject(me, \&clk_cell_before) == nil) {\
        if (isSeg \&\& class_getMethodImplementation(object_getClass(me), @selector(initialize)) == class_getMethodImplementation(object_getClass(seg), @selector(initialize)))\
            return NSClassFromString(@"NSSegmentedCell");\
        me = class_getSuperclass(me);\
    }\
    Class set = objc_getAssociatedObject(me, \&clk_cell_class);\
    if (set != nil)\
        return set;\
    IMP old = (IMP) [objc_getAssociatedObject(me, \&clk_cell_before) pointerValue];\
    return old ? ((Class (*)(id, SEL)) old)(c, _cmd) : [class_getSuperclass(me) cellClass];\
}\
\
&/
s/^    \[cellClassDictionary setObject: aClass forKey: \[\[self class\] description\]\];$/    Class me = [self class], meta = object_getClass(me);\
    if (objc_getAssociatedObject(me, \&clk_cell_before) == nil) {\
        IMP own = NULL;\
        unsigned n = 0;\
        Method *all = class_copyMethodList(meta, \&n);\
        for (unsigned i = 0; i < n; i++)\
            if (method_getName(all[i]) == @selector(cellClass))\
                own = method_getImplementation(all[i]);\
        free(all);\
        if (own != NULL \&\& [NSBundle bundleForClass: me] != [NSBundle bundleForClass: [NSControl class]])\
            return; \/* die eigene Antwort der Klasse gilt *\/\
        objc_setAssociatedObject(me, \&clk_cell_before, [NSValue valueWithPointer: (void *) own], OBJC_ASSOCIATION_RETAIN);\
        class_replaceMethod(meta, @selector(cellClass), (IMP) clkCellClass, "#@:");\
    }\
    objc_setAssociatedObject(me, \&clk_cell_class, aClass, OBJC_ASSOCIATION_ASSIGN);/
# ClokeOS: Mausverfolgung nach Apples Vorbild in appkit/tracking.m
/^- \(void\) mouseDown: \(NSEvent \*\) event \{$/,/^\}$/d
