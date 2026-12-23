/* Gestenerkennung: verteilt Berührungen an Erkenner und Ansichten, regelt Vorrang (requireGestureRecognizerToFail, gleichzeitige
 * Erkennung, Abbruch der Ansicht) und enthält die fertigen Erkenner. */
#import "UK.h"

typedef NS_ENUM(int, UKHold) { UKDirect, UKHeld, UKGone };
@interface UKTouchInfo : NSObject { @public UKHold hold; BOOL ended; UIEvent *ev; } @end @implementation UKTouchInfo @end
static NSMutableArray<UIGestureRecognizer *> *g_active; static NSMutableSet<UITouch *> *g_touches; static char k_info;
static UKTouchInfo *inf(UITouch *t) { UKTouchInfo *i = objc_getAssociatedObject(t, &k_info); if (!i) { i = [UKTouchInfo new]; objc_setAssociatedObject(t, &k_info, i, OBJC_ASSOCIATION_RETAIN); } return i; }
static BOOL begun(UIGestureRecognizerState s) { return s == UIGestureRecognizerStateBegan || s == UIGestureRecognizerStateChanged; }

@interface UIGestureRecognizer () { @public UIGestureRecognizerState _st, _pend; NSMutableArray *_tg; NSHashTable *_fail; __unsafe_unretained UIView *_v; NSMutableArray<UITouch *> *_ts; BOOL _off, _wait; CGPoint _last; UIKeyModifierFlags _m; } @end
@implementation UIGestureRecognizer
@synthesize delegate = _delegate, cancelsTouchesInView = _cancels, delaysTouchesBegan = _delB, delaysTouchesEnded = _delE, allowedTouchTypes = _att, allowedPressTypes = _apt, requiresExclusiveTouchType = _ex, name = _name;
- (instancetype)initWithTarget:(id)t action:(SEL)a { if ((self = [super init])) { _cancels = YES; _delE = YES; _ex = YES; _ts = [NSMutableArray array]; _tg = [NSMutableArray array]; if (t && a) [self addTarget:t action:a]; } return self; }
- (instancetype)init { return [self initWithTarget:nil action:NULL]; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [self initWithTarget:nil action:NULL])) { if ([c containsValueForKey:@"UIGestureRecognizer.enabled"]) _off = ![c decodeBoolForKey:@"UIGestureRecognizer.enabled"]; if ([c containsValueForKey:@"UIGestureRecognizer.cancelsTouchesInView"]) _cancels = [c decodeBoolForKey:@"UIGestureRecognizer.cancelsTouchesInView"]; if ([c containsValueForKey:@"UIGestureRecognizer.delaysTouchesBegan"]) _delB = [c decodeBoolForKey:@"UIGestureRecognizer.delaysTouchesBegan"]; } return self; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)addTarget:(id)t action:(SEL)a { for (NSArray *x in _tg) if ([x[0] nonretainedObjectValue] == t && sel_isEqual(NSSelectorFromString(x[1]), a)) return; [_tg addObject:@[[NSValue valueWithNonretainedObject:t], NSStringFromSelector(a)]]; }
- (void)removeTarget:(id)t action:(SEL)a { for (NSArray *x in [_tg copy]) if ((!t || [x[0] nonretainedObjectValue] == t) && (!a || sel_isEqual(NSSelectorFromString(x[1]), a))) [_tg removeObjectIdenticalTo:x]; }
- (UIView *)view { return _v; } - (void)ukSetView:(UIView *)v { _v = v; if (!v) { [self ukReset]; [g_active removeObjectIdenticalTo:self]; } }
- (BOOL)isEnabled { return !_off; } - (void)setEnabled:(BOOL)e { if (_off == !e) return; _off = !e; if (!e && [g_active containsObject:self]) { self.state = begun(_st) ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed; [self->_ts removeAllObjects]; } }
- (void)requireGestureRecognizerToFail:(UIGestureRecognizer *)o { if (!_fail) _fail = [NSHashTable weakObjectsHashTable]; if (o) [_fail addObject:o]; }
- (UIKeyModifierFlags)modifierFlags { return _m; } - (UIEventButtonMask)buttonMask { return UIEventButtonMaskPrimary; }
- (NSUInteger)numberOfTouches { return _ts.count; }
- (CGPoint)locationOfTouch:(NSUInteger)i inView:(UIView *)v { return i < _ts.count ? [_ts[i] locationInView:v] : CGPointZero; }
- (CGPoint)locationInView:(UIView *)v { UIWindow *w = _v.window; if (_ts.count) { CGPoint p = {0, 0}; for (UITouch *t in _ts) { CGPoint q = [t locationInView:nil]; p.x += q.x; p.y += q.y; } _last = CGPointMake(p.x / _ts.count, p.y / _ts.count); } if (!v) return _last; CGPoint q = [w convertPoint:_last fromWindow:nil]; return [v convertPoint:q fromView:w]; }
- (void)ignoreTouch:(UITouch *)t forEvent:(UIEvent *)e { [_ts removeObjectIdenticalTo:t]; [[t ukGestures] removeObjectIdenticalTo:self]; } - (void)ignorePress:(UIPress *)p forEvent:(UIPressesEvent *)e {}
- (void)reset {} - (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)o { return YES; } - (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
- (BOOL)shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)o { return NO; } - (BOOL)shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)o { return NO; } - (BOOL)shouldReceiveEvent:(UIEvent *)e { return YES; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e {} - (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e {} - (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e {} - (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e {} - (void)touchesEstimatedPropertiesUpdated:(NSSet *)t {}
- (void)pressesBegan:(NSSet *)t withEvent:(UIPressesEvent *)e {} - (void)pressesChanged:(NSSet *)t withEvent:(UIPressesEvent *)e {} - (void)pressesEnded:(NSSet *)t withEvent:(UIPressesEvent *)e {} - (void)pressesCancelled:(NSSet *)t withEvent:(UIPressesEvent *)e {}
- (BOOL)ukWants:(UITouch *)t { if (_off || (_st != UIGestureRecognizerStatePossible && !begun(_st))) return NO; id d = _delegate; if ([d respondsToSelector:@selector(gestureRecognizer:shouldReceiveTouch:)] && ![d gestureRecognizer:self shouldReceiveTouch:t]) return NO; return YES; }
static BOOL requires(UIGestureRecognizer *a, UIGestureRecognizer *b) {   /* a wartet auf das Scheitern von b */
    if ([a->_fail containsObject:b] || [a shouldRequireFailureOfGestureRecognizer:b] || [b shouldBeRequiredToFailByGestureRecognizer:a]) return YES; id d = a->_delegate, f = b->_delegate;
    return ([d respondsToSelector:@selector(gestureRecognizer:shouldRequireFailureOfGestureRecognizer:)] && [d gestureRecognizer:a shouldRequireFailureOfGestureRecognizer:b]) || ([f respondsToSelector:@selector(gestureRecognizer:shouldBeRequiredToFailByGestureRecognizer:)] && [f gestureRecognizer:b shouldBeRequiredToFailByGestureRecognizer:a]);
}
static BOOL together(UIGestureRecognizer *a, UIGestureRecognizer *b) { id d = a->_delegate, f = b->_delegate; SEL s = @selector(gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:); return ([d respondsToSelector:s] && [d gestureRecognizer:a shouldRecognizeSimultaneouslyWithGestureRecognizer:b]) || ([f respondsToSelector:s] && [f gestureRecognizer:b shouldRecognizeSimultaneouslyWithGestureRecognizer:a]); }
- (BOOL)ukBlocked { for (UIGestureRecognizer *g in g_active) if (g != self && g->_st == UIGestureRecognizerStatePossible && !g->_pend && !g->_off && requires(self, g)) return YES; return NO; }
- (BOOL)ukDone { return _st == UIGestureRecognizerStateEnded || _st == UIGestureRecognizerStateCancelled || _st == UIGestureRecognizerStateFailed; }
- (void)ukFire { for (NSArray *x in [_tg copy]) { id t = [x[0] nonretainedObjectValue]; SEL s = NSSelectorFromString(x[1]); if ([t respondsToSelector:s]) ((void (*)(id, SEL, id))objc_msgSend)(t, s, self); else NSLog(@"UIKit: Geste ohne Ziel %@", x[1]); } }
- (UIGestureRecognizerState)state { return _st; }
- (void)setState:(UIGestureRecognizerState)s {
    if (s == UIGestureRecognizerStatePossible || [self ukDone]) return;
    if (s == UIGestureRecognizerStateFailed || s == UIGestureRecognizerStateCancelled) { BOOL f = begun(_st); _pend = 0; _st = f ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed; if (f) [self ukFire]; uk_gestures_settle(); return; }
    if (begun(_st)) { _st = s == UIGestureRecognizerStateBegan ? UIGestureRecognizerStateChanged : s; [self ukFire]; return; }
    if (_pend) { _pend = s == UIGestureRecognizerStateEnded ? s : _pend; return; }
    if ([self ukBlocked]) { _pend = s == UIGestureRecognizerStateChanged ? UIGestureRecognizerStateBegan : s; return; }
    [self ukRecognize:s];
}
- (void)ukRecognize:(UIGestureRecognizerState)s {
    UIGestureRecognizer *keep = self; _pend = 0; id d = _delegate;
    for (UIGestureRecognizer *g in [g_active copy]) if (g != self && (begun(g->_st) || g->_st == UIGestureRecognizerStateEnded) && ([g canPreventGestureRecognizer:self] && [self canBePreventedByGestureRecognizer:g]) && !together(self, g)) { self.state = UIGestureRecognizerStateFailed; return; }
    if (([d respondsToSelector:@selector(gestureRecognizerShouldBegin:)] && ![d gestureRecognizerShouldBegin:self]) || ![_v gestureRecognizerShouldBegin:self]) { self.state = UIGestureRecognizerStateFailed; return; }
    _st = s == UIGestureRecognizerStateChanged ? UIGestureRecognizerStateBegan : s;
    for (UIGestureRecognizer *g in [g_active copy]) if (g != self && g->_st == UIGestureRecognizerStatePossible && [self canPreventGestureRecognizer:g] && [g canBePreventedByGestureRecognizer:self] && !together(self, g)) { g->_pend = 0; g->_st = UIGestureRecognizerStateFailed; [g ukPrevented]; }
    if (_cancels) for (UITouch *t in [_ts copy]) { UKTouchInfo *i = inf(t); if (i->hold == UKDirect && !i->ended) [t.view touchesCancelled:[NSSet setWithObject:t] withEvent:i->ev]; i->hold = UKGone; }
    [keep ukFire]; uk_gestures_settle();
}
- (void)ukPrevented {}
- (void)ukDeliver:(int)ph touches:(NSSet *)t event:(UIEvent *)e {
    _m = e.modifierFlags; if ([self ukDone]) { if (ph >= 2) for (UITouch *x in t) [_ts removeObjectIdenticalTo:x]; return; }
    if (ph == 0) { for (UITouch *x in t) if (![_ts containsObject:x]) [_ts addObject:x]; [self touchesBegan:t withEvent:e]; } else if (ph == 1) [self touchesMoved:t withEvent:e];
    else { if (ph == 2) [self touchesEnded:t withEvent:e]; else [self touchesCancelled:t withEvent:e]; [self locationInView:nil]; for (UITouch *x in t) [_ts removeObjectIdenticalTo:x]; }
}
- (void)ukReset { if (_st != UIGestureRecognizerStatePossible || _pend) { _st = UIGestureRecognizerStatePossible; _pend = 0; } [_ts removeAllObjects]; _wait = NO; [self reset]; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; state = %d; view = %@ %p>", NSStringFromClass([self class]), self, (int)_st, NSStringFromClass([_v class]), _v]; }
@end

static void release_held(void) {
    for (UITouch *t in [g_touches copy]) { UKTouchInfo *i = inf(t); if (i->hold != UKHeld) continue; BOOL wait = NO; for (UIGestureRecognizer *g in [t ukGestures]) if (g.delaysTouchesBegan && g->_st == UIGestureRecognizerStatePossible) wait = YES; if (wait) continue;
        i->hold = UKDirect; NSSet *s = [NSSet setWithObject:t]; [t.view touchesBegan:s withEvent:i->ev]; if (i->ended) [t.view touchesEnded:s withEvent:i->ev]; }
}
static void sweep(void) {
    BOOL live = NO; for (UITouch *t in g_touches) if (!inf(t)->ended) live = YES;
    if (live) return; for (UIGestureRecognizer *g in [g_active copy]) { if (begun(g->_st)) g.state = UIGestureRecognizerStateEnded; if ([g ukDone]) { [g_active removeObjectIdenticalTo:g]; [g ukReset]; } else if (!g->_pend && !g->_wait) { [g_active removeObjectIdenticalTo:g]; [g ukReset]; } }
    if (!g_active.count) [g_touches removeAllObjects];
}
void uk_gestures_settle(void) {
    static BOOL in; if (in) return; in = YES;
    for (BOOL again = YES; again;) { again = NO; for (UIGestureRecognizer *g in [g_active copy]) if (g->_pend && ![g ukBlocked]) { BOOL lost = NO; for (UIGestureRecognizer *o in g_active) if (o != g && (begun(o->_st) || o->_st == UIGestureRecognizerStateEnded) && requires(g, o)) lost = YES; UIGestureRecognizerState s = g->_pend; g->_pend = 0; if (lost) g->_st = UIGestureRecognizerStateFailed; else { [g ukRecognize:s == UIGestureRecognizerStateEnded && ![g isKindOfClass:[UITapGestureRecognizer class]] && ![g isKindOfClass:[UISwipeGestureRecognizer class]] ? UIGestureRecognizerStateBegan : s]; if (begun(g->_st) && s == UIGestureRecognizerStateEnded) g.state = s; } again = YES; break; } }
    in = NO; release_held();
}
void uk_gestures_event(NSSet<UITouch *> *ts, UIEvent *e) {
    if (!g_active) { g_active = [NSMutableArray array]; g_touches = [NSMutableSet set]; }
    for (UITouch *t in ts) {
        UKTouchInfo *i = inf(t); i->ev = e; NSSet *s = [NSSet setWithObject:t]; UITouchPhase ph = t.phase; int k = ph == UITouchPhaseBegan ? 0 : ph == UITouchPhaseMoved ? 1 : ph == UITouchPhaseEnded ? 2 : 3;
        if (k == 0) {
            [g_touches addObject:t]; UIControl *ctl = nil; for (UIView *v = t.view; v; v = v.superview) if ([v isKindOfClass:[UIControl class]]) { ctl = (UIControl *)v; break; }
            for (UIView *v = t.view; v; v = v.superview) for (UIGestureRecognizer *g in v.gestureRecognizers) {
                if (ctl && ctl.enabled && ![v isDescendantOfView:ctl] && [g isKindOfClass:[UITapGestureRecognizer class]]) continue;   /* wie iOS: Tippen auf ein Bedienelement gehört ihm */
                if (![g ukWants:t]) continue; [[t ukGestures] addObject:g]; if (![g_active containsObject:g]) [g_active addObject:g]; if (g.delaysTouchesBegan) i->hold = UKHeld; }
        }
        for (UIGestureRecognizer *g in [[t ukGestures] copy]) if (g.view) [g ukDeliver:k touches:s event:e];
        if (k >= 2) i->ended = YES; UIView *v = t.view;
        if (i->hold == UKDirect) { if (k == 0) [v touchesBegan:s withEvent:e]; else if (k == 1) [v touchesMoved:s withEvent:e]; else if (k == 2) [v touchesEnded:s withEvent:e]; else [v touchesCancelled:s withEvent:e]; }
        uk_gestures_settle();
    }
    sweep();
}

#pragma mark - Tippen, langes Drücken

@implementation UITapGestureRecognizer { NSUInteger _n, _need; NSTimer *_tm; CGPoint _p0; }
@synthesize numberOfTouchesRequired = _nt, buttonMaskRequired = _bm;
- (instancetype)initWithTarget:(id)t action:(SEL)a { if ((self = [super initWithTarget:t action:a])) { _need = 1; _nt = 1; _bm = UIEventButtonMaskPrimary; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { if ([c containsValueForKey:@"UITapGestureRecognizer.numberOfTapsRequired"]) _need = [c decodeIntegerForKey:@"UITapGestureRecognizer.numberOfTapsRequired"]; } return self; }
- (NSUInteger)numberOfTapsRequired { return _need; } - (void)setNumberOfTapsRequired:(NSUInteger)n { _need = n; }
- (void)ukTimer:(double)d { [_tm invalidate]; _tm = nil; if (d <= 0) { _wait = NO; return; } _wait = YES; __weak UITapGestureRecognizer *w = self; _tm = [NSTimer scheduledTimerWithTimeInterval:d repeats:NO block:^(NSTimer *t) { UITapGestureRecognizer *s = w; s->_wait = NO; s.state = UIGestureRecognizerStateFailed; sweep(); }]; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { [self ukTimer:0]; if (_ts.count > _nt) { self.state = UIGestureRecognizerStateFailed; return; } CGPoint p = [t.anyObject locationInView:nil]; if (_n && hypot(p.x - _p0.x, p.y - _p0.y) > 45) { self.state = UIGestureRecognizerStateFailed; return; } _p0 = p; if (_need > 1 || [self ukWaited]) [self ukTimer:.75]; }
- (BOOL)ukWaited { for (UIGestureRecognizer *g in g_active) if (g != self && [g->_fail containsObject:self]) return YES; return NO; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { CGPoint p = [t.anyObject locationInView:nil]; if (hypot(p.x - _p0.x, p.y - _p0.y) > 10) { [self ukTimer:0]; self.state = UIGestureRecognizerStateFailed; } }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { [self ukTimer:0]; if (_ts.count > t.count) return; if (++_n >= _need) { _n = 0; self.state = UIGestureRecognizerStateEnded; } else [self ukTimer:.35]; }
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { [self ukTimer:0]; self.state = UIGestureRecognizerStateFailed; }
- (void)ukPrevented { [self ukTimer:0]; _n = 0; } - (void)reset { [_tm invalidate]; _tm = nil; _n = 0; }
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)o { return !([o isKindOfClass:[UITapGestureRecognizer class]] && ((UITapGestureRecognizer *)o)->_need > _need); }
@end
@implementation UILongPressGestureRecognizer { NSTimer *_tm; CGPoint _p0; }
@synthesize numberOfTapsRequired = _need, numberOfTouchesRequired = _nt, minimumPressDuration = _dur, allowableMovement = _mv;
- (instancetype)initWithTarget:(id)t action:(SEL)a { if ((self = [super initWithTarget:t action:a])) { _nt = 1; _dur = .5; _mv = 10; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c]) && [c containsValueForKey:@"UILongPressGestureRecognizer.minimumPressDuration"]) _dur = [c decodeDoubleForKey:@"UILongPressGestureRecognizer.minimumPressDuration"]; return self; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { UITouch *x = t.anyObject; if (_ts.count > _nt || x.tapCount <= _need) { self.state = UIGestureRecognizerStateFailed; return; } if (_ts.count < _nt) return; _p0 = [x locationInView:nil]; if (_dur <= 0) { self.state = UIGestureRecognizerStateBegan; return; } __weak UILongPressGestureRecognizer *w = self; _tm = [NSTimer scheduledTimerWithTimeInterval:_dur repeats:NO block:^(NSTimer *q) { w.state = UIGestureRecognizerStateBegan; clk_set_dirty(); }]; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { CGPoint p = [t.anyObject locationInView:nil]; if (begun(_st)) self.state = UIGestureRecognizerStateChanged; else if (hypot(p.x - _p0.x, p.y - _p0.y) > _mv) self.state = UIGestureRecognizerStateFailed; }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { [_tm invalidate]; self.state = begun(_st) ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed; } - (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { [_tm invalidate]; self.state = UIGestureRecognizerStateCancelled; } - (void)ukPrevented { [_tm invalidate]; } - (void)reset { [_tm invalidate]; _tm = nil; }
@end

#pragma mark - Ziehen, Wischen

@interface UIPanGestureRecognizer () { @public CGPoint _org, _now; double _hist[8][3]; int _hn; BOOL _seen; } @end
@implementation UIPanGestureRecognizer
@synthesize minimumNumberOfTouches = _min, maximumNumberOfTouches = _max, allowedScrollTypesMask = _asm;
- (instancetype)initWithTarget:(id)t action:(SEL)a { if ((self = [super initWithTarget:t action:a])) { _min = 1; _max = NSUIntegerMax; } return self; }
- (CGPoint)ukAt { CGPoint p = {0, 0}; for (UITouch *t in _ts) { CGPoint q = [t locationInView:nil]; p.x += q.x; p.y += q.y; } NSUInteger n = _ts.count ?: 1; return CGPointMake(p.x / n, p.y / n); }
- (void)ukSample { memmove(_hist[1], _hist[0], sizeof _hist[0] * 7); _hist[0][0] = [NSProcessInfo processInfo].systemUptime; _hist[0][1] = _now.x; _hist[0][2] = _now.y; if (_hn < 8) _hn++; }
- (double)ukThreshold { return 6; } - (BOOL)ukMayBegin:(CGPoint)d { return YES; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { if (_ts.count > _max && !begun(_st)) { self.state = UIGestureRecognizerStateFailed; return; } CGPoint p = [self ukAt]; if (!_seen) { _org = _now = p; _hn = 0; _seen = YES; } else { _org.x += p.x - _now.x; _org.y += p.y - _now.y; _now = p; } [self ukSample]; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { _now = [self ukAt]; [self ukSample]; if (begun(_st)) { self.state = UIGestureRecognizerStateChanged; return; } CGPoint d = {_now.x - _org.x, _now.y - _org.y}; if (_ts.count < _min || hypot(d.x, d.y) < [self ukThreshold]) return; if (![self ukMayBegin:d]) { self.state = UIGestureRecognizerStateFailed; return; } self.state = UIGestureRecognizerStateBegan; if (begun(_st)) { } }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { if (_ts.count > t.count) { CGPoint o = _now; [_ts removeObjectsInArray:t.allObjects]; _now = [self ukAt]; _org.x += _now.x - o.x; _org.y += _now.y - o.y; return; } self.state = begun(_st) || _pend ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed; }
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { self.state = UIGestureRecognizerStateCancelled; } - (void)reset { _seen = NO; }
- (CGPoint)translationInView:(UIView *)v { UIView *b = v ?: self.view.window; UIWindow *w = b.window; CGPoint a = [b convertPoint:[w convertPoint:_org fromWindow:nil] fromView:w], c = [b convertPoint:[w convertPoint:_now fromWindow:nil] fromView:w]; return b ? CGPointMake(c.x - a.x, c.y - a.y) : CGPointMake(_now.x - _org.x, _now.y - _org.y); }
- (void)setTranslation:(CGPoint)t inView:(UIView *)v { _org = CGPointMake(_now.x - t.x, _now.y - t.y); }
- (CGPoint)velocityInView:(UIView *)v { double now = [NSProcessInfo processInfo].systemUptime; int k = 0; for (int i = 1; i < _hn; i++) if (now - _hist[i][0] < .12) k = i; double dt = k ? now - _hist[k][0] : 0; if (dt < .008) return CGPointZero; return CGPointMake((_hist[0][1] - _hist[k][1]) / dt, (_hist[0][2] - _hist[k][2]) / dt); }
@end
@implementation UIScreenEdgePanGestureRecognizer @synthesize edges = _edges;
- (BOOL)ukWants:(UITouch *)t { if (![super ukWants:t]) return NO; UIView *v = self.view; CGPoint p = [t locationInView:v]; CGSize z = v.bounds.size; return ((_edges & UIRectEdgeLeft) && p.x < 20) || ((_edges & UIRectEdgeRight) && p.x > z.width - 20) || ((_edges & UIRectEdgeTop) && p.y < 20) || ((_edges & UIRectEdgeBottom) && p.y > z.height - 20); }
- (BOOL)ukMayBegin:(CGPoint)d { return ((_edges & UIRectEdgeLeft) && d.x > fabs(d.y)) || ((_edges & UIRectEdgeRight) && -d.x > fabs(d.y)) || ((_edges & UIRectEdgeTop) && d.y > fabs(d.x)) || ((_edges & UIRectEdgeBottom) && -d.y > fabs(d.x)); }
@end
@implementation UISwipeGestureRecognizer { CGPoint _p0; double _t0; } @synthesize numberOfTouchesRequired = _nt, direction = _dir;
- (instancetype)initWithTarget:(id)t action:(SEL)a { if ((self = [super initWithTarget:t action:a])) { _nt = 1; _dir = UISwipeGestureRecognizerDirectionRight; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c]) && [c containsValueForKey:@"UISwipeGestureRecognizer.direction"]) _dir = [c decodeIntegerForKey:@"UISwipeGestureRecognizer.direction"]; return self; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { UITouch *x = t.anyObject; _p0 = [x locationInView:nil]; _t0 = x.timestamp; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { UITouch *x = t.anyObject; CGPoint p = [x locationInView:nil]; double dx = p.x - _p0.x, dy = p.y - _p0.y; if (x.timestamp - _t0 > .6) { self.state = UIGestureRecognizerStateFailed; return; } if (hypot(dx, dy) < 40) return;
    UISwipeGestureRecognizerDirection d = fabs(dx) > 2 * fabs(dy) ? (dx > 0 ? UISwipeGestureRecognizerDirectionRight : UISwipeGestureRecognizerDirectionLeft) : fabs(dy) > 2 * fabs(dx) ? (dy > 0 ? UISwipeGestureRecognizerDirectionDown : UISwipeGestureRecognizerDirectionUp) : 0; self.state = d & _dir ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed; }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { self.state = UIGestureRecognizerStateFailed; } - (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { self.state = UIGestureRecognizerStateFailed; }
@end

#pragma mark - Zwei Finger, Zeiger

static BOOL pair(NSArray<UITouch *> *t, double *d, double *a) { if (t.count < 2) return NO; CGPoint p = [t[0] locationInView:nil], q = [t[1] locationInView:nil]; *d = hypot(q.x - p.x, q.y - p.y); *a = atan2(q.y - p.y, q.x - p.x); return YES; }
@implementation UIPinchGestureRecognizer { double _d0, _s0, _t, _vel; } @synthesize scale = _scale;
- (CGFloat)velocity { return _vel; } - (void)setScale:(CGFloat)s { _scale = s; double d, a; if (pair(_ts, &d, &a) && s > 0) _d0 = d / s; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { double a; if (pair(_ts, &_d0, &a)) { _scale = 1; _d0 = fmax(_d0, 1); } }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { double d, a; if (!pair(_ts, &d, &a)) return; double s = d / _d0, now = [t.anyObject timestamp]; if (!begun(_st) && fabs(d - _d0) < 6) return; if (now > _t) _vel = (s - _scale) / fmax(now - _t, .008); _t = now; _scale = s; self.state = begun(_st) ? UIGestureRecognizerStateChanged : UIGestureRecognizerStateBegan; }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { self.state = begun(_st) ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed; } - (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { self.state = UIGestureRecognizerStateCancelled; } - (void)reset { _vel = 0; }
@end
@implementation UIRotationGestureRecognizer { double _a0, _t, _vel; } @synthesize rotation = _rot;
- (CGFloat)velocity { return _vel; } - (void)setRotation:(CGFloat)r { _rot = r; double d, a; if (pair(_ts, &d, &a)) _a0 = a - r; }
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { double d; if (pair(_ts, &d, &_a0)) _rot = 0; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { double d, a; if (!pair(_ts, &d, &a)) return; double r = remainder(a - _a0, 2 * M_PI), now = [t.anyObject timestamp]; if (!begun(_st) && fabs(r) < .08) return; if (now > _t) _vel = (r - _rot) / fmax(now - _t, .008); _t = now; _rot = r; self.state = begun(_st) ? UIGestureRecognizerStateChanged : UIGestureRecognizerStateBegan; }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { self.state = begun(_st) ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed; } - (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { self.state = UIGestureRecognizerStateCancelled; }
@end
@implementation UIHoverGestureRecognizer { CGPoint _hp; }
- (BOOL)ukWants:(UITouch *)t { return NO; } - (CGFloat)zOffset { return 0; } - (CGFloat)altitudeAngle { return M_PI_2; } - (CGFloat)azimuthAngleInView:(UIView *)v { return 0; } - (CGPoint)locationInView:(UIView *)v { UIWindow *w = self.view.window; return v ? [v convertPoint:_hp fromView:w] : _hp; }
- (void)ukHover:(int)s at:(CGPoint)p { _hp = p; _st = s == 0 ? UIGestureRecognizerStateBegan : s == 1 ? UIGestureRecognizerStateChanged : UIGestureRecognizerStateEnded; [self ukFire]; if (s == 2) _st = UIGestureRecognizerStatePossible; }
@end
void uk_hover(UIView *v, UIWindow *w, CGPoint p) {
    static NSHashTable *in; if (!in) in = [NSHashTable weakObjectsHashTable]; NSMutableArray *now = [NSMutableArray array]; for (UIView *x = v; x; x = x.superview) for (UIGestureRecognizer *g in x.gestureRecognizers) if ([g isKindOfClass:[UIHoverGestureRecognizer class]] && g.enabled) [now addObject:g];
    for (UIHoverGestureRecognizer *g in in.allObjects) if (![now containsObject:g]) { [in removeObject:g]; [g ukHover:2 at:p]; } for (UIHoverGestureRecognizer *g in now) { BOOL was = [in containsObject:g]; [in addObject:g]; [g ukHover:was at:p]; }
}
