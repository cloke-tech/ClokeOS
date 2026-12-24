/* Logic Pro, Blatt "Neue Spur": die Auswahl der Spurart ist auf macOS in SwiftUI geschrieben, das ClokeOS nicht hat. Dieselbe Auswahl als
 * AppKit-Ansicht: je Gruppe (MIDI, Pattern, Session Player, Audio) eine Spalte mit Feldern. Gewählt wird über die Methoden, die Logic für die
 * Pfeiltasten hat (selectGroupWithGroupID:, selectNextCategory), der Rest des Blatts bleibt Logics eigener.
 * Die Ansichtsklasse entsteht zur Laufzeit, weil diese Bibliothek vor AppKit geladen wird. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdio.h>

#define SEND(R, ...) ((R (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define S(n) NSSelectorFromString(@n)
#define CLS(n) ((id)NSClassFromString(@n))
static NSInteger num(id o, SEL s) { return SEND(NSInteger)(o, s); }

typedef struct { NSInteger group, type; const char *key, *fallback; } Kind;
static const Kind kinds[] = {
    {1, 1, "softwareInstrument", "Software Instrument"}, {1, 2, "externalMIDI", "External MIDI"},
    {2, 4, "softwareInstrument", "Software Instrument"}, {2, 5, "drumMachineDesigner", "Drum Machine Designer"},
    {3, 8, "drummer", "Drummer"}, {3, 10, "bassPlayer", "Bass Player"}, {3, 9, "keyboardPlayer", "Keyboard Player"},
    {5, 6, "micOrLine", "Mic or Line"}, {5, 7, "guitarOrBass", "Guitar or Bass"},
};
enum { KINDS = sizeof kinds / sizeof *kinds };
static const struct { NSInteger group; const char *key, *fallback; } groups[] = {
    {1, "midi", "MIDI"}, {2, "pattern", "Pattern"}, {3, "sessionPlayer", "Session Player"}, {5, "audio", "Audio"}};

static NSString *title(const char *key, const char *fallback) {
    Class c = NSClassFromString(@"NewTrackSheetStrings") ?: NSClassFromString(@"Logic.NewTrackSheetStrings");
    SEL s = sel_registerName(key);
    if (class_getClassMethod(c, s)) {
        id t = SEND(id)((id)c, s);
        if ([t isKindOfClass:[NSString class]] && [t length]) return t;
    }
    return @(fallback);
}

enum { COLW = 162, GAP = 12, PAD = 20, TOP = 8, HEAD = 22, TILE = 44, TGAP = 8, ROWS = 3 };
static CGSize total(void) { return CGSizeMake(4 * COLW + 3 * GAP + 2 * PAD, TOP + HEAD + ROWS * TILE + (ROWS - 1) * TGAP); }
/* Feld der Spurart in einer Ansicht mit Ursprung oben links */
static CGRect tile(int i) {
    int col = 0, row = 0;
    while (groups[col].group != kinds[i].group) col++;
    for (int k = 0; k < i; k++) row += kinds[k].group == kinds[i].group;
    return CGRectMake(PAD + col * (COLW + GAP), TOP + HEAD + row * (TILE + TGAP), COLW, TILE);
}

static char managerKey;
static id manager(id view) { return objc_getAssociatedObject(view, &managerKey); }

static void choose(id m, int i) {
    if (num(m, S("selectedTrackType")) == kinds[i].type) return;
    if ([m respondsToSelector:S("selectGroupWithGroupID:")]) SEND(void, NSInteger)(m, S("selectGroupWithGroupID:"), kinds[i].group);
    for (int back = 0; back < 2; back++)
        for (int n = 0; n < 5 && num(m, S("selectedTrackType")) != kinds[i].type; n++) SEND(void)(m, back ? S("selectPreviousCategory") : S("selectNextCategory"));
}

