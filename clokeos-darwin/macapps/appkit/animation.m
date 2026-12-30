/* NSAnimation und NSViewAnimation. Darlings Fassungen sprangen auf das letzte Bild, liefen mit 10 Bildern/s, kannten weder Kurven noch Marken und
 * waren beim Aufruf von animationDidEnd: noch "am Laufen": startete der Delegat dort die nächste Animation, verpuffte sie (Logic Pros Inspector:
 * die Kachel "Region" blieb zugeklappt so hoch wie offen, und Klicks auf das Dreieck taten nichts mehr). Am Mac nachgemessen:
 *  - Kurven: Sinus; currentValue folgt der Kurve oder animation:valueForProgress:
 *  - bei animationDidEnd: ist isAnimating schon NO; stopAnimation meldet animationDidStop:, startAnimation im Lauf ist wirkungslos
 *  - fehlt Anfangs- oder Endrahmen, gilt der Rahmen beim Start; ruht die Animation, der augenblickliche
 *  - Marken vor didEnd, in aufsteigender Folge, erst die Mitteilung, dann der Delegat */
#import <AppKit/AppKit.h>
#import <AppKit/NSAnimation.h>
#import <AppKit/NSViewAnimation.h>
#include <math.h>
#include <objc/runtime.h>

NSString *const NSAnimationProgressMarkNotification = @"NSAnimationProgressMarkNotification";
NSString *const NSAnimationProgressMark = @"NSAnimationProgressMark";
NSString *NSAnimationTriggerOrderIn = @"NSAnimationTriggerOrderIn";
NSString *NSAnimationTriggerOrderOut = @"NSAnimationTriggerOrderOut";
static NSString *const kBlockingMode = @"NSAnimationRunLoopMode";

NSString *const NSViewAnimationTargetKey = @"NSViewAnimationTargetKey";
NSString *const NSViewAnimationStartFrameKey = @"NSViewAnimationStartFrameKey";
NSString *const NSViewAnimationEndFrameKey = @"NSViewAnimationEndFrameKey";
NSString *const NSViewAnimationEffectKey = @"NSViewAnimationEffectKey";
NSString *const NSViewAnimationFadeInEffect = @"NSViewAnimationFadeInEffect";
NSString *const NSViewAnimationFadeOutEffect = @"NSViewAnimationFadeOutEffect";

@interface NSAnimation (ClkIntern)
- (void) _clkWillStart;
- (void) _clkDidFinish;
- (BOOL) _clkMainOnly;
@end

/* startWhenAnimation:/stopWhenAnimation: hängen an der Marke der anderen Animation; die Verweise löst dealloc bzw. clear… */
@interface ClkAnimLink : NSObject { @public NSAnimation *other; float mark; BOOL start; NSAnimation *owner; }
@end
@implementation ClkAnimLink
@end
static char k_links;   /* an der beobachteten Animation: NSMutableArray<ClkAnimLink> */
static char k_mine;    /* an der abhängigen: ihre eigenen Verknüpfungen */

static NSMutableArray *links(NSAnimation *a, char *key, BOOL make) {
    NSMutableArray *l = objc_getAssociatedObject(a, key);
    if (!l && make) objc_setAssociatedObject(a, key, l = [NSMutableArray array], OBJC_ASSOCIATION_RETAIN);
    return l;
}
static void unlink_mine(NSAnimation *a, int which /* 1 Start, 2 Stopp, 3 beide */) {
    for (ClkAnimLink *l in [[links(a, &k_mine, NO) copy] autorelease]) {
        if (!(which & (l->start ? 1 : 2))) continue;
        if (l->other) [links(l->other, &k_links, NO) removeObjectIdenticalTo: l];
        [links(a, &k_mine, NO) removeObjectIdenticalTo: l];
    }
}

@implementation NSAnimation

- (id) initWithDuration: (NSTimeInterval) duration animationCurve: (NSAnimationCurve) curve {
    if ((self = [super init])) {
        _duration = duration;
        _curve = curve;
        _blockingMode = NSAnimationBlocking;
        _progressMarks = [NSMutableArray new];
    }
    return self;
}
- (id) init { return [self initWithDuration: 1 animationCurve: NSAnimationEaseInOut]; }

