/* Logic Pro, Blatt "Neue Spur": die Auswahl der Spurart ist auf macOS in SwiftUI geschrieben, das ClokeOS nicht hat. Dieselbe Auswahl als
 * AppKit-Ansicht: je Gruppe (MIDI, Pattern, Session Player, Audio) eine Karte mit Symbol und Feldern; Maße am Mac abgenommen, Farben und Symbole
 * kommen zur Laufzeit aus Logics eigenem Bündel MAResources. Gewählt wird über die Methoden, die Logic für die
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
    {2, 4, "softwareInstrument", "Software Instrument"}, {2, 5, "externalMIDI", "External MIDI"},
    {3, 8, "drummer", "Drummer"}, {3, 10, "bassPlayer", "Bass Player"}, {3, 9, "keyboardPlayer", "Keyboard Player"},
    {5, 6, "micOrLine", "Mic or Line"}, {5, 7, "guitarOrBass", "Guitar or Bass"},
};
enum { KINDS = sizeof kinds / sizeof *kinds };
static const struct { NSInteger group; const char *key, *fallback, *color, *icon; } groups[] = {
    {1, "midi", "MIDI", "MidiOn", "MIDI"}, {2, "pattern", "Pattern", "PatternOn", "Pattern"},
    {3, "sessionPlayer", "Session Player", "DrummerOn", "Drummer"}, {5, "audio", "Audio", "AudioOn", "Audio"}};

static NSString *title(const char *key, const char *fallback) {
    Class c = NSClassFromString(@"NewTrackSheetStrings") ?: NSClassFromString(@"Logic.NewTrackSheetStrings");
    SEL s = sel_registerName(key);
    if (class_getClassMethod(c, s)) {
        id t = SEND(id)((id)c, s);
        if ([t isKindOfClass:[NSString class]] && [t length]) return t;
    }
    return @(fallback);
}

enum { COLW = 215, GAP = 10, PAD = 20, TOP = 23, CARDH = 228, BOTTOM = 28, ICON = 56, INSET = 16, FIRST = 116, TILE = 28, PITCH = 34 };
static CGSize total(void) { return CGSizeMake(4 * COLW + 3 * GAP + 2 * PAD, TOP + CARDH + BOTTOM); }
static CGRect card(int col) { return CGRectMake(PAD + col * (COLW + GAP), TOP, COLW, CARDH); }
static int column(int i) { int c = 0; while (groups[c].group != kinds[i].group) c++; return c; }
/* Feld der Spurart in einer Ansicht mit Ursprung oben links */
static CGRect tile(int i) {
    int row = 0;
    for (int k = 0; k < i; k++) row += kinds[k].group == kinds[i].group;
    CGRect c = card(column(i));
    return CGRectMake(c.origin.x + INSET, c.origin.y + FIRST + row * PITCH, COLW - 2 * INSET, TILE);
}

static id resources(void) {
    static id b;
    if (!b) b = [NSBundle bundleWithPath:[[[NSBundle mainBundle] privateFrameworksPath] stringByAppendingPathComponent:@"MAResources.framework"]];
    return b;
}
static id color(const char *name, CGFloat white, CGFloat alpha) {
    id c = nil;
    if ([(id)CLS("NSColor") respondsToSelector:S("colorNamed:bundle:")])
        c = SEND(id, id, id)(CLS("NSColor"), S("colorNamed:bundle:"), [@"Colors/NewTrackSheet/" stringByAppendingString:@(name)], resources());
    return c ?: SEND(id, CGFloat, CGFloat)(CLS("NSColor"), S("colorWithWhite:alpha:"), white, alpha);
}
static id icon(int c) { return SEND(id, id)(resources(), S("imageForResource:"), [@"Images/NewTrackSheet/Category/Small56/" stringByAppendingString:@(groups[c].icon)]); }
static void box(CGRect r, CGFloat radius, id fill, id line, CGFloat width) {
    if (line) r = CGRectInset(r, width / 2, width / 2);
    id p = SEND(id, CGRect, CGFloat, CGFloat)(CLS("NSBezierPath"), S("bezierPathWithRoundedRect:xRadius:yRadius:"), r, radius, radius);
    if (fill) { SEND(void)(fill, S("setFill")); SEND(void)(p, S("fill")); }
    if (line) { SEND(void)(line, S("setStroke")); SEND(void, CGFloat)(p, S("setLineWidth:"), width); SEND(void)(p, S("stroke")); }
}
static void centered(NSString *t, CGFloat size, CGFloat weight, id ink, CGFloat x, CGFloat y) {
    id font = SEND(id, CGFloat, CGFloat)(CLS("NSFont"), S("systemFontOfSize:weight:"), size, weight);
    NSDictionary *a = @{@"NSFont": font, @"NSColor": ink};
    CGSize s = SEND(CGSize, id)(t, S("sizeWithAttributes:"), a);
    SEND(void, CGPoint, id)(t, S("drawAtPoint:withAttributes:"), CGPointMake(round(x - s.width / 2), round(y - s.height / 2)), a);
}

