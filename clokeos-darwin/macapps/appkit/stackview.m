/* NSStackView auf dem Auto Layout aus autolayout.m; in Darlings AppKit ein Platzhalter. Jede Änderung (Einträge, Abstände, Ausrichtung, ausgeblendete
 * Einträge) baut die eigenen Bedingungen neu auf. Die Verteilungen EqualSpacing und EqualCentering sind als "mindestens spacing" angenähert,
 * Schwerkraftbereiche liegen ohne Lücke hintereinander. In Nibs stehen die Einträge in bis zu drei NSStackViewContainer. */
#import <AppKit/AppKit.h>
#import <AppKit/NSStackView.h>
#import <Foundation/NSLayoutConstraint.h>
#import <objc/runtime.h>

@interface NSObject (ClkStack)
- (void) setTranslatesAutoresizingMaskIntoConstraints: (BOOL) f;
- (void) setPriority: (float) p;
- (NSArray *) _clkViews;
@end

@interface NSLayoutConstraint (ClkFactory)   // ohne diese Deklaration gingen Faktor und Abstand als int in die falschen Register
+ (instancetype) constraintWithItem: (id) v1 attribute: (NSInteger) a1 relatedBy: (NSInteger) rel toItem: (id) v2
                          attribute: (NSInteger) a2 multiplier: (double) m constant: (double) c;
@end

@interface NSStackViewContainer : NSView {
    NSArray *_views;
}
@end
@implementation NSStackViewContainer
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c])) _views = [[c decodeObjectForKey: @"NSStackViewContainerNonDroppedViews"] copy];
    return self;
}
- (void) dealloc { [_views release]; [super dealloc]; }
- (NSArray *) _clkViews { return _views; }
@end

@implementation NSStackView {
    NSMutableArray *_arr[3];          // Anfang, Mitte, Ende; ohne Schwerkraft alles in 0
    NSMutableArray *_own;             // eigene Bedingungen
    NSInteger _orientation, _align, _distribution;
    CGFloat _space;
    NSEdgeInsets _insets;
    BOOL _detach, _busy;
    float _hug[2], _clip[2];
    NSMapTable *_custom, *_vis;       // Ansicht -> Abstand danach, Sichtbarkeitsrang
    id _delegate;
}
- (void) _clkSetup {
    for (int i = 0; i < 3; i++) _arr[i] = [NSMutableArray new];
    _own = [NSMutableArray new];
    _align = 10; _distribution = -1; _space = 8; _detach = YES;
    _hug[0] = _hug[1] = 250; _clip[0] = _clip[1] = 1000;
    _custom = [[NSMapTable weakToStrongObjectsMapTable] retain];
    _vis = [[NSMapTable weakToStrongObjectsMapTable] retain];
}
- (instancetype) initWithFrame: (NSRect) f {
    if ((self = [super initWithFrame: f])) [self _clkSetup];
    return self;
}
+ (instancetype) stackViewWithViews: (NSArray *) v {
    NSStackView *s = [[[self alloc] initWithFrame: NSZeroRect] autorelease];
    [s setTranslatesAutoresizingMaskIntoConstraints: NO];
    s->_distribution = 0;
    for (NSView *x in v) [s addArrangedSubview: x];
    return s;
}
- (instancetype) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c])) {
        [self _clkSetup];
        if ([c allowsKeyedCoding]) {
            _orientation = [c decodeIntegerForKey: @"NSStackViewOrientation"];
            _align = [c decodeIntegerForKey: @"NSStackViewAlignment"];
            _distribution = [c containsValueForKey: @"NSStackViewdistribution"] ? [c decodeIntegerForKey: @"NSStackViewdistribution"] : -1;
            _space = [c decodeDoubleForKey: @"NSStackViewSpacing"];
            _detach = [c decodeBoolForKey: @"NSStackViewDetachesHiddenViews"];
            _insets.top = [c decodeDoubleForKey: @"NSStackViewEdgeInsets.top"];
            _insets.left = [c decodeDoubleForKey: @"NSStackViewEdgeInsets.left"];
            _insets.bottom = [c decodeDoubleForKey: @"NSStackViewEdgeInsets.bottom"];
            _insets.right = [c decodeDoubleForKey: @"NSStackViewEdgeInsets.right"];
            _hug[0] = [c decodeDoubleForKey: @"NSStackViewHorizontalHugging"];
            _hug[1] = [c decodeDoubleForKey: @"NSStackViewVerticalHugging"];
            NSString *k[3] = {@"NSStackViewBeginningContainer", @"NSStackViewMiddleContainer", @"NSStackViewEndContainer"};
            for (int i = 0; i < 3; i++) {
                NSArray *v = [[c decodeObjectForKey: k[i]] _clkViews];
                if (v) [_arr[i] setArray: v];
            }
            for (NSView *v in [self arrangedSubviews]) if ([v superview] != self) [self addSubview: v];
        }
    }
    return self;
}
- (void) awakeFromNib { [super awakeFromNib]; [self _clkRebuild]; }
- (void) dealloc {
    for (int i = 0; i < 3; i++) [_arr[i] release];
    [_own release]; [_custom release]; [_vis release];
    [super dealloc];
}

