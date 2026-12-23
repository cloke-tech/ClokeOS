/* UIResponder, UIView (Baum, Zeichnen, Layoutdurchlauf, Sicherheitsbereich, Traits, Animation), Layouthilfen, UIAppearance, Bild- und Effektansichten */
#import "UK.h"

#pragma mark - UIResponder

@implementation UIResponder { NSUndoManager *_undo; }
- (UIResponder *)nextResponder { return nil; }
- (BOOL)canBecomeFirstResponder { return NO; }
- (BOOL)canResignFirstResponder { return YES; }
static __weak UIResponder *g_first;
UIResponder *uk_first(void) { return g_first; }
- (BOOL)isFirstResponder { return g_first == self; }
- (BOOL)becomeFirstResponder {
    if (g_first == self) return YES; if (![self canBecomeFirstResponder]) return NO;
    UIResponder *o = g_first; if (o && (![o canResignFirstResponder] || ![o resignFirstResponder])) return NO;
    g_first = self; return YES;
}
- (BOOL)resignFirstResponder { if (g_first == self) g_first = nil; return YES; }
#define FWD(sel, T, a, b) - (void)sel:(NSSet<T *> *)a withEvent:(b *)e { [self.nextResponder sel:a withEvent:e]; }
FWD(touchesBegan, UITouch, t, UIEvent) FWD(touchesMoved, UITouch, t, UIEvent) FWD(touchesEnded, UITouch, t, UIEvent) FWD(touchesCancelled, UITouch, t, UIEvent)
- (void)touchesEstimatedPropertiesUpdated:(NSSet<UITouch *> *)t {}
FWD(pressesBegan, UIPress, p, UIPressesEvent) FWD(pressesChanged, UIPress, p, UIPressesEvent) FWD(pressesEnded, UIPress, p, UIPressesEvent) FWD(pressesCancelled, UIPress, p, UIPressesEvent)
- (void)motionBegan:(UIEventSubtype)m withEvent:(UIEvent *)e {} - (void)motionEnded:(UIEventSubtype)m withEvent:(UIEvent *)e {} - (void)motionCancelled:(UIEventSubtype)m withEvent:(UIEvent *)e {}
- (void)remoteControlReceivedWithEvent:(UIEvent *)e {}
- (BOOL)canPerformAction:(SEL)a withSender:(id)s { return [self respondsToSelector:a]; }
- (id)targetForAction:(SEL)a withSender:(id)s { for (UIResponder *r = self; r; r = r.nextResponder) if ([r canPerformAction:a withSender:s]) return r; return nil; }
- (NSUndoManager *)undoManager { UIResponder *n = self.nextResponder; if (n) return n.undoManager; if (!_undo) _undo = [NSUndoManager new]; return _undo; }
- (NSArray<UIKeyCommand *> *)keyCommands { return nil; }
- (UIView *)inputView { return nil; } - (UIView *)inputAccessoryView { return nil; }
- (UIInputViewController *)inputViewController { return nil; } - (UIInputViewController *)inputAccessoryViewController { return nil; }
- (UITextInputMode *)textInputMode { return nil; } - (NSString *)textInputContextIdentifier { return nil; } + (void)clearTextInputContextIdentifier:(NSString *)i {}
- (UITextInputAssistantItem *)inputAssistantItem { return nil; }
- (void)reloadInputViews {} - (UIEditingInteractionConfiguration)editingInteractionConfiguration { return 0; }
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)b {} - (void)validateCommand:(UICommand *)c {}
- (void)encodeRestorableStateWithCoder:(NSCoder *)c {} - (void)decodeRestorableStateWithCoder:(NSCoder *)c {} - (void)applicationFinishedRestoringState {}
- (void)updateUserActivityState:(NSUserActivity *)a {} - (void)restoreUserActivityState:(NSUserActivity *)a {}
static char k_act, k_rid;
- (NSUserActivity *)userActivity { return objc_getAssociatedObject(self, &k_act); } - (void)setUserActivity:(NSUserActivity *)a { objc_setAssociatedObject(self, &k_act, a, OBJC_ASSOCIATION_RETAIN); }
- (NSString *)restorationIdentifier { return objc_getAssociatedObject(self, &k_rid); } - (void)setRestorationIdentifier:(NSString *)a { objc_setAssociatedObject(self, &k_rid, a, OBJC_ASSOCIATION_COPY); }
- (id)activityItemsConfiguration { return nil; } - (void)setActivityItemsConfiguration:(id)c {}
@end

#pragma mark - UIAppearance

@interface UKProxy : NSProxy { @public Class cls; NSMutableArray<NSInvocation *> *calls; NSArray *within; } @end
static NSMutableArray<UKProxy *> *g_proxies;
@implementation UKProxy
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [cls instanceMethodSignatureForSelector:s] ?: [NSMethodSignature signatureWithObjCTypes:"v@:@"]; }
- (void)forwardInvocation:(NSInvocation *)i {
    if (![cls instancesRespondToSelector:i.selector]) return;
    if (![NSStringFromSelector(i.selector) hasPrefix:@"set"]) return;
    [i retainArguments]; NSString *n = NSStringFromSelector(i.selector);
    if ([n componentsSeparatedByString:@":"].count == 2) for (NSInvocation *o in [calls copy]) if (o.selector == i.selector) [calls removeObject:o];
    [calls addObject:i];
}
- (BOOL)respondsToSelector:(SEL)s { return [cls instancesRespondToSelector:s]; }
- (BOOL)isKindOfClass:(Class)c { return [cls isSubclassOfClass:c]; }
- (Class)class { return cls; }
- (NSString *)description { return [NSString stringWithFormat:@"<UIAppearance %@>", cls]; }
@end
static id proxy(Class c, NSArray *w) {
    if (!g_proxies) g_proxies = [NSMutableArray array];
    for (UKProxy *p in g_proxies) if (p->cls == c && (p->within == w || [p->within isEqual:w])) return p;
    UKProxy *p = [UKProxy alloc]; p->cls = c; p->within = w; p->calls = [NSMutableArray array]; [g_proxies addObject:p]; return p;
}
static void apply_appearance(UIView *v) {
    if (!g_proxies) return;
    for (int pass = 0; pass < 2; pass++) for (Class c = [v class], *stop = NULL; c && c != [UIResponder class]; c = class_getSuperclass(c)) { (void)stop;
        for (UKProxy *p in g_proxies) {
            if (p->cls != c || !p->calls.count || (p->within != nil) != (pass == 1)) continue;
            if (p->within) { BOOL ok = NO; for (UIResponder *r = v.nextResponder; r && !ok; r = r.nextResponder) if ([r isKindOfClass:p->within.firstObject]) ok = YES; if (!ok) continue; }
            for (NSInvocation *i in p->calls) [i invokeWithTarget:v];
        } }
}

#pragma mark - Animation

typedef struct UKAnim { double dur, delay, damping, velocity, mass, stiff; UIViewAnimationOptions opt; BOOL spring, phys, key; double kstart, kdur; struct UKAnim *up; __unsafe_unretained CAMediaTimingFunction *tf; __unsafe_unretained NSMutableArray *rec; } UKAnim;
static UKAnim *g_anim; BOOL uk_animating; int uk_no_anim; static BOOL g_enabled = YES;
static CAMediaTimingFunction *curve(UIViewAnimationOptions o) {
    switch (o >> 16 & 7) { case 1: return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]; case 2: return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        case 3: return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear]; case 7: return [CAMediaTimingFunction functionWithControlPoints:.2 :.9 :.3 :1]; }
    return [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
}
static id<CAAction> action(CALayer *l, NSString *key) {
    UKAnim *a = g_anim; if (!a || uk_no_anim || !g_enabled || a->dur <= 0) return (id)[NSNull null];
    static NSSet *ok; if (!ok) ok = [NSSet setWithObjects:@"position", @"bounds", @"opacity", @"transform", @"backgroundColor", @"cornerRadius", @"borderWidth", @"borderColor", @"shadowOpacity", @"shadowRadius", @"shadowOffset", @"shadowColor", @"path_", @"path", @"zPosition", @"anchorPoint", @"fillColor", @"strokeColor", @"strokeEnd", @"strokeStart", @"colors", nil];
    if (![ok containsObject:key]) return (id)[NSNull null];
    CABasicAnimation *b; BOOL live = [l animationForKey:key] != nil;
    if (a->spring || a->phys) {
        CASpringAnimation *s = [CASpringAnimation animationWithKeyPath:key];
        if (a->phys) { s.mass = a->mass; s.stiffness = a->stiff; s.damping = a->damping; s.initialVelocity = a->velocity; s.duration = s.settlingDuration; }
        else { /* Dämpfungsgrad und Dauer wie UIView: nach dur ist die Feder auf 0,1 % zur Ruhe gekommen */
            double z = fmin(fmax(a->damping, .01), 1), w = (z < 1 ? 6.9 / z : 9.2) / a->dur; if (z < .2) w = 6.9 / z / a->dur; s.mass = 1; s.stiffness = w * w; s.damping = 2 * z * w; s.initialVelocity = a->velocity; s.duration = a->dur; }
        b = s;
    } else { b = [CABasicAnimation animationWithKeyPath:key]; b.duration = a->key ? a->kdur * a->dur : a->dur; b.timingFunction = a->tf ?: curve(a->opt); }
    if (b.duration <= 0) b.duration = .001;
    id from = live ? [(CALayer *)l.presentationLayer valueForKey:key] : [l valueForKey:key]; b.fromValue = from ?: (id)[NSNull null]; if (!from) b.fromValue = nil;
    double delay = a->delay + (a->key ? a->kstart * a->dur : 0);
    if (delay > 0) { b.beginTime = CACurrentMediaTime() + delay; b.fillMode = a->key && live ? kCAFillModeRemoved : kCAFillModeBackwards; }
    if (a->opt & UIViewAnimationOptionRepeat) b.repeatCount = HUGE_VALF; if (a->opt & UIViewAnimationOptionAutoreverse) b.autoreverses = YES;
    if (a->key) { b.fillMode = delay > 0 && !live ? kCAFillModeBoth : kCAFillModeForwards; CAAnimationGroup *g = nil; (void)g; [l addAnimation:b forKey:live ? [key stringByAppendingFormat:@"-%g", a->kstart] : key]; return (id)[NSNull null]; }
    if (a->rec) [a->rec addObject:@[l, key]];
    return b;
}
static void run(UKAnim a, void (^block)(void), void (^done)(BOOL)) {
    if (!block) { if (done) done(YES); return; }
    a.up = g_anim; if (g_anim && !(a.opt & UIViewAnimationOptionOverrideInheritedDuration) && g_anim->dur > 0 && a.dur > 0 && !g_anim->key) { a.dur = g_anim->dur; a.delay = g_anim->delay; }
    if (a.dur <= 0 || !g_enabled) { a.dur = 0; }
    BOOL was = uk_animating; g_anim = &a; uk_animating = a.dur > 0;
    [CATransaction begin];
    if (done) [CATransaction setCompletionBlock:^{ done(YES); }];
    block();
    [CATransaction commit];
    g_anim = a.up; uk_animating = was;
}
void uk_spring(NSTimeInterval d, void (^b)(void), void (^done)(BOOL)) { run((UKAnim){.dur = d, .damping = 1, .spring = YES, .opt = UIViewAnimationOptionOverrideInheritedDuration}, b, done); }

