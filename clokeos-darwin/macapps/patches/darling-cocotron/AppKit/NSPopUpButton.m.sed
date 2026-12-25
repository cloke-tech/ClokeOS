# ClokeOS: wie bei Apple gespiegelt (compat-Test flipt); Zellen fremder Programme rechnen fest damit
s/^@implementation NSPopUpButton$/&\
\
- (BOOL) isFlipped {\
    return YES;\
}/
# ClokeOS: nur abmelden, was angemeldet wurde (sonst eine geworfene Ausnahme je freigegebenem Knopf, 17 beim Start von Logic Pro)
s/^    NS_DURING \[self removeObserver: self forKeyPath: @"cell\.selectedItem"\];$/    NS_DURING if (_observerAdded) {\
        [self removeObserver: self forKeyPath: @"cell.selectedItem"];/
s/^    \[self removeObserver: self forKeyPath: @"cell\.menu\.itemArray"\];$/&\
    }/
