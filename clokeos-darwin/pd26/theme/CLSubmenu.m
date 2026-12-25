// CLSubmenu.m - ClokeOS: Untermenüs neben dem Menü.
//
// PDs AppKit setzt ein Untermenü in einem Menü wie unter eine Menüleiste, also unter den Eintrag und damit über das Menü selbst, und malt
// es erst bei der nächsten Bewegung: man sieht nichts und wählt blind einen Eintrag daraus. Hier steht es wie auf dem Mac daneben, in
// jeder Tiefe. Dazu merkt sich ein offenes Menü die Maße seiner Zeilen: PD misst für die Lage einer Zeile alle darüber neu, bei 20
// Einträgen kostete jede Mausbewegung über 100 ms. Gebaut in das Thema (alle Programme, sobald PDs AppKit Themen kennt) und in die Menüleiste. Ohne ARC, wie das AppKit.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "../glass/CLGlass.h"

#define MENU_SHADOW 16   // Rand für den Schatten in PDs Menüfenstern

@interface NSMenuView : NSView
- (NSArray *)presentedItems;
- (NSRect)rectOfItemAtIndex:(NSInteger)index;
- (NSInteger)highlightedItemIndex;
- (BOOL)isHorizontal;
- (void)setMenu:(NSMenu *)menu;
- (void)sizeToFit;
- (NSInteger)indexOfItemAtPoint:(NSPoint)point;
- (void)setHighlightedItemIndex:(NSInteger)index;
- (void)openSubmenuAtIndex:(NSInteger)index;
- (void)closeSubmenu;
@end
@interface NSWindow (PDMenus)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end
@interface CLSubmenu : NSObject
@end

static void (*submenuOpen)(id, SEL, NSInteger);

static id *menuSlot(NSView *v, const char *name)
{
    return (id *)((char *)v + ivar_getOffset(class_getInstanceVariable(NSClassFromString(@"NSMenuView"), name)));
}

static NSInteger *openIndex(NSView *v)
{
    return (NSInteger *)menuSlot(v, "_openSubmenuIndex");
}