#pragma mark - UILayoutGuide

@implementation UILayoutGuide { __unsafe_unretained UIView *_owner; CGRect _f; int _kind; }
- (void)ukSetOwner:(UIView *)v { _owner = v; }
- (UIView *)owningView { return _owner; }
- (void)setOwningView:(UIView *)v { [_owner removeLayoutGuide:self]; [v addLayoutGuide:self]; }
- (int)ukKind { return _kind; } - (void)setUkKind:(int)k { _kind = k; }
- (CGRect)ukFrame { return _f; } - (void)setUkFrame:(CGRect)f { _f = f; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [self init])) { NSString *n = [c containsValueForKey:@"UIViewLayoutGuideIdentifier"] ? [c decodeObjectForKey:@"UIViewLayoutGuideIdentifier"] : nil; if ([n isKindOfClass:[NSString class]]) { self.identifier = n; if ([n rangeOfString:@"SafeArea"].location != NSNotFound) _kind = 1; else if ([n rangeOfString:@"Margin"].location != NSNotFound) _kind = 2; } } return self; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (CGRect)layoutFrame {
    UIView *v = _owner; CGRect b = v.bounds;
    switch (_kind) { case 1: return UIEdgeInsetsInsetRect(b, v.safeAreaInsets); case 2: return UIEdgeInsetsInsetRect(b, v.layoutMargins);
        case 3: { CGRect r = UIEdgeInsetsInsetRect(b, v.layoutMargins); if (r.size.width > 672) r = CGRectMake(CGRectGetMidX(r) - 336, r.origin.y, 672, r.size.height); return r; }
        case 4: return (CGRect){CGPointZero, ((UIScrollView *)v).contentSize}; case 5: return b; case 6: return CGRectMake(b.origin.x, CGRectGetMaxY(b) - v.safeAreaInsets.bottom, b.size.width, v.safeAreaInsets.bottom); }
    return _f;
}
@end
@implementation UITrackingLayoutGuide - (void)setConstraints:(NSArray *)c activeWhenNearEdge:(NSDirectionalRectEdge)e {} - (void)setConstraints:(NSArray *)c activeWhenAwayFromEdge:(NSDirectionalRectEdge)e { [NSLayoutConstraint activateConstraints:c]; } @end
@implementation UIKeyboardLayoutGuide @end

#pragma mark - UIView

@interface UIView () <CLKLayerDelegate> {
@public
    CALayer *_layer; NSMutableArray<UIView *> *_subs; __unsafe_unretained UIView *_super; __unsafe_unretained UIWindow *_window; __unsafe_unretained UIViewController *_vc;
    UIColor *_bg, *_tint; NSMutableArray<UIGestureRecognizer *> *_gestures; NSMutableArray<UILayoutGuide *> *_guides; NSMutableArray<NSLayoutConstraint *> *_cons;
    UIViewAutoresizing _mask; UIViewContentMode _mode; NSInteger _tag; UIEdgeInsets _margins, _lastSafe; CGFloat _wrap; UILayoutPriority _hug[2], _comp[2];
    unsigned _user : 1, _multi : 1, _excl : 1, _autosub : 1, _no : 1, _clip : 1, _needsCons : 1, _solve : 1, _marginsSet : 1, _marginsSafe : 1, _preserve : 1, _appeared : 1, _tintDim : 1, _needsUpd : 1; UIUserInterfaceStyle _style;
    UILayoutGuide *_safeG, *_marG, *_readG; UIKeyboardLayoutGuide *_keyG; UIView *_maskView; NSMutableArray *_inter; UISemanticContentAttribute _sem;
    NSString *_axl, *_axh, *_axi, *_axv; NSMutableArray *_updaters;
}
@end
BOOL uk_layout_has(UIView *v) { if (!v) return NO; for (UIView *s in v->_subs) if (s->_no) return YES; for (UILayoutGuide *g in v->_guides) if (!g.ukKind) return YES; return NO; }

@implementation UIView
+ (Class)layerClass { return [CALayer class]; }
- (void)ukInit {
    _layer = [[[self class] layerClass] layer] ?: [CALayer layer]; _layer.delegate = (id)self; _layer.contentsScale = clkhost_scale();
    _user = YES; _autosub = YES; _marginsSafe = YES; _hug[0] = _hug[1] = [self isKindOfClass:[UISwitch class]] || [self isKindOfClass:[UIStepper class]] || [self isKindOfClass:[UIActivityIndicatorView class]] ? 750 : 250; _comp[0] = _comp[1] = 750; _margins = UIEdgeInsetsMake(8, 8, 8, 8);
    if ([self clkWantsDrawing]) [_layer setNeedsDisplay];
}
- (instancetype)init { return [self initWithFrame:CGRectZero]; }
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super init])) { [self ukInit]; _layer.frame = CGRectStandardize_(f); } return self; }
static CGRect CGRectStandardize_(CGRect f) { if (f.size.width < 0) { f.origin.x += f.size.width; f.size.width = -f.size.width; } if (f.size.height < 0) { f.origin.y += f.size.height; f.size.height = -f.size.height; } return f; }
- (instancetype)initWithCoder:(NSCoder *)c {
    if (!(self = [super init])) return nil;
    [self ukInit];
#define HAS(k) [c containsValueForKey:k]
    CGRect b = HAS(@"UIBounds") ? [c decodeCGRectForKey:@"UIBounds"] : CGRectZero; CGPoint p = HAS(@"UICenter") ? [c decodeCGPointForKey:@"UICenter"] : CGPointZero;
    if (HAS(@"UIFrame") && !HAS(@"UIBounds")) _layer.frame = [c decodeCGRectForKey:@"UIFrame"]; else { _layer.bounds = b; _layer.position = p; }
    _mask = HAS(@"UIAutoresizingMask") ? [c decodeIntegerForKey:@"UIAutoresizingMask"] : 0; if (HAS(@"UIAutoresizeSubviews")) _autosub = [c decodeBoolForKey:@"UIAutoresizeSubviews"];
    if (HAS(@"UIContentMode")) self.contentMode = [c decodeIntegerForKey:@"UIContentMode"]; _tag = HAS(@"UITag") ? [c decodeIntegerForKey:@"UITag"] : 0;
    if (HAS(@"UIUserInteractionDisabled")) _user = ![c decodeBoolForKey:@"UIUserInteractionDisabled"]; if (HAS(@"UIMultipleTouchEnabled")) _multi = [c decodeBoolForKey:@"UIMultipleTouchEnabled"];
    if (HAS(@"UIClipsToBounds")) self.clipsToBounds = [c decodeBoolForKey:@"UIClipsToBounds"]; if (HAS(@"UIHidden")) _layer.hidden = [c decodeBoolForKey:@"UIHidden"]; if (HAS(@"UIAlpha")) _layer.opacity = [c decodeDoubleForKey:@"UIAlpha"];
    if (HAS(@"UIBackgroundColor")) self.backgroundColor = [c decodeObjectForKey:@"UIBackgroundColor"]; if (HAS(@"UITintColor")) self.tintColor = [c decodeObjectForKey:@"UITintColor"];
    if (HAS(@"UIViewDoesNotTranslateAutoresizingMaskIntoConstraints")) _no = [c decodeBoolForKey:@"UIViewDoesNotTranslateAutoresizingMaskIntoConstraints"];
    if (HAS(@"UIViewContentHuggingPriority")) { CGSize z = [c decodeCGSizeForKey:@"UIViewContentHuggingPriority"]; if (z.width > 0) _hug[0] = z.width; if (z.height > 0) _hug[1] = z.height; }
    if (HAS(@"UIViewContentCompressionResistancePriority")) { CGSize z = [c decodeCGSizeForKey:@"UIViewContentCompressionResistancePriority"]; if (z.width > 0) _comp[0] = z.width; if (z.height > 0) _comp[1] = z.height; }
    if (HAS(@"UIViewPreservesSuperviewMargins")) _preserve = [c decodeBoolForKey:@"UIViewPreservesSuperviewMargins"];
    if (HAS(@"UIViewLayoutMargins")) { _margins = [c decodeUIEdgeInsetsForKey:@"UIViewLayoutMargins"]; _marginsSet = YES; }
    if (HAS(@"UIOverrideUserInterfaceStyle")) _style = [c decodeIntegerForKey:@"UIOverrideUserInterfaceStyle"];
    if (HAS(@"UIViewSafeAreaLayoutGuide")) { UILayoutGuide *g = [c decodeObjectForKey:@"UIViewSafeAreaLayoutGuide"]; if ([g isKindOfClass:[UILayoutGuide class]]) { g.ukKind = 1; [g ukSetOwner:self]; _safeG = g; } }
    if (HAS(@"UIViewLayoutMarginsGuide")) { UILayoutGuide *g = [c decodeObjectForKey:@"UIViewLayoutMarginsGuide"]; if ([g isKindOfClass:[UILayoutGuide class]]) { g.ukKind = 2; [g ukSetOwner:self]; _marG = g; } }
    if (HAS(@"UIViewLayoutGuides")) for (UILayoutGuide *g in [c decodeObjectForKey:@"UIViewLayoutGuides"]) if ([g isKindOfClass:[UILayoutGuide class]] && !g.ukKind) [self addLayoutGuide:g];
    for (UIView *s in HAS(@"UISubviews") ? [c decodeObjectForKey:@"UISubviews"] : nil) if ([s isKindOfClass:[UIView class]]) [self addSubview:s];
    for (UIGestureRecognizer *g in HAS(@"gestureRecognizers") ? [c decodeObjectForKey:@"gestureRecognizers"] : nil) if ([g isKindOfClass:[UIGestureRecognizer class]]) [self addGestureRecognizer:g];
    for (NSLayoutConstraint *k in HAS(@"UIViewAutolayoutConstraints") ? [c decodeObjectForKey:@"UIViewAutolayoutConstraints"] : nil) if ([k isKindOfClass:[NSLayoutConstraint class]]) k.active = YES;
    return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)dealloc { _layer.delegate = nil; for (UIView *s in _subs) { s->_super = nil; } for (UILayoutGuide *g in _guides) [g ukSetOwner:nil]; for (UIGestureRecognizer *g in _gestures) [g ukSetView:nil]; [_layer removeFromSuperlayer]; }
