// CLTheme.m - ClokeOS: Liquid Glass für alle Programme, die PDs AppKit benutzen.
//
// PDs AppKit fragt ein Thema (/System/Library/Themes/Default.theme, gilt ohne Voreinstellung PDTheme) vor jedem Bedienelement:
// -drawPart:state:inRect:context: malt es und antwortet YES, bei NO malt PD selbst. Maße und Farben stehen in der
// Info.plist des Themas, die Rechnung für das Glas in pd26/glass. Ohne ARC, wie das AppKit.
//
// Regeln: Glas nur für Bedienelemente, nicht für Inhalt. Getönt ist nur die Hauptaktion. Ecken laufen ineinander:
// Fenster 16, Kästen 12, Menüs 12 mit Auswahl 7, Felder 7, Knöpfe sind Kapseln.
#include <notify.h>
#import "CLGlass.h"
#import "CLIcons.h"
#import "CLSymbols.h"
#include <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface NSAppearance (PD)
- (BOOL)_isDark;
@end

@interface CLThemeRenderer : NSObject
@end

static BOOL dark, flipped;
static NSRect box;

// Punkt vom sichtbaren oberen linken Eck des Teils
static NSPoint at(CGFloat x, CGFloat y)
{
    return NSMakePoint(NSMinX(box) + x, flipped ? NSMinY(box) + y : NSMaxY(box) - y);
}

static NSRect from(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
    return NSMakeRect(NSMinX(box) + x, flipped ? NSMinY(box) + y : NSMaxY(box) - y - h, w, h);
}

// Schwarz auf hellem, Weiß auf dunklem Grund
static NSColor *ink(CGFloat light, CGFloat night)
{
    return [NSColor colorWithCalibratedWhite:dark ? 1 : 0 alpha:dark ? night : light];
}

static void fill(NSRect r, CGFloat radius, NSColor *c)
{
    radius = MIN(radius, MIN(NSWidth(r), NSHeight(r)) / 2);
    [c setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
}

static void line(const CGFloat *p, int n, CGFloat width, NSColor *c)
{
    NSBezierPath *path = [NSBezierPath bezierPath];

    [path moveToPoint:at(p[0], p[1])];
    for (int i = 1; i < n; i++)
        [path lineToPoint:at(p[2 * i], p[2 * i + 1])];
    [path setLineWidth:width];
    [path setLineCapStyle:NSRoundLineCapStyle];
    [path setLineJoinStyle:NSRoundLineJoinStyle];
    [c setStroke];
    [path stroke];
}

static void chevron(CGFloat x, CGFloat y, CGFloat w, CGFloat h, BOOL up, CGFloat width, NSColor *c)
{
    CGFloat d = up ? -1 : 1, p[] = { x - w / 2, y - d * h / 2, x, y + d * h / 2, x + w / 2, y - d * h / 2 };

    line(p, 3, width, c);
}

static unsigned flags(NSString *state)
{
    return (dark ? CLDark : 0) | ([state rangeOfString:@"pressed"].length ? CLPressed : 0) | ([state rangeOfString:@"disabled"].length ? CLDisabled : 0) |
           ([state rangeOfString:@"hover"].length ? CLHover : 0);
}

static BOOL has(NSString *state, NSString *what)
{
    return state != nil && [state rangeOfString:what].length > 0;
}

#pragma mark Bedienelemente

static void button(NSRect r, NSString *state, CGFloat radius)
{
    BOOL first = [state hasPrefix:@"default"];

    CLDrawGlass(r, radius, first ? CLGlassProminent : CLGlassRegular, nil, flags(state), nil);
}

static void toggle(NSString *state, BOOL round)
{
    CGFloat w = MIN(NSWidth(box), NSHeight(box)), s = w / 14, r = round ? -1 : 4.2 * s;
    BOOL on = [state hasPrefix:@"on"], mixed = [state hasPrefix:@"mixed"], off = !on && !mixed, dim = has(state, @"inactive");
    unsigned f = flags(state) | CLFlat;
    NSRect b = from(floor((NSWidth(box) - w) / 2), floor((NSHeight(box) - w) / 2), w, w);
    NSColor *mark = [NSColor colorWithCalibratedWhite:1 alpha:has(state, @"disabled") ? .6 : 1];

    if (off || dim)
        CLDrawGlass(b, r, CLGlassField, nil, f, nil);
    else
        CLDrawGlass(b, r, CLGlassProminent, nil, f, nil);
    if (off && !dark) {   // auf fast weißem Grund wäre das leere Kästchen kaum zu sehen
        CGFloat rr = round ? w / 2 - .5 : r - .5;
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, .5, .5) xRadius:rr yRadius:rr];
        [ink(has(state, @"disabled") ? .08 : .20, 0) setStroke];
        [ring setLineWidth:1];
        [ring stroke];
    }
    if (off)
        return;
    if (dim)
        mark = ink(.75, .85);
    if (round) {
        fill(NSInsetRect(b, 4.4 * s, 4.4 * s), w, mark);
    } else if (mixed) {
        CGFloat p[] = { 4 * s, 7 * s, 10 * s, 7 * s };
        line(p, 2, 2 * s, mark);
    } else {
        CGFloat p[] = { 3.8 * s, 7.4 * s, 6.1 * s, 9.9 * s, 10.3 * s, 4.4 * s };
        line(p, 3, 1.8 * s, mark);
    }
}

// Schieber: eine liegende Kapsel, wie ein Tropfen auf der Spur
static void knob(NSString *state, BOOL vertical)
{
    CGFloat w = NSWidth(box), h = NSHeight(box), pw = vertical ? MIN(w, h * .74) : w, ph = vertical ? h : MIN(h, w * .74);

    CLDrawGlass(from(floor((w - pw) / 2), floor((h - ph) / 2), pw, ph), -1, CLGlassRegular,
                [NSColor colorWithCalibratedWhite:dark ? .86 : 1 alpha:.96], flags(state) & ~CLDark, nil);
}

static void stepper(NSString *state)
{
    CGFloat w = NSWidth(box), h = NSHeight(box);
    NSColor *c = ink(has(state, @"disabled") ? .28 : .74, has(state, @"disabled") ? .3 : .86);

    CLDrawGlass(box, -1, CLGlassRegular, nil, flags(state), nil);
    if ([state isEqualToString:@"up"])
        fill(from(2, 2, w - 4, h / 2 - 2), 6, ink(.10, .16));
    if ([state isEqualToString:@"down"])
        fill(from(2, h / 2, w - 4, h / 2 - 2), 6, ink(.10, .16));
    chevron(w / 2, h * .29, 5.6, 2.9, YES, 1.4, c);
    chevron(w / 2, h * .71, 5.6, 2.9, NO, 1.4, c);
}

