/* Erscheinungsbild (NSAppearance) für Cocotrons AppKit: hell oder dunkel, für das Programm, einzelne Fenster und Ansichten.
 *
 * Cocotrons +[NSAppearance appearanceNamed:] war ein STUB (ein nicht initialisiertes Objekt ohne Namen), NSApplication/NSWindow kannten
 * appearance/effectiveAppearance nicht, und alle Systemfarben waren die der hellen Darstellung. Ein Programm, das sich dunkel stellt
 * ([NSApp setAppearance: [NSAppearance appearanceNamed: NSAppearanceNameDarkAqua]], Logic Pro), bekam so weiße Tabellenzeilen und
 * schwarze Standardschrift unter seine eigene helle Schrift.
 *
 *   NSAppearance: appearanceNamed: (je Name ein Objekt), name, currentAppearance/setCurrentAppearance:, currentDrawingAppearance,
 *                 bestMatchFromAppearancesWithNames:, performAsCurrentDrawingAppearance:, allowsVibrancy (NO)
 *   NSApplication, NSWindow, NSView: appearance, setAppearance:, effectiveAppearance (eigenes, sonst das der Oberansicht, des Fensters, des
 *                 Programms, des Systems); Änderungen melden KVO (effectiveAppearance) und viewDidChangeEffectiveAppearance und zeichnen neu
 *   System: hell/dunkel wie bei macOS aus CLOKEOS_DARK (von CloakServer) bzw. AppleInterfaceStyle; wird die Einstellung umgeschaltet, folgen
 *           laufende Programme. Aqua/DarkAqua entscheiden selbst, eigene Erscheinungsbilder (initWithAppearanceNamed:bundle:, Logic Pros
 *           MALogicAppearance) folgen dem System
 *   NSColor: Systemfarben sind dynamisch, sie nehmen erst beim Benutzen den hellen oder dunklen Wert (am Mac mit macOS 27 gemessen, Test colt);
 *            beim Zeichnen gilt das Erscheinungsbild der Ansicht (NSView.m.sed). Ebenso colorWithName:dynamicProvider:
 * Teil von AppKit selbst: stand früher in beiden Fenster-Backends; das zweite überschrieb die Methoden des ersten nur teilweise, und
 * [NSApp setAppearance:] wirkte nicht. Nicht: Vibrancy, Kontrast-Varianten, Akzentfarbe des Systems. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <fcntl.h>
#include <dispatch/dispatch.h>

static char k_name, k_app_appearance, k_win_appearance;
static NSMutableDictionary *g_named;
static id g_current;
static BOOL g_any_own;     /* hat je ein Fenster oder eine Ansicht ein eigenes Erscheinungsbild bekommen? */
static int g_sys_dark = -1;

static id ap_named(Class c, SEL s, NSString *name) {
    if (![name isKindOfClass: [NSString class]]) return nil;
    @synchronized([NSAppearance class]) {
        if (!g_named) g_named = [NSMutableDictionary new];
        id a = g_named[name];
        if (a == nil) {
            a = [[[NSAppearance alloc] init] autorelease];
            objc_setAssociatedObject(a, &k_name, name, OBJC_ASSOCIATION_COPY);
            g_named[name] = a;
        }
        return a;
    }
}
static id ap_name(id self, SEL s) { return objc_getAssociatedObject(self, &k_name) ?: NSAppearanceNameAqua; }
/* System hell/dunkel wie bei macOS: CLOKEOS_DARK (setzt CloakServer für Programme, die es startet, auch im Automatik-Modus), sonst
 * AppleInterfaceStyle = Dark in den globalen Einstellungen */
