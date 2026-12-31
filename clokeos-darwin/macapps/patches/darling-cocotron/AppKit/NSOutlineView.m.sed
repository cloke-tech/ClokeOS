# ClokeOS: ansichtsbasierte Gliederungen (macapps/appkit/tableviews.m): keine Datenzellen zeichnen, das Dreieck schon
s/^@implementation NSOutlineView$/BOOL ClkTableIsViewBased(NSTableView *t);\n\n&/
/^- \(void\) drawRow: \(NSInteger\) row clipRect: \(NSRect\) rect \{$/,/^\}$/s/^        \} else \{$/        } else if (!ClkTableIsViewBased(self)) {/
# ClokeOS: Dreieck und Einzug wie bei Apple (compat-Test outt): Dreieck 13 (schlicht 12) breit, 2 neben dem Spaltenrand; Zelle 9 (schlicht 18)
# hinter dem Spaltenanfang, je Ebene um indentationPerLevel weiter. _indentationForRow:withLevel:isSourceListGroupRow: ist überschreibbar
# (Logic Pros InspectorOutlineView rückt Zeilen mit Unterpunkten um 3 weiter ein). Zellen über die ganze Zeile wie in NSTableView.m.sed.
/^- \(NSRect\) frameOfOutlineCellAtRow: \(NSInteger\) row \{$/,/^\}$/c\
- (CGFloat) _indentationForRow: (NSInteger) row withLevel: (NSInteger) level isSourceListGroupRow: (BOOL) group {\
    return level * _indentationPerLevel;\
}\
- (CGFloat) _clkIndentForRow: (NSInteger) row {\
    return [self _indentationForRow: row withLevel: [self levelForRow: row] isSourceListGroupRow: NO];\
}\
- (NSRect) frameOfOutlineCellAtRow: (NSInteger) row {\
    NSInteger column = [_tableColumns indexOfObjectIdenticalTo: _outlineTableColumn];\
    if (column == NSNotFound || row < 0 || row >= [self numberOfRows] || ![self isExpandable: [self itemAtRow: row]])\
        return NSZeroRect;\
    NSRect cell = [super frameOfCellAtColumn: column row: row];\
    cell.origin.x = [self rectOfColumn: column].origin.x + 2 + (_indentationMarkerFollowsCell ? [self _clkIndentForRow: row] : 0);\
    cell.size.width = [self effectiveStyle] == 4 ? 12 : 13;\
    return cell;\
}\
- (NSCell *) _clkFullWidthCellForRow: (NSInteger) row {\
    if (ClkTableIsViewBased(self) || ![_delegate respondsToSelector: @selector(outlineView:dataCellForTableColumn:item:)])\
        return nil;\
    id item = [self itemAtRow: row];\
    NSCell *cell = [_delegate outlineView: self dataCellForTableColumn: nil item: item];\
    if (cell == nil)\
        return nil;\
    [cell setControlView: self];\
    if ([_dataSource respondsToSelector: @selector(outlineView:objectValueForTableColumn:byItem:)])\
        [cell setObjectValue: [_dataSource outlineView: self objectValueForTableColumn: nil byItem: item]];\
    if ([_delegate respondsToSelector: @selector(outlineView:willDisplayCell:forTableColumn:item:)])\
        [_delegate outlineView: self willDisplayCell: cell forTableColumn: nil item: item];\
    return cell;\
}
/^- \(NSRect\) frameOfCellAtColumn: \(NSInteger\) column row: \(NSInteger\) row \{$/,/^\}$/c\
- (NSRect) frameOfCellAtColumn: (NSInteger) column row: (NSInteger) row {\
    NSRect r = [super frameOfCellAtColumn: column row: row];\
    if (column >= 0 && column < (NSInteger) [_tableColumns count] && row >= 0 && row < [self numberOfRows] &&\
        [_tableColumns objectAtIndex: column] == _outlineTableColumn) {\
        CGFloat off = ([self effectiveStyle] == 4 ? 18 : 9) + [self _clkIndentForRow: row];\
        r.origin.x += off;\
        r.size.width = MAX(0, r.size.width - off);\
    }\
    return r;\
}
/^- \(void\) drawRow: \(NSInteger\) row clipRect: \(NSRect\) rect \{$/,/^\}$/{
s/^    for \(; drawThisColumn < NSMaxRange\(visibleColumns\); drawThisColumn\+\+\) \{$/    NSCell *full = [self _clkFullWidthCellForRow: row];\
    if (full != nil) {\
        [full drawWithFrame: [self _clkFullWidthFrameForRow: row] inView: self];\
        visibleColumns = NSMakeRange(0, [_tableColumns count]);\
        drawThisColumn = 0;\
    }\
&\
        if ([[_tableColumns objectAtIndex: drawThisColumn] isHidden])\
            continue;/
s/^        if \(row == _editedRow \&\& drawThisColumn == _editedColumn \&\&$/        if (full != nil)\
            ;\
        else if (row == _editedRow \&\& drawThisColumn == _editedColumn \&\&/
}
s/^( *)\[self setIndentationPerLevel: _standardRowHeight\];.*$/\1[self setIndentationPerLevel: 13];/
s/^        _outlineTableColumn = \[\[\[self tableColumns\] objectAtIndex: 0\] retain\];$/&\
        if ([keyed containsValueForKey: @"NSOutlineViewIndentationPerLevelKey"])\
            [self setIndentationPerLevel: [keyed decodeDoubleForKey: @"NSOutlineViewIndentationPerLevelKey"]];/
s/^#import <AppKit\/NSRaise\.h>$/&\
@interface NSTableView (ClkGeometry)\
- (NSInteger) effectiveStyle;\
- (NSRect) _clkFullWidthFrameForRow: (NSInteger) row;\
@end/

# ClokeOS: Delegate mit eigenen Zeilenhöhen erst nach der Quelle gesetzt: gleich neu legen (Test rowh, siehe NSTableView.m.sed)
s/^#import <AppKit\/NSStringDrawing\.h>$/&\
BOOL ClkTableAsksHeights(NSTableView *t);/
/^- \(void\) setDelegate: delegate \{$/,/^\}$/s/^    _delegate = delegate;$/&\
    if (_dataSource != nil \&\& _delegate != nil \&\& ClkTableAsksHeights(self))\
        [self tile];/
# ClokeOS: Quelle setzen legt wie bei Apple gleich neu (Delegate kann schon da sein). Fehlende Methoden sind dort keine Ausnahme: ansichtsbasierte
# Gliederungen brauchen outlineView:objectValueForTableColumn:byItem: nicht.
/^- \(void\) setDataSource: dataSource \{$/,/^\}$/c\
- (void) setDataSource: dataSource {\
    _dataSource = dataSource;\
    if (dataSource != nil \&\& [dataSource respondsToSelector: @selector(outlineView:child:ofItem:)] \&\&\
        [dataSource respondsToSelector: @selector(outlineView:isItemExpandable:)] \&\&\
        [dataSource respondsToSelector: @selector(outlineView:numberOfChildrenOfItem:)])\
        [self tile];\
}
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSOutlineView)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: Einträge festhalten wie Apple. Logic Pros Projektvorlagen tauschen ihre Daten aus und fragen danach itemAtRow:[selectedRow] ab –
# ohne Besitz zeigte das auf freigegebenen Speicher. Schlüssel des Aufklappzustands bleiben nach Zeiger verglichen.
/_rowToItem = NSCreateMapTable\(/,/0\);$/s/NSNonOwnedPointerMapValueCallBacks/NSObjectMapValueCallBacks/
/_itemToExpansionState =$/,/0\);$/s/NSNonOwnedPointerOrNullMapKeyCallBacks/clkItemKey/
s/^@interface NSOutlineView \(NSOutlineView_notifications\)$|^NSString \*const NSOutlineViewItemWillExpandNotification =$/static NSUInteger clkItemHash(NSMapTable *t, const void *p) { return (NSUInteger) p >> 4; }\
static BOOL clkItemSame(NSMapTable *t, const void *a, const void *b) { return a == b; }\
static void clkItemKeep(NSMapTable *t, const void *p) { [(id) p retain]; }\
static void clkItemDrop(NSMapTable *t, void *p) { [(id) p release]; }\
static const NSMapTableKeyCallBacks clkItemKey = { clkItemHash, clkItemSame, clkItemKeep, clkItemDrop, NULL, NSNotAPointerMapKey };\
\
&/
