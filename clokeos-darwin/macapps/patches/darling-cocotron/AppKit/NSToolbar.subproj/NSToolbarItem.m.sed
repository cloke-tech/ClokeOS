# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSToolbarItem)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: Einträge mit Bild und Beschriftung wie bei macOS (macapps/appkit/toolbar.m)
s/^@implementation NSToolbarItem$/@interface NSToolbarItem (ClkToolbar)\
- (BOOL) clkPlain;\
- (BOOL) clkSize: (NSSize *) out displayMode: (NSToolbarDisplayMode) mode;\
- (void) clkDrawInRect: (NSRect) b selected: (BOOL) on highlighted: (BOOL) down;\
@end\
@implementation NSToolbarItem/
s/^- \(void\) drawInRect: \(NSRect\) bounds highlighted: \(BOOL\) highlighted \{$/&\
    if ([self clkPlain]) {\
        [self clkDrawInRect: bounds\
                   selected: [_itemIdentifier isEqual: [_toolbar selectedItemIdentifier]]\
                highlighted: highlighted];\
        return;\
    }/
/^- \(NSSize\) sizeForSizeMode: \(NSToolbarSizeMode\) sizeMode$/,/^\}$/s/^    NSSize result;$/&\
\
    if ([self clkSize: \&result displayMode: displayMode])\
        return result;/
