/* Werkzeugleiste mit Bild und Beschriftung wie bei macOS 27 (Test tbm, am Mac gemessen): Leiste 56 Punkte hoch, Eintrag so breit wie seine
 * Beschriftung + 8, mindestens 55, Bild 32 × 32 oben, Text mit 11 Punkt darunter, der gewählte Eintrag in der Akzentfarbe auf einer Fläche.
 * Einstellungsfenster (NSWindowToolbarStylePreference, oder automatisch mit lauter wählbaren Einträgen) stehen mittig. Cocotron zeichnete
 * Beschriftungen mit weißem Schatten, Vorlagenbilder schwarz und den gewählten Eintrag als Aqua-Säule. */
#import <AppKit/AppKit.h>
#import <AppKit/NSToolbarItemView.h>
#import <AppKit/NSToolbarView.h>
#include <objc/message.h>

@interface NSColor (ClkToolbar)
+ (NSColor *) labelColor;
+ (NSColor *) secondaryLabelColor;
+ (NSColor *) tertiaryLabelColor;
@end
@interface NSToolbar (ClkToolbarPriv)
- (NSDictionary *) _labelAttributesForSizeMode: (NSInteger) m;
- (NSToolbarView *) _view;
@end
@interface NSToolbarItem (ClkToolbarPriv)
- (NSSize) sizeForSizeMode: (NSToolbarSizeMode) s displayMode: (NSToolbarDisplayMode) d minSize: (NSSize) mi maxSize: (NSSize) ma;
@end
@interface NSWindow (ClkToolbarPriv)
- (NSInteger) toolbarStyle;
@end
NSColor *ClkAccentColor(void);                               /* glass.m */
NSImage *ClkSymbolSized(NSImage *img, CGFloat side);         /* modern.m: Symbol in anderer Größe, nil wenn img keines ist */

enum { BarH = 56, IconBox = 32, LabelBottom = 13, TileBottom = 8, MinW = 55 };

static BOOL clk_dark(void) {
    SEL s = sel_registerName("_clokeIsDark"); Class a = objc_getClass("NSAppearance");
    return [a respondsToSelector: s] && ((BOOL (*)(id, SEL)) objc_msgSend)(a, s);
}
static BOOL is_space(NSString *i) {
    return [i isEqualToString: NSToolbarSeparatorItemIdentifier] || [i isEqualToString: NSToolbarSpaceItemIdentifier] ||
           [i isEqualToString: NSToolbarFlexibleSpaceItemIdentifier];
}
static BOOL labelled(NSInteger display) { return display == NSToolbarDisplayModeDefault || display == NSToolbarDisplayModeIconAndLabel; }

/* Einstellungsleiste: Einträge mittig */
BOOL ClkToolbarCentred(NSToolbar *tb, NSWindow *w) {
    if (!tb || !labelled([tb displayMode])) return NO;
    NSInteger st = [w respondsToSelector: @selector(toolbarStyle)] ? [w toolbarStyle] : 0;
    if (st) return st == 2;
    id d = [tb delegate];
    if (![d respondsToSelector: @selector(toolbarSelectableItemIdentifiers:)] || ![[tb items] count]) return NO;
    NSArray *sel = [d toolbarSelectableItemIdentifiers: tb];
    for (NSToolbarItem *i in [tb items])
        if (![sel containsObject: [i itemIdentifier]]) return NO;
    return YES;
}
CGFloat ClkToolbarContentWidth(NSToolbar *tb) {
    CGFloat w = 0;
    for (NSToolbarItem *i in [tb items])
        w += [i sizeForSizeMode: [tb sizeMode] displayMode: [tb displayMode] minSize: [i minSize] maxSize: [i maxSize]].width;
    return w;
}