static BOOL system_dark(void) {
    if (g_sys_dark < 0) {
        const char *e = getenv("CLOKEOS_DARK");
        g_sys_dark = e && *e ? e[0] == '1' : [[[NSUserDefaults standardUserDefaults] stringForKey: @"AppleInterfaceStyle"] isEqualToString: @"Dark"];
    }
    return g_sys_dark;
}
/* Aqua-/DarkAqua-Namen entscheiden selbst; eigene Erscheinungsbilder eines Programms (z. B. aus einer .car-Datei) folgen dem System */
static BOOL ap_is_dark(id a) {
    NSString *n = a ? ap_name(a, NULL) : nil;
    if ([n rangeOfString: @"Dark"].location != NSNotFound) return YES;
    if ([n rangeOfString: @"Aqua"].location != NSNotFound || [n rangeOfString: @"Light"].location != NSNotFound) return NO;
    return system_dark();
}
static BOOL ap_dark_self(id self, SEL s) { return ap_is_dark(self); }
static id ap_init_named(id self, SEL s, NSString *name, NSBundle *bundle) {
    objc_setAssociatedObject(self, &k_name, name, OBJC_ASSOCIATION_COPY);
    return self;
}
static id ap_app_effective(void) {
    id a = NSApp ? objc_getAssociatedObject(NSApp, &k_app_appearance) : nil;
    return a ?: ap_named(Nil, NULL, system_dark() ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua);
}
static id ap_current(Class c, SEL s) { return g_current ?: ap_app_effective(); }
static void ap_set_current(Class c, SEL s, id a) { id old = g_current; g_current = [a retain]; [old release]; }
static id ap_best(id self, SEL s, NSArray *names) {
    NSString *mine = ap_name(self, NULL);
    if ([names containsObject: mine]) return mine;
    BOOL dark = ap_is_dark(self);
    NSString *std = dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    if ([names containsObject: std]) return std;
    /* Aqua und DarkAqua passen nur auf sich selbst (und eine helle Fassung nie auf eine dunkle); eigene suchen nach hell/dunkel */
    if ([mine isEqual: std]) return nil;
    for (NSString *n in names)
        if (([n rangeOfString: @"Dark"].location != NSNotFound) == dark) return n;
    return nil;
}
static void ap_perform(id self, SEL s, void (^block)(void)) {
    id old = [g_current retain];
    ap_set_current(Nil, NULL, self);
    @try { if (block) block(); }
    @finally { ap_set_current(Nil, NULL, old); [old release]; }
}
static BOOL ap_no(id self, SEL s) { return NO; }

/* --- Programm, Fenster, Ansichten --------------------------------------------------------------------------------------------------- */

@interface NSView (ClkErscheinungsbild)
- (id) appearance;
- (void) viewDidChangeEffectiveAppearance;
@end

static id app_appearance(id self, SEL s) { return objc_getAssociatedObject(self, &k_app_appearance); }
static id app_effective(id self, SEL s) { return ap_app_effective(); }
static id win_appearance(id self, SEL s) { return objc_getAssociatedObject(self, &k_win_appearance); }
static id win_effective(id self, SEL s) { return win_appearance(self, s) ?: ap_app_effective(); }
static id view_effective(NSView *self, SEL s) {
    if (g_any_own)
        for (NSView *v = self; v != nil; v = [v superview]) {
            id a = [v appearance];
            if (a) return a;
        }
    return [self window] ? win_effective([self window], s) : ap_app_effective();
}

/* ein Zweig hat ein anderes Erscheinungsbild; Teile mit eigenem bleiben, wie sie sind */
static void views_changed(NSView *v, BOOL top) {
    if (v == nil || (!top && [v appearance] != nil)) return;
    [v willChangeValueForKey: @"effectiveAppearance"];
    [v didChangeValueForKey: @"effectiveAppearance"];
    id old = [g_current retain];
    ap_set_current(Nil, NULL, view_effective(v, NULL));
    [v viewDidChangeEffectiveAppearance];
    ap_set_current(Nil, NULL, old);
    [old release];
    [v setNeedsDisplay: YES];
    for (NSView *c in [[[v subviews] copy] autorelease]) views_changed(c, NO);
}
static void window_changed(NSWindow *w) {
    [w willChangeValueForKey: @"effectiveAppearance"];
    [w didChangeValueForKey: @"effectiveAppearance"];
    NSView *root = [w contentView];
    while ([root superview] != nil) root = [root superview];
    views_changed(root, NO);
}
static void windows_changed(BOOL own_too) {
    for (NSWindow *w in [[[NSApp windows] copy] autorelease])
        if (win_appearance(w, NULL) == nil || own_too) window_changed(w);
}

