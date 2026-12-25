/* Kleinere Methoden, die Mac-Programme aufrufen und die Cocotrons AppKit nicht hatte. Gefunden über "[clokeos-lenient]"-Zeilen im Protokoll
 * (Logic Pro), Verhalten am Mac gemessen (compat-Test gap). Wo ClokeOS nichts Entsprechendes hat (Tabs, Gummiband, Touch Bar), wird der Wert nur
 * gemerkt, damit die Abfrage liefert, was gesetzt wurde. */
#import <AppKit/AppKit.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CATransaction.h>
#import <objc/message.h>
#import <objc/runtime.h>

#define OBJ(G, S) static char k_##G; -(id) G { return objc_getAssociatedObject(self, &k_##G); } \
    -(void) S: (id) v { objc_setAssociatedObject(self, &k_##G, v, OBJC_ASSOCIATION_RETAIN); }
#define INT(G, S, DEF) static char k_##G; -(NSInteger) G { id v = objc_getAssociatedObject(self, &k_##G); return v ? [v integerValue] : (DEF); } \
    -(void) S: (NSInteger) v { objc_setAssociatedObject(self, &k_##G, @(v), OBJC_ASSOCIATION_RETAIN); }
#define FLAG(G, S, DEF) static char k_##G; -(BOOL) G { id v = objc_getAssociatedObject(self, &k_##G); return v ? [v boolValue] : (DEF); } \
    -(void) S: (BOOL) v { objc_setAssociatedObject(self, &k_##G, @(v), OBJC_ASSOCIATION_RETAIN); }

#pragma mark CATransaction, CALayer

/* Der Fertig-Block eines Vorgangs läuft im nächsten Durchlauf der Hauptschleife: Ebenen springen bei uns gleich auf den Endwert */
static NSMutableArray *blocks(void) {
    NSMutableDictionary *t = [[NSThread currentThread] threadDictionary];
    NSMutableArray *a = [t objectForKey: @"ClkTransactionBlocks"];
    if (!a) { a = [NSMutableArray array]; [t setObject: a forKey: @"ClkTransactionBlocks"]; }
    return a;
}
static void later(void (^b)(void)) { if (b) CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, b), CFRunLoopWakeUp(CFRunLoopGetMain()); }
static IMP o_begin, o_commit;
static void t_begin(id self, SEL c) { [blocks() addObject: [NSNull null]]; ((void (*)(id, SEL)) o_begin)(self, c); }
static void t_commit(id self, SEL c) {
    ((void (*)(id, SEL)) o_commit)(self, c);
    NSMutableArray *a = blocks();
    id b = [[[a lastObject] retain] autorelease];
    if (b) [a removeLastObject];
    if (b && b != [NSNull null]) later(b);
}
@implementation CATransaction (ClkGaps)
+ (void) setCompletionBlock: (void (^)(void)) b {
    NSMutableArray *a = blocks();
    b = [[b copy] autorelease];
    if ([a count]) [a replaceObjectAtIndex: [a count] - 1 withObject: b ? (id) b : (id) [NSNull null]];
    else later(b);
}
+ (void (^)(void)) completionBlock { id b = [blocks() lastObject]; return b == [NSNull null] ? nil : b; }
@end
@implementation CALayer (ClkGaps)
- (BOOL) contentsAreFlipped {
    BOOL f = NO;
    for (CALayer *l = self; l; l = [l superlayer]) if (((BOOL (*)(id, SEL)) objc_msgSend)(l, sel_registerName("isGeometryFlipped"))) f = !f;
    return f;
}
@end

#pragma mark NSScrollView: schwebende Ansichten

/* addFloatingSubview:forAxis: Die Ansicht steht in den Koordinaten des Dokuments in einem Behälter über der Clip-Ansicht. Quer zur Achse läuft sie mit,
 * entlang der Achse bleibt sie stehen (1 waagerecht, 2 senkrecht). Der Behälter fängt keine Klicks. Er bekommt seine Größe erst beim tile der
 * Scroll-Ansicht, und zwar die, die AppKit der Clip-Ansicht gibt (nicht die, auf die eine Unterklasse sie danach verschiebt), und passt seine
 * Kinder nicht an (compat-Test flo). Auf dem Mac beginnt er innerhalb von contentInsets und zeigt auch, was darüber hinausragt (Logics Legende
 * links vom Mischpult); unsere Ansichten beschneiden immer, deshalb deckt er hier die ganze Fläche mit entsprechend verschobenem Ursprung ab. */
@interface ClkFloatingView : NSView { @public NSPoint start; NSInteger axis; __unsafe_unretained NSScrollView *scroll; }
@end
@implementation ClkFloatingView
- (BOOL) isFlipped { return [[scroll documentView] isFlipped]; }
- (BOOL) isOpaque { return NO; }
- (NSView *) hitTest: (NSPoint) p { NSView *v = [super hitTest: p]; return v == self ? nil : v; }
- (void) resizeSubviewsWithOldSize: (NSSize) s {}
- (void) place {
    NSRect b = [[scroll contentView] bounds];
    NSPoint o = NSMakePoint((axis & 1 ? 0 : b.origin.x) - start.x, (axis & 2 ? 0 : b.origin.y) - start.y);
    if (!NSEqualPoints(o, [self bounds].origin)) { [self setBoundsOrigin: o]; [self setNeedsDisplay: YES]; }
}
@end
static char k_float;
static void floats(NSScrollView *s) { for (ClkFloatingView *f in objc_getAssociatedObject(s, &k_float)) [f place]; }
static IMP o_reflect, o_tile;
static void s_reflect(NSScrollView *self, SEL c, NSClipView *v) { ((void (*)(id, SEL, id)) o_reflect)(self, c, v); floats(self); }
static void s_tile(NSScrollView *self, SEL c) {
    ((void (*)(id, SEL)) o_tile)(self, c);
    NSRect r = [[self contentView] frame];
    NSRect full = NSUnionRect(r, NSMakeRect(0, 0, NSMaxX(r), NSMaxY(r)));
    for (ClkFloatingView *f in objc_getAssociatedObject(self, &k_float)) {
        f->start = NSMakePoint(r.origin.x - full.origin.x, r.origin.y - full.origin.y);
        if (!NSEqualRects(full, [f frame])) [f setFrame: full];
    }
    floats(self);
}
@implementation NSScrollView (ClkGaps)
- (void) addFloatingSubview: (NSView *) v forAxis: (NSInteger) axis {
    NSMutableArray *a = objc_getAssociatedObject(self, &k_float);
    if (!a) { a = [NSMutableArray array]; objc_setAssociatedObject(self, &k_float, a, OBJC_ASSOCIATION_RETAIN); }
    ClkFloatingView *f = nil;
    for (ClkFloatingView *x in a) if (x->axis == axis) f = x;
    if (!f) {
        f = [[[ClkFloatingView alloc] initWithFrame: NSZeroRect] autorelease];
        f->axis = axis; f->scroll = self;
        [a addObject: f];
        [self addSubview: f positioned: NSWindowAbove relativeTo: [self contentView]];
    }
    [f addSubview: v];
    [f place];
}
INT(scrollerKnobStyle, setScrollerKnobStyle, 0) INT(horizontalScrollElasticity, setHorizontalScrollElasticity, 0)
INT(verticalScrollElasticity, setVerticalScrollElasticity, 0)
@end

#pragma mark Ansichten und Bedienelemente

@implementation NSView (ClkGaps)
- (void) viewDidChangeBackingProperties {}
FLAG(clipsToBounds, setClipsToBounds, NO) FLAG(canDrawSubviewsIntoLayer, setCanDrawSubviewsIntoLayer, NO)
- (void) _setDefaultKeyViewLoop {}
@end
@implementation NSControl (ClkGaps)
INT(userInterfaceLayoutDirection, setUserInterfaceLayoutDirection, 0)
@end
@implementation NSButton (ClkGaps)
FLAG(imageHugsTitle, setImageHugsTitle, NO) OBJ(symbolConfiguration, setSymbolConfiguration)
- (NSUInteger) imageScaling { return [[self cell] imageScaling]; }
- (void) setImageScaling: (NSUInteger) s { [[self cell] setImageScaling: s]; [self setNeedsDisplay: YES]; }
@end
@implementation NSSegmentedControl (ClkGaps)
INT(segmentDistribution, setSegmentDistribution, 0)
- (NSInteger) trackingMode { return ((NSInteger (*)(id, SEL)) objc_msgSend)([self cell], @selector(trackingMode)); }
- (void) setTrackingMode: (NSInteger) m { ((void (*)(id, SEL, NSInteger)) objc_msgSend)([self cell], @selector(setTrackingMode:), m); }
@end
@implementation NSTextView (ClkGaps)
FLAG(allowsImageEditing, setAllowsImageEditing, NO) FLAG(displaysLinkToolTips, setDisplaysLinkToolTips, YES)
- (void) changeDocumentBackgroundColor: (id) sender { [self setBackgroundColor: [sender color]]; }
@end
@implementation NSLayoutManager (ClkGaps)
INT(defaultAttachmentScaling, setDefaultAttachmentScaling, 0)
@end
@implementation NSGestureRecognizer (ClkGaps)
INT(allowedTouchTypes, setAllowedTouchTypes, 0)
@end

#pragma mark Fenster, Programm, Dokumente

@implementation NSWindow (ClkGaps)
INT(tabbingMode, setTabbingMode, 0) OBJ(tabbingIdentifier, setTabbingIdentifier)
@end
@implementation NSApplication (ClkGaps)
- (NSInteger) userInterfaceLayoutDirection { return 0; }
- (BOOL) validateMenuItem: (NSMenuItem *) i { return YES; }
- (void) enumerateWindowsWithOptions: (NSInteger) o usingBlock: (void (^)(NSWindow *, BOOL *)) b {
    BOOL stop = NO;
    NSArray *a = o & 1 ? [self orderedWindows] : [self windows];   // 1 = von vorn nach hinten
    for (NSWindow *w in [[a copy] autorelease]) { b(w, &stop); if (stop) break; }
}
@end
@implementation NSDocument (ClkGaps)
FLAG(isDraft, setDraft, NO)
@end
@implementation NSDocumentController (ClkGaps)
- (void) _installOpenRecentMenus {}
@end
@implementation NSHelpManager (ClkGaps)
- (BOOL) registerBooksInBundle: (NSBundle *) b { return NO; }
@end
@implementation NSSavePanel (ClkGaps)
OBJ(tagNames, setTagNames) FLAG(showsTagField, setShowsTagField, NO)
@end
@interface NSObject (ClkSubmenuView)
- (NSSize) sizeForMenuItems: (NSArray *) items;
- initWithFrame: (NSRect) f;
@end
@implementation NSMenu (ClkGaps)
OBJ(font, setFont)
- (NSSize) size {
    NSMutableArray *a = [NSMutableArray array];
    for (NSMenuItem *i in [self itemArray]) if (![i isHidden]) [a addObject: i];
    id v = [[[NSClassFromString(@"NSSubmenuView") alloc] initWithFrame: NSMakeRect(0, 0, 10, 10)] autorelease];
    return [v sizeForMenuItems: a];
}
@end

#pragma mark Bilder, Schriften

@implementation NSImage (ClkGaps)
OBJ(accessibilityDescription, setAccessibilityDescription)
- (id) layerContentsForContentsScale: (CGFloat) s { return self; }   // softlayers.m zeichnet NSImage als Ebeneninhalt
- (CGFloat) recommendedLayerContentsScale: (CGFloat) s { return s > 0 ? s : 1; }
+ (NSArray *) imageTypes {
    return [NSArray arrayWithObjects: @"public.png", @"public.jpeg", @"public.tiff", @"com.compuserve.gif", @"com.microsoft.bmp", @"com.adobe.pdf",
                                      @"com.apple.icns", @"com.microsoft.ico", nil];
}
+ (NSArray *) imageUnfilteredTypes { return [self imageTypes]; }
@end
@implementation NSImageRep (ClkGaps)
- (CGImageRef) CGImageForProposedRect: (NSRect *) r context: (NSGraphicsContext *) c hints: (NSDictionary *) h {
    if ([self respondsToSelector: @selector(CGImage)]) return ((CGImageRef (*)(id, SEL)) objc_msgSend)(self, @selector(CGImage));
    NSSize s = r ? r->size : [self size];
    NSImage *i = [[[NSImage alloc] initWithSize: s] autorelease];
    [i addRepresentation: self];
    return ((CGImageRef (*)(id, SEL, NSRect *, id, id)) objc_msgSend)(i, @selector(CGImageForProposedRect:context:hints:), r, c, h);
}
@end
NSString *const NSFontTextStyleLargeTitle = @"UICTFontTextStyleTitle0", *const NSFontTextStyleTitle1 = @"UICTFontTextStyleTitle1",
         *const NSFontTextStyleTitle2 = @"UICTFontTextStyleTitle2", *const NSFontTextStyleTitle3 = @"UICTFontTextStyleTitle3",
         *const NSFontTextStyleHeadline = @"UICTFontTextStyleHeadline", *const NSFontTextStyleSubheadline = @"UICTFontTextStyleSubhead",
         *const NSFontTextStyleBody = @"UICTFontTextStyleBody", *const NSFontTextStyleCallout = @"UICTFontTextStyleCallout",
         *const NSFontTextStyleFootnote = @"UICTFontTextStyleFootnote", *const NSFontTextStyleCaption1 = @"UICTFontTextStyleCaption1",
         *const NSFontTextStyleCaption2 = @"UICTFontTextStyleCaption2";
@implementation NSFontDescriptor (ClkGaps)
- (NSString *) postscriptName { return [self objectForKey: NSFontNameAttribute]; }
+ (NSFontDescriptor *) preferredFontDescriptorForTextStyle: (NSString *) s options: (NSDictionary *) o {
    return [((id (*)(id, SEL, id, id)) objc_msgSend)([NSFont class], @selector(preferredFontForTextStyle:options:), s, o) fontDescriptor];
}
@end

static IMP swap(Class k, const char *s, IMP n) {
    Method m = class_getInstanceMethod(k, sel_registerName(s));
    return m ? method_setImplementation(m, n) : NULL;
}
__attribute__((constructor)) static void clk_gaps_init(void) {
    Class t = object_getClass([CATransaction class]);
    o_begin = swap(t, "begin", (IMP) t_begin);
    o_commit = swap(t, "commit", (IMP) t_commit);
    o_reflect = swap([NSScrollView class], "reflectScrolledClipView:", (IMP) s_reflect);
    o_tile = swap([NSScrollView class], "tile", (IMP) s_tile);
}

/* --- Typnummern: auf dem Mac sind NSFont und NSFontDescriptor (nicht NSParagraphStyle) zugleich die CoreText-Objekte (typeids.m) */
extern CFTypeID CTFontGetTypeID(void), CTFontDescriptorGetTypeID(void);
@implementation NSFont (ClkTypeID)
- (CFTypeID) _cfTypeID { return CTFontGetTypeID(); }
@end
@implementation NSFontDescriptor (ClkTypeID)
- (CFTypeID) _cfTypeID { return CTFontDescriptorGetTypeID(); }
@end
