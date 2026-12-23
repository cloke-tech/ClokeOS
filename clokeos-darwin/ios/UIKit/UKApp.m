/* UIApplication, Start (UIApplicationMain), Szenen, Fenster, Bildschirm, Gerät, Berührungen und Tasten. Ein iOS-Programm hat hier genau
 * ein Hostfenster (ios/host); alle UIWindows liegen darin übereinander. Die Maus ist ein Finger, der Statusleistenstreifen gehört der Ampel. */
#import "UK.h"
#include <sys/utsname.h>
#include <crt_externs.h>

UIResponder *uk_first(void);
static UIApplication *g_app; static UIWindowScene *g_scene; static NSMutableArray<UIWindow *> *g_windows; static CALayer *g_root; static __weak UIWindow *g_key;
static CGSize g_size = {375, 667}; static BOOL g_opened, g_active, g_launched; static NSDictionary *g_scenePlist;
static const CGFloat strip = 28;
static NSDictionary *info(void) { return [NSBundle mainBundle].infoDictionary ?: @{}; }
static void post(NSString *n, id o) { [[NSNotificationCenter defaultCenter] postNotificationName:n object:o]; }

#pragma mark - Gerät, Bildschirm

static BOOL is_pad(void) {
    static int k = -1; if (k >= 0) return k; id f = info()[@"UIDeviceFamily"]; if (f && ![f isKindOfClass:[NSArray class]]) f = @[f];
    BOOL one = !f, two = NO; for (id x in f) { if ([x intValue] == 1) one = YES; if ([x intValue] == 2) two = YES; } k = !one && two; return k;
}
@implementation UIDevice { BOOL _bat; int _ori; }
+ (UIDevice *)currentDevice { static UIDevice *d; if (!d) d = [super new]; return d; }
- (NSString *)name { return self.model; } - (NSString *)model { return is_pad() ? @"iPad" : @"iPhone"; } - (NSString *)localizedModel { return self.model; }
- (NSString *)systemName { return is_pad() ? @"iPadOS" : @"iOS"; } - (NSString *)systemVersion { return @"17.0"; }
- (UIUserInterfaceIdiom)userInterfaceIdiom { return is_pad() ? UIUserInterfaceIdiomPad : UIUserInterfaceIdiomPhone; }
- (UIDeviceOrientation)orientation { return UIDeviceOrientationPortrait; } - (BOOL)isGeneratingDeviceOrientationNotifications { return _ori > 0; }
- (void)beginGeneratingDeviceOrientationNotifications { _ori++; } - (void)endGeneratingDeviceOrientationNotifications { _ori--; }
- (NSUUID *)identifierForVendor { NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSString *s = [u stringForKey:@"ClokeVendorID"]; if (!s) { s = [NSUUID UUID].UUIDString; [u setObject:s forKey:@"ClokeVendorID"]; } return [[NSUUID alloc] initWithUUIDString:s]; }
- (BOOL)isBatteryMonitoringEnabled { return _bat; } - (void)setBatteryMonitoringEnabled:(BOOL)b { _bat = b; } - (UIDeviceBatteryState)batteryState { return _bat ? UIDeviceBatteryStateFull : UIDeviceBatteryStateUnknown; } - (float)batteryLevel { return _bat ? 1 : -1; }
- (BOOL)isProximityMonitoringEnabled { return NO; } - (void)setProximityMonitoringEnabled:(BOOL)b {} - (BOOL)proximityState { return NO; } - (BOOL)isMultitaskingSupported { return YES; } - (void)playInputClick {}
@end

@interface UKSpace : NSObject <UICoordinateSpace> @end
@implementation UKSpace
- (CGRect)bounds { return (CGRect){CGPointZero, g_size}; }
static BOOL plain(id o) { return ![o isKindOfClass:[UIView class]]; }
- (CGPoint)convertPoint:(CGPoint)p toCoordinateSpace:(id<UICoordinateSpace>)c { return plain(c) ? p : [(UIView *)c convertPoint:p fromView:nil]; } - (CGPoint)convertPoint:(CGPoint)p fromCoordinateSpace:(id<UICoordinateSpace>)c { return plain(c) ? p : [(UIView *)c convertPoint:p toView:nil]; }
- (CGRect)convertRect:(CGRect)p toCoordinateSpace:(id<UICoordinateSpace>)c { return plain(c) ? p : [(UIView *)c convertRect:p fromView:nil]; } - (CGRect)convertRect:(CGRect)p fromCoordinateSpace:(id<UICoordinateSpace>)c { return plain(c) ? p : [(UIView *)c convertRect:p toView:nil]; }
@end
@implementation UIScreenMode - (CGSize)size { return CGSizeMake(g_size.width * clkhost_scale(), g_size.height * clkhost_scale()); } - (CGFloat)pixelAspectRatio { return 1; } @end
@implementation UIScreen { UKSpace *_sp; UIScreenMode *_mode; CGFloat _br; }
+ (UIScreen *)mainScreen { static UIScreen *s; if (!s) { s = [super new]; s->_sp = [UKSpace new]; s->_mode = [UIScreenMode new]; s->_br = 1; } return s; }
+ (NSArray *)screens { return @[self.mainScreen]; }
- (CGRect)bounds { return (CGRect){CGPointZero, g_size}; } - (CGRect)applicationFrame { return CGRectMake(0, strip, g_size.width, g_size.height - strip); } - (CGFloat)scale { return clkhost_scale(); } - (CGFloat)nativeScale { return clkhost_scale(); }
- (CGRect)nativeBounds { double s = clkhost_scale(); return CGRectMake(0, 0, g_size.width * s, g_size.height * s); } - (id<UICoordinateSpace>)coordinateSpace { return _sp; } - (id<UICoordinateSpace>)fixedCoordinateSpace { return _sp; }
- (NSArray *)availableModes { return @[_mode]; } - (UIScreenMode *)preferredMode { return _mode; } - (UIScreenMode *)currentMode { return _mode; } - (void)setCurrentMode:(UIScreenMode *)m {} - (UIScreen *)mirroredScreen { return nil; } - (BOOL)isCaptured { return NO; }
- (CGFloat)brightness { return _br; } - (void)setBrightness:(CGFloat)b { _br = b; } - (BOOL)wantsSoftwareDimming { return NO; } - (void)setWantsSoftwareDimming:(BOOL)b {} - (NSInteger)maximumFramesPerSecond { return 60; }
- (CGFloat)currentEDRHeadroom { return 1; } - (CGFloat)potentialEDRHeadroom { return 1; } - (CADisplayLink *)displayLinkWithTarget:(id)t selector:(SEL)s { return [CADisplayLink displayLinkWithTarget:t selector:s]; }
- (UITraitCollection *)traitCollection { return [UITraitCollection currentTraitCollection]; } - (void)traitCollectionDidChange:(UITraitCollection *)t {} - (UIView *)snapshotViewAfterScreenUpdates:(BOOL)a { return [g_key snapshotViewAfterScreenUpdates:a]; }
@end

