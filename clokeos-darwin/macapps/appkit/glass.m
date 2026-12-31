/* Bedienelemente aus Liquid Glass, gezeichnet mit demselben Baukasten wie der Schreibtisch (pd26/glass/CLGlass.m, Regeln wie in pd26/theme/CLTheme.m):
 * Knöpfe, Kästchen, Regler, Stufenwähler, Segmente, Reiter, Felder, Fortschritt, Pegel, Farbfeld, Pfadleiste. Akzentfarbe ist die des Benutzers.
 * Maße nach einer Galerie aller Elemente am Mac (macOS 27); Cocotron zeichnete hier noch Windows-95-Kanten, Rot als „FIXME“ oder gar nichts.
 * Methoden, die in Cocotron selbst in Kategorien stehen (NSGraphicsStyle), werden zur Ladezeit ersetzt, sonst entschiede die Reihenfolge beim Linken. */
#import "clkclassic.h"
#import <AppKit/AppKit.h>
#import <AppKit/NSGraphicsStyle.h>
#import <objc/runtime.h>
#import <objc/message.h>
/* der Baukasten bleibt in dieser Datei: Programme bringen ihn teils selbst mit */
#define CLBackdrop ClkGlassBackdrop
#pragma GCC visibility push(hidden)
#include "../../pd26/glass/CLGlass.m"
#pragma GCC visibility pop

@interface NSView (ClkGlassPriv)
- (NSGraphicsStyle *) graphicsStyle;
@end
@interface NSColor (ClkGlassPriv)
+ (NSColor *) systemRedColor;
+ (NSColor *) systemYellowColor;
+ (NSColor *) systemGreenColor;
+ (NSColor *) secondaryLabelColor;
+ (NSColor *) tertiaryLabelColor;
@end

static BOOL dark, flipped;
static NSRect box;

static BOOL dark_now(void) {
    SEL s = sel_registerName("_clokeIsDark"); Class a = objc_getClass("NSAppearance");
    return [a respondsToSelector: s] && ((BOOL (*)(id, SEL)) objc_msgSend)(a, s);
}
static void start(NSRect r, NSView *v) { dark = dark_now(); flipped = [v isFlipped]; box = r; }
/* Punkt vom sichtbaren oberen linken Eck des Teils */
static NSPoint at(CGFloat x, CGFloat y) { return NSMakePoint(NSMinX(box) + x, flipped ? NSMinY(box) + y : NSMaxY(box) - y); }
static NSRect from(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return NSMakeRect(NSMinX(box) + x, flipped ? NSMinY(box) + y : NSMaxY(box) - y - h, w, h); }
static NSColor *ink(CGFloat light, CGFloat night) { return [NSColor colorWithCalibratedWhite: dark ? 1 : 0 alpha: dark ? night : light]; }
static void fill(NSRect r, CGFloat radius, NSColor *c) {
    radius = MIN(radius, MIN(NSWidth(r), NSHeight(r)) / 2);
    [c setFill];
    [[NSBezierPath bezierPathWithRoundedRect: r xRadius: radius yRadius: radius] fill];
}
static void line(const CGFloat *p, int n, CGFloat width, NSColor *c) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint: at(p[0], p[1])];
    for (int i = 1; i < n; i++) [path lineToPoint: at(p[2 * i], p[2 * i + 1])];
    [path setLineWidth: width];
    [path setLineCapStyle: NSRoundLineCapStyle];
    [path setLineJoinStyle: NSRoundLineJoinStyle];
    [c setStroke];
    [path stroke];
}
static void chevron(CGFloat x, CGFloat y, CGFloat w, CGFloat h, BOOL up, CGFloat width, NSColor *c) {
    CGFloat d = up ? -1 : 1, p[] = { x - w / 2, y - d * h / 2, x, y + d * h / 2, x + w / 2, y - d * h / 2 };
    line(p, 3, width, c);
}
static void arrow(CGFloat x, CGFloat y, BOOL right, CGFloat size, CGFloat width, NSColor *c) {
    CGFloat d = (right ? 1 : -1) * size / 2, p[] = { x - d, y - size, x + d, y, x - d, y + size };
    line(p, 3, width, c);
}
static void text(NSString *s, CGFloat x, CGFloat y, CGFloat size, BOOL bold, NSColor *c, int align) {   /* align 0 links, 1 mittig; y ist die Mitte */
    NSDictionary *a = @{ NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize: size] : [NSFont systemFontOfSize: size], NSForegroundColorAttributeName: c };
    NSSize z = [s sizeWithAttributes: a];
    NSRect r = from(align ? x - z.width / 2 : x, y - z.height / 2, z.width, z.height);
    [s drawAtPoint: r.origin withAttributes: a];
}
/* Glaskörper in einer Ansicht: der weiche Schatten nur, wenn sie rundum Platz dafür lässt, sonst schnitte ihr Rand ihn zu einer grauen Kante ab */
static void glass(NSRect r, CGFloat radius, CLGlassStyle style, NSColor *tint, unsigned st, NSView *v) {
    if (!(st & CLFlat) && !(v && NSContainsRect([v bounds], NSInsetRect(r, 0, -3)))) st |= CLFlat;
    CLDrawGlass(r, radius, style, tint, st, nil);
}
static unsigned night(void) { return dark ? CLDark : 0; }

NSColor *ClkAccentColor(void) { return CLAccent(); }   /* Farbtabelle in appearance.m */

#pragma mark Knöpfe

/* Eigengröße eines Knopfs mit Rahmen je Stil und Größe, auf dem Mac gemessen (macOS 27: compat-Test bsz, 14 Stile × 3 Größen × 4 Inhalte) */
static int toggle_kind(NSButtonCell *c) {   /* 1 Kästchen, 2 Kreis */
    NSString *a = [[c image] name], *b = [[c alternateImage] name];
    return [a isEqual: @"NSSwitch"] || [b isEqual: @"NSSwitch"] || [b isEqual: @"NSHighlightedSwitch"] ? 1 : [a isEqual: @"NSRadioButton"] || [b isEqual: @"NSRadioButton"] ? 2 : 0;
}
BOOL ClkButtonSize(NSButtonCell *c, NSSize *out) {
    static const CGFloat H[5] = {24, 20, 16, 28, 36}, pad[5] = {8, 6, 2, 12, 20}, wide[5] = {24, 20, 16, 28, 36}, pw8[5] = {8, 6, 6, 8, 8}, h8[5] = {25, 19, 16, 25, 25},
                         pw11[5] = {12, 10, 8, 12, 12}, h11[5] = {23, 19, 16, 23, 23};
    int toggle = ![c isBordered] && ![c isKindOfClass: [NSMenuItemCell class]] ? toggle_kind(c) : 0;
    if (toggle && !ClkClassic()) {
        int z = (int) [c controlSize];
        *out = NSMakeSize([[c title] length] ? ceil([[c attributedTitle] size].width * 2 - .001) / 2 + (z == 1 ? 18 : z == 2 ? 16 : z > 2 ? 24 : 22) : 16, z == 1 ? 14 : z == 2 ? 12 : z > 2 ? 18 : 16);
        return YES;
    }
    if (toggle) {
        static const float room[] = {24, 20, 18, 26}, bare[] = {14, 12, 10, 16};
        int z = MIN(3, MAX(0, (int) [c controlSize]));
        NSEdgeInsets in = ClkClassicInsets(toggle == 1 ? CLS_CHECK : CLS_RADIO, z, 0);
        *out = NSMakeSize(([[c title] length] ? ceil([[c attributedTitle] size].width - .001) + room[z] : bare[z]) + in.left + in.right, ClkClassicHeight(CLS_CHECK, z, 0) + in.top + in.bottom);
        return YES;
    }
    if (![c isBordered] || [c isKindOfClass: [NSMenuItemCell class]] || [c isKindOfClass: [NSPopUpButtonCell class]]) return NO;
    if (ClkClassic()) {
        NSSize b;
        NSEdgeInsets in;
        if (ClkClassicButton(c, &b, &in)) { *out = NSMakeSize(b.width + in.left + in.right, b.height + in.top + in.bottom); return YES; }
    }
    int z = (int) [c controlSize] >= 0 && (int) [c controlSize] < 5 ? (int) [c controlSize] : 0, style = (int) [c bezelStyle], pos = [c imagePosition];
    if (style == 9 || style == 14) { *out = NSMakeSize(H[z], H[z]); return YES; }
    NSAttributedString *t = pos == NSImageOnly || ![[c title] length] ? nil : style == 15
        ? [[[NSAttributedString alloc] initWithString: [c title] attributes: @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 11]}] autorelease] : [c attributedTitle];
    NSSize ts = t ? [t size] : NSZeroSize, im = [c image] && pos != NSNoImage ? [[c image] size] : NSZeroSize;
    BOOL old = style == 6 || style == 8 || style == 10 || style == 11;   /* alte Zellen: Text ganzzahlig mit 2 Punkt Rand je Seite, 6 vor dem Bild */
    CGFloat tw = !t ? 0 : old ? ceil(ts.width - .001) + 4 : ceil(ts.width * 2 - .001) / 2, th = t ? floor(ts.height + .5) : 0, w, h;
    if (t && im.width > 0 && pos != NSImageOverlaps) {
        if (pos == NSImageAbove || pos == NSImageBelow) { w = MAX(tw, im.width); h = th + 2 + im.height; }
        else { w = tw + im.width + (old ? 6 : 2); h = MAX(th, im.height); }
    } else { w = MAX(tw, im.width); h = MAX(th, im.height); }
    switch (style) {
    case 1: case 12: case 13: *out = NSMakeSize(MAX(w, 10) + wide[z], H[z]); return YES;
    case 2: case 16: *out = NSMakeSize(MAX(w, 10) + wide[z], MAX(h, 10) + pad[z]); return YES;
    case 7: *out = NSMakeSize(MAX(w, 10) + pad[z], MAX(h, 10) + pad[z]); return YES;
    case 15: *out = NSMakeSize(MAX(w, 10) + 8, MAX(h, 10) + 4); return YES;
    case 6: *out = NSMakeSize(w + 6, h + 6); return YES;
    case 10: *out = NSMakeSize(w + 2, h + 6); return YES;
    case 8: *out = NSMakeSize(w + pw8[z], MAX(h8[z], im.height + 4)); return YES;
    case 11: *out = NSMakeSize(w + pw11[z], MAX(h11[z], im.height)); return YES;
    }
    return NO;
}
/* so weit ragt der Rahmen dieser Stile (Platz für den Schatten) über das sichtbare Rechteck hinaus */
NSEdgeInsets ClkButtonInsets(NSButtonCell *c) {
    NSEdgeInsets classic;
    int toggle = ![c isBordered] && ClkClassic() ? toggle_kind(c) : 0;
    if (toggle) return ClkClassicInsets(toggle == 1 ? CLS_CHECK : CLS_RADIO, (int) [c controlSize], 0);
    if ([c isBordered] && ![c isKindOfClass: [NSMenuItemCell class]] && ![c isKindOfClass: [NSPopUpButtonCell class]] && ClkClassic() && ClkClassicButton(c, NULL, &classic))
        return classic;
    if ([c isBordered] && ![c isKindOfClass: [NSMenuItemCell class]] && ![c isKindOfClass: [NSPopUpButtonCell class]])
        switch ((int) [c bezelStyle]) {
        case 8: return NSEdgeInsetsMake(2, 2, 3, 2);
        case 10: return NSEdgeInsetsMake(1, 0, 1, 0);
        case 11: return NSEdgeInsetsMake(1, 1, 2, 1);
        }
    return NSEdgeInsetsMake(0, 0, 0, 0);
}

