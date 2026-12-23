/* Suche (UISearchController), geteilte Ansicht, blätternde Seiten, altes Aktionsblatt und die Buchstabenleiste für Listen */
#import "UKController.h"

#pragma mark - Suche

@interface UISearchBar (UKPriv) - (void)ukCancel; - (void)ukScope; @end
@interface UISearchController () { UIViewController *_res; UISearchBar *_bar; __weak UIViewController *_host; BOOL _act, _forced, _shows, _autoRes, _autoCancel, _autoScope; } - (void)ukUpdate; - (void)ukBegin; @end

/* Der Delegate der Leiste gehört der App, deshalb hört der Controller über eine Unterklasse mit. */
@interface UKSearchBar : UISearchBar { @public __weak UISearchController *_sc2; } @end
@implementation UKSearchBar
- (void)ukCancel { [super ukCancel]; _sc2.active = NO; }
- (void)ukScope { [super ukScope]; [_sc2 ukUpdate]; }
- (void)setText:(NSString *)t { [super setText:t]; if (_sc2.isActive) [_sc2 ukUpdate]; }
@end

@implementation UISearchController
@synthesize delegate = _del, searchResultsUpdater = _upd, obscuresBackgroundDuringPresentation = _obs, dimsBackgroundDuringPresentation = _dims, hidesNavigationBarDuringPresentation = _hides, scopeBarActivation = _sba, searchSuggestions = _sug, ignoresSearchSuggestionsForSearchBarPlacementStacked = _ign, searchControllerObservedScrollView = _osv;
- (void)ukSetupSearch { _obs = _hides = _autoRes = _autoCancel = _autoScope = YES; UKSearchBar *b = [[UKSearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 52)]; b->_sc2 = self; _bar = b; UITextField *f = b.searchTextField; [f addTarget:self action:@selector(ukBegin) forControlEvents:UIControlEventEditingDidBegin]; [f addTarget:self action:@selector(ukUpdate) forControlEvents:UIControlEventEditingChanged]; }
- (instancetype)initWithSearchResultsController:(UIViewController *)r { if ((self = [super initWithNibName:nil bundle:nil])) { _res = r; [self ukSetupSearch]; } return self; }
- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b { if ((self = [super initWithNibName:n bundle:b])) [self ukSetupSearch]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) [self ukSetupSearch]; return self; }
- (UISearchBar *)searchBar { return _bar; } - (UIViewController *)searchResultsController { return _res; } - (UINavigationItemSearchBarPlacement)searchBarPlacement { return UINavigationItemSearchBarPlacementStacked; }
- (BOOL)automaticallyShowsCancelButton { return _autoCancel; } - (void)setAutomaticallyShowsCancelButton:(BOOL)b { _autoCancel = b; } - (BOOL)automaticallyShowsScopeBar { return _autoScope; } - (void)setAutomaticallyShowsScopeBar:(BOOL)b { _autoScope = b; }
- (BOOL)automaticallyShowsSearchResultsController { return _autoRes; } - (void)setAutomaticallyShowsSearchResultsController:(BOOL)b { _autoRes = b; [self ukPlace]; } - (BOOL)showsSearchResultsController { return _shows; } - (void)setShowsSearchResultsController:(BOOL)b { _shows = b; _autoRes = NO; [self ukPlace]; }
- (BOOL)isActive { return _act; } - (void)setActive:(BOOL)a { if (a == _act) return; if (a) { [self ukOpen]; [_bar becomeFirstResponder]; } else [self ukClose]; }
- (void)ukBegin { [self ukOpen]; }
/* Inhalt, über den die Ergebnisse gelegt werden: der Controller, zu dem die Leiste gehört */
- (UIViewController *)ukHost { for (UIView *v = _bar; v; v = v.superview) if ([v isKindOfClass:[UINavigationBar class]]) return ((UINavigationBar *)v)->_nc.topViewController; for (UIResponder *r = _bar; r; r = r.nextResponder) if ([r isKindOfClass:[UIViewController class]]) return (id)r; return nil; }
- (void)ukOpen {
    if (_act) return; id<UISearchControllerDelegate> d = _del; if ([d respondsToSelector:@selector(willPresentSearchController:)]) [d willPresentSearchController:self]; _act = YES; _host = [self ukHost];
    if (_autoCancel) [_bar setShowsCancelButton:YES animated:YES]; [self ukUpdate]; if ([d respondsToSelector:@selector(didPresentSearchController:)]) dispatch_async(dispatch_get_main_queue(), ^{ [d didPresentSearchController:self]; });
}
- (void)ukClose {
    id<UISearchControllerDelegate> d = _del; if ([d respondsToSelector:@selector(willDismissSearchController:)]) [d willDismissSearchController:self]; _act = NO; [_bar resignFirstResponder]; _bar.text = nil; if (_autoCancel) [_bar setShowsCancelButton:NO animated:YES];
    [self ukPlace]; [_upd updateSearchResultsForSearchController:self]; if ([d respondsToSelector:@selector(didDismissSearchController:)]) dispatch_async(dispatch_get_main_queue(), ^{ [d didDismissSearchController:self]; });
}
- (void)ukUpdate { if (!_act) return; [_upd updateSearchResultsForSearchController:self]; [self ukPlace]; }
- (void)ukPlace {
    UIViewController *h = _host; BOOL on = _act && _res && h && (_autoRes ? _bar.text.length > 0 : _shows); UIView *v = on ? _res.view : _res.viewIfLoaded;
    if (on == (v.superview != nil)) return;
    if (on) { UIView *b = h.view; [h addChildViewController:_res]; v.translatesAutoresizingMaskIntoConstraints = YES; v.autoresizingMask = 18;
        UIScrollView *s = [b isKindOfClass:[UIScrollView class]] ? (id)b : nil; UIView *box = s && s.superview ? s.superview : b; v.frame = s ? s.frame : b.bounds; if (!v.backgroundColor) v.backgroundColor = [UIColor systemBackgroundColor]; [_res ukSetBarInsets:h->_barIns]; [box addSubview:v]; [_res didMoveToParentViewController:h]; if (h.ukVisible && !_res.ukVisible) { [_res ukAppear:YES animated:NO]; [_res ukAppeared:YES animated:NO]; } }
    else { [_res ukAppear:NO animated:NO]; [_res willMoveToParentViewController:nil]; [v removeFromSuperview]; [_res ukAppeared:NO animated:NO]; [_res removeFromParentViewController]; _res->_barIns = UIEdgeInsetsZero; }
}
- (NSTimeInterval)transitionDuration:(id)c { return .3; } - (void)animateTransition:(id)c { [c completeTransition:YES]; }
@end

