// CLSubmenu.m - ClokeOS: Untermenüs neben dem Menü.
//
// PDs AppKit setzt ein Untermenü in einem Menü wie unter eine Menüleiste, also unter den Eintrag und damit über das Menü selbst, und malt
// es erst bei der nächsten Bewegung: man sieht nichts und wählt blind einen Eintrag daraus. Hier steht es wie auf dem Mac daneben, in
// jeder Tiefe. Dazu merkt sich ein offenes Menü die Maße seiner Zeilen: PD misst für die Lage einer Zeile alle darüber neu, bei 20
// Einträgen kostete jede Mausbewegung über 100 ms. Gebaut in das Thema (alle Programme, sobald PDs AppKit Themen kennt) und in die Menüleiste. Ohne ARC, wie das AppKit.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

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

@implementation CLSubmenu

+ (void)load
{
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
}

@end