@interface NSButtonCell (ClkGlassPriv)
- (NSRect) getControlSizeAdjustment: (BOOL) flipped;
- (NSRect) _clkOldAdjustment: (BOOL) flipped;   /* NSButtonCell.m.sed */
- (BOOL) isVisuallyHighlighted;
@end

@implementation NSButtonCell (ClkGlass)
/* Cocotrons Näherung an Aquas Ränder, für Bild und Titel; bei alten Maßen genau: der Körper, regulär sitzt der Titel 1 über seiner Mitte (Test kpt) */
- (NSRect) getControlSizeAdjustment: (BOOL) flipped {
    NSEdgeInsets in;
    NSSize body;
    if (![self isBordered] && ClkClassic() && toggle_kind(self)) {   /* links Luft bis zum Ausrichtungsrechteck */
        in = ClkButtonInsets(self);
        return NSMakeRect(in.left, 0, in.left, 0);
    }
    BOOL plain = [self isBordered] && ![self isKindOfClass: [NSPopUpButtonCell class]] && ![self isKindOfClass: [NSComboBoxCell class]] && ![[self controlView] isKindOfClass: [NSSegmentedControl class]];
    /* neue Maße: der Rahmen ist so breit wie der Körper, der sitzt in der Mitte (am Mac gemessen, Höhen 20 bis 40, drei Größen) */
    if (plain && !ClkClassic() && _bezelStyle == NSRoundedBezelStyle) return NSZeroRect;
    if (!plain || !ClkClassic() || !ClkClassicButton(self, NULL, &in)) return [self _clkOldAdjustment: flipped];
    ClkClassicButton(self, &body, NULL);
    NSView *v = [self controlView];
    CGFloat full = body.height + in.top + in.bottom;
    NSRect f = NSMakeRect(0, 0, 100, [v isKindOfClass: [NSButton class]] ? NSHeight([v bounds]) : full);
    NSRect b = ClkClassicBody(f, flipped, in, _bezelStyle == 2 ? MAX(body.height, NSHeight(f) - in.top - in.bottom) : body.height);
    CGFloat up = (_controlSize == 0 || _controlSize == 3) && (_bezelStyle == 1 || _bezelStyle == 12 || _bezelStyle == 13) ? (flipped ? -1 : 1) : 0;
    return NSMakeRect(in.left, NSMinY(b) + up, in.left + in.right, NSHeight(f) - NSHeight(b));
}
- (BOOL) isOpaque { return NO; }   /* runde Ecken und Glas: was dahinter liegt, gehört dazu */
- (void) drawBezelWithFrame: (NSRect) f inView: (NSView *) v {
    NSEdgeInsets room;
    NSSize body;
    BOOL classic = [self isBordered] && ClkClassic() && ![self isKindOfClass: [NSPopUpButtonCell class]] && ClkClassicButton(self, NULL, &room) && ClkClassicButton(self, &body, NULL);
    NSRect adj = classic ? NSZeroRect : [self getControlSizeAdjustment: [v isFlipped]];
    if ([self bezelStyle] == NSRoundedBezelStyle && [self controlSize] >= 3) adj = NSZeroRect;   /* groß: der Rahmen ist der Körper */
    f.size.width -= adj.size.width;
    f.size.height -= adj.size.height;
    f.origin.x += adj.origin.x;
    f.origin.y += adj.origin.y;
    int style = (int) _bezelStyle;
    if (style == 5) return;   /* Aufklappdreieck: nur das Zeichen */
    if (![self isBordered]) {
        if (style == 1 || style == 0) [[v graphicsStyle] drawUnborderedButtonInRect: f defaulted: NO];
        return;
    }
    if (classic) f = ClkClassicBody(f, [v isFlipped], room, _bezelStyle == 2 ? MAX(body.height, NSHeight(f) - room.top - room.bottom) : body.height);
    else if (NSHeight(f) > 14) {
        NSEdgeInsets in = ClkButtonInsets(self);
        f = NSMakeRect(NSMinX(f) + in.left, NSMinY(f) + ([v isFlipped] ? in.top : in.bottom), NSWidth(f) - in.left - in.right, NSHeight(f) - in.top - in.bottom);
    }
    if (NSWidth(f) < 2 || NSHeight(f) < 2) return;
    BOOL down = ([self highlightsBy] & NSPushInCellMask) && [self isHighlighted], on = [self isVisuallyHighlighted] && !down;
    BOOL first = [self isEnabled] && style == 1 && [[self keyEquivalent] isEqualToString: @"\r"] && ![self isKindOfClass: [NSPopUpButtonCell class]];
    unsigned st = (down ? CLPressed : 0) | ([self isEnabled] ? 0 : CLDisabled);
    CGFloat radius = -1;

    if (!classic && (style == 1 || style == 14)) {   /* der Körper ist niedriger als das Feld, das alte Programme dafür vorsehen (32) */
        CGFloat want = [self controlSize] == NSSmallControlSize ? 20 : [self controlSize] == NSMiniControlSize ? 16 : [self controlSize] == 3 ? 28 : 24;
        if (NSHeight(f) > want && (style == 1 || NSHeight(f) <= want + 8)) f = NSInsetRect(f, 0, floor((NSHeight(f) - want) / 2)), f.size.height = want;
    }
    start(f, v);
    st |= night();
    CGFloat w = NSWidth(f), h = NSHeight(f);
    switch (style) {
    case 12: case 15:   /* roundRect, inline */
        fill(f, h, on ? [CLAccent() colorWithAlphaComponent: .85] : down ? ink(.16, .24) : ink(.07, .12));
        return;
    case 13:            /* recessed */
        if (on || down) fill(f, h, ink(.12, .18));
        return;
    case 7: case 9: {   /* rund, Hilfe */
        CGFloat d = MIN(w, h);
        if (style == 9) d = MIN(d, [self controlSize] == 3 ? 28 : 24);
        glass(from(floor((w - d) / 2), floor((h - d) / 2), d, d), -1, on ? CLGlassProminent : CLGlassRegular, nil, st, v);
        if (style == 9) text(@"?", w / 2, h / 2, d * .6, YES, ink([self isEnabled] ? .75 : .3, [self isEnabled] ? .9 : .35), 1);
        return;
    }
    case 14:            /* rundes Aufklappdreieck */
        glass(f, 7, CLGlassRegular, nil, st, v);
        chevron(w / 2, h / 2, 8, 4, [self state] != 0, 1.7, ink(.7, .85));
        return;
    case 2: case 6: case 10:
        radius = MIN(7, h / 3);
        break;
    case 8: case 11:    /* textured: an = getönt */
        glass(f, h > 30 ? 9 : -1, CLGlassRegular, on ? [CLAccent() colorWithAlphaComponent: .30] : nil, st, v);
        return;
    default:
        if (h > 30) radius = 12;
    }
    BOOL red = !first && style == 1 && [v respondsToSelector: @selector(hasDestructiveAction)] && [(id) v hasDestructiveAction];
    glass(f, radius, first || on ? CLGlassProminent : CLGlassRegular, red ? [[NSColor systemRedColor] colorWithAlphaComponent: .28] : nil, st, v);
}
@end

/* Kästchen und Kreise, aufgerufen aus NSGraphicsStyle drawButtonImage: (Sed); kind 1 Kästchen, 2 Kreis, +4 an */
void ClkDrawToggle(int kind, NSRect r, BOOL enabled, BOOL mixed) {
    BOOL round = (kind & 3) == 2, on = (kind & 4) || mixed;
    dark = dark_now(), flipped = NO, box = r;
    CGFloat w = MIN(NSWidth(r), NSHeight(r)), s = w / 14, rad = round ? -1 : 4.2 * s;
    unsigned st = night() | CLFlat | (enabled ? 0 : CLDisabled);
    NSRect b = from(floor((NSWidth(r) - w) / 2), floor((NSHeight(r) - w) / 2), w, w);
    box = b;
    glass(b, rad, on ? CLGlassProminent : CLGlassField, nil, st, nil);
    if (!on) {
        CGFloat rr = round ? w / 2 - .5 : rad - .5;
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect: NSInsetRect(b, .5, .5) xRadius: rr yRadius: rr];
        [ink(enabled ? .20 : .08, enabled ? .22 : .10) setStroke];
        [ring setLineWidth: 1];
        [ring stroke];
        return;
    }
    NSColor *mark = [NSColor colorWithCalibratedWhite: 1 alpha: enabled ? 1 : .6];
    if (mixed) { CGFloat p[] = { 4 * s, 7 * s, 10 * s, 7 * s }; line(p, 2, 2 * s, mark); }
    else if (round) fill(NSInsetRect(b, 4.4 * s, 4.4 * s), w, mark);
    else { CGFloat p[] = { 3.8 * s, 7.4 * s, 6.1 * s, 9.9 * s, 10.3 * s, 4.4 * s }; line(p, 3, 1.8 * s, mark); }
}
void ClkDrawSwitch(NSRect r, BOOL on, BOOL enabled, NSView *v) { start(r, v); CLDrawSwitch(r, on, night() | (enabled ? 0 : CLDisabled)); }

