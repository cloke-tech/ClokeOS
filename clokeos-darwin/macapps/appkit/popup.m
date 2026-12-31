/* NSPopUpButtonCell: was der Knopf zeigt und was gewählt ist, am Mac abgenommen (compat-Test ppm).
 *
 * Bei Apple zeigt der Knopf den Titel seines menuItem. Das ist im Aufklappmenü der gewählte Eintrag, im Ausklappmenü (pullsDown) der erste, und
 * mit setMenuItem: auch ein Eintrag, der gar nicht im Menü steht (Logic Pros Blatt für neue Spuren zeigt so Namen aus Untermenüs).
 * Ohne Einträge gibt es keinen Titel: setTitle: bleibt dann ohne Wirkung. Diese Kategorie ersetzt die Fassungen aus Cocotron, das einen eigenen
 * Titel führte und beim Einfügen oder Entfernen den Index der Auswahl nicht nachzog. */
#import <AppKit/AppKit.h>
#import <AppKit/NSMenuWindow.h>
#import <AppKit/NSMenuView.h>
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
    if (title && !_menu) {   /* ganz ohne Menü gilt der Titel für sich; ein leeres Menü lässt keinen zu */
        [self setMenuItem: [[[NSMenuItem alloc] initWithTitle: title action: NULL keyEquivalent: @""] autorelease]];
        return;
    }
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

/* Aufklappen: dasselbe Menüfenster wie bei Kontextmenüs (Untermenüs, Glas), der gewählte Eintrag liegt über dem Knopf; Ausklappmenüs hängen darunter
 * und lassen ihren ersten Eintrag, den Titel, weg. Einträge ohne eigene Aktion gelten als wählbar, der Knopf handelt für sie. */
@interface NSWindow (ClkPopUpPriv)
- (NSRect) convertRectToScreen: (NSRect) r;
@end
@interface NSMenuView (ClkPopUpPriv)
- (CGFloat) heightOfMenuItem: (NSMenuItem *) item;
@end

@implementation NSPopUpButtonCell (ClkPopUpTracking)
- (void) _clkNoAction: (id) sender {}
- (NSMenuItem *) _clkRunMenuInRect: (NSRect) r view: (NSView *) v event: (NSEvent *) event {
    NSMenu *menu = [[_menu retain] autorelease];
    NSMenuItem *head = _pullsDown ? [menu itemAtIndex: 0] : nil;
    BOOL hidden = [head isHidden];
    NSMutableArray *mine = [NSMutableArray array];
    for (NSMenuItem *i in [menu itemArray])
        if (![i action] && ![i hasSubmenu] && ![i isSeparatorItem]) {
            [i setTarget: self];
            [i setAction: @selector(_clkNoAction:)];
            [mine addObject: i];
        }
    [head setHidden: YES];
    [menu update];

    NSMenuWindow *w = [[NSMenuWindow alloc] initWithMenu: menu];
    [w setReleasedWhenClosed: YES];
    NSMenuView *view = [w menuView];
    NSRect f = [w frame], b = [[v window] convertRectToScreen: [v convertRect: r toView: nil]], scr = [([[v window] screen] ?: [NSScreen mainScreen]) visibleFrame];
    /* Menüfenster haben ringsum 16 Punkte Schattenrand und 5 Punkte Innenrand (menus.m); Titel über Titel */
    const CGFloat margin = 16, pad = 5, lead = 14;
    CGFloat title = _pullsDown ? pad + lead : NSMinX([self titleRectForBounds: r]) - NSMinX(r) + 2;
    f.size.width = MAX(f.size.width, NSWidth(b) + 2 * margin + pad + lead - title);
    f.origin.x = NSMinX(b) + title - lead - pad - margin;
    NSInteger sel = MAX(_selectedIndex, 0), n = 0;
    if (_pullsDown) f.origin.y = NSMinY(b) - 4 + margin - NSHeight(f);
    else {
        CGFloat top = margin + pad;
        for (NSMenuItem *i in [menu itemArray]) {
            CGFloat h = [i isHidden] ? 0 : [view heightOfMenuItem: i];
            if (n++ == sel) { top += h / 2; break; }
            top += h;
        }
        f.origin.y = NSMidY(b) + top - NSHeight(f);
    }
    f.origin.y = MAX(MIN(f.origin.y, NSMaxY(scr) + margin - NSHeight(f)), NSMinY(scr) - margin);
    f.origin.x = MAX(MIN(f.origin.x, NSMaxX(scr) + margin - NSWidth(f)), NSMinX(scr) - margin);
    [w setFrame: f display: NO];
    [view setFrame: NSMakeRect(0, 0, NSWidth(f), NSHeight(f))];
    if (!_pullsDown) [view setSelectedItemIndex: [[view visibleItemArray] indexOfObjectIdenticalTo: [menu itemAtIndex: MIN(sel, [menu numberOfItems] - 1)]]];   /* rollt ihn ins Bild */
    [w orderFront: nil];
    if (![event window]) event = [NSEvent mouseEventWithType: NSLeftMouseDown location: [[v window] convertScreenToBase: [NSEvent mouseLocation]] modifierFlags: 0
                                                   timestamp: [[NSProcessInfo processInfo] systemUptime] windowNumber: [[v window] windowNumber] context: nil eventNumber: 0 clickCount: 1 pressure: 1];
    NSMenuItem *hit = [[[view trackForEvent: event] retain] autorelease];
    [w close];
    for (NSMenuItem *i in mine) {
        [i setTarget: nil];
        [i setAction: NULL];
    }
    [head setHidden: hidden];
    return hit;
}
- (BOOL) trackMouse: (NSEvent *) event inRect: (NSRect) r ofView: (NSView *) v untilMouseUp: (BOOL) flag {
    /* Beobachter dürfen das Menü jetzt noch füllen oder (wie Logic) ein eigenes zeigen */
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc postNotificationName: @"NSPopUpButtonCellWillPopUpNotification" object: self];
    if ([v isKindOfClass: [NSPopUpButton class]]) [nc postNotificationName: NSPopUpButtonWillPopUpNotification object: v];
    id d = [_menu delegate];
    [nc postNotificationName: NSMenuDidBeginTrackingNotification object: _menu];
    if ([d respondsToSelector: @selector(menuNeedsUpdate:)]) [d menuNeedsUpdate: _menu];
    if ([_menu numberOfItems] <= (_pullsDown ? 1 : 0)) {
        [nc postNotificationName: NSMenuDidEndTrackingNotification object: _menu];
        return NO;
    }
    if ([d respondsToSelector: @selector(menuWillOpen:)]) [d menuWillOpen: _menu];
    NSMenuItem *hit = [self _clkRunMenuInRect: r view: v event: event];
    if ([d respondsToSelector: @selector(menuDidClose:)]) [d menuDidClose: _menu];
    [nc postNotificationName: NSMenuDidEndTrackingNotification object: _menu];
    if (!hit) return NO;
    NSInteger at = [_menu indexOfItem: hit];
    if ([_menu itemArray].count <= (NSUInteger) at) {   /* aus einem Untermenü: nur dessen Aktion, die Auswahl bleibt */
        [NSApp sendAction: [hit action] to: [hit target] from: hit];
        return NO;
    }
    if ([v respondsToSelector: @selector(selectItemAtIndex:)]) [(id) v selectItemAtIndex: at];
    else [self selectItemAtIndex: at];
    return YES;
}
@end

@implementation NSPopUpButton (ClkPopUp)
- (void) setTitle: (NSString *) title { [_cell setTitle: title]; }
@end