#pragma mark - Geteilte Ansicht

/* Breite Fenster zeigen die Spalten nebeneinander, schmale legen sie in einen gemeinsamen Navigationsstapel (wie auf dem iPhone). */
#define UKWIDE 700.0
@interface UISplitViewController () { UIViewController *_col[4]; NSArray *_classic; NSMutableArray<UIViewController *> *_moved; UIViewController *_second; UIView *_box, *_line, *_line2; BOOL _narrow, _known, _hidePrim; UISplitViewControllerStyle _style; UIBarButtonItem *_btn; UISplitViewControllerDisplayMode _want; } @end
@implementation UISplitViewController
@synthesize delegate = _del, showsSecondaryOnlyButton = _sso, preferredSplitBehavior = _psb, presentsWithGesture = _pwg, displayModeButtonVisibility = _dbv, preferredPrimaryColumnWidthFraction = _pf, preferredPrimaryColumnWidth = _pw, minimumPrimaryColumnWidth = _pmin, maximumPrimaryColumnWidth = _pmax, preferredSupplementaryColumnWidthFraction = _sf, preferredSupplementaryColumnWidth = _sw, minimumSupplementaryColumnWidth = _smin, maximumSupplementaryColumnWidth = _smax, primaryEdge = _edge, primaryBackgroundStyle = _pbs;
- (void)ukInit { _pwg = YES; _pf = _pw = _pmin = _pmax = _sf = _sw = _smin = _smax = UISplitViewControllerAutomaticDimension; _moved = [NSMutableArray array]; }
- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b { if ((self = [super initWithNibName:n bundle:b])) [self ukInit]; return self; }
- (instancetype)initWithStyle:(UISplitViewControllerStyle)s { if ((self = [self initWithNibName:nil bundle:nil])) _style = s; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { [self ukInit]; if ([c containsValueForKey:@"UISplitViewControllerStyle"]) _style = [c decodeIntegerForKey:@"UISplitViewControllerStyle"]; NSArray *v = [c containsValueForKey:@"UIViewControllers"] ? [c decodeObjectForKey:@"UIViewControllers"] : self.childViewControllers; if (v.count) self.viewControllers = v; } return self; }
- (UISplitViewControllerStyle)style { return _style; } - (UISplitViewControllerSplitBehavior)splitBehavior { return UISplitViewControllerSplitBehaviorTile; } - (BOOL)isCollapsed { return self.isViewLoaded ? _narrow : [UIScreen mainScreen].bounds.size.width < UKWIDE; }
- (void)loadView { UIView *v = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds]; v.autoresizingMask = 18; v.backgroundColor = [UIColor systemBackgroundColor]; self.view = v; _box = [[UIView alloc] initWithFrame:v.bounds]; [v addSubview:_box]; _line = [UIView new]; _line2 = [UIView new]; _line.backgroundColor = _line2.backgroundColor = [UIColor separatorColor]; }
static UINavigationController *in_nav(UIViewController *c) { if (!c || [c isKindOfClass:[UINavigationController class]]) return (id)c; return c.navigationController ?: [[UINavigationController alloc] initWithRootViewController:c]; }
/* Spalten */
- (void)ukTake:(UIViewController *)c { if (c && c.parentViewController != self) [self addChildViewController:c], [c didMoveToParentViewController:self]; }
- (void)ukDrop:(UIViewController *)c { if (!c || c.parentViewController != self) return; [c willMoveToParentViewController:nil]; BOOL vis = c.ukVisible; if (vis) [c ukAppear:NO animated:NO]; [c.viewIfLoaded removeFromSuperview]; if (vis) [c ukAppeared:NO animated:NO]; [c removeFromParentViewController]; }
- (NSArray *)viewControllers { if (_style) { NSMutableArray *a = [NSMutableArray array]; for (int i = 0; i < 3; i++) if (_col[i]) [a addObject:_col[i]]; return a; } if (_narrow && _known && _classic.count) return @[_classic[0]]; return _classic ?: @[]; }
- (void)setViewControllers:(NSArray<UIViewController *> *)v { if (_style) { for (int i = 0; i < 3 && i < (int)v.count; i++) [self setViewController:v[i] forColumn:v.count == 2 && i == 1 ? UISplitViewControllerColumnSecondary : i]; return; } [self ukPutBack]; for (UIViewController *c in _classic) if (![v containsObject:c]) [self ukDrop:c]; _classic = [v copy]; for (UIViewController *c in v) [self ukTake:c]; [self ukAgain]; }
- (void)setViewController:(UIViewController *)c forColumn:(UISplitViewControllerColumn)k { if (k < 0 || k > 3) return; [self ukPutBack]; UIViewController *n = k == UISplitViewControllerColumnCompact ? c : in_nav(c); if (n == _col[k]) { [self ukAgain]; return; } [self ukDrop:_col[k]]; _col[k] = n; [self ukTake:n]; [self ukAgain]; }
- (UIViewController *)viewControllerForColumn:(UISplitViewControllerColumn)k { return k >= 0 && k < 4 ? _col[k] : nil; }
- (UIViewController *)ukPrimary { return _style ? _col[0] ?: _col[1] : _classic.firstObject; } - (UIViewController *)ukSecondary { return _style ? _col[2] : _classic.count > 1 ? _classic[1] : nil; } - (void)ukReplaceSecondary:(UIViewController *)c { if (_style) { c = in_nav(c); [self ukDrop:_col[2]]; _col[2] = c; } else { [self ukDrop:self.ukSecondary]; if (_classic.count) _classic = @[_classic[0], c]; } [self ukTake:c]; }
/* Schmal: Inhalt der zweiten Spalte wandert auf den Stapel der ersten und beim Verbreitern zurück. */
- (void)ukPutBack { if (!_moved.count) return; NSArray *m = [_moved copy]; [_moved removeAllObjects]; UINavigationController *p = (id)self.ukPrimary, *s = (id)_second; NSMutableArray *rest = [NSMutableArray array], *back = [NSMutableArray array]; BOOL after = NO; for (UIViewController *c in p.viewControllers) { if (c == m.firstObject) after = YES; [after ? back : rest addObject:c]; } if (rest.count) [p setViewControllers:rest animated:NO]; if (![back count]) back = [m mutableCopy]; if ([s isKindOfClass:[UINavigationController class]]) [s setViewControllers:back animated:NO]; _second = nil; }
- (void)ukPushSecond:(UIViewController *)s animated:(BOOL)a { UINavigationController *p = (id)self.ukPrimary; if (!s || ![p isKindOfClass:[UINavigationController class]]) return; NSArray *v = [s isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)s).viewControllers : @[s]; if (!v.count) return; _second = s; if ([s isKindOfClass:[UINavigationController class]]) [(UINavigationController *)s setViewControllers:@[] animated:NO]; [_moved setArray:v]; [p setViewControllers:[p.viewControllers arrayByAddingObjectsFromArray:v] animated:a]; }
- (void)ukAgain { _known = NO; [self.viewIfLoaded setNeedsLayout]; [_btn setHidden:self.isCollapsed]; }
- (NSArray *)ukShown { NSMutableArray *a = [NSMutableArray array]; if (_narrow) { UIViewController *c = _col[3] ?: self.ukPrimary ?: self.ukSecondary; if (c) [a addObject:c]; } else { if (!_hidePrim) { if (self.ukPrimary) [a addObject:self.ukPrimary]; } if (_style == UISplitViewControllerStyleTripleColumn && _col[1] && _col[1] != self.ukPrimary) [a addObject:_col[1]]; if (self.ukSecondary) [a addObject:self.ukSecondary]; } return a; }
- (void)ukAppear:(BOOL)on animated:(BOOL)a { if (on) { [self view]; if (!_known) [self ukDecide]; } [super ukAppear:on animated:a]; }
- (void)ukDecide {
    BOOL n = self.view.bounds.size.width < UKWIDE, was = _narrow, first = !_known; NSObject<UISplitViewControllerDelegate> *d = (id)_del; if (_known && n == was) return; _known = YES; _narrow = n;
    if (n) { UIViewController *p = self.ukPrimary, *s = self.ukSecondary; BOOL top = NO; if (_style) { UISplitViewControllerColumn t = UISplitViewControllerColumnPrimary; if (_col[1] && _style == UISplitViewControllerStyleTripleColumn) t = _col[1] ? UISplitViewControllerColumnSupplementary : t; if ([d respondsToSelector:@selector(splitViewController:topColumnForCollapsingToProposedTopColumn:)]) t = [d splitViewController:self topColumnForCollapsingToProposedTopColumn:UISplitViewControllerColumnSecondary]; else t = UISplitViewControllerColumnSecondary; top = t == UISplitViewControllerColumnSecondary; }
        else top = ![d respondsToSelector:@selector(splitViewController:collapseSecondaryViewController:ontoPrimaryViewController:)] || ![d splitViewController:self collapseSecondaryViewController:s ontoPrimaryViewController:p]; if (_col[3]) top = NO; if (top && s) [self ukPushSecond:s animated:NO]; if ((!first || YES) && [d respondsToSelector:@selector(splitViewControllerDidCollapse:)]) [d splitViewControllerDidCollapse:self]; }
    else { [self ukPutBack]; if (!first && [d respondsToSelector:@selector(splitViewControllerDidExpand:)]) [d splitViewControllerDidExpand:self]; }
    _btn.hidden = n; NSArray *sh = [self ukShown]; for (UIViewController *c in self.childViewControllers) if (![sh containsObject:c] && c.viewIfLoaded.superview == _box) { BOOL v = c.ukVisible; if (v) [c ukAppear:NO animated:NO]; [c.view removeFromSuperview]; if (v) [c ukAppeared:NO animated:NO]; }
}
static double col_w(double want, double frac, double lo, double hi, double std, double W) { double A = UISplitViewControllerAutomaticDimension, w = want != A ? want : frac != A ? frac * W : std; if (lo != A) w = fmax(w, lo); if (hi != A) w = fmin(w, hi); return uk_px(fmin(w, W * .5)); }
- (CGFloat)primaryColumnWidth { double W = self.view.bounds.size.width; return _narrow ? W : col_w(_pw, _pf, _pmin, _pmax, fmin(320, W * .4), W); } - (CGFloat)supplementaryColumnWidth { double W = self.view.bounds.size.width; return _narrow ? W : col_w(_sw, _sf, _smin, _smax, fmin(320, W * .3), W); }
- (void)viewWillLayoutSubviews { [super viewWillLayoutSubviews]; [self ukLayoutContainer]; }
- (void)ukLayoutContainer {
    if (!_box) return; [self ukDecide]; CGRect b = self.view.bounds; _box.frame = b; NSArray<UIViewController *> *sh = [self ukShown]; double x = 0; [_line removeFromSuperview]; [_line2 removeFromSuperview];
    for (UIViewController *c in sh) { BOOL last = c == sh.lastObject; double w = last ? b.size.width - x : c == self.ukPrimary ? self.primaryColumnWidth : self.supplementaryColumnWidth; UIView *v = c.view; if (v.superview != _box) { v.translatesAutoresizingMaskIntoConstraints = YES; v.autoresizingMask = 18; [_box addSubview:v]; if (self.ukVisible && !c.ukVisible) { [c ukAppear:YES animated:NO]; [c ukAppeared:YES animated:NO]; } }
        CGRect f = CGRectMake(_edge == UISplitViewControllerPrimaryEdgeTrailing ? b.size.width - x - w : x, 0, w, b.size.height); if (!CGRectEqualToRect(v.frame, f)) v.frame = f; x += w; if (!last) { UIView *l = x == w ? _line : _line2; l.frame = CGRectMake(_edge == UISplitViewControllerPrimaryEdgeTrailing ? b.size.width - x : x - .5, 0, .5, b.size.height); [_box addSubview:l]; } }
}
/* Zeigen und verstecken */
- (UISplitViewControllerDisplayMode)displayMode { return _narrow || _hidePrim ? UISplitViewControllerDisplayModeSecondaryOnly : UISplitViewControllerDisplayModeOneBesideSecondary; } - (UISplitViewControllerDisplayMode)preferredDisplayMode { return _want; }
- (void)setPreferredDisplayMode:(UISplitViewControllerDisplayMode)m { _want = m; [self ukHide:m == UISplitViewControllerDisplayModeSecondaryOnly]; }
- (void)ukHide:(BOOL)h { if (h == _hidePrim) return; NSObject<UISplitViewControllerDelegate> *d = (id)_del; if ([d respondsToSelector:@selector(splitViewController:willChangeToDisplayMode:)]) [d splitViewController:self willChangeToDisplayMode:h ? UISplitViewControllerDisplayModeSecondaryOnly : UISplitViewControllerDisplayModeOneBesideSecondary]; _hidePrim = h; UIViewController *p = self.ukPrimary; if (!self.isViewLoaded || _narrow) return; if (h && p.viewIfLoaded.superview == _box) { BOOL v = p.ukVisible; if (v) [p ukAppear:NO animated:NO]; [p.view removeFromSuperview]; if (v) [p ukAppeared:NO animated:NO]; } [self.view setNeedsLayout]; if (self.view.window) uk_spring(.3, ^{ [self.view layoutIfNeeded]; }, nil); }
- (void)hideColumn:(UISplitViewControllerColumn)k { if (_narrow) { UINavigationController *n = (id)self.ukPrimary; if (k == UISplitViewControllerColumnSecondary && _moved.count && [n.viewControllers containsObject:_moved[0]]) { NSUInteger i = [n.viewControllers indexOfObjectIdenticalTo:_moved[0]]; if (i > 0) [n popToViewController:n.viewControllers[i - 1] animated:YES]; } return; } if (k == UISplitViewControllerColumnPrimary) [self ukHide:YES]; }
- (void)showColumn:(UISplitViewControllerColumn)k { if (_narrow) { UINavigationController *n = (id)self.ukPrimary; if (k == UISplitViewControllerColumnSecondary) { if (_moved.count && ![n.viewControllers containsObject:_moved[0]]) [n setViewControllers:[n.viewControllers arrayByAddingObjectsFromArray:_moved] animated:YES]; else if (!_moved.count) [self ukPushSecond:self.ukSecondary animated:YES]; } else [self hideColumn:UISplitViewControllerColumnSecondary]; return; } if (k == UISplitViewControllerColumnPrimary) [self ukHide:NO]; }
- (BOOL)isShowingColumn:(UISplitViewControllerColumn)k { return k >= 0 && k < 4 && _col[k] && [[self ukShown] containsObject:_col[k]]; }
- (UIBarButtonItem *)displayModeButtonItem { if (!_btn) { _btn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"sidebar.left"] style:0 target:self action:@selector(ukToggle)]; _btn.hidden = self.isCollapsed; } return _btn; } - (void)ukToggle { [self ukHide:!_hidePrim]; }
- (void)showViewController:(UIViewController *)c sender:(id)s { NSObject<UISplitViewControllerDelegate> *d = (id)_del; if ([d respondsToSelector:@selector(splitViewController:showViewController:sender:)] && [d splitViewController:self showViewController:c sender:s]) return; UINavigationController *n = (id)self.ukPrimary; if ([n isKindOfClass:[UINavigationController class]] && ![c isKindOfClass:[UINavigationController class]]) [n pushViewController:c animated:YES]; else [self presentViewController:c animated:YES completion:nil]; }
- (void)showDetailViewController:(UIViewController *)c sender:(id)s {
    NSObject<UISplitViewControllerDelegate> *d = (id)_del; if ([d respondsToSelector:@selector(splitViewController:showDetailViewController:sender:)] && [d splitViewController:self showDetailViewController:c sender:s]) return;
    if (!self.isCollapsed) { [self ukReplaceSecondary:c]; [self.view setNeedsLayout]; return; }
    UINavigationController *n = (id)self.ukPrimary; if (![n isKindOfClass:[UINavigationController class]]) { [self presentViewController:c animated:YES completion:nil]; return; } if (_moved.count) { NSMutableArray *v = [n.viewControllers mutableCopy]; NSUInteger i = [v indexOfObjectIdenticalTo:_moved[0]]; if (i != NSNotFound && i > 0) [n setViewControllers:[v subarrayWithRange:NSMakeRange(0, i)] animated:NO]; [_moved removeAllObjects]; }
    UIViewController *neu = _style ? in_nav(c) : c; [self ukDrop:self.ukSecondary]; if (_style) _col[2] = neu; else if (_classic.count) _classic = @[_classic[0], neu]; [self ukTake:neu]; [self ukPushSecond:neu animated:YES];
}
@end