/* runder Textfeldrahmen (Suchfelder), aus NSTextFieldCell drawWithFrame:inView: */
void ClkDrawRoundBezel(NSRect f) { dark = dark_now(); CLDrawGlass(f, -1, CLGlassField, nil, night() | CLFlat, nil); }

/* Popup- und Pulldown-Knöpfe: aus appearance.m */
/* sizeToFit richtet sich nach dem längsten Eintrag, auch beim Pulldown (Test kpm) */
NSSize ClkClassicPopUpSize(NSPopUpButtonCell *c) {
    int z = (int) [c controlSize];
    NSEdgeInsets in = ClkClassicInsets(CLS_POPUP, z, 0);
    CGFloat w = 0;
    for (NSMenuItem *i in [c itemArray]) w = MAX(w, [[i title] sizeWithAttributes: @{NSFontAttributeName: [c font] ?: [NSFont systemFontOfSize: 13]}].width);
    return NSMakeSize(ceil(w - .001) + ([c pullsDown] ? 58 : 67), ClkClassicHeight(CLS_POPUP, z, 0) + in.top + in.bottom);
}
BOOL ClkClassicPopUp(NSPopUpButtonCell *c) { return [c isBordered] && [c bezelStyle] == NSRoundedBezelStyle && ClkClassic(); }
void ClkDrawPopUpBezel(NSPopUpButtonCell *c, NSRect f, NSRect arrows, NSView *v) {
    if (ClkClassicPopUp(c)) arrows.origin.x -= ClkClassicInsets(CLS_POPUP, (int) [c controlSize], 0).right;
    start(f, v);
    unsigned st = night() | ([c isHighlighted] ? CLPressed : 0) | ([c isEnabled] ? 0 : CLDisabled);
    CGFloat h = NSHeight(f), want = [c controlSize] == NSSmallControlSize ? 20 : [c controlSize] == NSMiniControlSize ? 16 : 24;
    BOOL plain = ![c isBordered];   /* rahmenlos: nur Titel und Pfeile */
    if (!plain && ClkClassicPopUp(c)) f = ClkClassicBody(f, [v isFlipped], ClkClassicInsets(CLS_POPUP, (int) [c controlSize], 0), ClkClassicHeight(CLS_POPUP, (int) [c controlSize], 0));
    else if (!plain && h > want && h <= want + 4) f = NSInsetRect(f, 0, floor((h - want) / 2)), f.size.height = want;
    if (!plain) glass(f, NSHeight(f) > 30 ? 12 : -1, CLGlassRegular, nil, st, v);
    if ([c arrowPosition] == NSPopUpNoArrow) return;
    box = f;
    CGFloat x = NSMidX(arrows) - NSMinX(f), y = NSHeight(f) / 2, k = [c controlSize] != NSRegularControlSize || (NSHeight(f) < 20 && !plain) ? .8 : 1;
    if (plain) x = [c arrowPosition] == NSPopUpArrowAtCenter && [c bezelStyle] == 0 ? floor(NSWidth(f) / 2) + 2.5 : NSWidth(f) - 9, k *= .9;
    NSColor *col = ink([c isEnabled] ? .62 : .25, [c isEnabled] ? .78 : .3);
    if ([c pullsDown]) chevron(x, y + .5, 7 * k, 3.6 * k, NO, 1.6, col);
    else chevron(x, y - 3.6 * k, 6 * k, 3 * k, YES, 1.5, col), chevron(x, y + 3.6 * k, 6 * k, 3 * k, NO, 1.5, col);
}

#pragma mark Regler

@interface NSSliderCell (ClkGlassPriv)
- (NSRect) knobRectFlipped: (BOOL) f;
- (NSRect) rectOfTickMarkAtIndex: (NSInteger) i;
- (BOOL) isVertical;
@end
@implementation NSSliderCell (ClkGlass)
- (void) drawBarInside: (NSRect) f flipped: (BOOL) fl {
    dark = dark_now();
    CGFloat rad = MIN(f.size.width, f.size.height);
    BOOL en = [self isEnabled], up = [self isVertical];
    fill(f, rad, ink(en ? .10 : .06, en ? .17 : .10));
    if ([self numberOfTickMarks] > 0) return;
    NSRect knob = [self knobRectFlipped: fl], on = f;
    if (up) {
        if (fl) on.origin.y = NSMidY(knob);
        on.size.height = fl ? NSMaxY(f) - NSMidY(knob) : NSMidY(knob) - f.origin.y;
    } else on.size.width = NSMidX(knob) - f.origin.x;
    if (on.size.width > 0 && on.size.height > 0) fill(on, rad, [CLAccent() colorWithAlphaComponent: en ? 1 : .4]);
}
- (void) drawKnob: (NSRect) r {
    dark = dark_now();
    unsigned st = ([self isHighlighted] ? CLPressed : 0) | ([self isEnabled] ? 0 : CLDisabled);
    glass(NSMakeRect(floor(r.origin.x), floor(r.origin.y), r.size.width, r.size.height), -1, CLGlassRegular,
                [NSColor colorWithCalibratedWhite: dark ? .86 : 1 alpha: .96], st, nil);
}
/* kleine Punkte neben der Spur, vom Knopf nicht verdeckt */
- (void) drawTickMarks {
    dark = dark_now();
    NSRect knob = [self knobRectFlipped: [[self controlView] isFlipped]];
    BOOL fl = [[self controlView] isFlipped], up = [self isVertical], before = [self tickMarkPosition] == NSTickMarkAbove;
    for (NSInteger i = 0; i < [self numberOfTickMarks]; i++) {
        NSRect t = [self rectOfTickMarkAtIndex: i];
        CGFloat x, y;
        if (up) x = before ? NSMinX(knob) - 4 : NSMaxX(knob) + 2, y = NSMidY(t) - 1;
        else x = NSMidX(t) - 1, y = before != fl ? NSMaxY(knob) + 1 : NSMinY(knob) - 3;
        if (!up && ClkClassic()) y = floor(NSMidY(knob)) - 1;   /* alte Maße: die Striche liegen auf der Spur */
        fill(NSMakeRect(floor(x), floor(y), 2, 2), 1, ink(.45, .55));
    }
}
- (void) drawCircularSliderWithFrame: (NSRect) f inView: (NSView *) v {
    CGFloat d = MIN(NSWidth(f), NSHeight(f)) - 4;
    if (d < 4) return;
    start(NSMakeRect(floor(NSMidX(f) - d / 2), floor(NSMidY(f) - d / 2), d, d), v);
    glass(box, -1, CLGlassRegular, nil, night() | ([self isEnabled] ? 0 : CLDisabled), [self controlView]);
    double range = _maxValue - _minValue, a = (range ? ([self doubleValue] - _minValue) / range : 0) * 2 * M_PI, c = d / 2;
    CGFloat p[] = { c + sin(a) * c * .42, c - cos(a) * c * .42, c + sin(a) * c * .74, c - cos(a) * c * .74 };
    line(p, 2, 2, ink([self isEnabled] ? .75 : .3, [self isEnabled] ? .9 : .35));
}
@end

#pragma mark Segmente

@interface NSSegmentedCell (ClkGlassPriv)
- (NSRect) _rectForSegment: (NSInteger) i inFrame: (NSRect) f;
- (BOOL) isMenuIndicatorShownForSegment: (NSInteger) i;
- (NSInteger) segmentStyle;
- (void) _drawMenuIndicatorForSegment: (NSInteger) i withRect: (NSRect) r inView: (NSView *) v;
@end
@implementation NSSegmentedCell (ClkGlass)
- (void) _drawBackgroundWithFrame: (NSRect) f inView: (NSView *) v {
    NSInteger n = [self segmentCount];
    if (n < 1) return;
    NSRect all = NSUnionRect([self _rectForSegment: 0 inFrame: f], [self _rectForSegment: n - 1 inFrame: f]);
    start(all, v);
    unsigned st = night() | ([self isEnabled] ? 0 : CLDisabled);
    BOOL momentary = [self trackingMode] == 2, prev = YES;
    BOOL plain = [self segmentStyle] == 6;   /* SmallSquare: schlichte graue Fläche in Werkzeugleisten, am Mac ebenso */
    if (plain) fill(NSInsetRect(all, 0, .5), 5, ink(.08, .11)); else glass(all, -1, CLGlassRegular, nil, st, v);
    for (NSInteger i = 0; i < n; i++) {
        NSRect r = [self _rectForSegment: i inFrame: f];
        BOOL sel = !momentary && [self isSelectedForSegment: i];
        if (sel && plain) fill(NSInsetRect(r, 0, .5), 5, ink(.16, .22));
        else if (sel) glass(NSInsetRect(r, 2, 2), -1, CLGlassRegular, dark ? [NSColor colorWithCalibratedWhite: .46 alpha: .9] : [NSColor colorWithCalibratedWhite: .80 alpha: .9], st | CLFlat, v);
        else if (!prev) fill(NSMakeRect(NSMinX(r), r.origin.y + floor(r.size.height * .28), 1, ceil(r.size.height * .44)), 0, ink(.10, .15));
        prev = sel;
        if ([self isMenuIndicatorShownForSegment: i]) [self _drawMenuIndicatorForSegment: i withRect: r inView: v];
    }
}
@end

#pragma mark Reiter

/* Maße am Mac abgelesen (Tests tabm, taba): gekippt, Kasten 7 vom Rand, die Leiste sitzt mittig auf seiner Kante, die Ansicht des Reiters liegt 3
 * im Kasten. c: Steuerelementgröße 0 normal, 1 klein, 2 mini. Die Reiter eines Einstellungsfensters setzt Logic Pro mit diesen Zahlen selbst. */
