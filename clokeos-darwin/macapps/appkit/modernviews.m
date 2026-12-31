/* Kleinere Methoden neuerer macOS-Fassungen, die Darlings Klassen fehlen und deren Ergebnis zählt: Texte messen und zeichnen mit
 * Optionen, Umrechnungen von NSView und CALayer, Steuerelementgröße, Schieber, geteilte Ansichten, Tabellen, Textansicht, Dokumente. Was ein Programm nur
 * setzt und nie sieht, fehlt weiter mit Absicht (CLOKE_LENIENT meldet es). Die Liste entstand aus dem Vergleich der Klassen am Mac mit denen
 * im laufenden Logic Pro. */
#import <AppKit/AppKit.h>
#import <QuartzCore/CALayer.h>
#import <AppKit/NSStringDrawer.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define ASSOC_OBJ(G, S)                                                                                          \
    static char k_##G;                                                                                           \
    -(id) G { return objc_getAssociatedObject(self, &k_##G); }                                                   \
    -(void) S: (id) v { objc_setAssociatedObject(self, &k_##G, v, OBJC_ASSOCIATION_RETAIN); }
#define ASSOC_NUM(T, G, S, DEF, GET)                                                                             \
    static char k_##G;                                                                                           \
    -(T) G { id v = objc_getAssociatedObject(self, &k_##G); return v ? (T) [v GET] : (T) (DEF); }                \
    -(void) S: (T) v { objc_setAssociatedObject(self, &k_##G, @(v), OBJC_ASSOCIATION_RETAIN); }

#pragma mark Text

enum { LineFragmentOrigin = 1 };

extern NSAttributedString *ClkTruncated(NSAttributedString *, CGFloat, BOOL);   /* modern.m */
@implementation NSString (ClkDrawing)
- (NSRect) boundingRectWithSize: (NSSize) size options: (NSStringDrawingOptions) o attributes: (NSDictionary *) a context: (id) c { return [self boundingRectWithSize: size options: o attributes: a]; }
- (void) drawWithRect: (NSRect) r options: (NSStringDrawingOptions) o attributes: (NSDictionary *) a {
    [[[[NSAttributedString alloc] initWithString: self attributes: a] autorelease] drawWithRect: r options: o];
}
- (void) drawWithRect: (NSRect) r options: (NSStringDrawingOptions) o attributes: (NSDictionary *) a context: (id) c { [self drawWithRect: r options: o attributes: a]; }
- (BOOL) localizedCaseInsensitiveContainsString: (NSString *) s { return [self rangeOfString: s options: NSCaseInsensitiveSearch].location != NSNotFound; }
- (NSString *) localizedLowercaseString { return [self lowercaseString]; }
- (NSString *) localizedUppercaseString { return [self uppercaseString]; }
@end

@implementation NSAttributedString (ClkDrawing)
- (NSRect) boundingRectWithSize: (NSSize) size options: (NSStringDrawingOptions) o {
    NSSize s = [[NSStringDrawer sharedStringDrawer] sizeOfAttributedString: self inSize: size];
    return NSMakeRect(0, 0, s.width, s.height);
}
- (NSRect) boundingRectWithSize: (NSSize) size options: (NSStringDrawingOptions) o context: (id) c { return [self boundingRectWithSize: size options: o]; }
- (void) drawWithRect: (NSRect) r options: (NSStringDrawingOptions) o {
    if (o & LineFragmentOrigin || [self length] == 0) {
        /* NSStringDrawingTruncatesLastVisibleLine: hat nur eine Zeile Platz, endet sie mit einem Auslassungszeichen */
        NSAttributedString *s = self;
        if ((o & 32) && [self length] && r.size.width > 0 && r.size.height > 0 && r.size.height < 2 * [self size].height)
            s = ClkTruncated(self, r.size.width, YES);
        [s drawInRect: r];
        return;
    }
    NSFont *f = [self attribute: NSFontAttributeName atIndex: 0 effectiveRange: NULL] ?: [NSFont userFontOfSize: 0];
    BOOL flipped = [[NSGraphicsContext currentContext] isFlipped];
    NSPoint at = NSMakePoint(r.origin.x, r.origin.y + (flipped ? -[f ascender] : [f descender]));
    /* nur die erste Zeile; mit einer Breite gelten Ausrichtung, Kürzung und Zuschnitt des Absatzstils (Test drw) */
    NSRange nl = [[self string] rangeOfCharacterFromSet: [NSCharacterSet newlineCharacterSet]];
    NSAttributedString *s = nl.location == NSNotFound ? self : [self attributedSubstringFromRange: NSMakeRange(0, nl.location)];
    if ([s length] == 0) return;
    if (r.size.width <= 0 || r.size.width >= 1e6) { [s drawAtPoint: at]; return; }
    s = ClkTruncated(s, r.size.width, NO);
    CGFloat w = [s size].width;
    NSTextAlignment al = [[s attribute: NSParagraphStyleAttributeName atIndex: 0 effectiveRange: NULL] alignment];
    if (w <= r.size.width) {
        if (al == NSRightTextAlignment) at.x += r.size.width - w;
        else if (al == NSCenterTextAlignment) at.x += (r.size.width - w) / 2;
        [s drawAtPoint: at];
        return;
    }
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(r.origin.x, r.origin.y - 1000, r.size.width, 2000));
    [s drawAtPoint: at];
    CGContextRestoreGState(c);
}
- (void) drawWithRect: (NSRect) r options: (NSStringDrawingOptions) o context: (id) c { [self drawWithRect: r options: o]; }
- (BOOL) containsAttachmentsInRange: (NSRange) r {
    for (NSUInteger i = r.location; i < NSMaxRange(r) && i < [self length];) {
        NSRange e;
        if ([self attribute: NSAttachmentAttributeName atIndex: i effectiveRange: &e]) return YES;
        i = NSMaxRange(e);
    }
    return NO;
}
@end

@implementation NSFont (ClkSize)
- (NSFont *) fontWithSize: (CGFloat) s { return [NSFont fontWithName: [self fontName] size: s] ?: self; }
- (BOOL) isVertical { return NO; }
@end

@implementation NSTextStorage (ClkFont)
- (NSFont *) font { return [self length] ? [self attribute: NSFontAttributeName atIndex: 0 effectiveRange: NULL] : nil; }
- (NSColor *) foregroundColor { return [self length] ? [self attribute: NSForegroundColorAttributeName atIndex: 0 effectiveRange: NULL] : nil; }
- (void) setForegroundColor: (NSColor *) c {
    NSRange all = NSMakeRange(0, [self length]);
    if (c) [self addAttribute: NSForegroundColorAttributeName value: c range: all];
    else [self removeAttribute: NSForegroundColorAttributeName range: all];
}
@end

@implementation NSTextView (ClkModern)
- (void) insertText: (id) s replacementRange: (NSRange) r {
    if (r.location != NSNotFound && NSMaxRange(r) <= [[self string] length]) [self setSelectedRange: r];
    [self insertText: s];
}
- (void) pasteAsPlainText: (id) sender {
    NSString *s = [[NSPasteboard generalPasteboard] stringForType: NSStringPboardType];
    if (s) [self insertText: s];
}
- (void) setAlignment: (NSTextAlignment) a range: (NSRange) r {
    NSRange old = [self selectedRange];
    [self setSelectedRange: r];
    [self alignText: a];
    [self setSelectedRange: old];
}
- (void) alignText: (NSTextAlignment) a {
    NSMutableParagraphStyle *p = [[[NSParagraphStyle defaultParagraphStyle] mutableCopy] autorelease];
    [p setAlignment: a];
    [[self textStorage] addAttribute: NSParagraphStyleAttributeName value: p range: [self selectedRange]];
}
ASSOC_OBJ(placeholderString, setPlaceholderString)
ASSOC_OBJ(placeholderAttributedString, setPlaceholderAttributedString)
ASSOC_OBJ(linkTextAttributes, setLinkTextAttributes)
@end

@implementation NSTextContainer (ClkSize)
- (NSSize) size { return [self containerSize]; }
- (void) setSize: (NSSize) s { [self setContainerSize: s]; }
@end

#pragma mark Ansichten

@implementation NSView (ClkModernViews)
- (NSRect) backingAlignedRect: (NSRect) r options: (NSUInteger) o {
    /* NSAlignMin/Max/Width/Height in Einser-Schritten: innen, außen, nächste ganze Zahl */
    if (o & 0xf00) return NSMakeRect(floor(r.origin.x), floor(r.origin.y), ceil(NSMaxX(r)) - floor(r.origin.x), ceil(NSMaxY(r)) - floor(r.origin.y));
    if (o & 0xf) return NSMakeRect(ceil(r.origin.x), ceil(r.origin.y), MAX(0, floor(NSMaxX(r)) - ceil(r.origin.x)), MAX(0, floor(NSMaxY(r)) - ceil(r.origin.y)));
    return NSMakeRect(round(r.origin.x), round(r.origin.y), round(NSMaxX(r)) - round(r.origin.x), round(NSMaxY(r)) - round(r.origin.y));
}
- (NSPoint) convertPointToBacking: (NSPoint) p { return p; }
- (NSPoint) convertPointFromBacking: (NSPoint) p { return p; }
- (NSSize) convertSizeToBacking: (NSSize) s { return s; }
- (NSSize) convertSizeFromBacking: (NSSize) s { return s; }
- (NSRect) convertRectToBacking: (NSRect) r { return r; }
- (NSRect) convertRectFromBacking: (NSRect) r { return r; }
- (NSPoint) convertPointToLayer: (NSPoint) p { return p; }
- (NSPoint) convertPointFromLayer: (NSPoint) p { return p; }
- (NSRect) convertRectToLayer: (NSRect) r { return r; }
- (NSRect) convertRectFromLayer: (NSRect) r { return r; }
- (NSRect) focusRingMaskBounds { return NSZeroRect; }
- (void) drawFocusRingMask {}
- (id) actionForLayer: (CALayer *) l forKey: (NSString *) k { return [NSNull null]; }
- (void) updateLayer {}
@end

@implementation NSControl (ClkModernViews)
- (NSUInteger) controlSize {
    id c = [self cell];
    return [c respondsToSelector: @selector(controlSize)] ? [c controlSize] : 0;
}
- (void) setControlSize: (NSUInteger) s {
    id c = [self cell];
    if ([c respondsToSelector: @selector(setControlSize:)]) [c setControlSize: s];
    [self setNeedsDisplay: YES];
}
- (BOOL) isHighlighted { return [[self cell] isHighlighted]; }
- (void) setHighlighted: (BOOL) f { [[self cell] setHighlighted: f]; [self setNeedsDisplay: YES]; }
- (NSInteger) sendActionOn: (NSInteger) mask { return [[self cell] sendActionOn: mask]; }
- (NSSize) sizeThatFits: (NSSize) s {
    if ([self cell] == nil) return [self frame].size;
    if (s.width <= 0) s.width = 1e7;
    if (s.height <= 0) s.height = 1e7;
    return [[self cell] cellSizeForBounds: NSMakeRect(0, 0, s.width, s.height)];
}
- (id) representedObject { return [[self cell] representedObject]; }
- (void) setRepresentedObject: (id) o { [[self cell] setRepresentedObject: o]; }
- (void) setNextState { [[self cell] setNextState]; }
@end

@implementation NSSlider (ClkModernViews)
- (void) setVertical: (BOOL) v { objc_setAssociatedObject(self, @selector(setVertical:), @(v), OBJC_ASSOCIATION_RETAIN); }
- (NSUInteger) sliderType {
    id c = [self cell];
    return [c respondsToSelector: @selector(sliderType)] ? [c sliderType] : 0;
}
- (void) setSliderType: (NSUInteger) t {
    id c = [self cell];
    if ([c respondsToSelector: @selector(setSliderType:)]) [c setSliderType: t];
}
ASSOC_OBJ(trackFillColor, setTrackFillColor)
@end

@implementation NSSplitView (ClkModernViews)
- (NSInteger) orientation { return [self isVertical]; }
@end

@implementation NSTableView (ClkModernViews)
- (void) scrollToBeginningOfDocument: (id) s { if ([self numberOfRows]) [self scrollRowToVisible: 0]; }
- (void) scrollToEndOfDocument: (id) s { if ([self numberOfRows]) [self scrollRowToVisible: [self numberOfRows] - 1]; }
ASSOC_NUM(BOOL, allowsTypeSelect, setAllowsTypeSelect, YES, boolValue)
@end

@implementation NSScreen (ClkModernViews)
+ (BOOL) screensHaveSeparateSpaces { return YES; }
- (NSString *) localizedName { return @"Display"; }
@end

@implementation NSIndexSet (ClkRange)
- (NSRange) rangeAtIndex: (NSUInteger) n {
    __block NSUInteger i = 0;
    __block NSRange r = NSMakeRange(NSNotFound, 0);
    [self enumerateRangesUsingBlock: ^(NSRange x, BOOL *stop) { if (i++ == n) { r = x; *stop = YES; } }];
    return r;
}
@end

@implementation NSColor (ClkModernNames)
+ (NSColor *) selectedHeaderTextColor { return [self labelColor]; }
+ (NSUInteger) currentControlTint { return 1; }
@end

@implementation NSVisualEffectView (ClkState)
ASSOC_NUM(NSInteger, material, setMaterial, 0, integerValue)
ASSOC_NUM(NSInteger, blendingMode, setBlendingMode, 0, integerValue)
ASSOC_NUM(NSInteger, state, setState, 0, integerValue)
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c])) {
        if ([c containsValueForKey: @"NSVisualEffectViewMaterial"]) [self setMaterial: [c decodeIntegerForKey: @"NSVisualEffectViewMaterial"]];
        if ([c containsValueForKey: @"NSVisualEffectViewBlendingMode"]) [self setBlendingMode: [c decodeIntegerForKey: @"NSVisualEffectViewBlendingMode"]];
        if ([c containsValueForKey: @"NSVisualEffectViewState"]) [self setState: [c decodeIntegerForKey: @"NSVisualEffectViewState"]];
    }
    return self;
}
/* Flächenfarbe je Material (0-24), am Mac abgelesen (macOS 27, aktives Fenster); auf Blättern hebt sich 21 heller ab */
- (void) drawRect: (NSRect) dirty {
    static const unsigned night[25] = {0x282a28, 0x616161, 0x292929, 0x282a28, 0x2d2d2d, 0x282a28, 0x282a28, 0x282a28, 0x787878, 0x1e1e1e, 0x1f221f, 0x1f211f, 0x1f221f,
                                       0x282928, 0x111111, 0x282a28, 0x282a28, 0x282a28, 0x1f221f, 0x282a28, 0x282928, 0x282a28, 0x161916, 0x282a28, 0x282a28};
    static const unsigned day[25] = {0xe6e7e6, 0xf0f0f0, 0x9a9a9a, 0xe6e7e6, 0xf4f4f4, 0xe6e7e6, 0xe6e7e6, 0xe6e7e6, 0xd7d7d7, 0x4b4b4b, 0xffffff, 0xffffff, 0xffffff,
                                     0xe6e7e6, 0xfdfdfd, 0xe6e7e6, 0xe6e7e6, 0xe6e7e6, 0xffffff, 0xe6e7e6, 0xe6e7e6, 0xe6e7e6, 0xecedeb, 0xe6e7e6, 0xe6e7e6};
    NSInteger m = [self material];
    if (m < 0 || m > 24) m = 0;
    BOOL dark = [[[self effectiveAppearance] name] rangeOfString: @"Dark"].length > 0;
    unsigned c = dark ? night[m] : day[m];
    if (m == 21 && [[self window] isSheet]) c = dark ? 0x464846 : 0xf6f7f6;
    [[NSColor colorWithCalibratedRed: (c >> 16) / 255. green: (c >> 8 & 255) / 255. blue: (c & 255) / 255. alpha: 1] setFill];
    NSRectFill(NSIntersectionRect(dirty, [self bounds]));
}
@end

@implementation NSToolbarItem (ClkState)
ASSOC_OBJ(title, setTitle)
ASSOC_NUM(BOOL, isBordered, setBordered, NO, boolValue)
ASSOC_NUM(BOOL, isHidden, setHidden, NO, boolValue)
@end

@implementation NSMenuItem (ClkState)
ASSOC_OBJ(toolTip, setToolTip)
ASSOC_OBJ(view, setView)
@end
@implementation NSMenu (ClkState)
- (void) setItemArray: (NSArray *) items {
    [self removeAllItems];
    for (NSMenuItem *i in items) [self addItem: i];
}
- (NSMenuItem *) highlightedItem { return nil; }
ASSOC_NUM(CGFloat, minimumWidth, setMinimumWidth, 0, doubleValue)
@end

#pragma mark Dokumente

@interface NSDocumentController (ClkOpen)
- (id) openDocumentWithContentsOfURL: (NSURL *) u display: (BOOL) d error: (NSError **) e;
- (id) documentForURL: (NSURL *) u;
@end
@implementation NSDocumentController (ClkModernDocs)
- (void) openDocumentWithContentsOfURL: (NSURL *) url display: (BOOL) display completionHandler: (void (^)(NSDocument *, BOOL, NSError *)) done {
    NSError *e = nil;
    BOOL already = [self documentForURL: url] != nil;
    NSDocument *d = [self openDocumentWithContentsOfURL: url display: display error: &e];
    if (done) done(d, already && d, d ? nil : e);
}
@end

#pragma mark Ebenen

@interface CALayer (ClkGeometry)
- (BOOL) isHidden;
- (BOOL) isGeometryFlipped;
- (CATransform3D) transform;
@end
@implementation CALayer (ClkModern)
- (void) clkInsert: (CALayer *) l at: (NSUInteger) i {
    [[l retain] autorelease];
    if ([l superlayer]) [l removeFromSuperlayer];
    NSMutableArray *a = [[[self sublayers] mutableCopy] autorelease] ?: [NSMutableArray array];
    [a insertObject: l atIndex: MIN(i, [a count])];
    [self setSublayers: a];
}
- (void) insertSublayer: (CALayer *) l below: (CALayer *) o {
    if ([l superlayer]) [l removeFromSuperlayer];
    NSUInteger i = o ? [[self sublayers] indexOfObjectIdenticalTo: o] : 0;
    [self clkInsert: l at: i == NSNotFound ? 0 : i];
}
- (void) insertSublayer: (CALayer *) l above: (CALayer *) o {
    if ([l superlayer]) [l removeFromSuperlayer];
    NSUInteger i = o ? [[self sublayers] indexOfObjectIdenticalTo: o] : NSNotFound;
    [self clkInsert: l at: i == NSNotFound ? [[self sublayers] count] : i + 1];
}
/* Punkt der eigenen Koordinaten in die der übergeordneten Ebene und zurück; Drehungen über die affine Abbildung */
- (CGAffineTransform) clkToSuper {
    CGRect b = [self bounds];
    CGPoint a = [self anchorPoint], p = [self position];
    CGAffineTransform t = CGAffineTransformMakeTranslation(-(b.origin.x + a.x * b.size.width), -(b.origin.y + a.y * b.size.height));
    CATransform3D m = [self transform];
    t = CGAffineTransformConcat(t, CGAffineTransformMake(m.m11, m.m12, m.m21, m.m22, m.m41, m.m42));
    return CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(p.x, p.y));
}
- (CGAffineTransform) clkToRoot {
    CGAffineTransform t = CGAffineTransformIdentity;
    for (CALayer *l = self; [l superlayer]; l = [l superlayer]) t = CGAffineTransformConcat(t, [l clkToSuper]);
    return t;
}
- (CGPoint) convertPoint: (CGPoint) p toLayer: (CALayer *) l {
    CGAffineTransform t = [self clkToRoot];
    if (l) t = CGAffineTransformConcat(t, CGAffineTransformInvert([l clkToRoot]));
    return CGPointApplyAffineTransform(p, t);
}
- (CGPoint) convertPoint: (CGPoint) p fromLayer: (CALayer *) l {
    CGAffineTransform t = CGAffineTransformInvert([self clkToRoot]);
    if (l) t = CGAffineTransformConcat([l clkToRoot], t);
    return CGPointApplyAffineTransform(p, t);
}
static CGRect span(CGPoint a, CGPoint b) { return CGRectMake(MIN(a.x, b.x), MIN(a.y, b.y), fabs(a.x - b.x), fabs(a.y - b.y)); }
- (CGRect) convertRect: (CGRect) r toLayer: (CALayer *) l { return span([self convertPoint: r.origin toLayer: l], [self convertPoint: CGPointMake(NSMaxX(r), NSMaxY(r)) toLayer: l]); }
- (CGRect) convertRect: (CGRect) r fromLayer: (CALayer *) l { return span([self convertPoint: r.origin fromLayer: l], [self convertPoint: CGPointMake(NSMaxX(r), NSMaxY(r)) fromLayer: l]); }
- (CFTimeInterval) convertTime: (CFTimeInterval) t fromLayer: (CALayer *) l { return t; }
- (CFTimeInterval) convertTime: (CFTimeInterval) t toLayer: (CALayer *) l { return t; }
- (BOOL) containsPoint: (CGPoint) p { return CGRectContainsPoint([self bounds], p); }
- (CALayer *) hitTest: (CGPoint) p {   /* p in den Koordinaten der übergeordneten Ebene */
    if ([self isHidden] || [self opacity] <= 0) return nil;
    CGPoint own = CGPointApplyAffineTransform(p, CGAffineTransformInvert([self clkToSuper]));
    for (CALayer *l in [[self sublayers] reverseObjectEnumerator]) {
        CALayer *h = [l hitTest: own];
        if (h) return h;
    }
    return [self containsPoint: own] ? self : nil;
}
- (id) presentationLayer { return self; }
- (id) modelLayer { return self; }
- (CGSize) preferredFrameSize { return [self bounds].size; }
- (CGRect) visibleRect { return [self bounds]; }
- (BOOL) needsLayout { return [objc_getAssociatedObject(self, @selector(needsLayout)) boolValue]; }
- (void) setNeedsLayout { objc_setAssociatedObject(self, @selector(needsLayout), @YES, OBJC_ASSOCIATION_RETAIN); }
- (void) layoutSublayers {
    id d = [self delegate];
    if ([d respondsToSelector: @selector(layoutSublayersOfLayer:)]) [d layoutSublayersOfLayer: self];
}
- (void) layoutIfNeeded {
    if ([self needsLayout]) {
        objc_setAssociatedObject(self, @selector(needsLayout), nil, OBJC_ASSOCIATION_RETAIN);
        [self layoutSublayers];
    }
    for (CALayer *l in [self sublayers]) [l layoutIfNeeded];
}
+ (BOOL) needsDisplayForKey: (NSString *) k { return NO; }
+ (id) defaultActionForKey: (NSString *) k { return nil; }
ASSOC_NUM(float, speed, setSpeed, 1, floatValue)
ASSOC_NUM(CFTimeInterval, timeOffset, setTimeOffset, 0, doubleValue)
ASSOC_NUM(CFTimeInterval, beginTime, setBeginTime, 0, doubleValue)
ASSOC_NUM(CFTimeInterval, duration, setDuration, 0, doubleValue)
@end

/* ---- Segmentleisten aus Beschriftungen oder Bildern (macOS 10.12) ---- */
@interface NSSegmentedControl (ClkMakers)
- (void) setTrackingMode: (NSUInteger) m;
@end
@implementation NSSegmentedControl (ClkCompat)
static id seg_make(Class k, NSUInteger n, NSUInteger mode, id target, SEL action) {
    NSSegmentedControl *s = [[[k alloc] initWithFrame: NSMakeRect(0, 0, 100, 24)] autorelease];
    [s setSegmentCount: n];
    id c = [s cell];
    if ([c respondsToSelector: @selector(setTrackingMode:)]) ((void (*)(id, SEL, NSUInteger)) objc_msgSend)(c, @selector(setTrackingMode:), mode);
    [s setTarget: target];
    [s setAction: action];
    return s;
}
+ (id) segmentedControlWithLabels: (NSArray *) l trackingMode: (NSUInteger) m target: (id) t action: (SEL) a {
    NSSegmentedControl *s = seg_make(self, [l count], m, t, a);
    NSUInteger i = 0;
    for (NSString *x in l) [s setLabel: x forSegment: i++];
    [s sizeToFit];
    return s;
}
+ (id) segmentedControlWithImages: (NSArray *) l trackingMode: (NSUInteger) m target: (id) t action: (SEL) a {
    NSSegmentedControl *s = seg_make(self, [l count], m, t, a);
    NSUInteger i = 0;
    for (NSImage *x in l) [s setImage: x forSegment: i++];
    [s sizeToFit];
    return s;
}
@end

/* Umbrechende Textzellen: Höhe für die angebotene Breite, auch wenn ein Wort allein zu breit ist (Test tbs) */
@implementation NSTextFieldCell (ClkCellBounds)
- (NSSize) cellSizeForBounds: (NSRect) r {
    NSSize one = [self cellSize];
    NSAttributedString *t = [self attributedStringValue];
    if (![self wraps] || [self lineBreakMode] > NSLineBreakByCharWrapping || [t length] == 0 || one.width <= r.size.width)
        return NSMakeSize(MIN(one.width, r.size.width), MIN(one.height, r.size.height));
    NSSize text = [t size];
    CGFloat dx = MAX(one.width - ceil(text.width), 4), dy = one.height - ceil(text.height);
    NSRect b = [t boundingRectWithSize: NSMakeSize(MAX(r.size.width - dx, 1), 1e6) options: 1 /* NSStringDrawingUsesLineFragmentOrigin */];
    return NSMakeSize(MIN(ceil(b.size.width) + dx, r.size.width), MIN(ceil(b.size.height) + dy, r.size.height));
}
@end
