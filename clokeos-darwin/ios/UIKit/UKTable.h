/* Innenleben der Tabellenzelle für UKTable.m und UKNib.m */
#import "UK.h"
#pragma GCC visibility push(hidden)
@interface UITableViewCell () { @public UIView *_content, *_bgv, *_sbv, *_defSel, *_sep, *_acc, *_av, *_confBg, *_grip; UILabel *_tl, *_dl; UIImageView *_iv; UIButton *_editBtn; NSString *_rid; UITableViewCellStyle _style; UITableViewCellAccessoryType _at; UITableViewCellSelectionStyle _selStyle; int _editStyle; BOOL _sel, _hl, _edit, _canMove, _bgSet, _corner; __weak UITableView *_table; id<UIContentConfiguration> _cc; UIView<UIContentView> *_cv; UIBackgroundConfiguration *_bc; UITableViewCellConfigurationUpdateHandler _upd; id _segue; }
- (void)ukAccessory; - (void)ukEditControls; - (CGFloat)ukHeight:(CGFloat)w;
@end
@interface UITableViewHeaderFooterView () { @public int _kind; } - (void)ukKind:(int)k; - (CGFloat)ukHeight:(CGFloat)w; @end
@interface UITableView () { @public BOOL _sepSet; } - (void)ukCommit:(UITableViewCellEditingStyle)s cell:(UITableViewCell *)c; - (void)ukReorder:(UIPanGestureRecognizer *)g; - (void)ukReveal:(UITableViewCell *)c; @end
#pragma GCC visibility pop