// Ampel: leicht gewölbt, die Zeichen erst unter dem Zeiger
static void light(NSString *part, NSString *state)
{
    static const float tint[3][3] = { { 1, .37f, .345f }, { 1, .74f, .18f }, { .19f, .80f, .29f } };
    int i = [part isEqualToString:@"windowClose"] ? 0 : [part isEqualToString:@"windowMinimize"] ? 1 : 2;
    BOOL grey = has(state, @"inactive") || has(state, @"disabled");
    CGFloat d = NSWidth(box), m = d / 2, s = d / 14;
    NSColor *c = grey ? [NSColor colorWithCalibratedWhite:dark ? .36 : .80 alpha:1]
                      : [NSColor colorWithCalibratedRed:tint[i][0] green:tint[i][1] blue:tint[i][2] alpha:1];

    CLDrawGlass(box, -1, CLGlassProminent, c, CLFlat, nil);
    if (!has(state, @"hover"))
        return;
    NSColor *mark = [NSColor colorWithCalibratedRed:tint[i][0] * .42 green:tint[i][1] * .30 blue:tint[i][2] * .22 alpha:.95];
    if (i == 0) {
        CGFloat a[] = { m - 2.5 * s, m - 2.5 * s, m + 2.5 * s, m + 2.5 * s }, b[] = { m + 2.5 * s, m - 2.5 * s, m - 2.5 * s, m + 2.5 * s };
        line(a, 2, 1.5 * s, mark), line(b, 2, 1.5 * s, mark);
    } else if (i == 1) {
        CGFloat a[] = { m - 3.2 * s, m, m + 3.2 * s, m };
        line(a, 2, 1.6 * s, mark);
    } else {
        CGFloat a[] = { m - 3 * s, m, m + 3 * s, m }, b[] = { m, m - 3 * s, m, m + 3 * s };
        line(a, 2, 1.5 * s, mark), line(b, 2, 1.5 * s, mark);
    }
}

#pragma mark Menüs und Flächen

// Körper eines Menüs: der Compositor macht das Bild dahinter unscharf, hier liegen Schleier, Glanzkante und Umriss
static void panel(NSRect r, CGFloat radius, CGFloat veil)
{
    CLDrawPanel(r, radius, nil, veil, dark ? CLDark : 0);
}

// Zeichen für ein Tastenkürzel: Control, Wahl, Umschalt, Befehl, dann die Taste
static NSString *shortcut(NSMenuItem *item)
{
    static const struct { unichar c; NSString *s; } keys[] = {
        { '\r', @"\u21a9" }, { '\t', @"\u21e5" }, { 0x1b, @"\u238b" }, { 0x7f, @"\u232b" }, { '\b', @"\u232b" }, { ' ', @"\u2423" },
        { NSUpArrowFunctionKey, @"\u2191" }, { NSDownArrowFunctionKey, @"\u2193" }, { NSLeftArrowFunctionKey, @"\u2190" }, { NSRightArrowFunctionKey, @"\u2192" },
    };
    NSString *key = [item keyEquivalent], *name = [key uppercaseString];
    NSUInteger mask = [item keyEquivalentModifierMask];

    if ([item respondsToSelector:@selector(badge)] && [(id)item badge] != nil)
        return [[(id)item badge] stringValue];
    if ([key length] == 0)
        return nil;
    if (![[key lowercaseString] isEqualToString:key])
        mask |= NSShiftKeyMask;
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++)
        if ([key characterAtIndex:0] == keys[i].c)
            name = keys[i].s;
    return [NSString stringWithFormat:@"%@%@%@%@%@", mask & NSControlKeyMask ? @"\u2303" : @"", mask & NSAlternateKeyMask ? @"\u2325" : @"",
            mask & NSShiftKeyMask ? @"\u21e7" : @"", mask & NSCommandKeyMask ? @"\u2318" : @"", name];
}

static void drawItemText(NSMenuItem *item, NSRect r, BOOL selected, BOOL night)
{
    CGFloat on = [item isEnabled] ? 1 : .36, h;
    NSColor *text = selected ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:night ? .97 : .08 alpha:on];
    NSColor *dim = selected ? [NSColor colorWithCalibratedWhite:1 alpha:.8] : [NSColor colorWithCalibratedWhite:night ? .97 : .08 alpha:.5 * on];
    NSFont *font = [NSFont fontWithName:@"Inter-Regular" size:13] ?: [NSFont menuFontOfSize:13];
    NSDictionary *a = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : text };
    NSDictionary *b = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : dim };
    NSString *title = [item title] ?: @"", *keys = shortcut(item);
    NSSize ts = [title sizeWithAttributes:a];

    h = floor(NSMinY(r) + (NSHeight(r) - ts.height) / 2);
    [title drawAtPoint:NSMakePoint(NSMinX(r) + 12, h) withAttributes:a];
    box = r;
    flipped = YES;
    if ([item state] == NSOnState) {
        CGFloat p[] = { 3.2, NSHeight(r) / 2 + .4, 5.2, NSHeight(r) / 2 + 2.6, 9, NSHeight(r) / 2 - 3 };
        line(p, 3, 1.5, text);
    } else if ([item state] == NSMixedState) {
        CGFloat p[] = { 3.4, NSHeight(r) / 2, 8.6, NSHeight(r) / 2 };
        line(p, 2, 1.5, text);
    }
    if (keys != nil) {
        NSSize ks = [keys sizeWithAttributes:b];
        [keys drawAtPoint:NSMakePoint(NSMaxX(r) - ks.width - 11, h) withAttributes:b];
    }
    if ([item hasSubmenu]) {
        CGFloat x = NSWidth(r) - 11, y = NSHeight(r) / 2, p[] = { x - 1.8, y - 3.8, x + 1.8, y, x - 1.8, y + 3.8 };
        line(p, 3, 1.5, dim);
    }
}

#pragma mark Was PDs AppKit ohne Thema zeichnet

// Klassen und Methoden, die nur PDs AppKit hat
@interface NSMenuView : NSView
- (NSArray *)presentedItems;
- (NSRect)rectOfItemAtIndex:(NSInteger)index;
- (NSInteger)highlightedItemIndex;
- (BOOL)isHorizontal;
@end
@interface NSInterfaceTheme : NSObject
- (BOOL)drawPartNamed:(NSString *)name state:(NSString *)state inRect:(NSRect)rect flipped:(BOOL)flipped dark:(BOOL)dark;
@end
@interface NSToolbarItem (PD)
- (NSView *)_enclosingView;
- (void)drawInRect:(NSRect)rect highlighted:(BOOL)highlighted;
@end
@interface NSToolbar (PD)
- (NSToolbarDisplayMode)_pdEffectiveDisplayMode;
@end

// die ersetzten Fassungen
static void (*menuDraw)(id, SEL, NSRect), (*itemDraw)(id, SEL, NSMenuItem *, NSRect, BOOL), (*blurSet)(id, SEL, CGFloat, CGFloat), (*barDraw)(id, SEL, NSRect);
static BOOL (*partDraw)(id, SEL, NSString *, NSRect);

static BOOL darkNow(void)
{
    return [[NSAppearance currentDrawingAppearance] _isDark];
}

static IMP swap(NSString *cls, NSString *sel, IMP to)
{
    Method m = class_getInstanceMethod(NSClassFromString(cls), NSSelectorFromString(sel));

    return m != NULL ? method_setImplementation(m, to) : NULL;
}

static IMP swapClass(NSString *cls, NSString *sel, IMP to)
{
    Method m = class_getClassMethod(NSClassFromString(cls), NSSelectorFromString(sel));

    return m != NULL ? method_setImplementation(m, to) : NULL;
}

#define MENU_SHADOW 16   // Rand für den Schatten in PDs Menüfenstern
#define MENU_RADIUS 13