- (id) initWithCoder: (NSCoder *) c {
    if ((self = [self initWithDuration: [c decodeDoubleForKey: @"NSDuration"] animationCurve: [c decodeIntForKey: @"NSAnimationCurve"]])) {
        _blockingMode = [c decodeIntForKey: @"NSAnimationBlockingMode"];
        _frameRate = [c decodeFloatForKey: @"NSFrameRate"];
    }
    return self;
}
- (void) encodeWithCoder: (NSCoder *) c {
    [c encodeDouble: _duration forKey: @"NSDuration"];
    [c encodeInt: _curve forKey: @"NSAnimationCurve"];
    [c encodeInt: _blockingMode forKey: @"NSAnimationBlockingMode"];
    [c encodeFloat: _frameRate forKey: @"NSFrameRate"];
}

- (void) dealloc {
    [_timer invalidate];
    unlink_mine(self, 3);
    for (ClkAnimLink *l in links(self, &k_links, NO)) l->other = nil;
    [_progressMarks release];
    [_runLoopModes release];
    [super dealloc];
}

- (id) copyWithZone: (NSZone *) zone {
    NSAnimation *r = [[[self class] allocWithZone: zone] initWithDuration: _duration animationCurve: _curve];
    r->_blockingMode = _blockingMode;
    r->_frameRate = _frameRate;
    r->_delegate = _delegate;
    [r->_progressMarks setArray: _progressMarks];
    return r;
}

- (NSTimeInterval) duration { return _duration; }
- (void) setDuration: (NSTimeInterval) d {
    if (d < 0) [NSException raise: NSInvalidArgumentException format: @"NSAnimation: negative duration"];
    _duration = d;
}
- (NSAnimationCurve) animationCurve { return _curve; }
- (void) setAnimationCurve: (NSAnimationCurve) c { _curve = c; }
- (float) frameRate { return _frameRate; }
- (void) setFrameRate: (float) f {
    if (f < 0) [NSException raise: NSInvalidArgumentException format: @"NSAnimation: negative frame rate"];
    _frameRate = f;
}
- (NSAnimationBlockingMode) animationBlockingMode { return _blockingMode; }
- (void) setAnimationBlockingMode: (NSAnimationBlockingMode) m { _blockingMode = m; }
- (id) delegate { return _delegate; }
- (void) setDelegate: (id) d { _delegate = d; }
- (NSArray *) runLoopModesForAnimating { return nil; }   /* nil: Vorgabe, modal und Ereignisverfolgung */
- (BOOL) isAnimating { return _isAnimating; }

- (NSArray *) progressMarks { return [_progressMarks sortedArrayUsingSelector: @selector(compare:)]; }
- (void) setProgressMarks: (NSArray *) m {
    [_progressMarks removeAllObjects];
    for (NSNumber *n in m) [self addProgressMark: [n floatValue]];
}
- (void) addProgressMark: (NSAnimationProgress) m {
    NSNumber *n = [NSNumber numberWithFloat: m < 0 ? 0 : m > 1 ? 1 : m];
    if (![_progressMarks containsObject: n]) [_progressMarks addObject: n];
}
- (void) removeProgressMark: (NSAnimationProgress) m { [_progressMarks removeObject: [NSNumber numberWithFloat: m]]; }

- (NSAnimationProgress) currentProgress { return _currentProgress; }
- (void) setCurrentProgress: (NSAnimationProgress) p { _currentProgress = p < 0 ? 0 : p > 1 ? 1 : p; }
- (float) currentValue {
    float p = _currentProgress;
    if ([_delegate respondsToSelector: @selector(animation:valueForProgress:)]) return [_delegate animation: self valueForProgress: p];
    switch (_curve) {
    case NSAnimationEaseInOut: return (1 - cos(M_PI * p)) / 2;
    case NSAnimationEaseIn: return p >= 1 ? 1 : 1 - cos(M_PI_2 * p);
    case NSAnimationEaseOut: return sin(M_PI_2 * p);
    default: return p;
    }
}

