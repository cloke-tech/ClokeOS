# ClokeOS: ein Klick auf einen Eintrag mit Untermenü, auf eine Trennlinie oder einen grauen Eintrag schließt das Menü nicht (wie am Mac)
s/^                    if \(item == nil \|\| \(\[viewStack count\] <= 2\) \|\|$/                    if (activeView == nil || ([[viewStack objectAtIndex: 0] isKindOfClass: [NSMainMenuView class]] \&\& [viewStack count] <= 2) ||/
s/^                        \[item isEnabled\]\) \{$/                        (item != nil \&\& [item isEnabled] \&\& ![item hasSubmenu] \&\& ![item isSeparatorItem])) {/
s/^                        \[viewStack count\] == 1 && \[item isEnabled\]\) \{$/                        [viewStack count] == 1 \&\& [item isEnabled] \&\& ![item hasSubmenu]) {/
# Tasten zuerst an ein Suchfeld im Menü (menus.m)
s/^        if \(\[event type\] == NSKeyDown && \[\[event characters\] length\] > 0\) \{$/        if ([event type] == NSKeyDown \&\& [[[viewStack lastObject] window] respondsToSelector: @selector(_clkTakesKey:)] \&\&\
            [(id) [[viewStack lastObject] window] _clkTakesKey: event]) {\
            keyboardNavigationAction = kNSMenuKeyboardNavigationLetter;\
        } else if ([event type] == NSKeyDown \&\& [[event characters] length] > 0) {/
s/^@implementation NSMenuView$/@interface NSWindow (ClkMenus)\
- (BOOL) _clkTakesKey: (NSEvent *) e;\
@end\
&/
# Pfeil nach rechts wählt im Untermenü gleich den ersten wählbaren Eintrag
/^            case kNSMenuKeyboardNavigationRight: \{$/,/^            \} break;$/ s/^                    \[viewStack addObject: branch\];$/&\
                    for (NSUInteger k = 0; k < [[branch visibleItemArray] count]; k++) {\
                        NSMenuItem *one = [[branch visibleItemArray] objectAtIndex: k];\
                        if ([one isSeparatorItem] || !([one isEnabled] || [one hasSubmenu])) continue;\
                        [branch setSelectedItemIndex: k];\
                        break;\
                    }/
# Eingabetaste nimmt den gewählten Eintrag, nicht den, über dem die Maus zuletzt stand; Abbrechen nimmt keinen
s/^                MENUDEBUG\(@"Selecting current item and exit"\);$/&\
                item = [[viewStack lastObject] itemAtSelectedIndex];/
s/^    return \(\[item isEnabled\]\) \? item : \(NSMenuItem \*\) nil;$/    return !cancelled \&\& [item isEnabled] \&\& ![item hasSubmenu] ? item : (NSMenuItem *) nil;/