// Menüs: das Fenster ist durchsichtig, der Compositor macht das Bild dahinter unscharf
static void drawMenu(NSView *v, SEL cmd, NSRect dirty)
{
    NSMenuView *menu = (NSMenuView *)v;
    NSRect b = NSInsetRect([v bounds], MENU_SHADOW, MENU_SHADOW);
    NSArray *items;

    if ([menu isHorizontal]) {
        menuDraw(v, cmd, dirty);
        return;
    }
    dark = darkNow();
    flipped = YES;
    // zuerst wieder durchsichtig, sonst stapeln sich die Schichten
    [[NSColor clearColor] setFill];
    NSRectFill([v bounds]);
    // weicher Schatten: dichter am Menü ein schmaler, darunter ein weiter
    for (int k = 10; k >= 1; k--)
        fill(NSOffsetRect(NSInsetRect(b, -k * 1.2, -k * 1.2), 0, 4), MENU_RADIUS + k * 1.2, [NSColor colorWithCalibratedWhite:0 alpha:dark ? .030 : .016]);
    panel(b, MENU_RADIUS, .80);
    items = [menu presentedItems];
    for (NSInteger i = 0; i < (NSInteger)[items count]; i++) {
        NSRect r = [menu rectOfItemAtIndex:i];

        if (NSIntersectsRect(dirty, r))
            itemDraw(v, NSSelectorFromString(@"_drawMenuItem:inRect:selected:"), items[i], r, i == [menu highlightedItemIndex]);
    }
}

static void drawMenuItem(NSView *v, SEL cmd, NSMenuItem *item, NSRect r, BOOL selected)
{
    BOOL night = darkNow();

    if ([item isSeparatorItem]) {
        [[NSColor colorWithCalibratedWhite:night ? 1 : 0 alpha:night ? .13 : .10] setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(r) + 10, floor(NSMidY(r)), NSWidth(r) - 20, 1), NSCompositeSourceOver);
        return;
    }
    // die Zeile malt PD, mit eckigerer Auswahl; unsere liegt darüber, darauf dann PDs Text ohne eigene Auswahl
    if (selected && [item isEnabled]) {
        dark = night;
        fill(r, 8, CLAccent());
        [[NSColor colorWithCalibratedWhite:1 alpha:.22] setStroke];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:7.5 yRadius:7.5] stroke];
    }
    drawItemText(item, r, selected && [item isEnabled], night);
}

// die Ecken des Unscharfen hinter einem Menü sind die des Menüs
static void setBlur(id window, SEL cmd, CGFloat inset, CGFloat radius)
{
    blurSet(window, cmd, inset, inset == MENU_SHADOW && radius == 8 ? MENU_RADIUS : radius);
}

static BOOL drawNamedPart(id theme, SEL cmd, NSString *name, NSRect r)
{
    return [(NSInterfaceTheme *)theme drawPartNamed:name state:nil inRect:r flipped:[[NSGraphicsContext currentContext] isFlipped] dark:darkNow()];
}

static void drawSwitch(NSControl *v, SEL cmd, NSRect dirty)
{
    NSRect b = [v bounds];

    CLDrawSwitch(NSMakeRect(floor(NSMidX(b) - 19), floor(NSMidY(b) - 11), 38, 22), [(id)v state] == NSOnState,
                 (darkNow() ? CLDark : 0) | ([v isEnabled] ? 0 : CLDisabled));
}

static void drawGlassView(NSGlassEffectView *v, SEL cmd, NSRect dirty)
{
    NSColor *tint = [v tintColor];
    BOOL clear = [v style] == NSGlassEffectViewStyleClear;

    CLDrawGlass(NSInsetRect([v bounds], 1, 1), [v cornerRadius], CLGlassRegular,
                tint != nil ? [tint colorWithAlphaComponent:[tint alphaComponent] * (clear ? .25 : .5)] : nil, darkNow() ? CLDark : 0, nil);
}

// Material einer Ansicht in den Farben des Themas, Seitenleisten leicht getönt
static NSColor *materialColor(NSVisualEffectView *v, SEL cmd)
{
    BOOL night = darkNow();
    CGFloat a = .93;

    switch ((int)[v material]) {
    case NSVisualEffectMaterialSelection:
        return [CLAccent() colorWithAlphaComponent:[v isEmphasized] ? 1 : .35];
    case NSVisualEffectMaterialHUDWindow:
    case 9:   // UltraDark
        return [NSColor colorWithCalibratedRed:.115 green:.11 blue:.13 alpha:.90];
    case NSVisualEffectMaterialSidebar:
    case NSVisualEffectMaterialUnderWindowBackground:
        return night ? [NSColor colorWithCalibratedRed:.180 green:.172 blue:.200 alpha:1] : [NSColor colorWithCalibratedRed:.930 green:.922 blue:.945 alpha:1];
    case NSVisualEffectMaterialMenu:
    case NSVisualEffectMaterialPopover:
    case NSVisualEffectMaterialToolTip:
        return night ? [NSColor colorWithCalibratedRed:.190 green:.182 blue:.210 alpha:a] : [NSColor colorWithCalibratedRed:.975 green:.97 blue:.985 alpha:a];
    default:
        return night ? [NSColor colorWithCalibratedRed:.145 green:.14 blue:.16 alpha:1] : [NSColor colorWithCalibratedRed:.965 green:.96 blue:.975 alpha:1];
    }
}

// Symbolleiste: Knöpfe, die nebeneinander stehen, teilen sich eine Kapsel; Felder und andere Ansichten bringen ihr Glas mit
static void drawToolbar(NSView *v, SEL cmd, NSRect dirty)
{
    NSToolbar *bar = [(id)v toolbar];
    NSRect group = NSZeroRect;
    unsigned state = darkNow() ? CLDark : 0;

    if ([bar respondsToSelector:@selector(_pdEffectiveDisplayMode)] && [bar _pdEffectiveDisplayMode] == NSToolbarDisplayModeIconOnly) {
        for (NSToolbarItem *item in [[bar items] arrayByAddingObject:(id)[NSNull null]]) {
            BOOL glyph = [item isKindOfClass:[NSToolbarItem class]] && [item view] == nil && [item image] != nil && [[item _enclosingView] superview] == v;
            NSRect f = glyph ? [[item _enclosingView] frame] : NSZeroRect;

            if (glyph && !NSIsEmptyRect(group) && fabs(NSMinX(f) - NSMaxX(group)) < 2) {
                group = NSUnionRect(group, f);
                continue;
            }
            if (!NSIsEmptyRect(group))
                CLDrawGlass(NSMakeRect(NSMinX(group) + 1, floor(NSMidY(group)) - 17, NSWidth(group) - 2, 34), -1, CLGlassRegular, nil, state, nil);
            group = f;
        }
    }
    barDraw(v, cmd, dirty);
}

// PD legt unter die Beschriftung eines Symbols zuerst eine weiße Kopie, im Dunkeln steht sie als Doppelbild da
static void (*labelDraw)(id, SEL, NSRect, NSDictionary *);
static BOOL skipShadow;

static void drawLabel(NSString *label, SEL cmd, NSRect r, NSDictionary *attributes)
{
    if (skipShadow)
        skipShadow = NO;
    else
        labelDraw(label, cmd, r, attributes);
}

// ein gewähltes Symbol (Einstellungsfenster) liegt auf einer ruhigen Fläche statt auf PDs grauem Verlauf
static void drawToolbarItem(NSView *v, SEL cmd, NSRect dirty)
{
    Ivar a = class_getInstanceVariable([v class], "_toolbarItem"), h = class_getInstanceVariable([v class], "_isHighlighted");
    NSToolbarItem *item = a != NULL ? object_getIvar(v, a) : nil;
    BOOL down = h != NULL && *((BOOL *)((char *)v + ivar_getOffset(h)));

    dark = darkNow();
    if ([[item itemIdentifier] isEqual:[[item toolbar] selectedItemIdentifier]])
        fill(NSInsetRect([v bounds], 1, 0), 9, ink(.09, .15));
    skipShadow = labelDraw != NULL && !down && [[item toolbar] _pdEffectiveDisplayMode] != NSToolbarDisplayModeIconOnly;
    [item drawInRect:[v bounds] highlighted:down];
    skipShadow = NO;
}