- (void) clearStartAnimation { unlink_mine(self, 1); }
- (void) clearStopAnimation { unlink_mine(self, 2); }
- (void) _clkLink: (NSAnimation *) a at: (float) p start: (BOOL) start {
    unlink_mine(self, start ? 1 : 2);
    if (!a) return;
    ClkAnimLink *l = [[ClkAnimLink new] autorelease];
    l->other = a; l->mark = p; l->start = start; l->owner = self;
    [links(a, &k_links, YES) addObject: l];
    [links(self, &k_mine, YES) addObject: l];
}
- (void) startWhenAnimation: (NSAnimation *) a reachesProgress: (NSAnimationProgress) p { [self _clkLink: a at: p start: YES]; }
- (void) stopWhenAnimation: (NSAnimation *) a reachesProgress: (NSAnimationProgress) p { [self _clkLink: a at: p start: NO]; }

- (void) _clkWillStart {}
- (void) _clkDidFinish {}
- (BOOL) _clkMainOnly { return NO; }

- (void) _clkEnd: (BOOL) finished {
    if (!_isAnimating) return;
    _isAnimating = NO;
    [_timer invalidate];
    _timer = nil;
    [self _clkDidFinish];
    SEL s = finished ? @selector(animationDidEnd:) : @selector(animationDidStop:);
    if ([_delegate respondsToSelector: s]) [_delegate performSelector: s withObject: self];
    [self autorelease];   /* Gegenstück zu startAnimation */
}

- (void) _clkStep: (NSTimer *) t {
    if (!_isAnimating) return;
    [[self retain] autorelease];
    float old = _currentProgress;
    double el = [NSDate timeIntervalSinceReferenceDate] - _startTime;
    float p = _duration > 0 ? el / _duration : 1;
    [self setCurrentProgress: p < 0 ? 0 : p > 1 ? 1 : p];
    p = p > 1 ? 1 : p;
    for (NSNumber *n in [self progressMarks]) {
        float m = [n floatValue];
        if (!_isAnimating) return;
        if (!(m <= p && (m > old || (m == 0 && old == 0)))) continue;
        [[NSNotificationCenter defaultCenter] postNotificationName: NSAnimationProgressMarkNotification object: self
                                                          userInfo: [NSDictionary dictionaryWithObject: n forKey: NSAnimationProgressMark]];
        if ([_delegate respondsToSelector: @selector(animation:didReachProgressMark:)]) [_delegate animation: self didReachProgressMark: m];
    }
    for (ClkAnimLink *l in [[links(self, &k_links, NO) copy] autorelease])
        if (l->other && l->mark <= p && (l->mark > old || old == 0)) {
            if (l->start) [l->owner startAnimation];
            else [l->owner stopAnimation];
        }
    if (p >= 1) [self _clkEnd: YES];
}

- (void) _clkSchedule: (NSArray *) modes {
    /* 0 heißt "so schnell wie sinnvoll" */
    _timer = [NSTimer timerWithTimeInterval: 1.0 / (_frameRate > 0 ? MIN(_frameRate, 60) : 60) target: self selector: @selector(_clkStep:) userInfo: nil repeats: YES];
    for (NSString *m in modes) [[NSRunLoop currentRunLoop] addTimer: _timer forMode: m];
}
- (void) _clkRunBlocking {
    [self _clkSchedule: [NSArray arrayWithObject: kBlockingMode]];
    while (_isAnimating) [[NSRunLoop currentRunLoop] runMode: kBlockingMode beforeDate: [NSDate dateWithTimeIntervalSinceNow: 0.1]];
}
- (void) _clkThread { @autoreleasepool { [self _clkRunBlocking]; } }

- (void) startAnimation {
    if (_isAnimating) return;
    if ([_delegate respondsToSelector: @selector(animationShouldStart:)] && ![_delegate animationShouldStart: self]) return;
    [self retain];
    _isAnimating = YES;
    /* ein angehaltener Lauf geht dort weiter, ein fertiger beginnt von vorn */
    if (_currentProgress >= 1) _currentProgress = 0;
    _startTime = [NSDate timeIntervalSinceReferenceDate] - _currentProgress * _duration;
    [self _clkWillStart];
    if (_blockingMode == NSAnimationBlocking) [self _clkRunBlocking];
    else if (_blockingMode == NSAnimationNonblockingThreaded && ![self _clkMainOnly])
        [NSThread detachNewThreadSelector: @selector(_clkThread) toTarget: self withObject: nil];
    else {
        NSArray *m = [self runLoopModesForAnimating];
        [self _clkSchedule: m ? m : [NSArray arrayWithObjects: NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode, nil]];
    }
}
- (void) stopAnimation { [self _clkEnd: NO]; }
@end

