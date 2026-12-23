/* Innenleben von ClokeOS' UIKit (docs/ios-apps.md). Übersetzt gegen Apples Header aus dem lokalen Testsysroot (ios/testsdk.py), damit
 * Klassenlayouts, Selektoren und Konstanten zu fertigen iOS-Programmen passen; der Code hier ist eigener.
 *
 * Einige Klassen gibt es unter demselben Namen auch in AppKit, das im selben Prozess das Fenster stellt (ios/host). ios/machoplat.py
 * ändert in den Objektdateien ihren Laufzeitnamen von NS... in UK...; die Symbole, gegen die Programme linken, behalten Apples Namen. */
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "CLKLayer.h"
#include "clkhost.h"

#pragma GCC visibility push(hidden)
void uk_missing(const char *what);                       /* einmal je Name auf stderr: "[clokeos-uikit] fehlt: ..." */
NSString *uk_l(NSString *en, NSString *de);              /* eigene Beschriftungen (Abbrechen, Fertig …) */
static inline double uk_px(double v) { double s = clkhost_scale(); return round(v * s) / s; }
static inline double uk_ceil(double v) { double s = clkhost_scale(); return ceil(v * s - 1e-4) / s; }
static inline CGRect uk_px_rect(CGRect r) { double x = uk_px(r.origin.x), y = uk_px(r.origin.y); return CGRectMake(x, y, uk_px(CGRectGetMaxX(r)) - x, uk_px(CGRectGetMaxY(r)) - y); }

/* --- Farben, Schriften, Bilder --- */
@interface UIColor (UKPrivate)
- (BOOL)ukDynamic;
- (UIImage *)ukPattern;
@end
UIColor *uk_dyn(uint32_t light, uint32_t dark);          /* 0xRRGGBBAA */
@interface UIFont (UKPrivate)
- (CGFontRef)ukCGFont;
- (UIFontWeight)ukWeight;
- (BOOL)ukItalic;
@end
UIFont *uk_font(CGFloat size, UIFontWeight w);
@interface UIImage (UKPrivate)
- (UIImage *)ukTinted:(UIColor *)c;
- (BOOL)ukIsTemplate:(BOOL)automatic;                    /* automatic: was "automatisch" hier bedeutet (Leisten, Knöpfe: Vorlage) */
@end
UIImage *uk_symbol(NSString *name, CGFloat size, UIFontWeight w);    /* eigene Zeichnungen für gängige Symbolnamen */
UIImage *uk_image_from_file(NSString *path, CGFloat scale);
id uk_carved_color(NSString *name, NSBundle *b);         /* Assets.car */
UIImage *uk_car_image(NSString *name, NSBundle *b, UITraitCollection *t);
NSData *uk_car_data(NSString *name, NSBundle *b);
CGImageRef uk_png(NSData *d) CF_RETURNS_RETAINED;        /* auch Apples CgBI-Fassung aus iOS-Bundles */

/* --- Textsatz (UKText.m) --- */
typedef struct { NSRange range; CGFloat x, y, width, ascent, descent, height; BOOL cut; } UKLine;   /* y: Oberkante; Grundlinie bei y + ascent */
@interface UKLayout : NSObject {
@public
    NSAttributedString *text; UKLine *lines; int count, cap; CGSize used; CGFloat *adv; BOOL truncated; CGFloat scale;
}
+ (instancetype)layout:(NSAttributedString *)s width:(CGFloat)w maxLines:(NSInteger)n mode:(NSLineBreakMode)m;
- (void)drawAt:(CGPoint)p;
- (void)drawAt:(CGPoint)p range:(NSRange)r background:(BOOL)bg;
- (CGRect)caretAt:(NSUInteger)i;
- (NSUInteger)indexAt:(CGPoint)p;
- (NSArray<NSValue *> *)rectsFor:(NSRange)r;
@end
NSAttributedString *uk_attr(NSString *s, UIFont *f, UIColor *c, NSTextAlignment a, NSLineBreakMode m);

/* --- Traits --- */
@interface UITraitCollection (UKPrivate)
- (id)ukValue:(NSString *)k;
- (UITraitCollection *)ukWith:(NSString *)k value:(id)v;
@end
void uk_with_traits(UITraitCollection *t, void (^b)(void));

