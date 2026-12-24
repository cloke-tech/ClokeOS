// Wege in unser UIKit, die Apples Header für Swift sperren; nur für ios/swift/UIKit.swift (umgesetzt in ios/swift/UKSwift.m)
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface UIAction (UKSwift)
- (instancetype)initUkTitle:(NSString *)t subtitle:(nullable NSString *)s image:(nullable UIImage *)i identifier:(nullable UIActionIdentifier)d
             discoverability:(nullable NSString *)dt attributes:(UIMenuElementAttributes)a state:(UIMenuElementState)st handler:(UIActionHandler)h;
@end
@interface UIMenu (UKSwift)
- (instancetype)initUkTitle:(NSString *)t image:(nullable UIImage *)i identifier:(nullable UIMenuIdentifier)d options:(UIMenuOptions)o children:(NSArray<UIMenuElement *> *)c;
@end
@interface UIButton (UKSwift)
- (instancetype)initUkType:(UIButtonType)t primaryAction:(nullable UIAction *)a;
@end
@interface UIBarButtonItem (UKSwift)
- (instancetype)initUkItem:(UIBarButtonSystemItem)s primaryAction:(nullable UIAction *)a menu:(nullable UIMenu *)m;
- (instancetype)initUkTitle:(nullable NSString *)t image:(nullable UIImage *)i primaryAction:(nullable UIAction *)a menu:(nullable UIMenu *)m;
@end
NS_ASSUME_NONNULL_END