static void app_set_appearance(id self, SEL s, id a) {
    id old = ap_app_effective(), new = a ?: ap_named(Nil, NULL, system_dark() ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua);
    if (old == new) {
        objc_setAssociatedObject(self, &k_app_appearance, a, OBJC_ASSOCIATION_RETAIN);
        return;
    }
    [self willChangeValueForKey: @"effectiveAppearance"];
    objc_setAssociatedObject(self, &k_app_appearance, a, OBJC_ASSOCIATION_RETAIN);
    [self didChangeValueForKey: @"effectiveAppearance"];
    windows_changed(NO);
}
static void win_set_appearance(id self, SEL s, id a) {
    id old = win_effective(self, NULL);
    if (a) g_any_own = YES;
    objc_setAssociatedObject(self, &k_win_appearance, a, OBJC_ASSOCIATION_RETAIN);
    if (old != win_effective(self, NULL)) window_changed(self);
}
static IMP o_view_set;
static void view_set_appearance(NSView *self, SEL s, id a) {
    id old = view_effective(self, NULL);
    if (a) g_any_own = YES;
    ((void (*)(id, SEL, id)) o_view_set)(self, s, a);
    if (old != view_effective(self, NULL)) views_changed(self, YES);
}
static void view_did_change(id self, SEL s) {}

/* Beim Zeichnen gilt das Erscheinungsbild der Ansicht; Aufruf aus NSView.m.sed. Liefert das vorige, das ClkAppearancePop wieder einsetzt */
id ClkAppearancePush(NSView *v) {
    id old = g_current;
    g_current = g_any_own ? [view_effective(v, NULL) retain] : nil;
    return old;
}
void ClkAppearancePop(id old) {
    id now = g_current;
    g_current = old;
    [now release];
}

/* Umschalten in den Systemeinstellungen: das Einstellungsverzeichnis des Benutzers beobachten und .GlobalPreferences neu lesen (die Meldung
 * AppleInterfaceThemeChangedNotification kommt über verteilte Meldungen, die Darlings Foundation nicht zwischen Programmen austauscht) */
static void reread_system(void) {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences/.GlobalPreferences.plist"];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile: path];
    if (d == nil) return;   /* wird gerade geschrieben */
    int now = [[d objectForKey: @"AppleInterfaceStyle"] isEqual: @"Dark"];
    if (!now && [[d objectForKey: @"AppleInterfaceStyleSwitchesAutomatically"] boolValue]) return;
    if (now == system_dark()) return;
    BOOL follows = NSApp != nil && app_appearance(NSApp, NULL) == nil;
    if (follows) [NSApp willChangeValueForKey: @"effectiveAppearance"];
    g_sys_dark = now;
    if (follows) [NSApp didChangeValueForKey: @"effectiveAppearance"];
    windows_changed(YES);
}
static void watch_system(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef i) {
    static dispatch_source_t src;
    if (src != NULL) return;
    int fd = open([[NSHomeDirectory() stringByAppendingPathComponent: @"Library/Preferences"] fileSystemRepresentation], O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;
    system_dark();
    src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_ATTRIB, dispatch_get_main_queue());
    if (src == NULL) { close(fd); return; }
    dispatch_source_set_event_handler(src, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ @autoreleasepool { reread_system(); } });
    });
    dispatch_resume(src);
}

/* --- Farben ----------------------------------------------------------------------------------------------------------------------- */

static BOOL dark(void) { return ap_is_dark(g_current ?: ap_app_effective()); }
/* für NSGraphicsStyle (Knopfrahmen) und die Backends */
static BOOL ap_is_dark_now(Class c, SEL s) { return dark(); }