static void openSubmenu(NSMenuView *v, SEL cmd, NSInteger index)
{
    NSMenuItem *item;
    NSMenuView *sub;
    NSWindow *window;
    NSRect row, frame, visible = [[NSScreen mainScreen] visibleFrame];
    NSPoint corner;

    if ([v isHorizontal]) {
        submenuOpen(v, cmd, index);
        return;
    }
    if (index == *openIndex(v))
        return;
    [v closeSubmenu];
    item = [[v presentedItems] objectAtIndex:index];
    [[item submenu] update];
    if ([[item submenu] numberOfItems] == 0)
        return;
    sub = [[NSClassFromString(@"NSMenuView") alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [sub setMenu:[item submenu]];
    [sub sizeToFit];
    *menuSlot(sub, "_supermenuView") = v;

    // die Tafel überlappt das Menü um 5 Punkte (wie in CLTheme.m), ihre erste Zeile liegt neben dem Eintrag; ohne Platz rechts klappt sie nach links
    row = [v rectOfItemAtIndex:index];
    corner = [[v window] convertBaseToScreen:[v convertPoint:NSMakePoint(NSMaxX(row), [v isFlipped] ? NSMinY(row) : NSMaxY(row)) toView:nil]];
    frame = [sub frame];
    frame.origin.x = corner.x - MENU_SHADOW;
    if (NSMaxX(frame) - MENU_SHADOW > NSMaxX(visible))
        frame.origin.x = MAX(corner.x - NSWidth(row) - NSWidth(frame) + MENU_SHADOW, NSMinX(visible) - MENU_SHADOW);
    frame.origin.y = corner.y + 5 + MENU_SHADOW - NSHeight(frame);
    if (NSMinY(frame) + MENU_SHADOW < NSMinY(visible))
        frame.origin.y = NSMinY(visible) - MENU_SHADOW;
    if (NSMaxY(frame) - MENU_SHADOW > NSMaxY(visible))
        frame.origin.y = NSMaxY(visible) - NSHeight(frame) + MENU_SHADOW;

    window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [window setLevel:NSPopUpMenuWindowLevel];
    [window setOpaque:NO];
    [window setBackgroundColor:[NSColor clearColor]];
    [window _setBackgroundBlurInset:MENU_SHADOW radius:8];
    [[window contentView] addSubview:sub];
    [window orderFront:nil];
    [window display];   // die Schleife, die das Menü verfolgt, malt von selbst nichts
    *menuSlot(v, "_submenuWindow") = window;   // beide gibt -closeSubmenu frei
    *menuSlot(v, "_submenuView") = sub;
    *openIndex(v) = index;
}

// das oberste Menü unter dem Zeiger; der Schattenrand eines Untermenüs gehört dem Menü darunter
static NSMenuView *submenuAt(NSMenuView *v, NSPoint screen, NSInteger *index)
{
    NSMenuView *sub = *menuSlot(v, "_submenuView"), *deeper;
    NSPoint p;

    if (sub == nil)
        return nil;
    if ((deeper = submenuAt(sub, screen, index)) != nil)
        return deeper;
    p = [sub convertPoint:[[sub window] convertScreenToBase:screen] fromView:nil];
    if (!NSPointInRect(p, NSInsetRect([sub bounds], MENU_SHADOW, MENU_SHADOW))) {
        if ([sub highlightedItemIndex] >= 0 && *openIndex(sub) < 0) {
            [sub setHighlightedItemIndex:-1];
            [[sub window] displayIfNeeded];
        }
        return nil;
    }
    *index = [sub indexOfItemAtPoint:p];
    [sub setHighlightedItemIndex:*index];
    [[sub window] displayIfNeeded];
    if (*index >= 0) {
        NSMenuItem *item = [[sub presentedItems] objectAtIndex:*index];

        if ([item hasSubmenu] && [item isEnabled])
            [sub openSubmenuAtIndex:*index];
        else
            [sub closeSubmenu];
    }
    return sub;
}

static id menuAt(NSMenuView *v, SEL cmd, NSPoint screen, NSInteger *index)
{
    NSMenuView *sub = submenuAt(v, screen, index);

    if (sub != nil)
        return sub;
    *index = [v indexOfItemAtPoint:[v convertPoint:[[v window] convertScreenToBase:screen] fromView:nil]];
    return v;
}

static NSSize (*itemSize)(id, SEL, NSMenuItem *);

static NSSize sizeOfItem(NSMenuView *v, SEL cmd, NSMenuItem *item)
{
    static char key;
    NSMutableDictionary *sizes;
    NSValue *at, *known;
    NSSize size;

    if ([v isHorizontal])   // eine Leiste bleibt stehen, während sich ihre Titel ändern; ein Menü wird bei jedem Öffnen neu angelegt
        return itemSize(v, cmd, item);
    sizes = objc_getAssociatedObject(v, &key);
    if (sizes == nil) {
        sizes = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(v, &key, sizes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    at = [NSValue valueWithPointer:item];
    if ((known = [sizes objectForKey:at]) != nil)
        return [known sizeValue];
    size = itemSize(v, cmd, item);
    [sizes setObject:[NSValue valueWithSize:size] forKey:at];
    return size;
}

// Tasten in einem offenen Menü. PDs Schleife kennt nur Esc; hier gehen Pfeile, Return, Leertaste, Pos1, Ende und Anfangsbuchstaben wie auf
// dem Mac. Ein gewählter Eintrag wird der Schleife als Loslassen der Maustaste auf seiner Zeile gemeldet.
static NSMenuView *tracked;
static NSMenuItem *(*trackEvents)(id, SEL, NSEvent *);
static NSEvent *(*nextEvent)(id, SEL, NSUInteger, NSDate *, NSString *, BOOL);
static BOOL byKey;               // zuletzt mit Tasten bewegt: der stehende Zeiger nimmt die Auswahl nicht zurück
static NSPoint pointer;
static NSMutableString *typed;   // die ersten Buchstaben, bis eine Sekunde Pause ist
static NSTimeInterval typedAt;

static NSMenuItem *trackMenu(NSMenuView *v, SEL cmd, NSEvent *event)
{
    NSMenuView *before = tracked;
    NSMenuItem *item;

    tracked = v;
    byKey = NO;
    // beim Compositor anmelden: ein Klick in ein anderes Programm und Esc schließen das Menü, auch wenn dieses hier nicht vorn ist
    if (before == nil)
        CLMenuOpen(YES);
    item = trackEvents(v, cmd, event);
    tracked = before;
    if (before == nil)
        CLMenuOpen(NO);
    return item;
}

static BOOL canPick(NSMenuView *v, NSInteger i)
{
    NSArray *rows = [v presentedItems];
    NSMenuItem *item = i >= 0 && i < (NSInteger)[rows count] ? [rows objectAtIndex:i] : nil;

    return item != nil && ![item isSeparatorItem] && [item isEnabled];
}

static BOOL pick(NSMenuView *v, NSInteger from, NSInteger step)
{
    NSInteger count = [[v presentedItems] count];

    for (NSInteger i = from; i >= 0 && i < count; i += step)
        if (canPick(v, i)) {
            [v setHighlightedItemIndex:i];
            if (*menuSlot(v, "_submenuView") != nil)
                [v closeSubmenu];     // das Untermenü der vorigen Zeile
            [[v window] displayIfNeeded];
            return YES;
        }
    return NO;
}

static NSEvent *menuKey(NSEvent *event)
{
    NSMenuView *v = tracked, *above = nil, *sub;
    NSString *chars = [event charactersIgnoringModifiers];
    unichar c = [chars length] ? [chars characterAtIndex:0] : 0;
    NSInteger now;

    // die Ebene, in der die Auswahl steht
    while ((sub = *menuSlot(v, "_submenuView")) != nil && ([v isHorizontal] || [sub highlightedItemIndex] >= 0)) {
        above = v;
        v = sub;
    }
    if ([v isHorizontal] || c == 27 || ([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask)))
        return event;
    byKey = YES;
    pointer = [NSEvent mouseLocation];
    now = [v highlightedItemIndex];
    if (c == NSDownArrowFunctionKey) {
        pick(v, now + 1, 1);
    } else if (c == NSUpArrowFunctionKey) {
        pick(v, now < 0 ? (NSInteger)[[v presentedItems] count] - 1 : now - 1, -1);
    } else if (c == NSHomeFunctionKey || c == NSPageUpFunctionKey) {
        pick(v, 0, 1);
    } else if (c == NSEndFunctionKey || c == NSPageDownFunctionKey) {
        pick(v, [[v presentedItems] count] - 1, -1);
    } else if (c == NSLeftArrowFunctionKey) {
        if (above != nil && ![above isHorizontal]) {
            [above closeSubmenu];
            [[above window] displayIfNeeded];
        }
    } else if (c == NSRightArrowFunctionKey || c == '\r' || c == 3 || (c == ' ' && [typed length] == 0)) {
        if (canPick(v, now) && [[[v presentedItems] objectAtIndex:now] hasSubmenu]) {
            [v openSubmenuAtIndex:now];
            if ((sub = *menuSlot(v, "_submenuView")) != nil)
                pick(sub, 0, 1);
        } else if (canPick(v, now) && c != NSRightArrowFunctionKey) {
            NSRect r = [v rectOfItemAtIndex:now];

            return [NSEvent mouseEventWithType:NSLeftMouseUp location:[v convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) toView:nil] modifierFlags:0
                                     timestamp:[event timestamp] windowNumber:[[v window] windowNumber] context:nil eventNumber:0 clickCount:1 pressure:0];
        }
    } else if (c >= ' ' && c < 0xf700) {
        NSArray *rows = [v presentedItems];

        if (typed == nil)
            typed = [[NSMutableString alloc] init];
        if ([event timestamp] - typedAt > 1)
            [typed setString:@""];
        typedAt = [event timestamp];
        [typed appendString:[event characters] ?: @""];
        for (NSUInteger i = 0; i < [rows count]; i++)
            if (canPick(v, i) && [[[rows objectAtIndex:i] title] rangeOfString:typed options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSAnchoredSearch].location == 0) {
                pick(v, i, 1);
                break;
            }
    }
    return nil;
}

static NSEvent *nextMenuEvent(NSApplication *app, SEL cmd, NSUInteger mask, NSDate *until, NSString *mode, BOOL dequeue)
{
    NSEvent *event = nextEvent(app, cmd, mask, until, mode, dequeue);

    if (tracked == nil || event == nil || !dequeue)
        return event;
    if ([event type] == NSKeyDown)
        return menuKey(event);
    if (byKey && [event type] == NSMouseMoved) {
        NSPoint p = [NSEvent mouseLocation];

        if (fabs(p.x - pointer.x) < 2 && fabs(p.y - pointer.y) < 2)
            return nil;
        byKey = NO;
    }
    if ([event type] != NSMouseMoved)
        [typed setString:@""];
    return event;
}

@implementation CLSubmenu

+ (void)load
{
    Method track, next;
    Class c = NSClassFromString(@"NSMenuView");
    Method open = class_getInstanceMethod(c, @selector(openSubmenuAtIndex:)), at = class_getInstanceMethod(c, NSSelectorFromString(@"viewForScreenPoint:index:")), size;

    // auf dem Mac (Probe des Themas) und bei einem AppKit mit anderem Aufbau bleibt alles, wie es ist
    for (const char *const *n = (const char *const[]){ "_submenuView", "_submenuWindow", "_supermenuView", "_openSubmenuIndex", NULL }; *n; n++)
        if (c == Nil || class_getInstanceVariable(c, *n) == NULL)
            return;
    if (open == NULL || at == NULL)
        return;
    submenuOpen = (void *)method_setImplementation(open, (IMP)openSubmenu);
    method_setImplementation(at, (IMP)menuAt);
    if ((size = class_getInstanceMethod(c, NSSelectorFromString(@"sizeOfItem:"))) != NULL)
        itemSize = (void *)method_setImplementation(size, (IMP)sizeOfItem);
    track = class_getInstanceMethod(c, NSSelectorFromString(@"_trackFromEvent:"));
    next = class_getInstanceMethod(NSClassFromString(@"NSApplication"), @selector(nextEventMatchingMask:untilDate:inMode:dequeue:));
    if (track != NULL && next != NULL) {
        trackEvents = (void *)method_setImplementation(track, (IMP)trackMenu);
        nextEvent = (void *)method_setImplementation(next, (IMP)nextMenuEvent);
    }
}

@end