#pragma mark - Seiten zum Blättern

/* Beide Übergangsarten (Rollen und Umblättern) laufen über dieselbe Rollansicht mit Einrasten. */
@interface UIPageViewController () <UIScrollViewDelegate> { UIScrollView *_sv; UIPageControl *_pc2; NSArray<UIViewController *> *_vcs; UIViewController *_prev, *_next, *_going; double _gap; BOOL _asked, _moving; UIPageViewControllerTransitionStyle _ts; UIPageViewControllerNavigationOrientation _no; } @end
@implementation UIPageViewController @synthesize delegate = _del, dataSource = _src, doubleSided = _dbl;
- (instancetype)initWithTransitionStyle:(UIPageViewControllerTransitionStyle)s navigationOrientation:(UIPageViewControllerNavigationOrientation)o options:(NSDictionary *)p { if ((self = [super initWithNibName:nil bundle:nil])) { _ts = s; _no = o; _gap = [p[UIPageViewControllerOptionInterPageSpacingKey] doubleValue]; _vcs = @[]; } return self; }
- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b { return [self initWithTransitionStyle:0 navigationOrientation:0 options:nil]; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [super initWithCoder:c])) { _vcs = @[]; if ([c containsValueForKey:@"UIPageViewControllerTransitionStyle"]) _ts = [c decodeIntegerForKey:@"UIPageViewControllerTransitionStyle"]; if ([c containsValueForKey:@"UIPageViewControllerNavigationOrientation"]) _no = [c decodeIntegerForKey:@"UIPageViewControllerNavigationOrientation"]; } return self; }
- (UIPageViewControllerTransitionStyle)transitionStyle { return _ts; } - (UIPageViewControllerNavigationOrientation)navigationOrientation { return _no; } - (UIPageViewControllerSpineLocation)spineLocation { return _ts == UIPageViewControllerTransitionStylePageCurl ? UIPageViewControllerSpineLocationMin : UIPageViewControllerSpineLocationNone; } - (NSArray *)gestureRecognizers { [self view]; return _ts == UIPageViewControllerTransitionStylePageCurl ? @[_sv.panGestureRecognizer] : @[]; } - (NSArray *)viewControllers { return _vcs; } - (NSArray *)ukShown { return _vcs; } - (UIScrollView *)ukScroll { return _vcs.firstObject.ukScroll; }
- (void)loadView { UIView *v = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds]; v.autoresizingMask = 18; v.clipsToBounds = YES; self.view = v; _sv = [[UIScrollView alloc] initWithFrame:v.bounds]; _sv.pagingEnabled = YES; _sv.showsHorizontalScrollIndicator = _sv.showsVerticalScrollIndicator = NO; _sv.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever; _sv.delegate = self; _sv.bounces = YES; [v addSubview:_sv]; }
- (void)setDataSource:(id)s { _src = s; _asked = NO; _sv.scrollEnabled = s != nil; [self.viewIfLoaded setNeedsLayout]; }
- (double)ukStep { return (_no ? self.view.bounds.size.height - [self ukDots] : self.view.bounds.size.width) + _gap; } - (double)ukDots { return _pc2 && !_pc2.hidden ? 37 : 0; }
- (void)ukAsk { if (_asked || !_vcs.count) return; _asked = YES; UIViewController *c = _vcs[0]; _prev = [_src pageViewController:self viewControllerBeforeViewController:c]; _next = [_src pageViewController:self viewControllerAfterViewController:c]; }
- (void)ukHold:(UIViewController *)c { if (c && c.parentViewController != self) { [self addChildViewController:c]; [c didMoveToParentViewController:self]; } } - (void)ukLet:(UIViewController *)c { if (!c || [_vcs containsObject:c]) return; [c.viewIfLoaded removeFromSuperview]; if (c.parentViewController == self) { [c willMoveToParentViewController:nil]; [c removeFromParentViewController]; } }
- (CGRect)ukFrame:(int)i { CGSize b = self.view.bounds.size; b.height -= [self ukDots]; double s = [self ukStep]; return _no ? CGRectMake(0, i * s, b.width, b.height) : CGRectMake(i * s, 0, b.width, b.height); }
- (void)viewWillLayoutSubviews { [super viewWillLayoutSubviews]; if (!_moving) [self ukPlacePages]; }
- (void)ukPlacePages {
    id<UIPageViewControllerDataSource> s = _src; BOOL dots = s && _ts == UIPageViewControllerTransitionStyleScroll && !_no && [s respondsToSelector:@selector(presentationCountForPageViewController:)]; if (dots && !_pc2) { _pc2 = [UIPageControl new]; _pc2.userInteractionEnabled = NO; [self.view addSubview:_pc2]; } _pc2.hidden = !dots; if (dots && !_asked) { _pc2.numberOfPages = [s presentationCountForPageViewController:self]; if ([s respondsToSelector:@selector(presentationIndexForPageViewController:)]) _pc2.currentPage = [s presentationIndexForPageViewController:self]; }
    uk_no_anim++; CGRect b = self.view.bounds; double st = [self ukStep], cut = [self ukDots]; if (s) [self ukAsk]; _sv.frame = _no ? CGRectMake(0, 0, b.size.width, st) : CGRectMake(0, 0, st, b.size.height - cut); _pc2.frame = CGRectMake(0, b.size.height - self.view.safeAreaInsets.bottom - 37, b.size.width, 37);
    int i = _prev ? 1 : 0, n = i + 1 + (_next ? 1 : 0); _sv.contentSize = _no ? CGSizeMake(b.size.width, n * st) : CGSizeMake(n * st, b.size.height - cut); UIViewController *c = _vcs.firstObject; if (c) { [self ukHold:c]; UIView *v = c.view; v.translatesAutoresizingMaskIntoConstraints = YES; v.autoresizingMask = 0; v.frame = [self ukFrame:i]; if (v.superview != _sv) [_sv addSubview:v]; } _sv.contentOffset = _no ? CGPointMake(0, i * st) : CGPointMake(i * st, 0); uk_no_anim--;
}
- (void)ukShowSide:(UIViewController *)c at:(int)i { if (!c) return; [self ukHold:c]; UIView *v = c.view; v.translatesAutoresizingMaskIntoConstraints = YES; v.autoresizingMask = 0; v.frame = [self ukFrame:i]; if (v.superview != _sv) [_sv addSubview:v]; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)s { if (_moving || !_vcs.count) return; [self ukAsk]; _moving = YES; _going = nil; uk_no_anim++; [self ukShowSide:_prev at:0]; [self ukShowSide:_next at:_prev ? 2 : 1]; uk_no_anim--; }
- (void)scrollViewDidScroll:(UIScrollView *)s { if (!_moving || _going) return; double o = (_no ? s.contentOffset.y : s.contentOffset.x) - (_prev ? [self ukStep] : 0); UIViewController *g = o > 1 ? _next : o < -1 ? _prev : nil; if (!g) return; _going = g; if ([_del respondsToSelector:@selector(pageViewController:willTransitionToViewControllers:)]) [_del pageViewController:self willTransitionToViewControllers:@[g]]; if (self.ukVisible) { [_vcs[0] ukAppear:NO animated:YES]; [g ukAppear:YES animated:YES]; } }
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)d { if (!d) [self ukSettled]; } - (void)scrollViewDidEndDecelerating:(UIScrollView *)s { [self ukSettled]; }
- (void)ukSettled {
    if (!_moving) return; int k = (int)lround((_no ? _sv.contentOffset.y : _sv.contentOffset.x) / fmax(1, [self ukStep])) - (_prev ? 1 : 0); UIViewController *old = _vcs[0], *n = k < 0 ? _prev : k > 0 ? _next : old, *g = _going, *p = _prev, *x = _next; _moving = NO; _going = nil; BOOL done = n && n != old; if (!n) n = old; _vcs = @[n];
    if (g && self.ukVisible) { if (done) { if (n != g) { [g ukAppear:NO animated:YES]; [g ukAppeared:NO animated:YES]; [n ukAppear:YES animated:YES]; } [old ukAppeared:NO animated:YES]; [n ukAppeared:YES animated:YES]; } else { [g ukAppear:NO animated:YES]; [g ukAppeared:NO animated:YES]; [old ukAppear:YES animated:YES]; [old ukAppeared:YES animated:YES]; } }
    if (done) { _asked = NO; _prev = _next = nil; if (_pc2) _pc2.currentPage += k; } [self ukLet:done ? old : nil]; [self ukLet:p]; [self ukLet:x]; double dots = _pc2.currentPage; BOOL a = _asked; if (done) { [self ukAsk]; a = YES; } _asked = a; [self ukPlacePages]; _pc2.currentPage = dots;
    if (g && [_del respondsToSelector:@selector(pageViewController:didFinishAnimating:previousViewControllers:transitionCompleted:)]) [_del pageViewController:self didFinishAnimating:YES previousViewControllers:@[old] transitionCompleted:done];
}
- (void)setViewControllers:(NSArray<UIViewController *> *)v direction:(UIPageViewControllerNavigationDirection)d animated:(BOOL)a completion:(void (^)(BOOL))done {
    UIViewController *o = _vcs.firstObject, *n = v.firstObject, *p = _prev, *x = _next; _vcs = n ? @[n] : @[]; _asked = NO; _prev = _next = nil; _moving = NO; if (n) [self ukHold:n]; if (!self.isViewLoaded || o == n) { [self.viewIfLoaded setNeedsLayout]; if (done) done(YES); return; }
    BOOL vis = self.ukVisible; if (vis) { [o ukAppear:NO animated:a]; [n ukAppear:YES animated:a]; } if (p != n) [self ukLet:p]; if (x != n) [self ukLet:x]; [self ukPlacePages]; void (^end)(BOOL) = ^(BOOL k) { [self ukLet:o]; if (vis) { [o ukAppeared:NO animated:a]; [n ukAppeared:YES animated:a]; } if (done) done(YES); };
    if (!a || !vis || !o || !n) { end(YES); return; } double w = [self ukStep] * (d == UIPageViewControllerNavigationDirectionForward ? 1 : -1); CGRect f = n.view.frame, g = f, h = f; if (_no) { g.origin.y += w; h.origin.y -= w; } else { g.origin.x += w; h.origin.x -= w; } uk_no_anim++; o.view.frame = f; if (o.view.superview != _sv) [_sv addSubview:o.view]; n.view.frame = g; uk_no_anim--; uk_spring(.35, ^{ n.view.frame = f; o.view.frame = h; }, end);
}
@end

