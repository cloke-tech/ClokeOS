// UserNotifications für ClokeOS: Inhalte und Anfragen sind echte Objekte; zugestellt wird nichts, solange ClokeOS keinen Mitteilungsdienst hat.
// Die Erlaubnis gilt darum als verweigert, und Programme erfahren das.
#import <UserNotifications/UserNotifications.h>
NSErrorDomain const UNErrorDomain = @"UNErrorDomain";
NSString *const UNNotificationDefaultActionIdentifier = @"com.apple.UNNotificationDefaultActionIdentifier", *const UNNotificationDismissActionIdentifier = @"com.apple.UNNotificationDismissActionIdentifier";

@implementation UNNotificationContent {
@public NSArray *_att; NSNumber *_badge; NSString *_body, *_cat, *_title, *_sub, *_thread, *_launch, *_target, *_filter; NSDictionary *_info; UNNotificationSound *_sound; UNNotificationInterruptionLevel _level; double _rel; }
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (instancetype)init { if ((self = [super init])) { _att = @[]; _body = _cat = _title = _sub = _thread = _launch = @""; _info = @{}; _level = UNNotificationInterruptionLevelActive; } return self; }
- (id)ukCopy:(Class)k {
    UNNotificationContent *n = [k new]; n->_att = _att; n->_badge = _badge; n->_body = _body; n->_cat = _cat; n->_title = _title; n->_sub = _sub; n->_thread = _thread; n->_launch = _launch;
    n->_target = _target; n->_filter = _filter; n->_info = _info; n->_sound = _sound; n->_level = _level; n->_rel = _rel; return n;
}
- (id)copyWithZone:(NSZone *)z { return [self ukCopy:UNNotificationContent.class]; } - (id)mutableCopyWithZone:(NSZone *)z { return [self ukCopy:UNMutableNotificationContent.class]; }
- (NSArray *)attachments { return _att; } - (NSNumber *)badge { return _badge; } - (NSString *)body { return _body; } - (NSString *)categoryIdentifier { return _cat; } - (NSString *)title { return _title; }
- (NSString *)subtitle { return _sub; } - (NSString *)threadIdentifier { return _thread; } - (NSString *)launchImageName { return _launch; } - (NSString *)targetContentIdentifier { return _target; }
- (NSString *)filterCriteria { return _filter; } - (NSDictionary *)userInfo { return _info; } - (UNNotificationSound *)sound { return _sound; } - (UNNotificationInterruptionLevel)interruptionLevel { return _level; } - (double)relevanceScore { return _rel; }
@end
@implementation UNMutableNotificationContent
@dynamic attachments, badge, body, categoryIdentifier, title, subtitle, threadIdentifier, launchImageName, targetContentIdentifier, filterCriteria, userInfo, sound, interruptionLevel, relevanceScore;
- (void)setAttachments:(NSArray *)v { _att = [v copy]; } - (void)setBadge:(NSNumber *)v { _badge = v; } - (void)setBody:(NSString *)v { _body = [v copy]; } - (void)setCategoryIdentifier:(NSString *)v { _cat = [v copy]; }
- (void)setTitle:(NSString *)v { _title = [v copy]; } - (void)setSubtitle:(NSString *)v { _sub = [v copy]; } - (void)setThreadIdentifier:(NSString *)v { _thread = [v copy]; } - (void)setLaunchImageName:(NSString *)v { _launch = [v copy]; }
- (void)setTargetContentIdentifier:(NSString *)v { _target = [v copy]; } - (void)setFilterCriteria:(NSString *)v { _filter = [v copy]; } - (void)setUserInfo:(NSDictionary *)v { _info = [v copy]; } - (void)setSound:(UNNotificationSound *)v { _sound = v; }
- (void)setInterruptionLevel:(UNNotificationInterruptionLevel)v { _level = v; } - (void)setRelevanceScore:(double)v { _rel = v; }
@end
@implementation UNNotificationSound + (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; }
+ (UNNotificationSound *)defaultSound { static UNNotificationSound *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [[self alloc] initWithCoder:(id)nil]; }); return s; } + (instancetype)soundNamed:(NSString *)n { return (id)self.defaultSound; }
@end
@implementation UNNotificationTrigger { @public BOOL _rep; } + (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; } - (BOOL)repeats { return _rep; } @end
@implementation UNTimeIntervalNotificationTrigger { double _t; NSDate *_from; } - (NSTimeInterval)timeInterval { return _t; }
+ (instancetype)triggerWithTimeInterval:(NSTimeInterval)t repeats:(BOOL)r { UNTimeIntervalNotificationTrigger *x = [[self alloc] initWithCoder:(id)nil]; x->_t = t; x->_rep = r; x->_from = [NSDate date]; return x; }
- (NSDate *)nextTriggerDate { return [_from dateByAddingTimeInterval:_t]; }
@end
@implementation UNNotificationRequest { NSString *_i; UNNotificationContent *_c; UNNotificationTrigger *_t; }
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; }
+ (instancetype)requestWithIdentifier:(NSString *)i content:(UNNotificationContent *)c trigger:(UNNotificationTrigger *)t { UNNotificationRequest *r = [[self alloc] initWithCoder:(id)nil]; r->_i = [i copy]; r->_c = [c copy]; r->_t = t; return r; }
- (NSString *)identifier { return _i; } - (UNNotificationContent *)content { return _c; } - (UNNotificationTrigger *)trigger { return _t; }
@end
@implementation UNNotificationAction { NSString *_i, *_t; UNNotificationActionOptions _o; }
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; }
+ (instancetype)actionWithIdentifier:(NSString *)i title:(NSString *)t options:(UNNotificationActionOptions)o { UNNotificationAction *a = [[self alloc] initWithCoder:(id)nil]; a->_i = [i copy]; a->_t = [t copy]; a->_o = o; return a; }
+ (instancetype)actionWithIdentifier:(NSString *)i title:(NSString *)t options:(UNNotificationActionOptions)o icon:(UNNotificationActionIcon *)c { return [self actionWithIdentifier:i title:t options:o]; }
- (NSString *)identifier { return _i; } - (NSString *)title { return _t; } - (UNNotificationActionOptions)options { return _o; } - (UNNotificationActionIcon *)icon { return nil; }
@end
@implementation UNNotificationCategory { NSString *_i; NSArray *_a, *_n; UNNotificationCategoryOptions _o; }
+ (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; }
+ (instancetype)categoryWithIdentifier:(NSString *)i actions:(NSArray *)a intentIdentifiers:(NSArray *)n options:(UNNotificationCategoryOptions)o { UNNotificationCategory *c = [[self alloc] initWithCoder:(id)nil]; c->_i = [i copy]; c->_a = [a copy]; c->_n = [n copy]; c->_o = o; return c; }
+ (instancetype)categoryWithIdentifier:(NSString *)i actions:(NSArray *)a intentIdentifiers:(NSArray *)n hiddenPreviewsBodyPlaceholder:(NSString *)p options:(UNNotificationCategoryOptions)o { return [self categoryWithIdentifier:i actions:a intentIdentifiers:n options:o]; }
- (NSString *)identifier { return _i; } - (NSArray *)actions { return _a; } - (NSArray *)intentIdentifiers { return _n; } - (UNNotificationCategoryOptions)options { return _o; }
@end
@implementation UNNotificationSettings + (BOOL)supportsSecureCoding { return YES; } - (void)encodeWithCoder:(NSCoder *)c {} - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (id)copyWithZone:(NSZone *)z { return self; }
- (UNAuthorizationStatus)authorizationStatus { return UNAuthorizationStatusDenied; } - (UNNotificationSetting)soundSetting { return UNNotificationSettingDisabled; } - (UNNotificationSetting)badgeSetting { return UNNotificationSettingDisabled; }
- (UNNotificationSetting)alertSetting { return UNNotificationSettingDisabled; } - (UNNotificationSetting)notificationCenterSetting { return UNNotificationSettingDisabled; } - (UNNotificationSetting)lockScreenSetting { return UNNotificationSettingDisabled; }
- (UNAlertStyle)alertStyle { return UNAlertStyleNone; }
@end
static void later(dispatch_block_t b) { dispatch_async(dispatch_get_global_queue(0, 0), b); }
@implementation UNUserNotificationCenter { NSSet *_cats; } @synthesize delegate = _delegate;
+ (UNUserNotificationCenter *)currentNotificationCenter { static id c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [[self alloc] initUK]; }); return c; }
- (instancetype)initUK { if ((self = [super init])) _cats = [NSSet set]; return self; } - (BOOL)supportsContentExtensions { return NO; }
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)o completionHandler:(void (^)(BOOL, NSError *))h { later(^{ h(NO, nil); }); }
- (void)setNotificationCategories:(NSSet *)c { _cats = [c copy]; } - (void)getNotificationCategoriesWithCompletionHandler:(void (^)(NSSet *))h { NSSet *c = _cats; later(^{ h(c); }); }
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *))h { later(^{ h([[UNNotificationSettings alloc] initWithCoder:(id)nil]); }); }
- (void)addNotificationRequest:(UNNotificationRequest *)r withCompletionHandler:(void (^)(NSError *))h { if (h) later(^{ h([NSError errorWithDomain:UNErrorDomain code:UNErrorCodeNotificationsNotAllowed userInfo:nil]); }); }
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray *))h { later(^{ h(@[]); }); } - (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray *))h { later(^{ h(@[]); }); }
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)i {} - (void)removeAllPendingNotificationRequests {} - (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)i {} - (void)removeAllDeliveredNotifications {}
- (void)setBadgeCount:(NSInteger)n withCompletionHandler:(void (^)(NSError *))h { if (h) later(^{ h(nil); }); }
@end
