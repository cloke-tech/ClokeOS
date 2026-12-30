/*
 * NSBrowser (Spaltenansicht): Pfade, Auswahl, Spaltenbreiten und die Element-Delegates, wie Apps sie seit 10.6 erwarten.
 *
 * Cocotrons Fassung kennt nur das Matrix-Delegate ohne path/setPath:/isLoaded und zählt leere Plätze als sichtbare Spalten. Hier stehen die
 * ersetzten und fehlenden Methoden als Kategorie; Speicher bleiben die Felder der Klasse (_matrices, _scrollViews, …). Zusätzliches steckt in
 * einem angehängten Wörterbuch. Verhalten mit dem Mac verglichen (Test brwt: Rückgaben, Nachladen, Auswahl). Abweichung: die Spalten blättern
 * ganze Spalten weit, es gibt keine äußere NSScrollView.
 */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

@interface NSObject (CLKBrowserDelegate)
- (void) browser: (id) b createRowsForColumn: (NSInteger) c inMatrix: (id) m;
- (NSInteger) browser: (id) b numberOfRowsInColumn: (NSInteger) c;
- (void) browser: (id) b willDisplayCell: (id) cell atRow: (NSInteger) r column: (NSInteger) c;
- (id) rootItemForBrowser: (id) b;
- (NSInteger) browser: (id) b numberOfChildrenOfItem: (id) i;
- (id) browser: (id) b child: (NSInteger) n ofItem: (id) i;
- (BOOL) browser: (id) b isLeafItem: (id) i;
- (id) browser: (id) b objectValueForItem: (id) i;
- (NSString *) browser: (id) b titleOfColumn: (NSInteger) c;
- (BOOL) browser: (id) b isColumnValid: (NSInteger) c;
- (NSIndexSet *) browser: (id) b selectionIndexesForProposedSelection: (NSIndexSet *) s inColumn: (NSInteger) c;
- (void) browser: (id) b willDisplayCell: (id) cell atRow: (NSInteger) r;
@end
@interface NSMatrix (CLKBrowserPrivate)
- (void) _selectCell: (NSCell *) c deselectOthers: (BOOL) d;
- (void) _deselectAllCells;
@end
@interface NSBrowser (CLKBrowser)
- (NSString *) pathSeparator;
- (NSString *) pathToColumn: (NSInteger) column;
- (CGFloat) minColumnWidth;
- (NSInteger) numberOfVisibleColumns;
- (void) clkPlace;
- (void) _unloadAfterColumn: (NSInteger) c;
- (NSInteger) selectedRowInColumn: (NSInteger) c;
- (NSMatrix *) _reloadColumn: (NSInteger) c preserveSelection: (BOOL) p;
- (void) updateScroller;
- (NSBorderType) borderType;
- (NSRect) frameOfScroller;
@end
@interface NSColor (CLKBrowserColors)
+ (NSColor *) separatorColor;
+ (NSColor *) selectedContentBackgroundColor;
+ (NSColor *) alternateSelectedControlTextColor;
+ (NSColor *) labelColor;
+ (NSColor *) secondaryLabelColor;
@end

