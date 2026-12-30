/* Kontext-, Aufklapp- und Untermenüs im Aussehen der ClokeOS-Menüleiste (Maße und Farben wie pd26/theme/CLTheme.m): Glasfläche mit runder,
 * farbiger Auswahl, Bilder, Tastenkürzel, Zeilen mit eigener Ansicht (Suchfelder), Rollen, wenn ein Menü höher als der Bildschirm ist.
 * Das Fenster trägt ringsum MARGIN Punkte Rand für den Schatten; WSWindow lässt den Compositor die Fläche dahinter unscharf machen. */
#import <AppKit/AppKit.h>
#import <AppKit/NSMenuWindow.h>
#import <AppKit/NSSubmenuView.h>
#import <objc/runtime.h>
#include "../../pd26/glass/CLGlass.h"

#define MARGIN 16
#define PAD 5
#define RADIUS 13
#define ROW 24
#define SEPARATOR 11
#define LEAD 14     /* vor dem Titel, darin das Häkchen */
#define ARROW 18    /* Rollpfeil oben und unten */

@interface NSMenuItem (ClkMenus)
- (NSView *) view;
- (NSInteger) indentationLevel;
- (BOOL) isSectionHeader;
- (NSAttributedString *) attributedTitle;
@end
@interface NSMenuView (ClkMenus)
- (CGFloat) heightOfMenuItem: (NSMenuItem *) item;
- (CGFloat) _clkPanelTop;
- (void) _clkRelayout;
@end
@interface NSEvent (ClkMenus)
+ (NSUInteger) pressedMouseButtons;
@end
@interface NSWindow (ClkMenusRect)
- (NSRect) convertRectToScreen: (NSRect) r;
@end
@interface NSAppearance (ClkMenus)
+ (BOOL) _clokeIsDark;
@end

