/* NSAlert wie ab macOS 26: schmales Fenster ohne Titelleiste, großes Programmsymbol, Texte darunter, Knöpfe in voller Breite untereinander oder zu
 * zweit nebeneinander. Alle Maße am Mac ausgelesen (Test alr). */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

@interface NSObject (ClkAlertPriv)
- (void) setTitlebarAppearsTransparent: (BOOL) f;
- (void) setTitleVisibility: (NSInteger) v;
- (BOOL) alertShowHelp: (NSAlert *) a;
@end

static const char kDestructive;
@implementation NSButton (ClkDestructive)
- (BOOL) hasDestructiveAction { return objc_getAssociatedObject(self, &kDestructive) != nil; }
- (void) setHasDestructiveAction: (BOOL) f {
    objc_setAssociatedObject(self, &kDestructive, f ? @YES : nil, OBJC_ASSOCIATION_RETAIN);
    [self setNeedsDisplay: YES];
}
@end

static NSTextField *label(NSString *s, NSFont *f, CGFloat w, CGFloat *h, BOOL *wraps) {
    NSTextField *t = [[[NSTextField alloc] initWithFrame: NSMakeRect(0, 0, w, 16)] autorelease];
    [t setBezeled: NO]; [t setBordered: NO]; [t setDrawsBackground: NO]; [t setEditable: NO]; [t setSelectable: NO];
    [t setFont: f];
    [t setTextColor: [NSColor labelColor]];
    [[t cell] setWraps: YES];
    [t setStringValue: s];
    [[t cell] setLineBreakMode: NSLineBreakByWordWrapping];
    NSDictionary *a = [NSDictionary dictionaryWithObject: f forKey: NSFontAttributeName];
    CGFloat one = [@"X" boundingRectWithSize: NSMakeSize(1000, 1000) options: 1 attributes: a].size.height;
    int lines = MAX(1, (int) lround([s boundingRectWithSize: NSMakeSize(w - 4, 100000) options: 1 attributes: a].size.height / one));
    *h = 16 * lines;
    if (lines > 1) *wraps = YES;
    return t;
}