#pragma mark - Berührung, Ereignis, Taste

@implementation UITouch { UITouchPhase _ph; CGPoint _p, _prev; NSTimeInterval _t; NSUInteger _taps; UIView *_v; UIWindow *_w; NSMutableArray *_g; }
- (void)ukSet:(int)ph at:(CGPoint)p time:(NSTimeInterval)t taps:(int)n view:(UIView *)v window:(UIWindow *)w { _prev = ph == 0 ? p : _p; _p = p; _ph = ph == 0 ? UITouchPhaseBegan : ph == 1 ? UITouchPhaseMoved : ph == 2 ? UITouchPhaseEnded : UITouchPhaseCancelled; _t = t; if (n) _taps = n; if (v) _v = v; if (w) _w = w; }
- (NSMutableArray *)ukGestures { if (!_g) _g = [NSMutableArray array]; return _g; } - (NSArray *)gestureRecognizers { return [_g copy]; }
- (UITouchPhase)phase { return _ph; } - (NSTimeInterval)timestamp { return _t; } - (NSUInteger)tapCount { return _taps; } - (UITouchType)type { return UITouchTypeDirect; } - (UIView *)view { return _v; } - (UIWindow *)window { return _w; }
- (CGFloat)majorRadius { return 10; } - (CGFloat)majorRadiusTolerance { return 5; } - (CGFloat)force { return 1; } - (CGFloat)maximumPossibleForce { return 0; } - (CGFloat)altitudeAngle { return M_PI_2; } - (CGFloat)azimuthAngleInView:(UIView *)v { return 0; }
static CGPoint at(UITouch *t, CGPoint p, UIView *v) { UIWindow *w = [v isKindOfClass:[UIWindow class]] ? (UIWindow *)v : v.window; p = [t->_w convertPoint:p toWindow:nil]; if (!v) return p; if (w) p = [w convertPoint:p fromWindow:nil]; return v == w ? p : [v convertPoint:p fromView:w]; }
- (CGPoint)locationInView:(UIView *)v { return at(self, _p, v); } - (CGPoint)previousLocationInView:(UIView *)v { return at(self, _prev, v); }
- (CGPoint)preciseLocationInView:(UIView *)v { return at(self, _p, v); } - (CGPoint)precisePreviousLocationInView:(UIView *)v { return at(self, _prev, v); }
@end
@implementation UIEvent { NSSet *_t; UIKeyModifierFlags _m; NSTimeInterval _ts; }
- (instancetype)initTouches:(NSSet *)t mods:(UIKeyModifierFlags)m { if ((self = [super init])) { _t = t; _m = m; _ts = [NSProcessInfo processInfo].systemUptime; } return self; }
- (UIEventType)type { return UIEventTypeTouches; } - (UIEventSubtype)subtype { return UIEventSubtypeNone; } - (NSTimeInterval)timestamp { return _ts; } - (UIKeyModifierFlags)modifierFlags { return _m; } - (UIEventButtonMask)buttonMask { return UIEventButtonMaskPrimary; } - (NSSet *)allTouches { return _t; }
- (NSSet *)touchesForWindow:(UIWindow *)w { return [_t objectsPassingTest:^BOOL(UITouch *t, BOOL *s) { return t.window == w; }]; } - (NSSet *)touchesForView:(UIView *)v { return [_t objectsPassingTest:^BOOL(UITouch *t, BOOL *s) { return t.view == v; }]; }
- (NSSet *)touchesForGestureRecognizer:(UIGestureRecognizer *)g { return [_t objectsPassingTest:^BOOL(UITouch *t, BOOL *s) { return [[t ukGestures] containsObject:g]; }]; } - (NSArray *)coalescedTouchesForTouch:(UITouch *)t { return @[t]; } - (NSArray *)predictedTouchesForTouch:(UITouch *)t { return @[]; }
@end
@interface UIKey (UK) - (instancetype)initChars:(NSString *)c plain:(NSString *)p mods:(UIKeyModifierFlags)m code:(UIKeyboardHIDUsage)k; @end
@implementation UIKey { NSString *_c, *_p; UIKeyModifierFlags _m; UIKeyboardHIDUsage _k; }
- (instancetype)initChars:(NSString *)c plain:(NSString *)p mods:(UIKeyModifierFlags)m code:(UIKeyboardHIDUsage)k { if ((self = [super init])) { _c = c; _p = p; _m = m; _k = k; } return self; } - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (void)encodeWithCoder:(NSCoder *)c {} - (id)copyWithZone:(NSZone *)z { return self; }
- (NSString *)characters { return _c; } - (NSString *)charactersIgnoringModifiers { return _p; } - (UIKeyModifierFlags)modifierFlags { return _m; } - (UIKeyboardHIDUsage)keyCode { return _k; }
@end
@interface UIPress (UK) - (void)ukKey:(UIKey *)k phase:(UIPressPhase)p; @end
@implementation UIPress { UIKey *_k; UIPressPhase _p; NSTimeInterval _t; } - (void)ukKey:(UIKey *)k phase:(UIPressPhase)p { _k = k; _p = p; _t = [NSProcessInfo processInfo].systemUptime; } - (UIKey *)key { return _k; } - (UIPressPhase)phase { return _p; } - (NSTimeInterval)timestamp { return _t; }
- (UIPressType)type { switch (_k.keyCode) { case UIKeyboardHIDUsageKeyboardUpArrow: return UIPressTypeUpArrow; case UIKeyboardHIDUsageKeyboardDownArrow: return UIPressTypeDownArrow; case UIKeyboardHIDUsageKeyboardLeftArrow: return UIPressTypeLeftArrow; case UIKeyboardHIDUsageKeyboardRightArrow: return UIPressTypeRightArrow; case UIKeyboardHIDUsageKeyboardReturnOrEnter: return UIPressTypeSelect; default: return (UIPressType)(2000 + _k.keyCode); } } - (UIWindow *)window { return g_key; } - (UIResponder *)responder { return uk_first(); } - (CGFloat)force { return 1; } - (NSArray *)gestureRecognizers { return @[]; } @end
@implementation UIPressesEvent { NSSet *_ps; } - (instancetype)initPresses:(NSSet *)p mods:(UIKeyModifierFlags)m { if ((self = [super initTouches:[NSSet set] mods:m])) _ps = p; return self; } - (UIEventType)type { return UIEventTypePresses; } - (NSSet *)allPresses { return _ps; } - (NSSet *)pressesForGestureRecognizer:(UIGestureRecognizer *)g { return [NSSet set]; } @end
/* Tastencodes: Virtualcodes des Mac-Tastenfelds -> USB-HID */
static UIKeyboardHIDUsage hid(unsigned short c) {
    static const uint8_t t[128] = {4, 22, 7, 9, 11, 10, 29, 27, 6, 25, 100, 5, 20, 26, 8, 21, 28, 23, 30, 31, 32, 33, 35, 34, 46, 38, 36, 45, 37, 39, 48, 18, 24, 47, 12, 19, 40, 15, 13, 52, 14, 51, 49, 54, 56, 17, 16, 55, 43, 44, 53, 42, 0, 41, 231, 227, 225, 57, 226, 224, 229, 230, 228, 0,
        108, 99, 0, 85, 0, 87, 0, 83, 0, 0, 0, 84, 88, 0, 86, 109, 110, 103, 98, 89, 90, 91, 92, 93, 94, 95, 111, 96, 97, 0, 0, 0, 62, 63, 64, 60, 65, 66, 0, 68, 0, 104, 107, 105, 0, 67, 0, 69, 0, 106, 117, 74, 75, 76, 61, 77, 59, 78, 58, 80, 79, 81, 82, 0};
    return c < 128 ? t[c] : 0;
}