- (CALayer *)layer { return _layer; }
- (UIResponder *)nextResponder { return _vc ?: _super; }

/* Geometrie */
- (CGRect)frame { return _layer.frame; }
- (void)ukSized:(CGSize)old { CGSize n = _layer.bounds.size; if (n.width == old.width && n.height == old.height) return; if (_autosub && _subs.count) [self ukResizeSubs:old]; if (_mode == UIViewContentModeRedraw || ([self clkWantsDrawing] && (old.width == 0 || old.height == 0))) [_layer setNeedsDisplay]; [_layer setNeedsLayout]; _solve = YES; if (_maskView) _layer.mask = _maskView.layer; }
- (void)setFrame:(CGRect)f { CGSize o = _layer.bounds.size; f = CGRectStandardize_(f); if (isnan(f.origin.x) || isnan(f.origin.y) || isnan(f.size.width) || isnan(f.size.height)) return; if (CGRectEqualToRect(f, _layer.frame)) return; _layer.frame = f; [self ukSized:o]; }
- (void)ukSetFrameFromSolver:(CGRect)f { CGRect b = _layer.bounds; CGPoint a = _layer.anchorPoint, c = {f.origin.x + f.size.width * a.x, f.origin.y + f.size.height * a.y}; if (!CGPointEqualToPoint(c, _layer.position)) _layer.position = c; if (!CGSizeEqualToSize(b.size, f.size)) { CGSize o = b.size; b.size = f.size; self.bounds = b; (void)o; } }
- (CGRect)bounds { return _layer.bounds; }
- (void)setBounds:(CGRect)b { CGSize o = _layer.bounds.size; if (CGRectEqualToRect(b, _layer.bounds)) return; _layer.bounds = b; [self ukSized:o]; }
- (CGPoint)center { return _layer.position; } - (void)setCenter:(CGPoint)p { _layer.position = p; }
- (CGAffineTransform)transform { return [_layer affineTransform]; } - (void)setTransform:(CGAffineTransform)t { [_layer setAffineTransform:t]; }
- (CATransform3D)transform3D { return _layer.transform; } - (void)setTransform3D:(CATransform3D)t { _layer.transform = t; }
- (CGPoint)anchorPoint { return _layer.anchorPoint; } - (void)setAnchorPoint:(CGPoint)p { _layer.anchorPoint = p; }
- (CGFloat)contentScaleFactor { return _layer.contentsScale; } - (void)setContentScaleFactor:(CGFloat)s { _layer.contentsScale = s; }
- (BOOL)isMultipleTouchEnabled { return _multi; } - (void)setMultipleTouchEnabled:(BOOL)b { _multi = b; } - (BOOL)isExclusiveTouch { return _excl; } - (void)setExclusiveTouch:(BOOL)b { _excl = b; }
- (BOOL)isUserInteractionEnabled { return _user; } - (void)setUserInteractionEnabled:(BOOL)b { _user = b; } - (NSInteger)tag { return _tag; } - (void)setTag:(NSInteger)t { _tag = t; }
- (BOOL)canBecomeFocused { return NO; } - (BOOL)isFocused { return NO; } - (UISemanticContentAttribute)semanticContentAttribute { return _sem; } - (void)setSemanticContentAttribute:(UISemanticContentAttribute)s { _sem = s; }
- (UIUserInterfaceLayoutDirection)effectiveUserInterfaceLayoutDirection { return UIUserInterfaceLayoutDirectionLeftToRight; }
+ (UIUserInterfaceLayoutDirection)userInterfaceLayoutDirectionForSemanticContentAttribute:(UISemanticContentAttribute)a { return 0; }
+ (UIUserInterfaceLayoutDirection)userInterfaceLayoutDirectionForSemanticContentAttribute:(UISemanticContentAttribute)a relativeToLayoutDirection:(UIUserInterfaceLayoutDirection)d { return d; }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    if (!_user || _layer.hidden || _layer.opacity < .01 || ![self pointInside:p withEvent:e]) return nil;
    for (UIView *s in [_subs reverseObjectEnumerator]) { UIView *h = [s hitTest:[s convertPoint:p fromView:self] withEvent:e]; if (h) return h; } return self;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(_layer.bounds, p); }
static CALayer *top_of(UIView *v) { UIView *w = v->_window; if (w) return w->_layer; while (v->_super) v = v->_super; return v->_layer; }
- (CGPoint)convertPoint:(CGPoint)p toView:(UIView *)v { return [_layer convertPoint:p toLayer:v ? v->_layer : top_of(self)]; }
- (CGPoint)convertPoint:(CGPoint)p fromView:(UIView *)v { return [_layer convertPoint:p fromLayer:v ? v->_layer : top_of(self)]; }
- (CGRect)convertRect:(CGRect)r toView:(UIView *)v { return [_layer convertRect:r toLayer:v ? v->_layer : top_of(self)]; }
- (CGRect)convertRect:(CGRect)r fromView:(UIView *)v { return [_layer convertRect:r fromLayer:v ? v->_layer : top_of(self)]; }
- (CGPoint)convertPoint:(CGPoint)p toCoordinateSpace:(id<UICoordinateSpace>)c { return [(id)c isKindOfClass:[UIView class]] ? [self convertPoint:p toView:(UIView *)c] : [self convertPoint:p toView:nil]; }
- (CGPoint)convertPoint:(CGPoint)p fromCoordinateSpace:(id<UICoordinateSpace>)c { return [(id)c isKindOfClass:[UIView class]] ? [self convertPoint:p fromView:(UIView *)c] : [self convertPoint:p fromView:nil]; }
- (CGRect)convertRect:(CGRect)p toCoordinateSpace:(id<UICoordinateSpace>)c { return [(id)c isKindOfClass:[UIView class]] ? [self convertRect:p toView:(UIView *)c] : [self convertRect:p toView:nil]; }
- (CGRect)convertRect:(CGRect)p fromCoordinateSpace:(id<UICoordinateSpace>)c { return [(id)c isKindOfClass:[UIView class]] ? [self convertRect:p fromView:(UIView *)c] : [self convertRect:p fromView:nil]; }
- (id<UICoordinateSpace>)coordinateSpace { return (id)self; }
- (BOOL)autoresizesSubviews { return _autosub; } - (void)setAutoresizesSubviews:(BOOL)b { _autosub = b; } - (UIViewAutoresizing)autoresizingMask { return _mask; } - (void)setAutoresizingMask:(UIViewAutoresizing)m { _mask = m; }
- (CGSize)sizeThatFits:(CGSize)z { return self.bounds.size; }
- (void)sizeToFit { CGSize z = [self sizeThatFits:self.bounds.size]; CGRect f = self.frame; if (CGAffineTransformIsIdentity(self.transform)) { f.size = z; self.frame = f; } else self.bounds = (CGRect){self.bounds.origin, z}; }
static void autosize(double *o, double *s, double old, double now, BOOL a, BOOL w, BOOL b) {
    double d = now - old; int n = a + w + b; if (!n || d == 0) return;
    double e = old - *o - *s, t = (a ? *o : 0) + (w ? *s : 0) + (b ? e : 0);
    if (n == 1) { if (a) *o += d; else if (w) *s += d; return; }
    if (t > 0) { double na = a ? *o + d * *o / t : *o, nw = w ? *s + d * *s / t : *s; *o = na; *s = nw; } else { double p = d / n; if (a) *o += p; if (w) *s += p; }
}
- (void)ukResizeSubs:(CGSize)old {
    CGSize now = self.bounds.size;
    for (UIView *s in [_subs copy]) { if (s->_no || !s->_mask) continue; CGRect f = s.frame; double x = f.origin.x, y = f.origin.y, w = f.size.width, h = f.size.height; UIViewAutoresizing m = s->_mask;
        autosize(&x, &w, old.width, now.width, (m & 1) != 0, (m & 2) != 0, (m & 4) != 0); autosize(&y, &h, old.height, now.height, (m & 8) != 0, (m & 16) != 0, (m & 32) != 0);
        s.frame = CGRectMake(uk_px(x), uk_px(y), fmax(0, w), fmax(0, h)); }
}