static void draw(id self, SEL _cmd, CGRect dirty) {
    NSInteger now = num(manager(self), S("selectedTrackType"));
    id font = SEND(id, CGFloat)(CLS("NSFont"), S("systemFontOfSize:"), 13), bold = SEND(id, CGFloat)(CLS("NSFont"), S("boldSystemFontOfSize:"), 11);
    id label = SEND(id)(CLS("NSColor"), S("labelColor")), second = SEND(id)(CLS("NSColor"), S("secondaryLabelColor")), accent = SEND(id)(CLS("NSColor"), S("controlAccentColor")),
       white = SEND(id)(CLS("NSColor"), S("whiteColor"));
    for (int c = 0; c < 4; c++)
        SEND(void, CGPoint, id)(title(groups[c].key, groups[c].fallback), S("drawAtPoint:withAttributes:"), CGPointMake(PAD + c * (COLW + GAP) + 2, TOP + 2), @{@"NSFont": bold, @"NSColor": second});
    for (int i = 0; i < KINDS; i++) {
        BOOL on = kinds[i].type == now;
        CGRect r = tile(i);
        id fill = on ? accent : SEND(id, CGFloat)(label, S("colorWithAlphaComponent:"), .09);
        SEND(void)(fill, S("setFill"));
        SEND(void)(SEND(id, CGRect, CGFloat, CGFloat)(CLS("NSBezierPath"), S("bezierPathWithRoundedRect:xRadius:yRadius:"), r, 8, 8), S("fill"));
        NSString *t = title(kinds[i].key, kinds[i].fallback);
        NSDictionary *a = @{@"NSFont": font, @"NSColor": on ? white : label};
        CGSize s = SEND(CGSize, id)(t, S("sizeWithAttributes:"), a);
        SEND(void, CGPoint, id)(t, S("drawAtPoint:withAttributes:"), CGPointMake(floor(r.origin.x + (r.size.width - s.width) / 2), floor(r.origin.y + (r.size.height - s.height) / 2)), a);
    }
}
static void down(id self, SEL _cmd, id event) {
    CGPoint p = SEND(CGPoint)(event, S("locationInWindow"));
    p = SEND(CGPoint, CGPoint, id)(self, S("convertPoint:fromView:"), p, nil);
    id m = manager(self);
    for (int i = 0; i < KINDS; i++)
        if (CGRectContainsPoint(tile(i), p)) {
            choose(m, i);
            SEND(void, BOOL)(self, S("setNeedsDisplay:"), YES);
            if (num(event, S("clickCount")) == 2 && [m respondsToSelector:S("doubleActionHandler")]) {
                void (^h)(void) = SEND(id)(m, S("doubleActionHandler"));
                if (h) h();
            }
        }
}
static void key(id self, SEL _cmd, id event) {
    NSString *c = SEND(id)(event, S("charactersIgnoringModifiers"));
    unichar u = [c length] ? [c characterAtIndex:0] : 0;
    SEL s = u == 0xF700 ? S("selectPreviousCategory") : u == 0xF701 ? S("selectNextCategory") : u == 0xF702 ? S("selectPreviousGroup") : u == 0xF703 ? S("selectNextGroup") : NULL;
    if (s && [manager(self) respondsToSelector:s]) {
        SEND(void)(manager(self), s);
        SEND(void, BOOL)(self, S("setNeedsDisplay:"), YES);
        return;
    }
    struct objc_super sup = {self, NSClassFromString(@"NSView")};
    ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&sup, _cmd, event);
}
static BOOL yes(id self, SEL _cmd) { return YES; }
static CGSize size(id self, SEL _cmd) { return total(); }

static Class viewClass(void) {
    static Class c;
    if (c) return c;
    c = objc_allocateClassPair(NSClassFromString(@"NSView"), "ClkNewTrackSelector", 0);
    class_addMethod(c, S("drawRect:"), (IMP)draw, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod(c, S("mouseDown:"), (IMP)down, "v@:@");
    class_addMethod(c, S("keyDown:"), (IMP)key, "v@:@");
    class_addMethod(c, S("isFlipped"), (IMP)yes, "B@:");
    class_addMethod(c, S("acceptsFirstResponder"), (IMP)yes, "B@:");
    class_addMethod(c, S("intrinsicContentSize"), (IMP)size, "{CGSize=dd}@:");
    objc_registerClassPair(c);
    return c;
}

static id selector(id self, SEL _cmd) {
    CGSize t = total();
    id v = SEND(id, CGRect)([viewClass() alloc], S("initWithFrame:"), CGRectMake(0, 0, t.width, t.height));
    objc_setAssociatedObject(v, &managerKey, self, OBJC_ASSOCIATION_ASSIGN);   /* der Verwalter hält das Blatt und damit die Ansicht */
    SEND(void, BOOL)(v, S("setTranslatesAutoresizingMaskIntoConstraints:"), NO);
    SEND(void, BOOL)(SEND(id, CGFloat)(SEND(id)(v, S("widthAnchor")), S("constraintEqualToConstant:"), t.width), S("setActive:"), YES);
    SEND(void, BOOL)(SEND(id, CGFloat)(SEND(id)(v, S("heightAnchor")), S("constraintEqualToConstant:"), t.height), S("setActive:"), YES);
    return v;
}

__attribute__((constructor)) static void init(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:@"NSApplicationWillFinishLaunchingNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
        for (NSString *c in @[ @"_TtC5Logic36NewTrackSheetAdvancedCategoryManager", @"_TtC5Logic38NewTrackSheetGarageBandCategoryManager" ]) {
            Method m = class_getInstanceMethod(NSClassFromString(c), S("createCategorySelector"));
            if (m) method_setImplementation(m, (IMP)selector);
        }
    }];
}
