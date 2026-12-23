# ClokeOS: Kopfzellen liegen über den Spalten der Tabelle (rectOfColumn: kennt die Einzüge, siehe NSTableView.m.sed)
/^- \(NSRect\) headerRectOfColumn: \(NSInteger\) column \{$/,/^\}$/c\
- (NSRect) headerRectOfColumn: (NSInteger) column {\
    NSRect r = [_tableView rectOfColumn: column];\
    return NSMakeRect(r.origin.x, _bounds.origin.y, r.size.width, _bounds.size.height);\
}
/^- \(void\) drawRect: \(NSRect\) rect \{$/,/^\}$/{
s/^        columnRect\.size\.width = \[column width\] \+ spacing\.width;$/        columnRect = [self headerRectOfColumn: i];/
/^        columnRect\.origin\.x \+= \[column width\] \+ spacing\.width;$/d
/^    NSSize spacing = \[_tableView intercellSpacing\];$/d
}
/^                    newWidth = newPoint\.x;$/,/^                    \}$/c\
                    newWidth = [resizingColumn width] + newPoint.x - NSMaxX([self headerRectOfColumn: _resizedColumn]);