#pragma mark Symbole

// Namen, die das AppKit und die Programme bei +[NSImage imageNamed:] benutzen. Einfarbige Zeichen (…Template) färbt das AppKit selbst.
// Namen wie "settings" oder "web" stehen absichtlich nicht hier: sie könnten Bilder eines Programms sein.
static NSImage *namedIcon(NSString *name)
{
    static NSDictionary *items, *glyphs;
    static NSMutableDictionary *made;
    NSString *to;
    NSImage *img;

    if (items == nil) {
        items = [@{ @"folder": @"folder", @"user-home": @"user-home", @"user-desktop": @"user-desktop", @"folder-documents": @"folder-documents",
                    @"folder-download": @"folder-download", @"trash": @"trash", @"splat-warning": @"caution",
                    @"NSFolder": @"folder", @"NSFolderSmart": @"folder", @"NSFolderBurnable": @"folder", @"NSComputer": @"computer", @"NSNetwork": @"network",
                    @"NSBonjour": @"network", @"NSTrashEmpty": @"trash", @"NSTrashFull": @"trash-full", @"NSInfo": @"note", @"NSCaution": @"caution",
                    @"NSAlertPanelExclamation": @"caution", @"NSMultipleDocuments": @"document" } retain];
        glyphs = [@{ @"NSAddTemplate": @"plus", @"NSRemoveTemplate": @"minus", @"NSActionTemplate": @"settings", @"NSSmartBadgeTemplate": @"settings",
                     @"NSGoLeftTemplate": @"chevron-left", @"NSGoRightTemplate": @"chevron-right", @"NSGoBackTemplate": @"chevron-left",
                     @"NSGoForwardTemplate": @"chevron-right", @"NSLeftFacingTriangleTemplate": @"chevron-left",
                     @"NSRightFacingTriangleTemplate": @"chevron-right", @"NSRefreshTemplate": @"rotate-cw", @"NSRefreshFreestandingTemplate": @"rotate-cw",
                     @"NSStopProgressTemplate": @"x", @"NSStopProgressFreestandingTemplate": @"x", @"NSShareTemplate": @"share",
                     @"NSLockLockedTemplate": @"lock", @"NSLockUnlockedTemplate": @"lock-open", @"NSHomeTemplate": @"house",
                     @"NSBookmarksTemplate": @"book-open", @"NSIconViewTemplate": @"layout-grid", @"NSListViewTemplate": @"list",
                     @"NSColumnViewTemplate": @"columns-3", @"NSFlowViewTemplate": @"image", @"NSQuickLookTemplate": @"eye",
                     @"NSBluetoothTemplate": @"bluetooth", @"NSSlideshowTemplate": @"presentation", @"NSEnterFullScreenTemplate": @"maximize-2",
                     @"NSExitFullScreenTemplate": @"minimize-2", @"NSInvalidDataFreestandingTemplate": @"triangle-alert",
                     @"NSRevealFreestandingTemplate": @"search", @"NSFollowLinkFreestandingTemplate": @"arrow-right" } retain];
        made = [[NSMutableDictionary alloc] init];
    }
    if ((to = items[name]) != nil)
        return CLNamedIcon(to);
    if ([name isEqualToString:@"NSApplicationIcon"])
        return CLAppIcon([[NSBundle mainBundle] bundlePath]);
    if ([name isEqualToString:@"missing-app-icon"] || [name isEqualToString:@"application"])
        return CLSystemAppIcon(@"application");
    if ((to = glyphs[name]) == nil)
        return nil;
    if ((img = made[name]) == nil) {
        img = CLSymbolImage(to, 18, [NSColor blackColor], CLSymbolLine);
        [img setTemplate:YES];
        if (img != nil)
            made[name] = img;
    }
    return img;
}

static NSImage *(*themeIcon)(id, SEL, NSString *);

static NSImage *iconNamed(id theme, SEL cmd, NSString *name)
{
    return [name length] == 0 ? nil : namedIcon(name) ?: themeIcon(theme, cmd, name);
}

// Programme dürfen Größe und Inhalt ändern, darum bekommen sie eine Kopie
static NSImage *iconForFile(id ws, SEL cmd, NSString *path)
{
    return [[CLPathIcon(path) copy] autorelease];
}

static NSImage *iconForType(id ws, SEL cmd, NSString *type)
{
    NSImage *img;

    if ([type isEqualToString:@"'fldr'"] || [type isEqualToString:@"public.folder"])
        img = CLNamedIcon(@"folder");
    else if ([type isEqualToString:@"'APPL'"] || [[type lowercaseString] isEqualToString:@"app"])
        img = CLSystemAppIcon(@"application");
    else
        img = CLFileTypeIcon(type);
    return [[img copy] autorelease];
}

#pragma mark Zeichenvorrat der Schriften

// PureDarwins Onyx2D sagt bei keiner Schrift, welche Zeichen sie enthält (coveredCharacterSet ist nil). Das AppKit hält dann jedes Zeichen
// eines NSAttributedString für unbekannt und öffnet auf der Suche nach Ersatz alle Schriften des Systems: das war fast die Hälfte der
// Startzeit der Einstellungen, und fehlende Zeichen bekamen trotzdem keinen Ersatz. FreeType kennt die Antwort.
static NSCharacterSet *coveredSet(id font, SEL cmd)
{
    static char key;
    static unsigned long (*firstChar)(void *, unsigned *), (*nextChar)(void *, unsigned long, unsigned *);
    static BOOL looked;
    NSCharacterSet *set = objc_getAssociatedObject(font, &key);
    void *face;

    if (set != nil)
        return set;
    if (!looked) {
        looked = YES;
        firstChar = dlsym(RTLD_DEFAULT, "FT_Get_First_Char");
        nextChar = dlsym(RTLD_DEFAULT, "FT_Get_Next_Char");
        if (firstChar == NULL || nextChar == NULL) {
            void *lib = dlopen("/lib/libfreetype.6.dylib", RTLD_LAZY) ?: dlopen("/usr/lib/libfreetype.6.dylib", RTLD_LAZY);

            firstChar = lib ? dlsym(lib, "FT_Get_First_Char") : NULL;
            nextChar = lib ? dlsym(lib, "FT_Get_Next_Char") : NULL;
        }
    }
    if (firstChar == NULL || nextChar == NULL || ![font respondsToSelector:@selector(face)])
        return nil;
    if ((face = ((void *(*)(id, SEL))objc_msgSend)(font, @selector(face))) == NULL)
        return nil;
    // zusammenhängende Bereiche der Grundebene, mehr fragt das AppKit nicht ab (unichar)
    NSMutableCharacterSet *found = [[[NSMutableCharacterSet alloc] init] autorelease];
    unsigned glyph = 0;
    unsigned long c = firstChar(face, &glyph), from = c, last = c;

    while (glyph != 0 && c < 0x10000) {
        if (c > last + 1) {
            [found addCharactersInRange:NSMakeRange(from, last - from + 1)];
            from = c;
        }
        last = c;
        c = nextChar(face, c, &glyph);
    }
    if (last >= from && last != 0)
        [found addCharactersInRange:NSMakeRange(from, last - from + 1)];
    set = found;
    objc_setAssociatedObject(font, &key, set, OBJC_ASSOCIATION_RETAIN);
    return set;
}

// PDs NSGradient rechnet negative Winkel von der falschen Ecke aus: -90 stand auf dem Kopf, -20 ließ die Ränder leer
static void (*gradientAngle)(id, SEL, NSRect, CGFloat);

