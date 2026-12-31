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
# ClokeOS: Kurzbefehle wie am Mac gemessen (Test mhk): zuerst entscheidet der Delegierte mit menuHasKeyEquivalent:forEvent:target:action: (Logic Pro
# liefert so eine Scheinaktion und führt den Befehl selbst aus; ohne die Abfrage lief er doppelt, Musical Typing ging auf und sofort wieder zu),
# menuNeedsUpdate: kommt dabei nicht, und ein gesperrter Treffer verbraucht die Taste
/^- \(BOOL\) performKeyEquivalent: \(NSEvent \*\) event \{$/,/^\}$/{
s/^    unsigned modifiers = \[event modifierFlags\];$/&\
\
    if ([_delegate respondsToSelector: @selector(menuHasKeyEquivalent:forEvent:target:action:)]) {\
        id target = nil;\
        SEL action = @selector(performClick:);\
        if ([(id) _delegate menuHasKeyEquivalent: self forEvent: event target: \&target action: \&action]) {\
            if (action != NULL)\
                [NSApp sendAction: action to: target from: self];\
            return YES;\
        }\
    }/
s/^    if \(_autoenablesItems\)$/    for (i = 0; _autoenablesItems \&\& i < count; i++) {/
s/^        \[self update\];$/        NSMenuItem *item = [_itemArray objectAtIndex: i];\
        if ([item submenu] != nil || [item _binderForBinding: @"enabled" create: NO])\
            continue;\
        [item setEnabled: itemIsEnabled(item)];\
    }/
s/^                if \(itemIsEnabled\(item\)\)$/                if ([item isEnabled])/
s/^                    return \[NSApp sendAction: \[item action\]$/                    [NSApp sendAction: [item action]/
s/^( *)from: item\];$/\1from: item];\
                return YES;/
}
# ClokeOS: Mitteilungen und Delegate-Aufrufe rund um ein offenes Kontextmenü wie bei Apple
/^\+ \(void\) popUpContextMenu: \(NSMenu \*\) menu$/,/^\}$/{
s/^    \[menu update\];$/    id clkDel = [menu delegate];\
    [[NSNotificationCenter defaultCenter] postNotificationName: NSMenuDidBeginTrackingNotification object: menu];\
&\
    if ([[menu itemArray] count] > 0 \&\& [clkDel respondsToSelector: @selector(menuWillOpen:)])\
        [clkDel menuWillOpen: menu];/
s/^        \[menuWindow close\];$/&\
        if ([clkDel respondsToSelector: @selector(menuDidClose:)])\
            [clkDel menuDidClose: menu];\
        [[NSNotificationCenter defaultCenter] postNotificationName: NSMenuDidEndTrackingNotification object: menu];/
s/^    if \(\[\[menu itemArray\] count\] > 0\) \{$/    if ([[menu itemArray] count] == 0)\
        [[NSNotificationCenter defaultCenter] postNotificationName: NSMenuDidEndTrackingNotification object: menu];\
    else {/
}
