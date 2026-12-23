/* Innenleben von UICollectionView für UKCollection.m, UKCompose.m und UKDiffable.m */
#import "UK.h"
#pragma GCC visibility push(hidden)
NSMutableDictionary *uk_remap(NSDictionary *d, NSIndexPath *(^m)(NSIndexPath *), NSSet *r);
id uk_dup(id o);                                         /* flache Kopie aller Felder (NSCopying der Layout-Bausteine) */
@interface UICollectionViewLayoutAttributes () { @public BOOL _estW, _estH; int _cat; NSString *_kind; } @end
@interface UICollectionViewLayout () { @public __weak UICollectionView *_cview; NSMutableDictionary *_decor; BOOL _valid; }
- (BOOL)ukPrefer:(CGSize)z for:(UICollectionViewLayoutAttributes *)a;       /* gemessene Größe merken; YES: neu rechnen */
- (void)ukForget:(NSIndexPath *)p;                       /* nil: alles */
- (void)ukRemap:(NSIndexPath *(^)(NSIndexPath *))m without:(NSSet *)r;
- (int)ukOrth:(NSInteger)s rect:(CGRect *)r content:(CGFloat *)w;            /* quer rollender Abschnitt: Verhalten, sonst 0 */
- (CGFloat)ukSnap:(CGFloat)x section:(NSInteger)s velocity:(CGFloat)v;
- (UICollectionLayoutListConfiguration *)ukList:(NSInteger)s;
@end
@interface UICollectionReusableView () { @public NSString *_rid; UICollectionViewLayoutAttributes *_la; __weak UICollectionView *_cv; } @end
@interface UICollectionViewCell () { @public id _segue; BOOL _bcOwn; } - (void)ukToggle; @end
@protocol UKOutline - (NSInteger)ukLevel:(NSIndexPath *)p; - (BOOL)ukExpanded:(NSIndexPath *)p; - (void)ukToggle:(NSIndexPath *)p; @end   /* UKDiffable.m */
@interface UIListContentView (UKPrivate) - (CGFloat)ukTextX; @end
@interface UICollectionViewListCell () - (void)ukList:(UICollectionLayoutListConfiguration *)c at:(NSIndexPath *)p count:(NSInteger)n; @end
@interface UICollectionView ()
- (void)ukUpdate:(NSIndexPath *(^)(NSIndexPath *old))map reload:(NSSet<NSIndexPath *> *)r animated:(BOOL)a completion:(void (^)(BOOL))c;
- (UIScrollView *)ukOrthView:(NSInteger)s; - (void)ukInvalidate; - (void)ukBeforeUpdate;
@end
#pragma GCC visibility pop