/* k*attr(a) = attr(b) + c mit Rang p */
- (void) _clkAdd: (id) a at: (NSInteger) x rel: (NSInteger) r to: (id) b at: (NSInteger) y const: (CGFloat) c prio: (float) p {
    NSLayoutConstraint *n = [NSLayoutConstraint constraintWithItem: a attribute: x relatedBy: r toItem: b attribute: y multiplier: 1 constant: c];
    if (p < 1000) [n setPriority: p];
    [_own addObject: n];
}
- (void) _clkRebuild {
    if (_busy) return;
    _busy = YES;
    if ([_own count]) [self removeConstraints: _own];
    [_own removeAllObjects];
    BOOL v = _orientation == 1;
    NSInteger m0 = v ? 3 : 5, m1 = v ? 4 : 6, c0 = v ? 5 : 3, c1 = v ? 6 : 4;
    CGFloat i0 = v ? _insets.top : _insets.left, i1 = v ? _insets.bottom : _insets.right;
    CGFloat j0 = v ? _insets.left : _insets.top, j1 = v ? _insets.right : _insets.bottom;
    NSMutableArray *vis = [NSMutableArray array];
    for (NSView *x in [self arrangedSubviews]) if (!(_detach && [x isHidden])) [vis addObject: x];
    NSView *prev = nil;
    BOOL loose = _distribution > 2;
    for (NSView *x in vis) {
        if (!prev) [self _clkAdd: x at: m0 rel: 0 to: self at: m0 const: i0 prio: 1000];
        else {
            CGFloat g = [_custom objectForKey: prev] ? [[_custom objectForKey: prev] doubleValue] : _space;
            [self _clkAdd: x at: m0 rel: loose ? 1 : 0 to: prev at: m1 const: g prio: 1000];
            if (loose) [self _clkAdd: x at: m0 rel: 0 to: prev at: m1 const: g prio: 200];
            if (_distribution == 1) [self _clkAdd: x at: v ? 8 : 7 rel: 0 to: prev at: v ? 8 : 7 const: 0 prio: 1000];
        }
        /* quer: nie über den Rand, dann nach alignment; jede Ansicht so breit wie der Stapel mit dessen Hugging-Rang (am Mac geprüft: compat-Test stq) */
        BOOL fill = _align == (v ? 7 : 8);
        [self _clkAdd: x at: c0 rel: fill ? 0 : 1 to: self at: c0 const: j0 prio: 1000];
        [self _clkAdd: x at: c1 rel: fill ? 0 : -1 to: self at: c1 const: -j1 prio: 1000];
        if (!fill) {
            NSInteger a = _align;
            if (a == 1) a = 5;
            if (a == 2) a = 6;
            if (v ? (a != 5 && a != 6 && a != 9) : (a != 3 && a != 4 && a != 10)) a = v ? 5 : 10;   // Grundlinie: Mitte
            CGFloat k = a == c0 ? j0 : a == c1 ? -j1 : (j0 - j1) / 2;
            [self _clkAdd: x at: a rel: 0 to: self at: a const: k prio: 1000];
            [self _clkAdd: self at: v ? 7 : 8 rel: 0 to: x at: v ? 7 : 8 const: j0 + j1 prio: _hug[!v] == 250 ? 249 : _hug[!v]];
        }
        prev = x;
    }
    if (prev) {
        BOOL tight = _distribution >= 0;
        [self _clkAdd: prev at: m1 rel: tight ? 0 : -1 to: self at: m1 const: -i1 prio: 1000];
        if (!tight) [self _clkAdd: prev at: m1 rel: 0 to: self at: m1 const: -i1 prio: MIN(_hug[v], 249)];
    }
    if ([_own count]) [self addConstraints: _own];
    [self setNeedsLayout: YES];
    _busy = NO;
}