/* Warndreieck mit dem Programmsymbol in der Ecke (NSAlertStyleCritical) */
static NSImage *critical(NSImage *app) {
    NSImage *i = [[[NSImage alloc] initWithSize: NSMakeSize(64, 64)] autorelease];
    [i lockFocus];
    [[NSImage imageNamed: @"NSAlertPanelExclamation"] drawInRect: NSMakeRect(0, 0, 64, 64) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
    [app drawInRect: NSMakeRect(34, 0, 30, 30) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
    [i unlockFocus];
    return i;
}

@implementation NSAlert (ClkLayout)
- (void) _clkHelp: (id) sender {
    if ([_delegate respondsToSelector: @selector(alertShowHelp:)] && [_delegate alertShowHelp: self]) return;
    if (_helpAnchor) [[NSHelpManager sharedHelpManager] openHelpAnchor: _helpAnchor inBook: nil];
}

- (void) layout {
    if ([_buttons count] == 0) {
        [self addButtonWithTitle: NSLocalizedStringFromTableInBundle(@"OK", nil, [NSBundle bundleForClass: [NSAlert class]], @"")];
        [[_buttons objectAtIndex: 0] setTag: 0];
    }
    NSUInteger n = [_buttons count];
    NSSize acc = _accessoryView ? [_accessoryView frame].size : NSZeroSize;
    CGFloat W = MAX(260, acc.width + 32), tw = W - 40, mh = 0, ih = 0;
    BOOL left = _accessoryView || _showsSuppressionButton || _showsHelp;

    NSView *v = [[[NSView alloc] initWithFrame: NSMakeRect(0, 0, W, 10)] autorelease];
    NSTextField *m = [_messageText length] ? label(_messageText, [NSFont boldSystemFontOfSize: 13], tw, &mh, &left) : nil;
    NSTextField *t = [_informativeText length] ? label(_informativeText, [NSFont systemFontOfSize: 13], tw, &ih, &left) : nil;

    /* zwei kurze Knöpfe stehen nebeneinander, der erste rechts */
    BOOL pair = n == 2;
    for (NSButton *b in _buttons) {
        [b setButtonType: NSMomentaryPushInButton];
        [b setBezelStyle: NSRoundedBezelStyle];
        [[b cell] setControlSize: 3];
        [b setFont: [NSFont systemFontOfSize: 13]];
        if ([[b title] sizeWithAttributes: [NSDictionary dictionaryWithObject: [b font] forKey: NSFontAttributeName]].width > 110 - 24) pair = NO;
        NSUInteger i = [_buttons indexOfObjectIdenticalTo: b];
        NSString *k = [b keyEquivalent];
        if (i == 0 && [k length] == 0 && ![b hasDestructiveAction]) [b setKeyEquivalent: @"\r"];
        else if (i == 0 && [b hasDestructiveAction] && [k isEqualToString: @"\r"]) [b setKeyEquivalent: @""];
        else if (i > 0 && [k length] == 0 && [[NSArray arrayWithObjects: @"Cancel", @"Abbrechen", nil] containsObject: [b title]]) [b setKeyEquivalent: @"\e"];
        else if (i > 0 && [k length] == 0 && [[NSArray arrayWithObjects: @"Don’t Save", @"Don't Save", nil] containsObject: [b title]]) {
            [b setKeyEquivalent: @"d"];
            [b setKeyEquivalentModifierMask: NSCommandKeyMask];
        }
    }

    CGFloat y = 84;   /* von oben gemessen; am Ende steht hier die Höhe */
    CGFloat ym = y + 16, yt = m ? ym + mh + 10 : y + 10;
    y = t ? yt + ih : m ? ym + mh : y;
    CGFloat ys = y + 16;
    if (_showsSuppressionButton) y = ys + 16;
    CGFloat ya = y + 16;
    if (_accessoryView) y = ya + acc.height;
    CGFloat yb = y + 16;
    CGFloat H = yb + (pair ? 28 : n * 28 + (n - 1) * 6) + 16;
    [v setFrameSize: NSMakeSize(W, H)];

    NSImage *app = [NSApp applicationIconImage], *icon = _icon;
    if (icon == nil || [[icon name] isEqualToString: @"NSAlertPanelExclamation"]) icon = _style == NSCriticalAlertStyle ? critical(app) : app;
    NSImageView *iv = [[[NSImageView alloc] initWithFrame: NSMakeRect(left ? 20 : (W - 64) / 2, H - 84, 64, 64)] autorelease];
    [iv setImageScaling: NSImageScaleProportionallyUpOrDown];
    [iv setImage: icon];
    [v addSubview: iv];
    if (m) [m setFrame: NSMakeRect(20, H - ym - mh, tw, mh)], [m setAlignment: left ? NSNaturalTextAlignment : NSCenterTextAlignment], [v addSubview: m];
    if (t) [t setFrame: NSMakeRect(20, H - yt - ih, tw, ih)], [t setAlignment: left ? NSNaturalTextAlignment : NSCenterTextAlignment], [v addSubview: t];
    if (_showsSuppressionButton) {
        [_suppressionButton setButtonType: NSSwitchButton];
        [_suppressionButton setFont: [NSFont systemFontOfSize: 13]];
        [_suppressionButton setFrame: NSMakeRect(20, H - ys - 17, tw, 18)];
        [v addSubview: _suppressionButton];
    }
    if (_accessoryView) {
        [_accessoryView setFrameOrigin: NSMakePoint(floor((W - acc.width) / 2), H - ya - acc.height)];
        [v addSubview: _accessoryView];
    }
    if (_showsHelp) {
        NSButton *h = [[[NSButton alloc] initWithFrame: NSMakeRect(W - 40, H - 40, 28, 28)] autorelease];
        [h setTitle: @""];
        [[h cell] setControlSize: 3];
        [h setBezelStyle: NSHelpButtonBezelStyle];
        [h setTarget: self];
        [h setAction: @selector(_clkHelp:)];
        [v addSubview: h];
    }
    for (NSUInteger i = 0; i < n; i++) {
        NSRect r = pair ? NSMakeRect(W / 2 + (i ? -114 : 4), 16, 110, 28) : NSMakeRect((W - 228) / 2, H - yb - 28 - 34 * i, 228, 28);
        [[_buttons objectAtIndex: i] setFrame: r];
        [v addSubview: [_buttons objectAtIndex: i]];
    }

    if ([_window respondsToSelector: @selector(setTitlebarAppearsTransparent:)]) [_window setTitlebarAppearsTransparent: YES];
    if ([_window respondsToSelector: @selector(setTitleVisibility:)]) [_window setTitleVisibility: 1];
    [_window setTitle: @""];
    [_window setContentView: v];
    [_window setContentSize: NSMakeSize(W, H)];
    [_window center];
    if (_accessoryView && [_accessoryView acceptsFirstResponder]) [_window setInitialFirstResponder: _accessoryView];
    _needsLayout = NO;
}
@end