@implementation NSTabView (ClkGlass)
- (BOOL) isFlipped { return YES; }
- (NSUInteger) controlSize { return _controlSize; }
- (void) setControlSize: (NSUInteger) c { _controlSize = c; [[_selectedItem view] setFrame: [self contentRect]]; [self setNeedsDisplay: YES]; }
- (void) setTabViewType: (NSTabViewType) t { _type = t; [[_selectedItem view] setFrame: [self contentRect]]; [self setNeedsDisplay: YES]; }
/* seit 10.12 dasselbe in zwei Teilen: Lage der Reiter (0 keine, oben, links, unten, rechts) und Rahmen ohne Reiter (0 keiner, Linie, Kasten) */
- (NSUInteger) tabPosition { return _type <= NSRightTabsBezelBorder ? _type + 1 : 0; }
- (void) setTabPosition: (NSUInteger) p { if (p && p < 5) [self setTabViewType: p - 1]; else if (_type <= NSRightTabsBezelBorder) [self setTabViewType: NSNoTabsBezelBorder]; }
- (NSUInteger) tabViewBorderType { return _type == NSNoTabsLineBorder ? 1 : _type == NSNoTabsNoBorder ? 0 : 2; }
- (void) setTabViewBorderType: (NSUInteger) b { if (_type > NSRightTabsBezelBorder) [self setTabViewType: b == 0 ? NSNoTabsNoBorder : b == 1 ? NSNoTabsLineBorder : NSNoTabsBezelBorder]; }
- (int) clkSize { return MIN(2, MAX(0, (int) _controlSize)); }
- (NSRect) rectForBorder {
    static const CGFloat top[3] = {16, 12, 10}, bottom[3] = {17, 14, 9}, left[3] = {28, 25, 22}, right[3] = {27, 24, 22};
    NSSize s = [self bounds].size;
    int c = [self clkSize];
    CGFloat x = 7, y = 4, r = 7, u = 10;
    switch (_type) {
    case NSTopTabsBezelBorder: y = top[c]; break;
    case NSLeftTabsBezelBorder: x = left[c]; break;
    case NSBottomTabsBezelBorder: u = bottom[c]; break;
    case NSRightTabsBezelBorder: r = right[c]; break;
    case NSNoTabsBezelBorder: x = r = 3; y = 2; u = 4; break;
    default: x = y = r = u = 0;
    }
    return NSMakeRect(x, y, MAX(0, s.width - x - r), MAX(0, s.height - y - u));
}
- (NSRect) contentRect {
    static const CGFloat top[3] = {33, 25, 19}, side[3] = {32, 26, 19}, bottom[3] = {31, 25, 19}, right[3] = {31, 25, 19};
    NSSize s = [self bounds].size;
    int c = [self clkSize];
    CGFloat x = 10, y = 7, r = 10, u = 13;
    switch (_type) {
    case NSTopTabsBezelBorder: y = top[c]; break;
    case NSLeftTabsBezelBorder: x = side[c]; break;
    case NSBottomTabsBezelBorder: u = bottom[c]; break;
    case NSRightTabsBezelBorder: r = right[c]; break;
    case NSNoTabsBezelBorder: break;
    case NSNoTabsLineBorder: x = y = r = u = 1; break;
    default: x = y = r = u = 0;
    }
    return NSMakeRect(x, y, MAX(0, s.width - x - r), MAX(0, s.height - y - u));
}
- (NSEdgeInsets) alignmentRectInsets {
    static const CGFloat t[3] = {6, 3, 2}, l[3] = {5, 3, 2}, b[3] = {6, 5, 2}, r[3] = {6, 5, 2};
    int c = [self clkSize];
    switch (_type) {
    case NSTopTabsBezelBorder: return NSEdgeInsetsMake(t[c], 7, 10, 7);
    case NSLeftTabsBezelBorder: return NSEdgeInsetsMake(4, l[c], 10, 7);
    case NSBottomTabsBezelBorder: return NSEdgeInsetsMake(4, 7, b[c], 7);
    case NSRightTabsBezelBorder: return NSEdgeInsetsMake(4, 7, 10, r[c]);
    case NSNoTabsBezelBorder: return NSEdgeInsetsMake(2, c ? 3 : 4, 4, c ? 3 : 4);
    default: return NSEdgeInsetsMake(0, 0, 0, 0);
    }
}
- (BOOL) clkSide { return _type == NSLeftTabsBezelBorder || _type == NSRightTabsBezelBorder; }
- (NSFont *) clkFont { return [NSFont systemFontOfSize: 13 - 2 * [self clkSize]]; }
/* Reiter index, < 0: die ganze Leiste */
- (NSRect) clkTabRect: (NSInteger) index {
    static const CGFloat height[3] = {24, 20, 16}, edge[3] = {4, 2, 2}, foot[3] = {28, 22, 18};
    int c = [self clkSize];
    CGFloat h = height[c], w = 0, a = 0, all = 0;
    NSSize s = [self bounds].size;
    NSDictionary *at = @{NSFontAttributeName: [self clkFont]};
    for (NSUInteger i = 0; i < [_items count]; i++) {
        CGFloat z = ceil([([[_items objectAtIndex: i] label] ?: @"") sizeWithAttributes: at].width) + 24 - 4 * c;
        if ((NSInteger) i == index) a = all, w = z;
        all += z;
    }
    if (index < 0) w = all;
    if (_type == NSLeftTabsBezelBorder) return NSMakeRect(edge[c], MAX(0, floor((s.height - all) / 2)) + all - a - w, h, w);
    if (_type == NSRightTabsBezelBorder) return NSMakeRect(s.width - foot[c], MAX(0, floor((s.height - all) / 2)) + a, h, w);
    return NSMakeRect(MAX(0, floor((s.width - all) / 2)) + a, _type == NSBottomTabsBezelBorder ? s.height - foot[c] : edge[c], w, h);
}
- (NSRect) rectForItemLabelAtIndex: (NSUInteger) i { return [self clkTabRect: i]; }
- (NSSize) minimumSize {
    static const CGFloat h[3] = {36, 32, 27};
    if (_type == NSNoTabsBezelBorder) return NSMakeSize(12, 12);
    if (_type == NSNoTabsLineBorder) return NSMakeSize(2, 2);
    if (_type == NSNoTabsNoBorder) return NSZeroSize;
    CGFloat t = h[[self clkSize]], w = 12 - 12 * [self clkSize];      /* wie am Mac: immer in 13 Punkt, ohne den Rand der Reiter */
    for (NSTabViewItem *i in _items) w += ceil([([i label] ?: @"") sizeWithAttributes: @{NSFontAttributeName: [NSFont systemFontOfSize: 13]}].width);
    return [self clkSide] ? NSMakeSize(t, w) : NSMakeSize(w, t);
}
- (void) drawRect: (NSRect) dirty {
    NSRect b = [self rectForBorder];
    if (_type == NSNoTabsNoBorder) {
        if (_drawsBackground) { [[NSColor controlColor] setFill]; NSRectFill(b); }
        return;
    }
    start(b, self);
    if (_type == NSNoTabsLineBorder) { [[NSColor tertiaryLabelColor] setFill]; NSFrameRect(b); return; }
    fill(b, 10, ink(.035, .055));
    if (_type == NSNoTabsBezelBorder || [_items count] == 0) return;
    unsigned st = night();
    glass([self clkTabRect: -1], -1, CLGlassRegular, nil, st, self);
    for (NSUInteger i = 0; i < [_items count]; i++) {
        NSTabViewItem *it = [_items objectAtIndex: i];
        NSRect r = [self clkTabRect: i];
        if (it == _selectedItem) glass(NSInsetRect(r, 2, 2), -1, CLGlassRegular, dark ? [NSColor colorWithCalibratedWhite: .46 alpha: .9] : [NSColor colorWithCalibratedWhite: .80 alpha: .9], st | CLFlat, self);
        NSString *label = [it label] ?: @"";
        CGFloat size = [[self clkFont] pointSize];
        if (![self clkSide]) { box = r; text(label, r.size.width / 2, r.size.height / 2, size, NO, ink(.85, .85), 1); continue; }
        NSAffineTransform *turn = [NSAffineTransform transform];      /* seitliche Leiste: Schrift gedreht, links von unten nach oben */
        [NSGraphicsContext saveGraphicsState];
        [turn translateXBy: NSMidX(r) yBy: NSMidY(r)];
        [turn rotateByDegrees: _type == NSLeftTabsBezelBorder ? -90 : 90];
        [turn concat];
        box = NSMakeRect(-r.size.height / 2, -r.size.width / 2, r.size.height, r.size.width);
        text(label, box.size.width / 2, box.size.height / 2, size, NO, ink(.85, .85), 1);
        [NSGraphicsContext restoreGraphicsState];
    }
}
@end

#pragma mark Stufenwähler, Fortschritt, Felder: Methoden von NSGraphicsStyle

@implementation NSGraphicsStyle (ClkGlass)
- (void) clkg_drawPushButtonNormalInRect: (NSRect) r defaulted: (BOOL) d {
    start(r, _view); glass(r, NSHeight(r) > 30 ? 12 : -1, d ? CLGlassProminent : CLGlassRegular, nil, night(), _view);
}
- (void) clkg_drawPushButtonPressedInRect: (NSRect) r { start(r, _view); glass(r, NSHeight(r) > 30 ? 12 : -1, CLGlassRegular, nil, night() | CLPressed, _view); }
- (void) clkg_drawPushButtonHighlightedInRect: (NSRect) r { start(r, _view); glass(r, NSHeight(r) > 30 ? 12 : -1, CLGlassProminent, nil, night(), _view); }
- (void) clkg_drawStepperButtonInRect: (NSRect) r clipRect: (NSRect) all enabled: (BOOL) en highlighted: (BOOL) hi upNotDown: (BOOL) up {
    start(all, _view);
    if (up) glass(all, MIN(7, NSWidth(all) * .36), CLGlassRegular, nil, night() | (en ? 0 : CLDisabled), _view);   /* „auf“ kommt zuerst */
    box = r;
    CGFloat w = NSWidth(r), h = NSHeight(r), k = MIN(1, w / 17);
    if (hi) fill(NSInsetRect(r, 1, 1), 6 * k, ink(.10, .16));
    chevron(w / 2, up ? h * .58 : h * .42, 6 * k, 3 * k, up, 1.4, ink(en ? .74 : .28, en ? .86 : .3));
}
- (void) clkg_drawSliderTickInRect: (NSRect) r { dark = dark_now(); fill(r, 1, ink(.45, .55)); }
static NSRect bar_in(NSRect r) {
    CGFloat h = MIN(r.size.height, r.size.height > 14 ? 8 : 6);
    return NSMakeRect(r.origin.x, r.origin.y + floor((r.size.height - h) / 2), r.size.width, h);
}
- (void) clkg_drawProgressIndicatorDeterminate: (NSRect) r clipRect: (NSRect) c bezeled: (BOOL) b value: (double) v {
    dark = dark_now(); r = bar_in(r);
    fill(r, 9, ink(.09, .13));
    r.size.width = floor(r.size.width * MIN(1, MAX(0, v)));
    if (v > 0) r.size.width = MAX(r.size.width, r.size.height), fill(r, 9, CLAccent());
}
- (void) clkg_drawProgressIndicatorIndeterminate: (NSRect) r clipRect: (NSRect) c bezeled: (BOOL) b animation: (double) v {
    dark = dark_now(); r = bar_in(r);
    fill(r, 9, ink(.09, .13));
    CGFloat w = r.size.width * .32, x = r.origin.x - w + (r.size.width + w) * (v - floor(v)), e = MIN(NSMaxX(r), x + w);
    x = MAX(r.origin.x, x);
    if (e - x >= r.size.height) fill(NSMakeRect(x, r.origin.y, e - x, r.size.height), 9, CLAccent());
}
- (void) clkg_drawTextFieldBorderInRect: (NSRect) r bezeledNotLine: (BOOL) bezel {
    start(r, _view);
    if (bezel) { glass(r, MIN(7, NSHeight(r) / 2), CLGlassField, nil, night() | CLFlat, _view); return; }
    [ink(.18, .22) setStroke];
    [NSBezierPath strokeRect: NSInsetRect(r, .5, .5)];
}
- (void) clkg_drawComboBoxButtonInRect: (NSRect) r enabled: (BOOL) en bordered: (BOOL) b pressed: (BOOL) p {
    r = NSInsetRect(r, 3, 4);
    start(r, _view);
    fill(r, r.size.height, p ? ink(.16, .24) : ink(.07, .12));
    chevron(NSWidth(r) / 2, NSHeight(r) / 2 + .5, 7, 3.6, NO, 1.6, ink(en ? .62 : .25, en ? .78 : .3));
}
- (void) clkg_drawTabPaneInRect: (NSRect) r { dark = dark_now(); fill(r, 12, ink(.035, .055)); }
- (NSRect) clkg_drawColorWellBorderInRect: (NSRect) r enabled: (BOOL) en bordered: (BOOL) b active: (BOOL) act {
    if (b && ClkClassic() && NSHeight(r) > 12) r = NSInsetRect(r, 3, 2);
    start(r, _view);
    if (b) glass(r, MIN(9, NSHeight(r) / 2), CLGlassRegular, nil, night() | (en ? 0 : CLDisabled) | (act ? CLFocused : 0), _view);
    return b ? NSInsetRect(r, 3, 3) : r;
}
@end

