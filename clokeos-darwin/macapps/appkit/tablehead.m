/* Tabellenkopf: Lage, Text, Sortierpfeil, Klick, Breite ziehen und Spalten umordnen, am Mac gemessen (Tests thc, thb, ths).
 *
 * NSTableHeaderView hat den Ursprung oben. Ein Klick meldet der Reihe nach mouseDownInHeader, Auswahl, neue Sortierung, didClick und die Aktion.
 * drawInteriorWithFrame: setzt den Text an die Oberkante des Rechtecks (Unterklassen verschieben es selbst), drawWithFrame: in die Mitte. */
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <mach-o/dyld.h>

uint32_t dyld_get_program_sdk_version(void);

@interface NSObject (ClkHeadDelegate)
- (void) tableView: (NSTableView *) t sortDescriptorsDidChange: (NSArray *) old;
- (void) tableView: (NSTableView *) t didClickTableColumn: (NSTableColumn *) c;
- (void) tableView: (NSTableView *) t mouseDownInHeaderOfTableColumn: (NSTableColumn *) c;
- (BOOL) tableView: (NSTableView *) t shouldReorderColumn: (NSInteger) c toColumn: (NSInteger) n;
@end
@interface NSTableView (ClkHeadPrivate)
- (void) noteColumnDidResizeWithOldWidth: (CGFloat) w;
- (NSInteger) effectiveStyle;
- (void) noteSelectionDidChange;
- (NSTableColumn *) highlightedTableColumn;
- (NSImage *) indicatorImageInTableColumn: (NSTableColumn *) c;
@end
@interface NSTableHeaderView (ClkHeadPrivate)
- (BOOL) _drawingEndSeparator;
@end
@interface NSColor (ClkHeadColors)
+ (NSColor *) labelColor;
+ (NSColor *) secondaryLabelColor;
+ (NSColor *) separatorColor;
@end
@interface NSCell (ClkHeadText)
- (void) _clipAndDrawInRect: (NSRect) r truncatingTail: (BOOL) t;
@end
@interface NSAttributedString (ClkHeadText)
- (void) _clipAndDrawInRect: (NSRect) r truncatingTail: (BOOL) t;
@end

static char k_high, k_images;
static NSInteger pressed = -1;          /* Spalte unter der gedrückten Maus */
static NSTableHeaderView *pressedIn;
static BOOL endSeparator;              /* gezeichnet wird der Rest hinter der letzten Spalte */
static BOOL fat;                       /* der Kopf der sortierten Spalte ist fett */
static NSInteger draggedCol = -1;
static CGFloat draggedBy;

#pragma mark Zelle

@implementation NSTableHeaderCell (ClkHead)