static char k_scroll, k_timer, k_sig;
/* Die Größe, die die Ansicht einer Zeile mitbringt; im Menü wird sie so breit wie das Menü */
static NSSize view_size(NSView *v) {
    static char k;
    NSValue *n = objc_getAssociatedObject(v, &k);
    if (!n) objc_setAssociatedObject(v, &k, n = [NSValue valueWithSize: [v frame].size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return [n sizeValue];
}
static BOOL night(void) {
    Class a = NSClassFromString(@"NSAppearance");
    return [a respondsToSelector: @selector(_clokeIsDark)] && [a _clokeIsDark];
}
static NSFont *font(void) { return [NSFont menuFontOfSize: 13]; }

static NSString *shortcut(NSMenuItem *item) {
    static const struct { unichar c; NSString *s; } keys[] = {
        {'\r', @"\u21a9"}, {'\t', @"\u21e5"}, {0x1b, @"\u238b"}, {0x7f, @"\u232b"}, {'\b', @"\u232b"}, {' ', @"Space"},
        {NSUpArrowFunctionKey, @"\u2191"}, {NSDownArrowFunctionKey, @"\u2193"}, {NSLeftArrowFunctionKey, @"\u2190"}, {NSRightArrowFunctionKey, @"\u2192"},
        {NSDeleteFunctionKey, @"\u2326"}, {NSHomeFunctionKey, @"\u2196"}, {NSEndFunctionKey, @"\u2198"}, {NSPageUpFunctionKey, @"\u21de"}, {NSPageDownFunctionKey, @"\u21df"}, {3, @"\u2305"},
    };
    NSString *key = [item keyEquivalent], *name = [key uppercaseString];
    if ([key length] == 0) return nil;
    NSUInteger m = [item keyEquivalentModifierMask];
    if (![[key lowercaseString] isEqualToString: key]) m |= NSShiftKeyMask;
    for (size_t i = 0; i < sizeof keys / sizeof *keys; i++)
        if ([key characterAtIndex: 0] == keys[i].c) name = keys[i].s;
    if ([key characterAtIndex: 0] >= NSF1FunctionKey && [key characterAtIndex: 0] <= NSF35FunctionKey) name = [NSString stringWithFormat: @"F%d", [key characterAtIndex: 0] - NSF1FunctionKey + 1];
    return [NSString stringWithFormat: @"%@%@%@%@%@", m & NSControlKeyMask ? @"\u2303" : @"", m & NSAlternateKeyMask ? @"\u2325" : @"", m & NSShiftKeyMask ? @"\u21e7" : @"",
                                       m & NSCommandKeyMask ? @"\u2318" : @"", name];
}
static NSSize text_size(NSString *t) { return [t sizeWithAttributes: [NSDictionary dictionaryWithObject: font() forKey: NSFontAttributeName]]; }
static NSSize image_size(NSMenuItem *i) {
    NSSize s = [i image] ? [[i image] size] : NSZeroSize;
    if (s.height > ROW - 4 && s.height <= 0) s = NSZeroSize;
    return s;
}
/* Breite der Bildspalte: die Titel aller Einträge beginnen untereinander, sobald einer ein Bild hat */
static CGFloat image_column(NSArray *items) {
    CGFloat w = 0;
    for (NSMenuItem *i in items) if (![i isSeparatorItem] && ![i view]) w = MAX(w, image_size(i).width);
    return w > 0 ? ceil(w) + 6 : 0;
}
static void line(NSRect r, const CGFloat *p, int n, CGFloat w, NSColor *c) {
    NSBezierPath *b = [NSBezierPath bezierPath];
    for (int i = 0; i < n; i++) {
        NSPoint q = NSMakePoint(NSMinX(r) + p[2 * i], NSMinY(r) + p[2 * i + 1]);
        if (i) [b lineToPoint: q]; else [b moveToPoint: q];
    }
    [b setLineWidth: w];
    [b setLineCapStyle: NSRoundLineCapStyle];
    [b setLineJoinStyle: NSRoundLineJoinStyle];
    [c setStroke];
    [b stroke];
}

@implementation NSSubmenuView (ClkMenus)
- (CGFloat) _clkScroll { return [objc_getAssociatedObject(self, &k_scroll) doubleValue]; }
- (CGFloat) _clkPanelTop { return MARGIN; }

- (CGFloat) heightOfMenuItem: (NSMenuItem *) i {
    if ([i isSeparatorItem]) return SEPARATOR;
    if ([i view]) return view_size([i view]).height;
    return MAX(ROW, image_size(i).height + 4);
}
- (NSSize) contentSizeForItem: (NSMenuItem *) i { return NSMakeSize(0, [self heightOfMenuItem: i]); }
- (NSSize) sizeForMenuItems: (NSArray *) items {
    CGFloat w = 0, h = 0, column = image_column(items);
    for (NSMenuItem *i in items) {
        h += [self heightOfMenuItem: i];
        if ([i isSeparatorItem]) continue;
        if ([i view]) { w = MAX(w, view_size([i view]).width - 2 * PAD); continue; }
        NSAttributedString *a = [i attributedTitle];
        CGFloat t = LEAD + ([a length] ? [a size].width : text_size([i title] ?: @"").width) + 13;
        t += column;
        if ([i respondsToSelector: @selector(indentationLevel)]) t += 10 * [i indentationLevel];
        NSString *k = shortcut(i);
        if (k) t += 22 + text_size(k).width;
        if ([i hasSubmenu]) t += 18;
        w = MAX(w, t);
    }
    CGFloat most = NSHeight([([[self window] screen] ?: [NSScreen mainScreen]) visibleFrame]) - 8;
    return NSMakeSize(ceil(MAX(w, 40)) + 2 * (PAD + MARGIN), MIN(ceil(h) + 2 * PAD, most) + 2 * MARGIN);
}

/* Inhalt höher als das Fenster? Dann rollt er zwischen zwei Pfeilen */
- (CGFloat) _clkOverflow {
    CGFloat h = 0;
    for (NSMenuItem *i in [self visibleItemArray]) h += [self heightOfMenuItem: i];
    return MAX(0, ceil(h) + 2 * PAD + 2 * MARGIN - NSHeight([self bounds]));
}
- (NSRect) _clkArea {
    NSRect r = NSInsetRect([self bounds], MARGIN + PAD, MARGIN + PAD);
    CGFloat over = [self _clkOverflow], at = [self _clkScroll];
    if (over > 0 && at > 0) r.origin.y += ARROW - PAD, r.size.height -= ARROW - PAD;
    if (over > 0 && at < over) r.size.height -= ARROW - PAD;
    return r;
}
- (NSRect) _clkRectOfItem: (NSUInteger) n {
    NSRect r = NSInsetRect([self bounds], MARGIN + PAD, MARGIN + PAD);
    r.origin.y -= [self _clkScroll];
    NSUInteger k = 0;
    for (NSMenuItem *i in [self visibleItemArray]) {
        r.size.height = [self heightOfMenuItem: i];
        if (k++ == n) return r;
        r.origin.y += r.size.height;
    }
    return NSZeroRect;
}
- (NSUInteger) itemIndexAtPoint: (NSPoint) p rect: (NSRect *) rect {
    NSUInteger n = [[self visibleItemArray] count];
    [self _clkAutoscroll: p];
    if (!NSMouseInRect(p, [self _clkArea], YES)) return NSNotFound;
    for (NSUInteger i = 0; i < n; i++) {
        NSRect r = [self _clkRectOfItem: i];
        if (!NSMouseInRect(p, r, YES)) continue;
        if (rect) *rect = [self _clkOverflow] > 0 ? NSZeroRect : r;
        NSMenuItem *m = [[self visibleItemArray] objectAtIndex: i];
        return [m isSeparatorItem] || !([m isEnabled] || [m hasSubmenu]) ? NSNotFound : i;
    }
    return NSNotFound;
}
- (NSUInteger) itemIndexAtPoint: (NSPoint) p { return [self itemIndexAtPoint: p rect: NULL]; }
- (void) setSelectedItemIndex: (NSUInteger) i {
    if (i == _selectedItemIndex) return;
    _selectedItemIndex = i;
    if (i != NSNotFound && [self _clkOverflow] > 0) {   /* mit den Pfeiltasten gewählt: ins Bild rollen */
        NSRect a = [self _clkArea], r = [self _clkRectOfItem: i];
        CGFloat d = NSMinY(r) < NSMinY(a) ? NSMinY(r) - NSMinY(a) - ARROW : NSMaxY(r) > NSMaxY(a) ? NSMaxY(r) - NSMaxY(a) + ARROW : 0;
        if (d) [self _clkScrollBy: d];
    }
    [self setNeedsDisplay: YES];
}

- (void) _clkScrollBy: (CGFloat) d {
    CGFloat to = MAX(0, MIN([self _clkScroll] + d, [self _clkOverflow]));
    if (to == [self _clkScroll]) return;
    objc_setAssociatedObject(self, &k_scroll, [NSNumber numberWithDouble: to], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self _clkPlaceViews];
    [self setNeedsDisplay: YES];
}
- (int) _clkArrowAt: (NSPoint) p {
    NSRect a = [self _clkArea];
    CGFloat over = [self _clkOverflow];
    if (over <= 0 || p.x < NSMinX(a) || p.x > NSMaxX(a)) return 0;
    return p.y < NSMinY(a) && [self _clkScroll] > 0 ? -1 : p.y > NSMaxY(a) && [self _clkScroll] < over ? 1 : 0;
}
- (void) _clkAutoscroll: (NSPoint) p {
    NSTimer *t = objc_getAssociatedObject(self, &k_timer);
    if (![self _clkArrowAt: p] || t) return;
    t = [NSTimer timerWithTimeInterval: 1. / 60 target: self selector: @selector(_clkScrollTick:) userInfo: nil repeats: YES];
    objc_setAssociatedObject(self, &k_timer, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [[NSRunLoop currentRunLoop] addTimer: t forMode: NSEventTrackingRunLoopMode];
}
- (void) _clkScrollTick: (NSTimer *) t {
    NSPoint p = [self convertPoint: [[self window] convertScreenToBase: [NSEvent mouseLocation]] fromView: nil];
    int way = [[self window] isVisible] ? [self _clkArrowAt: p] : 0;
    if (way) [self _clkScrollBy: way * 5];
    else {
        [t invalidate];
        objc_setAssociatedObject(self, &k_timer, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

/* Zeilen mit eigener Ansicht */
- (void) _clkPlaceViews {
    [self setAutoresizesSubviews: NO];
    NSArray *items = [self visibleItemArray];
    NSRect area = [self _clkArea];
    for (NSView *v in [NSArray arrayWithArray: [self subviews]]) {
        BOOL used = NO;
        for (NSMenuItem *i in items) used |= [i view] == v;
        if (!used) [v removeFromSuperview];
    }
    for (NSUInteger k = 0; k < [items count]; k++) {
        NSView *v = [[items objectAtIndex: k] view];
        if (!v) continue;
        NSRect r = [self _clkRectOfItem: k];
        r.origin.x -= PAD, r.size.width += 2 * PAD;
        if ([v superview] != self) [self addSubview: v];
        [v setFrame: r];
        [v setHidden: NSMinY(r) < NSMinY(area) - 1 || NSMaxY(r) > NSMaxY(area) + 1];
    }
}
/* Einträge können kommen und gehen, während das Menü offen ist (Suchfeld, nachgeladene Listen): zehnmal je Sekunde nachsehen */
- (NSString *) _clkSignature {
    NSMutableString *s = [NSMutableString string];
    for (NSMenuItem *i in [self visibleItemArray]) [s appendFormat: @"%p%@%d%d%p|", i, [i title], [i isEnabled], (int) [i state], [i view]];
    return s;
}
- (void) _clkCheck: (NSTimer *) t {
    if (![[self window] isVisible]) { [t invalidate]; return; }
    NSString *now = [self _clkSignature];
    /* der Compositor meldet beim schnellen Wachsen und Schrumpfen manchmal noch eine alte Größe zurück */
    if ([now isEqualToString: objc_getAssociatedObject(self, &k_sig)] && NSEqualSizes([[self window] frame].size, [self frame].size)) return;
    objc_setAssociatedObject(self, &k_sig, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self _clkRelayout];
}
- (void) viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (![self window]) return;
    [self _clkPlaceViews];
    objc_setAssociatedObject(self, &k_sig, [self _clkSignature], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [[NSRunLoop currentRunLoop] addTimer: [NSTimer timerWithTimeInterval: .1 target: self selector: @selector(_clkCheck:) userInfo: nil repeats: YES] forMode: NSEventTrackingRunLoopMode];
}
- (void) setFrameSize: (NSSize) s {
    [super setFrameSize: s];
    if ([self window]) [self _clkPlaceViews];
}
/* Das Menü hat sich geändert, während es offen ist (Suchfeld): Oberkante bleibt */
- (void) _clkRelayout {
    NSWindow *w = [self window];
    NSRect f = [w frame];
    NSSize s = [self sizeForMenuItems: [self visibleItemArray]];
    s.width = MAX(s.width, NSWidth(f));
    if (_selectedItemIndex != NSNotFound && _selectedItemIndex >= [[self visibleItemArray] count]) _selectedItemIndex = NSNotFound;
    if (s.height != NSHeight(f) || !NSEqualSizes(f.size, [self frame].size)) {
        f.origin.y += NSHeight(f) - s.height;
        f.size = s;
        [w setFrame: f display: NO];
        [self setFrame: NSMakeRect(0, 0, s.width, s.height)];
    }
    objc_setAssociatedObject(self, &k_scroll, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self _clkPlaceViews];
    [self setNeedsDisplay: YES];
}

- (void) _clkDrawItem: (NSMenuItem *) item inRect: (NSRect) r selected: (BOOL) sel dark: (BOOL) dark {
    if ([item isSeparatorItem]) {
        [[NSColor colorWithCalibratedWhite: dark ? 1 : 0 alpha: dark ? .13 : .10] setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(r) + 10, floor(NSMidY(r)), NSWidth(r) - 20, 1), NSCompositeSourceOver);
        return;
    }
    if ([item view]) return;
    BOOL able = [item isEnabled] || [item hasSubmenu], head = [item respondsToSelector: @selector(isSectionHeader)] && [item isSectionHeader];
    if (sel && able) {
        [CLAccent() setFill];
        [[NSBezierPath bezierPathWithRoundedRect: r xRadius: 8 yRadius: 8] fill];
        [[NSColor colorWithCalibratedWhite: 1 alpha: .22] setStroke];
        [[NSBezierPath bezierPathWithRoundedRect: NSInsetRect(r, .5, .5) xRadius: 7.5 yRadius: 7.5] stroke];
    } else sel = NO;
    CGFloat on = able || head ? 1 : .36, x = NSMinX(r) + LEAD, mid = NSHeight(r) / 2;
    NSColor *text = sel ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite: dark ? .97 : .08 alpha: head ? .55 : on];
    NSColor *dim = sel ? [NSColor colorWithCalibratedWhite: 1 alpha: .8] : [NSColor colorWithCalibratedWhite: dark ? .97 : .08 alpha: .5 * on];
    if ([item respondsToSelector: @selector(indentationLevel)]) x += 10 * [item indentationLevel];

    if ([item state] == NSOnState) {
        CGFloat p[] = {3.6, mid + .4, 5.8, mid + 2.8, 10, mid - 3.2};
        line(r, p, 3, 1.5, text);
    } else if ([item state] == NSMixedState) {
        CGFloat p[] = {4, mid, 9.4, mid};
        line(r, p, 2, 1.5, text);
    }
    CGFloat column = image_column([self visibleItemArray]);
    NSImage *im = [item image];
    if (im) {
        NSSize s = image_size(item);
        NSRect f = NSMakeRect(x + floor((column - 6 - s.width) / 2), floor(NSMinY(r) + (NSHeight(r) - s.height) / 2), s.width, s.height);
        if ([im isTemplate]) {
            NSImage *t = [[[NSImage alloc] initWithSize: s] autorelease];
            NSRect b = NSMakeRect(0, 0, s.width, s.height);
            [t lockFocus];
            [im drawInRect: b fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
            [text setFill];
            NSRectFillUsingOperation(b, NSCompositeSourceIn);
            [t unlockFocus];
            im = t;
        }
        [im drawInRect: f fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: on respectFlipped: YES hints: nil];
    }
    if (!head) x += column;
    NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys: head ? [NSFont boldSystemFontOfSize: 11] : font(), NSFontAttributeName, text, NSForegroundColorAttributeName, nil];
    NSAttributedString *own = [item attributedTitle];
    if ([own length] && !head) {
        NSMutableAttributedString *m = [[own mutableCopy] autorelease];
        NSRange all = NSMakeRange(0, [m length]);
        if (sel || !able) [m addAttribute: NSForegroundColorAttributeName value: text range: all];
        else for (NSUInteger p = 0; p < all.length;) {   /* ohne eigene Farbe: die des Menüs */
            NSRange e;
            if (![m attribute: NSForegroundColorAttributeName atIndex: p effectiveRange: &e]) [m addAttribute: NSForegroundColorAttributeName value: text range: e];
            p = NSMaxRange(e);
        }
        [m drawAtPoint: NSMakePoint(x, floor(NSMinY(r) + (NSHeight(r) - [m size].height) / 2))];
    } else {
        NSString *t = [item title] ?: @"";
        [t drawAtPoint: NSMakePoint(x, floor(NSMinY(r) + (NSHeight(r) - [t sizeWithAttributes: a].height) / 2)) withAttributes: a];
    }
    NSString *keys = shortcut(item);
    if (keys) {
        NSDictionary *b = [NSDictionary dictionaryWithObjectsAndKeys: font(), NSFontAttributeName, dim, NSForegroundColorAttributeName, nil];
        NSSize s = [keys sizeWithAttributes: b];
        [keys drawAtPoint: NSMakePoint(NSMaxX(r) - s.width - 11, floor(NSMinY(r) + (NSHeight(r) - s.height) / 2)) withAttributes: b];
    }
    if ([item hasSubmenu]) {
        CGFloat q = NSWidth(r) - 11, p[] = {q - 1.8, mid - 3.8, q + 1.8, mid, q - 1.8, mid + 3.8};
        line(r, p, 3, 1.5, dim);
    }
}
- (void) drawRect: (NSRect) dirty {
    BOOL dark = night();
    NSRect b = NSInsetRect([self bounds], MARGIN, MARGIN);
    [[NSColor clearColor] setFill];
    NSRectFillUsingOperation([self bounds], NSCompositeCopy);
    for (int k = 10; k >= 1; k--) {   /* Schatten */
        [[NSColor colorWithCalibratedWhite: 0 alpha: dark ? .030 : .016] setFill];
        [[NSBezierPath bezierPathWithRoundedRect: NSOffsetRect(NSInsetRect(b, -k * 1.2, -k * 1.2), 0, 4) xRadius: RADIUS + k * 1.2 yRadius: RADIUS + k * 1.2] fill];
    }
    CLDrawPanel(b, RADIUS, nil, .80, dark ? CLDark : 0);

    NSArray *items = [self visibleItemArray];
    NSRect area = [self _clkArea];
    CGFloat over = [self _clkOverflow], at = [self _clkScroll];
    [NSGraphicsContext saveGraphicsState];
    if (over > 0) NSRectClip(NSMakeRect(NSMinX(b), NSMinY(area), NSWidth(b), NSHeight(area)));
    for (NSUInteger i = 0; i < [items count]; i++) {
        NSRect r = [self _clkRectOfItem: i];
        if (NSIntersectsRect(r, area)) [self _clkDrawItem: [items objectAtIndex: i] inRect: r selected: i == _selectedItemIndex dark: dark];
    }
    [NSGraphicsContext restoreGraphicsState];
    NSColor *c = [NSColor colorWithCalibratedWhite: dark ? .97 : .08 alpha: .7];
    CGFloat x = NSMidX(b);
    if (over > 0 && at > 0) line(NSZeroRect, (CGFloat[]) {x - 4, NSMinY(b) + 11, x, NSMinY(b) + 7, x + 4, NSMinY(b) + 11}, 3, 1.5, c);
    if (over > 0 && at < over) line(NSZeroRect, (CGFloat[]) {x - 4, NSMaxY(b) - 11, x, NSMaxY(b) - 7, x + 4, NSMaxY(b) - 11}, 3, 1.5, c);
}

- (NSMenuView *) viewAtSelectedIndexPositionOnScreen: (NSScreen *) screen {
    NSMenu *m = [[self itemAtSelectedIndex] submenu];
    id d = [m delegate];
    if (!m) return nil;
    if ([d respondsToSelector: @selector(menuNeedsUpdate:)]) [d menuNeedsUpdate: m];   /* erst jetzt gefüllte Untermenüs */
    if ([m numberOfItems] == 0) return nil;
    if ([d respondsToSelector: @selector(menuWillOpen:)]) [d menuWillOpen: m];
    [m update];
    NSMenuWindow *branch = [[NSMenuWindow alloc] initWithMenu: m];
    [self positionBranchForSelectedItem: branch screen: screen];
    [branch orderFront: nil];
    return [branch menuView];
}
/* Untermenü: überlappt um 5 Punkte, die erste Zeile auf Höhe der gewählten, links nur ohne Platz rechts */
- (void) positionBranchForSelectedItem: (NSWindow *) branch screen: (NSScreen *) screen {
    NSRect r = [[self window] convertRectToScreen: [self convertRect: [self _clkRectOfItem: _selectedItemIndex] toView: nil]], f = [branch frame], s = [screen visibleFrame];
    f.origin.x = NSMaxX(r) + PAD - 5 - MARGIN;
    if (NSMaxX(f) - MARGIN > NSMaxX(s)) f.origin.x = NSMinX(r) - PAD + 5 + MARGIN - NSWidth(f);
    f.origin.y = NSMaxY(r) + PAD + MARGIN - NSHeight(f);
    f.origin.y = MAX(MIN(f.origin.y, NSMaxY(s) + MARGIN - NSHeight(f)), NSMinY(s) - MARGIN);
    [branch setFrameOrigin: f.origin];
}
@end

/* Fenster: durchsichtig, die Ecke des Menüs (nicht des Schattens) liegt am Klick */
BOOL ClkMenuWindow(NSWindow *w) { return [w isKindOfClass: [NSMenuWindow class]] && [[(NSMenuWindow *) w menuView] isKindOfClass: [NSSubmenuView class]]; }
@implementation NSMenuWindow (ClkMenus)
- (BOOL) isOpaque { return NO; }
- (BOOL) hasShadow { return NO; }
- (NSColor *) backgroundColor { return [NSColor clearColor]; }
- (void) setFrameTopLeftPoint: (NSPoint) p {
    NSRect f = [self frame], s = [([self screen] ?: [NSScreen mainScreen]) visibleFrame];
    if (ClkMenuWindow(self)) {
        p.x -= MARGIN, p.y += MARGIN;
        p.x = MAX(MIN(p.x, NSMaxX(s) + MARGIN - NSWidth(f)), NSMinX(s) - MARGIN);
        p.y = MIN(MAX(p.y, NSMinY(s) - MARGIN + NSHeight(f)), NSMaxY(s) + MARGIN);
    }
    [super setFrameTopLeftPoint: p];
}
/* Tasten an ein Suchfeld im Menü; danach können Einträge verschwunden sein */
- (BOOL) _clkTakesKey: (NSEvent *) e {
    NSMenuView *v = [self menuView];
    unichar c = [[e characters] length] ? [[e characters] characterAtIndex: 0] : 0;
    if (c == '\r' || c == 27 || (c >= NSUpArrowFunctionKey && c <= NSRightArrowFunctionKey)) return NO;
    for (NSMenuItem *i in [v itemArray]) {
        NSMutableArray *look = [NSMutableArray arrayWithObjects: [i view], nil];
        while ([look count]) {
            NSView *t = [look lastObject];
            [look removeLastObject];
            if ([t isKindOfClass: [NSTextField class]] && [(NSTextField *) t isEditable]) {
                if (![(NSTextField *) t currentEditor]) [self makeFirstResponder: t];
                [[self firstResponder] keyDown: e];
                [v _clkRelayout];
                return YES;
            }
            [look addObjectsFromArray: [t subviews]];
        }
    }
    return NO;
}
@end
