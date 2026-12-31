# ClokeOS: Textfarbe nur bei Cocotrons eigenen NSTextFieldCells setzen; Zellen eigener Klassen (Logic Pros Inspektor: helle Schrift auf
# dunklem Grund) behalten ihre Farbe, wie bei Apple, das die Textfarbe in preparedCellAtColumn:row: nicht anfasst.
s/^    if \(\[dataCell respondsToSelector: @selector\(setTextColor:\)\]\) \{$/    if ([dataCell class] == [NSTextFieldCell class] \&\& [dataCell respondsToSelector: @selector(setTextColor:)]) {/
# ClokeOS: der Wert der Datenquelle geht wie bei Apple über setObjectValue: an die Zelle, auch bei Popup-Zellen. Cocotron wählte bei ihnen
# nur den Eintrag [value intValue]; Logic Pros MyPopUpButtonCell (eigenes setObjectValue:, Wert ist der Text) baute so nie ihr Menü auf
# und zeigte den Platzhalter "dummy". Popup-Zellen ohne eigenes setObjectValue: wählen weiter den Eintrag nach Nummer.
/^    if \(\[dataCell isKindOfClass: \[NSPopUpButtonCell class\]\]\) \{$/,/^    \}$/c\
    [dataCell setObjectValue: value];\
    if ([dataCell isKindOfClass: [NSPopUpButtonCell class]] &&\
        [dataCell methodForSelector: @selector(setObjectValue:)] == [NSCell instanceMethodForSelector: @selector(setObjectValue:)])\
        [(NSPopUpButtonCell *) dataCell selectItemAtIndex: [value intValue]];
# ClokeOS: ansichtsbasierte Tabellen (macapps/appkit/tableviews.m): Vorlagen-Nibs aus dem Archiv lesen; bei solchen Tabellen keine
# Zellen und keine Auswahlfläche zeichnen (die Zeilenansichten tun das), Knopfzellen nicht selbst anklicken, nicht per Doppelklick mit
# einer Zelle bearbeiten (stattdessen das Textfeld der Zellansicht); Ansichten bei reloadData, geänderter Zeilenzahl, Spaltenbreite
# und Auswahl nachführen.
s/^@implementation NSTableView$/void ClkTableDecode(NSTableView *t, NSCoder *c);\nBOOL ClkTableIsViewBased(NSTableView *t);\nvoid ClkTableReset(NSTableView *t);\nvoid ClkTableRowsChanged(NSTableView *t);\nBOOL ClkTableAsksHeights(NSTableView *t);\nCGFloat ClkTableAskHeight(NSTableView *t, NSInteger row);\nstatic NSTableView *clk_asked, *clk_keep;\nvoid ClkTableNeedsLayout(NSTableView *t);\nvoid ClkTableSelectionChanged(NSTableView *t);\nBOOL ClkTableEdit(NSTableView *t, NSInteger column, NSInteger row, BOOL select);\n\n&/
s/^        _cornerView = \[\[keyed decodeObjectForKey: @"NSCornerView"\] retain\];$/&\n        ClkTableDecode(self, keyed);/
/^- \(void\) _setSelectedRowIndexes: /,/^\}$/s/^    \[self noteSelectionDidChange\];$/    ClkTableSelectionChanged(self);\n&/
/^- \(void\) noteNumberOfRowsChanged \{$/,/^\}$/s/^        \[self _setSelectedRowIndexes: selection\];$/&\n    ClkTableRowsChanged(self);/
s/^- \(void\) reloadData \{$/&\n    ClkTableReset(self);/
s/^- \(void\) highlightSelectionInClipRect: \(NSRect\) rect \{$/&\n    if (ClkTableIsViewBased(self))\n        return;/
/^- \(void\) drawRow: \(NSInteger\) row clipRect: \(NSRect\) clipRect \{$/,/^\}$/s/^        \} else \{$/        } else if (!ClkTableIsViewBased(self)) {/
s/^    if \(\[clickedCell isKindOfClass: \[NSButtonCell class\]\]\) \{$/    if (!ClkTableIsViewBased(self) \&\& [clickedCell isKindOfClass: [NSButtonCell class]]) {/
s/^        if \(\[\[_tableColumns objectAtIndex: _clickedColumn\] isEditable\]\) \{$/        if (!ClkTableIsViewBased(self) \&\& [[_tableColumns objectAtIndex: _clickedColumn] isEditable]) {/
/^- \(void\) editColumn: \(NSInteger\) column$/,/^\{$/s/^\{$/{\n    if (ClkTableEdit(self, column, row, select))\n        return;/
s/^- \(void\) noteColumnDidResizeWithOldWidth: \(CGFloat\) oldWidth \{$/&\n    ClkTableNeedsLayout(self);/
# ClokeOS: Zwischenraum der Zellen aus dem Archiv (NSIntercellSpacingWidth/-Height); Cocotron nahm immer 3 x 2.
s/^        _intercellSpacing = NSMakeSize\(3\.0, 2\.0\);$/        _intercellSpacing = NSMakeSize([keyed containsValueForKey: @"NSIntercellSpacingWidth"] ? [keyed decodeFloatForKey: @"NSIntercellSpacingWidth"] : 3.0,\n                                       [keyed containsValueForKey: @"NSIntercellSpacingHeight"] ? [keyed decodeFloatForKey: @"NSIntercellSpacingHeight"] : 2.0);/
# ClokeOS: wie bei Apple wählt eine Tabelle ohne leere Auswahl (allowsEmptySelection = NO) die erste Zeile, sobald es Zeilen gibt.
/^- \(void\) noteNumberOfRowsChanged \{$/,/^\}$/s/^    if \(!\[selection isEqualToIndexSet: _selectedRowIndexes\]\)$/    if (!_allowsEmptySelection \&\& [selection count] == 0 \&\& numberOfRows > 0)\n        [selection addIndex: 0];\n&/
# ClokeOS: Spalten- und Zellenlage wie bei Apple (auf dem Mac nachgemessen, compat-Tests tabt/outt/inspt). Der Stil (setStyle:, sonst nach dem
# Rand des Rollbereichs) bestimmt die Einzüge; die Zelle ist genau so breit wie ihre Spalte, der Zwischenraum liegt je zur Hälfte daneben.
# Cocotron begann immer bei 0 und schlug den Zwischenraum der Zelle zu. Spalten werden nur bei Größenänderung und sizeToFit angepasst
# (columnAutoresizingStyle), nicht bei jedem tile. Eine Zelle, die der Delegat für die Spalte nil liefert, füllt die ganze Zeile
# (Logic Pros Inspektor: "More").
/^- \(NSRect\) rectOfRow: \(NSInteger\) row \{$/,/^\}$/c\
static char clk_style_key, clk_colauto_key, clk_hl_key;\
- (NSInteger) style {\
    return [objc_getAssociatedObject(self, &clk_style_key) integerValue];\
}\
- (void) setStyle: (NSInteger) style {\
    objc_setAssociatedObject(self, &clk_style_key, [NSNumber numberWithInteger: style], OBJC_ASSOCIATION_RETAIN_NONATOMIC);\
    [self setNeedsDisplay: YES];\
}\
/* 1 volle Breite, 2 eingerückt, 3 Quellenliste, 4 schlicht */\
- (NSInteger) effectiveStyle {\
    NSInteger s = [self style];\
    if (s > 0)\
        return s;\
    if ([self respondsToSelector: @selector(selectionHighlightStyle)] &&\
        ((NSInteger (*)(id, SEL)) objc_msgSend)(self, @selector(selectionHighlightStyle)) == 1)\
        return 3;\
    NSScrollView *sv = [self enclosingScrollView];\
    return sv == nil ? 4 : [sv borderType] != NSNoBorder ? 1 : 2;\
}\
- (NSInteger) columnAutoresizingStyle {\
    NSNumber *n = objc_getAssociatedObject(self, &clk_colauto_key);\
    return n ? [n integerValue] : _autoresizesAllColumnsToFit ? 1 : 4;\
}\
- (void) setColumnAutoresizingStyle: (NSInteger) style {\
    objc_setAssociatedObject(self, &clk_colauto_key, [NSNumber numberWithInteger: style], OBJC_ASSOCIATION_RETAIN_NONATOMIC);\
    _autoresizesAllColumnsToFit = style == 1;\
}\
- (CGFloat) _clkColumnStart {\
    NSInteger s = [self effectiveStyle];\
    return s == 2 || s == 3 ? 10 : 0;\
}\
- (CGFloat) _clkColumnPad {\
    return [self effectiveStyle] == 4 ? floor(_intercellSpacing.width / 2) : 6;\
}\
- (CGFloat) _clkRowTop {\
    return [self effectiveStyle] == 2 ? 5 : 0;\
}\
/* Zelle über die ganze Zeile, wenn der Delegat für die Spalte nil eine liefert */\
- (NSCell *) _clkFullWidthCellForRow: (NSInteger) row {\
    if (ClkTableIsViewBased(self) || ![_delegate respondsToSelector: @selector(tableView:dataCellForTableColumn:row:)])\
        return nil;\
    NSCell *cell = [_delegate tableView: self dataCellForTableColumn: nil row: row];\
    if (cell == nil)\
        return nil;\
    [cell setControlView: self];\
    if ([_dataSource respondsToSelector: @selector(tableView:objectValueForTableColumn:row:)])\
        [cell setObjectValue: [_dataSource tableView: self objectValueForTableColumn: nil row: row]];\
    if ([_delegate respondsToSelector: @selector(tableView:willDisplayCell:forTableColumn:row:)])\
        [_delegate tableView: self willDisplayCell: cell forTableColumn: nil row: row];\
    return cell;\
}\
- (NSRect) _clkFullWidthFrameForRow: (NSInteger) row {\
    NSRect r = [self frameOfCellAtColumn: 0 row: row];\
    r.size.width = MAX(0, _bounds.size.width - [self _clkColumnStart] - [self _clkColumnPad] - r.origin.x);\
    return r;\
}\
\
- (NSRect) rectOfRow: (NSInteger) row {\
    NSRect rect = _bounds;\
    NSInteger i;\
\
    if (row < 0 || row >= [self numberOfRows])\
        return NSZeroRect;\
    rect.origin.x = 0.;\
    rect.origin.y = [self _clkRowTop];\
    for (i = 0; i < row; i++)\
        rect.origin.y += rowHeightAtIndex(self, i) + _intercellSpacing.height;\
    rect.size.width = MAX(_bounds.size.width, [self _displayWidthOfColumns]);\
    rect.size.height = rowHeightAtIndex(self, row) + _intercellSpacing.height;\
    return rect;\
}
/^- \(NSRect\) rectOfColumn: \(NSInteger\) column \{$/,/^\}$/c\
- (NSRect) rectOfColumn: (NSInteger) column {\
    NSInteger numberOfRows = [self numberOfRows];\
    NSInteger i, count = [_tableColumns count];\
    /* der Abstand teilt sich auf ganze Punkte: abgerundet links der Zelle, der Rest rechts (Test thi) */\
    CGFloat left = floor(_intercellSpacing.width / 2), right = _intercellSpacing.width - left;\
    CGFloat pad = [self _clkColumnPad], endPad = [self effectiveStyle] == 4 ? right : pad;\
    NSRect rect;\
\
    if (column < 0 || column >= count) {\
        [NSException raise: NSInternalInconsistencyException\
                    format: @"rectOfColumn: invalid index %ld (valid {%d, %lu})",\
                            (long) column, 0, (unsigned long) count];\
    }\
    if ([[_tableColumns objectAtIndex: column] isHidden])\
        return NSZeroRect;\
    NSInteger erste = [self _clkFirstColumn], letzte = [self _clkLastColumn];\
    rect.origin.x = [self _clkColumnStart];\
    rect.origin.y = 0.;\
    for (i = erste; i < column; i++)\
        if (![[_tableColumns objectAtIndex: i] isHidden])\
            rect.origin.x += [[_tableColumns objectAtIndex: i] width] + (i == erste ? pad : left) + right;\
    rect.size.width = [[_tableColumns objectAtIndex: column] width] + (column == erste ? pad : left) + (column == letzte ? endPad : right);\
    rect.size.height = 2 * [self _clkRowTop];\
    for (i = 0; i < numberOfRows; i++)\
        rect.size.height += rowHeightAtIndex(self, i) + _intercellSpacing.height;\
    rect.size.height = MAX(rect.size.height, [[self superview] bounds].size.height);\
    return rect;\
}
# rowsInRect: zählte eine Zeile zu viel; leere Rechtecke treffen nichts. columnIndexesInRect: fehlte (Test rowh).
/^- \(NSRange\) rowsInRect: \(NSRect\) rect \{$/,/^\}$/c\
- (NSRange) rowsInRect: (NSRect) rect {\
    NSInteger i, first = -1, last = -1, count = [self numberOfRows];\
    CGFloat y = [self _clkRowTop];\
\
    if (rect.size.width <= 0 || rect.size.height <= 0)\
        return NSMakeRange(0, 0);\
    for (i = 0; i < count \&\& y < NSMaxY(rect); i++) {\
        y += rowHeightAtIndex(self, i) + _intercellSpacing.height;\
        if (y > rect.origin.y) {\
            if (first < 0)\
                first = i;\
            last = i;\
        }\
    }\
    return first < 0 ? NSMakeRange(0, 0) : NSMakeRange(first, last - first + 1);\
}\
\
- (NSIndexSet *) columnIndexesInRect: (NSRect) rect {\
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];\
    NSInteger i, count = [_tableColumns count];\
\
    if (rect.size.width > 0 \&\& rect.size.height > 0)\
        for (i = 0; i < count; i++) {\
            NSRect c = [self rectOfColumn: i];\
            if (c.size.width > 0 && NSMaxX(c) > rect.origin.x \&\& c.origin.x < NSMaxX(rect))\
                [set addIndex: i];\
        }\
    return set;\
}
/^- \(NSInteger\) rowAtPoint: \(NSPoint\) point \{$/,/^\}$/c\
- (NSInteger) rowAtPoint: (NSPoint) point {\
    NSInteger i, count = [self numberOfRows];\
    CGFloat y = [self _clkRowTop];\
\
    for (i = 0; i < count; i++) {\
        y += rowHeightAtIndex(self, i) + _intercellSpacing.height;\
        if (point.y < y)\
            return i;\
    }\
    return -1;\
}
/^- \(NSRange\) columnsInRect: \(NSRect\) rect \{$/,/^\}$/c\
- (NSRange) columnsInRect: (NSRect) rect {\
    NSInteger i, count = [_tableColumns count], first = -1, last = -1;\
\
    for (i = 0; i < count; i++) {\
        NSRect c = [self rectOfColumn: i];\
        if (c.size.width > 0 && NSMaxX(c) > rect.origin.x && c.origin.x <= NSMaxX(rect)) {\
            if (first < 0)\
                first = i;\
            last = i;\
        }\
    }\
    return first < 0 ? NSMakeRange(0, 0) : NSMakeRange(first, last - first + 1);\
}
/^- \(NSRect\) frameOfCellAtColumn: \(NSInteger\) column row: \(NSInteger\) row \{$/,/^\}$/c\
- (NSRect) frameOfCellAtColumn: (NSInteger) column row: (NSInteger) row {\
    if (column < 0 || column >= [self numberOfColumns] || row < 0 || row >= [self numberOfRows])\
        return NSZeroRect;\
    if ([[_tableColumns objectAtIndex: column] isHidden])\
        return NSZeroRect;\
    NSRect c = [self rectOfColumn: column], r = [self rectOfRow: row];\
    return NSMakeRect(c.origin.x + (column == [self _clkFirstColumn] ? [self _clkColumnPad] : floor(_intercellSpacing.width / 2)),\
                      r.origin.y + floor(_intercellSpacing.height / 2),\
                      [[_tableColumns objectAtIndex: column] width], MAX(0, r.size.height - _intercellSpacing.height));\
}
/^- \(NSRect\) _adjustedFrame: \(NSRect\) frame forCell: \(NSCell \*\) dataCell \{$/,/^\}$/c\
- (NSRect) _adjustedFrame: (NSRect) frame forCell: (NSCell *) dataCell {\
    return frame;\
}
/^- \(CGFloat\) _displayWidthOfColumns \{$/,/^\}$/c\
- (CGFloat) _displayWidthOfColumns {\
    NSInteger n = 0;\
    CGFloat result = 2 * [self _clkColumnStart] + ([self effectiveStyle] == 4 ? _intercellSpacing.width : 2 * [self _clkColumnPad]);\
\
    for (NSTableColumn *c in _tableColumns)\
        if (![c isHidden]) {\
            result += [c width];\
            n++;\
        }\
    return result + MAX(0, n - 1) * _intercellSpacing.width;\
}\
/* erste und letzte sichtbare Spalte (Test thi); ohne sichtbare die erste und letzte überhaupt */\
- (NSInteger) _clkFirstColumn {\
    NSInteger i, count = [_tableColumns count];\
    for (i = 0; i < count; i++)\
        if (![[_tableColumns objectAtIndex: i] isHidden])\
            return i;\
    return 0;\
}\
- (NSInteger) _clkLastColumn {\
    NSInteger i, count = [_tableColumns count];\
    for (i = count - 1; i >= 0; i--)\
        if (![[_tableColumns objectAtIndex: i] isHidden])\
            return i;\
    return count - 1;\
}\
/* verteilt eine Breitenänderung gleichmäßig auf Spalten, die noch Spielraum bis zu ihrer kleinsten/größten Breite haben */\
- (void) _clkDistribute: (CGFloat) delta from: (NSInteger) first count: (NSInteger) n {\
    for (int pass = 0; pass < 8 && fabs(delta) > 0.01; pass++) {\
        NSInteger free = 0, i;\
        for (i = first; i < first + n; i++) {\
            NSTableColumn *c = [_tableColumns objectAtIndex: i];\
            if ([c isHidden])\
                continue;\
            if (delta > 0 ? [c width] < [c maxWidth] : [c width] > [c minWidth])\
                free++;\
        }\
        if (free == 0)\
            return;\
        CGFloat part = delta / free, rest = 0;\
        for (i = first; i < first + n; i++) {\
            NSTableColumn *c = [_tableColumns objectAtIndex: i];\
            CGFloat w = [c width], want;\
            if ([c isHidden] || !(delta > 0 ? w < [c maxWidth] : w > [c minWidth]))\
                continue;\
            want = MIN([c maxWidth], MAX([c minWidth], w + part));\
            rest += w + part - want;\
            [c setWidth: want];\
        }\
        delta = rest;\
    }\
    /* auf ganze Bildpunkte */\
    CGFloat scale = [self window] == nil ? 1 : ((CGFloat (*)(id, SEL)) objc_msgSend)([self window], sel_registerName("backingScaleFactor"));\
    if (!(scale > 0))\
        scale = 1;\
    for (NSInteger i = first; i < first + n; i++) {\
        NSTableColumn *c = [_tableColumns objectAtIndex: i];\
        CGFloat w = floor([c width] * scale + 0.01) / scale;\
        if (![c isHidden] && w != [c width] && w >= [c minWidth])\
            [c setWidth: w];\
    }\
}\
- (void) _clkFitColumns {\
    NSClipView *clip = (NSClipView *) [self superview];\
    NSInteger count = [_tableColumns count], style = [self columnAutoresizingStyle];\
    CGFloat width = [clip isKindOfClass: [NSClipView class]] ? [clip bounds].size.width : _bounds.size.width;\
    CGFloat delta = width - [self _displayWidthOfColumns];\
\
    if (count == 0 || style == 0 || width <= 0)\
        return;\
    if (style == 1)\
        [self _clkDistribute: delta from: 0 count: count];\
    else if (style == 5 || style == 2)\
        [self _clkDistribute: delta from: [self _clkFirstColumn] count: 1];\
    else\
        [self _clkDistribute: delta from: [self _clkLastColumn] count: 1];\
    [self setNeedsDisplay: YES];\
}
/^- \(void\) sizeLastColumnToFit \{$/,/^\}$/c\
- (void) sizeLastColumnToFit {\
    NSClipView *clip = (NSClipView *) [self superview];\
    NSInteger count = [_tableColumns count];\
\
    if (count > 0 && [clip isKindOfClass: [NSClipView class]]) {\
        [self _clkDistribute: [clip bounds].size.width - [self _displayWidthOfColumns] from: [self _clkLastColumn] count: 1];\
        [self tile];\
        [self setNeedsDisplay: YES];\
    }\
}
/^- \(void\) resizeWithOldSuperviewSize: \(NSSize\) oldSize \{$/,/^\}$/c\
- (void) resizeWithOldSuperviewSize: (NSSize) oldSize {\
    /* nur eine andere Breite verteilt die Spalten neu, das erste Einsetzen nicht (Tests tabt, thi) */\
    if ([[self superview] bounds].size.width != oldSize.width)\
        [self _clkFitColumns];\
    [self tile];\
}
/^- \(void\) sizeToFit \{$/,/^\}$/c\
- (void) sizeToFit {\
    if ([self columnAutoresizingStyle] == 0 && [_tableColumns count] > 0) {\
        NSView *clip = [[self superview] isKindOfClass: [NSClipView class]] ? [self superview] : self;\
        [self _clkDistribute: [clip bounds].size.width - [self _displayWidthOfColumns] from: 0 count: [_tableColumns count]];\
    } else\
        [self _clkFitColumns];\
    [self tile];\
}
/^- \(void\) highlightSelectionInClipRect: \(NSRect\) rect \{$/,/^\}$/c\
- (void) highlightSelectionInClipRect: (NSRect) rect {\
    if (ClkTableIsViewBased(self))\
        return;\
    NSInteger row, column, count = [_tableColumns count];\
    NSInteger numberOfRows = [self numberOfRows];\
    BOOL round = [self effectiveStyle] == 2 || [self effectiveStyle] == 3;\
\
    /* eingerückte Tabellen (macOS 11+): gewählte Zeilen abgerundet */\
    for (row = 0; round && row < numberOfRows; ++row)\
        if ([self isRowSelected: row] && row != _editedRow) {\
            [[NSColor selectedControlColor] setFill];\
            [[NSBezierPath bezierPathWithRoundedRect: NSInsetRect([self rectOfRow: row], 10, 0) xRadius: 6 yRadius: 6] fill];\
        }\
    for (column = 0; column < count; ++column)\
        for (row = 0; row < numberOfRows; ++row)\
            if (([self isColumnSelected: column] || (!round && [self isRowSelected: row])) && !(row == _editedRow && column == _editedColumn)) {\
                /* aneinanderstoßend über die ganze Zeile (Cocotron: nur die Zellen) */\
                NSRect r = [self rectOfRow: row], c = [self rectOfColumn: column];\
                CGFloat x0 = column == 0 ? 0 : c.origin.x, x1 = column == count - 1 ? NSMaxX(r) : NSMaxX(c);\
                [self drawHighlightedSelectionForColumn: column row: row inRect: NSMakeRect(x0, r.origin.y, x1 - x0, r.size.height)];\
            }\
}
/^- \(void\) tile \{$/,/^\}$/{
/^    \[self sizeLastColumnToFit\];$/d
}
/^- \(void\) noteNumberOfRowsChanged \{$/,/^\}$/{
s/^    if \(numberOfRows > 0\) \{$/    if ([[self superview] isKindOfClass: [NSClipView class]])\
        size.width = MAX([self _displayWidthOfColumns], [[self superview] bounds].size.width);\
    else if (numberOfRows > 0) {/
}
/^- \(void\) drawRow: \(NSInteger\) row clipRect: \(NSRect\) clipRect \{$/,/^\}$/s/^    for \(; drawThisColumn < NSMaxRange\(visibleColumns\); drawThisColumn\+\+\) \{$/    NSCell *full = [self _clkFullWidthCellForRow: row];\
    if (full != nil) {\
        [full drawWithFrame: [self _clkFullWidthFrameForRow: row] inView: self];\
        return;\
    }\
&\
        if ([[_tableColumns objectAtIndex: drawThisColumn] isHidden])\
            continue;/
s/^        _gridColor = \[\[keyed decodeObjectForKey: @"NSGridColor"\] retain\];$/&\
        if ([keyed containsValueForKey: @"NSTableViewStyle"])\
            [self setStyle: [keyed decodeIntegerForKey: @"NSTableViewStyle"]];\
        if ([keyed containsValueForKey: @"NSTableViewSelectionHighlightStyle"])\
            _selectionHighlightStyle = [keyed decodeIntegerForKey: @"NSTableViewSelectionHighlightStyle"];/
s/^            _gridStyleMask = NSTableViewGridNone;$/&\
        if ([keyed containsValueForKey: @"NSColumnAutoresizingStyle"])\
            [self setColumnAutoresizingStyle: [keyed decodeIntegerForKey: @"NSColumnAutoresizingStyle"]];/
s/^#import <AppKit\/NSTableCornerView\.h>$/&\
#import <objc\/runtime.h>\
#import <objc\/message.h>\
#include <math.h>\
@interface NSTableView (ClkGeometry)\
- (CGFloat) _displayWidthOfColumns;\
- (NSInteger) _clkFirstColumn;\
- (NSInteger) _clkLastColumn;\
- (CGFloat) _clkColumnStart;\
- (CGFloat) _clkColumnPad;\
- (void) _clkAskHeights: (NSIndexSet *) indexSet;\
@end/
# ClokeOS: Zeilenfarben wie Apple über -_alternatingRowBackgroundColors der Tabelle (Logic Pros MAKitTableView überschreibt sie: hellere Zeilen im
# Inspektor) und durchscheinend gefüllt (Test altt)
/^- \(void\) drawBackgroundInClipRect: \(NSRect\) clipRect \{$/,/^\}$/{
s/^    NSArray \*rowColors = \[NSColor controlAlternatingRowBackgroundColors\];$/    NSArray *rowColors = [self performSelector: @selector(_alternatingRowBackgroundColors)];/
s/NSRectFill\(rectToFill\);/NSRectFillUsingOperation(rectToFill, NSCompositeSourceOver);/
}
s/^- \(void\) drawBackgroundInClipRect: \(NSRect\) clipRect \{$/- (NSArray *) _alternatingRowBackgroundColors {\
    return [NSColor controlAlternatingRowBackgroundColors];\
}\
\
&/
# ClokeOS: _rowHeightsCount wurde nie gesetzt, die Höhen aus tableView:heightOfRow: also abgefragt, aber nie benutzt; outlineView:heightOfRowByItem:
# fehlte ganz (Logic Pro: "Icon"-Zeile im Inspektor, Test rowh). Ruft das Programm noteHeightOfRows… selbst auf, wird danach neu gelegt.
/^- \(void\) noteHeightOfRowsWithIndexesChanged: /,/^\}$/{
s/^- \(void\) noteHeightOfRowsWithIndexesChanged: \(NSIndexSet \*\) indexSet \{$/- (void) noteHeightOfRowsWithIndexesChanged: (NSIndexSet *) indexSet {\
    [self _clkAskHeights: indexSet];\
    clk_asked = self;   \/* nur die genannten Zeilen neu fragen *\/\
    [self tile];\
    clk_asked = nil;\
}\
\
- (void) _clkAskHeights: (NSIndexSet *) indexSet {/
s/^    _rowHeights = realloc\(.*$/&\
    for (row = _rowHeightsCount; row < numberOfRows; row++)\
        _rowHeights[row] = _standardRowHeight;\
    _rowHeightsCount = numberOfRows;/
s/^    if \(_delegate != nil \&\& \[_delegate respondsToSelector: @selector$/    if (ClkTableAsksHeights(self)) {/
/^ *\(tableView:heightOfRow:\)\] == YES\) \{$/d
s/= \[_delegate tableView: self heightOfRow: row\];$/= ClkTableAskHeight(self, row);/
}
/^- \(void\) noteNumberOfRowsChanged \{$/,/^\}$/s/^    \[self noteHeightOfRowsWithIndexesChanged:$/    if (clk_asked != self \&\& !(clk_keep == self \&\& _rowHeightsCount == numberOfRows))\
        [self _clkAskHeights:/
/^- \(void\) setDelegate: delegate \{$/,/^\}$/s/^    _delegate = delegate;$/&\
    if (_dataSource != nil \&\& _delegate != nil \&\& ClkTableAsksHeights(self))\
        _rowHeightsCount = 0, [self tile];/
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSTableView)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: tile legt nur neu und fragt den Delegate wie bei Apple nicht nach Zeilenhöhen, solange die Zeilenzahl stimmt. Vorher bekam er beim Umbau eines
# Fensters vor reloadData Einträge, die er schon freigegeben hatte (Absturz in Logics Projektdialog nach dem Schließen eines Projekts).
/^- \(void\) tile \{$/,/^\}$/s/^    \[self noteNumberOfRowsChanged\];$/    clk_keep = self;\
&\
    clk_keep = nil;/
s/^    \[self tile\]; \/\/ documented$/    _rowHeightsCount = 0;\
&/
/^- \(void\) setRowHeight: /,/^\}$/{
s/^    \[self tile\];$/    _rowHeightsCount = 0;\
&/
}
# ClokeOS: die Zelle schaltet selbst um (appkit/tracking.m)
/^            \[clickedCell setNextState\];$/d
# ClokeOS: endEditing: übernimmt den Text nicht mehr (NSCell.m.sed)
s/^    \[_editingCell endEditing: _currentEditor\];$/    if (_currentEditor)\
        [_editingCell setStringValue: [_currentEditor string]];\
&/
# ClokeOS: Maße neuer Tabellen (appkit/tablehead.m)
/^- \(?i?d?\)? ?initWithFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^    _selectedRowIndexes = \[\[NSIndexSet alloc\] init\];$/    extern void ClkTableDefaults(CGFloat *, NSSize *);\
    extern CGFloat ClkTableHeadHeight(CGFloat);\
    ClkTableDefaults(\&_standardRowHeight, \&_intercellSpacing);\
    _clickedRow = _clickedColumn = -1;\
&/
s/^                                      _standardRowHeight \+$/                                      ClkTableHeadHeight(_standardRowHeight +/
s/^                                              _intercellSpacing\.height\)\];$/                                              _intercellSpacing.height))];/
}
# ClokeOS: die Höhe gibt die erste sichtbare Spalte
s/^        size\.height = \[self rectOfColumn: 0\]\.size\.height;$/        size.height = [self rectOfColumn: [self _clkFirstColumn]].size.height;/