static char managerKey;
static id manager(id view) { return objc_getAssociatedObject(view, &managerKey); }

static void choose(id m, int i) {
    if (num(m, S("selectedTrackType")) == kinds[i].type) return;
    if ([m respondsToSelector:S("selectGroupWithGroupID:")]) SEND(void, NSInteger)(m, S("selectGroupWithGroupID:"), kinds[i].group);
    for (int back = 0; back < 2; back++)
        for (int n = 0; n < 5 && num(m, S("selectedTrackType")) != kinds[i].type; n++) SEND(void)(m, back ? S("selectPreviousCategory") : S("selectNextCategory"));
}

static int hover = -1;
static NSInteger lastIn[4];   /* zuletzt gewählte Art je Gruppe: sie bleibt in den anderen Karten leicht gefüllt */
static void draw(id self, SEL _cmd, CGRect dirty) {
    NSInteger now = num(manager(self), S("selectedTrackType"));
    id label = SEND(id)(CLS("NSColor"), S("labelColor")), white = SEND(id)(CLS("NSColor"), S("whiteColor"));
    for (int i = 0; i < KINDS; i++) {
        int c = column(i);
        if (kinds[i].type == now || !lastIn[c]) lastIn[c] = kinds[i].type;
    }
    for (int c = 0; c < 4; c++) {
        CGRect r = card(c);
        BOOL on = NO, over = hover >= 0 && column(hover) == c;
        for (int i = 0; i < KINDS; i++) on |= column(i) == c && kinds[i].type == now;
        id tint = color(groups[c].color, .5, 1);
        box(r, 8, color("BackgroundOff", .25, 1), on ? tint : color(over ? "OutlineOffHover" : "OutlineOff", .5, over ? .5 : .25), on ? 2 : 1);
        CGRect i = CGRectMake(r.origin.x + (COLW - ICON) / 2., r.origin.y + 16, ICON, ICON);
        id im = icon(c);
        if (im) SEND(void, CGRect, CGRect, NSUInteger, CGFloat, BOOL, id)(im, S("drawInRect:fromRect:operation:fraction:respectFlipped:hints:"), i, CGRectZero, 2, 1, YES, nil);
        else box(i, ICON / 2., tint, nil, 0);
        centered(title(groups[c].key, groups[c].fallback), 17, .3, label, r.origin.x + COLW / 2., r.origin.y + 92);
    }
    for (int i = 0; i < KINDS; i++) {
        BOOL on = kinds[i].type == now, kept = !on && lastIn[column(i)] == kinds[i].type;
        CGRect r = tile(i);
        id tint = color(groups[column(i)].color, .5, 1);
        if (on) box(r, 6, SEND(id, CGFloat, id)(tint, S("blendedColorWithFraction:ofColor:"), .15, white) ?: tint, nil, 0);
        else if (kept) box(r, 6, color(hover == i ? "ButtonFillOffHover" : "ButtonFillOff", .5, .1), nil, 0);
        else box(r, 6, hover == i ? color("ButtonOutlineFillOffHover", .5, .05) : nil, color(hover == i ? "ButtonOutlineOffHover" : "ButtonOutlineOff", .5, .1), 1);
        centered(title(kinds[i].key, kinds[i].fallback), 13, 0, on ? white : label, CGRectGetMidX(r), CGRectGetMidY(r));
    }
}
static void moved(id self, SEL _cmd, id event) {
    CGPoint p = SEND(CGPoint, CGPoint, id)(self, S("convertPoint:fromView:"), SEND(CGPoint)(event, S("locationInWindow")), nil);
    int h = -1;
    for (int i = 0; i < KINDS; i++) if (CGRectContainsPoint(tile(i), p)) h = i;
    if (h != hover) { hover = h; SEND(void, BOOL)(self, S("setNeedsDisplay:"), YES); }
}
static void left(id self, SEL _cmd, id event) { if (hover >= 0) { hover = -1; SEND(void, BOOL)(self, S("setNeedsDisplay:"), YES); } }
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
    class_addMethod(c, S("mouseMoved:"), (IMP)moved, "v@:@");
    class_addMethod(c, S("mouseExited:"), (IMP)left, "v@:@");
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
    Class ta = NSClassFromString(@"NSTrackingArea");   /* mouseMoved, mouseEntered/Exited; immer aktiv, sichtbarer Bereich */
    if (ta) SEND(void, id)(v, S("addTrackingArea:"), SEND(id, CGRect, NSUInteger, id, id)([ta alloc], S("initWithRect:options:owner:userInfo:"), CGRectZero, 0x01 | 0x02 | 0x80 | 0x200, v, nil));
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