/* --- Ansichten --- */
@interface UILayoutGuide (UKPrivate)
- (void)ukSetOwner:(UIView *)v;
@property (nonatomic) int ukKind;                        /* 0 frei, 1 Sicherheitsbereich, 2 Ränder, 3 lesbare Breite, 4 Inhalt, 5 Rahmen, 6 Tastatur */
@property (nonatomic) CGRect ukFrame;
@end
@interface UIView (UKPrivate)
- (UIViewController *)ukController;
- (void)ukSetController:(UIViewController *)c;
- (void)ukSetWindow:(UIWindow *)w;
- (void)ukSuperSafeAreaChanged;
- (UIEdgeInsets)ukExtraSafeArea;
- (void)ukTraitsChanged:(UITraitCollection *)old;
- (BOOL)ukDrawsSelf;
- (void)ukTintChanged;
- (NSMutableArray<UILayoutGuide *> *)ukGuides;
- (void)ukConstraintsChanged;                            /* nächster Durchlauf rechnet neu */
- (BOOL)ukUsesSolver;                                    /* translatesAutoresizingMaskIntoConstraints == NO */
- (void)ukSetFrameFromSolver:(CGRect)f;
- (CGFloat)ukWrapWidth; - (void)ukSetWrapWidth:(CGFloat)w;      /* umbrechende Texte: vom Löser festgelegte Breite */
- (CGFloat)ukBaseline:(BOOL)last;                        /* Abstand der Grundlinie von der Oberkante (first) bzw. Unterkante (last) */
- (NSMutableArray<NSLayoutConstraint *> *)ukConstraintList;
- (UIScrollView *)ukEnclosingScroll;
@end
void uk_layout_solve(UIView *root);                      /* UKAuto.m: rechnet die Unteransichten von root */
CGSize uk_layout_fit(UIView *v, CGSize target, UILayoutPriority h, UILayoutPriority ver);
BOOL uk_layout_has(UIView *v);
extern BOOL uk_animating; extern int uk_no_anim;
void uk_spring(NSTimeInterval d, void (^a)(void), void (^done)(BOOL));   /* Bewegung der Systemteile */

@interface UIWindow (UKPrivate)
- (void)ukResize:(CGSize)s;
@end
@interface UIViewController (UKPrivate)
- (void)ukAppear:(BOOL)on animated:(BOOL)a; - (void)ukAppeared:(BOOL)on animated:(BOOL)a;
- (UIEdgeInsets)ukBarInsets;
- (void)ukSetParent:(UIViewController *)p;
- (void)ukAdjustScroll;
- (BOOL)ukVisible;
- (UIViewController *)ukTop;
- (void)ukSetStoryboard:(UIStoryboard *)s; - (void)ukSetSegues:(NSArray *)s; - (void)ukSetNib:(NSString *)n bundle:(NSBundle *)b;
- (void)ukSetPresenting:(UIViewController *)c;
@end
@interface UINavigationItem (UKPrivate)
- (void)ukSetBar:(UINavigationBar *)b;
@end
@interface UIBarButtonItem (UKPrivate)
- (UIView *)ukViewFor:(UIView *)bar;
- (UIBarButtonSystemItem)ukSystem;
- (void)ukSetOwner:(UIView *)bar;
@end
@interface UIControl (UKPrivate)
- (void)ukSend:(UIControlEvents)e event:(UIEvent *)ev;
@end

/* --- Ereignisse --- */
@interface UITouch (UKPrivate)
- (void)ukSet:(int)phase at:(CGPoint)p time:(NSTimeInterval)t taps:(int)n view:(UIView *)v window:(UIWindow *)w;
- (NSMutableArray<UIGestureRecognizer *> *)ukGestures;
@end
@interface UIEvent (UKPrivate)
- (instancetype)initTouches:(NSSet<UITouch *> *)t mods:(UIKeyModifierFlags)m;
@end
@interface UIGestureRecognizer (UKPrivate)
- (void)ukSetView:(UIView *)v;
- (BOOL)ukWants:(UITouch *)t;
- (void)ukDeliver:(int)phase touches:(NSSet<UITouch *> *)t event:(UIEvent *)e;
- (void)ukReset;
- (BOOL)ukBlocked;
- (BOOL)ukDone;
@end
void uk_gestures_settle(void);
@interface UIScrollView (UKPrivate) - (void)ukScrolled; - (void)ukRefreshChanged; @end   /* UKController.m, UKScroll.m */
BOOL uk_scroll_wheel(UIView *v, CGPoint p, double dx, double dy);
void uk_open_menu(UIView *from, CGRect r, UIMenu *menu, void (^closed)(void));     /* UKAlert.m */
BOOL uk_context_menu(UIView *v, CGPoint p);              /* rechte Maustaste, langes Drücken */
void uk_edit_command(NSString *name);
NSArray *uk_nib_load(NSString *path, id owner, NSDictionary *options, NSBundle *b);
id uk_nib_storyboard(NSString *path, NSString *ident, NSBundle *b, UIStoryboard *sb);
@interface UKAny : NSObject @end
#pragma GCC visibility pop