static void gradientInRect(id self, SEL cmd, NSRect r, CGFloat angle)
{
    angle = fmod(angle, 360);
    gradientAngle(self, cmd, r, angle < 0 ? angle + 360 : angle);
}

#pragma mark Akzentfarbe und Schreibfarbe

// PDs Systemfarben haben feste Blautöne, wo macOS der Akzentfarbe folgt, und ohne Wahl des Benutzers ist PDs Akzent blau statt lila
static NSColor *(*systemColor)(id, SEL, NSString *, BOOL);

static NSColor *accentColor(id cls, SEL cmd)
{
    static NSMutableSet *kept;   // Programme behalten Systemfarben, ohne sie festzuhalten
    NSColor *c = CLAccent();

    @synchronized (cls) {
        if (kept == nil)
            kept = [[NSMutableSet alloc] init];
        [kept addObject:c];
    }
    return c;
}

static NSColor *namedColor(id cls, SEL cmd, NSString *name, BOOL darkMode)
{
    static NSDictionary *kinds;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        kinds = [@{ @"selectedTextBackgroundColor": @1, @"selectedControlColor": @1, @"keyboardFocusIndicatorColor": @2,
                    @"alternateSelectedControlColor": @3, @"selectedContentBackgroundColor": @3 } retain];
    });
    switch ([kinds[name] intValue]) {
    case 1: {   // deckend, sonst stanzt NSRectFill ein Loch in das Fenster
        NSColor *a = [CLAccent() colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
        CGFloat t = darkMode ? .56 : .30, r = darkMode ? .145 : 1, g = darkMode ? .14 : 1, b = darkMode ? .16 : 1;

        return [NSColor colorWithCalibratedRed:r + ([a redComponent] - r) * t green:g + ([a greenComponent] - g) * t
                                          blue:b + ([a blueComponent] - b) * t alpha:1];
    }
    case 2: return [CLAccent() colorWithAlphaComponent:.5];
    case 3: return CLAccent();
    }
    return systemColor(cls, cmd, name, darkMode);
}

// Die Eingabemarke in Feldern ohne eigenen Grund. PDs NSTextView löscht sie in der Blinkpause, indem es ihren Streifen mit der
// Hintergrundfarbe füllt; ist die durchsichtig, blieb ein schwarzer Strich. Hier zeichnet sich der Streifen stattdessen neu
static void (*caretDraw)(id, SEL, NSRect, NSColor *, BOOL);
static void (*caretBlink)(id, SEL, BOOL);

static BOOL seeThrough(NSTextView *v)
{
    return ![v drawsBackground] || [[v backgroundColor] alphaComponent] < 1;
}

static void drawCaret(NSTextView *self, SEL _cmd, NSRect r, NSColor *color, BOOL on)
{
    if (!seeThrough(self)) {
        caretDraw(self, _cmd, r, color, on);
    } else if (on && !NSIsEmptyRect(r)) {
        [color setFill];
        NSRectFillUsingOperation(NSMakeRect(round(r.origin.x), round(r.origin.y), r.size.width, r.size.height), NSCompositeSourceOver);
    }
}

static void blinkCaret(NSTextView *self, SEL _cmd, BOOL on)
{
    Ivar state = class_getInstanceVariable([NSTextView class], "_insertionPointOn"), where = class_getInstanceVariable([NSTextView class], "_insertionPointRect");

    if (state == NULL || where == NULL || !seeThrough(self)) {
        caretBlink(self, _cmd, on);
        return;
    }
    *(BOOL *)((char *)self + ivar_getOffset(state)) = on;
    [self setNeedsDisplayInRect:NSInsetRect(*(NSRect *)((char *)self + ivar_getOffset(where)), -1, -1)];
}

// Reiner Text hat die Farbe seiner Ansicht. PDs NSTextView (v2026.12) vergisst sie bei den Schreibattributen: Getipptes war immer schwarz,
// auch auf dunklem Grund. Neuere Fassungen setzen sie selbst, dann ist hier nichts mehr zu tun
static void (*typingUpdate)(id, SEL), (*textColorSet)(id, SEL, NSColor *);

static void inkForTyping(NSTextView *v)
{
    NSDictionary *have = [v typingAttributes];
    NSColor *c = [v textColor];

    if (c == nil || ([v isRichText] && [[v textStorage] length] != 0) || [have[NSForegroundColorAttributeName] isEqual:c])
        return;
    NSMutableDictionary *want = have != nil ? [[have mutableCopy] autorelease] : [NSMutableDictionary dictionary];
    want[NSForegroundColorAttributeName] = c;
    [v setTypingAttributes:want];
}

static void updateTyping(id self, SEL cmd)
{
    typingUpdate(self, cmd);
    inkForTyping(self);
}

static void setTextColor(id self, SEL cmd, NSColor *c)
{
    textColorSet(self, cmd, c);
    inkForTyping(self);
}

#pragma mark Textfelder

// Text in Feldern sitzt mittig. PD rechnet mit 22 Punkt hohen Feldern und setzt den Feldeditor einen Punkt höher als den gezeichneten Text
static NSRect (*fieldValue)(id, SEL, NSRect, BOOL);
static void (*fieldEdit)(id, SEL, NSRect, NSView *, NSText *, id, NSEvent *);
static void (*fieldSelect)(id, SEL, NSRect, NSView *, NSText *, id, int, int);
static NSView *forEditor;   // Feld, für dessen Editor gerade gefragt wird

static NSRect centredValue(NSTextFieldCell *cell, SEL cmd, NSRect r, BOOL down)
{
    NSRect v = fieldValue(cell, cmd, r, down);
    NSFont *f = [cell font] ?: [NSFont systemFontOfSize:13];
    CGFloat line = [f ascender] - [f descender], top = floor((NSHeight(r) - line) / 2 + .5) - 1;
    BOOL editor = forEditor != nil;

    if (editor)
        down = [forEditor isFlipped];   // vor dem ersten Zeichnen kennt die Zelle ihre Ansicht noch nicht
    forEditor = nil;   // gilt nur für die erste Frage: danach läuft beim Anklicken die Mausverfolgung mitsamt Zeichnen
    if ((![cell isBezeled] && ![cell isBordered]) || top < 1 || ([cell wraps] && NSHeight(r) >= 2 * line + 6))
        return v;
    if (editor)
        top += 1;
    v.size.height = NSHeight(r) - top - 1;
    v.origin.y = NSMinY(r) + (down ? top : 1);
    if (NSWidth(v) > 40)   // Luft zum Rand
        v = NSInsetRect(v, 3, 0);
    return v;
}

static void editField(id self, SEL cmd, NSRect r, NSView *v, NSText *editor, id delegate, NSEvent *e)
{
    forEditor = v;
    fieldEdit(self, cmd, r, v, editor, delegate, e);
    forEditor = nil;
}

static void selectField(id self, SEL cmd, NSRect r, NSView *v, NSText *editor, id delegate, int from, int count)
{
    forEditor = v;
    fieldSelect(self, cmd, r, v, editor, delegate, from, count);
    forEditor = nil;
}

// Klick im Dock auf ein Programm, dessen Fenster alle minimiert sind: das zuletzt minimierte kommt zurück. PDs _reopen macht dann
// ein neues Fenster auf.
static void (*reopenApp)(id, SEL);
static void reopen(NSApplication *app, SEL cmd)
{
    NSWindow *last = nil;
    id delegate = [app delegate];

    for (NSWindow *w in [app windows]) {
        if ([w isKindOfClass:[NSPanel class]])
            continue;
        if ([w isMiniaturized]) {
            last = w;
        } else if ([w isVisible]) {
            last = nil;
            break;
        }
    }
    if (last == nil || [app isHidden])
        return reopenApp(app, cmd);
    [app activateIgnoringOtherApps:YES];
    if (![delegate respondsToSelector:@selector(applicationShouldHandleReopen:hasVisibleWindows:)] ||
        [delegate applicationShouldHandleReopen:app hasVisibleWindows:NO])
        [last deminiaturize:nil];
}

