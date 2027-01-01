/* Öffentliche AppKit- und QuartzCore-Schnittstelle, die Cocotron nur als leere Klasse oder gar nicht hatte (gefunden mit dem Abgleich gegen das
 * SDK, Verhalten am Mac gemessen: compat-Test rsa). NSTreeNode, NSBezierPath <-> CGPath, Bildpunkt-Umrechnung am Fenster, CAKeyframeAnimation,
 * CASpringAnimation, Rollbalken-Eigenschaften, benannte Gruppen in Suchtreffern. */
#import <AppKit/AppKit.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAAnimation.h>
#import <QuartzCore/CASpringAnimation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <float.h>
#include <math.h>

#define OBJ(G, S) static char k_##G; -(id) G { return objc_getAssociatedObject(self, &k_##G); } \
    -(void) S: (id) v { objc_setAssociatedObject(self, &k_##G, v, OBJC_ASSOCIATION_RETAIN); }
#define COPY(G, S) static char k_##G; -(id) G { return objc_getAssociatedObject(self, &k_##G); } \
    -(void) S: (id) v { objc_setAssociatedObject(self, &k_##G, v, OBJC_ASSOCIATION_COPY); }
#define NUM(T, G, S, DEF, get) static char k_##G; -(T) G { id v = objc_getAssociatedObject(self, &k_##G); return v ? (T) [v get] : (T) (DEF); } \
    -(void) S: (T) v { objc_setAssociatedObject(self, &k_##G, @(v), OBJC_ASSOCIATION_RETAIN); }

#pragma mark NSTreeNode

@interface NSTreeNode (ClkTree)
- (id) representedObject;
- (NSTreeNode *) parentNode;
- (NSArray *) childNodes;
- (NSMutableArray *) mutableChildNodes;
@end
static char k_obj, k_kids, k_up;
static NSMutableArray *kids(id n) {
    NSMutableArray *a = objc_getAssociatedObject(n, &k_kids);
    if (a == nil) { a = [NSMutableArray array]; objc_setAssociatedObject(n, &k_kids, a, OBJC_ASSOCIATION_RETAIN); }
    return a;
}
static void set_up(id n, id up) { objc_setAssociatedObject(n, &k_up, up, OBJC_ASSOCIATION_ASSIGN); }
@implementation NSTreeNode (ClkTree)
+ (id) treeNodeWithRepresentedObject: (id) o { return [[[self alloc] initWithRepresentedObject: o] autorelease]; }
- (id) initWithRepresentedObject: (id) o {
    if ((self = [super init])) objc_setAssociatedObject(self, &k_obj, o, OBJC_ASSOCIATION_RETAIN);
    return self;
}
- (id) representedObject { return objc_getAssociatedObject(self, &k_obj); }
- (NSTreeNode *) parentNode { return objc_getAssociatedObject(self, &k_up); }
- (BOOL) isLeaf { return [kids(self) count] == 0; }
- (NSArray *) childNodes { return [[kids(self) copy] autorelease]; }
/* Änderungen laufen über KVC und damit über die beiden Methoden darunter: ein Knoten hat immer nur einen Elternknoten */
- (NSMutableArray *) mutableChildNodes { return [self mutableArrayValueForKey: @"childNodes"]; }
- (void) insertObject: (NSTreeNode *) n inChildNodesAtIndex: (NSUInteger) i {
    [[n retain] autorelease];
    NSTreeNode *old = [n parentNode];
    if (old) {
        NSUInteger at = [kids(old) indexOfObjectIdenticalTo: n];
        if (at != NSNotFound) { [[old mutableChildNodes] removeObjectAtIndex: at]; if (old == self && at < i) i--; }
    }
    [kids(self) insertObject: n atIndex: i];
    set_up(n, self);
}
- (void) removeObjectFromChildNodesAtIndex: (NSUInteger) i {
    set_up([kids(self) objectAtIndex: i], nil);
    [kids(self) removeObjectAtIndex: i];
}
- (NSUInteger) countOfChildNodes { return [kids(self) count]; }
- (id) objectInChildNodesAtIndex: (NSUInteger) i { return [kids(self) objectAtIndex: i]; }
- (NSIndexPath *) indexPath {
    NSTreeNode *up = [self parentNode];
    if (up == nil) return [[[NSIndexPath alloc] init] autorelease];
    return [[up indexPath] indexPathByAddingIndex: [kids(up) indexOfObjectIdenticalTo: self]];
}
- (NSTreeNode *) descendantNodeAtIndexPath: (NSIndexPath *) p {
    NSTreeNode *n = self;
    for (NSUInteger i = 0; n && i < [p length]; i++) {
        NSUInteger k = [p indexAtPosition: i];
        n = k < [kids(n) count] ? [kids(n) objectAtIndex: k] : nil;
    }
    return n;
}
- (void) sortWithSortDescriptors: (NSArray *) d recursively: (BOOL) deep {
    NSArray *s = [kids(self) sortedArrayUsingComparator: ^NSComparisonResult(id a, id b) {
        for (NSSortDescriptor *x in d) {
            NSComparisonResult r = [x compareObject: [a representedObject] toObject: [b representedObject]];
            if (r) return r;
        }
        return NSOrderedSame;
    }];
    if (![s isEqualToArray: kids(self)]) {
        [self willChangeValueForKey: @"childNodes"];
        [kids(self) setArray: s];
        [self didChangeValueForKey: @"childNodes"];
    }
    if (deep) for (NSTreeNode *n in s) [n sortWithSortDescriptors: d recursively: YES];
}
@end

#pragma mark NSBezierPath <-> CGPath

static void append(void *info, const CGPathElement *e) {
    NSBezierPath *b = info;
    const CGPoint *p = e->points;
    switch (e->type) {
    case kCGPathElementMoveToPoint: [b moveToPoint: p[0]]; break;
    case kCGPathElementAddLineToPoint: [b lineToPoint: p[0]]; break;
    case kCGPathElementAddQuadCurveToPoint: ((void (*)(id, SEL, NSPoint, NSPoint)) objc_msgSend)(b, @selector(curveToPoint:controlPoint:), p[1], p[0]); break;
    case kCGPathElementAddCurveToPoint: [b curveToPoint: p[2] controlPoint1: p[0] controlPoint2: p[1]]; break;
    case kCGPathElementCloseSubpath: [b closePath]; break;
    }
}
@implementation NSBezierPath (ClkCGPath)
/* Eine quadratische Kurve wird als kubische gespeichert (Typ 2), Apple führt sie als eigenen Typ 4 */
- (void) curveToPoint: (NSPoint) e controlPoint: (NSPoint) c {
    NSPoint s = [self currentPoint];
    [self curveToPoint: e controlPoint1: NSMakePoint(s.x + 2 * (c.x - s.x) / 3, s.y + 2 * (c.y - s.y) / 3)
         controlPoint2: NSMakePoint(e.x + 2 * (c.x - e.x) / 3, e.y + 2 * (c.y - e.y) / 3)];
}
- (CGPathRef) CGPath {
    CGMutablePathRef p = CGPathCreateMutable();
    NSPoint q[3], start = NSZeroPoint;
    for (NSInteger i = 0, n = [self elementCount]; i < n; i++)
        switch ([self elementAtIndex: i associatedPoints: q]) {
        case NSMoveToBezierPathElement: CGPathMoveToPoint(p, NULL, q[0].x, q[0].y); start = q[0]; break;
        case NSLineToBezierPathElement: CGPathAddLineToPoint(p, NULL, q[0].x, q[0].y); break;
        case NSCurveToBezierPathElement: CGPathAddCurveToPoint(p, NULL, q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y); break;
        case NSClosePathBezierPathElement: CGPathCloseSubpath(p); break;
        }
    return (CGPathRef) [(id) p autorelease];
}
- (void) setCGPath: (CGPathRef) p {
    CGPathRef keep = p ? CGPathCreateCopy(p) : NULL;
    [self removeAllPoints];
    if (keep) { CGPathApply(keep, self, append); CGPathRelease(keep); }
}
+ (NSBezierPath *) bezierPathWithCGPath: (CGPathRef) p {
    NSBezierPath *b = [self bezierPath];
    if (p) CGPathApply(p, b, append);
    return b;
}
@end

#pragma mark NSWindow, NSScreen: Bildpunkte

/* Eine Kante auf ganze Bildpunkte: 1 nach innen, 2 nach außen, 4 zum nächsten (NSAlignmentOptions, je 8 Bit versetzt für innen, außen, nächster) */
static CGFloat edge(CGFloat v, CGFloat s, unsigned long long o, unsigned bit, BOOL upper) {
    v *= s;
    CGFloat t = fabs(v - round(v)) < 1e-9 ? round(v) : v;
    if (o & (1ULL << (16 + bit))) t = (o >> 63) && (bit == 1 || bit == 3) ? ceil(t - 0.5) : floor(t + 0.5);   /* NSAlignRectFlipped */
    else if (o & (1ULL << (8 + bit))) t = upper ? ceil(t) : floor(t);
    else if (o & (1ULL << bit)) t = upper ? floor(t) : ceil(t);
    return t / s;
}
static NSRect aligned(NSRect r, CGFloat s, unsigned long long o) {
    if ((o & 0x3f3f3fULL) == 0) [NSException raise: NSInvalidArgumentException format: @"backingAlignedRect:options: needs alignment options"];
    if (s <= 0) s = 1;
    CGFloat x0 = edge(NSMinX(r), s, o, 0, NO), x1 = edge(NSMaxX(r), s, o, 2, YES), y0 = edge(NSMinY(r), s, o, 1, NO), y1 = edge(NSMaxY(r), s, o, 3, YES);
    /* Breite und Höhe für sich gerundet statt über die Gegenkante */
    if ((o & 0x101010ULL) && !(o & 0x040404ULL)) x1 = x0 + edge(r.size.width, s, o, 4, YES);
    else if ((o & 0x101010ULL) && !(o & 0x010101ULL)) x0 = x1 - edge(r.size.width, s, o, 4, YES);
    if ((o & 0x202020ULL) && !(o & 0x080808ULL)) y1 = y0 + edge(r.size.height, s, o, 5, YES);
    else if ((o & 0x202020ULL) && !(o & 0x020202ULL)) y0 = y1 - edge(r.size.height, s, o, 5, YES);
    return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}
#define BACKING \
    - (NSRect) convertRectToBacking: (NSRect) r { CGFloat s = [self backingScaleFactor]; return NSMakeRect(r.origin.x * s, r.origin.y * s, r.size.width * s, r.size.height * s); } \
    - (NSRect) convertRectFromBacking: (NSRect) r { CGFloat s = 1 / [self backingScaleFactor]; return NSMakeRect(r.origin.x * s, r.origin.y * s, r.size.width * s, r.size.height * s); } \
    - (NSRect) backingAlignedRect: (NSRect) r options: (NSUInteger) o { return aligned(r, [self backingScaleFactor], o); }
@interface NSWindow (ClkScale)
- (CGFloat) backingScaleFactor;
@end
@interface NSScreen (ClkScale)
- (CGFloat) backingScaleFactor;
@end
@implementation NSScreen (ClkBacking)
BACKING
@end
@implementation NSWindow (ClkBacking)
BACKING
- (NSPoint) convertPointToBacking: (NSPoint) p { CGFloat s = [self backingScaleFactor]; return NSMakePoint(p.x * s, p.y * s); }
- (NSPoint) convertPointFromBacking: (NSPoint) p { CGFloat s = [self backingScaleFactor]; return NSMakePoint(p.x / s, p.y / s); }
/* nur gemerkt: Einblend-Art und Wiederherstellung beim nächsten Start gibt es nicht */
NUM(NSInteger, animationBehavior, setAnimationBehavior, 0, integerValue)
NUM(BOOL, isRestorable, setRestorable, YES, boolValue)
static char k_subtitle;
- (NSString *) subtitle { return objc_getAssociatedObject(self, &k_subtitle) ?: @""; }
- (void) setSubtitle: (NSString *) s { objc_setAssociatedObject(self, &k_subtitle, s, OBJC_ASSOCIATION_COPY); }
@end

#pragma mark CASpringAnimation (Eigenschaften: caanim.m)

@interface CASpringAnimation (ClkSpring)
- (CGFloat) mass;
- (CGFloat) stiffness;
- (CGFloat) damping;
- (CGFloat) initialVelocity;
- (void) setMass: (CGFloat) v;
- (void) setStiffness: (CGFloat) v;
- (void) setDamping: (CGFloat) v;
- (CFTimeInterval) settlingDuration;
@end
@implementation CASpringAnimation (ClkSpring)
- (id) initWithPerceptualDuration: (CFTimeInterval) d bounce: (CGFloat) b {
    if ((self = [self init])) {
        CGFloat w = 2 * M_PI / d;
        [self setMass: 1];
        [self setStiffness: w * w];
        [self setDamping: b >= 0 ? (1 - b) * 2 * w : 2 * w / (1 + b)];
        [self setDuration: [self settlingDuration]];
    }
    return self;
}
- (CFTimeInterval) perceptualDuration { return 2 * M_PI / sqrt([self stiffness] / [self mass]); }
- (CGFloat) bounce {
    CGFloat z = [self damping] / (2 * sqrt([self stiffness] * [self mass]));
    return z <= 1 ? 1 - z : 1 / z - 1;
}
/* Zeit, bis die Hüllkurve unter ein Tausendstel fällt; ab der kritischen Dämpfung sucht Apple in Zehntelsekunden */
- (CFTimeInterval) settlingDuration {
    CGFloat m = [self mass], w = sqrt([self stiffness] / m), z = [self damping] / (2 * m), v = [self initialVelocity];
    if (z <= 0) return FLT_MAX;
    if (z < w) return log(1000 * (1 + fabs((z - v) / sqrt(w * w - z * z)))) / z;
    for (int i = 1; i < 100000; i++) {
        CGFloat t = i / 10.0;
        if (fabs(1 + (w - v) * t) * exp(-w * t) < 0.001) return t;
    }
    return FLT_MAX;
}
@end

#pragma mark NSScroller, NSTextCheckingResult

@implementation NSScroller (ClkStyle)
+ (BOOL) isCompatibleWithOverlayScrollers { return self == [NSScroller class]; }
+ (CGFloat) scrollerWidthForControlSize: (NSUInteger) s scrollerStyle: (NSInteger) style { return s == 0 || s == 3 ? 17 : style == 0 ? 13 : 15; }
NUM(NSInteger, knobStyle, setKnobStyle, 0, integerValue)
- (void) setKnobProportion: (CGFloat) p { [self setFloatValue: [self floatValue] knobProportion: p]; }
@end

/* Benannte Gruppe: ihre Nummer steht im Muster (n-te öffnende Klammer, die fängt) */
static NSInteger group_number(NSString *pattern, NSString *name) {
    NSInteger n = 0;
    BOOL set = NO;
    for (NSUInteger i = 0, l = [pattern length]; i < l; i++) {
        unichar c = [pattern characterAtIndex: i];
        if (c == '\\') { i++; continue; }
        if (set) { if (c == ']') set = NO; continue; }
        if (c == '[') { set = YES; continue; }
        if (c != '(') continue;
        if (i + 1 >= l || [pattern characterAtIndex: i + 1] != '?') { n++; continue; }
        if (i + 3 >= l || [pattern characterAtIndex: i + 2] != '<') continue;
        unichar k = [pattern characterAtIndex: i + 3];
        if (k == '=' || k == '!') continue;
        n++;
        NSRange e = [pattern rangeOfString: @">" options: 0 range: NSMakeRange(i, l - i)];
        if (e.location != NSNotFound && [[pattern substringWithRange: NSMakeRange(i + 3, e.location - i - 3)] isEqualToString: name]) return n;
    }
    return NSNotFound;
}
@implementation NSTextCheckingResult (ClkNamed)
- (NSRange) rangeWithName: (NSString *) name {
    NSInteger n = [self regularExpression] ? group_number([[self regularExpression] pattern], name) : NSNotFound;
    return n != NSNotFound && (NSUInteger) n < [self numberOfRanges] ? [self rangeAtIndex: n] : NSMakeRange(NSNotFound, 0);
}
@end

#pragma mark acceptsFirstMouse:

/* Welche Bedienelemente den ersten Klick in ein nicht aktives Fenster annehmen (Test afm). NSView, NSControl, Textansichten, Bilder, Kästen,
 * Browser, Datumswähler, Tabellenköpfe und Lineale nehmen ihn nicht an; NSView meldet dafür schlicht NO. */
#define ERSTKLICK(K) @interface K (ClkErstKlick) @end @implementation K (ClkErstKlick) \
    - (BOOL) acceptsFirstMouse: (NSEvent *) e { return YES; } @end
ERSTKLICK(NSButton) ERSTKLICK(NSTextField) ERSTKLICK(NSSegmentedControl) ERSTKLICK(NSTableView) ERSTKLICK(NSScroller)
ERSTKLICK(NSStepper) ERSTKLICK(NSColorWell) ERSTKLICK(NSTabView) ERSTKLICK(NSMatrix) ERSTKLICK(NSSplitView) ERSTKLICK(NSPathControl)
ERSTKLICK(NSCollectionView)