static char k_start;   /* Rahmen der Ziele beim Start */

@implementation NSViewAnimation

- (id) initWithViewAnimations: (NSArray *) a {
    if ((self = [super initWithDuration: 0.5 animationCurve: NSAnimationEaseInOut])) {
        _animations = [a copy];
        [self setAnimationBlockingMode: NSAnimationNonblocking];
    }
    return self;
}
- (void) dealloc {
    [_animations release];
    [super dealloc];
}
- (id) copyWithZone: (NSZone *) z {
    NSViewAnimation *r = [super copyWithZone: z];
    [r setViewAnimations: _animations];
    return r;
}
- (NSArray *) viewAnimations { return _animations; }
- (void) setViewAnimations: (NSArray *) a {
    if (a == _animations) return;
    [_animations release];
    _animations = [a copy];
    objc_setAssociatedObject(self, &k_start, nil, OBJC_ASSOCIATION_RETAIN);
}

- (BOOL) _clkMainOnly { return YES; }   /* Ansichten nur im Hauptthread */
- (void) _clkWillStart {
    NSMutableArray *f = [NSMutableArray array];
    for (NSDictionary *d in _animations) {
        id t = [d objectForKey: NSViewAnimationTargetKey];
        [f addObject: [NSValue valueWithRect: t ? [t frame] : NSZeroRect]];
        if ([[d objectForKey: NSViewAnimationEffectKey] isEqual: NSViewAnimationFadeInEffect] && [t isKindOfClass: [NSView class]] && [t isHidden]) [t setHidden: NO];
    }
    objc_setAssociatedObject(self, &k_start, f, OBJC_ASSOCIATION_RETAIN);
}
- (void) _clkDidFinish { objc_setAssociatedObject(self, &k_start, nil, OBJC_ASSOCIATION_RETAIN); }

- (void) setCurrentProgress: (NSAnimationProgress) p {
    [super setCurrentProgress: p];
    p = [self currentProgress];
    CGFloat v = p >= 1 ? 1 : [self currentValue];
    NSArray *frames = [[objc_getAssociatedObject(self, &k_start) retain] autorelease], *all = [[_animations retain] autorelease];
    NSUInteger i = 0;
    for (NSDictionary *d in all) {
        id t = [d objectForKey: NSViewAnimationTargetKey];
        NSValue *a = [d objectForKey: NSViewAnimationStartFrameKey], *b = [d objectForKey: NSViewAnimationEndFrameKey];
        NSRect was = i < [frames count] ? [[frames objectAtIndex: i] rectValue] : [t frame];
        i++;
        if (!t) continue;
        BOOL win = [t isKindOfClass: [NSWindow class]];
        if (a || b) {
            NSRect s = a ? [a rectValue] : was, e = b ? [b rectValue] : was;
            NSRect r = NSMakeRect(s.origin.x + (e.origin.x - s.origin.x) * v, s.origin.y + (e.origin.y - s.origin.y) * v,
                                  s.size.width + (e.size.width - s.size.width) * v, s.size.height + (e.size.height - s.size.height) * v);
            if (p >= 1) r = e;
            if (win) [t setFrame: r display: YES];
            else {
                [[t superview] setNeedsDisplayInRect: NSUnionRect([t frame], r)];
                [(NSView *) t setFrame: r];
                [t setNeedsDisplay: YES];
            }
        }
        NSString *fx = [d objectForKey: NSViewAnimationEffectKey];
        if ([fx isEqual: NSViewAnimationFadeInEffect]) {
            if (win) {
                [t setAlphaValue: v];
                if (![t isVisible]) [t orderFront: nil];
            } else if ([t isHidden]) [t setHidden: NO];
        } else if ([fx isEqual: NSViewAnimationFadeOutEffect]) {
            if (win) {
                [t setAlphaValue: 1 - v];
                if (p >= 1) [t orderOut: nil];   /* am Mac bleibt es durchsichtig stehen, hier finge es Klicks ab */
            } else if (p >= 1) [t setHidden: YES];
        }
    }
}
@end