// Verlässt der Zeiger ein Fenster, reicht PDs Fenster das nur an die View unter dem letzten Punkt weiter. Die verfolgten Bereiche
// gelten danach weiter als betreten, und beim nächsten Mal kommt kein mouseEntered: mehr (das ausgeblendete Dock blieb weg).
// Bereiche für die Zeigerform und Hinweise bleiben, wie sie sind: dort stellt die nächste Bewegung den Pfeil wieder her
@interface NSTrackingArea (CLInside)
- (BOOL)_mouseInside;
- (void)_setMouseInside:(BOOL)inside;
- (BOOL)_isToolTip;
@end

static void (*sendToWindow)(id, SEL, NSEvent *);

// Kopieren und Ausschneiden im Kennwortfeld: der Text bleibt dort
static void keepSecret(id self, SEL cmd, id sender)
{
    NSBeep();
}

static void windowEvent(NSWindow *self, SEL cmd, NSEvent *event)
{
    NSMutableArray *list = nil;
    id hit;

    // ⌘-Tasten, die kein Menü genommen hat: im Textfeld wirken sie trotzdem (Dialoge, Programme ohne „Bearbeiten“) und schreiben nie ein Zeichen
    if ([event type] == NSKeyDown && ([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask | NSAlternateKeyMask)) == NSCommandKeyMask &&
        [[self firstResponder] isKindOfClass:[NSText class]]) {
        NSString *key = [[event charactersIgnoringModifiers] lowercaseString];
        BOOL shift = ([event modifierFlags] & NSShiftKeyMask) != 0;
        SEL action = [key isEqualToString:@"a"] ? @selector(selectAll:) : [key isEqualToString:@"c"] ? @selector(copy:) :
                     [key isEqualToString:@"x"] ? @selector(cut:) : [key isEqualToString:@"v"] ? @selector(paste:) :
                     [key isEqualToString:@"z"] ? (shift ? @selector(redo:) : @selector(undo:)) : NULL;

        if (action != NULL)
            [NSApp sendAction:action to:nil from:self];
        if (action != NULL || ([key length] == 1 && [key characterAtIndex:0] >= 0x20 && [key characterAtIndex:0] < 0x7f))
            return;
    }
    // ⇧Tab kennt PDs Textsystem nicht: zurück zum vorigen Feld
    if ([event type] == NSKeyDown && [[self firstResponder] isKindOfClass:[NSTextView class]] && [(NSTextView *)[self firstResponder] isFieldEditor] &&
        ([[event characters] isEqualToString:@"\x19"] || (([event modifierFlags] & NSShiftKeyMask) && [[event characters] isEqualToString:@"\t"]))) {
        [[self firstResponder] doCommandBySelector:@selector(insertBacktab:)];
        return;
    }
    if ([event type] != NSMouseExited) {
        sendToWindow(self, cmd, event);
        return;
    }
    [self retain];
    hit = [[[[self contentView] superview] hitTest:[event locationInWindow]] retain];
    sendToWindow(self, cmd, event);
    // erst jetzt lesen, und vor jeder Meldung noch einmal: wer das Verlassen erfährt, darf Bereiche entfernen oder das Fenster schließen
    object_getInstanceVariable(self, "_trackingAreas", (void **)&list);
    for (NSTrackingArea *area in [NSArray arrayWithArray:list]) {
        object_getInstanceVariable(self, "_trackingAreas", (void **)&list);
        if ([list indexOfObjectIdenticalTo:area] == NSNotFound)
            continue;
        if ([area _isToolTip] || ([area options] & NSTrackingCursorUpdate) || ![area _mouseInside])
            continue;
        [area _setMouseInside:NO];
        if (([area options] & NSTrackingMouseEnteredAndExited) && [area owner] != hit && [[area owner] respondsToSelector:@selector(mouseExited:)])
            [[area owner] mouseExited:event];
    }
    [hit release];
    [self release];
}

// Was ein Block aus dem Hintergrund ändert (geladene Daten, ein Fortschritt), zeichnet PD erst nach dem nächsten Ereignis:
// die Seite bliebe leer, bis sich die Maus bewegt. Der Durchlauf danach holt es nach; ist schon gezeichnet, kostet er nichts
static void (*viewsNeed)(id, SEL, BOOL);
static BOOL repaintPending;

static void viewsNeedDisplay(NSWindow *self, SEL cmd, BOOL flag)
{
    viewsNeed(self, cmd, flag);
    if (!flag || repaintPending || ![NSThread isMainThread])
        return;
    repaintPending = YES;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        repaintPending = NO;
        for (NSWindow *w in [NSArray arrayWithArray:[NSApp windows]])
            if ([w isVisible])
                [w displayIfNeeded];
    });
}

// Untermenüs wie auf dem Mac (an macOS 27 nachgemessen): sie überlappen ihr Menü um 5 Punkte, und ihre erste Zeile liegt auf Höhe der
// gewählten. Sie öffnen rechts; nur wenn sie dort nicht auf den Bildschirm passen, links. Das entscheidet jede Ebene für sich und darf
// ältere Menüs verdecken. Nach unten bleiben sie ganz im Bild
static void (*submenuOpen)(id, SEL, NSInteger);
static void (*frontOrder)(id, SEL, id);
static NSMenuView *openingMenu;
static NSInteger openingIndex;

static void openSubmenu(NSMenuView *self, SEL cmd, NSInteger index)
{
    NSMenuView *before = openingMenu;
    NSInteger beforeIndex = openingIndex;

    openingMenu = self, openingIndex = index;
    submenuOpen(self, cmd, index);
    openingMenu = before, openingIndex = beforeIndex;
}

static void orderToFront(NSWindow *self, SEL cmd, id sender)
{
    if (openingMenu != nil && self != [openingMenu window] && [self level] == NSPopUpMenuWindowLevel) {
        const CGFloat pad = MENU_SHADOW, over = 5;
        NSWindow *from = [openingMenu window];
        NSRect screen = [([from screen] ?: [NSScreen mainScreen]) visibleFrame], frame = [self frame];
        NSRect parent = NSInsetRect([from frame], pad, pad);
        CGFloat wide = NSWidth(frame) - 2 * pad, x = NSMinX(frame) + pad;
        Ivar bar = class_getInstanceVariable([openingMenu class], "_horizontal");
        id view = [[[self contentView] subviews] lastObject];

        // unter der Menüleiste bleibt der Platz, den PD wählt
        if (bar == NULL || !*((BOOL *)((char *)openingMenu + ivar_getOffset(bar)))) {
            NSRect row = [openingMenu convertRect:[openingMenu rectOfItemAtIndex:openingIndex] toView:nil];

            x = NSMaxX(parent) - over;
            if (x + wide > NSMaxX(screen) && NSMinX(parent) + over - wide >= NSMinX(screen))
                x = NSMinX(parent) + over - wide;
            if ([view respondsToSelector:@selector(rectOfItemAtIndex:)]) {
                NSRect first = [view rectOfItemAtIndex:0];
                CGFloat above = [view isFlipped] ? NSMinY(first) : NSHeight([view frame]) - NSMaxY(first);

                frame.origin.y = [from convertBaseToScreen:NSMakePoint(0, NSMaxY(row))].y + above - NSHeight(frame);
            }
        }
        frame.origin.x = MAX(MIN(x, NSMaxX(screen) - wide), NSMinX(screen)) - pad;
        frame.origin.y = MIN(frame.origin.y, NSMaxY(screen) + pad - NSHeight(frame));
        frame.origin.y = MAX(frame.origin.y, NSMinY(screen) + over - pad);
        if (!NSEqualPoints(frame.origin, [self frame].origin))
            [self setFrameOrigin:frame.origin];
        openingMenu = nil;
    }
    frontOrder(self, cmd, sender);
}