/* Farbe, die ihren Wert erst beim Benutzen bestimmt */
@interface ClkDynamicColor : NSColor {
    NSString *_name;
    NSColor *(^_provider)(NSAppearance *);
}
@end
@implementation ClkDynamicColor
- (id) initWithName: (NSString *) name provider: (NSColor *(^)(NSAppearance *)) p {
    _name = [name copy];
    _provider = [p copy];
    return self;
}
- (void) dealloc { [_name release]; [_provider release]; [super dealloc]; }
- (NSColor *) _res {
    NSColor *c = _provider(ap_current(Nil, NULL));
    for (int i = 0; i < 8 && object_getClass(c) == [ClkDynamicColor class]; i++) c = ((ClkDynamicColor *) c)->_provider(ap_current(Nil, NULL));
    return c;
}
- (NSColor *) _rgb { NSColor *c = [self _res]; return [c colorUsingColorSpaceName: NSCalibratedRGBColorSpace device: nil] ?: c; }
- (BOOL) isEqual: (id) o {
    return o == self || (object_getClass(o) == object_getClass(self) && _name != nil && [_name isEqual: ((ClkDynamicColor *) o)->_name]);
}
- (NSUInteger) hash { return _name ? [_name hash] : (NSUInteger) self >> 4; }
- (NSString *) description { return [NSString stringWithFormat: @"Catalog color: System %@", _name]; }
- (NSString *) colorSpaceName { return NSNamedColorSpace; }
- (NSString *) catalogNameComponent { return @"System"; }
- (NSString *) colorNameComponent { return _name; }
- (NSImage *) patternImage { return [[self _res] patternImage]; }
- (NSInteger) numberOfComponents { return [[self _rgb] numberOfComponents]; }
- (void) getComponents: (CGFloat *) c { [[self _rgb] getComponents: c]; }
- (void) getRed: (CGFloat *) r green: (CGFloat *) g blue: (CGFloat *) b alpha: (CGFloat *) a { [[self _rgb] getRed: r green: g blue: b alpha: a]; }
- (void) getHue: (CGFloat *) h saturation: (CGFloat *) s brightness: (CGFloat *) b alpha: (CGFloat *) a { [[self _rgb] getHue: h saturation: s brightness: b alpha: a]; }
- (void) getWhite: (CGFloat *) w alpha: (CGFloat *) a {
    NSColor *c = [self _res];
    [([c colorUsingColorSpaceName: NSCalibratedWhiteColorSpace device: nil] ?: c) getWhite: w alpha: a];
}
- (void) getCyan: (CGFloat *) c magenta: (CGFloat *) m yellow: (CGFloat *) y black: (CGFloat *) k alpha: (CGFloat *) a {
    NSColor *r = [self _res];
    [([r colorUsingColorSpaceName: NSDeviceCMYKColorSpace device: nil] ?: r) getCyan: c magenta: m yellow: y black: k alpha: a];
}
- (CGFloat) alphaComponent { return [[self _res] alphaComponent]; }
- (CGColorRef) CGColor { return (CGColorRef) [[(id) [[self _res] CGColor] retain] autorelease]; }
- (CGColorRef) CGColorRef { return [self CGColor]; }
- (void) setFill { [[self _res] setFill]; }
- (void) setStroke { [[self _res] setStroke]; }
- (NSColor *) colorUsingColorSpaceName: (NSString *) space device: (NSDictionary *) device {
    return space == nil || [space isEqualToString: NSNamedColorSpace] ? self : [[self _res] colorUsingColorSpaceName: space device: device];
}
- (NSColor *) colorWithAlphaComponent: (CGFloat) alpha {
    ClkDynamicColor *base = self;
    return [[[ClkDynamicColor alloc] initWithName: nil provider: ^NSColor *(NSAppearance *a) { return [[base _res] colorWithAlphaComponent: alpha]; }] autorelease];
}
@end

