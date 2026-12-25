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
# Tastenkürzel wie macOS (Test mke): alle vier Umschalttasten zählen, ein Großbuchstabe heißt Umschalttaste, ein leeres Kürzel passt auf nichts
# (⌘⌥N öffnete in Logic Pro zusätzlich die Einstellungen, weil die bloße Wahltaste mit leerem Zeichen auf den ersten Punkt ohne Kürzel passte)
/^- \(BOOL\) performKeyEquivalent: \(NSEvent \*\) event \{$/{
i\
BOOL ClkKeyMatches(NSString *key, NSUInteger want, NSString *chars, NSUInteger flags) {\
    if ([key length] == 0 || [chars length] == 0)\
        return NO;\
    NSUInteger three = NSCommandKeyMask | NSAlternateKeyMask | NSControlKeyMask;\
    if ((want \& three) != (flags \& three))\
        return NO;\
    NSString *low = [key lowercaseString];\
    BOOL letter = ![low isEqualToString: [key uppercaseString]], shift = (flags \& NSShiftKeyMask) != 0;\
    if (letter)\
        return [low isEqualToString: [chars lowercaseString]] \&\& shift == ((want \& NSShiftKeyMask) != 0 || ![key isEqualToString: low]);\
    return [key isEqualToString: chars] \&\& (shift || !(want \& NSShiftKeyMask));\
}\

}
/^- \(BOOL\) performKeyEquivalent: \(NSEvent \*\) event \{$/,/^\}$/{
s/^        if \(\(modifiers & \(NSCommandKeyMask \| NSAlternateKeyMask\)\) ==$/        if (ClkKeyMatches(key, [item keyEquivalentModifierMask], characters, modifiers)) {/
/^            itemModifiers\) \{$/d
s/^            if \(\[key isEqualToString: characters\]\) \{$/            {/
}