#pragma mark - Szenen

@implementation UISceneConfiguration { NSString *_n; UISceneSessionRole _r; }
+ (instancetype)configurationWithName:(NSString *)n sessionRole:(UISceneSessionRole)r { return [[self alloc] initWithName:n sessionRole:r]; }
- (instancetype)init { return [self initWithName:nil sessionRole:UIWindowSceneSessionRoleApplication]; } - (instancetype)initWithName:(NSString *)n { return [self initWithName:n sessionRole:UIWindowSceneSessionRoleApplication]; }
- (instancetype)initWithName:(NSString *)n sessionRole:(UISceneSessionRole)r {
    if (!(self = [super init])) return nil; _n = [n copy]; _r = r;
    for (NSDictionary *d in g_scenePlist[@"UISceneConfigurations"][r]) { if (n && ![d[@"UISceneConfigurationName"] isEqual:n]) continue; if (!n) _n = d[@"UISceneConfigurationName"];
        if (d[@"UISceneDelegateClassName"]) _delegateClass = NSClassFromString(d[@"UISceneDelegateClassName"]); if (d[@"UISceneClassName"]) _sceneClass = NSClassFromString(d[@"UISceneClassName"]);
        if (d[@"UISceneStoryboardFile"]) _storyboard = [UIStoryboard storyboardWithName:d[@"UISceneStoryboardFile"] bundle:nil]; break; }
    return self;
}
- (NSString *)name { return _n; } - (UISceneSessionRole)role { return _r; } - (id)copyWithZone:(NSZone *)z { UISceneConfiguration *c = [UISceneConfiguration new]; c->_n = _n; c->_r = _r; c.sceneClass = _sceneClass; c.delegateClass = _delegateClass; c.storyboard = _storyboard; return c; }
+ (BOOL)supportsSecureCoding { return YES; } - (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {}
@end
@implementation UISceneSession { @public UISceneConfiguration *_conf; __weak UIScene *_sc; NSString *_id; }
- (UIScene *)scene { return _sc; } - (UISceneSessionRole)role { return UIWindowSceneSessionRoleApplication; } - (UISceneConfiguration *)configuration { return _conf; } - (NSString *)persistentIdentifier { return _id ?: (_id = [NSUUID UUID].UUIDString); }
+ (BOOL)supportsSecureCoding { return YES; } - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (void)encodeWithCoder:(NSCoder *)c {}
@end
@implementation UISceneOpenURLOptions @end @implementation UISceneOpenExternalURLOptions @end @implementation UISceneActivationRequestOptions @end @implementation UISceneDestructionRequestOptions @end @implementation UIWindowSceneDestructionRequestOptions @end
@implementation UIOpenURLContext { @public NSURL *_u; } - (NSURL *)URL { return _u; } - (UISceneOpenURLOptions *)options { return [UISceneOpenURLOptions alloc]; } @end
@implementation UISceneConnectionOptions { @public NSSet *_urls; } - (NSSet *)URLContexts { return _urls ?: [NSSet set]; } - (NSSet *)userActivities { return [NSSet set]; } @end
@implementation UISceneActivationConditions @end @implementation UISceneSizeRestrictions - (CGSize)minimumSize { return _minimumSize; } @end
@implementation UIStatusBarManager - (UIStatusBarStyle)statusBarStyle { return UIStatusBarStyleDefault; } - (BOOL)isStatusBarHidden { return NO; } - (CGRect)statusBarFrame { return CGRectMake(0, 0, g_size.width, strip); } @end
@implementation UIScene { UISceneSession *_ses; id<UISceneDelegate> _del; NSString *_title; @public UISceneActivationState _state; }
- (instancetype)initWithSession:(UISceneSession *)s connectionOptions:(UISceneConnectionOptions *)o { if ((self = [super init])) { _ses = s; s->_sc = self; _state = UISceneActivationStateUnattached; } return self; }
- (UISceneSession *)session { return _ses; } - (id<UISceneDelegate>)delegate { return _del; } - (void)setDelegate:(id<UISceneDelegate>)d { _del = d; } - (UISceneActivationState)activationState { return _state; } - (UIResponder *)nextResponder { return g_app; }
- (void)openURL:(NSURL *)u options:(id)o completionHandler:(void (^)(BOOL))c { [g_app openURL:u options:@{} completionHandler:c]; } - (NSString *)title { return _title ?: @""; } - (void)setTitle:(NSString *)t { _title = [t copy]; clkhost_set_title((__bridge CFStringRef)(t.length ? t : info()[@"CFBundleName"] ?: @"")); }
@end
@implementation UIWindowScene { UIStatusBarManager *_bar; UISceneSizeRestrictions *_restr; }
- (UIScreen *)screen { return [UIScreen mainScreen]; } - (UIInterfaceOrientation)interfaceOrientation { return UIInterfaceOrientationPortrait; } - (id<UICoordinateSpace>)coordinateSpace { return [UIScreen mainScreen].coordinateSpace; } - (UITraitCollection *)traitCollection { return [UITraitCollection currentTraitCollection]; }
- (NSArray *)windows { return [g_windows copy] ?: @[]; } - (UIWindow *)keyWindow { return g_key; } - (UIStatusBarManager *)statusBarManager { return _bar ?: (_bar = [UIStatusBarManager alloc]); } - (UISceneSizeRestrictions *)sizeRestrictions { return _restr ?: (_restr = [UISceneSizeRestrictions alloc]); } - (BOOL)isFullScreen { return NO; }
- (CADisplayLink *)displayLinkWithTarget:(id)t selector:(SEL)s { return [CADisplayLink displayLinkWithTarget:t selector:s]; } - (void)requestGeometryUpdateWithPreferences:(id)p errorHandler:(void (^)(NSError *))h {} - (void)traitCollectionDidChange:(UITraitCollection *)o {}
- (id<UITraitChangeRegistration>)registerForTraitChanges:(NSArray *)t withHandler:(void (^)(id, UITraitCollection *))h { return nil; }
@end

#pragma mark - UIWindow

@interface UKRootLayer : CALayer @end @implementation UKRootLayer @end
static void restack(void) {
    if (!g_root) { g_root = [UKRootLayer layer]; g_root.frame = (CGRect){CGPointZero, g_size}; }
    [g_windows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) { return a.windowLevel < b.windowLevel ? NSOrderedAscending : a.windowLevel > b.windowLevel ? NSOrderedDescending : NSOrderedSame; }];
    uk_no_anim++; int z = 0; for (UIWindow *w in g_windows) { if (w.layer.superlayer != g_root) [g_root addSublayer:w.layer]; w.layer.zPosition = z++; } uk_no_anim--; clk_set_dirty();
}
@implementation UIWindow { UIViewController *_root; UIWindowLevel _level; __weak UIWindowScene *_sc; __weak UITouch *_dummy; }
@synthesize canResizeToFitContent = _fit;
- (instancetype)init { return [self initWithFrame:(CGRect){CGPointZero, g_size}]; }
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) [self ukStart]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { self.frame = (CGRect){CGPointZero, g_size}; [self ukStart]; } return self; }
- (instancetype)initWithWindowScene:(UIWindowScene *)s { if ((self = [self initWithFrame:(CGRect){CGPointZero, g_size}])) _sc = s; return self; }
- (void)ukStart { self.layer.hidden = YES; self.autoresizingMask = 18; [self ukSetWindow:self]; }
- (UIWindowScene *)windowScene { return _sc ?: g_scene; } - (void)setWindowScene:(UIWindowScene *)s { _sc = s; if (!s) self.hidden = YES; } - (UIScreen *)screen { return [UIScreen mainScreen]; } - (void)setScreen:(UIScreen *)s {}
- (UIResponder *)nextResponder { return g_scene ?: (UIResponder *)g_app; } - (UIEdgeInsets)ukExtraSafeArea { return self.frame.origin.y < 1 ? UIEdgeInsetsMake(strip, 0, 0, 0) : UIEdgeInsetsZero; }
- (UIWindowLevel)windowLevel { return _level; } - (void)setWindowLevel:(UIWindowLevel)l { _level = l; if ([g_windows containsObject:self]) restack(); }
- (void)setHidden:(BOOL)h {
    if (h == self.isHidden && [g_windows containsObject:self] == !h) return; [super setHidden:h]; if (!g_windows) g_windows = [NSMutableArray array];
    if (h) { [g_windows removeObjectIdenticalTo:self]; [self.layer removeFromSuperlayer]; [_root ukAppear:NO animated:NO]; [_root ukAppeared:NO animated:NO]; if (g_key == self) { [self resignKeyWindow]; g_key = nil; UIWindow *n = g_windows.lastObject; [n makeKeyWindow]; } post(UIWindowDidBecomeHiddenNotification, self); clk_set_dirty(); }
    else { [g_windows removeObjectIdenticalTo:self]; [g_windows addObject:self]; restack(); if (_root) { [self ukInstall]; [_root ukAppear:YES animated:NO]; [_root ukAppeared:YES animated:NO]; } post(UIWindowDidBecomeVisibleNotification, self); }
}
- (void)ukInstall { if (!_root) return; UIView *v = _root.view; if (v.superview != self) { v.frame = self.bounds; v.autoresizingMask = 18; v.translatesAutoresizingMaskIntoConstraints = YES; [self insertSubview:v atIndex:0]; } }
- (UIViewController *)rootViewController { return _root; }
- (void)setRootViewController:(UIViewController *)c {
    if (c == _root) return; UIViewController *o = _root; BOOL vis = !self.isHidden; for (UIViewController *p = o.presentedViewController; p; p = nil) [o dismissViewControllerAnimated:NO completion:nil];
    if (o && vis) [o ukAppear:NO animated:NO]; if (o.isViewLoaded) [o.view removeFromSuperview]; if (o && vis) [o ukAppeared:NO animated:NO]; _root = c; if (vis) { [self ukInstall]; [c ukAppear:YES animated:NO]; [c ukAppeared:YES animated:NO]; }
}
- (BOOL)isKeyWindow { return g_key == self; } - (BOOL)canBecomeKeyWindow { return YES; } - (void)becomeKeyWindow {} - (void)resignKeyWindow {}
- (void)makeKeyWindow { if (g_key == self) return; UIWindow *o = g_key; g_key = self; if (o) { [o resignKeyWindow]; post(UIWindowDidResignKeyNotification, o); } [self becomeKeyWindow]; post(UIWindowDidBecomeKeyNotification, self); }
- (void)makeKeyAndVisible { self.hidden = NO; [self makeKeyWindow]; }
- (CGPoint)convertPoint:(CGPoint)p toWindow:(UIWindow *)w { p = CGPointMake(p.x - self.bounds.origin.x + self.frame.origin.x, p.y - self.bounds.origin.y + self.frame.origin.y); return w ? [w convertPoint:p fromWindow:nil] : p; }
- (CGPoint)convertPoint:(CGPoint)p fromWindow:(UIWindow *)w { if (w) p = [w convertPoint:p toWindow:nil]; return CGPointMake(p.x + self.bounds.origin.x - self.frame.origin.x, p.y + self.bounds.origin.y - self.frame.origin.y); }
- (CGRect)convertRect:(CGRect)r toWindow:(UIWindow *)w { r.origin = [self convertPoint:r.origin toWindow:w]; return r; } - (CGRect)convertRect:(CGRect)r fromWindow:(UIWindow *)w { r.origin = [self convertPoint:r.origin fromWindow:w]; return r; }
- (void)ukResize:(CGSize)s { CGRect f = self.frame; f.size.width += s.width - g_size.width; f.size.height += s.height - g_size.height; [_root viewWillTransitionToSize:f.size withTransitionCoordinator:nil]; self.frame = f; }
- (UITraitCollection *)traitCollection { UITraitCollection *t = [UITraitCollection currentTraitCollection]; UIUserInterfaceStyle s = self.overrideUserInterfaceStyle; return s ? [t ukWith:@"style" value:@(s)] : t; }
- (UIColor *)ukCanvas { return nil; }
- (void)sendEvent:(UIEvent *)e {
    if (e.type != UIEventTypeTouches) { UIResponder *r = uk_first() ?: _root ?: self; for (UIPress *p in [(UIPressesEvent *)e allPresses]) { NSSet *s = [NSSet setWithObject:p]; if (p.phase == UIPressPhaseBegan) [r pressesBegan:s withEvent:(id)e]; else [r pressesEnded:s withEvent:(id)e]; } return; }
    extern void uk_gestures_event(NSSet<UITouch *> *, UIEvent *); uk_gestures_event([e touchesForWindow:self], e);
}
- (void)dealloc { }
@end