__attribute__((constructor)) static void clk_glass_init(void) {
    Class c = objc_getClass("NSGraphicsStyle");
    unsigned n;
    Method *all = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) {
        const char *name = sel_getName(method_getName(all[i]));
        if (strncmp(name, "clkg_draw", 9)) continue;
        Method old = class_getInstanceMethod(c, sel_registerName(name + 5));
        if (old) method_setImplementation(old, method_getImplementation(all[i]));
        else fprintf(stderr, "[clokeos-glass] %s fehlt\n", name + 5);
    }
    free(all);
}

@interface NSColorWell (ClkGlassPriv)
- (BOOL) isActive;
@end
@implementation NSColorWell (ClkGlass)
- (BOOL) isOpaque { return NO; }
- (void) drawWellInside: (NSRect) r {
    CGFloat rad = [self isBordered] ? 6 : 4;
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect: r xRadius: MIN(rad, NSHeight(r) / 2) yRadius: MIN(rad, NSHeight(r) / 2)] addClip];
    [[self color] drawSwatchInRect: r];
    [NSGraphicsContext restoreGraphicsState];
}
@end

@implementation NSProgressIndicator (ClkGlass)   /* clkRing: aus NSProgressIndicator.m.sed */
- (BOOL) isOpaque { return NO; }
- (void) clkRing {
    NSRect b = [self bounds];
    CGFloat d = MIN(NSWidth(b), NSHeight(b)), t = MAX(2, round(d / 9)), r = d / 2 - t / 2 - .5;
    double range = [self maxValue] - [self minValue], v = range ? ([self doubleValue] - [self minValue]) / range : 0;
    NSPoint c = NSMakePoint(NSMidX(b), NSMidY(b));
    start(b, self);
    NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect(c.x - r, c.y - r, 2 * r, 2 * r)];
    [p setLineWidth: t]; [ink(.09, .13) setStroke]; [p stroke];
    v = MIN(1, MAX(0, v));
    if (v <= 0) return;
    p = [NSBezierPath bezierPath];
    int n = MAX(2, (int) ceil(v * 60));
    for (int i = 0; i <= n; i++) {   /* von oben im Uhrzeigersinn, unabhängig von der Richtung der Ansicht */
        double a = v * 2 * M_PI * i / n;
        NSPoint q = NSMakePoint(c.x + sin(a) * r, c.y + (flipped ? -1 : 1) * cos(a) * r);
        if (i) [p lineToPoint: q]; else [p moveToPoint: q];
    }
    [p setLineWidth: t]; [p setLineCapStyle: NSRoundLineCapStyle]; [CLAccent() setStroke]; [p stroke];
}
- (void) drawIndeterminateCircular {   /* acht Speichen, die vorderste am kräftigsten */
    NSRect b = [self bounds];
    CGFloat d = MIN(NSWidth(b), NSHeight(b)), c = d / 2;
    start(NSMakeRect(floor(NSMidX(b) - c), floor(NSMidY(b) - c), d, d), self);
    int first = (int) floor(_animationValue * 8) % 8;
    for (int i = 0; i < 8; i++) {
        double a = i * M_PI / 4, k = 1 - ((first - i + 8) % 8) / 8.0;
        CGFloat p[] = { c + sin(a) * d * .24, c - cos(a) * d * .24, c + sin(a) * d * .42, c - cos(a) * d * .42 };
        line(p, 2, MAX(1.5, d * .09), ink(.12 + .5 * k, .14 + .6 * k));
    }
}
@end

#pragma mark Pegelanzeige

@interface NSLevelIndicator (ClkGlassPriv)
- (id) cell;
@end
@implementation NSLevelIndicatorCell (ClkGlass)
- (id) init { return [self initWithLevelIndicatorStyle: 1]; }
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c]) && [c allowsKeyedCoding]) {
        _style = [c decodeIntegerForKey: @"NSIndicatorStyle"];
        _minValue = [c decodeDoubleForKey: @"NSMinValue"];
        _maxValue = [c decodeDoubleForKey: @"NSMaxValue"];
        _warningValue = [c decodeDoubleForKey: @"NSWarningValue"];
        _criticalValue = [c decodeDoubleForKey: @"NSCriticalValue"];
        _numberOfTickMarks = [c decodeIntForKey: @"NSNumberOfTickMarks"];
        [self setDoubleValue: [c decodeDoubleForKey: @"NSValue"]];
    }
    return self;
}
- (NSColor *) clkFillColor {
    double v = [self doubleValue];
    BOOL down = _criticalValue < _warningValue;   /* zu wenig statt zu viel (Akku) */
    if (_warningValue != _criticalValue || _criticalValue < _maxValue) {
        if (down ? v <= _criticalValue : v >= _criticalValue) return [NSColor systemRedColor];
        if (down ? v <= _warningValue : v >= _warningValue) return [NSColor systemYellowColor];
    }
    return [NSColor systemGreenColor];
}
- (double) tickMarkValueAtIndex: (int) i { return _numberOfTickMarks < 2 ? _minValue : _minValue + (_maxValue - _minValue) * i / (_numberOfTickMarks - 1); }
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    [self setControlView: v];
    CGFloat h = _style == 3 ? 12 : _style == 0 ? 12 : 16;
    if (NSHeight(f) > h) f.origin.y += floor((NSHeight(f) - h) / 2), f.size.height = h;
    start(f, v);
    h = NSHeight(f);
    double range = _maxValue - _minValue, k = range > 0 ? MIN(1, MAX(0, ([self doubleValue] - _minValue) / range)) : 0;
    CGFloat w = NSWidth(f), on = [self isEnabled] ? 1 : .4;
    int n = MAX(1, (int) ceil(range));
    switch ((int) _style) {   /* Zahlen wie bei Apple; Cocotron zählt die Aufzählung rückwärts */
    case 0:
        for (CGFloat x = 0; x < w; x += 2) { [(x < w * k ? ink(.55 * on, .65 * on) : ink(.12, .16)) setFill]; NSRectFillUsingOperation(from(x, 0, 1, h), NSCompositeSourceOver); }
        return;
    case 3:
        for (int i = 0; i < n; i++) {
            BOOL full = i < [self doubleValue];
            NSBezierPath *p = [NSBezierPath bezierPath];
            for (int j = 0; j < 10; j++) {
                double a = j * M_PI / 5, r = j & 1 ? 2.4 : 5.6;
                NSPoint q = at(6 + i * 12 + sin(a) * r, h / 2 - cos(a) * r);
                if (j) [p lineToPoint: q]; else [p moveToPoint: q];
            }
            [p closePath];
            [(full ? ink(.55 * on, .65 * on) : ink(.12, .16)) setFill];
            [p fill];
        }
        return;
    case 2:
        for (int i = 0; i < n; i++) {
            CGFloat a = floor(w * i / n), e = floor(w * (i + 1) / n) - 1;
            fill(from(a, 0, MAX(1, e - a), h), 4, i < k * n - 1e-9 ? [[self clkFillColor] colorWithAlphaComponent: on] : ink(.09, .13));
        }
        return;
    default:
        fill(f, 6, ink(.09, .13));
        if (k > 0) fill(from(0, 0, MAX(4, floor(w * k)), h), 6, [[self clkFillColor] colorWithAlphaComponent: on]);
    }
}
- (NSSize) cellSize { return NSMakeSize(_style == 3 ? 12 * MAX(1, ceil(_maxValue - _minValue)) : 60, _style == 3 || _style == 0 ? 12 : 16); }
@end
@implementation NSLevelIndicator (ClkGlass)
+ (Class) cellClass { return [NSLevelIndicatorCell class]; }
- (NSUInteger) levelIndicatorStyle { return [[self cell] levelIndicatorStyle]; }
- (void) setLevelIndicatorStyle: (NSUInteger) s { [[self cell] setLevelIndicatorStyle: (NSLevelIndicatorStyle) s]; [self setNeedsDisplay: YES]; }
/* nur bedienbar, wenn das Programm es will (Bewertungssterne) */
- (void) mouseDown: (NSEvent *) e {
    NSLevelIndicatorCell *c = [self cell];
    if (![c isEnabled] || ![c isEditable]) return;
    double range = [c maxValue] - [c minValue], w = [c levelIndicatorStyle] == 3 ? 12 * ceil(range) : NSWidth([self bounds]);
    for (;; e = [[self window] nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask]) {
        double x = [self convertPoint: [e locationInWindow] fromView: nil].x / w * range, v = [c levelIndicatorStyle] == 1 ? x : ceil(x);
        [self setDoubleValue: [c minValue] + MIN(range, MAX(0, v))];
        [self setNeedsDisplay: YES];
        if ([e type] == NSLeftMouseUp) break;
    }
    [self sendAction: [self action] to: [self target]];
}
@end