- (NSArray *) arrangedSubviews { return [[_arr[0] arrayByAddingObjectsFromArray: _arr[1]] arrayByAddingObjectsFromArray: _arr[2]]; }
- (NSArray *) views { return [self arrangedSubviews]; }
/* Grundlinien (am Mac gemessen, Test stb): nebeneinander die weiteste der Ansichten, übereinander die der ersten und der letzten */
- (CGFloat) _clkBaseline: (BOOL) last {
    CGFloat best = 0;
    NSArray *vs = [self arrangedSubviews];
    for (NSView *v in last ? [[vs reverseObjectEnumerator] allObjects] : vs) {
        if ([v isHidden]) continue;
        CGFloat b = last ? [v lastBaselineOffsetFromBottom] : [v firstBaselineOffsetFromTop];
        if (_orientation) return b;
        best = MAX(best, b);
    }
    return best;
}
- (CGFloat) firstBaselineOffsetFromTop { return [self _clkBaseline: NO]; }
- (CGFloat) lastBaselineOffsetFromBottom { return [self _clkBaseline: YES]; }
- (NSArray *) detachedViews {
    NSMutableArray *a = [NSMutableArray array];
    for (NSView *v in [self arrangedSubviews]) if (_detach && [v isHidden]) [a addObject: v];
    return a;
}
/* gravity: 1 oben/vorn, 2 Mitte, 3 unten/hinten */
static int slot(NSInteger g) { return g <= 1 ? 0 : g == 2 ? 1 : 2; }
- (void) insertView: (NSView *) v atIndex: (NSUInteger) i inGravity: (NSInteger) g {
    [v retain];
    for (int k = 0; k < 3; k++) [_arr[k] removeObjectIdenticalTo: v];
    NSMutableArray *a = _arr[slot(g)];
    [a insertObject: v atIndex: MIN(i, [a count])];
    [v setTranslatesAutoresizingMaskIntoConstraints: NO];
    if ([v superview] != self) [self addSubview: v];
    [v release];
    [self _clkRebuild];
}
- (void) addView: (NSView *) v inGravity: (NSInteger) g { [self insertView: v atIndex: NSUIntegerMax inGravity: g]; }
- (void) setViews: (NSArray *) vs inGravity: (NSInteger) g {
    for (NSView *v in [[_arr[slot(g)] copy] autorelease]) if (![vs containsObject: v]) [self removeView: v];
    for (NSView *v in vs) [self addView: v inGravity: g];
}
- (NSArray *) viewsInGravity: (NSInteger) g { return [[_arr[slot(g)] copy] autorelease]; }
- (void) removeView: (NSView *) v { [self removeArrangedSubview: v]; [v removeFromSuperview]; }
- (void) addArrangedSubview: (NSView *) v { [self insertArrangedSubview: v atIndex: [[self arrangedSubviews] count]]; }
- (void) insertArrangedSubview: (NSView *) v atIndex: (NSInteger) i {
    NSUInteger n = [_arr[0] count], m = [_arr[1] count];
    if (![_arr[1] count] && ![_arr[2] count]) [self insertView: v atIndex: i inGravity: 1];
    else if ((NSUInteger) i <= n) [self insertView: v atIndex: i inGravity: 1];
    else if ((NSUInteger) i <= n + m) [self insertView: v atIndex: i - n inGravity: 2];
    else [self insertView: v atIndex: i - n - m inGravity: 3];
}
- (void) removeArrangedSubview: (NSView *) v {
    for (int k = 0; k < 3; k++) [_arr[k] removeObjectIdenticalTo: v];
    [self _clkRebuild];
}
- (void) willRemoveSubview: (NSView *) v {
    [super willRemoveSubview: v];
    for (int k = 0; k < 3; k++)
        if ([_arr[k] indexOfObjectIdenticalTo: v] != NSNotFound) { [self removeArrangedSubview: v]; return; }
}
- (void) _clkHiddenChanged: (NSView *) v { if (_detach && [[self arrangedSubviews] indexOfObjectIdenticalTo: v] != NSNotFound) [self _clkRebuild]; }