#pragma mark - UIApplication

@interface UIApplication () { @public id<UIApplicationDelegate> _del; id _strong; UIApplicationState _state; int _ignore; NSMutableArray *_begin; NSMutableDictionary *_bg; NSUInteger _bgn; NSInteger _badge; NSArray *_short; BOOL _idle, _net; } @end
@implementation UIApplication
+ (UIApplication *)sharedApplication { return g_app; }
- (id<UIApplicationDelegate>)delegate { return _del; } - (void)setDelegate:(id<UIApplicationDelegate>)d { _del = d; _strong = d; }
- (UIResponder *)nextResponder { return [(id)_del isKindOfClass:[UIResponder class]] ? (UIResponder *)_del : nil; }
- (UIWindow *)keyWindow { return g_key; } - (NSArray *)windows { return [g_windows copy] ?: @[]; } - (UIApplicationState)applicationState { return _state; }
- (void)beginIgnoringInteractionEvents { _ignore++; } - (void)endIgnoringInteractionEvents { if (_ignore) _ignore--; } - (BOOL)isIgnoringInteractionEvents { return _ignore > 0; }
- (BOOL)isIdleTimerDisabled { return _idle; } - (void)setIdleTimerDisabled:(BOOL)b { _idle = b; } - (BOOL)isNetworkActivityIndicatorVisible { return _net; } - (void)setNetworkActivityIndicatorVisible:(BOOL)b { _net = b; }
- (BOOL)canOpenURL:(NSURL *)u { return [@[@"http", @"https", @"mailto", @"file"] containsObject:u.scheme.lowercaseString ?: @""]; }
- (BOOL)openURL:(NSURL *)u { if ([u.absoluteString isEqualToString:UIApplicationOpenSettingsURLString]) return NO; return clkhost_open_url((__bridge CFStringRef)u.absoluteString); }
- (void)openURL:(NSURL *)u options:(NSDictionary *)o completionHandler:(void (^)(BOOL))c { BOOL ok = [self openURL:u]; if (c) dispatch_async(dispatch_get_main_queue(), ^{ c(ok); }); }
- (void)sendEvent:(UIEvent *)e { if (e.type == UIEventTypeTouches) { NSMutableSet *w = [NSMutableSet set]; for (UITouch *t in e.allTouches) if (t.window) [w addObject:t.window]; for (UIWindow *x in w) [x sendEvent:e]; } else [g_key sendEvent:e]; }
- (BOOL)sendAction:(SEL)a to:(id)t from:(id)s forEvent:(UIEvent *)e {
    if (!a) return NO; if (!t) { UIResponder *r = uk_first() ?: ([s isKindOfClass:[UIResponder class]] ? s : g_key); t = [r targetForAction:a withSender:s]; if (!t && [s isKindOfClass:[UIResponder class]]) t = [s targetForAction:a withSender:s]; }
    if (!t) return NO; if (![t respondsToSelector:a]) { NSLog(@"UIKit: %@ kennt %@ nicht", [t class], NSStringFromSelector(a)); [t doesNotRecognizeSelector:a]; return NO; }
    ((void (*)(id, SEL, id, id))objc_msgSend)(t, a, s, e); return YES;
}
- (UIStatusBarStyle)statusBarStyle { return UIStatusBarStyleDefault; } - (void)setStatusBarStyle:(UIStatusBarStyle)s {} - (void)setStatusBarStyle:(UIStatusBarStyle)s animated:(BOOL)a {} - (BOOL)isStatusBarHidden { return NO; } - (void)setStatusBarHidden:(BOOL)b {} - (void)setStatusBarHidden:(BOOL)b withAnimation:(UIStatusBarAnimation)a {}
- (UIInterfaceOrientation)statusBarOrientation { return UIInterfaceOrientationPortrait; } - (void)setStatusBarOrientation:(UIInterfaceOrientation)o {} - (void)setStatusBarOrientation:(UIInterfaceOrientation)o animated:(BOOL)a {} - (NSTimeInterval)statusBarOrientationAnimationDuration { return 0; } - (CGRect)statusBarFrame { return CGRectMake(0, 0, g_size.width, strip); }
- (UIInterfaceOrientationMask)supportedInterfaceOrientationsForWindow:(UIWindow *)w { return UIInterfaceOrientationMaskAll; } - (NSInteger)applicationIconBadgeNumber { return _badge; } - (void)setApplicationIconBadgeNumber:(NSInteger)n { _badge = n; } - (BOOL)applicationSupportsShakeToEdit { return NO; } - (void)setApplicationSupportsShakeToEdit:(BOOL)b {}
- (NSTimeInterval)backgroundTimeRemaining { return DBL_MAX; } - (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^)(void))h { return ++_bgn; } - (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(NSString *)n expirationHandler:(void (^)(void))h { return ++_bgn; } - (void)endBackgroundTask:(UIBackgroundTaskIdentifier)i {}
- (void)setMinimumBackgroundFetchInterval:(NSTimeInterval)i {} - (UIBackgroundRefreshStatus)backgroundRefreshStatus { return UIBackgroundRefreshStatusAvailable; } - (BOOL)isProtectedDataAvailable { return YES; } - (UIUserInterfaceLayoutDirection)userInterfaceLayoutDirection { return UIUserInterfaceLayoutDirectionLeftToRight; } - (UIContentSizeCategory)preferredContentSizeCategory { return UIContentSizeCategoryLarge; }
- (NSSet *)connectedScenes { return g_scene ? [NSSet setWithObject:g_scene] : [NSSet set]; } - (NSSet *)openSessions { return g_scene ? [NSSet setWithObject:g_scene.session] : [NSSet set]; } - (BOOL)supportsMultipleScenes { return NO; }
- (void)requestSceneSessionActivation:(UISceneSession *)s userActivity:(NSUserActivity *)a options:(id)o errorHandler:(void (^)(NSError *))h {} - (void)requestSceneSessionDestruction:(UISceneSession *)s options:(id)o errorHandler:(void (^)(NSError *))h {} - (void)requestSceneSessionRefresh:(UISceneSession *)s {}
- (void)registerForRemoteNotifications { dispatch_async(dispatch_get_main_queue(), ^{ if ([self->_del respondsToSelector:@selector(application:didFailToRegisterForRemoteNotificationsWithError:)]) [self->_del application:self didFailToRegisterForRemoteNotificationsWithError:[NSError errorWithDomain:NSCocoaErrorDomain code:3000 userInfo:@{NSLocalizedDescriptionKey: @"no push service on ClokeOS"}]]; }); }
- (void)unregisterForRemoteNotifications {} - (BOOL)isRegisteredForRemoteNotifications { return NO; } - (void)registerForRemoteNotificationTypes:(UIRemoteNotificationType)t { [self registerForRemoteNotifications]; } - (UIRemoteNotificationType)enabledRemoteNotificationTypes { return 0; }
- (void)presentLocalNotificationNow:(UILocalNotification *)n {} - (void)scheduleLocalNotification:(UILocalNotification *)n {} - (void)cancelLocalNotification:(UILocalNotification *)n {} - (void)cancelAllLocalNotifications {} - (NSArray *)scheduledLocalNotifications { return @[]; } - (void)setScheduledLocalNotifications:(NSArray *)a {}
- (void)registerUserNotificationSettings:(UIUserNotificationSettings *)s {} - (UIUserNotificationSettings *)currentUserNotificationSettings { return nil; } - (void)beginReceivingRemoteControlEvents {} - (void)endReceivingRemoteControlEvents {} - (NSArray *)shortcutItems { return _short; } - (void)setShortcutItems:(NSArray *)a { _short = [a copy]; }
- (BOOL)supportsAlternateIcons { return NO; } - (void)setAlternateIconName:(NSString *)n completionHandler:(void (^)(NSError *))h { if (h) h([NSError errorWithDomain:NSCocoaErrorDomain code:3328 userInfo:nil]); } - (NSString *)alternateIconName { return nil; }
- (void)extendStateRestoration {} - (void)completeStateRestoration {} - (void)ignoreSnapshotOnNextApplicationLaunch {} + (void)registerObjectForStateRestoration:(id)o restorationIdentifier:(NSString *)i {}
@end

#pragma mark - Verbindung zum Hostfenster

static void set_dark(bool d) {
    static UITraitCollection *old; old = [UITraitCollection currentTraitCollection];
    UITraitCollection *t = [[old ukWith:@"style" value:@(d ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight)] ukWith:@"idiom" value:@(is_pad() ? UIUserInterfaceIdiomPad : UIUserInterfaceIdiomPhone)];
    t = [[t ukWith:@"h" value:@(g_size.width >= 700 ? UIUserInterfaceSizeClassRegular : UIUserInterfaceSizeClassCompact)] ukWith:@"v" value:@(UIUserInterfaceSizeClassRegular)];
    [UITraitCollection setCurrentTraitCollection:t]; clkhost_dark_window(d); for (UIWindow *w in [g_windows copy]) [w ukTraitsChanged:old]; clk_set_dirty();
}
static void frame_cb(double now) { clkhost_present(); }
static void render_cb(uint32_t *px, int w, int h, int stride, double scale) {
    static const uint32_t bgL = 0xffffffff, bgD = 0xff000000; uint32_t bg = clkhost_dark() ? bgD : bgL; for (int y = 0; y < h; y++) { uint32_t *p = px + (size_t)y * stride; memset_pattern4(p, &bg, (size_t)w * 4); }
    if (g_root) { clk_layout_and_display(g_root); clk_render(g_root, px, w, h, stride, scale); }
}
static void resized_cb(double w, double h) {
    if (w == g_size.width && h == g_size.height) return; CGSize n = {w, h}; BOOL cls = (w >= 700) != (g_size.width >= 700); uk_no_anim++; g_root.frame = (CGRect){CGPointZero, n}; for (UIWindow *x in [g_windows copy]) [x ukResize:n]; g_size = n; if (cls) set_dark(clkhost_dark()); uk_no_anim--; clk_set_dirty();
}
static UIView *hit(CGPoint p, UIWindow **ow) { for (UIWindow *w in [g_windows reverseObjectEnumerator]) { if (w.isHidden) continue; CGPoint q = [w convertPoint:p fromWindow:nil]; UIView *v = [w hitTest:q withEvent:nil]; if (v) { *ow = w; return v; } } *ow = nil; return nil; }
static bool drags_cb(double x, double y) {
    UIWindow *w; UIView *v = hit(CGPointMake(x, y), &w); if (y >= strip) { for (; v; v = v.superview) if ([v isKindOfClass:[UIControl class]] || v.gestureRecognizers.count) return NO; else if ([v isKindOfClass:[UINavigationBar class]]) return YES; return NO; }
    for (; v && v != w; v = v.superview) if ([v isKindOfClass:[UIControl class]]) return NO; return YES;
}
static UITouch *g_touch, *g_touch2; static UIWindow *g_twin; static CGPoint g_mirror;
static UIKeyModifierFlags mods(unsigned long m) { return (UIKeyModifierFlags)(m & 0x3f0000); }
static void run_begin(void) { }
static void touch_cb(int phase, double x, double y, double time, int clicks, unsigned long m, bool second) { if (getenv("CLOKEOS_IOS_TRACE")) fprintf(stderr, "[touch] %d %.0f %.0f\n", phase, x, y);
    @autoreleasepool {
        CGPoint p = {x, y}; (void)run_begin; if (g_app->_ignore && phase == CLK_BEGAN) return;
        if (second || (phase == CLK_BEGAN && (m & 0x40000))) { if (phase == CLK_BEGAN) { UIWindow *w; UIView *v = hit(p, &w); if (v) uk_context_menu(v, [v convertPoint:[w convertPoint:p fromWindow:nil] fromView:w]); } return; }
        if (phase == CLK_BEGAN) {
            UIWindow *w; UIView *v = hit(p, &w); if (!v) return; if (w != g_key && w.canBecomeKeyWindow) [w makeKeyWindow]; g_twin = w; g_touch = [UITouch new]; [g_touch ukSet:0 at:[w convertPoint:p fromWindow:nil] time:time taps:MAX(1, clicks) view:v window:w];
            if (m & 0x80000) { g_mirror = CGPointMake(g_size.width / 2, g_size.height / 2); CGPoint q = {2 * g_mirror.x - x, 2 * g_mirror.y - y}; UIWindow *w2; UIView *v2 = hit(q, &w2); if (v2 && w2 == w) { g_touch2 = [UITouch new]; [g_touch2 ukSet:0 at:[w convertPoint:q fromWindow:nil] time:time taps:1 view:v2 window:w]; } }   /* Wahltaste: zweiter, gespiegelter Finger zum Zoomen und Drehen */
        } else { if (!g_touch) return; [g_touch ukSet:phase at:[g_twin convertPoint:p fromWindow:nil] time:time taps:0 view:nil window:nil]; if (g_touch2) [g_touch2 ukSet:phase at:[g_twin convertPoint:CGPointMake(2 * g_mirror.x - x, 2 * g_mirror.y - y) fromWindow:nil] time:time taps:0 view:nil window:nil]; }
        UIEvent *e = [[UIEvent alloc] initTouches:g_touch2 ? [NSSet setWithObjects:g_touch, g_touch2, nil] : [NSSet setWithObject:g_touch] mods:mods(m)];
        if (phase >= CLK_ENDED) { [g_app sendEvent:e]; g_touch = g_touch2 = nil; g_twin = nil; } else [g_app sendEvent:e]; clk_set_dirty();
    }
}
static void scroll_cb(double x, double y, double dx, double dy) { @autoreleasepool { UIWindow *w; UIView *v = hit(CGPointMake(x, y), &w); if (v) uk_scroll_wheel(v, [w convertPoint:CGPointMake(x, y) fromWindow:nil], dx, dy); } }
static void hover_cb(double x, double y) {
    @autoreleasepool { if (y < 0 || x < 0) return; extern void uk_hover(UIView *, UIWindow *, CGPoint); UIWindow *w; UIView *v = hit(CGPointMake(x, y), &w); int k = 0; for (UIView *q = v; q; q = q.superview) { if ([q isKindOfClass:[UITextField class]] || ([q isKindOfClass:[UITextView class]] && ((UITextView *)q).isSelectable)) { k = 1; break; } if ([q isKindOfClass:[UIControl class]]) break; } clkhost_cursor(k); uk_hover(v, w, w ? [w convertPoint:CGPointMake(x, y) fromWindow:nil] : CGPointZero); }
}
static NSString *special(unsigned short c) { switch (c) { case 126: return UIKeyInputUpArrow; case 125: return UIKeyInputDownArrow; case 123: return UIKeyInputLeftArrow; case 124: return UIKeyInputRightArrow; case 53: return UIKeyInputEscape; case 116: return UIKeyInputPageUp; case 121: return UIKeyInputPageDown; case 115: return UIKeyInputHome; case 119: return UIKeyInputEnd; case 117: return UIKeyInputDelete; case 36: case 76: return @"\r"; case 48: return @"\t"; case 51: return @"\b"; } return nil; }
static bool key_cb(bool down, unsigned short code, CFStringRef chars, CFStringRef pl, unsigned long m, bool rep) {
    @autoreleasepool {
        if (g_app->_ignore) return false; NSString *c = [(__bridge NSString *)chars copy] ?: @"", *p = [(__bridge NSString *)pl copy] ?: @"", *sp = special(code); UIKeyModifierFlags f = mods(m) & (UIKeyModifierShift | UIKeyModifierControl | UIKeyModifierAlternate | UIKeyModifierCommand);
        UIResponder *first = uk_first() ?: g_key.rootViewController ?: g_key;
        if (down) for (UIResponder *r = first; r; r = r.nextResponder) for (UIKeyCommand *k in r.keyCommands) { NSString *in = k.input; if (!in || k.modifierFlags != f) continue; if ([in isEqualToString:sp ?: @""] || [in caseInsensitiveCompare:p] == NSOrderedSame) { if (![r targetForAction:k.action withSender:k]) continue; [g_app sendAction:k.action to:[r targetForAction:k.action withSender:k] from:k forEvent:nil]; clk_set_dirty(); return true; } }
        static NSMutableDictionary *held; if (!held) held = [NSMutableDictionary dictionary]; UIPress *pr = held[@(code)]; if (down && !pr) held[@(code)] = pr = [UIPress new]; if (!pr) return false;
        extern BOOL uk_key_text(UIResponder *, NSString *, unsigned short, UIKeyModifierFlags);
        if (!rep) { [pr ukKey:[[UIKey alloc] initChars:sp ?: c plain:sp ?: p mods:f code:hid(code)] phase:down ? UIPressPhaseBegan : UIPressPhaseEnded]; [g_app sendEvent:(UIEvent *)[[UIPressesEvent alloc] initPresses:[NSSet setWithObject:pr] mods:f]]; }
        if (!down) { [held removeObjectForKey:@(code)]; return true; }
        bool r = uk_key_text(uk_first(), c, code, f); clk_set_dirty(); return r;
    }
}
static void scene_call(SEL s) { id d = g_scene.delegate; if ([d respondsToSelector:s]) ((void (*)(id, SEL, id))objc_msgSend)(d, s, g_scene); }
static void app_call(SEL s) { id d = g_app->_del; if (!g_scenePlist && [d respondsToSelector:s]) ((void (*)(id, SEL, id))objc_msgSend)(d, s, g_app); }
static void active_cb(bool on) {
    if (!g_launched || on == g_active) return; g_active = on;
    if (on) { g_app->_state = UIApplicationStateActive; g_scene->_state = UISceneActivationStateForegroundActive; scene_call(@selector(sceneDidBecomeActive:)); app_call(@selector(applicationDidBecomeActive:)); post(UISceneDidActivateNotification, g_scene); post(UIApplicationDidBecomeActiveNotification, g_app); }
    else { scene_call(@selector(sceneWillResignActive:)); app_call(@selector(applicationWillResignActive:)); post(UISceneWillDeactivateNotification, g_scene); post(UIApplicationWillResignActiveNotification, g_app); g_app->_state = UIApplicationStateInactive; g_scene->_state = UISceneActivationStateForegroundInactive; }
}
static NSMutableArray *g_urls;
static void open_cb(CFStringRef s) {
    NSURL *u = [NSURL URLWithString:(__bridge NSString *)s]; if (!u) return; if (!g_launched) { if (!g_urls) g_urls = [NSMutableArray array]; [g_urls addObject:u]; return; } id sd = g_scene.delegate, d = g_app->_del;
    if ([sd respondsToSelector:@selector(scene:openURLContexts:)]) { UIOpenURLContext *c = [UIOpenURLContext alloc]; c->_u = u; [sd scene:g_scene openURLContexts:[NSSet setWithObject:c]]; }
    else if ([d respondsToSelector:@selector(application:openURL:options:)]) [d application:g_app openURL:u options:@{}]; else if ([d respondsToSelector:@selector(application:openURL:sourceApplication:annotation:)]) [d application:g_app openURL:u sourceApplication:nil annotation:[NSNull null]]; else if ([d respondsToSelector:@selector(application:handleOpenURL:)]) [d application:g_app handleOpenURL:u];
}
static void command_cb(const char *n) { @autoreleasepool { uk_edit_command(@(n)); clk_set_dirty(); } }
static void terminate_cb(void) { active_cb(false); scene_call(@selector(sceneDidEnterBackground:)); app_call(@selector(applicationDidEnterBackground:)); post(UIApplicationDidEnterBackgroundNotification, g_app); id d = g_app->_del; if ([d respondsToSelector:@selector(applicationWillTerminate:)]) [d applicationWillTerminate:g_app]; post(UIApplicationWillTerminateNotification, g_app); [[NSUserDefaults standardUserDefaults] synchronize]; }

static UIWindow *storyboard_window(UIStoryboard *sb, id owner) {
    UIWindow *w = [owner respondsToSelector:@selector(window)] ? [owner window] : nil; if (!w) { w = [[UIWindow alloc] initWithFrame:(CGRect){CGPointZero, g_size}]; if ([owner respondsToSelector:@selector(setWindow:)]) [owner setWindow:w]; }
    w.rootViewController = [sb instantiateInitialViewController]; objc_setAssociatedObject(g_scene, "clkWindow", w, OBJC_ASSOCIATION_RETAIN); return w;
}
static void launched_cb(void) {
    @autoreleasepool {
        double sw, sh; clkhost_screen(&sw, &sh); if (is_pad()) g_size = CGSizeMake(1024, 768); if (getenv("CLOKEOS_IOS_SIZE")) { CGSize z = CGSizeFromString(@(getenv("CLOKEOS_IOS_SIZE"))); if (z.width > 100 && z.height > 100) g_size = z; }
        g_size.width = fmin(g_size.width, sw); g_size.height = fmin(g_size.height, sh);
        NSString *name = info()[@"CFBundleDisplayName"] ?: info()[@"CFBundleName"] ?: [NSProcessInfo processInfo].processName; CGSize want = g_size; clkhost_open_window(want.width, want.height, 320, 400, true, (__bridge CFStringRef)name); g_opened = YES;
        set_dark(clkhost_dark()); restack(); clk_set_frame_handler(frame_cb);
        id d = g_app->_del; NSDictionary *opts = nil; if (g_urls.count) opts = @{UIApplicationLaunchOptionsURLKey: g_urls[0]};
        UISceneSession *ses = [UISceneSession alloc]; UISceneConnectionOptions *co = [UISceneConnectionOptions alloc]; Class sc = [UIWindowScene class]; UIStoryboard *main = nil; UIWindow *win = nil;
        NSString *sbn = info()[is_pad() ? @"UIMainStoryboardFile~ipad" : @"UIMainStoryboardFile~iphone"] ?: info()[@"UIMainStoryboardFile"], *nib = info()[is_pad() ? @"NSMainNibFile~ipad" : @"NSMainNibFile~iphone"] ?: info()[@"NSMainNibFile"];
        if (!g_scenePlist) { g_scene = [[UIWindowScene alloc] initWithSession:ses connectionOptions:co]; if (sbn.length) win = storyboard_window(main = [UIStoryboard storyboardWithName:sbn bundle:nil], d); else if (nib.length) [[NSBundle mainBundle] loadNibNamed:nib owner:g_app options:nil]; d = g_app->_del; }
        if ([d respondsToSelector:@selector(application:willFinishLaunchingWithOptions:)]) [d application:g_app willFinishLaunchingWithOptions:opts];
        if ([d respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)]) [d application:g_app didFinishLaunchingWithOptions:opts]; else if ([d respondsToSelector:@selector(applicationDidFinishLaunching:)]) [d applicationDidFinishLaunching:g_app];
        post(UIApplicationDidFinishLaunchingNotification, g_app); g_launched = YES;
        if (g_scenePlist) {
            UISceneConfiguration *k = nil; ses->_conf = [[UISceneConfiguration alloc] initWithName:nil sessionRole:UIWindowSceneSessionRoleApplication];
            if ([d respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) k = [d application:g_app configurationForConnectingSceneSession:ses options:co]; if (!k) k = ses->_conf; ses->_conf = k; if (k.sceneClass) sc = k.sceneClass;
            g_scene = [[sc alloc] initWithSession:ses connectionOptions:co]; Class dc = k.delegateClass; id sd = dc ? [dc new] : nil; g_scene.delegate = sd; if (g_urls.count) { NSMutableSet *s = [NSMutableSet set]; for (NSURL *u in g_urls) { UIOpenURLContext *c = [UIOpenURLContext alloc]; c->_u = u; [s addObject:c]; } co->_urls = s; }
            if (k.storyboard) win = storyboard_window(k.storyboard, sd); if ([sd respondsToSelector:@selector(scene:willConnectToSession:options:)]) [sd scene:g_scene willConnectToSession:ses options:co]; post(UISceneWillConnectNotification, g_scene); scene_call(@selector(sceneWillEnterForeground:));
        } else if (g_urls.count) open_cb((__bridge CFStringRef)[g_urls[0] absoluteString]);
        if (win && win.isHidden) [win makeKeyAndVisible]; if (!g_key) [g_windows.lastObject makeKeyWindow]; active_cb(true); clk_set_dirty();
        const char *dump = getenv("CLOKEOS_IOS_DUMP"); if (dump) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(atof(dump) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ for (UIWindow *w in g_windows) fprintf(stderr, "%s\n", [[(id)w performSelector:@selector(recursiveDescription)] UTF8String]); });
    }
}
int UIApplicationMain(int argc, char **argv, NSString *principal, NSString *delegate) {
    @autoreleasepool {
        if (!principal) principal = info()[@"NSPrincipalClass"]; Class pc = principal ? NSClassFromString(principal) : Nil; if (![pc isSubclassOfClass:[UIApplication class]]) pc = [UIApplication class];
        g_scenePlist = info()[@"UIApplicationSceneManifest"]; if (![g_scenePlist isKindOfClass:[NSDictionary class]]) g_scenePlist = nil;
        g_app = [pc new]; g_app->_state = UIApplicationStateInactive; Class dc = delegate ? NSClassFromString(delegate) : Nil; if (delegate && !dc) NSLog(@"UIKit: Klasse %@ fehlt", delegate);
        if (dc) g_app.delegate = dc == pc ? (id)g_app : [dc new];
        if (g_scenePlist && ![g_scenePlist[@"UISceneConfigurations"] count] && ![g_app->_del respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) g_scenePlist = nil;
        static clkhost_callbacks cb = {launched_cb, render_cb, resized_cb, drags_cb, touch_cb, scroll_cb, hover_cb, key_cb, active_cb, set_dark, open_cb, command_cb, terminate_cb};
        NSString *name = info()[@"CFBundleDisplayName"] ?: info()[@"CFBundleName"] ?: [NSProcessInfo processInfo].processName; return clkhost_run(&cb, (__bridge CFStringRef)name);
    }
}