#pragma mark Pfadleiste

@interface NSPathCell (ClkGlassPriv)
- (NSArray *) pathComponentCells;
- (NSColor *) backgroundColor;
- (NSRect) rectOfPathComponentCell: (id) c withFrame: (NSRect) f inView: (NSView *) v;
@end
@implementation NSPathCell (ClkGlass)
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    [self setControlView: v];
    if ([self backgroundColor] && [[self backgroundColor] alphaComponent] > 0) fill(f, 6, [self backgroundColor]);
    NSArray *cells = [self pathComponentCells];
    if ([self pathStyle] == NSPathStylePopUp) cells = [cells count] ? @[[cells lastObject]] : cells;
    for (NSPathComponentCell *c in cells) {
        NSRect r = [self pathStyle] == NSPathStylePopUp ? f : [self rectOfPathComponentCell: c withFrame: f inView: v];
        [c drawWithFrame: r inView: v];
        if (c == [cells lastObject]) break;
        start(r, v);
        arrow(NSWidth(r) - 7, NSHeight(r) / 2, YES, 3, 1.3, ink(.45, .5));
    }
}
@end
@implementation NSPathComponentCell (ClkGlass)
- (NSDictionary *) textAttributes {
    return @{ NSFontAttributeName: [self font] ?: [NSFont systemFontOfSize: 13], NSForegroundColorAttributeName: [NSColor secondaryLabelColor] };
}
- (NSSize) cellSize {
    NSSize z = [[self stringValue] sizeWithAttributes: [self textAttributes]];
    return NSMakeSize(ceil(z.width) + ([self image] ? 20 : 0) + 16, MAX(16, ceil(z.height)));
}
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    NSDictionary *a = [self textAttributes];
    NSSize z = [[self stringValue] sizeWithAttributes: a];
    CGFloat x = f.origin.x, my = NSMidY(f);
    if ([self image]) {
        [[self image] drawInRect: NSMakeRect(x, floor(my - 8), 16, 16) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1 respectFlipped: YES hints: nil];
        x += 20;
    }
    [[self stringValue] drawAtPoint: NSMakePoint(x, floor(my - z.height / 2)) withAttributes: a];
}
@end

#pragma mark Kombinationsfeld

@interface NSComboBoxCell (ClkGlassPriv)
- (NSRect) buttonRectForBounds: (NSRect) r;
@end
@implementation NSComboBoxCell (ClkGlass)
/* Cocotron nahm die Größe der Ansicht, bevor es sie kannte: kein Knopf beim ersten Zeichnen */
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    [self setControlView: v];
    [super drawWithFrame: f inView: v];
    [[v graphicsStyle] drawComboBoxButtonInRect: [self buttonRectForBounds: f] enabled: [self isEnabled] bordered: YES pressed: _buttonPressed];
}
- (void) drawInteriorWithFrame: (NSRect) f inView: (NSView *) v { [super drawInteriorWithFrame: f inView: v]; }
@end

@implementation NSComboBox (ClkGlass)
+ (Class) cellClass { return [NSComboBoxCell class]; }
@end

#pragma mark Token-Feld

@implementation NSSearchField (ClkGlass)
+ (Class) cellClass { return [NSSearchFieldCell class]; }
- (id) initWithFrame: (NSRect) f { if ((self = [super initWithFrame: f])) { [[self cell] setPlaceholderString: @"Search"]; [[self cell] setBezeled: YES]; [[self cell] setBezelStyle: NSTextFieldRoundedBezel]; } return self; }
@end
@implementation NSTokenField (ClkGlass)
+ (Class) cellClass { return [NSTokenFieldCell class]; }
@end
static char k_tokens;
@implementation NSTokenFieldCell (ClkGlass)
- (NSCharacterSet *) tokenizingCharacterSet { return _set ?: [[self class] defaultTokenizingCharacterSet]; }
- (NSArray *) clkTokens {   /* der Text wird an den Trennzeichen zerlegt, leere Stücke entfallen */
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *p in [[self stringValue] componentsSeparatedByCharactersInSet: [self tokenizingCharacterSet]]) {
        p = [p stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([p length]) [a addObject: p];
    }
    return a;
}
- (NSString *) clkTitle: (id) o {
    id d = [[self controlView] respondsToSelector: @selector(delegate)] ? [(id) [self controlView] delegate] : nil;
    if ([d respondsToSelector: @selector(tokenField:displayStringForRepresentedObject:)]) {
        NSString *s = [d performSelector: @selector(tokenField:displayStringForRepresentedObject:) withObject: [self controlView] withObject: o];
        if (s) return s;
    }
    return [o isKindOfClass: [NSString class]] ? o : [o description];
}
- (id) objectValue {
    NSArray *kept = objc_getAssociatedObject(self, &k_tokens), *now = [self clkTokens];
    if ([kept count] == [now count]) {   /* unverändert: die Objekte des Programms zurückgeben */
        BOOL same = YES;
        for (NSUInteger i = 0; same && i < [now count]; i++) same = [[self clkTitle: kept[i]] isEqualToString: now[i]];
        if (same) return kept ?: @[];
    }
    return now;
}
- (void) setObjectValue: (id) v {
    if (![v isKindOfClass: [NSArray class]]) { [super setObjectValue: v]; return; }
    objc_setAssociatedObject(self, &k_tokens, [[v copy] autorelease], OBJC_ASSOCIATION_RETAIN);
    NSMutableArray *t = [NSMutableArray array];
    for (id o in v) [t addObject: [self clkTitle: o]];
    [super setObjectValue: [t componentsJoinedByString: @", "]];
}
- (void) drawInteriorWithFrame: (NSRect) f inView: (NSView *) v {
    NSArray *t = [self clkTokens];
    if ([t count] == 0 || [(NSControl *) v currentEditor]) { [super drawInteriorWithFrame: f inView: v]; return; }
    start(f, v);
    CGFloat x = 6, y = 3, size = [[self font] pointSize] ?: 13, h = size + 4;
    NSDictionary *a = @{ NSFontAttributeName: [NSFont systemFontOfSize: size] };
    if (NSHeight(f) < 2 * h + 6) y = floor((NSHeight(f) - h) / 2);
    for (NSString *s in t) {
        CGFloat w = ceil([s sizeWithAttributes: a].width) + 16;
        if (x > 6 && x + w > NSWidth(f) - 4) {
            if (y + 2 * h + 3 > NSHeight(f)) break;
            x = 6, y += h + 3;
        }
        NSRect r = from(x, y, w, h), keep = box;
        fill(r, h, [CLAccent() colorWithAlphaComponent: dark ? .45 : .22]);
        box = r;
        text(s, w / 2, h / 2, size, NO, ink(.85, .92), 1);
        box = keep;
        x += w + 4;
    }
}
@end

#pragma mark Datum und Uhrzeit

typedef struct { NSRect rect; NSUInteger unit; } ClkField;
@interface NSDatePickerCell (ClkGlassEvents)
- (void) clkMouse: (NSEvent *) e;
- (BOOL) clkKey: (NSEvent *) e;
@end
static char k_editing;

@interface NSDatePickerCell (ClkGlassPriv)
- (id) objectValue;
@end
@implementation NSDatePicker (ClkGlass)
+ (Class) cellClass { return [NSDatePickerCell class]; }
- (NSSize) intrinsicContentSize { return [[self cell] cellSize]; }
- (void) mouseDown: (NSEvent *) e { [[self window] makeFirstResponder: self]; [(NSDatePickerCell *) [self cell] clkMouse: e]; }
- (void) keyDown: (NSEvent *) e { if (![(NSDatePickerCell *) [self cell] clkKey: e]) [super keyDown: e]; }
- (BOOL) becomeFirstResponder { [self setNeedsDisplay: YES]; return YES; }
- (BOOL) resignFirstResponder { [self setNeedsDisplay: YES]; return YES; }
- (void) sizeToFit { [self setFrameSize: [[self cell] cellSize]]; }
@end