#pragma mark - Vorgänger und Kleinteile

@interface UIActionSheet () { UIAlertController *_c; NSMutableArray *_b; NSInteger _ci, _di; } @end
@implementation UIActionSheet @synthesize delegate = _delegate, title = _title, actionSheetStyle = _ass, cancelButtonIndex = _ci, destructiveButtonIndex = _di;
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) { _b = [NSMutableArray array]; _ci = _di = -1; } return self; }
- (instancetype)initWithTitle:(NSString *)t delegate:(id)d cancelButtonTitle:(NSString *)c destructiveButtonTitle:(NSString *)x otherButtonTitles:(NSString *)o, ... { if ((self = [self initWithFrame:CGRectZero])) { _title = [t copy]; _delegate = d; if (x) { [_b addObject:x]; _di = 0; } va_list v; va_start(v, o); for (NSString *s = o; s; s = va_arg(v, NSString *)) [_b addObject:s]; va_end(v); if (c) { [_b addObject:c]; _ci = _b.count - 1; } } return self; }
- (NSInteger)addButtonWithTitle:(NSString *)t { [_b addObject:t ?: @""]; return _b.count - 1; } - (NSString *)buttonTitleAtIndex:(NSInteger)i { return i >= 0 && i < (NSInteger)_b.count ? _b[i] : nil; } - (NSInteger)numberOfButtons { return _b.count; } - (NSInteger)firstOtherButtonIndex { return _di == 0 ? 1 : 0; } - (BOOL)isVisible { return _c.presentingViewController != nil; }
- (void)ukShowIn:(UIView *)v rect:(CGRect)r item:(UIBarButtonItem *)it {
    id d = _delegate; _c = [UIAlertController alertControllerWithTitle:_title message:nil preferredStyle:UIAlertControllerStyleActionSheet]; for (NSInteger i = 0; i < (NSInteger)_b.count; i++) [_c addAction:[UIAlertAction actionWithTitle:_b[i] style:i == _ci ? UIAlertActionStyleCancel : i == _di ? UIAlertActionStyleDestructive : 0 handler:^(UIAlertAction *a) { [self ukTell:d index:i]; }]]; if (it) _c.popoverPresentationController.barButtonItem = it; else if (v) { _c.popoverPresentationController.sourceView = v; _c.popoverPresentationController.sourceRect = r; }
    if ([d respondsToSelector:@selector(willPresentActionSheet:)]) [d willPresentActionSheet:self]; UIWindow *w = v.window ?: [UIApplication sharedApplication].keyWindow; [w.rootViewController.ukTop presentViewController:_c animated:YES completion:^{ if ([d respondsToSelector:@selector(didPresentActionSheet:)]) [d didPresentActionSheet:self]; }];
}
- (void)ukTell:(id)d index:(NSInteger)i { if ([d respondsToSelector:@selector(actionSheet:clickedButtonAtIndex:)]) [d actionSheet:self clickedButtonAtIndex:i]; if ([d respondsToSelector:@selector(actionSheet:willDismissWithButtonIndex:)]) [d actionSheet:self willDismissWithButtonIndex:i]; if ([d respondsToSelector:@selector(actionSheet:didDismissWithButtonIndex:)]) [d actionSheet:self didDismissWithButtonIndex:i]; }
- (void)showInView:(UIView *)v { [self ukShowIn:v rect:CGRectMake(CGRectGetMidX(v.bounds), CGRectGetMidY(v.bounds), 1, 1) item:nil]; } - (void)showFromToolbar:(UIToolbar *)v { [self ukShowIn:v rect:v.bounds item:nil]; } - (void)showFromTabBar:(UITabBar *)v { [self ukShowIn:v rect:v.bounds item:nil]; } - (void)showFromRect:(CGRect)r inView:(UIView *)v animated:(BOOL)a { [self ukShowIn:v rect:r item:nil]; } - (void)showFromBarButtonItem:(UIBarButtonItem *)i animated:(BOOL)a { [self ukShowIn:nil rect:CGRectZero item:i]; }
- (void)dismissWithClickedButtonIndex:(NSInteger)i animated:(BOOL)a { [_c dismissViewControllerAnimated:a completion:nil]; [self ukTell:_delegate index:i]; }
@end