// "Beenden" aus dem Dock und vor Neustart oder Abmelden (Dock/main.m, MenuBar/EndSession.m): wie der Eintrag im Menü des Programms, es
// darf also nach dem Sichern fragen. Jedes Programm hört auf seinen eigenen Namen, die anderen weckt das nicht
static void listenForQuit(void)
{
    char name[64];
    int token;

    snprintf(name, sizeof(name), "org.clokeos.app.quit.%d", getpid());
    notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(int t) { [NSApp terminate:nil]; });
}

@implementation CLThemeRenderer

+ (void)load
{
    if (NSClassFromString(@"NSInterfaceTheme") == Nil)   // auf dem Mac (Probe des Themas) bleibt alles, wie es ist
        return;
    listenForQuit();
    itemDraw = (void *)drawMenuItem;
    menuDraw = (void *)swap(@"NSMenuView", @"drawRect:", (IMP)drawMenu);
    swap(@"NSMenuView", @"_drawMenuItem:inRect:selected:", (IMP)drawMenuItem);
    sendToWindow = (void *)swap(@"NSWindow", @"sendEvent:", (IMP)windowEvent);
    class_addMethod(NSClassFromString(@"NSSecureTextView"), @selector(copy:), (IMP)keepSecret, "v@:@");
    class_addMethod(NSClassFromString(@"NSSecureTextView"), @selector(cut:), (IMP)keepSecret, "v@:@");
    viewsNeed = (void *)swap(@"NSWindow", @"setViewsNeedDisplay:", (IMP)viewsNeedDisplay);
    submenuOpen = (void *)swap(@"NSMenuView", @"openSubmenuAtIndex:", (IMP)openSubmenu);
    frontOrder = (void *)swap(@"NSWindow", @"orderFront:", (IMP)orderToFront);
    blurSet = (void *)swap(@"NSWindow", @"_setBackgroundBlurInset:radius:", (IMP)setBlur);
    partDraw = (void *)swap(@"NSInterfaceTheme", @"drawPartNamed:inRect:", (IMP)drawNamedPart);
    swap(@"NSSwitch", @"drawRect:", (IMP)drawSwitch);
    swap(@"NSGlassEffectView", @"drawRect:", (IMP)drawGlassView);
    swap(@"NSVisualEffectView", @"_materialColor", (IMP)materialColor);
    barDraw = (void *)swap(@"NSToolbarView", @"drawRect:", (IMP)drawToolbar);
    swap(@"NSToolbarItemView", @"drawRect:", (IMP)drawToolbarItem);
    labelDraw = (void *)swap(@"NSString", @"_clipAndDrawInRect:withAttributes:", (IMP)drawLabel);
    swap(@"O2Font_freetype", @"coveredCharacterSet", (IMP)coveredSet);
    gradientAngle = (void *)swap(@"NSGradient", @"drawInRect:angle:", (IMP)gradientInRect);
    swapClass(@"NSColor", @"controlAccentColor", (IMP)accentColor);
    systemColor = (void *)swapClass(@"NSColor", @"_systemColorNamed:dark:", (IMP)namedColor);
    typingUpdate = (void *)swap(@"NSTextView", @"_updateTypingAttributes", (IMP)updateTyping);
    textColorSet = (void *)swap(@"NSTextView", @"setTextColor:", (IMP)setTextColor);
    caretDraw = (void *)swap(@"NSTextView", @"drawInsertionPointInRect:color:turnedOn:", (IMP)drawCaret);
    caretBlink = (void *)swap(@"NSTextView", @"_displayInsertionPointWithState:", (IMP)blinkCaret);
    fieldValue = (void *)swap(@"NSTextFieldCell", @"_valueRectForBounds:flipped:", (IMP)centredValue);
    fieldEdit = (void *)swap(@"NSTextFieldCell", @"editWithFrame:inView:editor:delegate:event:", (IMP)editField);
    fieldSelect = (void *)swap(@"NSTextFieldCell", @"selectWithFrame:inView:editor:delegate:start:length:", (IMP)selectField);
    themeIcon = (void *)swap(@"NSInterfaceTheme", @"iconNamed:", (IMP)iconNamed);
    reopenApp = (void *)swap(@"NSApplication", @"_reopen", (IMP)reopen);
    swap(@"NSWorkspace", @"iconForFile:", (IMP)iconForFile);
    swap(@"NSWorkspace", @"iconForFileType:", (IMP)iconForType);
    // Akzentfarbe, Glas oder Symbolstil gewechselt: offene Fenster neu zeichnen
    CLLookObserve(^{
        for (NSWindow *w in [NSApp windows])
            [[w contentView] setNeedsDisplay:YES];
    });
}

