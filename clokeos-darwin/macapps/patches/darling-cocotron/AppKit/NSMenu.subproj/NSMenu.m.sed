# ClokeOS: itemArray liefert wie bei Apple eine Kopie; Logic Pro ändert das Menü, während es die Einträge durchläuft
# ("Illegal mutation while fast enumerating" beim Aufbau des Hauptfensters).
/^- \(NSArray \*\) itemArray \{$/,/^\}$/s/^    return _itemArray;$/    return [[_itemArray copy] autorelease];/
# ClokeOS: Einträge mit Untermenü sind wie bei Apple immer wählbar (dort haben sie die Aktion submenuAction:); ohne das bleiben
# Logics "Bounce", "Export", "Import" usw. grau.
/^BOOL itemIsEnabled\(NSMenuItem \*item\) \{$/,/^\}$/s/^    BOOL enabled = NO;$/    BOOL enabled = NO;\
\
    if ([item submenu] != nil)\
        return YES;/
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSMenu)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