/* Systemfarben hell und dunkel, RRGGBBAA */
static const struct { const char *sel; uint32_t light, dark; } sys_colors[] = {
    { "textColor", 0x000000ff, 0xffffffff }, { "controlTextColor", 0x000000d8, 0xffffffd8 }, { "labelColor", 0x000000d8, 0xffffffd8 },
    { "secondaryLabelColor", 0x0000007f, 0xffffff8c }, { "tertiaryLabelColor", 0x00000042, 0xffffff3f },
    { "quaternaryLabelColor", 0x00000019, 0xffffff19 }, { "quinaryLabelColor", 0x0000000c, 0xffffff0c },
    { "disabledControlTextColor", 0x0000003f, 0xffffff3f }, { "headerTextColor", 0x000000d8, 0xffffffff },
    { "selectedTextColor", 0x000000ff, 0xffffffff }, { "selectedControlTextColor", 0x000000d8, 0xffffffd8 },
    { "alternateSelectedControlTextColor", 0xffffffff, 0xffffffff }, { "windowFrameTextColor", 0x000000d8, 0xffffffd8 },
    { "placeholderTextColor", 0x0000007f, 0xffffff8c }, { "windowBackgroundColor", 0xffffffff, 0x282828ff },
    { "controlBackgroundColor", 0xffffffff, 0x1e1e1eff }, { "textBackgroundColor", 0xffffffff, 0x1e1e1eff },
    { "underPageBackgroundColor", 0xf6f6f6ff, 0x282828ff }, { "controlColor", 0xffffffff, 0xffffff3f }, { "gridColor", 0xe6e6e6ff, 0x1a1a1aff }, { "_sourceListBackgroundColor", 0xf6f6f6cc, 0x2d2d2de5 },
    { "separatorColor", 0x00000019, 0xffffff19 }, { "systemFillColor", 0x00000019, 0xffffff19 }, { "secondarySystemFillColor", 0x00000014, 0xffffff14 },
    { "tertiarySystemFillColor", 0x0000000c, 0xffffff0c }, { "quaternarySystemFillColor", 0x00000007, 0xffffff07 },
    { "quinarySystemFillColor", 0x00000002, 0xffffff02 }, { "secondarySelectedControlColor", 0xdcdcdcff, 0x464646ff },
    { "unemphasizedSelectedContentBackgroundColor", 0xdcdcdcff, 0x464646ff }, { "unemphasizedSelectedTextBackgroundColor", 0xdcdcdcff, 0x464646ff },
    { "unemphasizedSelectedTextColor", 0x000000ff, 0xffffffff }, { "linkColor", 0x0068daff, 0x419cffff },
    { "findHighlightColor", 0xffff00ff, 0xffff00ff }, { "textInsertionPointColor", 0x007affff, 0x007affff },
    { "selectedMenuItemTextColor", 0xffffffff, 0xffffffff }, { "systemRedColor", 0xff383cff, 0xff4245ff },
    { "systemGreenColor", 0x34c759ff, 0x30d158ff }, { "systemBlueColor", 0x0088ffff, 0x0091ffff }, { "systemOrangeColor", 0xff8d28ff, 0xff9230ff },
    { "systemYellowColor", 0xffcc00ff, 0xffd600ff }, { "systemBrownColor", 0xac7f5eff, 0xb78a66ff }, { "systemPinkColor", 0xff2d55ff, 0xff375fff },
    { "systemPurpleColor", 0xcb30e0ff, 0xdb34f2ff }, { "systemGrayColor", 0x8e8e93ff, 0x98989dff }, { "systemTealColor", 0x00c3d0ff, 0x00d2e0ff },
    { "systemIndigoColor", 0x6155f5ff, 0x6d7cffff }, { "systemMintColor", 0x00c8b3ff, 0x00dac3ff }, { "systemCyanColor", 0x00c0e8ff, 0x3cd3feff },
    { "controlAccentColor", 0x007affff, 0x007affff }, { "selectedContentBackgroundColor", 0x0064e1ff, 0x0059d1ff },
    { "selectedTextBackgroundColor", 0xb3d7ffff, 0x3f638bff }, { "selectedControlColor", 0xb3d7ffff, 0x3f638bff },
    { "keyboardFocusIndicatorColor", 0x0067f47f, 0x1aa9ff7f }, { "alternateSelectedControlColor", 0x0064e1ff, 0x0059d1ff },
    { "headerColor", 0xaaaaaaff, 0x323232ff },
};
#define NSYS (sizeof sys_colors / sizeof *sys_colors)