@implementation NSDatePickerCell (ClkGlass)
- (id) init {
    if ((self = [super init])) {
        _elements = 0xec, _style = NSTextFieldAndStepperDatePickerStyle, _drawsBackground = YES;
        [self setBezeled: YES];
        [self setObjectValue: [NSDate date]];
    }
    return self;
}
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c]) && [c allowsKeyedCoding]) {
        _style = [c decodeIntegerForKey: @"NSDatePickerType"];
        _elements = [c decodeIntegerForKey: @"NSDatePickerElements"];
        _drawsBackground = [c decodeBoolForKey: @"NSDrawsBackground"];
        _minDate = [[c decodeObjectForKey: @"NSMinDate"] retain];
        _maxDate = [[c decodeObjectForKey: @"NSMaxDate"] retain];
        _backgroundColor = [[c decodeObjectForKey: @"NSBackgroundColor"] retain];
        _textColor = [[c decodeObjectForKey: @"NSTextColor"] retain];
        id v = [c decodeObjectForKey: @"NSContents"];
        [self setObjectValue: [v isKindOfClass: [NSDate class]] && ![c decodeBoolForKey: @"NSDatePickerUseCurrentDateDuringDecoding"] ? v : [NSDate date]];
    }
    return self;
}
- (NSCalendar *) clkCalendar {
    NSCalendar *c = _calendar ? [[_calendar copy] autorelease] : [[[NSCalendar alloc] initWithCalendarIdentifier: NSGregorianCalendar] autorelease];
    if (_timeZone) [c setTimeZone: _timeZone];
    if (_locale) [c setLocale: _locale];
    return c;
}
- (NSDate *) dateValue { id v = [self objectValue]; return [v isKindOfClass: [NSDate class]] ? v : nil; }
- (void) clkSet: (NSDate *) d send: (BOOL) send {
    if (_minDate && [d compare: _minDate] == NSOrderedAscending) d = _minDate;
    if (_maxDate && [d compare: _maxDate] == NSOrderedDescending) d = _maxDate;
    [self setObjectValue: d];
    [[self controlView] setNeedsDisplay: YES];
    if (send) [(NSControl *) [self controlView] sendAction: [self action] to: [self target]];
}
- (void) setDateValue: (NSDate *) d { if (d) [self clkSet: d send: NO]; }
- (NSDateFormatter *) clkFormatter: (NSString *) format {
    NSDateFormatter *f = [[NSDateFormatter new] autorelease];
    [f setLocale: _locale ?: [NSLocale currentLocale]];
    if (_timeZone) [f setTimeZone: _timeZone];
    [f setDateFormat: format];
    return f;
}
- (NSString *) clkPattern {
    NSMutableString *t = [NSMutableString string];
    if (_elements & 0x40) [t appendString: (_elements & 0x20) ? @"yMd" : @"yM"];
    if (_elements & 0x04) [t appendString: (_elements & 0x02) ? @"jmmss" : @"jmm"];
    if (_elements & 0x10) [t appendString: @"z"];
    if (_elements & 0x100) [t appendString: @"G"];
    NSString *p = [t length] ? [NSDateFormatter dateFormatFromTemplate: t options: 0 locale: _locale ?: [NSLocale currentLocale]] : nil;
    return [p length] ? p : _elements & 0x04 ? (_elements & 0x40 ? @"M/d/y, h:mm a" : @"h:mm a") : @"M/d/y";
}
/* zerlegt das Muster in Felder und Zwischentexte; block bekommt Text und Einheit (0 = Zwischentext) */
- (void) clkPieces: (void (^)(NSString *, NSUInteger)) block {
    NSString *p = [self clkPattern];
    NSDate *d = [self dateValue] ?: [NSDate date];
    NSUInteger n = [p length];
    NSMutableString *lit = [NSMutableString string];
    for (NSUInteger i = 0; i < n;) {
        unichar c = [p characterAtIndex: i];
        if (c == '\'') {
            for (i++; i < n && [p characterAtIndex: i] != '\''; i++) [lit appendFormat: @"%C", [p characterAtIndex: i]];
            i++;
            continue;
        }
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) { [lit appendFormat: @"%C", c]; i++; continue; }
        if ([lit length]) { block([[lit copy] autorelease], 0); [lit setString: @""]; }
        NSUInteger e = i;
        while (e < n && [p characterAtIndex: e] == c) e++;
        NSUInteger unit = c == 'y' ? NSYearCalendarUnit : c == 'M' || c == 'L' ? NSMonthCalendarUnit : c == 'd' ? NSDayCalendarUnit
                        : c == 'h' || c == 'H' || c == 'k' || c == 'K' ? NSHourCalendarUnit : c == 'm' ? NSMinuteCalendarUnit
                        : c == 's' ? NSSecondCalendarUnit : c == 'a' || c == 'b' || c == 'B' ? 1 : 0;   /* 1: Vormittag/Nachmittag */
        block([[self clkFormatter: [p substringWithRange: NSMakeRange(i, e - i)]] stringFromDate: d] ?: @"", unit);
        i = e;
    }
    if ([lit length]) block(lit, 0);
}
- (NSRect) clkFieldRect: (NSRect) f {
    CGFloat h = MIN(NSHeight(f), 24);
    f.origin.y += floor((NSHeight(f) - h) / 2), f.size.height = h;
    if (_style == NSTextFieldAndStepperDatePickerStyle) f.size.width -= 22;
    return f;
}
- (NSRect) clkStepperRect: (NSRect) f { NSRect r = [self clkFieldRect: f]; return NSMakeRect(NSMaxX(f) - 18, r.origin.y, 18, r.size.height); }
- (NSFont *) clkFont { return [self font] ?: [NSFont systemFontOfSize: 13]; }
- (int) clkFields: (ClkField *) out frame: (NSRect) f draw: (BOOL) draw {
    __block int n = 0;
    __block CGFloat x = f.origin.x + 6;
    NSDictionary *a = @{ NSFontAttributeName: [self clkFont], NSForegroundColorAttributeName: _textColor ?: [NSColor controlTextColor] };
    BOOL key = [[[self controlView] window] firstResponder] == [self controlView];
    [self clkPieces: ^(NSString *s, NSUInteger unit) {
        NSSize z = [s sizeWithAttributes: a];
        NSRect r = NSMakeRect(x, floor(NSMidY(f) - z.height / 2), z.width, ceil(z.height));
        if (draw && unit && unit == _selectedUnit && key) fill(NSInsetRect(r, -2, 0), 4, [CLAccent() colorWithAlphaComponent: dark ? .55 : .35]);
        if (draw) [s drawAtPoint: r.origin withAttributes: a];
        if (unit && n < 12) out[n].rect = r, out[n++].unit = unit;
        x += z.width;
    }];
    return n;
}
- (NSSize) cellSize {
    if (_style == NSClockAndCalendarDatePickerStyle) {
        BOOL cal = (_elements & 0x40) != 0, clock = (_elements & 0x04) != 0;
        return NSMakeSize(cal && clock ? 276 : cal ? 139 : 122, 148);
    }
    __block CGFloat w = 12;
    NSDictionary *a = @{ NSFontAttributeName: [self clkFont] };
    [self clkPieces: ^(NSString *s, NSUInteger unit) { w += [s sizeWithAttributes: a].width; }];
    return NSMakeSize(ceil(w) + (_style == NSTextFieldAndStepperDatePickerStyle ? 22 : 0), 24);
}
- (void) clkDrawClock: (NSRect) f in: (NSView *) v {
    CGFloat d = MIN(NSWidth(f), NSHeight(f)) - 4, c = d / 2;
    start(NSMakeRect(floor(NSMidX(f) - c), floor(NSMidY(f) - c), d, d), v);
    glass(box, -1, CLGlassRegular, nil, night(), v);
    NSDateComponents *t = [[self clkCalendar] components: NSHourCalendarUnit | NSMinuteCalendarUnit | NSSecondCalendarUnit fromDate: [self dateValue] ?: [NSDate date]];
    for (int i = 1; i <= 12; i++) {
        double a = i * M_PI / 6;
        text([NSString stringWithFormat: @"%d", i], c + sin(a) * c * .80, c - cos(a) * c * .80, d * .105, NO, ink(.8, .85), 1);
    }
    text([t hour] < 12 ? @"AM" : @"PM", c, c * 1.38, d * .10, NO, ink(.4, .45), 1);
    double hand[3] = { ([t hour] % 12 + [t minute] / 60.0) * M_PI / 6, ([t minute] + [t second] / 60.0) * M_PI / 30, [t second] * M_PI / 30 }, len[3] = { .5, .82, .85 };
    for (int i = 0; i < (_elements & 0x02 ? 3 : 2); i++) {
        CGFloat p[] = { c, c, c + sin(hand[i]) * c * len[i], c - cos(hand[i]) * c * len[i] };
        line(p, 2, i == 0 ? 2.6 : i == 1 ? 2 : 1, i == 2 ? CLAccent() : ink(.85, .95));
    }
    fill(from(c - 2.5, c - 2.5, 5, 5), 3, ink(.85, .95));
}
- (NSRect) clkCalendarRect: (NSRect) f { return NSMakeRect(f.origin.x, f.origin.y, MIN(139, NSWidth(f)), MIN(148, NSHeight(f))); }
/* erster Tag im Raster (kann zum Vormonat gehören) */
- (NSDate *) clkGridStart: (NSCalendar *) cal month: (NSInteger *) month {
    NSDateComponents *c = [cal components: NSYearCalendarUnit | NSMonthCalendarUnit | NSHourCalendarUnit | NSMinuteCalendarUnit | NSSecondCalendarUnit fromDate: [self dateValue] ?: [NSDate date]];
    if (month) *month = [c month];
    [c setDay: 1];
    NSDate *d = [cal dateFromComponents: c];
    NSInteger lead = ([[cal components: NSWeekdayCalendarUnit fromDate: d] weekday] - (NSInteger) [cal firstWeekday] + 7) % 7;
    NSDateComponents *back = [[NSDateComponents new] autorelease];
    [back setDay: -lead];
    return [cal dateByAddingComponents: back toDate: d options: 0];
}
- (void) clkDrawCalendar: (NSRect) f in: (NSView *) v {
    NSCalendar *cal = [self clkCalendar];
    NSInteger month, today;
    NSDate *d = [self clkGridStart: cal month: &month];
    NSUInteger parts = NSMonthCalendarUnit | NSDayCalendarUnit;
    today = [[cal components: parts fromDate: [self dateValue] ?: [NSDate date]] day];
    start(f, v);
    CGFloat w = NSWidth(f), cw = (w - 6) / 7;
    fill(f, 10, ink(.035, .055));
    text([[self clkFormatter: @"MMM y"] stringFromDate: [self dateValue] ?: [NSDate date]], 7, 11, 12, YES, ink(.85, .9), 0);
    arrow(w - 37, 11, NO, 3.2, 1.6, ink(.55, .65));
    fill(from(w - 25, 8.5, 5, 5), 3, ink(.55, .65));
    arrow(w - 9, 11, YES, 3.2, 1.6, ink(.55, .65));
    NSArray *names = [[self clkFormatter: @"E"] shortWeekdaySymbols];
    NSDateComponents *step = [[NSDateComponents new] autorelease];
    [step setDay: 1];
    for (int i = 0; i < 7; i++) {
        NSString *s = [names count] == 7 ? names[(i + [cal firstWeekday] - 1) % 7] : @"";
        text([s length] > 2 ? [s substringToIndex: 2] : s, 3 + cw * (i + .5), 29, 9, YES, ink(.5, .55), 1);
    }
    for (int i = 0; i < 42; i++) {
        NSDateComponents *c = [cal components: parts fromDate: d];
        CGFloat x = 3 + cw * (i % 7 + .5), y = 46 + 18 * (i / 7);
        BOOL own = [c month] == month, sel = own && [c day] == today;
        if (sel) fill(from(x - 9, y - 8.5, 18, 17), 9, CLAccent());
        text([NSString stringWithFormat: @"%ld", (long) [c day]], x, y, 10, sel, sel ? [NSColor whiteColor] : own ? ink(.8, .85) : ink(.28, .32), 1);
        d = [cal dateByAddingComponents: step toDate: d options: 0];
    }
}
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    [self setControlView: v];
    ClkField tmp[12];
    if (_style == NSClockAndCalendarDatePickerStyle) {
        NSRect k = [self clkCalendarRect: f];
        BOOL cal = (_elements & 0x40) != 0;
        if (cal) [self clkDrawCalendar: k in: v];
        if (_elements & 0x04) [self clkDrawClock: cal ? NSMakeRect(NSMaxX(k) + 12, f.origin.y, NSWidth(f) - NSWidth(k) - 12, NSHeight(k)) : f in: v];
        return;
    }
    NSRect r = [self clkFieldRect: f];
    start(r, v);
    if ([self isBezeled] || [self isBordered]) glass(r, MIN(7, NSHeight(r) / 2), CLGlassField, nil, night() | CLFlat | ([self isEnabled] ? 0 : CLDisabled), v);
    [self clkFields: tmp frame: r draw: YES];
    if (_style != NSTextFieldAndStepperDatePickerStyle) return;
    NSRect s = [self clkStepperRect: f], up = s, down = s;
    up.size.height = down.size.height = s.size.height / 2;
    if ([v isFlipped]) down.origin.y += up.size.height; else up.origin.y += up.size.height;
    [[v graphicsStyle] drawStepperButtonInRect: up clipRect: s enabled: [self isEnabled] highlighted: _isUpHighlighted upNotDown: YES];
    [[v graphicsStyle] drawStepperButtonInRect: down clipRect: s enabled: [self isEnabled] highlighted: _isDownHighlighted upNotDown: NO];
}
- (void) drawInteriorWithFrame: (NSRect) f inView: (NSView *) v { [self drawWithFrame: f inView: v]; }

