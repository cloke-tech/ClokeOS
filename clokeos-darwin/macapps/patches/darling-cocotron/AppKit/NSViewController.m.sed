# ClokeOS: Haken für appkit/storyboard.m: Übergänge und Fremdobjekte aus dem Archiv, Ansichten aus Storyboards (oder einer Nib mit dem Namen der
# Klasse), viewDidLoad nach loadView, Zuordnung Ansicht -> Controller für die Antwortkette.
/^@implementation NSViewController$/i\
@interface NSViewController (ClkStoryboard)\
- (void) _clkDecode: (NSCoder *) c;\
- (BOOL) _clkLoadView;\
- (void) _clkViewLoaded;\
- (void) _clkViewChangedFrom: (NSView *) old to: (NSView *) v;\
@end\

s/^            _nibBundle = \[NSBundle bundleWithIdentifier: bundleIdentifier\];$/            _nibBundle = [[NSBundle bundleWithIdentifier: bundleIdentifier] retain];\
        [self _clkDecode: coder];/
s/^        \[self loadView\];$/    {\
        [self loadView];\
        if (_view != nil) [self _clkViewLoaded];\
    }/
s/^    NSString \*name = \[self nibName\];$/    if ([self _clkLoadView]) return;\
&/
/^- \(void\) setView: /,/^\}$/s/^    \[_view release\];$/    [self _clkViewChangedFrom: _view to: value];\
&/
# Der Controller gibt seine Ansicht beim Freigeben ab, sonst zeigt sie weiter auf ihn
/^- \(void\) dealloc \{$/a\
    [self _clkViewChangedFrom: _view to: nil];\
    [_view release];\
    _view = nil;