static NSRect text_rect(NSCell *cell, NSRect r) {
    NSView *v = [cell controlView];
    NSTableView *t = [v isKindOfClass: [NSTableHeaderView class]] ? [(NSTableHeaderView *) v tableView] : nil;
    CGFloat right = 2 + [t intercellSpacing].width / 2, left = t && [t respondsToSelector: @selector(effectiveStyle)] && [t effectiveStyle] != 4 ? 8 : right;
    r.origin.x += left;
    r.size.width -= left + right;
    return r;
}
static NSAttributedString *title(NSCell *cell) {
    NSMutableAttributedString *a = [[[cell attributedStringValue] mutableCopy] autorelease];
    if (fat && [a length]) {
        NSFont *f = [cell font];
        [a addAttribute: NSFontAttributeName value: [NSFont boldSystemFontOfSize: f ? [f pointSize] : 11] range: NSMakeRange(0, [a length])];
    }
    return a;
}
- (id) initTextCell: (NSString *) t {
    self = [super initTextCell: t];
    [self setFont: [NSFont systemFontOfSize: 11]];
    [self setAlignment: NSNaturalTextAlignment];
    [self setLineBreakMode: NSLineBreakByTruncatingTail];
    return self;
}
/* private Fragen, die Unterklassen (Logic Pros MAKitTableHeaderCell) beim eigenen Zeichnen stellen */
- (BOOL) _shouldShowHighlightForSort { return fat; }
- (BOOL) _shouldDrawRightSeparatorInView: (NSView *) v { return ![v respondsToSelector: @selector(_drawingEndSeparator)] || ![(NSTableHeaderView *) v _drawingEndSeparator]; }
- (void) _drawBezelWithFrame: (NSRect) r highlighted: (BOOL) h inView: (NSView *) v { [[v graphicsStyle] drawTableViewHeaderInRect: r highlighted: h]; }
- (void) _drawThemeContents: (NSRect) r highlighted: (BOOL) h inView: (NSView *) v {
    [self _drawBezelWithFrame: r highlighted: h inView: v];
    [self drawInteriorWithFrame: r inView: v];
}
- (NSRect) titleRectForBounds: (NSRect) r { return r; }
- (NSRect) drawingRectForBounds: (NSRect) r { return r; }
- (NSRect) sortIndicatorRectForBounds: (NSRect) r {
    return NSMakeRect(NSMaxX(r) - 17, r.origin.y + round((r.size.height - 9) / 2), 9, 9);
}
- (void) drawSortIndicatorWithFrame: (NSRect) r inView: (NSView *) v ascending: (BOOL) up priority: (NSInteger) p {
    if (p != 0) return;
    r = [self sortIndicatorRectForBounds: r];
    CGFloat x = r.origin.x + 4.5, a = r.origin.y + 3.5, b = a + 3;
    if (![v isFlipped]) up = !up;
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint: NSMakePoint(x, up ? b : a)];
    [path lineToPoint: NSMakePoint(x + 3, up ? a : b)];
    [path lineToPoint: NSMakePoint(x + 6, up ? b : a)];
    [path setLineWidth: 1];
    [path setLineCapStyle: NSRoundLineCapStyle];
    [path setLineJoinStyle: NSRoundLineJoinStyle];
    [[NSColor secondaryLabelColor] setStroke];
    [path stroke];
}
- (void) drawInteriorWithFrame: (NSRect) frame inView: (NSView *) v {
    if (v) _controlView = v;
    NSRect r = text_rect(self, frame);
    if (r.size.width < 1) return;
    NSAttributedString *a = title(self);
    CGFloat h = ceil([a size].height);
    if (![v isFlipped]) r.origin.y = NSMaxY(r) - h;
    r.size.height = h;
    [a _clipAndDrawInRect: r truncatingTail: YES];
}
- (void) drawWithFrame: (NSRect) frame inView: (NSView *) v {
    _controlView = v;
    [[v graphicsStyle] drawTableViewHeaderInRect: frame highlighted: [self isHighlighted]];
    NSRect r = frame;
    CGFloat h = [title(self) size].height, d = floor((frame.size.height - h) / 2);
    if (d > 0) r = NSInsetRect(r, 0, d);
    [self drawInteriorWithFrame: r inView: v];
}
@end

#pragma mark Spalte und Tabelle

/* Neue Tabellen im Programm: ab SDK 11 Zeilen 24, Kopf 28, Spaltenabstand 17; davor wie bisher */
void ClkTableDefaults(CGFloat *row, NSSize *spacing) {
    static int modern = -1;
    if (modern < 0) modern = dyld_get_program_sdk_version() >= 0x000b0000;
    if (modern) { *row = 24; *spacing = NSMakeSize(17, 0); }
}
CGFloat ClkTableHeadHeight(CGFloat old) { return dyld_get_program_sdk_version() >= 0x000b0000 ? 28 : old; }

