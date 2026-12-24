/* NSPopUpButtonCell: was der Knopf zeigt und was gewählt ist, am Mac abgenommen (compat-Test ppm).
 *
 * Bei Apple zeigt der Knopf den Titel seines menuItem. Das ist im Aufklappmenü der gewählte Eintrag, im Ausklappmenü (pullsDown) der erste, und
 * mit setMenuItem: auch ein Eintrag, der gar nicht im Menü steht (Logic Pros Blatt für neue Spuren zeigt so Namen aus Untermenüs).
 * Ohne Einträge gibt es keinen Titel: setTitle: bleibt dann ohne Wirkung. Diese Kategorie ersetzt die Fassungen aus Cocotron, das einen eigenen
 * Titel führte und beim Einfügen oder Entfernen den Index der Auswahl nicht nachzog. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

@interface NSPopUpButtonCell (ClkPopUpPriv)
- (void) _addItemWithTitle: (NSString *) title;
- (void) _clkSynchronize;
- (BOOL) altersStateOfSelectedItem;
@end

static char k_shown;   /* fremder Eintrag aus setMenuItem:, NSNull: ausdrücklich keiner; sonst folgt die Anzeige der Auswahl */
static void show(id c, id item) { objc_setAssociatedObject(c, &k_shown, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

@implementation NSPopUpButtonCell (ClkPopUp)
- (NSMenuItem *) menuItem {
    id own = objc_getAssociatedObject(self, &k_shown);
    if (own) return own == [NSNull null] ? nil : own;
    NSInteger n = [_menu numberOfItems], i = _selectedIndex < 0 || _pullsDown ? 0 : _selectedIndex;
    return i < n ? [_menu itemAtIndex: i] : nil;
}
- (void) setMenuItem: (NSMenuItem *) item {
    show(self, nil);
    if (item != [self menuItem]) show(self, item ?: (id) [NSNull null]);
    [(NSControl *) [self controlView] updateCell: self];
}
- (NSString *) title { return [[self menuItem] title] ?: @""; }
- (NSImage *) image { return [[self menuItem] image]; }
- (NSAttributedString *) attributedTitle {
    [super setTitle: [self title]];   /* der Knopf formt Schrift und Farbe */
    return [super attributedTitle];
}
/* Ohne Menü (setMenu: nil) bleibt der zuletzt gezeigte Eintrag stehen; ein leeres Menü zeigt nichts */
- (void) setMenu: (NSMenu *) menu {
    NSMenuItem *last = menu ? nil : [[[self menuItem] retain] autorelease];
    [menu retain];
    [_menu release];
    _menu = menu;
    _selectedIndex = [_menu numberOfItems] > 0 ? 0 : -1;
    if (!menu) [self setMenuItem: last];
    else [self _clkSynchronize];
}
- (void) synchronizeTitleAndSelectedItem {
    if (!_menu) return;
    show(self, nil);
    if (!_pullsDown && _selectedIndex < 0 && [_menu numberOfItems] > 0) _selectedIndex = 0;
    [super setTitle: [self title]];
    [(NSControl *) [self controlView] updateCell: self];
}
- (void) selectItem: (NSMenuItem *) item {
    NSArray *all = [_menu itemArray];
    NSUInteger at = item ? [all indexOfObjectIdenticalTo: item] : NSNotFound;
    NSInteger now = at == NSNotFound ? -1 : (NSInteger) at;
    if ([self altersStateOfSelectedItem]) {
        if (_selectedIndex >= 0 && _selectedIndex < (NSInteger) [all count] && _selectedIndex != now) [[all objectAtIndex: _selectedIndex] setState: NSOffState];
        if (now >= 0) [item setState: NSOnState];
    }
    if (now != _selectedIndex) {
        [self willChangeValueForKey: @"selectedItem"];
        _selectedIndex = now;
        [self didChangeValueForKey: @"selectedItem"];
    }
    if (now >= 0 || _pullsDown) [self _clkSynchronize];
    else [self setMenuItem: nil];
}
- (void) setTitle: (NSString *) title {
    if (!title || [_menu numberOfItems] == 0) return;
    show(self, nil);
    if (_pullsDown) {
        [[_menu itemAtIndex: 0] setTitle: title];
        [self _clkSynchronize];
        return;
    }
    if (![_menu itemWithTitle: title]) [self _addItemWithTitle: title];
    [self selectItem: [_menu itemWithTitle: title]];
}
- (void) removeItemAtIndex: (NSInteger) index {
    [_menu removeItemAtIndex: index];
    if (index == _selectedIndex) _selectedIndex = -1;
    else if (index < _selectedIndex) _selectedIndex--;
    [self _clkSynchronize];
}
- (void) insertItemWithTitle: (NSString *) title atIndex: (NSInteger) index {
    [_menu insertItemWithTitle: title action: @selector(_popUpItemAction:) keyEquivalent: @"" atIndex: index];
    [[_menu itemAtIndex: index] setTarget: self];
    if (_selectedIndex >= index) _selectedIndex++;
    [self _clkSynchronize];
}
@end

@implementation NSPopUpButton (ClkPopUp)
- (void) setTitle: (NSString *) title { [_cell setTitle: title]; }
@end