/* Baum */
- (UIView *)superview { return _super; } - (NSArray<UIView *> *)subviews { return _subs ? [_subs copy] : @[]; } - (UIWindow *)window { return _window; }
- (void)willRemoveSubview:(UIView *)v {} - (void)didAddSubview:(UIView *)v {} - (void)willMoveToSuperview:(UIView *)v {} - (void)didMoveToSuperview {} - (void)willMoveToWindow:(UIWindow *)w {} - (void)didMoveToWindow {}
- (void)ukSetWindow:(UIWindow *)w {
    if (_window == w) return; [self willMoveToWindow:w]; UIResponder *f = uk_first(); if (!w && f == self) [self resignFirstResponder];
    _window = w; for (UIView *s in [_subs copy]) [s ukSetWindow:w];
    if (w) { if (!_appeared) { _appeared = YES; apply_appearance(self); } [self ukRecolor]; [_layer setNeedsLayout]; }
    [self didMoveToWindow]; [self ukTintChangedSelf];
}
- (void)ukInsert:(UIView *)v at:(NSUInteger)i {
    if (!v || v == self) return; for (UIView *p = self; p; p = p->_super) if (p == v) { NSLog(@"UIView: Zyklus beim Einfügen von %@", v); return; }
    UIView *keep = v, *old = v->_super;
    if (old == self) { NSUInteger k = [_subs indexOfObjectIdenticalTo:v]; [_subs removeObjectAtIndex:k]; if (i > k && i > 0) i--; i = MIN(i, _subs.count); [_subs insertObject:v atIndex:i]; [self ukPlace:v at:i]; return; }
    UIWindow *w = [self isKindOfClass:[UIWindow class]] ? (UIWindow *)self : _window;
    [v willMoveToSuperview:self];
    if (old) { [old willRemoveSubview:v]; [old ukDropConstraints:v]; [old->_subs removeObjectIdenticalTo:v]; v->_super = nil; [old->_layer setNeedsLayout]; }
    if (!_subs) _subs = [NSMutableArray array]; i = MIN(i, _subs.count); [_subs insertObject:keep atIndex:i]; v->_super = self;
    [self ukPlace:v at:i];
    if (v->_window != w) [v ukSetWindow:w];
    [v didMoveToSuperview]; [self didAddSubview:v];
    if (v->_no) [self ukConstraintsChanged]; [v->_layer setNeedsLayout]; [_layer setNeedsLayout];
}
/* Ebene hinter die der nächstniedrigeren Unteransicht: Programme hängen auch eigene Ebenen ein */
- (void)ukPlace:(UIView *)v at:(NSUInteger)i { if (i > 0) [_layer insertSublayer:v->_layer above:_subs[i - 1]->_layer]; else if (_subs.count > 1) [_layer insertSublayer:v->_layer below:_subs[1]->_layer]; else [_layer addSublayer:v->_layer]; }
- (void)addSubview:(UIView *)v { [self ukInsert:v at:_subs.count]; }
- (void)insertSubview:(UIView *)v atIndex:(NSInteger)i { [self ukInsert:v at:MAX(0, i)]; }
- (void)insertSubview:(UIView *)v belowSubview:(UIView *)s { NSUInteger i = s ? [_subs indexOfObjectIdenticalTo:s] : 0; [self ukInsert:v at:!_subs || i == NSNotFound ? _subs.count : i]; }
- (void)insertSubview:(UIView *)v aboveSubview:(UIView *)s { NSUInteger i = s ? [_subs indexOfObjectIdenticalTo:s] : NSNotFound; [self ukInsert:v at:!_subs || i == NSNotFound ? _subs.count : i + 1]; }
- (void)exchangeSubviewAtIndex:(NSInteger)a withSubviewAtIndex:(NSInteger)b { if (a == b) return; UIView *x = _subs[a], *y = _subs[b]; if (a > b) { UIView *t = x; x = y; y = t; NSInteger k = a; a = b; b = k; } [self ukInsert:y at:a]; [self ukInsert:x at:b + 1]; }
- (void)bringSubviewToFront:(UIView *)v { if (v && v->_super == self && _subs.lastObject != v) [self ukInsert:v at:_subs.count]; }
- (void)sendSubviewToBack:(UIView *)v { if (v && v->_super == self && _subs.firstObject != v) [self ukInsert:v at:0]; }
- (void)removeFromSuperview {
    UIView *s = _super, *me = self; if (!s) return;
    [self willMoveToSuperview:nil]; [s willRemoveSubview:me]; [s ukDropConstraints:me];
    [me->_layer removeFromSuperlayer]; [s->_subs removeObjectIdenticalTo:me]; me->_super = nil;
    if (me->_window) [me ukSetWindow:nil];
    [me didMoveToSuperview]; [s->_layer setNeedsLayout];
}
- (BOOL)isDescendantOfView:(UIView *)v { for (UIView *p = self; p; p = p->_super) if (p == v) return YES; return NO; }
- (UIView *)viewWithTag:(NSInteger)t { if (_tag == t) return self; for (UIView *s in _subs) { UIView *r = [s viewWithTag:t]; if (r) return r; } return nil; }
- (UIViewController *)ukController { return _vc; } - (void)ukSetController:(UIViewController *)c { _vc = c; }
- (UIScrollView *)ukEnclosingScroll { for (UIView *p = _super; p; p = p->_super) if ([p isKindOfClass:[UIScrollView class]]) return (UIScrollView *)p; return nil; }

/* Layout */
- (void)setNeedsLayout { [_layer setNeedsLayout]; }
- (void)layoutIfNeeded { UIView *t = self; for (UIView *v = self; v && !(v != self && v->_layer->_clkInLayout); v = v->_super) { [v ukUpdateConstraintsNow]; if (v->_solve) t = v; } if (t != self) [t->_layer setNeedsLayout]; [_layer layoutIfNeeded]; }
- (void)layoutSubviews {}
- (void)layoutSublayersOfLayer:(CALayer *)l {
    if (l != _layer) return;
    [self ukUpdateConstraintsNow];
    UIEdgeInsets s = self.safeAreaInsets; if (!UIEdgeInsetsEqualToEdgeInsets(s, _lastSafe)) { _lastSafe = s; _solve = YES; [self safeAreaInsetsDidChange]; [_vc viewSafeAreaInsetsDidChange]; if (_marginsSafe) [self layoutMarginsDidChange]; for (UIView *c in _subs) [c->_layer setNeedsLayout]; }
    [_vc viewWillLayoutSubviews];
    _solve = NO; if (uk_layout_has(self)) uk_layout_solve(self);
    [self layoutSubviews];
    if (_solve) { _solve = NO; if (uk_layout_has(self)) uk_layout_solve(self); }
    [_vc viewDidLayoutSubviews];
}
- (void)updateConstraints { _needsCons = NO; }
- (void)setNeedsUpdateConstraints { _needsCons = YES; [self ukConstraintsChanged]; }
- (BOOL)needsUpdateConstraints { return _needsCons; }
- (void)ukUpdateConstraintsNow { if (_needsCons) { _needsCons = NO; if (_vc) [_vc updateViewConstraints]; else [self updateConstraints]; _needsCons = NO; } for (UIView *s in [_subs copy]) if (s->_needsCons || s->_no) [s ukUpdateConstraintsNow]; }
- (void)updateConstraintsIfNeeded { [self ukUpdateConstraintsNow]; }
+ (BOOL)requiresConstraintBasedLayout { return NO; }
- (BOOL)translatesAutoresizingMaskIntoConstraints { return !_no; } - (void)setTranslatesAutoresizingMaskIntoConstraints:(BOOL)b { if (_no == !b) return; _no = !b; [self ukConstraintsChanged]; }
- (BOOL)ukUsesSolver { return _no; }
- (void)ukConstraintsChanged { UIView *r = self; if (_guides.count || _subs.count) { _solve = YES; [_layer setNeedsLayout]; } while (r->_super && (r->_no || r == self)) { r = r->_super; if (!r->_no) break; } r->_solve = YES; [r->_layer setNeedsLayout]; }
- (NSMutableArray<NSLayoutConstraint *> *)ukConstraintList { if (!_cons) _cons = [NSMutableArray array]; return _cons; }
- (NSArray<NSLayoutConstraint *> *)constraints { extern NSArray *uk_held(UIView *); return uk_held(self); }
- (void)addConstraint:(NSLayoutConstraint *)c { c.active = YES; } - (void)addConstraints:(NSArray *)a { for (NSLayoutConstraint *c in a) c.active = YES; }
- (void)removeConstraint:(NSLayoutConstraint *)c { c.active = NO; } - (void)removeConstraints:(NSArray *)a { for (NSLayoutConstraint *c in [a copy]) c.active = NO; }
- (void)ukDropConstraints:(UIView *)v { extern void uk_drop(UIView *, UIView *); uk_drop(self, v); }
- (CGFloat)ukWrapWidth { return _wrap; } - (void)ukSetWrapWidth:(CGFloat)w { _wrap = w; }
- (CGFloat)ukBaseline:(BOOL)last { UIView *v = last ? self.viewForLastBaselineLayout : self.viewForFirstBaselineLayout; if (v == self || ![v isDescendantOfView:self]) return 0; CGRect r = [self convertRect:v.bounds fromView:v]; return last ? self.bounds.size.height - CGRectGetMaxY(r) + [v ukBaseline:YES] : r.origin.y + [v ukBaseline:NO]; }
- (UIView *)viewForFirstBaselineLayout { return self; } - (UIView *)viewForLastBaselineLayout { return self; } - (UIView *)viewForBaselineLayout { return self; }
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric); }
- (void)invalidateIntrinsicContentSize { if (_no) [self ukConstraintsChanged]; else if ([_super isKindOfClass:[UIStackView class]]) [_super ukConstraintsChanged]; }
- (UILayoutPriority)contentHuggingPriorityForAxis:(UILayoutConstraintAxis)a { return _hug[a]; } - (void)setContentHuggingPriority:(UILayoutPriority)p forAxis:(UILayoutConstraintAxis)a { _hug[a] = p; [self ukConstraintsChanged]; }
- (UILayoutPriority)contentCompressionResistancePriorityForAxis:(UILayoutConstraintAxis)a { return _comp[a]; } - (void)setContentCompressionResistancePriority:(UILayoutPriority)p forAxis:(UILayoutConstraintAxis)a { _comp[a] = p; [self ukConstraintsChanged]; }
- (CGSize)systemLayoutSizeFittingSize:(CGSize)z { return [self systemLayoutSizeFittingSize:z withHorizontalFittingPriority:UILayoutPriorityFittingSizeLevel verticalFittingPriority:UILayoutPriorityFittingSizeLevel]; }
- (CGSize)systemLayoutSizeFittingSize:(CGSize)z withHorizontalFittingPriority:(UILayoutPriority)h verticalFittingPriority:(UILayoutPriority)v { [self ukUpdateConstraintsNow]; return uk_layout_fit(self, z, h, v); }
- (CGRect)alignmentRectForFrame:(CGRect)f { return f; } - (CGRect)frameForAlignmentRect:(CGRect)f { return f; } - (UIEdgeInsets)alignmentRectInsets { return UIEdgeInsetsZero; }
- (BOOL)hasAmbiguousLayout { return NO; } - (void)exerciseAmbiguityInLayout {} - (NSArray *)constraintsAffectingLayoutForAxis:(UILayoutConstraintAxis)a { return self.constraints; }
#define ANCH(n, T, a) - (T *)n { return ((id (*)(id, SEL, id, NSInteger))objc_msgSend)([T class], @selector(ukItem:attr:), self, a); }
#define ANCHORS ANCH(leadingAnchor, NSLayoutXAxisAnchor, NSLayoutAttributeLeading) ANCH(trailingAnchor, NSLayoutXAxisAnchor, NSLayoutAttributeTrailing) ANCH(leftAnchor, NSLayoutXAxisAnchor, NSLayoutAttributeLeft) ANCH(rightAnchor, NSLayoutXAxisAnchor, NSLayoutAttributeRight) \
    ANCH(topAnchor, NSLayoutYAxisAnchor, NSLayoutAttributeTop) ANCH(bottomAnchor, NSLayoutYAxisAnchor, NSLayoutAttributeBottom) ANCH(widthAnchor, NSLayoutDimension, NSLayoutAttributeWidth) ANCH(heightAnchor, NSLayoutDimension, NSLayoutAttributeHeight) \
    ANCH(centerXAnchor, NSLayoutXAxisAnchor, NSLayoutAttributeCenterX) ANCH(centerYAnchor, NSLayoutYAxisAnchor, NSLayoutAttributeCenterY)