static const char kExtra;
static NSMutableDictionary *extra(id b) {
    NSMutableDictionary *d = objc_getAssociatedObject(b, &kExtra);
    if (!d) { d = [NSMutableDictionary dictionary]; objc_setAssociatedObject(b, &kExtra, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return d;
}
static BOOL itemBased(id d) { return [d respondsToSelector: @selector(browser:numberOfChildrenOfItem:)]; }
static NSInteger xint(id b, NSString *k, NSInteger dflt) { NSNumber *n = [extra(b) objectForKey: k]; return n ? [n integerValue] : dflt; }
static void setx(id b, NSString *k, NSInteger v) { [extra(b) setObject: [NSNumber numberWithInteger: v] forKey: k]; }

@implementation NSBrowser (CLKBrowser)

// am Ende von initWithFrame:/initWithCoder: (patches/…/NSBrowser.m.sed)
- (void) clkSetup: (NSKeyedUnarchiver *) k {
    _allowsEmptySelection = k ? _allowsEmptySelection : YES;
    _separatesColumns = k ? _separatesColumns : YES;
    _minColumnWidth = [k containsValueForKey: @"NSMinColumnWidth"] ? [k decodeIntForKey: @"NSMinColumnWidth"] : 100;
    _maxVisibleColumns = [k containsValueForKey: @"NSMaxNumberOfVisibleColumns"] ? [k decodeIntForKey: @"NSMaxNumberOfVisibleColumns"] : 0;
    if ([k containsValueForKey: @"NSColumnResizingType"]) setx(self, @"resize", [k decodeIntForKey: @"NSColumnResizingType"]);
    NSString *s = [k containsValueForKey: @"NSPathSeparator"] ? [k decodeObjectForKey: @"NSPathSeparator"] : nil;
    if ([s length]) [extra(self) setObject: s forKey: @"sep"];
    _selectedColumn = -1;
    [_backgroundColor release];
    _backgroundColor = [[NSColor controlBackgroundColor] retain];
    [self tile];
}

#pragma mark Eigenschaften
- (NSString *) pathSeparator { NSString *s = [extra(self) objectForKey: @"sep"]; return s ? s : @"/"; }
- (void) setPathSeparator: (NSString *) s { if (s) [extra(self) setObject: [[s copy] autorelease] forKey: @"sep"]; }
- (CGFloat) minColumnWidth { return _minColumnWidth; }
- (void) setMinColumnWidth: (CGFloat) w { _minColumnWidth = w < 1 ? 1 : (int) w; [self tile]; }
- (NSUInteger) columnResizingType { return xint(self, @"resize", 1); }
- (void) setColumnResizingType: (NSUInteger) t { setx(self, @"resize", t); [self tile]; }
- (BOOL) prefersAllColumnUserResizing { return xint(self, @"allresize", 0); }
- (void) setPrefersAllColumnUserResizing: (BOOL) f { setx(self, @"allresize", f); }
- (BOOL) allowsTypeSelect { return xint(self, @"type", 1); }
- (void) setAllowsTypeSelect: (BOOL) f { setx(self, @"type", f); }
- (BOOL) autohidesScroller { return xint(self, @"hides", 0); }
- (void) setAutohidesScroller: (BOOL) f { setx(self, @"hides", f); }
- (NSBorderType) borderType { return xint(self, @"border", NSNoBorder); }
- (void) setBorderType: (NSBorderType) t { setx(self, @"border", t); [self setNeedsDisplay: YES]; }
- (CGFloat) rowHeight { return xint(self, @"row", 17); }
- (void) setRowHeight: (CGFloat) h { setx(self, @"row", h); }
- (NSString *) columnsAutosaveName { return [extra(self) objectForKey: @"autosave"]; }
- (void) setColumnsAutosaveName: (NSString *) n { if (n) [extra(self) setObject: n forKey: @"autosave"]; }
- (id) cellPrototype { return _cellPrototype; }
- (void) setCellPrototype: (id) c { if (c != _cellPrototype) { [_cellPrototype release]; _cellPrototype = [c retain]; } }
- (NSInteger) clickedRow { return xint(self, @"crow", -1); }
- (NSInteger) clickedColumn { return xint(self, @"ccol", -1); }
- (BOOL) isLoaded { return [_matrices count] > 0; }
- (void) setDraggingSourceOperationMask: (NSDragOperation) m forLocal: (BOOL) l { setx(self, l ? @"draglocal" : @"dragext", m); }
- (NSDragOperation) draggingSourceOperationMaskForLocal: (BOOL) l { return xint(self, l ? @"draglocal" : @"dragext", l ? NSDragOperationEvery : NSDragOperationNone); }
- (BOOL) acceptsFirstResponder { return YES; }
- (BOOL) isOpaque { return NO; }

#pragma mark Spalten
- (NSInteger) clkPlaces {
    CGFloat w = [self bounds].size.width;
    NSInteger n = (NSInteger) floor(w / (_minColumnWidth > 0 ? _minColumnWidth : 100));
    if (_maxVisibleColumns > 0 && n > _maxVisibleColumns) n = _maxVisibleColumns;
    return n < 1 ? 1 : n;
}
- (NSInteger) numberOfVisibleColumns { return _numberOfVisibleColumns; }
- (void) setMaxVisibleColumns: (NSInteger) n { _maxVisibleColumns = n; [self tile]; [self setNeedsDisplay: YES]; }
- (NSInteger) lastVisibleColumn {
    NSInteger l = _firstVisibleColumn + _numberOfVisibleColumns - 1, m = (NSInteger) [_matrices count] - 1;
    return l < m ? l : m;
}
- (NSRect) titleFrameOfColumn: (NSInteger) c {
    CGFloat w = [self bounds].size.width / (_numberOfVisibleColumns > 0 ? _numberOfVisibleColumns : 1);
    NSInteger i = c - _firstVisibleColumn; CGFloat x0 = floor(i * w), x1 = floor((i + 1) * w);
    return NSMakeRect(x0, [self bounds].size.height - 20, x1 - x0, 20);
}
- (NSRect) frameOfColumn: (NSInteger) c {
    NSRect t = [self titleFrameOfColumn: c], b = [self bounds];
    NSRect r = NSMakeRect(t.origin.x, 0, t.size.width, b.size.height - (_isTitled ? 20 : 0));
    if (_hasHorizontalScroller && [_matrices count] > _numberOfVisibleColumns) { CGFloat h = [NSScroller scrollerWidth]; r.origin.y += h; r.size.height -= h; }
    if (c - _firstVisibleColumn < _numberOfVisibleColumns - 1) r.size.width -= 1;   // Trennlinie
    if (r.size.height < 0) r.size.height = 0;
    return r;
}
- (NSRect) frameOfInsideOfColumn: (NSInteger) c { NSRect r = [self frameOfColumn: c]; r.origin = NSZeroPoint; return r; }
- (CGFloat) widthOfColumn: (NSInteger) c { return [self frameOfColumn: c].size.width; }
- (void) setWidth: (CGFloat) w ofColumn: (NSInteger) c { }
- (CGFloat) defaultColumnWidth { return xint(self, @"defw", _minColumnWidth); }
- (void) setDefaultColumnWidth: (CGFloat) w { setx(self, @"defw", w); }
- (CGFloat) columnWidthForColumnContentWidth: (CGFloat) w { return w; }
- (CGFloat) columnContentWidthForColumnWidth: (CGFloat) w { return w; }

- (void) clkFit: (NSMatrix *) m in: (NSScrollView *) sv {
    CGFloat w = [[sv contentView] bounds].size.width, h = 0;
    NSArray *cells = [m cells];
    if ([cells count]) h = ceil([[cells objectAtIndex: 0] cellSize].height);
    if (h < 17) h = 17;
    if (itemBased(_delegate)) h = [self rowHeight];
    [m setIntercellSpacing: NSMakeSize(0, 2)];
    [m setCellSize: NSMakeSize(w, h)];
    [m sizeToCells];
}
// Matrizen auf die sichtbaren Plätze verteilen
- (void) clkPlace {
    NSInteger i, n = [_scrollViews count], cnt = [_matrices count];
    if (_firstVisibleColumn > cnt - 1) _firstVisibleColumn = cnt > 0 ? cnt - 1 : 0;
    for (i = 0; i < n; i++) {   // erst abhängen: eine Ansicht darf nie zwei Eltern haben
        NSScrollView *sv = [_scrollViews objectAtIndex: i]; NSInteger c = _firstVisibleColumn + i;
        id want = c < cnt ? [_matrices objectAtIndex: c] : nil;
        if ([sv documentView] && [sv documentView] != want) [sv setDocumentView: nil];
    }
    for (i = 0; i < n; i++) {
        NSScrollView *sv = [_scrollViews objectAtIndex: i]; NSInteger c = _firstVisibleColumn + i;
        if (c >= cnt) continue;
        NSMatrix *m = [_matrices objectAtIndex: c];
        if ([sv documentView] != m) [sv setDocumentView: m];
        [self clkFit: m in: sv];
        [sv setLineScroll: [m cellSize].height + 2];
        [sv setPageScroll: [[sv contentView] frame].size.height];
    }
    [self updateScroller];
    [self setNeedsDisplay: YES];
}
- (void) tile {
    NSInteger i;
    _numberOfVisibleColumns = (int) [self clkPlaces];
    while ([_scrollViews count] > _numberOfVisibleColumns) { [[_scrollViews lastObject] setDocumentView: nil]; [[_scrollViews lastObject] removeFromSuperview]; [_scrollViews removeLastObject]; }
    for (i = 0; i < _numberOfVisibleColumns; i++) {
        NSRect f = [self frameOfColumn: _firstVisibleColumn + i];
        if (i < [_scrollViews count]) { [[_scrollViews objectAtIndex: i] setFrame: f]; continue; }
        NSScrollView *v = [[[NSScrollView alloc] initWithFrame: f] autorelease];
        [v setBorderType: NSNoBorder]; [v setHasVerticalScroller: YES]; [v setHasHorizontalScroller: NO]; [v setAutohidesScrollers: YES]; [v setDrawsBackground: NO];
        [_scrollViews addObject: v];
        [self addSubview: v];
    }
    [self clkPlace];
    if (_horizontalScroller) [_horizontalScroller setFrame: [self frameOfScroller]];
}
- (void) resizeSubviewsWithOldSize: (NSSize) s { [self tile]; }
- (void) setFrameSize: (NSSize) s { [super setFrameSize: s]; [self tile]; }
- (void) updateScroller {
    BOOL need = _hasHorizontalScroller && [_matrices count] > _numberOfVisibleColumns;
    if (!_horizontalScroller) return;
    if (need && ![_horizontalScroller superview]) [self addSubview: _horizontalScroller];
    [_horizontalScroller setHidden: !need];
    if (need) {
        CGFloat hidden = (CGFloat) [_matrices count] - _numberOfVisibleColumns;
        [_horizontalScroller setFloatValue: _firstVisibleColumn / hidden knobProportion: (CGFloat) _numberOfVisibleColumns / [_matrices count]];
        [_horizontalScroller setEnabled: YES];
    }
}
- (NSScrollView *) createScrollViewAtIndex: (NSInteger) i { return i < [_scrollViews count] ? [_scrollViews objectAtIndex: i] : nil; }
- (void) scrollColumnsLeftBy: (NSInteger) n { if (n > _firstVisibleColumn) n = _firstVisibleColumn; if (n > 0) { _firstVisibleColumn -= n; [self clkPlace]; } }
- (void) scrollColumnsRightBy: (NSInteger) n {
    NSInteger most = (NSInteger) [_matrices count] - _numberOfVisibleColumns - _firstVisibleColumn;
    if (n > most) n = most;
    if (n > 0) { _firstVisibleColumn += n; [self clkPlace]; }
}
- (void) scrollColumnToVisible: (NSInteger) c {
    if (c < _firstVisibleColumn) [self scrollColumnsLeftBy: _firstVisibleColumn - c];
    else if (c > _firstVisibleColumn + _numberOfVisibleColumns - 1) [self scrollColumnsRightBy: c - (_firstVisibleColumn + _numberOfVisibleColumns - 1)];
}
- (void) scrollRowToVisible: (NSInteger) r inColumn: (NSInteger) c { NSMatrix *m = [self matrixInColumn: c]; if (r >= 0 && r < [m numberOfRows]) [m scrollRectToVisible: [m cellFrameAtRow: r column: 0]]; }

#pragma mark Laden
- (NSMatrix *) matrixInColumn: (NSInteger) c { return c >= 0 && c < [_matrices count] ? [_matrices objectAtIndex: c] : nil; }
- (NSInteger) columnOfMatrix: (NSMatrix *) m { NSUInteger i = [_matrices indexOfObjectIdenticalTo: m]; return i == NSNotFound ? -1 : (NSInteger) i; }
- (NSMatrix *) createMatrixInColumn: (NSInteger) c {
    while ([_matrices count] <= c) {
        NSMatrix *m = [[[(_matrixClass ? _matrixClass : [NSMatrix class]) alloc] initWithFrame: [self frameOfInsideOfColumn: c]] autorelease];
        [m setTarget: self]; [m setAction: @selector(doClick:)]; [m setDoubleAction: @selector(doDoubleClick:)];
        if (_cellPrototype) [m setPrototype: _cellPrototype]; else [m setCellClass: _cellClass];
        [m setAutosizesCells: NO]; [m setAllowsEmptySelection: _allowsEmptySelection]; [m setMode: _allowsMultipleSelection ? NSListModeMatrix : NSRadioModeMatrix];
        [m setDrawsBackground: NO]; [m setRefusesFirstResponder: YES];
        [_titles addObject: [NSNull null]]; [_matrices addObject: m];
    }
    return [_matrices objectAtIndex: c];
}
- (void) _unloadAfterColumn: (NSInteger) c {
    BOOL any = NO;
    while ((NSInteger) [_matrices count] > c + 1) {
        [[[_matrices lastObject] enclosingScrollView] setDocumentView: nil];
        [_matrices removeLastObject]; [_titles removeLastObject]; any = YES;
    }
    if (_selectedColumn > c) _selectedColumn = (int) c;
    if (!any) return;
    NSInteger most = (NSInteger) [_matrices count] - _numberOfVisibleColumns;
    if (_firstVisibleColumn > most) _firstVisibleColumn = most > 0 ? (int) most : 0;
    [self clkPlace];
}
- (void) unloadLastColumn { [self _unloadAfterColumn: (NSInteger) [_matrices count] - 2]; }

- (id) clkItem: (NSInteger) c {   // Element, dessen Kinder in Spalte c stehen
    if (c == 0) return [_delegate respondsToSelector: @selector(rootItemForBrowser:)] ? [_delegate rootItemForBrowser: self] : nil;
    return [[[self matrixInColumn: c - 1] selectedCell] representedObject];
}
- (NSMatrix *) _reloadColumn: (NSInteger) c preserveSelection: (BOOL) keep {
    NSMatrix *m = [self createMatrixInColumn: c];
    NSInteger row = [m selectedCell] ? [m selectedRow] : -1, i, n;
    NSString *name = keep && row >= 0 ? [[[[m selectedCell] stringValue] copy] autorelease] : nil;
    id title = [NSNull null], d = _delegate;
    [m _deselectAllCells];
    [m renewRows: 0 columns: 1];
    if ([d respondsToSelector: @selector(browser:createRowsForColumn:inMatrix:)]) [d browser: self createRowsForColumn: c inMatrix: m];
    else if (itemBased(d)) {
        id item = [self clkItem: c];
        n = [d browser: self numberOfChildrenOfItem: item];
        [m renewRows: n columns: 1];
        for (i = 0; i < n; i++) {
            id kid = [d browser: self child: i ofItem: item]; NSBrowserCell *x = (NSBrowserCell *) [m cellAtRow: i column: 0];
            id v = [d respondsToSelector: @selector(browser:objectValueForItem:)] ? [d browser: self objectValueForItem: kid] : nil;
            [x setRepresentedObject: kid]; [x setObjectValue: v];
            if ([x respondsToSelector: @selector(setLeaf:)]) { [x setLeaf: [d browser: self isLeafItem: kid]]; [x setLoaded: YES]; }
            if ([d respondsToSelector: @selector(browser:willDisplayCell:atRow:column:)]) [d browser: self willDisplayCell: x atRow: i column: c];
        }
    } else if ([d respondsToSelector: @selector(browser:numberOfRowsInColumn:)]) {
        n = [d browser: self numberOfRowsInColumn: c];
        [m renewRows: n columns: 1];
        for (i = 0; i < n; i++) { id x = [m cellAtRow: i column: 0]; [d browser: self willDisplayCell: x atRow: i column: c]; if ([x respondsToSelector: @selector(setLoaded:)]) [x setLoaded: YES]; }
    }
    if (name) {
        n = [m numberOfRows];
        if (row >= n || ![[[m cellAtRow: row column: 0] stringValue] isEqualToString: name])
            for (i = 0, row = -1; i < n; i++) if ([[[m cellAtRow: i column: 0] stringValue] isEqualToString: name]) { row = i; break; }
        if (row >= 0) [m selectCellAtRow: row column: 0]; else [self _unloadAfterColumn: c];
    }
    if ([d respondsToSelector: @selector(browser:titleOfColumn:)]) title = [d browser: self titleOfColumn: c];
    else if (_takesTitleFromPreviousColumn && c > 0) title = [[[self matrixInColumn: c - 1] selectedCell] stringValue];
    [_titles replaceObjectAtIndex: c withObject: title ? title : [NSNull null]];
    [self clkPlace];
    [m setNeedsDisplay: YES];
    return m;
}
- (void) reloadColumn: (NSInteger) c { [self _reloadColumn: c preserveSelection: YES]; }
- (void) loadColumnZero { [self _unloadAfterColumn: 0]; _firstVisibleColumn = 0; _selectedColumn = -1; [self _reloadColumn: 0 preserveSelection: NO]; }
- (void) addColumn { NSInteger c = [_matrices count]; [self _reloadColumn: c preserveSelection: NO]; [self scrollColumnToVisible: c]; }
- (void) setLastColumn: (NSInteger) c { [self _unloadAfterColumn: c]; }
- (void) validateVisibleColumns {
    NSInteger i;
    if ([_delegate respondsToSelector: @selector(browser:isColumnValid:)])
        for (i = _firstVisibleColumn; i <= [self lastVisibleColumn]; i++) if (![_delegate browser: self isColumnValid: i]) [self _reloadColumn: i preserveSelection: YES];
}
- (void) reloadItem: (id) item reloadChildren: (BOOL) kids { NSInteger c; for (c = 0; c < [_matrices count]; c++) [self _reloadColumn: c preserveSelection: YES]; }
- (void) reloadDataForRowIndexes: (NSIndexSet *) r inColumn: (NSInteger) c { [self _reloadColumn: c preserveSelection: YES]; }
- (void) noteHeightOfRowsWithIndexesChanged: (NSIndexSet *) r inColumn: (NSInteger) c { [self clkPlace]; }
- (void) viewWillDraw { if (![_matrices count] && _delegate) [self loadColumnZero]; [super viewWillDraw]; }

#pragma mark Auswahl und Pfad
- (void) _reloadSelectionInColumn: (NSInteger) c {   // nach geänderter Auswahl in Spalte c: folgende Spalten anpassen
    NSMatrix *m = [self matrixInColumn: c]; id cell = [m selectedCell];
    if (!m) return;
    _selectedColumn = (int) (cell ? c : c - 1);
    if (cell && [[m selectedCells] count] <= 1 && ![cell isLeaf]) {
        [self _reloadColumn: c + 1 preserveSelection: NO];
        [self _unloadAfterColumn: c + 1];
        [self scrollColumnToVisible: c + 1];
    } else [self _unloadAfterColumn: c];
    [self scrollColumnToVisible: c];
    [m setNeedsDisplay: YES];
}
- (void) selectRow: (NSInteger) r inColumn: (NSInteger) c {
    NSMatrix *m = [self matrixInColumn: c];
    if (r < 0 || r >= [m numberOfRows]) return;
    [m selectCellAtRow: r column: 0];
    [self _reloadSelectionInColumn: c];
    [self scrollRowToVisible: r inColumn: c];
}
- (void) selectRowIndexes: (NSIndexSet *) s inColumn: (NSInteger) c {
    NSMatrix *m = [self matrixInColumn: c]; NSUInteger i, n = 0;
    if ([s count] == 1) { [self selectRow: [s firstIndex] inColumn: c]; return; }
    [m _deselectAllCells];
    for (i = [s firstIndex]; i != NSNotFound; i = [s indexGreaterThanIndex: i]) if (i < [m numberOfRows]) [m _selectCell: [m cellAtRow: i column: 0] deselectOthers: n++ == 0];
    [self _reloadSelectionInColumn: c];
}
- (NSIndexSet *) selectedRowIndexesInColumn: (NSInteger) c {
    NSMutableIndexSet *s = [NSMutableIndexSet indexSet]; NSMatrix *m = [self matrixInColumn: c]; NSArray *sel = [m selectedCells]; NSInteger i;
    if ([m selectedCell]) for (i = 0; i < [m numberOfRows]; i++) if ([sel indexOfObjectIdenticalTo: [m cellAtRow: i column: 0]] != NSNotFound) [s addIndex: i];
    return s;
}
- (NSInteger) selectedRowInColumn: (NSInteger) c { NSMatrix *m = [self matrixInColumn: c]; return [m selectedCell] ? [m selectedRow] : -1; }
- (NSInteger) selectedColumn { NSInteger i; for (i = 0; i < [_matrices count]; i++) if (![[_matrices objectAtIndex: i] selectedCell]) break; return i - 1; }
- (id) selectedCell { return [self selectedCellInColumn: [self selectedColumn]]; }
- (NSArray *) selectedCells { return [[self matrixInColumn: [self selectedColumn]] selectedCells]; }
- (id) loadedCellAtRow: (NSInteger) r column: (NSInteger) c { NSMatrix *m = [self matrixInColumn: c]; return r >= 0 && r < [m numberOfRows] ? [m cellAtRow: r column: 0] : nil; }
- (void) selectAll: (id) s { if (_allowsMultipleSelection) { NSInteger c = [self selectedColumn]; [[self matrixInColumn: c < 0 ? 0 : c] selectAll: s]; } }

- (NSString *) pathToColumn: (NSInteger) c {
    NSMutableString *p = [NSMutableString string]; NSInteger i, n = [_matrices count];
    for (i = 0; i < c && i < n; i++) { NSString *s = [[[_matrices objectAtIndex: i] selectedCell] stringValue]; if (!s) break; [p appendString: [self pathSeparator]]; [p appendString: s]; }
    return p;
}
- (NSString *) path { return [self pathToColumn: [_matrices count]]; }
- (BOOL) setPath: (NSString *) path {
    if (![path length]) return YES;
    NSMutableArray *parts = [NSMutableArray array]; NSString *s; NSInteger i, r, n;
    for (s in [path componentsSeparatedByString: [self pathSeparator]]) if ([s length]) [parts addObject: s];
    if (![_matrices count]) [self loadColumnZero];
    for (i = 0; ; i++) {
        NSMatrix *m = [self matrixInColumn: i];
        s = i < [parts count] ? [parts objectAtIndex: i] : nil;
        if (!m) return s == nil;   // hinter einem Blatt
        for (r = 0, n = [m numberOfRows]; s && r < n; r++) if ([[[m cellAtRow: r column: 0] stringValue] isEqualToString: s]) break;
        if (!s || r == n) {   // Ende des Pfads oder nicht gefunden: hier nichts gewählt, dahinter nichts geladen
            [m deselectAllCells]; [self _unloadAfterColumn: i]; _selectedColumn = (int) i - 1; [m setNeedsDisplay: YES]; [self scrollColumnToVisible: i];
            return s == nil;
        }
        if ([self selectedRowInColumn: i] != r || ([_matrices count] == i + 1 && ![[m cellAtRow: r column: 0] isLeaf])) { [m selectCellAtRow: r column: 0]; [self _reloadSelectionInColumn: i]; }
        [self scrollRowToVisible: r inColumn: i];
    }
}

- (id) itemAtRow: (NSInteger) r inColumn: (NSInteger) c { return [[self loadedCellAtRow: r column: c] representedObject]; }
- (id) parentForItemsInColumn: (NSInteger) c { return [self clkItem: c]; }
- (BOOL) isLeafItem: (id) i { return itemBased(_delegate) ? [_delegate browser: self isLeafItem: i] : YES; }
- (id) itemAtIndexPath: (NSIndexPath *) p {
    id it = [self clkItem: 0]; NSUInteger i;
    if (!itemBased(_delegate)) return nil;
    for (i = 0; i < [p length]; i++) it = [_delegate browser: self child: [p indexAtPosition: i] ofItem: it];
    return it;
}
- (NSIndexPath *) indexPathForColumn: (NSInteger) c { NSUInteger x[64]; NSInteger i; for (i = 0; i < c && i < 64; i++) { NSInteger r = [self selectedRowInColumn: i]; if (r < 0) break; x[i] = r; } return [NSIndexPath indexPathWithIndexes: x length: i]; }
- (NSIndexPath *) selectionIndexPath { NSInteger c = [self selectedColumn]; return c < 0 ? nil : [self indexPathForColumn: c + 1]; }
- (void) setSelectionIndexPath: (NSIndexPath *) p {
    NSUInteger i;
    if (![_matrices count]) [self loadColumnZero];
    for (i = 0; i < [p length]; i++) [self selectRow: [p indexAtPosition: i] inColumn: i];
}
- (NSArray *) selectionIndexPaths {
    NSInteger c = [self selectedColumn]; NSMutableArray *a = [NSMutableArray array]; NSIndexSet *s = [self selectedRowIndexesInColumn: c]; NSUInteger i;
    if (c < 0) return a;
    for (i = [s firstIndex]; i != NSNotFound; i = [s indexGreaterThanIndex: i]) [a addObject: [[self indexPathForColumn: c] indexPathByAddingIndex: i]];
    return a;
}
- (void) setSelectionIndexPaths: (NSArray *) a { if ([a count]) [self setSelectionIndexPath: [a objectAtIndex: 0]]; }
- (BOOL) getRow: (NSInteger *) r column: (NSInteger *) c forPoint: (NSPoint) p {
    NSInteger i, col;
    for (i = 0; i < [_scrollViews count]; i++) {
        NSMatrix *m = [self matrixInColumn: _firstVisibleColumn + i];
        if (m && NSPointInRect(p, [[_scrollViews objectAtIndex: i] frame])) { if (c) *c = _firstVisibleColumn + i; return [m getRow: r column: &col forPoint: [m convertPoint: p fromView: self]]; }
    }
    return NO;
}

#pragma mark Bedienung
- (void) doClick: (id) sender {
    NSInteger c = [self columnOfMatrix: sender]; NSEvent *e = [[self window] currentEvent];
    if (c < 0) return;
    if ([_delegate respondsToSelector: @selector(browser:selectionIndexesForProposedSelection:inColumn:)]) {
        NSIndexSet *was = [self selectedRowIndexesInColumn: c], *now = [_delegate browser: self selectionIndexesForProposedSelection: was inColumn: c];
        if (now && ![now isEqual: was] && [now count] == 1 && [now firstIndex] < [sender numberOfRows]) [sender selectCellAtRow: [now firstIndex] column: 0];
    }
    setx(self, @"crow", [self selectedRowInColumn: c]); setx(self, @"ccol", c);
    [self _reloadSelectionInColumn: c];
    if ([[self window] firstResponder] != self) [[self window] makeFirstResponder: self];
    if ([e type] != NSKeyDown || _sendsActionOnArrowKeys) [self sendAction: [self action] to: [self target]];
}
- (void) doDoubleClick: (id) sender { [self sendAction: [self doubleAction] to: [self target]]; }
- (void) clkMove: (NSInteger) by {
    NSInteger c = [self selectedColumn], r, n;
    if (c < 0) { c = 0; r = by > 0 ? -1 : 1; } else r = [self selectedRowInColumn: c];
    n = [[self matrixInColumn: c] numberOfRows]; r += by;
    if (r < 0 || r >= n) return;
    [[self matrixInColumn: c] selectCellAtRow: r column: 0];
    [self doClick: [self matrixInColumn: c]];
    [self scrollRowToVisible: r inColumn: c];
}
- (void) moveUp: (id) s { [self clkMove: -1]; }
- (void) moveDown: (id) s { [self clkMove: 1]; }
- (void) moveLeft: (id) s {
    NSInteger c = [self selectedColumn];
    if (c < 1) return;
    [[self matrixInColumn: c] deselectAllCells];
    [self doClick: [self matrixInColumn: c - 1]];
}
- (void) moveRight: (id) s {
    NSInteger c = [self selectedColumn] + 1;
    if ([[self matrixInColumn: c] numberOfRows] < 1) return;
    [[self matrixInColumn: c] selectCellAtRow: 0 column: 0];
    [self doClick: [self matrixInColumn: c]];
}
- (void) keyDown: (NSEvent *) e {
    NSString *s = [e charactersIgnoringModifiers]; unichar u = [s length] ? [s characterAtIndex: 0] : 0;
    if (u >= 0xF700 && u <= 0xF703) { [self interpretKeyEvents: [NSArray arrayWithObject: e]]; return; }
    if ([self allowsTypeSelect] && [[NSCharacterSet alphanumericCharacterSet] characterIsMember: u] && !([e modifierFlags] & (NSCommandKeyMask | NSControlKeyMask))) {
        // Tippen wählt den nächsten Eintrag mit diesem Anfang (Tasten innerhalb einer Sekunde zählen zusammen)
        NSNumber *t = [extra(self) objectForKey: @"typetime"]; NSString *old = [extra(self) objectForKey: @"typed"];
        NSString *w = t && [e timestamp] - [t doubleValue] < 1 && old ? [old stringByAppendingString: s] : s;
        NSInteger c = [self selectedColumn], i; if (c < 0) c = 0;
        NSMatrix *m = [self matrixInColumn: c];
        [extra(self) setObject: w forKey: @"typed"]; [extra(self) setObject: [NSNumber numberWithDouble: [e timestamp]] forKey: @"typetime"];
        for (i = 0; i < [m numberOfRows]; i++)
            if ([[[m cellAtRow: i column: 0] stringValue] rangeOfString: w options: NSCaseInsensitiveSearch | NSAnchoredSearch].location == 0) { [m selectCellAtRow: i column: 0]; [self doClick: m]; [self scrollRowToVisible: i inColumn: c]; return; }
        // kein Eintrag beginnt so: weiter an den nächsten Responder (am Mac gemessen, Test brk; Logics Kurzbefehle bei offener Library)
    }
    [super keyDown: e];
}

#pragma mark Zeichnen
- (void) drawRect: (NSRect) rect {
    NSRect b = [self bounds]; NSInteger i;
    [_backgroundColor setFill]; NSRectFillUsingOperation(rect, NSCompositeSourceOver);
    if (_isTitled) for (i = _firstVisibleColumn; i <= [self lastVisibleColumn]; i++) [self drawTitleOfColumn: i inRect: NSInsetRect([self titleFrameOfColumn: i], 2, 2)];
    [[NSColor separatorColor] setFill];
    for (i = 1; i < _numberOfVisibleColumns; i++) NSRectFillUsingOperation(NSMakeRect([self titleFrameOfColumn: _firstVisibleColumn + i].origin.x - 1, 0, 1, b.size.height), NSCompositeSourceOver);
    if (_isTitled) NSRectFillUsingOperation(NSMakeRect(0, b.size.height - 20, b.size.width, 1), NSCompositeSourceOver);
    if ([self borderType] != NSNoBorder) NSFrameRectWithWidthUsingOperation(b, 1, NSCompositeSourceOver);
}
@end

@implementation NSBrowserCell (CLKBrowser)
- (void) setImage: (NSImage *) i { [super setImage: i]; }
- (void) setImagePosition: (NSUInteger) p { }
- (void) drawInteriorWithFrame: (NSRect) f inView: (NSView *) v {
    BOOL on = [self isHighlighted] || [self state] != NSOffState; NSImage *im = [self image];
    NSColor *ink = on ? [NSColor alternateSelectedControlTextColor] : [self isEnabled] ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    if (on) { [[NSColor selectedContentBackgroundColor] setFill]; NSRectFill(f); }
    NSRect t = NSInsetRect(f, 6, 0);
    if (im) {
        NSSize s = [im size]; CGFloat k = s.height > f.size.height - 2 ? (f.size.height - 2) / s.height : 1;
        [im drawInRect: NSMakeRect(t.origin.x, f.origin.y + floor((f.size.height - s.height * k) / 2), s.width * k, s.height * k) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1 respectFlipped: YES hints: nil];
        t.origin.x += s.width * k + 4; t.size.width -= s.width * k + 4;
    }
    if (![self isLeaf]) {   // Pfeil "hat Unterspalte"
        CGFloat x = NSMaxX(f) - 9, y = NSMidY(f); NSBezierPath *p = [NSBezierPath bezierPath];
        [p moveToPoint: NSMakePoint(x, y - 4)]; [p lineToPoint: NSMakePoint(x + 4, y)]; [p lineToPoint: NSMakePoint(x, y + 4)];
        [p setLineWidth: 1.5]; [p setLineCapStyle: NSRoundLineCapStyle]; [(on ? ink : [NSColor secondaryLabelColor]) setStroke]; [p stroke];
        t.size.width -= 10;
    }
    NSMutableAttributedString *s = [[[self attributedStringValue] mutableCopy] autorelease];
    if ([s length] && (on || ![s attribute: NSForegroundColorAttributeName atIndex: 0 effectiveRange: NULL])) [s addAttribute: NSForegroundColorAttributeName value: ink range: NSMakeRange(0, [s length])];
    NSSize sz = [s size];
    t.origin.y += floor((f.size.height - sz.height) / 2); t.size.height = sz.height;
    if (t.size.width > 0) [s drawInRect: t];
}
@end