#define PROP(T, name, Set, var) - (T) name { return var; } - (void) Set: (T) x { var = x; [self _clkRebuild]; }
PROP(NSInteger, orientation, setOrientation, _orientation)
PROP(NSInteger, alignment, setAlignment, _align)
PROP(NSInteger, distribution, setDistribution, _distribution)
PROP(CGFloat, spacing, setSpacing, _space)
PROP(NSEdgeInsets, edgeInsets, setEdgeInsets, _insets)
PROP(BOOL, detachesHiddenViews, setDetachesHiddenViews, _detach)
- (id) delegate { return _delegate; }
- (void) setDelegate: (id) d { _delegate = d; }
- (BOOL) hasEqualSpacing { return _distribution == 3; }
- (void) setHasEqualSpacing: (BOOL) f { [self setDistribution: f ? 3 : -1]; }
- (void) setCustomSpacing: (CGFloat) s afterView: (NSView *) v {
    if (s >= 1e30) [_custom removeObjectForKey: v]; else [_custom setObject: [NSNumber numberWithDouble: s] forKey: v];   // useDefaultSpacing = FLT_MAX
    [self _clkRebuild];
}
- (CGFloat) customSpacingAfterView: (NSView *) v { return [_custom objectForKey: v] ? [[_custom objectForKey: v] doubleValue] : 3.4028234663852886e38; }
- (float) visibilityPriorityForView: (NSView *) v { return [_vis objectForKey: v] ? [[_vis objectForKey: v] floatValue] : 1000; }
- (void) setVisibilityPriority: (float) p forView: (NSView *) v {
    [_vis setObject: [NSNumber numberWithFloat: p] forKey: v];
    if (p <= 0) [v setHidden: YES];   // NotVisible
}
- (float) huggingPriorityForOrientation: (NSInteger) o { return _hug[o == 1]; }
- (void) setHuggingPriority: (float) p forOrientation: (NSInteger) o { _hug[o == 1] = p; [self _clkRebuild]; }
- (float) clippingResistancePriorityForOrientation: (NSInteger) o { return _clip[o == 1]; }
- (void) setClippingResistancePriority: (float) p forOrientation: (NSInteger) o { _clip[o == 1] = p; }
@end

static IMP o_hidden;
static void v_hidden(NSView *self, SEL c, BOOL f) {
    BOOL was = [self isHidden];
    ((void (*)(id, SEL, BOOL)) o_hidden)(self, c, f);
    if (was != f && [[self superview] isKindOfClass: [NSStackView class]]) [(NSStackView *) [self superview] _clkHiddenChanged: self];
}
__attribute__((constructor)) static void clk_stack_init(void) {
    o_hidden = method_setImplementation(class_getInstanceMethod([NSView class], @selector(setHidden:)), (IMP) v_hidden);
}