@interface NSTableView (ClkColumns)
- (NSInteger) _clkFirstColumn;
@end
void ClkTableNeedsLayout(NSTableView *t);
static char k_hidden;
@implementation NSTableColumn (ClkHead)
/* so breit wie der Titel in der Kopfzeile, in den Grenzen der Spalte */
- (void) sizeToFit {
    CGFloat w = ceil([[self headerCell] cellSize].width);
    if (w <= 0 || w >= 10000) return;
    w = MAX(w, [self minWidth]);
    if ([self maxWidth] > 0) w = MIN(w, [self maxWidth]);
    [self setWidth: w];
}
/* versteckte Spalte: Breite bleibt gemerkt, Platz und Zeichnen entfallen, die übrigen teilen sich die Breite neu (Test thi) */
- (BOOL) isHidden { return objc_getAssociatedObject(self, &k_hidden) != nil; }
- (void) setHidden: (BOOL) v {
    if (v == [self isHidden]) return;
    objc_setAssociatedObject(self, &k_hidden, v ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSTableView *t = [self tableView];
    if (!t) return;
    if ([t columnAutoresizingStyle] != 0) [t sizeToFit]; else [t tile];
    if ([t respondsToSelector: @selector(setNeedsLayout:)]) [t setNeedsLayout: YES];
    [t setNeedsDisplay: YES];
    [[t headerView] setNeedsDisplay: YES];
}
- (NSString *) title { return [[self headerCell] stringValue]; }
- (void) setTitle: (NSString *) t {
    [[self headerCell] setStringValue: t ?: @""];
    [[[self tableView] headerView] setNeedsDisplay: YES];
}
/* Klick: die erste Sortierung kehrt sich um, eine frühere kommt unverändert nach vorn, sonst gilt der Prototyp */
- (void) _sort {
    NSSortDescriptor *d = [self sortDescriptorPrototype];
    if (d == nil) return;
    NSMutableArray *a = [[[[self tableView] sortDescriptors] mutableCopy] autorelease];
    for (NSUInteger i = 0; i < [a count]; i++) {
        NSSortDescriptor *o = [a objectAtIndex: i];
        if (![[o key] isEqual: [d key]]) continue;
        d = i == 0 ? [o reversedSortDescriptor] : [[o retain] autorelease];
        [a removeObjectAtIndex: i];
        break;
    }
    [a insertObject: d atIndex: 0];
    [[self tableView] setSortDescriptors: a];
}
@end

@implementation NSTableView (ClkHead)
- (NSTableColumn *) highlightedTableColumn { return objc_getAssociatedObject(self, &k_high); }
- (void) setHighlightedTableColumn: (NSTableColumn *) c {
    objc_setAssociatedObject(self, &k_high, c, OBJC_ASSOCIATION_RETAIN);
    [[self headerView] setNeedsDisplay: YES];
}
static NSMapTable *images(NSTableView *t, BOOL make) {
    NSMapTable *m = objc_getAssociatedObject(t, &k_images);
    if (!m && make) objc_setAssociatedObject(t, &k_images, m = [NSMapTable mapTableWithKeyOptions: NSMapTableObjectPointerPersonality valueOptions: 0], OBJC_ASSOCIATION_RETAIN);
    return m;
}
- (NSImage *) indicatorImageInTableColumn: (NSTableColumn *) c { return c ? [images(self, NO) objectForKey: c] : nil; }
- (void) setIndicatorImage: (NSImage *) i inTableColumn: (NSTableColumn *) c {
    if (c == nil) return;
    if (i) [images(self, YES) setObject: i forKey: c]; else [images(self, NO) removeObjectForKey: c];
    [[self headerView] setNeedsDisplay: YES];
}
- (void) setSortDescriptors: (NSArray *) a {
    if (a == nil) a = [NSArray array];
    NSArray *old = [[[self sortDescriptors] retain] autorelease];
    if ([old isEqual: a]) return;
    [_sortDescriptors release];
    _sortDescriptors = [a copy];
    [[self headerView] setNeedsDisplay: YES];
    if ([_dataSource respondsToSelector: @selector(tableView:sortDescriptorsDidChange:)]) [(id) _dataSource tableView: self sortDescriptorsDidChange: old];
}
/* Spalten wählen hebt die Zeilenauswahl auf; gefragt wird der Delegate hier nicht, gemeldet nur eine Änderung */
- (void) selectColumnIndexes: (NSIndexSet *) set byExtendingSelection: (BOOL) extend {
    NSIndexSet *was = [self selectedColumnIndexes];
    NSUInteger n = [_tableColumns count];
    if ([_selectedRowIndexes count]) [self selectRowIndexes: [NSIndexSet indexSet] byExtendingSelection: NO];
    if (!extend) [_selectedColumns removeAllObjects];
    for (NSUInteger i = [set firstIndex]; i != NSNotFound && i < n; i = [set indexGreaterThanIndex: i]) {
        id c = [_tableColumns objectAtIndex: i];
        if ([_selectedColumns indexOfObjectIdenticalTo: c] == NSNotFound) [_selectedColumns addObject: c];
    }
    if ([was isEqual: [self selectedColumnIndexes]]) return;
    [self noteSelectionDidChange];
    [self setNeedsDisplay: YES];
    [[self headerView] setNeedsDisplay: YES];
}
- (void) moveColumn: (NSInteger) from toColumn: (NSInteger) to {
    NSInteger n = [_tableColumns count];
    if (from < 0 || from >= n || to < 0 || to >= n || from == to) return;
    NSTableColumn *c = [[[_tableColumns objectAtIndex: from] retain] autorelease];
    [_tableColumns removeObjectAtIndex: from];
    [_tableColumns insertObject: c atIndex: to];
    [self reloadData];
    [[self headerView] setNeedsDisplay: YES];
    [[NSNotificationCenter defaultCenter] postNotificationName: NSTableViewColumnDidMoveNotification object: self
        userInfo: [NSDictionary dictionaryWithObjectsAndKeys: [NSNumber numberWithInteger: from], @"NSOldColumn", [NSNumber numberWithInteger: to], @"NSNewColumn", nil]];
}
- (void) _clkColumn: (NSTableColumn *) c resizedFrom: (CGFloat) old {
    ClkTableNeedsLayout(self);
    [[NSNotificationCenter defaultCenter] postNotificationName: [self isKindOfClass: [NSOutlineView class]] ? NSOutlineViewColumnDidResizeNotification : NSTableViewColumnDidResizeNotification
        object: self userInfo: [NSDictionary dictionaryWithObjectsAndKeys: c, @"NSTableColumn", [NSNumber numberWithDouble: old], @"NSOldWidth", nil]];
}
- (void) _clkHeaderClick: (NSInteger) col event: (NSEvent *) e {
    NSTableColumn *c = [_tableColumns objectAtIndex: col];
    BOOL toggle = ([e modifierFlags] & NSCommandKeyMask) != 0, extend = ([e modifierFlags] & NSShiftKeyMask) != 0;
    if ([self allowsColumnSelection] && (![_delegate respondsToSelector: @selector(tableView:shouldSelectTableColumn:)] || [_delegate tableView: self shouldSelectTableColumn: c])) {
        if (toggle && [self isColumnSelected: col]) [self deselectColumn: col];
        else if (extend && [self allowsMultipleSelection] && [self selectedColumn] >= 0) {
            NSInteger a = [self selectedColumn], b = col;
            if (a > b) { b = a; a = col; }
            [self selectColumnIndexes: [NSIndexSet indexSetWithIndexesInRange: NSMakeRange(a, b - a + 1)] byExtendingSelection: YES];
        } else if (![self isColumnSelected: col] || [[self selectedColumnIndexes] count] > 1)
            [self selectColumnIndexes: [NSIndexSet indexSetWithIndex: col] byExtendingSelection: toggle && [self allowsMultipleSelection]];
    }
    if (!toggle && !extend) [c _sort];
    if ([_delegate respondsToSelector: @selector(tableView:didClickTableColumn:)]) [(id) _delegate tableView: self didClickTableColumn: c];
    _clickedColumn = col;
    _clickedRow = -1;
    SEL a = [e clickCount] == 2 && [self doubleAction] ? [self doubleAction] : [self action];
    if (a) [self sendAction: a to: [self target]];
    _clickedColumn = -1;
}
@end

#pragma mark Kopf

@implementation NSTableHeaderView (ClkHead)
- (BOOL) isFlipped { return YES; }
- (NSInteger) draggedColumn { return pressedIn == self ? draggedCol : -1; }
- (CGFloat) draggedDistance { return pressedIn == self && draggedCol >= 0 ? draggedBy : 0; }
- (NSInteger) columnAtPoint: (NSPoint) p {
    NSInteger n = [[_tableView tableColumns] count];
    for (NSInteger i = 0; i < n; i++) if (NSMouseInRect(p, [self headerRectOfColumn: i], [self isFlipped])) return i;
    return -1;
}
- (BOOL) _drawingEndSeparator { return endSeparator; }
/* Rand links und Rest rechts: eigene Zellenklassen zeichnen ihn wie bei Apple selbst (leere Kopie der letzten Kopfzelle), sonst Grund und untere Linie */
- (void) _drawHeaderFillerInRect: (NSRect) r {
    NSTableHeaderCell *c = [[[_tableView tableColumns] lastObject] headerCell];
    if (c && [c class] != [NSTableHeaderCell class]) {
        c = [[c copy] autorelease];
        [c setStringValue: @""];
        [c setHighlighted: NO];
        endSeparator = YES;
        [c drawWithFrame: r inView: self];
        endSeparator = NO;
        return;
    }
    [[NSColor controlBackgroundColor] setFill];
    NSRectFill(r);
    [[NSColor separatorColor] setFill];
    NSRectFillUsingOperation(NSMakeRect(r.origin.x, NSMaxY(r) - 1, r.size.width, 1), NSCompositeSourceOver);
}
- (void) drawRect: (NSRect) dirty {
    NSArray *cols = [_tableView tableColumns];
    NSInteger n = [cols count], i, end = 0;
    NSSortDescriptor *first = [[_tableView sortDescriptors] count] ? [[_tableView sortDescriptors] objectAtIndex: 0] : nil;
    for (i = 0; i < n; i++) {
        NSRect r = [self headerRectOfColumn: i];
        end = MAX(end, NSMaxX(r));
        if (!NSIntersectsRect(r, dirty)) continue;
        NSTableColumn *c = [cols objectAtIndex: i];
        NSTableHeaderCell *cell = [c headerCell];
        BOOL sorted = first && [[c sortDescriptorPrototype] key] && [[[c sortDescriptorPrototype] key] isEqual: [first key]];
        NSImage *image = [_tableView indicatorImageInTableColumn: c];
        [cell setHighlighted: [_tableView isColumnSelected: i] || (pressedIn == self && pressed == i)];
        [cell setControlView: self];
        fat = sorted || [_tableView highlightedTableColumn] == c;
        [cell drawWithFrame: r inView: self];
        fat = NO;
        if (image && [[image name] hasSuffix: @"cendingSortIndicator"]) {
            sorted = NO;
            [cell drawSortIndicatorWithFrame: r inView: self ascending: [[image name] isEqualToString: @"NSAscendingSortIndicator"] priority: 0];
        } else if (image) {
            NSSize s = [image size];
            [image drawInRect: NSMakeRect(NSMaxX(r) - s.width - 6, r.origin.y + floor((r.size.height - s.height) / 2), s.width, s.height) fromRect: NSZeroRect
                    operation: NSCompositeSourceOver fraction: 1 respectFlipped: YES hints: nil];
        }
        if (sorted) [cell drawSortIndicatorWithFrame: r inView: self ascending: [first ascending] priority: 0];
    }
    NSRect b = [self bounds];
    NSInteger x0 = n ? NSMinX([self headerRectOfColumn: [_tableView _clkFirstColumn]]) : 0;
    if (x0 > b.origin.x) [self _drawHeaderFillerInRect: NSMakeRect(b.origin.x, b.origin.y, x0 - b.origin.x, b.size.height)];
    if (end < NSMaxX(b)) [self _drawHeaderFillerInRect: NSMakeRect(end, b.origin.y, NSMaxX(b) - end, b.size.height)];
}
- (void) resizeColumn: (NSInteger) col from: (NSPoint) p {
    NSTableColumn *c = [[_tableView tableColumns] objectAtIndex: col];
    CGFloat old = [c width], start = old - p.x;
    NSEvent *e;
    if (![c isResizable]) return;
    _resizedColumn = col;
    do {
        e = [[self window] nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask];
        CGFloat w = MAX([c minWidth], MIN([c maxWidth], start + [self convertPoint: [e locationInWindow] fromView: nil].x));
        if (w != [c width]) {
            [c setWidth: w];
            [_tableView tile];
            [_tableView setNeedsDisplay: YES];
            [self setNeedsDisplay: YES];
        }
    } while ([e type] != NSLeftMouseUp);
    _resizedColumn = -1;
    [[self window] invalidateCursorRectsForView: self];
}
- (void) mouseDown: (NSEvent *) e {
    NSPoint p = [self convertPoint: [e locationInWindow] fromView: nil];
    NSInteger n = [[_tableView tableColumns] count], col = [self columnAtPoint: p];
    id d = [_tableView delegate];
    if (n < 1) return;
    if ([_tableView editedColumn] != -1 || [_tableView editedRow] != -1) [[self window] endEditingFor: nil];
    if (col >= 0 && [d respondsToSelector: @selector(tableView:mouseDownInHeaderOfTableColumn:)]) [d tableView: _tableView mouseDownInHeaderOfTableColumn: [[_tableView tableColumns] objectAtIndex: col]];
    if ([_tableView allowsColumnResizing])
        for (NSInteger i = n - 1; i >= 0; i--) {
            CGFloat x = NSMaxX([self headerRectOfColumn: i]);
            if (p.x >= x - 3 && p.x <= x + 3 && [[[_tableView tableColumns] objectAtIndex: i] isResizable]) { [self resizeColumn: i from: p]; return; }
        }
    if (col < 0) {
        [[self window] nextEventMatchingMask: NSLeftMouseUpMask];
        return;
    }
    [[self retain] autorelease];
    pressedIn = self;
    pressed = col;
    [self setNeedsDisplay: YES];
    NSEvent *q;
    BOOL moved = NO;
    NSInteger from = col;
    do {
        q = [[self window] nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask];
        NSPoint now = [self convertPoint: [q locationInWindow] fromView: nil];
        if ([q type] == NSLeftMouseDragged && [_tableView allowsColumnReordering] && (moved || fabs(now.x - p.x) > 4)) {
            moved = YES;
            draggedCol = col;
            draggedBy = now.x - p.x;
            NSInteger to = [self columnAtPoint: now];
            if (to >= 0 && to != col) {   /* erst tauschen, wenn die Maus die Mitte der Nachbarspalte erreicht */
                CGFloat mid = NSMidX([self headerRectOfColumn: to]);
                if (((to > col && now.x >= mid) || (to < col && now.x <= mid))
                    && (![d respondsToSelector: @selector(tableView:shouldReorderColumn:toColumn:)] || [d tableView: _tableView shouldReorderColumn: from toColumn: to])) {
                    [_tableView moveColumn: col toColumn: to];
                    pressed = draggedCol = col = to;
                }
            }
        } else if (!moved) pressed = [self columnAtPoint: now] == col ? col : -1;
        [self setNeedsDisplay: YES];
    } while ([q type] != NSLeftMouseUp);
    BOOL inside = pressed == col;
    pressed = draggedCol = -1;
    pressedIn = nil;
    [self setNeedsDisplay: YES];
    if (!moved && inside) [_tableView _clkHeaderClick: col event: e];
}
- (void) resetCursorRects {
    NSArray *cols = [_tableView tableColumns];
    if (![_tableView allowsColumnResizing]) return;
    for (NSUInteger i = 0; i < [cols count]; i++) {
        NSRect r = [self headerRectOfColumn: i];
        if ([[cols objectAtIndex: i] isResizable]) [self addCursorRect: NSMakeRect(NSMaxX(r) - 3, r.origin.y, 6, r.size.height) cursor: [NSCursor resizeLeftRightCursor]];
    }
}
@end