static NSColor *rgba(uint32_t v) {
    return [NSColor colorWithCalibratedRed: (v >> 24) / 255.0 green: (v >> 16 & 255) / 255.0 blue: (v >> 8 & 255) / 255.0 alpha: (v & 255) / 255.0];
}
static NSColor *pair(NSString *name, uint32_t light, uint32_t dk) {
    NSColor *l = [rgba(light) retain], *d = [rgba(dk) retain];
    return [[ClkDynamicColor alloc] initWithName: name provider: ^NSColor *(NSAppearance *a) { return ap_is_dark(a) ? d : l; }];
}
/* Farben, die der Akzentfarbe des Benutzers folgen (wie pd26/theme/CLTheme.m): 1 Auswahl hinter Text, 2 Fokusring, 3 Auswahl, 4 die Akzentfarbe selbst */
extern NSColor *ClkAccentColor(void);
static int accent_kind(NSString *n) {
    static NSDictionary *k;
    if (k == nil) k = [@{ @"selectedTextBackgroundColor": @1, @"selectedControlColor": @1, @"keyboardFocusIndicatorColor": @2, @"alternateSelectedControlColor": @3,
                          @"selectedContentBackgroundColor": @3, @"controlAccentColor": @4, @"textInsertionPointColor": @4 } retain];
    return [k[n] intValue];
}
static NSColor *accent_pair(NSString *name) {
    int kind = accent_kind(name);
    return [[ClkDynamicColor alloc] initWithName: name provider: ^NSColor *(NSAppearance *a) {
        NSColor *c = ClkAccentColor();
        if (kind == 2) return [c colorWithAlphaComponent: .5];
        if (kind != 1) return c;
        /* deckend, sonst stanzt NSRectFill ein Loch in das Fenster */
        BOOL d = ap_is_dark(a);
        CGFloat t = d ? .56 : .30, base[3] = { d ? .145 : 1, d ? .14 : 1, d ? .16 : 1 }, v[3] = { [c redComponent], [c greenComponent], [c blueComponent] };
        for (int i = 0; i < 3; i++) v[i] = base[i] + (v[i] - base[i]) * t;
        return [NSColor colorWithCalibratedRed: v[0] green: v[1] blue: v[2] alpha: 1];
    }];
}
static id sys_color(SEL s) {
    static id cache[NSYS];
    for (size_t i = 0; i < NSYS; i++) {
        if (s != sel_registerName(sys_colors[i].sel)) continue;
        @synchronized([ClkDynamicColor class]) {
            NSString *name = [NSString stringWithUTF8String: sys_colors[i].sel];
            if (cache[i] == nil && accent_kind(name)) cache[i] = accent_pair(name);
            if (cache[i] == nil) cache[i] = pair([NSString stringWithUTF8String: sys_colors[i].sel], sys_colors[i].light, sys_colors[i].dark);
        }
        return cache[i];
    }
    return nil;
}
static id c_sys(Class c, SEL s) { return sys_color(s); }
static id c_with_name(Class c, SEL s, NSString *name, NSColor *(^p)(NSAppearance *)) {
    return p ? [[[ClkDynamicColor alloc] initWithName: name provider: p] autorelease] : nil;
}

/* Katalogfarben (Nib-Dateien, [NSColor colorWithCatalogName:@"System" …]) trugen immer den hellen Wert: schwarze Schrift in Logic Pros Startfenster */
static IMP o_cat2, o_cat3;
static id cat_color(NSString *cat, NSString *name) {
    return [cat isEqual: @"System"] && [name isKindOfClass: [NSString class]] ? sys_color(NSSelectorFromString(name)) : nil;
}
static id c_cat2(Class c, SEL s, id cat, id name) { return cat_color(cat, name) ?: ((id (*)(Class, SEL, id, id)) o_cat2)(c, s, cat, name); }
static id c_cat3(Class c, SEL s, id cat, id name, id color) {
    return cat_color(cat, name) ?: ((id (*)(Class, SEL, id, id, id)) o_cat3)(c, s, cat, name, color);
}

/* Wechselfarben von Tabellen; die zweite dunkle ist bei macOS Weiß mit 5 % über dem Tabellengrund, hier deckend */
static id c_alt(Class c, SEL s) {
    static NSArray *rows;
    if (rows == nil) rows = [[NSArray alloc] initWithObjects: pair(nil, 0xffffffff, 0x1e1e1eff), pair(nil, 0xf4f5f5ff, 0x292929ff), nil];
    return rows;
}

/* Popup-Knöpfe: Glaskörper mit Auf-/Ab-Pfeilen statt Cocotrons hellem Verlauf (im Dunkelmodus stand dort weißer Text auf weißem Feld) */
void ClkDrawPopUpBezel(NSPopUpButtonCell *c, NSRect f, NSRect arrows, NSView *v);   /* glass.m */
static void popup_bezel(id self, SEL s, NSRect frame, NSView *view) {
    NSRect a = ((NSRect (*)(id, SEL, NSRect)) objc_msgSend)(self, sel_registerName("_arrowRectForRect:"), frame);
    ClkDrawPopUpBezel(self, frame, a, view);
}