ANCHORS ANCH(firstBaselineAnchor, NSLayoutYAxisAnchor, NSLayoutAttributeFirstBaseline) ANCH(lastBaselineAnchor, NSLayoutYAxisAnchor, NSLayoutAttributeLastBaseline)
- (void)addLayoutGuide:(UILayoutGuide *)g { if (!g || g.owningView == self) return; [g.owningView removeLayoutGuide:g]; if (!_guides) _guides = [NSMutableArray array]; [_guides addObject:g]; [g ukSetOwner:self]; [self ukConstraintsChanged]; }
- (void)removeLayoutGuide:(UILayoutGuide *)g { if (g.owningView != self) return; [g ukSetOwner:nil]; [_guides removeObjectIdenticalTo:g]; }
- (NSArray *)layoutGuides { return _guides ? [_guides copy] : @[]; } - (NSMutableArray *)ukGuides { return _guides; }
static UILayoutGuide *mkguide(UIView *v, Class c, int k) { UILayoutGuide *g = [c new]; g.ukKind = k; [g ukSetOwner:v]; return g; }
- (UILayoutGuide *)safeAreaLayoutGuide { return _safeG ?: (_safeG = mkguide(self, [UILayoutGuide class], 1)); }
- (UILayoutGuide *)layoutMarginsGuide { return _marG ?: (_marG = mkguide(self, [UILayoutGuide class], 2)); }
- (UILayoutGuide *)readableContentGuide { return _readG ?: (_readG = mkguide(self, [UILayoutGuide class], 3)); }
- (UIKeyboardLayoutGuide *)keyboardLayoutGuide { return _keyG ?: (_keyG = (id)mkguide(self, [UIKeyboardLayoutGuide class], 6)); }
- (UIEdgeInsets)ukExtraSafeArea { return UIEdgeInsetsZero; }
- (UIEdgeInsets)safeAreaInsets {
    UIEdgeInsets e = {0, 0, 0, 0}; UIView *s = _super;
    if (s) { UIEdgeInsets p = s.safeAreaInsets; if (p.top || p.left || p.bottom || p.right) { CGRect f = _layer.frame, b = s->_layer.bounds; f.origin.x -= b.origin.x; f.origin.y -= b.origin.y;
        e = UIEdgeInsetsMake(p.top > 0 ? fmax(0, p.top - f.origin.y) : 0, p.left > 0 ? fmax(0, p.left - f.origin.x) : 0, p.bottom > 0 ? fmax(0, p.bottom - (b.size.height - CGRectGetMaxY(f))) : 0, p.right > 0 ? fmax(0, p.right - (b.size.width - CGRectGetMaxX(f))) : 0);
        if (e.top > f.size.height || e.bottom > f.size.height) { e.top = fmin(e.top, f.size.height); e.bottom = fmin(e.bottom, f.size.height); } } }
    UIEdgeInsets x = _vc ? [_vc ukBarInsets] : [self ukExtraSafeArea]; e.top += x.top; e.left += x.left; e.bottom += x.bottom; e.right += x.right; return e;
}
- (void)safeAreaInsetsDidChange {} - (void)layoutMarginsDidChange {} - (void)ukSuperSafeAreaChanged { [_layer setNeedsLayout]; }
- (UIEdgeInsets)layoutMargins {
    UIEdgeInsets m = _margins; if (_vc && !_marginsSet) m = UIEdgeInsetsMake(0, 16, 0, 16);
    if (_preserve && _super) { UIEdgeInsets p = _super.layoutMargins; CGRect f = _layer.frame; m.left = fmax(m.left, p.left - f.origin.x); m.right = fmax(m.right, p.right - (_super.bounds.size.width - CGRectGetMaxX(f))); }
    if (_marginsSafe) { UIEdgeInsets s = self.safeAreaInsets; m.top += s.top; m.left += s.left; m.bottom += s.bottom; m.right += s.right; } return m;
}
- (void)setLayoutMargins:(UIEdgeInsets)m { _margins = m; _marginsSet = YES; [self layoutMarginsDidChange]; [self ukConstraintsChanged]; [_layer setNeedsLayout]; _solve = YES; }
- (NSDirectionalEdgeInsets)directionalLayoutMargins { UIEdgeInsets m = self.layoutMargins; return NSDirectionalEdgeInsetsMake(m.top, m.left, m.bottom, m.right); }
- (void)setDirectionalLayoutMargins:(NSDirectionalEdgeInsets)m { self.layoutMargins = UIEdgeInsetsMake(m.top, m.leading, m.bottom, m.trailing); }
- (BOOL)preservesSuperviewLayoutMargins { return _preserve; } - (void)setPreservesSuperviewLayoutMargins:(BOOL)b { _preserve = b; _solve = YES; [_layer setNeedsLayout]; }
- (BOOL)insetsLayoutMarginsFromSafeArea { return _marginsSafe; } - (void)setInsetsLayoutMarginsFromSafeArea:(BOOL)b { _marginsSafe = b; }

/* Zeichnen */
- (BOOL)ukDrawsSelf { return NO; }
- (BOOL)clkWantsDrawing { static IMP base; if (!base) base = class_getMethodImplementation([UIView class], @selector(drawRect:)); return [self ukDrawsSelf] || class_getMethodImplementation(object_getClass(self), @selector(drawRect:)) != base; }
- (void)drawRect:(CGRect)r {}
- (void)drawLayer:(CALayer *)l inContext:(CGContextRef)c { UIGraphicsPushContext(c); uk_with_traits(self.traitCollection, ^{ [[UIColor blackColor] set]; [self drawRect:self.bounds]; }); UIGraphicsPopContext(); }
- (void)setNeedsDisplay { [_layer setNeedsDisplay]; } - (void)setNeedsDisplayInRect:(CGRect)r { [_layer setNeedsDisplay]; }
- (BOOL)clipsToBounds { return _layer.masksToBounds; } - (void)setClipsToBounds:(BOOL)b { _layer.masksToBounds = b; }
- (UIColor *)backgroundColor { return _bg; }
- (void)ukApplyBackground { UIImage *p = _bg.ukPattern; if (p) { _layer.backgroundColor = NULL; [self ukPatternLayer:p]; return; } if (!_bg) { _layer.backgroundColor = NULL; return; } if (!_bg.ukDynamic) _layer.backgroundColor = _bg.CGColor; else uk_with_traits(self.traitCollection, ^{ self->_layer.backgroundColor = self->_bg.CGColor; }); }
- (void)ukPatternLayer:(UIImage *)p { CGSize z = self.bounds.size; if (z.width < 1 || z.height < 1) return; UIGraphicsBeginImageContextWithOptions(z, NO, 0); [p drawAsPatternInRect:self.bounds]; UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); _layer.contents = (__bridge id)i.CGImage; }
- (void)setBackgroundColor:(UIColor *)c { _bg = c; [self ukApplyBackground]; }
- (CGFloat)alpha { return _layer.opacity; } - (void)setAlpha:(CGFloat)a { _layer.opacity = a; } - (BOOL)isOpaque { return _layer.opaque; } - (void)setOpaque:(BOOL)b { _layer.opaque = b; }
- (BOOL)clearsContextBeforeDrawing { return YES; } - (void)setClearsContextBeforeDrawing:(BOOL)b {}
- (BOOL)isHidden { return _layer.hidden; } - (void)setHidden:(BOOL)b { if (_layer.hidden == b) return; _layer.hidden = b; if ([_super isKindOfClass:[UIStackView class]]) [_super ukConstraintsChanged]; }
- (UIViewContentMode)contentMode { return _mode; }
- (void)setContentMode:(UIViewContentMode)m { _mode = m; static NSString *g[13]; if (!g[1]) { g[0] = g[3] = kCAGravityResize; g[1] = kCAGravityResizeAspect; g[2] = kCAGravityResizeAspectFill; g[4] = kCAGravityCenter; g[5] = kCAGravityBottom; g[6] = kCAGravityTop; g[7] = kCAGravityLeft; g[8] = kCAGravityRight; g[9] = kCAGravityBottomLeft; g[10] = kCAGravityBottomRight; g[11] = kCAGravityTopLeft; g[12] = kCAGravityTopRight; } if (m >= 0 && m < 13) _layer.contentsGravity = g[m]; }
- (CGRect)contentStretch { return CGRectMake(0, 0, 1, 1); } - (void)setContentStretch:(CGRect)r {}
- (UIView *)maskView { return _maskView; } - (void)setMaskView:(UIView *)m { _maskView = m; _layer.mask = m.layer; }
- (UICornerConfiguration *)cornerConfiguration { return nil; } - (void)setCornerConfiguration:(UICornerConfiguration *)c {}
- (UIColor *)tintColor { for (UIView *v = self; v; v = v->_super) if (v->_tint) return v->_tint; UIWindow *w = _window; (void)w; static UIColor *acc; static BOOL known; if (!known) { known = YES; acc = [UIColor colorNamed:[NSBundle mainBundle].infoDictionary[@"NSAccentColorName"] ?: @"AccentColor"]; } return acc ?: [UIColor systemBlueColor]; }
- (void)setTintColor:(UIColor *)c { _tint = c; [self ukTintChanged]; }
- (void)ukTintChanged { [self ukTintChangedSelf]; for (UIView *s in [_subs copy]) if (!s->_tint) [s ukTintChanged]; }
- (void)ukTintChangedSelf { [self tintColorDidChange]; } - (void)tintColorDidChange {}
- (UIViewTintAdjustmentMode)tintAdjustmentMode { return UIViewTintAdjustmentModeNormal; } - (void)setTintAdjustmentMode:(UIViewTintAdjustmentMode)m {}