- (void) clkStep: (NSInteger) by {
    ClkField f[12];
    int n = [self clkFields: f frame: [[self controlView] bounds] draw: NO];
    if (_selectedUnit == 0 && n) _selectedUnit = f[0].unit;
    NSDateComponents *c = [[NSDateComponents new] autorelease];
    switch (_selectedUnit) {
    case NSYearCalendarUnit: [c setYear: by]; break;
    case NSMonthCalendarUnit: [c setMonth: by]; break;
    case NSDayCalendarUnit: [c setDay: by]; break;
    case NSHourCalendarUnit: [c setHour: by]; break;
    case NSMinuteCalendarUnit: [c setMinute: by]; break;
    case NSSecondCalendarUnit: [c setSecond: by]; break;
    case 1: [c setHour: 12 * by]; break;
    default: return;
    }
    NSDate *d = [[self clkCalendar] dateByAddingComponents: c toDate: [self dateValue] ?: [NSDate date] options: 0];
    if (d) [self clkSet: d send: YES];
}
/* getippte Ziffern füllen das gewählte Feld; zu große Zahlen beginnen neu */
- (void) clkType: (int) digit {
    NSUInteger parts = NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit | NSHourCalendarUnit | NSMinuteCalendarUnit | NSSecondCalendarUnit;
    NSCalendar *cal = [self clkCalendar];
    NSDateComponents *c = [cal components: parts fromDate: [self dateValue] ?: [NSDate date]];
    NSInteger old = [objc_getAssociatedObject(self, &k_editing) integerValue], v = old * 10 + digit;
    BOOL pm = [c hour] >= 12, twelve = [[self clkPattern] rangeOfString: @"a"].location != NSNotFound;
    NSInteger top = _selectedUnit == NSYearCalendarUnit ? 9999 : _selectedUnit == NSMonthCalendarUnit ? 12 : _selectedUnit == NSDayCalendarUnit ? 31 : _selectedUnit == NSHourCalendarUnit ? (twelve ? 12 : 23) : 59;
    if (v > top) v = digit;
    objc_setAssociatedObject(self, &k_editing, @(v), OBJC_ASSOCIATION_RETAIN);
    if (v == 0 && (_selectedUnit & (NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit))) return;
    switch (_selectedUnit) {
    case NSYearCalendarUnit: [c setYear: v]; break;
    case NSMonthCalendarUnit: [c setMonth: v]; break;
    case NSDayCalendarUnit: [c setDay: v]; break;
    case NSHourCalendarUnit: [c setHour: twelve ? v % 12 + (pm ? 12 : 0) : v]; break;
    case NSMinuteCalendarUnit: [c setMinute: v]; break;
    case NSSecondCalendarUnit: [c setSecond: v]; break;
    default: return;
    }
    NSDate *d = [cal dateFromComponents: c];
    if (d) [self clkSet: d send: YES];
}
- (BOOL) clkKey: (NSEvent *) e {
    NSString *s = [e characters];
    if (![self isEnabled] || [s length] == 0) return NO;
    unichar c = [s characterAtIndex: 0];
    if (c >= '0' && c <= '9') { [self clkType: c - '0']; return YES; }
    objc_setAssociatedObject(self, &k_editing, nil, OBJC_ASSOCIATION_RETAIN);
    if (_style == NSClockAndCalendarDatePickerStyle) {
        int by = c == NSUpArrowFunctionKey ? -7 : c == NSDownArrowFunctionKey ? 7 : c == NSLeftArrowFunctionKey ? -1 : c == NSRightArrowFunctionKey ? 1 : 0;
        if (by) _selectedUnit = NSDayCalendarUnit, [self clkStep: by];
        return by != 0;
    }
    if (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey) { [self clkStep: c == NSUpArrowFunctionKey ? 1 : -1]; return YES; }
    if (c == 'a' || c == 'p') {
        NSDateComponents *t = [[self clkCalendar] components: NSHourCalendarUnit fromDate: [self dateValue]];
        if (_selectedUnit == 1 && ([t hour] >= 12) != (c == 'p')) [self clkStep: c == 'p' ? 1 : -1];
        return _selectedUnit == 1;
    }
    if (c != NSLeftArrowFunctionKey && c != NSRightArrowFunctionKey && c != '\t') return NO;
    ClkField f[12];
    int n = [self clkFields: f frame: [[self controlView] bounds] draw: NO], i = 0;
    while (i < n && f[i].unit != _selectedUnit) i++;
    i += i == n ? -n : c == NSLeftArrowFunctionKey ? -1 : 1;
    if (i < 0 || i >= n) return NO;
    _selectedUnit = f[i].unit;
    [[self controlView] setNeedsDisplay: YES];
    return YES;
}
- (void) clkMouse: (NSEvent *) e {
    NSView *v = [self controlView];
    if (![self isEnabled] || v == nil) return;
    NSRect b = [v bounds];
    NSPoint p = [v convertPoint: [e locationInWindow] fromView: nil];
    objc_setAssociatedObject(self, &k_editing, nil, OBJC_ASSOCIATION_RETAIN);
    if (_style == NSClockAndCalendarDatePickerStyle) {
        NSRect k = [self clkCalendarRect: b];
        BOOL cal = (_elements & 0x40) != 0;
        CGFloat y = [v isFlipped] ? p.y - k.origin.y : NSMaxY(k) - p.y, x = p.x - k.origin.x, w = NSWidth(k);
        NSUInteger was = _selectedUnit;
        if (cal && NSPointInRect(p, k)) {
            if (y < 20) {
                _selectedUnit = NSMonthCalendarUnit;
                if (x > w - 46 && x < w - 28) [self clkStep: -1];
                else if (x > w - 17) [self clkStep: 1];
                else if (x > w - 28) [self clkSet: [NSDate date] send: YES];
            } else if (y >= 37) {
                int i = (int) ((y - 37) / 18) * 7 + (int) MIN(6, MAX(0, (x - 3) / ((w - 6) / 7)));
                NSCalendar *c = [self clkCalendar];
                NSDateComponents *add = [[NSDateComponents new] autorelease];
                [add setDay: MIN(41, i)];
                [self clkSet: [c dateByAddingComponents: add toDate: [self clkGridStart: c month: NULL] options: 0] send: YES];
            }
        } else if (_elements & 0x04) {   /* Zeiger ziehen: nahe der Mitte die Stunde, sonst die Minute */
            NSRect f = cal ? NSMakeRect(NSMaxX(k) + 12, b.origin.y, NSWidth(b) - NSWidth(k) - 12, NSHeight(k)) : b;
            CGFloat r = MIN(NSWidth(f), NSHeight(f)) / 2;
            BOOL hour = hypot(p.x - NSMidX(f), p.y - NSMidY(f)) < r * .5;
            for (;; e = [[v window] nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask]) {
                p = [v convertPoint: [e locationInWindow] fromView: nil];
                double a = atan2(p.x - NSMidX(f), ([v isFlipped] ? -1 : 1) * (p.y - NSMidY(f)));
                if (a < 0) a += 2 * M_PI;
                NSCalendar *c = [self clkCalendar];
                NSDateComponents *t = [c components: NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit | NSHourCalendarUnit | NSMinuteCalendarUnit | NSSecondCalendarUnit fromDate: [self dateValue]];
                if (hour) [t setHour: (NSInteger) (a / (M_PI / 6)) % 12 + ([t hour] >= 12 ? 12 : 0)];
                else [t setMinute: (NSInteger) round(a / (M_PI / 30)) % 60];
                BOOL up = [e type] == NSLeftMouseUp;
                [self clkSet: [c dateFromComponents: t] send: up];
                if (up) break;
            }
        }
        _selectedUnit = was;
        return;
    }
    NSRect s = [self clkStepperRect: b];
    if (_style == NSTextFieldAndStepperDatePickerStyle && NSPointInRect(p, s)) {
        BOOL up = [v isFlipped] ? p.y < NSMidY(s) : p.y > NSMidY(s);
        NSTimeInterval wait = .5;
        _isUpHighlighted = up, _isDownHighlighted = !up;
        do {   /* gedrückt halten wiederholt */
            [self clkStep: up ? 1 : -1];
            e = [NSApp nextEventMatchingMask: NSLeftMouseUpMask untilDate: [NSDate dateWithTimeIntervalSinceNow: wait] inMode: NSEventTrackingRunLoopMode dequeue: YES];
            wait = .1;
        } while (e == nil);
        _isUpHighlighted = _isDownHighlighted = NO;
        [v setNeedsDisplay: YES];
        return;
    }
    ClkField f[12];
    int n = [self clkFields: f frame: [self clkFieldRect: b] draw: NO];
    for (int i = 0; i < n; i++)
        if (p.x < NSMaxX(f[i].rect) + 3 || i == n - 1) { _selectedUnit = f[i].unit; break; }
    [v setNeedsDisplay: YES];
}
@end