@implementation UILocalizedIndexedCollation { NSArray *_t; }
+ (instancetype)currentCollation { static id c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [self new]; }); return c; }
- (instancetype)init { if ((self = [super init])) { NSMutableArray *a = [NSMutableArray array]; for (char c = 'A'; c <= 'Z'; c++) [a addObject:[NSString stringWithFormat:@"%c", c]]; [a addObject:@"#"]; _t = a; } return self; }
- (NSArray *)sectionTitles { return _t; } - (NSArray *)sectionIndexTitles { return _t; } - (NSInteger)sectionForSectionIndexTitleAtIndex:(NSInteger)i { return i; }
static NSString *coll_str(id o, SEL s) { return s ? ((id (*)(id, SEL))objc_msgSend)(o, s) : [o description]; }
- (NSInteger)sectionForObject:(id)o collationStringSelector:(SEL)s { NSString *t = coll_str(o, s); if (!t.length) return 26; t = [[t substringToIndex:[t rangeOfComposedCharacterSequenceAtIndex:0].length] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil].uppercaseString; unichar c = t.length ? [t characterAtIndex:0] : 0; return c >= 'A' && c <= 'Z' ? c - 'A' : 26; }
- (NSArray *)sortedArrayFromArray:(NSArray *)a collationStringSelector:(SEL)s { return [a sortedArrayUsingComparator:^NSComparisonResult(id x, id y) { return [coll_str(x, s) ?: @"" localizedCaseInsensitiveCompare:coll_str(y, s) ?: @""]; }]; }
@end