/* Traits */
- (UITraitCollection *)traitCollection {
    UITraitCollection *t = _super ? _super.traitCollection : [UITraitCollection currentTraitCollection]; UIUserInterfaceStyle s = _style ?: _vc.overrideUserInterfaceStyle;
    UITraitCollection *o = [_vc.parentViewController overrideTraitCollectionForChildViewController:_vc]; if (o) t = [UITraitCollection traitCollectionWithTraitsFromCollections:@[t, o]];
    return s && s != t.userInterfaceStyle ? [t ukWith:@"style" value:@(s)] : t;
}
- (UIUserInterfaceStyle)overrideUserInterfaceStyle { return _style; } - (void)setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)s { if (s == _style) return; UITraitCollection *o = self.traitCollection; _style = s; [self ukTraitsChanged:o]; }
- (void)traitCollectionDidChange:(UITraitCollection *)o {}
- (void)ukRecolor { if (_bg.ukDynamic) [self ukApplyBackground]; }
- (void)ukTraitsChanged:(UITraitCollection *)o {
    [self ukRecolor]; if ([self clkWantsDrawing]) [_layer setNeedsDisplay];
    uk_with_traits(self.traitCollection, ^{ [self traitCollectionDidChange:o]; [self->_vc traitCollectionDidChange:o]; for (NSArray *u in [self->_updaters copy]) { if (u.count == 3) ((void (^)(id, id))u[2])(self, o); } [self tintColorDidChange]; });
    for (UIView *s in [_subs copy]) [s ukTraitsChanged:o]; [_layer setNeedsLayout];
}
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray *)t withHandler:(void (^)(id, UITraitCollection *))h { NSArray *r = @[t, @1, [h copy]]; if (!_updaters) _updaters = [NSMutableArray array]; [_updaters addObject:r]; return (id)r; }
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray *)t withAction:(SEL)a { return [self registerForTraitChanges:t withTarget:self action:a]; }
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray *)t withTarget:(id)x action:(SEL)a { __weak id w = x; return [self registerForTraitChanges:t withHandler:^(id s, UITraitCollection *o) { id k = w; if (k) ((void (*)(id, SEL, id, id))objc_msgSend)(k, a, s, o); }]; }
- (void)unregisterForTraitChanges:(id)r { [_updaters removeObjectIdenticalTo:r]; }
- (id)traitOverrides { return nil; } - (void)updateTraitsIfNeeded {} - (void)setNeedsUpdateProperties { _needsUpd = YES; [_layer setNeedsLayout]; } - (void)updateProperties {} - (void)updatePropertiesIfNeeded {}

/* Gesten, Interaktionen */
- (NSArray *)gestureRecognizers { return _gestures ? [_gestures copy] : @[]; } - (void)setGestureRecognizers:(NSArray *)a { for (UIGestureRecognizer *g in [_gestures copy]) [self removeGestureRecognizer:g]; for (UIGestureRecognizer *g in a) [self addGestureRecognizer:g]; }
- (void)addGestureRecognizer:(UIGestureRecognizer *)g { if (!g) return; [g.view removeGestureRecognizer:g]; if (!_gestures) _gestures = [NSMutableArray array]; [_gestures addObject:g]; [g ukSetView:self]; }
- (void)removeGestureRecognizer:(UIGestureRecognizer *)g { if (g.view != self) return; [g ukSetView:nil]; [_gestures removeObjectIdenticalTo:g]; }
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { return YES; }
- (NSArray *)interactions { return _inter ? [_inter copy] : @[]; } - (void)setInteractions:(NSArray *)a { for (id i in [_inter copy]) [self removeInteraction:i]; for (id i in a) [self addInteraction:i]; }
- (void)addInteraction:(id<UIInteraction>)i { if (!i) return; if (!_inter) _inter = [NSMutableArray array]; if ([i respondsToSelector:@selector(willMoveToView:)]) [i willMoveToView:self]; [_inter addObject:i]; if ([i respondsToSelector:@selector(didMoveToView:)]) [i didMoveToView:self]; }
- (void)removeInteraction:(id<UIInteraction>)i { if ([_inter indexOfObjectIdenticalTo:i] == NSNotFound) return; if ([i respondsToSelector:@selector(willMoveToView:)]) [i willMoveToView:nil]; [_inter removeObjectIdenticalTo:i]; if ([i respondsToSelector:@selector(didMoveToView:)]) [i didMoveToView:nil]; }
- (NSArray *)motionEffects { return @[]; } - (void)setMotionEffects:(NSArray *)a {} - (void)addMotionEffect:(id)e {} - (void)removeMotionEffect:(id)e {}
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)a { return [self resizableSnapshotViewFromRect:self.bounds afterScreenUpdates:a withCapInsets:UIEdgeInsetsZero]; }
- (UIView *)resizableSnapshotViewFromRect:(CGRect)r afterScreenUpdates:(BOOL)a withCapInsets:(UIEdgeInsets)i { UIGraphicsBeginImageContextWithOptions(r.size, NO, 0); CGContextRef c = UIGraphicsGetCurrentContext(); CGContextTranslateCTM(c, -r.origin.x, -r.origin.y); [_layer renderInContext:c]; UIImageView *v = [[UIImageView alloc] initWithImage:UIGraphicsGetImageFromCurrentImageContext()]; UIGraphicsEndImageContext(); v.frame = r; return v; }
- (BOOL)drawViewHierarchyInRect:(CGRect)r afterScreenUpdates:(BOOL)a { CGContextRef c = UIGraphicsGetCurrentContext(); CGSize z = self.bounds.size; if (!c || z.width <= 0 || z.height <= 0) return NO; CGContextSaveGState(c); CGContextTranslateCTM(c, r.origin.x, r.origin.y); CGContextScaleCTM(c, r.size.width / z.width, r.size.height / z.height); [_layer renderInContext:c]; CGContextRestoreGState(c); return YES; }
- (UIViewPrintFormatter *)viewPrintFormatter { return nil; }
- (BOOL)endEditing:(BOOL)f { UIResponder *r = uk_first(); if ([r isKindOfClass:[UIView class]] && [(UIView *)r isDescendantOfView:self]) return [r resignFirstResponder]; return NO; }
- (id<UIFocusEnvironment>)parentFocusEnvironment { return (id)_super; } - (NSArray *)preferredFocusEnvironments { return @[]; } - (void)setNeedsFocusUpdate {} - (void)updateFocusIfNeeded {} - (BOOL)shouldUpdateFocusInContext:(id)c { return YES; } - (void)didUpdateFocusInContext:(id)c withAnimationCoordinator:(id)a {}
/* Aussehen */
+ (instancetype)appearance { return proxy(self, nil); } + (instancetype)appearanceWhenContainedIn:(Class)c, ... { return proxy(self, c ? @[c] : nil); }
+ (instancetype)appearanceWhenContainedInInstancesOfClasses:(NSArray *)a { return proxy(self, a); }
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)t { return proxy(self, nil); } + (instancetype)appearanceForTraitCollection:(UITraitCollection *)t whenContainedInInstancesOfClasses:(NSArray *)a { return proxy(self, a); }
- (id<CAAction>)actionForLayer:(CALayer *)l forKey:(NSString *)k { return action(l, k); }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; frame = %@>", NSStringFromClass([self class]), self, NSStringFromCGRect(self.frame)]; }
- (NSString *)recursiveDescription { NSMutableString *m = [NSMutableString string]; [self ukDump:m depth:0]; return m; }
- (void)ukDump:(NSMutableString *)m depth:(int)d { for (int i = 0; i < d; i++) [m appendString:@"   | "]; [m appendFormat:@"%@%@\n", self.description, _no ? @" AL" : @""]; for (UIView *s in _subs) [s ukDump:m depth:d + 1]; }

/* UIView-Animation */
+ (void)animateWithDuration:(NSTimeInterval)d animations:(void (^)(void))a { [self animateWithDuration:d delay:0 options:0 animations:a completion:nil]; }
+ (void)animateWithDuration:(NSTimeInterval)d animations:(void (^)(void))a completion:(void (^)(BOOL))c { [self animateWithDuration:d delay:0 options:0 animations:a completion:c]; }
+ (void)animateWithDuration:(NSTimeInterval)d delay:(NSTimeInterval)w options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c { run((UKAnim){.dur = d, .delay = w, .opt = o}, a, c); }
+ (void)animateWithDuration:(NSTimeInterval)d delay:(NSTimeInterval)w usingSpringWithDamping:(CGFloat)z initialSpringVelocity:(CGFloat)v options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c { run((UKAnim){.dur = d, .delay = w, .opt = o, .spring = YES, .damping = z, .velocity = v}, a, c); }
+ (void)animateWithSpringDuration:(NSTimeInterval)d bounce:(CGFloat)b initialSpringVelocity:(CGFloat)v delay:(NSTimeInterval)w options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c { run((UKAnim){.dur = d * 1.6, .delay = w, .opt = o, .spring = YES, .damping = 1 - b, .velocity = v}, a, c); }
+ (void)performWithoutAnimation:(void (^)(void))a { uk_no_anim++; a(); uk_no_anim--; }
+ (void)modifyAnimationsWithRepeatCount:(CGFloat)n autoreverses:(BOOL)r animations:(void (^)(void))a { a(); }
+ (void)performSystemAnimation:(UISystemAnimation)s onViews:(NSArray<UIView *> *)v options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c { run((UKAnim){.dur = .3, .opt = o}, ^{ for (UIView *x in v) x.alpha = 0; if (a) a(); }, ^(BOOL f) { for (UIView *x in v) [x removeFromSuperview]; if (c) c(f); }); }
+ (void)animateKeyframesWithDuration:(NSTimeInterval)d delay:(NSTimeInterval)w options:(UIViewKeyframeAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c { run((UKAnim){.dur = d, .delay = w, .opt = o | UIViewAnimationOptionCurveLinear, .key = YES, .kstart = 0, .kdur = 1}, a, c); }
+ (void)addKeyframeWithRelativeStartTime:(double)s relativeDuration:(double)d animations:(void (^)(void))a { UKAnim *g = g_anim; if (!g) { a(); return; } double os = g->kstart, od = g->kdur; g->kstart = s; g->kdur = d; a(); g->kstart = os; g->kdur = od; }
+ (void)transitionWithView:(UIView *)v duration:(NSTimeInterval)d options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(BOOL))c {
    if (d <= 0 || !(o >> 20 & 7)) { run((UKAnim){.dur = d, .opt = o}, a, c); return; }
    CATransition *t = [CATransition animation]; t.type = kCATransitionFade; t.duration = d; t.timingFunction = curve(o);
    [CATransaction begin]; if (c) [CATransaction setCompletionBlock:^{ c(YES); }]; [v.layer addAnimation:t forKey:kCATransition]; if (a) { if (o & UIViewAnimationOptionAllowAnimatedContent) a(); else [self performWithoutAnimation:a]; } [CATransaction commit];
}
+ (void)transitionFromView:(UIView *)f toView:(UIView *)t duration:(NSTimeInterval)d options:(UIViewAnimationOptions)o completion:(void (^)(BOOL))c { UIView *s = f.superview; [self transitionWithView:s duration:d options:o animations:^{ if (o & UIViewAnimationOptionShowHideTransitionViews) { f.hidden = YES; t.hidden = NO; } else { t.frame = f.frame; [s insertSubview:t aboveSubview:f]; [f removeFromSuperview]; } } completion:c]; }
+ (NSTimeInterval)inheritedAnimationDuration { return g_anim ? g_anim->dur : 0; } + (BOOL)areAnimationsEnabled { return g_enabled && !uk_no_anim; } + (void)setAnimationsEnabled:(BOOL)b { g_enabled = b; }
/* alte Form beginAnimations/commitAnimations */
static UKAnim g_old; static __weak id g_od; static SEL g_os, g_ow; static NSString *g_oid; static void *g_octx; static BOOL g_oon;
+ (void)beginAnimations:(NSString *)i context:(void *)c { g_old = (UKAnim){.dur = .2, .up = g_anim}; g_oid = i; g_octx = c; g_od = nil; g_os = NULL; g_oon = YES; g_anim = &g_old; [CATransaction begin]; }
+ (void)commitAnimations { if (!g_oon) return; id d = g_od; SEL s = g_os; NSString *i = g_oid; void *c = g_octx; if (d && s) [CATransaction setCompletionBlock:^{ if ([d respondsToSelector:s]) ((void (*)(id, SEL, id, id, void *))objc_msgSend)(d, s, i, @YES, c); }]; g_oon = NO; g_anim = g_old.up; [CATransaction commit]; }
+ (void)setAnimationDelegate:(id)d { g_od = d; } + (void)setAnimationWillStartSelector:(SEL)s { g_ow = s; } + (void)setAnimationDidStopSelector:(SEL)s { g_os = s; }
+ (void)setAnimationDuration:(NSTimeInterval)d { g_old.dur = d; } + (void)setAnimationDelay:(NSTimeInterval)d { g_old.delay = d; } + (void)setAnimationStartDate:(NSDate *)d {} + (void)setAnimationCurve:(UIViewAnimationCurve)c { g_old.opt = (g_old.opt & ~(7 << 16)) | (UIViewAnimationOptions)c << 16; }
+ (void)setAnimationRepeatCount:(float)n { if (n > 1) g_old.opt |= UIViewAnimationOptionRepeat; } + (void)setAnimationRepeatAutoreverses:(BOOL)b { if (b) g_old.opt |= UIViewAnimationOptionAutoreverse; } + (void)setAnimationBeginsFromCurrentState:(BOOL)b {} + (void)setAnimationTransition:(UIViewAnimationTransition)t forView:(UIView *)v cache:(BOOL)c {}