- (BOOL)drawPart:(NSString *)name state:(NSString *)state inRect:(NSRect)rect context:(NSDictionary *)context
{
    CGFloat w = NSWidth(rect), h = NSHeight(rect);

    dark = [context[@"dark"] boolValue];
    flipped = [context[@"flipped"] boolValue];
    box = rect;
    if (w < 1 || h < 1)
        return NO;

    // Knöpfe
    if ([name isEqualToString:@"pushButton"])
        return button(from(1, 0, w - 2, h - 1), state, h > 30 ? 12 : -1), YES;
    if ([name isEqualToString:@"pushButtonNormal"] || [name isEqualToString:@"pushButtonHighlighted"] || [name isEqualToString:@"pushButtonPressed"])
        return button(rect, [name hasSuffix:@"Pressed"] ? @"pressed" : nil, h > 30 ? 12 : -1), YES;
    if ([name isEqualToString:@"texturedRoundedButton"] || [name isEqualToString:@"texturedSquareButton"] || [name isEqualToString:@"bezel16"]) {
        if (has(state, @"on"))
            return CLDrawGlass(rect, -1, CLGlassRegular, [CLAccent() colorWithAlphaComponent:.30], flags(state), nil), YES;
        return button(rect, state, -1), YES;
    }
    if ([name isEqualToString:@"smallSquareButton"] || [name isEqualToString:@"shadowlessSquareButton"])
        return button(rect, state, MIN(7, h / 3)), YES;
    if ([name isEqualToString:@"circularButton"] || [name isEqualToString:@"helpButton"]) {
        CGFloat d = MIN(w, h);
        button(from(floor((w - d) / 2), floor((h - d) / 2), d, d), state, -1);
        return ![name isEqualToString:@"helpButton"] || YES;
    }
    if ([name isEqualToString:@"recessedButton"]) {
        if (has(state, @"on") || has(state, @"pressed"))
            fill(rect, h, ink(.12, .18));
        return YES;
    }
    if ([name isEqualToString:@"roundRectButton"] || [name isEqualToString:@"inlineButton"])
        return fill(rect, h, has(state, @"pressed") ? ink(.16, .24) : ink(.07, .12)), YES;

    // Wahl
    if ([name isEqualToString:@"checkBox"])
        return toggle(state, NO), YES;
    if ([name isEqualToString:@"radioButton"])
        return toggle(state, YES), YES;
    if ([name isEqualToString:@"popUpArrows"] || [name isEqualToString:@"comboBoxArrow"]) {
        NSColor *c = ink(has(state, @"disabled") ? .25 : .62, has(state, @"disabled") ? .3 : .78);
        if ([name isEqualToString:@"popUpArrows"]) {
            chevron(w / 2, h / 2 - 3.6, 6, 3, YES, 1.5, c);
            chevron(w / 2, h / 2 + 3.6, 6, 3, NO, 1.5, c);
        } else {
            chevron(w / 2, h / 2 + .5, 7, 3.6, NO, 1.6, c);
        }
        return YES;
    }
    if ([name isEqualToString:@"stepper"])
        return stepper(state), YES;
    if ([name isEqualToString:@"segmentTrack"])
        return fill(rect, h, ink(.07, .11)), YES;
    if ([name isEqualToString:@"segmentSelected"]) {
        CLDrawGlass(rect, -1, CLGlassRegular, dark ? [NSColor colorWithCalibratedWhite:.46 alpha:.9] : [NSColor colorWithCalibratedWhite:1 alpha:.95], flags(state), nil);
        return YES;
    }
    if ([name isEqualToString:@"segmentDivider"])
        return fill(from(0, h * .28, 1, h * .44), 0, ink(.10, .15)), YES;

    // Felder und Werte
    static NSRect field;   // das zuletzt gezeichnete Textfeld, sein Ring kommt gleich danach
    if ([name isEqualToString:@"textField"] || [name isEqualToString:@"datePicker"]) {
        field = rect;
        if ([name isEqualToString:@"datePicker"])   // PD meldet hier immer "hell"
            dark = darkNow();
        return CLDrawGlass(rect, MIN(7, h / 2), CLGlassField, nil, flags(state) | CLFlat, nil), YES;
    }
    if ([name isEqualToString:@"progressTrack"])
        return fill(rect, h, ink(.09, .13)), YES;
    if ([name isEqualToString:@"progressFill"] || [name isEqualToString:@"sliderFill"]) {
        BOOL dim = has(state, @"inactive");
        fill(rect, MIN(w, h), dim ? ink(.24, .34) : [CLAccent() colorWithAlphaComponent:has(state, @"disabled") ? .4 : 1]);
        return YES;
    }
    if ([name isEqualToString:@"sliderTrack"])
        return fill(rect, MIN(w, h), ink(has(state, @"disabled") ? .06 : .10, .14)), YES;
    if ([name isEqualToString:@"sliderKnob"])
        return knob(state, h > w), YES;

    // Flächen
    if ([name isEqualToString:@"box"])
        return fill(rect, 12, ink(.035, .055)), YES;
    if ([name isEqualToString:@"focusRing"] && NSEqualRects(NSInsetRect(rect, 3, 3), field)) {
        // innen am Rand: außen schneidet die Ansicht des Feldes den Ring ab
        NSRect in = NSInsetRect(field, 1, 1);
        CGFloat r = MIN(7, NSHeight(field) / 2) - 1;
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:in xRadius:r yRadius:r];
        [[CLAccent() colorWithAlphaComponent:.85] setStroke];
        [p setLineWidth:2];
        [p stroke];
        return YES;
    }
    if ([name isEqualToString:@"focusRing"]) {
        CGFloat r = h <= 44 ? MIN(10, h / 2) : 12;
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 1.5, 1.5) xRadius:r - 1.5 yRadius:r - 1.5];
        [[CLAccent() colorWithAlphaComponent:.55] setStroke];
        [p setLineWidth:3];
        [p stroke];
        return YES;
    }
    if ([name isEqualToString:@"tableHeader"]) {
        [[NSColor controlBackgroundColor] setFill];
        NSRectFill(rect);
        if (has(state, @"pressed"))
            fill(rect, 0, ink(.06, .08));
        fill(from(0, h - 1, w, 1), 0, ink(.08, .11));
        fill(from(w - 1, h * .25, 1, h * .5), 0, ink(.08, .11));
        return YES;
    }
    if ([name isEqualToString:@"tableSelection"] || [name isEqualToString:@"sidebarSelection"]) {
        BOOL wide = w > 80, side = [name isEqualToString:@"sidebarSelection"];   // Tabellen beginnen ihren Text am Rand, Seitenleisten rücken ihn ein
        fill(wide && side ? NSInsetRect(rect, 5, 0) : rect, wide ? (side ? 8 : 6) : 0, has(state, @"inactive") ? ink(.10, .16) : CLAccent());
        return YES;
    }

    // Rollbalken: eine schlanke Kapsel, keine abgesetzte Bahn
    if ([name isEqualToString:@"overlayScrollerKnob"] || [name isEqualToString:@"scrollBarKnob"]) {
        BOOL over = [name isEqualToString:@"overlayScrollerKnob"], upright = [state hasPrefix:@"vertical"], bright = over ? has(state, @"light") : dark;
        CGFloat a = [context[@"alpha"] doubleValue] * (has(state, @"pressed") ? .58 : .40), thick = over ? MIN(w, h) - 2 : 7;
        NSRect r = upright ? NSMakeRect(NSMidX(rect) - thick / 2, NSMinY(rect) + 2, thick, h - 4) : NSMakeRect(NSMinX(rect) + 2, NSMidY(rect) - thick / 2, w - 4, thick);
        fill(r, thick, [NSColor colorWithCalibratedWhite:bright ? 1 : 0 alpha:a]);
        return YES;
    }
    if ([name isEqualToString:@"overlayScrollerTrack"])
        return fill(NSInsetRect(rect, 1, 1), MIN(w, h), [ink(.05, .08) colorWithAlphaComponent:(dark ? .08 : .05) * [context[@"alpha"] doubleValue]]), YES;
    if ([name isEqualToString:@"scrollBarTrack"]) {   // deckend, der Rollbalken steht hier neben dem Inhalt
        [[NSColor controlBackgroundColor] setFill];
        NSRectFill(rect);
        return YES;
    }
    if ([name isEqualToString:@"disclosure"]) {
        NSColor *c = ink(has(state, @"disabled") ? .25 : .6, has(state, @"disabled") ? .3 : .75);
        if (has(state, @"open"))
            chevron(w / 2, h / 2, 8, 4, NO, 1.7, c);
        else {
            CGFloat p[] = { w / 2 - 2, h / 2 - 4, w / 2 + 2, h / 2, w / 2 - 2, h / 2 + 4 };
            line(p, 3, 1.7, c);
        }
        return YES;
    }
    if ([name isEqualToString:@"colorWell"]) {
        CLDrawGlass(rect, MIN(9, h / 2), CLGlassRegular, nil, flags(state), nil);
        if (has(state, @"active")) {
            NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 1, 1) xRadius:MIN(8, h / 2 - 1) yRadius:MIN(8, h / 2 - 1)];
            [CLAccent() setStroke];
            [p setLineWidth:2];
            [p stroke];
        }
        return YES;
    }

    // Menüs
    if ([name isEqualToString:@"menuWindowBackground"])
        return panel(rect, 12, dark ? .74 : .72), YES;
    if ([name isEqualToString:@"menuSelection"])
        return fill(rect, 7, CLAccent()), YES;
    if ([name isEqualToString:@"menuBarItemSelected"])
        return fill(NSInsetRect(rect, 0, 2), 7, ink(.12, .18)), YES;

    // Fenster
    if ([name isEqualToString:@"windowClose"] || [name isEqualToString:@"windowMinimize"] || [name isEqualToString:@"windowZoom"])
        return light(name, state), YES;
    return NO;
}

@end
