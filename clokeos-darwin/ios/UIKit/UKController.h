/* Zusammenspiel von Controllern, Leisten und Präsentation */
#import "UK.h"
#pragma GCC visibility push(hidden)
@interface UIBarButtonItem () { @public UIView *_view; __weak UIView *_bar; UIBarButtonSystemItem _sys; int _space; BOOL _isBack; }   /* _space: 1 dehnbar, 2 fest */
- (void)ukRefresh;
@end
@interface UINavigationItem () { @public __weak UINavigationBar *_nbar; } - (void)ukChanged:(BOOL)animated; @end
@interface UINavigationBar () { @public NSMutableArray<UINavigationItem *> *_stack; __weak UINavigationController *_nc; CGFloat _ext, _largeH; BOOL _atEdge; }
- (CGFloat)ukFull;                                         /* Höhe in Ruhelage (mit großem Titel und Suchfeld) */
- (CGFloat)ukLarge;                                        /* Anteil des großen Titels */
- (void)ukSetEdge:(BOOL)atEdge; - (void)ukRebuild:(int)direction; - (void)ukStyle;
@end
@interface UIToolbar () { @public CGFloat _ext; } @end
@interface UITabBar () { @public __weak UITabBarController *_tc; CGFloat _ext; } - (void)ukBuildItems; @end
@interface UITabBarItem () { @public __weak UITabBar *_tbar; } @end
@interface UIBarAppearance () - (void)ukApplyTo:(UIView *)bg; @end
@interface UKBarBack : UIView - (void)ukUse:(UIBarAppearance *)a clear:(BOOL)c line:(int)edge; @end   /* edge: 1 unten, 2 oben */
@interface UIViewController () { @public UIEdgeInsets _barIns; int _ap; id _pres; __weak UIViewController *_presentedBy; UIViewController *_presentedC; BOOL _bp, _bd, _mt, _mf; NSArray *_segues; NSDictionary *_extern; }
- (void)ukSetBarInsets:(UIEdgeInsets)i; - (UIScrollView *)ukScroll; - (void)ukLayoutContainer; - (void)ukContentScrolled:(UIScrollView *)s;
- (UIPresentationController *)ukPres;
@end
@interface UKCoord : NSObject <UIViewControllerTransitionCoordinator> { @public NSMutableArray *_al, *_dn; UIView *_box; UIViewController *_f, *_t; NSTimeInterval _d; BOOL _an, _cancel, _inter; }
- (void)ukRunAlong; - (void)ukRunDone;
@end
@interface UIPresentationController () { @public UIView *_box, *_dim, *_card; UIViewController *_pd, *_pg; int _kind; BOOL _removed; id _trans; } - (void)ukLay; - (void)ukShow:(BOOL)a done:(void (^)(void))d; - (void)ukHide:(BOOL)a done:(void (^)(void))d; - (int)ukKind; @end
enum { FULL = 1, SHEET, FORM, POP, OVER, CUSTOM, CUSTOM_ALERT };
extern __strong UKCoord *uk_coord;
int uk_present_kind(UIViewController *c);
#pragma GCC visibility pop