/* Bedienungshilfen: gespeichert, damit Programme sie lesen können */
- (NSString *)accessibilityIdentifier { return _axi; } - (void)setAccessibilityIdentifier:(NSString *)s { _axi = [s copy]; }
- (NSString *)accessibilityLabel { return _axl; } - (void)setAccessibilityLabel:(NSString *)s { _axl = [s copy]; }
- (NSString *)accessibilityHint { return _axh; } - (void)setAccessibilityHint:(NSString *)s { _axh = [s copy]; }
- (NSString *)accessibilityValue { return _axv; } - (void)setAccessibilityValue:(NSString *)s { _axv = [s copy]; }
@end
@implementation UILayoutGuide (UKAnchors) ANCHORS @end

#pragma mark - UIViewPropertyAnimator

@implementation UICubicTimingParameters { CGPoint _a, _b; UIViewAnimationCurve _c; }
- (instancetype)init { return [self initWithAnimationCurve:7]; } - (instancetype)initWithAnimationCurve:(UIViewAnimationCurve)c { if ((self = [super init])) { _c = c; _a = CGPointMake(.25, .1); _b = CGPointMake(.25, 1); } return self; }
- (instancetype)initWithControlPoint1:(CGPoint)a controlPoint2:(CGPoint)b { if ((self = [super init])) { _a = a; _b = b; _c = -1; } return self; } - (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {}
- (UIViewAnimationCurve)animationCurve { return _c; } - (CGPoint)controlPoint1 { return _a; } - (CGPoint)controlPoint2 { return _b; } - (id)copyWithZone:(NSZone *)z { return self; } - (UITimingCurveType)timingCurveType { return UITimingCurveTypeCubic; } - (UICubicTimingParameters *)cubicTimingParameters { return self; } - (UISpringTimingParameters *)springTimingParameters { return nil; }
@end
@implementation UISpringTimingParameters { @public double _z, _m, _k, _d; CGVector _v; BOOL _phys; }
- (instancetype)init { return [self initWithDampingRatio:1]; } - (instancetype)initWithDampingRatio:(CGFloat)z { return [self initWithDampingRatio:z initialVelocity:CGVectorMake(0, 0)]; } - (instancetype)initWithDampingRatio:(CGFloat)z initialVelocity:(CGVector)v { if ((self = [super init])) { _z = z; _v = v; } return self; }
- (instancetype)initWithMass:(CGFloat)m stiffness:(CGFloat)k damping:(CGFloat)d initialVelocity:(CGVector)v { if ((self = [super init])) { _m = m; _k = k; _d = d; _v = v; _phys = YES; } return self; } - (instancetype)initWithDuration:(NSTimeInterval)t bounce:(CGFloat)b { return [self initWithDampingRatio:1 - b]; } - (instancetype)initWithDuration:(NSTimeInterval)t bounce:(CGFloat)b initialVelocity:(CGVector)v { return [self initWithDampingRatio:1 - b initialVelocity:v]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {} - (CGVector)initialVelocity { return _v; } - (id)copyWithZone:(NSZone *)z { return self; } - (UITimingCurveType)timingCurveType { return UITimingCurveTypeSpring; } - (UICubicTimingParameters *)cubicTimingParameters { return nil; } - (UISpringTimingParameters *)springTimingParameters { return self; }
@end
@implementation UIViewPropertyAnimator { NSMutableArray *_anims, *_dones, *_rec; id<UITimingCurveProvider> _t; NSTimeInterval _d, _delay; UIViewAnimatingState _st; BOOL _run, _rev; CGFloat _frac; int _gen; }
- (instancetype)initWithDuration:(NSTimeInterval)d timingParameters:(id<UITimingCurveProvider>)t { if ((self = [super init])) { _d = d; _t = t; _anims = [NSMutableArray array]; _dones = [NSMutableArray array]; _interruptible = _userInteractionEnabled = YES; } return self; }
- (instancetype)init { return [self initWithDuration:0 timingParameters:[UICubicTimingParameters new]]; }
- (instancetype)initWithDuration:(NSTimeInterval)d curve:(UIViewAnimationCurve)c animations:(void (^)(void))a { if ((self = [self initWithDuration:d timingParameters:[[UICubicTimingParameters alloc] initWithAnimationCurve:c]]) && a) [self addAnimations:a]; return self; }
- (instancetype)initWithDuration:(NSTimeInterval)d controlPoint1:(CGPoint)p controlPoint2:(CGPoint)q animations:(void (^)(void))a { if ((self = [self initWithDuration:d timingParameters:[[UICubicTimingParameters alloc] initWithControlPoint1:p controlPoint2:q]]) && a) [self addAnimations:a]; return self; }
- (instancetype)initWithDuration:(NSTimeInterval)d dampingRatio:(CGFloat)z animations:(void (^)(void))a { if ((self = [self initWithDuration:d timingParameters:[[UISpringTimingParameters alloc] initWithDampingRatio:z]]) && a) [self addAnimations:a]; return self; }
+ (instancetype)runningPropertyAnimatorWithDuration:(NSTimeInterval)d delay:(NSTimeInterval)w options:(UIViewAnimationOptions)o animations:(void (^)(void))a completion:(void (^)(UIViewAnimatingPosition))c { UIViewPropertyAnimator *p = [[self alloc] initWithDuration:d curve:o >> 16 & 7 animations:a]; if (c) [p addCompletion:c]; [p startAnimationAfterDelay:w]; return p; }
- (void)addAnimations:(void (^)(void))a { [_anims addObject:[a copy]]; if (_st == UIViewAnimatingStateActive) { NSArray *k = [_anims copy]; [_anims removeAllObjects]; [self ukRun:k]; } } - (void)addAnimations:(void (^)(void))a delayFactor:(CGFloat)f { [self addAnimations:a]; } - (void)addCompletion:(void (^)(UIViewAnimatingPosition))c { [_dones addObject:[c copy]]; }
- (void)ukRun:(NSArray *)blocks {
    UISpringTimingParameters *s = _t.springTimingParameters; UICubicTimingParameters *c = _t.cubicTimingParameters; UKAnim a = {.dur = _d, .delay = _delay, .opt = UIViewAnimationOptionOverrideInheritedDuration};
    if (s) { if (s->_phys) { a.phys = YES; a.mass = s->_m; a.stiff = s->_k; a.damping = s->_d; if (a.dur <= 0) a.dur = .5; } else { a.spring = YES; a.damping = s->_z; } a.velocity = fmax(fabs(s->_v.dx), fabs(s->_v.dy)); }
    CAMediaTimingFunction *tf = nil; if (c) { if ((int)c.animationCurve >= 0) a.opt |= (UIViewAnimationOptions)c.animationCurve << 16; else tf = [CAMediaTimingFunction functionWithControlPoints:c.controlPoint1.x :c.controlPoint1.y :c.controlPoint2.x :c.controlPoint2.y]; } a.tf = tf;
    if (!_rec) _rec = [NSMutableArray array]; a.rec = _rec; int g = ++_gen;
    run(a, ^{ for (void (^b)(void) in blocks) b(); }, ^(BOOL f) { if (g == self->_gen && self->_run) [self ukFinish:UIViewAnimatingPositionEnd]; });
}
- (void)ukFinish:(UIViewAnimatingPosition)p { _run = NO; _st = UIViewAnimatingStateInactive; NSArray *d = [_dones copy]; [_dones removeAllObjects]; [_rec removeAllObjects]; for (void (^b)(UIViewAnimatingPosition) in d) b(p); }
- (void)startAnimation { [self startAnimationAfterDelay:0]; } - (void)startAnimationAfterDelay:(NSTimeInterval)w { if (_run) return; _delay = w; _run = YES; _st = UIViewAnimatingStateActive; NSArray *k = [_anims copy]; [_anims removeAllObjects]; [self ukRun:k]; }
- (void)pauseAnimation { if (!_run && _st == UIViewAnimatingStateInactive) { _st = UIViewAnimatingStateActive; } _run = NO; } - (void)continueAnimationWithTimingParameters:(id)t durationFactor:(CGFloat)f { if (_anims.count) { _st = UIViewAnimatingStateInactive; [self startAnimation]; } else { _run = YES; [self ukFinish:_rev ? UIViewAnimatingPositionStart : UIViewAnimatingPositionEnd]; } }
- (void)stopAnimation:(BOOL)w { _gen++; for (NSArray *r in [_rec copy]) { CALayer *l = r[0]; if ([l animationForKey:r[1]]) { id v = [(CALayer *)l.presentationLayer valueForKey:r[1]]; [l removeAnimationForKey:r[1]]; uk_no_anim++; [l setValue:v forKey:r[1]]; uk_no_anim--; } } _run = NO; _st = w ? UIViewAnimatingStateInactive : UIViewAnimatingStateStopped; if (w) { [_dones removeAllObjects]; [_rec removeAllObjects]; } } - (void)finishAnimationAtPosition:(UIViewAnimatingPosition)p { [self ukFinish:p]; }
- (id<UITimingCurveProvider>)timingParameters { return _t; } - (NSTimeInterval)duration { return _d; } - (NSTimeInterval)delay { return _delay; } - (UIViewAnimatingState)state { return _st; } - (BOOL)isRunning { return _run; } - (BOOL)isReversed { return _rev; } - (void)setReversed:(BOOL)r { _rev = r; } - (CGFloat)fractionComplete { return _frac; } - (void)setFractionComplete:(CGFloat)f { _frac = f; }
- (id)copyWithZone:(NSZone *)z { return [[UIViewPropertyAnimator alloc] initWithDuration:_d timingParameters:_t]; }
@end

#pragma mark - Bildansicht, Effekte

@implementation UIImageView { UIImage *_img, *_himg; BOOL _hl; NSTimer *_timer; NSUInteger _frame; UIImageSymbolConfiguration *_cfg; } @dynamic tintColor;
- (instancetype)initWithImage:(UIImage *)i { return [self initWithImage:i highlightedImage:nil]; }
- (instancetype)initWithImage:(UIImage *)i highlightedImage:(UIImage *)h { if ((self = [super initWithFrame:(CGRect){CGPointZero, i.size}])) { self.userInteractionEnabled = NO; _himg = h; self.image = i; } return self; }
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) self.userInteractionEnabled = NO; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { UIImage *i = [c decodeObjectForKey:@"UIImage"]; _himg = [c decodeObjectForKey:@"UIHighlightedImage"]; if ([i isKindOfClass:[UIImage class]]) self.image = i; } return self; }
- (UIImage *)image { return _img; } - (UIImage *)highlightedImage { return _himg; } - (void)setHighlightedImage:(UIImage *)i { _himg = i; if (_hl) [self ukShow]; } - (BOOL)isHighlighted { return _hl; } - (void)setHighlighted:(BOOL)b { if (b == _hl) return; _hl = b; if (_himg) [self ukShow]; }
- (UIImageSymbolConfiguration *)preferredSymbolConfiguration { return _cfg; } - (void)setPreferredSymbolConfiguration:(UIImageSymbolConfiguration *)c { _cfg = c; if (_img.isSymbolImage) { _img = [_img imageByApplyingSymbolConfiguration:c]; [self ukShow]; [self invalidateIntrinsicContentSize]; } }
- (UIImageDynamicRange)preferredImageDynamicRange { return UIImageDynamicRangeStandard; } - (void)setPreferredImageDynamicRange:(UIImageDynamicRange)r {} - (UIImageDynamicRange)imageDynamicRange { return UIImageDynamicRangeStandard; }
- (void)setImage:(UIImage *)i { if (i == _img) return; CGSize o = _img.size; if (_cfg && i.isSymbolImage) i = [i imageByApplyingSymbolConfiguration:_cfg]; _img = i; [self ukShow]; if (!CGSizeEqualToSize(o, i.size)) [self invalidateIntrinsicContentSize]; if (i.images.count) { self.animationImages = i.images; self.animationDuration = i.duration; [self startAnimating]; } }
- (void)ukShow {
    UIImage *i = _hl && _himg ? _himg : _img; CALayer *l = self.layer; UITraitCollection *t = self.traitCollection; if (i.imageAsset) i = [i.imageAsset imageWithTraitCollection:t] ?: i;
    UIEdgeInsets c = i.capInsets; CGSize z = i.size; if (i.imageOrientation != UIImageOrientationUp) { UIGraphicsBeginImageContextWithOptions(z, NO, i.scale); [i drawAtPoint:CGPointZero]; i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
    BOOL cap = c.top || c.left || c.bottom || c.right; l.contentsCenter = cap && z.width > 0 && z.height > 0 ? CGRectMake(c.left / z.width, c.top / z.height, fmax(0, 1 - (c.left + c.right) / z.width), fmax(0, 1 - (c.top + c.bottom) / z.height)) : CGRectMake(0, 0, 1, 1);
    l.contentsScale = i ? i.scale : clkhost_scale(); id tint = i && [i ukIsTemplate:i.isSymbolImage] ? (__bridge id)[self.tintColor resolvedColorWithTraitCollection:t].CGColor : nil;
    if ([l valueForKey:@"clkTint"] != tint) [l setValue:tint forKey:@"clkTint"]; l.contents = (__bridge id)i.CGImage;
}
- (void)tintColorDidChange { if (_img && [_img ukIsTemplate:_img.isSymbolImage]) [self ukShow]; }
- (void)ukTraitsChanged:(UITraitCollection *)o { [super ukTraitsChanged:o]; if (_img) [self ukShow]; }
- (void)didMoveToWindow { [super didMoveToWindow]; if (self.window && _img) [self ukShow]; if (!self.window) [self ukTimer:NO]; else if (self.isAnimating) [self ukTimer:YES]; }
- (CGSize)intrinsicContentSize { return _img ? _img.size : CGSizeMake(-1, -1); } - (CGSize)sizeThatFits:(CGSize)z { return _img ? _img.size : CGSizeZero; }
@synthesize animating = _anim;
- (BOOL)isAnimating { return _anim; }
- (void)ukTimer:(BOOL)on { [_timer invalidate]; _timer = nil; if (!on || !_animationImages.count || !self.window) return; double d = _animationDuration > 0 ? _animationDuration : _animationImages.count / 30.; __weak UIImageView *w = self; _timer = [NSTimer scheduledTimerWithTimeInterval:d / _animationImages.count repeats:YES block:^(NSTimer *t) { UIImageView *s = w; if (!s) { [t invalidate]; return; } s->_frame++; NSUInteger n = s->_animationImages.count; if (!n) return; if (s->_animationRepeatCount > 0 && s->_frame >= n * s->_animationRepeatCount) { [s stopAnimating]; return; } s.layer.contents = (__bridge id)s->_animationImages[s->_frame % n].CGImage; }]; }
- (void)startAnimating { if (_anim) return; _anim = YES; _frame = 0; if (_animationImages.count) { self.layer.contentsScale = _animationImages[0].scale; self.layer.contents = (__bridge id)_animationImages[0].CGImage; } [self ukTimer:YES]; }
- (void)stopAnimating { if (!_anim) return; _anim = NO; [self ukTimer:NO]; [self ukShow]; }
- (void)addSymbolEffect:(id)e {} - (void)addSymbolEffect:(id)e options:(id)o {} - (void)addSymbolEffect:(id)e options:(id)o animated:(BOOL)a {} - (void)removeAllSymbolEffects {} - (void)setSymbolImage:(UIImage *)i withContentTransition:(id)t { self.image = i; }
@end

@implementation UIVisualEffect + (BOOL)supportsSecureCoding { return YES; } - (id)copyWithZone:(NSZone *)z { return self; } - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (void)encodeWithCoder:(NSCoder *)c {} @end
@implementation UIBlurEffect { @public UIBlurEffectStyle _s; } + (UIBlurEffect *)effectWithStyle:(UIBlurEffectStyle)s { UIBlurEffect *e = [self new]; e->_s = s; return e; } - (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) _s = [c decodeIntegerForKey:@"UIBlurEffectStyle"]; return self; } @end
@implementation UIVibrancyEffect + (UIVibrancyEffect *)effectForBlurEffect:(UIBlurEffect *)b { return [self new]; } + (UIVibrancyEffect *)effectForBlurEffect:(UIBlurEffect *)b style:(UIVibrancyEffectStyle)s { return [self new]; } @end
@implementation UIGlassEffect + (instancetype)effectWithStyle:(UIGlassEffectStyle)s { return [self new]; } @end
@implementation UIGlassContainerEffect @end
@interface UKBackdrop : UIView @end
@implementation UKBackdrop + (Class)layerClass { return [CLKBackdropLayer class]; } @end
@implementation UIVisualEffectView { UIVisualEffect *_e; UIView *_content; UKBackdrop *_back; }
- (instancetype)initWithEffect:(UIVisualEffect *)e { if ((self = [self initWithFrame:CGRectZero])) self.effect = e; return self; }
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) [self ukBuild]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { UIView *k = [c containsValueForKey:@"UIVisualEffectViewContentView"] ? [c decodeObjectForKey:@"UIVisualEffectViewContentView"] : nil; if ([k isKindOfClass:[UIView class]]) _content = k; [self ukBuild]; self.effect = [c decodeObjectForKey:@"UIVisualEffectViewEffect"]; } return self; }
- (void)ukBuild { _back = [[UKBackdrop alloc] initWithFrame:self.bounds]; _back.userInteractionEnabled = NO; _back.autoresizingMask = 18; [self insertSubview:_back atIndex:0]; if (!_content) _content = [[UIView alloc] initWithFrame:self.bounds]; _content.autoresizingMask = 18; [self addSubview:_content]; }
- (void)layoutSubviews { [super layoutSubviews]; _back.frame = _content.frame = self.bounds; }
- (UIView *)contentView { return _content; } - (UIVisualEffect *)effect { return _e; }
- (void)setEffect:(UIVisualEffect *)e {
    _e = e; CLKBackdropLayer *l = (id)_back.layer; if (!e || [e isKindOfClass:[UIVibrancyEffect class]]) { l.blurRadius = 0; _back.backgroundColor = nil; _back.hidden = YES; return; } _back.hidden = NO; l.saturation = 1.8; l.blurRadius = 20; UIColor *c = uk_dyn(0xf8f8f8b8, 0x252525b8);
    if ([e isKindOfClass:[UIBlurEffect class]]) switch (((UIBlurEffect *)e)->_s) { case 0: c = uk_dyn(0xf7f7f7d0, 0xf7f7f7d0); break; case 1: c = uk_dyn(0xffffff4d, 0xffffff4d); break; case 2: c = uk_dyn(0x1c1c1cbb, 0x1c1c1cbb); break;
        case 6: l.blurRadius = 12; c = uk_dyn(0xf8f8f84d, 0x2525254d); break; case 7: l.blurRadius = 16; c = uk_dyn(0xf8f8f880, 0x25252580); break; case 9: c = uk_dyn(0xf8f8f8d9, 0x252525d9); break; case 10: c = uk_dyn(0xf8f8f8e0, 0x1c1c1ee0); break; case 19: case 18: case 17: case 16: case 20: c = uk_dyn(0x252525b0, 0x252525b0); break; default: break; }
    _back.backgroundColor = c;
}
@end