/* Fläche wie die Titelzeile darüber, unten eine feine Linie */
void ClkToolbarBackground(NSToolbarView *v) {
    if (!ClkToolbarCentred([v toolbar], [v window])) return;
    NSRect b = [v bounds];
    BOOL d = clk_dark();
    [[NSColor colorWithCalibratedWhite: d ? 0x32 / 255. : 0xf6 / 255. alpha: 1] set];
    NSRectFill(b);
    [[NSColor colorWithCalibratedWhite: 0 alpha: d ? .45 : .12] set];
    NSRectFillUsingOperation(NSMakeRect(0, 0, NSWidth(b), 1), NSCompositeSourceOver);
}

@implementation NSToolbarItem (ClkToolbar)
- (BOOL) clkPlain { return ![self view] && !is_space([self itemIdentifier]) && labelled([[self toolbar] displayMode]); }

- (BOOL) clkSize: (NSSize *) out displayMode: (NSToolbarDisplayMode) mode {
    if ([self view] || is_space([self itemIdentifier]) || !labelled(mode)) return NO;
    CGFloat w = [[self label] sizeWithAttributes: [[self toolbar] _labelAttributesForSizeMode: NSToolbarSizeModeRegular]].width;
    *out = NSMakeSize(MAX(MinW, ceil(w) + 8), BarH);
    return YES;
}

- (void) clkDrawInRect: (NSRect) b selected: (BOOL) on highlighted: (BOOL) down {
    BOOL ok = [self isEnabled];
    NSColor *c = !ok ? [NSColor tertiaryLabelColor] : on ? ClkAccentColor() : down ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    if (on) {
        NSRect tile = NSMakeRect(NSMinX(b), NSMinY(b) + TileBottom, NSWidth(b), NSHeight(b) - TileBottom);
        [[NSColor colorWithCalibratedWhite: clk_dark() ? 1 : 0 alpha: clk_dark() ? .09 : .07] set];
        [[NSBezierPath bezierPathWithRoundedRect: tile xRadius: 8 yRadius: 8] fill];
    }
    NSMutableDictionary *a = [[[[self toolbar] _labelAttributesForSizeMode: NSToolbarSizeModeRegular] mutableCopy] autorelease];
    a[NSForegroundColorAttributeName] = c;
    NSSize ls = [[self label] sizeWithAttributes: a];
    [[self label] drawAtPoint: NSMakePoint(NSMinX(b) + floor((NSWidth(b) - ls.width) / 2), NSMinY(b) + LabelBottom + floor((14 - ls.height) / 2)) withAttributes: a];

    NSImage *img = [self image], *sym = img ? ClkSymbolSized(img, 22) : nil;
    if (sym) img = sym;
    NSSize s = [img size];
    if (!img || s.width <= 0 || s.height <= 0) return;
    CGFloat f = MIN(1, MIN(IconBox / s.width, IconBox / s.height));
    s = NSMakeSize(round(s.width * f), round(s.height * f));
    NSRect r = NSMakeRect(NSMinX(b) + floor((NSWidth(b) - s.width) / 2), NSMaxY(b) - IconBox + floor((IconBox - s.height) / 2), s.width, s.height);
    if ([img isTemplate]) {                                  /* Vorlage in der Textfarbe */
        NSImage *t = [[[NSImage alloc] initWithSize: s] autorelease];
        NSRect z = NSMakeRect(0, 0, s.width, s.height);
        [t lockFocus];
        [img drawInRect: z fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
        [c set];
        NSRectFillUsingOperation(z, NSCompositeSourceIn);
        [t unlockFocus];
        img = t;
    }
    [img drawInRect: r fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: [img isTemplate] || ok ? (down ? .7 : 1) : .4];
}
@end

@interface NSToolbarView (ClkToolbarPriv)
- (void) layoutViews;
@end
@implementation NSToolbarView (ClkToolbar)
/* mittige Einträge hängen von Fenster und Breite ab, beides kann sich nach dem Einfügen der Einträge ändern */
- (void) setFrameSize: (NSSize) s {
    CGFloat old = NSWidth([self frame]);
    [super setFrameSize: s];
    if (s.width != old && ClkToolbarCentred([self toolbar], [self window])) [self layoutViews];
}
- (void) viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if ([self window] && ClkToolbarCentred([self toolbar], [self window])) [self layoutViews];
}
@end