static IMP replace_method(Class meta, SEL s, IMP imp, const char *types) {
    IMP old = class_getMethodImplementation(meta, s);
    BOOL had = class_getInstanceMethod(meta, s) != NULL;
    class_replaceMethod(meta, s, imp, types);
    return had ? old : NULL;
}

/* objc_getClass statt [Klasse class]: letzteres würde beim Laden schon +initialize auslösen */
__attribute__((constructor)) static void clk_appearance_init(void) {
    Class A = objc_getClass("NSAppearance"), AM = object_getClass(A);
    replace_method(AM, @selector(appearanceNamed:), (IMP) ap_named, "@@:@");
    replace_method(A, @selector(name), (IMP) ap_name, "@@:");
    replace_method(AM, sel_registerName("_clokeIsDark"), (IMP) ap_is_dark_now, "c@:");
    replace_method(A, sel_registerName("_isDark"), (IMP) ap_dark_self, "c@:");
    replace_method(A, sel_registerName("initWithAppearanceNamed:bundle:"), (IMP) ap_init_named, "@@:@@");
    replace_method(AM, @selector(currentAppearance), (IMP) ap_current, "@@:");
    replace_method(AM, sel_registerName("currentDrawingAppearance"), (IMP) ap_current, "@@:");
    replace_method(AM, @selector(setCurrentAppearance:), (IMP) ap_set_current, "v@:@");
    replace_method(A, sel_registerName("bestMatchFromAppearancesWithNames:"), (IMP) ap_best, "@@:@");
    replace_method(A, sel_registerName("performAsCurrentDrawingAppearance:"), (IMP) ap_perform, "v@:@?");
    replace_method(A, sel_registerName("allowsVibrancy"), (IMP) ap_no, "c@:");

    Class P = objc_getClass("NSApplication"), W = objc_getClass("NSWindow"), V = objc_getClass("NSView");
    replace_method(P, @selector(appearance), (IMP) app_appearance, "@@:");
    replace_method(P, @selector(setAppearance:), (IMP) app_set_appearance, "v@:@");
    replace_method(P, @selector(effectiveAppearance), (IMP) app_effective, "@@:");
    replace_method(W, @selector(appearance), (IMP) win_appearance, "@@:");
    replace_method(W, @selector(setAppearance:), (IMP) win_set_appearance, "v@:@");
    replace_method(W, @selector(effectiveAppearance), (IMP) win_effective, "@@:");
    replace_method(V, @selector(effectiveAppearance), (IMP) view_effective, "@@:");
    replace_method(V, @selector(viewDidChangeEffectiveAppearance), (IMP) view_did_change, "v@:");
    o_view_set = replace_method(V, @selector(setAppearance:), (IMP) view_set_appearance, "v@:@");
    /* setAppearance: meldet nur den eigenen Schlüssel, effectiveAppearance melden die Funktionen oben selbst */
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), &k_name, watch_system, CFSTR("NSApplicationDidFinishLaunchingNotification"), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    Class CM = object_getClass(objc_getClass("NSColor")), KM = object_getClass(objc_getClass("NSColor_catalog"));
    for (size_t i = 0; i < NSYS; i++) replace_method(CM, sel_registerName(sys_colors[i].sel), (IMP) c_sys, "@@:");
    replace_method(CM, sel_registerName("colorWithName:dynamicProvider:"), (IMP) c_with_name, "@@:@@?");
    replace_method(CM, @selector(controlAlternatingRowBackgroundColors), (IMP) c_alt, "@@:");
    replace_method(CM, sel_registerName("alternatingContentBackgroundColors"), (IMP) c_alt, "@@:");
    o_cat2 = replace_method(KM, @selector(colorWithCatalogName:colorName:), (IMP) c_cat2, "@@:@@");
    o_cat3 = replace_method(KM, sel_registerName("colorWithCatalogName:colorName:color:"), (IMP) c_cat3, "@@:@@@");
    replace_method(objc_getClass("NSPopUpButtonCell"), @selector(drawBezelWithFrame:inView:), (IMP) popup_bezel, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}@");
}
