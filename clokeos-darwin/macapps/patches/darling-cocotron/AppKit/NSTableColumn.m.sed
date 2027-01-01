# ClokeOS: die Zelle einer Zeile kommt wie bei Apple zuerst vom Delegaten der Tabelle (tableView:dataCellForTableColumn:row:, bei einer
# NSOutlineView outlineView:dataCellForTableColumn:item:); nil heißt die Zelle der Spalte. Cocotron fragte nie, Logic Pros Inspektor zeigte so
# statt seiner Regler, Menüs und Ankreuzfelder nur Text ("Mute: 0", "<NSImage …>"). Gilt für alle Stellen (Zeichnen, Bearbeiten, Klicks).
# Ruft der Delegat selbst dataCellForRow: (für die Vorgabe), bekommt er ohne erneute Frage die Spaltenzelle.
/^- \(NSCell \*\) dataCellForRow: \(NSInteger\) row \{$/,/^\}$/c\
- (NSCell *) dataCellForRow: (NSInteger) row {\
    static BOOL asking;\
    id d = [_tableView delegate];\
    NSCell *cell = nil;\
    if (!asking && d != nil && row >= 0) {\
        asking = YES;\
        @try {\
            if ([_tableView isKindOfClass: [NSOutlineView class]] &&\
                [d respondsToSelector: @selector(outlineView:dataCellForTableColumn:item:)])\
                cell = [d outlineView: (NSOutlineView *) _tableView dataCellForTableColumn: self\
                                 item: [(NSOutlineView *) _tableView itemAtRow: row]];\
            else if ([d respondsToSelector: @selector(tableView:dataCellForTableColumn:row:)])\
                cell = [d tableView: _tableView dataCellForTableColumn: self row: row];\
        } @finally {\
            asking = NO;\
        }\
    }\
    return cell != nil ? cell : [self dataCell];\
}
# ClokeOS: versteckte Spalten im Nib, und Spalten lassen sich archivieren (Test thi)
# Beide Methoden stehen in macapps/appkit/tablehead.m; ohne Deklaration gälte die Antwort als Zeiger, und x86_64 übersetzt das gar nicht
/^#import <AppKit\/NSRaise\.h>$/a\
@interface NSTableColumn (ClkHiddenColumns)\
- (BOOL) isHidden;\
- (void) setHidden: (BOOL) flag;\
@end
s/^        _isEditable = \[keyed decodeBoolForKey: @"NSIsEditable"\];$/&\
        if ([keyed containsValueForKey: @"NSHidden"])\
            [self setHidden: [keyed decodeBoolForKey: @"NSHidden"]];/
/^- \(void\) encodeWithCoder: \(NSCoder \*\) coder \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$/    [coder encodeObject: _identifier forKey: @"NSIdentifier"];\
    [coder encodeObject: _headerCell forKey: @"NSHeaderCell"];\
    [coder encodeObject: _dataCell forKey: @"NSDataCell"];\
    [coder encodeFloat: _width forKey: @"NSWidth"];\
    [coder encodeFloat: _minWidth forKey: @"NSMinWidth"];\
    [coder encodeFloat: _maxWidth forKey: @"NSMaxWidth"];\
    [coder encodeBool: _isResizable forKey: @"NSIsResizeable"];\
    [coder encodeBool: _isEditable forKey: @"NSIsEditable"];\
    [coder encodeBool: [self isHidden] forKey: @"NSHidden"];/
# ClokeOS: jede Breitenänderung wird gemeldet, auch die durch das Anpassen der Tabelle (Test thi)
/^- \(void\) setWidth: \(CGFloat\) width \{$/,/^\}$/s/^    _width = width;$/    CGFloat old = _width;\
    _width = width;\
    if (old != width)\
        [(id) _tableView _clkColumn: self resizedFrom: old];/
# ClokeOS: Darlings Header kennt isHidden nicht; ohne Deklaration gilt id, und auf x86_64 (BOOL = signed char) bricht der Bau ab
s/^@implementation NSTableColumn$/@interface NSTableColumn (ClkHidden)\
- (BOOL) isHidden;\
@end\
\
&/
