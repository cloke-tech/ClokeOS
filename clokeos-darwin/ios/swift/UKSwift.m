#import "UKSwift.h"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
@implementation UIAction (UKSwift)
- (instancetype)initUkTitle:(NSString *)t subtitle:(NSString *)s image:(UIImage *)i identifier:(UIActionIdentifier)d discoverability:(NSString *)dt
                 attributes:(UIMenuElementAttributes)a state:(UIMenuElementState)st handler:(UIActionHandler)h {
    UIAction *x = [UIAction actionWithTitle:t image:i identifier:d handler:h];
    x.discoverabilityTitle = dt; x.attributes = a; x.state = st;
    if (s && [x respondsToSelector:@selector(setSubtitle:)]) [x performSelector:@selector(setSubtitle:) withObject:s];
    return x;
}
@end
@implementation UIMenu (UKSwift)
- (instancetype)initUkTitle:(NSString *)t image:(UIImage *)i identifier:(UIMenuIdentifier)d options:(UIMenuOptions)o children:(NSArray<UIMenuElement *> *)c {
    return [UIMenu menuWithTitle:t image:i identifier:d options:o children:c];
}
@end
@implementation UIButton (UKSwift)
- (instancetype)initUkType:(UIButtonType)t primaryAction:(UIAction *)a { return [[self class] buttonWithType:t primaryAction:a]; }
@end
@implementation UIBarButtonItem (UKSwift)
- (instancetype)initUkItem:(UIBarButtonSystemItem)s primaryAction:(UIAction *)a menu:(UIMenu *)m { return [self initWithBarButtonSystemItem:s primaryAction:a menu:m]; }
- (instancetype)initUkTitle:(NSString *)t image:(UIImage *)i primaryAction:(UIAction *)a menu:(UIMenu *)m {
    if ((self = [self initWithTitle:t style:UIBarButtonItemStylePlain target:nil action:NULL])) {
        if (i) self.image = i;
        self.menu = m;
        if (a) { self.primaryAction = a; if (t) self.title = t; if (i) self.image = i; }
    }
    return self;
}
@end
