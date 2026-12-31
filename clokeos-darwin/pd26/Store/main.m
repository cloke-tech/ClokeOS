// ClokeOS App Store: Oberfläche für den Paketmanager cloke (macOS-, Linux-, Windows- und Android-Software)
// .apk-Dateien (Doppelklick in Fundus) installiert er nach einer Rückfrage mit Name und Unterzeichner (cloke info/install <datei>)
// iPhone & iPad = Apps aus Quellen im AltStore-Format (cloke catalog --os ios, cloke source); Apples App Store geht nicht, seine Apps sind verschlüsselt
// Entdecken = ClokeOS-App-Index (cloke catalog), Suche = alle Quellen (cloke search), Installiert = cloke list
#import <AppKit/AppKit.h>
#import "CLGlass.h"
#import "CLIcons.h"
#import "CLSymbols.h"
#import "clokerun.h"

static NSString *const kCloke = @"/usr/bin/cloke";

static NSColor *rgb(int r, int g, int b, CGFloat a) { return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a]; }
static BOOL dark(void) { return [[[NSUserDefaults standardUserDefaults] stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"]; }
static NSColor *ink(void) { return dark() ? rgb(0xf6, 0xf3, 0xfa, 1) : rgb(0x16, 0x13, 0x1e, 1); }
static NSColor *sub(void) { return dark() ? [NSColor colorWithCalibratedWhite:1 alpha:.62] : [NSColor colorWithCalibratedWhite:0 alpha:.55]; }
static NSColor *accent(void) { return [NSColor controlAccentColor]; }
// Akzentfarbe als Schrift: auf dunklem Grund heller, sonst ist sie kaum zu lesen
static NSColor *accentInk(void)
{
    NSColor *a = [accent() colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    CGFloat t = dark() ? .42 : 0;
    return [NSColor colorWithCalibratedRed:[a redComponent] + (1 - [a redComponent]) * t green:[a greenComponent] + (1 - [a greenComponent]) * t
                                      blue:[a blueComponent] + (1 - [a blueComponent]) * t alpha:1];
}
static NSFont *font(CGFloat s, BOOL bold)
{
    return [NSFont fontWithName:bold ? @"Inter-SemiBold" : @"Inter-Regular" size:s] ?: (bold ? [NSFont boldSystemFontOfSize:s] : [NSFont systemFontOfSize:s]);
}
static NSDictionary *attrs(CGFloat s, BOOL bold, NSColor *c) { return @{ NSFontAttributeName: font(s, bold), NSForegroundColorAttributeName: c }; }

// cloke im Hintergrund ausführen, Ausgabe (stdout) an den Block
static void runCloke(NSArray *args, void (^done)(int status, NSData *out))
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSData *d = nil;
        int st = ClokeRunTool(kCloke, args, NO, &d);
        dispatch_async(dispatch_get_main_queue(), ^{ done(st, d ?: [NSData data]); });
    });
}

static NSArray *parse(NSData *d)
{
    id j = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    return [j isKindOfClass:[NSArray class]] ? j : @[];
}

static NSString *osLabel(NSString *os)
{
    if ([os isEqualToString:@"windows"]) return @"Windows";
    if ([os isEqualToString:@"linux"]) return @"Linux";
    if ([os isEqualToString:@"android"]) return @"Android";
    if ([os isEqualToString:@"ios"]) return @"iOS";
    return @"Mac";
}

static NSString *backendLabel(NSString *b)
{
    NSDictionary *m = @{ @"apps": @"ClokeOS", @"brew": @"Homebrew", @"apk": @"Alpine", @"winget": @"winget", @"raven": @"Raven",
                         @"flatpak": @"Flatpak", @"appimage": @"AppImage", @"dnf": @"Fedora", @"apt": @"Debian", @"fdroid": @"F-Droid", @"android": @"APK", @"altstore": @"AltStore" };
    return m[b] ?: b;
}

// Rang einer Quelle, kleiner ist besser: nativ vor Linux vor Windows, innerhalb davon die zuverlässigste
static int rank(NSDictionary *r)
{
    NSArray *order = @[ @"apps", @"brew", @"altstore", @"flatpak", @"apk", @"dnf", @"apt", @"pacman", @"appimage", @"winget", @"raven", @"choco", @"fdroid", @"android" ];
    NSString *os = r[@"os"];
    int o = [os isEqualToString:@"macos"] ? 0 : [os isEqualToString:@"linux"] ? 1 : [os isEqualToString:@"android"] ? 3 : 2;
    NSUInteger b = [order indexOfObject:r[@"backend"]];
    return o * 100 + (b == NSNotFound ? 50 : (int)b);
}

// Suchergebnisse zu einem Eintrag je Programm zusammenfassen; vorgewählt ist die beste Quelle
static NSArray *group(NSArray *rows)
{
    NSMutableArray *groups = [NSMutableArray array];
    NSMutableDictionary *byName = [NSMutableDictionary dictionary];
    for (NSDictionary *r in rows) {
        NSString *k = [[[r[@"name"] ?: r[@"id"] lowercaseString] componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
        NSMutableDictionary *g = byName[k];
        if (!g) {
            g = [@{ @"options": [NSMutableArray array] } mutableCopy];
            byName[k] = g;
            [groups addObject:g];
        }
        [g[@"options"] addObject:r];
    }
    for (NSMutableDictionary *g in groups) {
        [g[@"options"] sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            if ([a[@"recommended"] boolValue] != [b[@"recommended"] boolValue]) return [a[@"recommended"] boolValue] ? NSOrderedAscending : NSOrderedDescending;
            return rank(a) < rank(b) ? NSOrderedAscending : rank(a) > rank(b) ? NSOrderedDescending : NSOrderedSame;
        }];
        g[@"sel"] = @0;
    }
    return groups;
}


// NT-Modus (Windows-Layout): Microsoft-Store-Aufbau statt Mac App Store
static BOOL ntMode(void)
{
    CFPropertyListRef v = CFPreferencesCopyValue(CFSTR("ClokeInterfaceMode"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    BOOL nt = v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringCompare((CFStringRef)v, CFSTR("NT"), 0) == kCFCompareEqualTo;
    if (v) CFRelease(v);
    return nt;
}

static NSString *normName(NSString *s)
{
    return [[[s lowercaseString] componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
}

// Text auf eine Breite kürzen (mit „…“); PDs AppKit kürzt zentrierten Text in drawInRect falsch
static NSString *fit(NSString *t, NSDictionary *a, CGFloat w)
{
    if (!t || [t sizeWithAttributes:a].width <= w) return t;
    NSUInteger n = [t length];
    while (n > 1 && [[[t substringToIndex:n] stringByAppendingString:@"…"] sizeWithAttributes:a].width > w) n--;
    return [[[t substringToIndex:n] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] stringByAppendingString:@"…"];
}

typedef enum { PageDiscover, PageInstalled, PageUpdates, PageIOS, PageSearch } Page;
enum { kSideItems = 4 };

@interface StoreView : NSView <NSTextFieldDelegate>
@end

@implementation StoreView {
    Page _page;
    NSArray *_catalog, *_installed, *_groups, *_ios, *_sources;
    NSTextField *_address;           // Eingabe in der Karte „Quelle hinzufügen“
    BOOL _iosLoading;
    NSTextField *_search;
    NSMutableDictionary *_busy;      // backend/id -> Status-Text während cloke läuft
    NSMutableArray *_metaWanted;     // Namen, deren Angaben noch fehlen
    BOOL _metaRunning;
    NSMutableDictionary *_meta;      // normierter Name -> {summary, icon, name} aus `cloke meta` (Flathub-AppStream)
    NSMutableDictionary *_icons;     // Pfad -> NSImage
    NSString *_message;
    BOOL _loading, _nt;
    CGFloat _scroll;
    NSInteger _hoverButton;
    NSDictionary *_ask;              // Rückfrage: title, text, icon, ok ("" = nur Schließen)
    void (^_askThen)(void);
}

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)f
{
    if (!(self = [super initWithFrame:f])) return nil;
    _busy = [NSMutableDictionary dictionary];
    _meta = [NSMutableDictionary dictionary];
    _icons = [NSMutableDictionary dictionary];
    _hoverButton = -1;
    _nt = ntMode();
    _search = [[NSTextField alloc] initWithFrame:NSZeroRect];
    [_search setPlaceholderString:_nt ? NSLocalizedString(@"Search apps", @"") : NSLocalizedString(@"Search", @"")];
    [_search setFont:font(13, NO)];
    [_search setBezeled:NO];
    [_search setDrawsBackground:NO];
    [_search setFocusRingType:NSFocusRingTypeNone];
    [_search setTarget:self];
    [_search setAction:@selector(doSearch:)];
    [_search setDelegate:self];
    [self addSubview:_search];
    _address = [[NSTextField alloc] initWithFrame:NSZeroRect];
    [_address setPlaceholderString:@"https://"];
    [_address setFont:font(13, NO)];
    [_address setFocusRingType:NSFocusRingTypeNone];
    [_address setDelegate:self];
    [_address setHidden:YES];
    [self addSubview:_address];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    [self reload];
    return self;
}

// Symbol und Kurzbeschreibung eines Programms einmal nachladen (wie GNOME Software: AppStream von Flathub)
- (void)fetchMeta:(NSString *)name
{
    NSString *k = normName(name ?: @"");
    if (![k length] || _meta[k]) return;
    _meta[k] = @{};
    if (!_metaWanted) _metaWanted = [NSMutableArray array];
    [_metaWanted addObject:name];
    if (!_metaRunning) {
        _metaRunning = YES;
        dispatch_async(dispatch_get_main_queue(), ^{ [self fetchNextMeta]; });   // erst alle Namen dieses Durchgangs sammeln
    }
}

// Immer nur ein Aufruf zur Zeit, für mehrere Namen zusammen: ein eigener je Eintrag legte beim Öffnen den ganzen Rechner lahm
- (void)fetchNextMeta
{
    NSUInteger n = MIN([_metaWanted count], 12);
    if (!n) { _metaRunning = NO; return; }
    NSArray *names = [_metaWanted subarrayWithRange:NSMakeRange(0, n)];
    [_metaWanted removeObjectsInRange:NSMakeRange(0, n)];
    runCloke([@[ @"meta", @"--json", @"--" ] arrayByAddingObjectsFromArray:names], ^(int st, NSData *d) {
        id j = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
        if ([j isKindOfClass:[NSDictionary class]]) {
            for (NSString *name in names) {
                NSDictionary *m = n == 1 ? j : j[name];
                if ([m isKindOfClass:[NSDictionary class]]) _meta[normName(name)] = m;
            }
            [self setNeedsDisplay:YES];
        }
        [self fetchNextMeta];
    });
}

- (NSDictionary *)metaFor:(NSDictionary *)r { return [r[@"os"] isEqual:@"ios"] ? nil : _meta[normName(r[@"name"] ?: r[@"id"] ?: @"")]; }

- (void)fetchAll
{
    for (NSDictionary *r in [self rows])
        if (![r[@"os"] isEqual:@"ios"]) [self fetchMeta:r[@"name"] ?: r[@"id"]];   // iOS-Quellen bringen Symbol und Text selbst mit
}

- (void)reload
{
    _loading = YES;
    runCloke(@[ @"catalog", @"--json" ], ^(int st, NSData *d) {
        _catalog = parse(d);
        _loading = NO;
        if (st != 0 && ![_catalog count]) _message = NSLocalizedString(@"The app catalog could not be loaded. Check the network connection.", @"");
        [self fetchAll];
        [self setNeedsDisplay:YES];
    });
    runCloke(@[ @"list", @"--json" ], ^(int st, NSData *d) {
        _installed = parse(d);
        [self fetchAll];
        [self setNeedsDisplay:YES];
    });
}

// Apps und Quellen für iPhone und iPad; erst beim Öffnen der Seite, der Abruf geht ins Netz
- (void)loadIOS
{
    _iosLoading = YES;
    runCloke(@[ @"source", @"list", @"--json" ], ^(int st, NSData *d) { _sources = parse(d); });
    runCloke(@[ @"catalog", @"--os", @"ios", @"--json" ], ^(int st, NSData *d) {
        _ios = parse(d);
        _iosLoading = NO;
        [self setNeedsDisplay:YES];
    });
}

- (void)doSearch:(id)sender
{
    NSString *q = [[_search stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (![q length]) { _page = PageDiscover; [self setNeedsDisplay:YES]; return; }
    _page = PageSearch;
    _groups = nil;
    _loading = YES;
    _scroll = 0;
    _message = nil;
    [self setNeedsDisplay:YES];
    runCloke(@[ @"search", q, @"--json" ], ^(int st, NSData *d) {
        if (![[_search stringValue] isEqualToString:q] && _page == PageSearch) return;
        _groups = group(parse(d));
        _loading = NO;
        [self fetchAll];
        [self setNeedsDisplay:YES];
    });
}

- (NSArray *)rows
{
    switch (_page) {
    case PageDiscover: return _catalog;
    case PageInstalled: return _installed;
    case PageUpdates: return _installed;
    case PageIOS: return _ios;
    case PageSearch: {
        NSMutableArray *a = [NSMutableArray array];
        for (NSDictionary *g in _groups) [a addObject:g[@"options"][[g[@"sel"] intValue]]];
        return a;
    }
    }
    return nil;
}

- (BOOL)isInstalled:(NSDictionary *)r
{
    for (NSDictionary *i in _installed)
        if ([i[@"id"] isEqual:r[@"id"]] && [i[@"backend"] isEqual:r[@"backend"]]) return YES;
    return NO;
}

// ---------------------------------------------------------------- Aufteilung
// Mac (Referenz: App Store auf macOS 26/27): keine Titelleiste, schwebende Seitenleiste über die ganze Höhe mit
// der Ampel oben links, Suchfeld darunter, Einträge mit Symbolen; Inhalt als Zeilen mit Trennlinien, graue
// „Laden“-Pillen mit Akzentschrift.
// NT (Referenz: Microsoft Store unter Windows 11): schmale Navigationsleiste mit Symbolen und kleinen Beschriftungen,
// Suchfeld oben mittig, Inhaltsfläche mit runder Ecke oben links, Programme als Kacheln.
- (CGFloat)side { return _nt ? 76 : 228; }
- (CGFloat)top { return _nt ? 56 : 64; }

- (CGFloat)listTop { return _nt ? [self top] + 52 : 52; }   // darunter rollt der Inhalt

- (NSRect)sideItem:(int)i
{
    if (_nt) return NSMakeRect(8, 64 + i * 64, 60, 56);
    return NSMakeRect(18, 96 + i * 32, [self side] - 36, 28);
}

- (NSRect)searchRect
{
    if (_nt) {
        CGFloat w = MIN(460, NSWidth([self bounds]) - 200);
        return NSMakeRect(floor((NSWidth([self bounds]) - w) / 2), 12, w, 32);
    }
    return NSMakeRect(18, 52, [self side] - 36, 28);
}

- (NSRect)card:(NSInteger)i
{
    CGFloat x0 = [self side] + (_nt ? 24 : 28), w = NSWidth([self bounds]) - x0 - (_nt ? 24 : 28);
    CGFloat y0 = [self top] + (_nt ? 64 : 48) - _scroll;
    if (_nt) {
        int cols = MAX(1, (int)((w + 12) / (176 + 12)));
        CGFloat cw = floor((w - (cols - 1) * 12) / cols);
        return NSMakeRect(x0 + (i % cols) * (cw + 12), y0 + (i / cols) * (212 + 12), cw, 212);
    }
    int cols = w > 720 ? 2 : 1;
    CGFloat cw = (w - (cols - 1) * 32) / cols;
    return NSMakeRect(x0 + (i % cols) * (cw + 32), y0 + (i / cols) * 72, cw, 72);
}

- (BOOL)hasSources:(NSInteger)i { return _page == PageSearch && i < (NSInteger)[_groups count] && [_groups[i][@"options"] count] > 1; }

- (NSRect)button:(NSInteger)i
{
    NSRect c = [self card:i];
    if (_nt) return NSMakeRect(NSMinX(c) + 14, NSMaxY(c) - 14 - 30, NSWidth(c) - 28, 30);
    return NSMakeRect(NSMaxX(c) - 72, NSMidY(c) - 12, 64, 24);
}

// Auswahl der Quelle (nur in der Suche, wenn es mehrere gibt)
- (NSRect)source:(NSInteger)i
{
    NSRect c = [self card:i];
    if (_nt) return NSMakeRect(NSMinX(c) + 14, NSMaxY(c) - 14 - 30 - 8 - 24, NSWidth(c) - 28, 24);
    return NSMakeRect(NSMaxX(c) - 72 - 12 - 132, NSMidY(c) - 12, 132, 24);
}

// ---------------------------------------------------------------- Zeichnen
- (NSImage *)imageAt:(NSString *)path
{
    if (![path length]) return nil;
    NSImage *img = _icons[path];
    if (!img) {
        img = [[NSImage alloc] initWithContentsOfFile:path];
        if (img) _icons[path] = img;
    }
    return img;
}

- (void)drawIcon:(NSDictionary *)r in:(NSRect)ir
{
    // 1. Symbol des installierten Programms, 2. AppStream-Symbol von Flathub, 3. Anfangsbuchstabe; alle in derselben Form (CLIcons)
    NSString *path = r[@"path"], *meta = [self metaFor:r][@"icon"];
    NSImage *img = nil;

    if ([path isKindOfClass:[NSString class]] && [path hasSuffix:@".app"] && [[NSFileManager defaultManager] fileExistsAtPath:path])
        img = CLAppIcon(path);
    else if ([r[@"os"] isEqual:@"ios"] && [self imageAt:r[@"png"]] != nil) {   // iOS-Symbole sind eckig, das System rundet sie
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithRoundedRect:ir xRadius:NSWidth(ir) * .225 yRadius:NSWidth(ir) * .225] addClip];
        [[self imageAt:r[@"png"]] drawInRect:ir fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
        [NSGraphicsContext restoreGraphicsState];
        return;
    } else if ([self imageAt:r[@"png"]] != nil)   // Bild aus dem Paket (Android)
        img = CLFramedIcon([self imageAt:r[@"png"]], r[@"png"]);
    else if ([self imageAt:meta] != nil)
        img = CLFramedIcon([self imageAt:meta], meta);
    // die Grundform hat ringsum Platz für ihren Schatten, der Rahmen hier ist die sichtbare Kachel
    CLDrawIcon(img ?: CLLetterIcon(r[@"name"] ?: @"?"), NSInsetRect(ir, -NSWidth(ir) * .10, -NSWidth(ir) * .10), 1);
}

// Seitenleiste: Entdecken, Installiert, Updates
static void glyph(int i, NSPoint c, NSColor *col)
{
    static NSString *const names[] = { @"star", @"layout-grid", @"cloud-download", @"smartphone" };

    CLDrawSymbol(names[MIN(MAX(i, 0), 3)], NSMakeRect(c.x - 9, c.y - 9, 18, 18), col, CLSymbolDuo, 0);
}

- (void)drawSourcePicker:(NSInteger)i row:(NSDictionary *)r
{
    // Quelle als Aufklappmenü: „Mac · Homebrew ⌄“
    NSRect sr = [self source:i];
    NSBezierPath *sp = [NSBezierPath bezierPathWithRoundedRect:sr xRadius:_nt ? 4 : 12 yRadius:_nt ? 4 : 12];
    [[ink() colorWithAlphaComponent:.05] setFill];
    [sp fill];
    [[ink() colorWithAlphaComponent:.12] setStroke];
    [sp setLineWidth:.5];
    [sp stroke];
    NSString *st = [NSString stringWithFormat:@"%@ · %@", osLabel(r[@"os"]), backendLabel(r[@"backend"])];
    NSMutableDictionary *sa = [attrs(11.5, NO, ink()) mutableCopy];
    NSMutableParagraphStyle *tp = [[NSMutableParagraphStyle alloc] init];
    [tp setLineBreakMode:NSLineBreakByTruncatingTail];
    sa[NSParagraphStyleAttributeName] = tp;
    [fit(st, sa, NSWidth(sr) - 30) drawInRect:NSMakeRect(NSMinX(sr) + 10, NSMidY(sr) - 7.5, NSWidth(sr) - 30, 16) withAttributes:sa];
    NSBezierPath *ch = [NSBezierPath bezierPath];
    [ch moveToPoint:NSMakePoint(NSMaxX(sr) - 16, NSMidY(sr) - 2)];
    [ch lineToPoint:NSMakePoint(NSMaxX(sr) - 12, NSMidY(sr) + 2)];
    [ch lineToPoint:NSMakePoint(NSMaxX(sr) - 8, NSMidY(sr) - 2)];
    [ch setLineWidth:1.3];
    [[ink() colorWithAlphaComponent:.6] setStroke];
    [ch stroke];
}

- (void)drawButton:(NSInteger)i row:(NSDictionary *)r
{
    // Knopf: Laden / Entfernen, während cloke läuft der Status
    BOOL dk = dark();
    NSRect br = [self button:i];
    NSString *busy = _busy[[NSString stringWithFormat:@"%@/%@", r[@"backend"], r[@"id"]]];
    BOOL inst = _page == PageInstalled || [self isInstalled:r];
    NSString *label = busy ?: (inst ? NSLocalizedString(@"Remove", @"") : NSLocalizedString(@"Get", @""));
    NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:br xRadius:_nt ? 4 : 12 yRadius:_nt ? 4 : 12];
    NSColor *fill, *text;
    if (busy) { fill = [ink() colorWithAlphaComponent:.06]; text = sub(); }
    else if (inst) { fill = [ink() colorWithAlphaComponent:.08]; text = dk ? rgb(0xff, 0x6b, 0x6b, 1) : rgb(0xd0, 0x2b, 0x2b, 1); }
    else if (_nt) { fill = accent(); text = [NSColor whiteColor]; }                       // Windows: gefüllter Akzentknopf
    else { fill = [ink() colorWithAlphaComponent:dk ? .14 : .07]; text = dk ? rgb(0xa8, 0x8f, 0xff, 1) : accent(); }   // Mac: graue Pille
    if (_hoverButton == i && !busy) fill = [fill blendedColorWithFraction:.12 ofColor:dk ? [NSColor whiteColor] : [NSColor blackColor]];
    [fill setFill];
    [bp fill];
    NSDictionary *la = attrs(12, YES, text);
    NSSize ls = [label sizeWithAttributes:la];
    [label drawAtPoint:NSMakePoint(NSMidX(br) - ls.width / 2, NSMidY(br) - ls.height / 2) withAttributes:la];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    BOOL dk = dark();
    NSColor *bg = dk ? rgb(0x1e, 0x1e, 0x22, 1) : (_nt ? rgb(0xf3, 0xf3, 0xf3, 1) : rgb(0xfb, 0xfa, 0xfd, 1));
    NSColor *pane = dk ? rgb(0x27, 0x27, 0x2c, 1) : (_nt ? rgb(0xfb, 0xfb, 0xfb, 1) : bg);
    [bg setFill];
    NSRectFill(b);
    CGFloat side = [self side], top = [self top];
    if (_nt) {
        // Inhaltsfläche mit runder Ecke oben links (Windows 11)
        NSRect pr = NSMakeRect(side, top, NSWidth(b) - side + 12, NSHeight(b) - top + 12);
        NSBezierPath *pp = [NSBezierPath bezierPathWithRoundedRect:pr xRadius:8 yRadius:8];
        [pane setFill];
        [pp fill];
        [[ink() colorWithAlphaComponent:.07] setStroke];
        [pp setLineWidth:.5];
        [pp stroke];
    }

    NSArray *rows = [self rows];
    NSString *title = @[ _nt ? NSLocalizedString(@"Home", @"") : NSLocalizedString(@"Discover", @""), NSLocalizedString(@"Installed", @""),
                         NSLocalizedString(@"Updates", @""), NSLocalizedString(@"iPhone & iPad", @""), NSLocalizedString(@"Results", @"") ][_page];
    NSInteger n = [rows count];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setLineBreakMode:NSLineBreakByTruncatingTail];
    NSMutableParagraphStyle *pc = [ps mutableCopy];
    [pc setAlignment:NSTextAlignmentCenter];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(side, [self listTop], NSWidth(b) - side, NSHeight(b)));
    if (!_nt)   // Mac: die große Überschrift rollt mit dem Inhalt weg, in der Leiste erscheint dann die kleine
        [title drawAtPoint:NSMakePoint(side + 28, top - 2 - _scroll) withAttributes:attrs(22, YES, ink())];
    for (NSInteger i = 0; i < n; i++) {
        NSRect c = [self card:i];
        if (NSMaxY(c) < top || NSMinY(c) > NSHeight(b)) continue;
        NSDictionary *r = rows[i];
        NSDictionary *m = [self metaFor:r];
        NSString *name = [m[@"name"] length] && [normName(m[@"name"]) isEqualToString:normName(r[@"name"] ?: @"")] ? m[@"name"] : (r[@"name"] ?: r[@"id"]);
        NSString *desc = [m[@"summary"] length] ? m[@"summary"]
                       : [r[@"description"] isKindOfClass:[NSString class]] && [r[@"description"] length] && ![r[@"description"] isEqual:r[@"name"]] ? r[@"description"]
                       : [NSString stringWithFormat:@"%@ · %@", osLabel(r[@"os"]), backendLabel(r[@"backend"])];
        BOOL picker = [self hasSources:i];
        // Quelle läuft hier (noch) nicht: sagen, was fehlt (aus cloke doctor), statt der Beschreibung
        NSArray *miss = [r[@"missing"] isKindOfClass:[NSArray class]] ? r[@"missing"] : nil;
        BOOL blocked = [miss count] > 0;
        if (blocked) desc = [NSLocalizedString(@"Not yet on ClokeOS: needs ", @"") stringByAppendingString:[miss componentsJoinedByString:@", "]];
        NSColor *descColor = blocked ? (dk ? rgb(0xff, 0xb3, 0x4d, 1) : rgb(0xc2, 0x6a, 0x00, 1)) : sub();
        if (_nt) {
            // Kachel: Symbol oben, Name, Beschreibung, Quelle, Knopf
            NSBezierPath *cp = [NSBezierPath bezierPathWithRoundedRect:c xRadius:8 yRadius:8];
            [(dk ? [NSColor colorWithCalibratedWhite:1 alpha:.05] : [NSColor whiteColor]) setFill];
            [cp fill];
            [[ink() colorWithAlphaComponent:.07] setStroke];
            [cp setLineWidth:.5];
            [cp stroke];
            [self drawIcon:r in:NSMakeRect(NSMidX(c) - 28, NSMinY(c) + 16, 56, 56)];
            NSMutableDictionary *na = [attrs(13, YES, ink()) mutableCopy];
            na[NSParagraphStyleAttributeName] = pc;
            [fit(name, na, NSWidth(c) - 20) drawInRect:NSMakeRect(NSMinX(c) + 10, NSMinY(c) + 80, NSWidth(c) - 20, 18) withAttributes:na];
            NSMutableDictionary *da = [attrs(11, NO, descColor) mutableCopy];
            da[NSParagraphStyleAttributeName] = pc;
            [fit(desc, da, NSWidth(c) - 20) drawInRect:NSMakeRect(NSMinX(c) + 10, NSMinY(c) + 99, NSWidth(c) - 20, 15) withAttributes:da];
            da[NSForegroundColorAttributeName] = sub();
            if (!picker) {
                NSString *src = [NSString stringWithFormat:@"%@ · %@", osLabel(r[@"os"]), backendLabel(r[@"backend"])];
                [fit(src, da, NSWidth(c) - 20) drawInRect:NSMakeRect(NSMinX(c) + 10, NSMaxY(c) - 14 - 30 - 8 - 20, NSWidth(c) - 20, 15) withAttributes:da];
            }
        } else {
            // Zeile: Symbol, Name, Beschreibung, Trennlinie darunter
            [self drawIcon:r in:NSMakeRect(NSMinX(c), NSMinY(c) + 10, 52, 52)];
            CGFloat tx = NSMinX(c) + 64, tw = NSWidth(c) - 64 - 84 - (picker ? 144 : 0);
            NSMutableDictionary *na = [attrs(13.5, YES, ink()) mutableCopy];
            na[NSParagraphStyleAttributeName] = ps;
            [fit(name, na, tw) drawInRect:NSMakeRect(tx, NSMinY(c) + 18, tw, 18) withAttributes:na];
            NSMutableDictionary *da = [attrs(11.5, NO, descColor) mutableCopy];
            da[NSParagraphStyleAttributeName] = ps;
            [fit(desc, da, tw) drawInRect:NSMakeRect(tx, NSMinY(c) + 37, tw, 16) withAttributes:da];
            [[ink() colorWithAlphaComponent:.08] setFill];
            NSRectFillUsingOperation(NSMakeRect(tx, NSMaxY(c) - 1, NSWidth(c) - 64, .5), NSCompositeSourceOver);
        }
        if (picker) [self drawSourcePicker:i row:r];
        [self drawButton:i row:r];
    }
    [NSGraphicsContext restoreGraphicsState];
    if (!n) {
        NSString *m = _loading || (_page == PageIOS && _iosLoading) ? NSLocalizedString(@"Loading…", @"")
                    : _message ?: (_page == PageInstalled || _page == PageUpdates ? NSLocalizedString(@"Nothing installed from the App Store yet.", @"")
                                  : _page == PageIOS ? NSLocalizedString(@"No apps. Add a source or check the network connection.", @"")
                                  : _page == PageSearch ? NSLocalizedString(@"No results.", @"") : @"");
        NSDictionary *ma = attrs(13, NO, sub());
        NSSize ms = [m sizeWithAttributes:ma];
        [m drawAtPoint:NSMakePoint(side + (NSWidth(b) - side - ms.width) / 2, NSHeight(b) / 2 - ms.height / 2) withAttributes:ma];
    }

    // Überschrift: NT groß links; Mac klein in der Leiste, sobald die große weggerollt ist
    if (_nt) [title drawAtPoint:NSMakePoint(side + 24, top + 16) withAttributes:attrs(22, YES, ink())];
    else if (_scroll > 12) {
        CGFloat seen = MIN(1, (_scroll - 12) / 16);
        NSDictionary *ta = attrs(13, YES, [ink() colorWithAlphaComponent:seen]);
        NSSize ts = [title sizeWithAttributes:ta];
        [title drawAtPoint:NSMakePoint(side + (NSWidth(b) - side - ts.width) / 2, 20) withAttributes:ta];
        [[ink() colorWithAlphaComponent:.1 * seen] setFill];
        NSRectFillUsingOperation(NSMakeRect(side, [self listTop] - 1, NSWidth(b) - side, 1), NSCompositeSourceOver);
    }
    if (_page == PageUpdates && [_installed count]) {
        NSString *u = NSLocalizedString(@"Update All", @"");
        NSDictionary *ua = attrs(12, YES, [NSColor whiteColor]);
        NSRect ur = [self updateAllRect];
        [accent() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:ur xRadius:_nt ? 4 : 12 yRadius:_nt ? 4 : 12] fill];
        NSSize us = [u sizeWithAttributes:ua];
        [u drawAtPoint:NSMakePoint(NSMidX(ur) - us.width / 2, NSMidY(ur) - us.height / 2) withAttributes:ua];
    }

    if (_page == PageIOS) {
        NSString *u = NSLocalizedString(@"Sources", @"");
        NSDictionary *ua = attrs(12, YES, accentInk());
        NSRect ur = [self updateAllRect];
        [[ink() colorWithAlphaComponent:dk ? .14 : .07] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:ur xRadius:_nt ? 4 : 12 yRadius:_nt ? 4 : 12] fill];
        NSSize us = [u sizeWithAttributes:ua];
        [u drawAtPoint:NSMakePoint(NSMidX(ur) - us.width / 2, NSMidY(ur) - us.height / 2) withAttributes:ua];
    }

    // Seitenleiste
    NSString *names[kSideItems] = { _nt ? NSLocalizedString(@"Home", @"") : NSLocalizedString(@"Discover", @""), NSLocalizedString(@"Installed", @""),
                           NSLocalizedString(@"Updates", @""), _nt ? @"iPhone" : NSLocalizedString(@"iPhone & iPad", @"") };
    if (_nt) {
        for (int i = 0; i < kSideItems; i++) {
            NSRect r = [self sideItem:i];
            BOOL on = (int)_page == i;
            if (on) {
                [[ink() colorWithAlphaComponent:.06] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6] fill];
                [accent() setFill];
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(r), NSMidY(r) - 8, 3, 16) xRadius:1.5 yRadius:1.5] fill];
            }
            glyph(i, NSMakePoint(NSMidX(r), NSMinY(r) + 20), on ? accentInk() : ink());
            NSMutableDictionary *la = [attrs(10, NO, ink()) mutableCopy];
            la[NSParagraphStyleAttributeName] = pc;
            [names[i] drawInRect:NSMakeRect(NSMinX(r) - 4, NSMinY(r) + 34, NSWidth(r) + 8, 14) withAttributes:la];
        }
    } else {
        // schwebende Glas-Seitenleiste über die ganze Höhe, die Ampel liegt oben links darin
        NSRect sb = NSMakeRect(8, 8, side - 16, NSHeight(b) - 16);
        NSBezierPath *sp = [NSBezierPath bezierPathWithRoundedRect:sb xRadius:18 yRadius:18];
        [(dk ? [NSColor colorWithCalibratedWhite:1 alpha:.07] : rgb(0xf1, 0xef, 0xf5, 1)) setFill];
        [sp fill];
        [[NSColor colorWithCalibratedWhite:dk ? 1 : 0 alpha:dk ? .1 : .06] setStroke];
        [sp setLineWidth:.5];
        [sp stroke];
        for (int i = 0; i < kSideItems; i++) {
            NSRect r = [self sideItem:i];
            BOOL on = (int)_page == i;
            if (on) {
                [[ink() colorWithAlphaComponent:.08] setFill];
                [[NSBezierPath bezierPathWithRoundedRect:r xRadius:8 yRadius:8] fill];
            }
            glyph(i, NSMakePoint(NSMinX(r) + 18, NSMidY(r)), on ? accentInk() : ink());
            [names[i] drawAtPoint:NSMakePoint(NSMinX(r) + 36, NSMidY(r) - 8.5) withAttributes:attrs(13, NO, on ? accentInk() : ink())];
        }
    }

    // Suchfeld
    NSRect sf = [self searchRect];
    NSBezierPath *fp = [NSBezierPath bezierPathWithRoundedRect:sf xRadius:_nt ? 5 : NSHeight(sf) / 2 yRadius:_nt ? 5 : NSHeight(sf) / 2];
    [(dk ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : (_nt ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0 alpha:.06])) setFill];
    [fp fill];
    if (_nt) {
        [[ink() colorWithAlphaComponent:.12] setStroke];
        [fp setLineWidth:.5];
        [fp stroke];
    }
    CGFloat lx = _nt ? NSMaxX(sf) - 26 : NSMinX(sf) + 10;
    NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(lx, NSMidY(sf) - 6, 10, 10)];
    [lens moveToPoint:NSMakePoint(lx + 8.5, NSMidY(sf) + 2.5)];
    [lens lineToPoint:NSMakePoint(lx + 13, NSMidY(sf) + 7)];
    [lens setLineWidth:1.5];
    [sub() setStroke];
    [lens stroke];
    [_search setFrame:_nt ? NSMakeRect(NSMinX(sf) + 12, NSMidY(sf) - 9, NSWidth(sf) - 44, 18)
                          : NSMakeRect(NSMinX(sf) + 28, NSMidY(sf) - 9, NSWidth(sf) - 36, 18)];
    if (_ask) [self drawAsk];
}

- (NSRect)updateAllRect
{
    return _nt ? NSMakeRect(NSMaxX([self bounds]) - 24 - 120, [self top] + 16, 120, 30) : NSMakeRect(NSMaxX([self bounds]) - 28 - 110, 13, 110, 26);
}

// ---------------------------------------------------------------- Bedienung
- (NSInteger)buttonAt:(NSPoint)p
{
    NSInteger n = [[self rows] count];
    for (NSInteger i = 0; i < n; i++)
        if (NSPointInRect(p, [self button:i])) return i;
    return -1;
}

- (void)mouseMoved:(NSEvent *)e
{
    NSInteger h = [self buttonAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    if (h != _hoverButton) { _hoverButton = h; [self setNeedsDisplay:YES]; }
}

- (void)scrollWheel:(NSEvent *)e
{
    NSInteger n = [[self rows] count];
    if (!n) return;
    NSRect last = [self card:n - 1];
    CGFloat max = MAX(0, NSMaxY(last) + _scroll + 24 - NSHeight([self bounds]));
    _scroll = MIN(max, MAX(0, _scroll - CLScrollDelta(e) * ([e hasPreciseScrollingDeltas] ? 1 : 12)));
    [self setNeedsDisplay:YES];
}

- (void)act:(NSDictionary *)r
{
    NSString *key = [NSString stringWithFormat:@"%@/%@", r[@"backend"], r[@"id"]];
    if (_busy[key]) return;
    BOOL remove = _page == PageInstalled || [self isInstalled:r];
    if (remove) {
        _busy[key] = NSLocalizedString(@"Removing…", @"");
        [self setNeedsDisplay:YES];
        runCloke(@[ @"remove", r[@"id"], @"--from", r[@"backend"] ], ^(int st, NSData *d) {
            [_busy removeObjectForKey:key];
            if (st) _message = NSLocalizedString(@"Removing failed.", @"");
            [self reload];
        });
        return;
    }
    // genau diese Version: Quelle und Betriebssystem festlegen, sonst fragt cloke nach
    _busy[key] = NSLocalizedString(@"Installing…", @"");
    [self setNeedsDisplay:YES];
    NSMutableArray *a = [@[ @"install", r[@"id"], @"-y", @"--from", r[@"backend"] ] mutableCopy];
    if ([r[@"os"] length]) [a addObjectsFromArray:@[ @"--os", r[@"os"] ]];
    runCloke(a, ^(int st, NSData *d) {
        _busy[key] = st == 0 ? nil : NSLocalizedString(@"Failed", @"");
        if (st) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [_busy removeObjectForKey:key];
            [self setNeedsDisplay:YES];
        });
        if (st == 0 && [r[@"os"] isEqual:@"ios"]) [self reportIOS:r];
        [self reload];
    });
}

// Rückfrage als Karte über dem Inhalt (PDs NSAlert zeichnet im dunklen Modus schwarz auf dunkel und kürzt die Knöpfe)
- (void)ask:(NSString *)title text:(NSString *)text icon:(NSString *)icon ok:(NSString *)ok then:(void (^)(void))then
{
    _ask = @{ @"title": title, @"text": text, @"icon": icon ?: @"", @"ok": ok ?: @"" };
    _askThen = then;
    [_search setHidden:YES];
    [_address setHidden:YES];
    [[self window] makeFirstResponder:self];
    [self setNeedsDisplay:YES];
}

- (void)answer:(BOOL)yes
{
    void (^then)(void) = _askThen;
    _ask = nil;
    _askThen = nil;
    [_search setHidden:NO];
    if (![_address isHidden]) { [_address setHidden:YES]; [[self window] makeFirstResponder:self]; }
    [self setNeedsDisplay:YES];
    if (yes && then) then();
}

- (NSRect)askCard
{
    NSRect b = [self bounds];
    CGFloat w = 340, h = 300;
    return NSMakeRect(floor((NSWidth(b) - w) / 2), floor((NSHeight(b) - h) / 2), w, h);
}

// i = 0: abbrechen/schließen, 1: zustimmen; ohne Zustimmung füllt der eine Knopf die Breite
- (NSRect)askButton:(int)i
{
    NSRect c = [self askCard];
    BOOL two = [_ask[@"ok"] length] > 0;
    CGFloat w = two ? (NSWidth(c) - 50) / 2 : NSWidth(c) - 40;
    return NSMakeRect(NSMinX(c) + 20 + (i ? w + 10 : 0), NSMaxY(c) - 50, w, 30);
}

// Zeilen selbst umbrechen und mitten setzen: NSTextAlignmentCenter hat auf arm64 (SDK) und in PDs AppKit verschiedene Werte
static void centered(NSString *t, NSDictionary *a, NSRect r)
{
    CGFloat y = NSMinY(r), lh = ceil([@"Ag" sizeWithAttributes:a].height);
    for (NSString *para in [t componentsSeparatedByString:@"\n"]) {
        NSString *line = @"";
        NSMutableArray *words = [[para componentsSeparatedByString:@" "] mutableCopy];
        [words addObject:[NSNull null]];
        for (id w in words) {
            NSString *n = w == [NSNull null] ? nil : [line length] ? [NSString stringWithFormat:@"%@ %@", line, w] : w;
            if (n && [n sizeWithAttributes:a].width <= NSWidth(r)) { line = n; continue; }
            if (y + lh > NSMaxY(r) + 1) return;
            line = fit(line, a, NSWidth(r));
            [line drawAtPoint:NSMakePoint(floor(NSMidX(r) - [line sizeWithAttributes:a].width / 2), y) withAttributes:a];
            y += lh;
            line = n ? w : @"";
        }
    }
}

- (void)drawAsk
{
    BOOL dk = dark();
    [[NSColor colorWithCalibratedWhite:0 alpha:dk ? .45 : .22] setFill];
    NSRectFillUsingOperation([self bounds], NSCompositeSourceOver);
    NSRect c = [self askCard];
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:c xRadius:_nt ? 8 : 22 yRadius:_nt ? 8 : 22];
    [(dk ? rgb(0x2c, 0x2a, 0x33, 1) : rgb(0xfb, 0xfa, 0xfd, 1)) setFill];
    [p fill];
    [[NSColor colorWithCalibratedWhite:dk ? 1 : 0 alpha:.12] setStroke];
    [p setLineWidth:.5];
    [p stroke];
    [self drawIcon:@{ @"name": _ask[@"title"], @"os": @"android", @"png": _ask[@"icon"] } in:NSMakeRect(NSMidX(c) - 28, NSMinY(c) + 20, 56, 56)];
    centered(_ask[@"title"], attrs(14, YES, ink()), NSMakeRect(NSMinX(c) + 20, NSMinY(c) + 88, NSWidth(c) - 40, 36));
    centered(_ask[@"text"], attrs(11.5, NO, sub()), NSMakeRect(NSMinX(c) + 20, NSMinY(c) + 128, NSWidth(c) - 40, 116));
    BOOL two = [_ask[@"ok"] length] > 0;
    for (int i = 0; i < (two ? 2 : 1); i++) {
        NSRect r = [self askButton:i];
        BOOL main = i == 1;
        [(main ? accent() : [ink() colorWithAlphaComponent:.1]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:_nt ? 4 : 15 yRadius:_nt ? 4 : 15] fill];
        NSString *l = main ? _ask[@"ok"] : two ? NSLocalizedString(@"Cancel", @"") : NSLocalizedString(@"Close", @"");
        NSDictionary *la = attrs(13, YES, main ? [NSColor whiteColor] : ink());
        NSSize ls = [l sizeWithAttributes:la];
        [l drawAtPoint:NSMakePoint(NSMidX(r) - ls.width / 2, NSMidY(r) - ls.height / 2) withAttributes:la];
    }
}

// APK-Datei: erst zeigen, was es ist und wer es signiert hat, dann installieren und öffnen
- (void)openPackage:(NSString *)file
{
    [self ask:[file lastPathComponent] text:NSLocalizedString(@"Checking the signature…", @"") icon:nil ok:nil then:nil];
    runCloke(@[ @"info", file, @"--json" ], ^(int st, NSData *d) {
        NSDictionary *i = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
        if (![i isKindOfClass:[NSDictionary class]] || i[@"error"]) {
            [self ask:[NSString stringWithFormat:NSLocalizedString(@"“%@” cannot be installed", @""), [file lastPathComponent]]
                 text:[i isKindOfClass:[NSDictionary class]] ? i[@"error"] : NSLocalizedString(@"The file could not be read.", @"") icon:nil ok:nil then:nil];
            return;
        }
        NSString *text = [NSString stringWithFormat:NSLocalizedString(@"Version %@\n%@\nSigned by %@…\n\n%@", @""), i[@"version"], i[@"id"],
                          [[i[@"signer"] firstObject] substringToIndex:16], i[@"note"]];
        [self ask:[NSString stringWithFormat:NSLocalizedString(@"Install the Android app “%@”?", @""), i[@"name"]] text:text icon:i[@"icon"]
               ok:NSLocalizedString(@"Install", @"") then:^{ [self installPackage:file info:i]; }];
    });
}

- (void)installPackage:(NSString *)file info:(NSDictionary *)i
{
    [self ask:[NSString stringWithFormat:NSLocalizedString(@"Installing %@…", @""), i[@"name"]]
         text:[i[@"runtime"] boolValue] ? NSLocalizedString(@"The app opens when it is ready.", @"")
             : NSLocalizedString(@"The app opens when it is ready. The first Android app takes several minutes because the Android runtime is loaded.", @"")
         icon:i[@"icon"] ok:nil then:nil];
    NSDictionary *mine = _ask;
    runCloke(@[ @"install", file, @"-y" ], ^(int st, NSData *d) {
        if (_ask == mine) [self answer:NO];
        [self reload];
        if (st) {
            [self ask:[NSString stringWithFormat:NSLocalizedString(@"%@ could not be installed", @""), i[@"name"]]
                 text:[NSString stringWithFormat:NSLocalizedString(@"For details run in Terminal:\ncloke install %@", @""), file] icon:i[@"icon"] ok:nil then:nil];
            return;
        }
        runCloke(@[ @"list", @"--json" ], ^(int st2, NSData *d2) {
            for (NSDictionary *r in parse(d2))
                if ([r[@"id"] isEqual:i[@"id"]] && [r[@"os"] isEqual:@"android"]) [[NSWorkspace sharedWorkspace] openFile:r[@"path"]];
        });
    });
}

// Quellen für iOS-Apps: Menü mit allen, zum Entfernen anklicken
- (void)chooseSources
{
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    [[m addItemWithTitle:NSLocalizedString(@"Add Source…", @"") action:@selector(addSource:) keyEquivalent:@""] setTarget:self];
    if ([_sources count]) [m addItem:[NSMenuItem separatorItem]];
    for (NSUInteger j = 0; j < [_sources count]; j++) {
        NSString *t = [NSString stringWithFormat:NSLocalizedString(@"Remove “%@”…", @""), _sources[j][@"name"]];
        NSMenuItem *it = [m addItemWithTitle:t action:@selector(removeSource:) keyEquivalent:@""];
        [it setTarget:self];
        [it setTag:j];
    }
    NSRect r = [self updateAllRect];
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(r), NSMaxY(r) + 2) inView:self];
}

- (void)addSource:(id)s
{
    [self ask:NSLocalizedString(@"Add a source", @"")
         text:NSLocalizedString(@"Address of a list in the AltStore format. Only add sources you trust: ClokeOS does not check their apps.", @"")
         icon:nil ok:NSLocalizedString(@"Add", @"") then:^{ [self source:@"add" name:[_address stringValue]]; }];   // das Feld behält seinen Text
    NSRect c = [self askCard];
    [_address setStringValue:@""];
    [_address setFrame:NSMakeRect(NSMinX(c) + 20, NSMaxY(c) - 88, NSWidth(c) - 40, 24)];
    [_address setHidden:NO];
    [[self window] makeFirstResponder:_address];
}

// Eingabetaste und Escape im Adressfeld gelten für die Karte
- (BOOL)control:(NSControl *)c textView:(NSTextView *)t doCommandBySelector:(SEL)a
{
    if (c != _address || !_ask) return NO;
    if (a == @selector(cancelOperation:)) [self answer:NO];
    else if (a == @selector(insertNewline:)) [self answer:YES];
    else return NO;
    return YES;
}

- (void)removeSource:(NSMenuItem *)it
{
    if ([it tag] >= (NSInteger)[_sources count]) return;
    NSDictionary *q = _sources[[it tag]];
    [self ask:[NSString stringWithFormat:NSLocalizedString(@"Remove “%@”?", @""), q[@"name"]]
         text:[NSString stringWithFormat:@"%@\n\n%@", q[@"url"], NSLocalizedString(@"Its apps no longer appear here. Installed apps stay.", @"")]
         icon:nil ok:NSLocalizedString(@"Remove", @"") then:^{ [self source:@"remove" name:q[@"url"]]; }];
}

- (void)source:(NSString *)what name:(NSString *)name
{
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![name length] || [name hasPrefix:@"-"]) return;
    _ios = nil;
    _iosLoading = YES;
    [self setNeedsDisplay:YES];
    runCloke(@[ @"source", what, name ], ^(int st, NSData *d) {
        if (st) [self ask:NSLocalizedString(@"The source could not be changed", @"")
                     text:[NSString stringWithFormat:NSLocalizedString(@"For details run in Terminal:\ncloke source %@ %@", @""), what, name] icon:nil ok:nil then:nil];
        [self loadIOS];
    });
}

// Nach dem Einrichten sagen, welche Frameworks der App hier fehlen: sie startet dann vielleicht nicht
- (void)reportIOS:(NSDictionary *)r
{
    runCloke(@[ @"list", @"--json" ], ^(int st, NSData *d) {
        for (NSDictionary *i in parse(d)) {
            if (![i[@"id"] isEqual:r[@"id"]] || ![i[@"os"] isEqual:@"ios"] || ![i[@"path"] isKindOfClass:[NSString class]]) continue;
            NSData *j = [NSData dataWithContentsOfFile:[i[@"path"] stringByAppendingPathComponent:@"Contents/Resources/ios-report.json"]];
            NSDictionary *rep = j ? [NSJSONSerialization JSONObjectWithData:j options:0 error:NULL] : nil;
            NSArray *libs = [rep isKindOfClass:[NSDictionary class]] && [rep[@"libs"] isKindOfClass:[NSArray class]] ? rep[@"libs"] : nil;
            if (![libs count]) return;
            NSMutableArray *n = [NSMutableArray array];
            for (NSString *l in libs) [n addObject:[l lastPathComponent]];
            [self ask:[NSString stringWithFormat:NSLocalizedString(@"%@ may not work", @""), i[@"name"]]
                 text:[NSString stringWithFormat:NSLocalizedString(@"The app is installed, but it uses parts of iOS that ClokeOS does not have yet: %@", @""), [n componentsJoinedByString:@", "]]
                 icon:r[@"png"] ok:nil then:nil];
            return;
        }
    });
}

- (void)chooseSource:(NSInteger)k
{
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    NSArray *opts = _groups[k][@"options"];
    for (NSUInteger j = 0; j < [opts count]; j++) {
        NSDictionary *o = opts[j];
        NSString *v = [o[@"version"] isKindOfClass:[NSString class]] && [o[@"version"] length] ? [NSString stringWithFormat:@"  %@", o[@"version"]] : @"";
        NSArray *miss = [o[@"missing"] isKindOfClass:[NSArray class]] ? o[@"missing"] : nil;
        NSString *note = j == 0 && ![miss count] ? [@"  — " stringByAppendingString:NSLocalizedString(@"recommended", @"")]
                       : [miss count] ? [NSString stringWithFormat:@"  — %@ %@", NSLocalizedString(@"needs", @""), [miss componentsJoinedByString:@", "]] : @"";
        NSString *t = [NSString stringWithFormat:@"%@ · %@%@%@", osLabel(o[@"os"]), backendLabel(o[@"backend"]), v, note];
        NSMenuItem *it = [m addItemWithTitle:t action:@selector(pickSource:) keyEquivalent:@""];
        [it setTarget:self];
        [it setTag:k * 100 + j];
        [it setState:(NSInteger)j == [_groups[k][@"sel"] intValue] ? NSControlStateValueOn : NSControlStateValueOff];
    }
    NSRect sr = [self source:k];
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(sr), NSMaxY(sr) + 2) inView:self];
}

- (void)pickSource:(NSMenuItem *)it
{
    NSInteger k = [it tag] / 100, j = [it tag] % 100;
    if (k < (NSInteger)[_groups count]) _groups[k][@"sel"] = @(j);
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    if (_ask) {
        if ([_ask[@"ok"] length] && NSPointInRect(p, [self askButton:1])) [self answer:YES];
        else if (NSPointInRect(p, [self askButton:0])) [self answer:NO];
        return;
    }
    if (NSPointInRect(p, [self searchRect])) { [[self window] makeFirstResponder:_search]; return; }
    for (int i = 0; i < kSideItems; i++)
        if (NSPointInRect(p, [self sideItem:i])) {
            _page = (Page)i;
            _scroll = 0;
            _message = nil;
            if (_page == PageIOS && !_ios && !_iosLoading) [self loadIOS];
            [self fetchAll];
            [self setNeedsDisplay:YES];
            return;
        }
    if (_page == PageIOS && NSPointInRect(p, [self updateAllRect])) { [self chooseSources]; return; }
    if (_page == PageUpdates && NSPointInRect(p, [self updateAllRect])) {
        runCloke(@[ @"update" ], ^(int st, NSData *d) { [self reload]; });
        return;
    }
    if (p.y < [self listTop]) return;   // die Leiste verdeckt, was darunter gerollt ist
    NSInteger nn = [[self rows] count];
    for (NSInteger k = 0; k < nn; k++)
        if ([self hasSources:k] && NSPointInRect(p, [self source:k])) { [self chooseSource:k]; return; }
    NSInteger i = [self buttonAt:p];
    if (i >= 0) { [self act:[self rows][i]]; return; }
    // Doppelklick auf eine installierte App öffnet sie
    if ([e clickCount] == 2)
        for (NSInteger k = 0; k < nn; k++)
            if (NSPointInRect(p, [self card:k])) {
                NSString *path = [self rows][k][@"path"];
                if ([path isKindOfClass:[NSString class]]) [[NSWorkspace sharedWorkspace] openFile:path];
            }
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)keyDown:(NSEvent *)e
{
    unichar ch = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex:0] : 0;
    if (_ask) {
        if (ch == 27) [self answer:NO];
        else if (ch == '\r' || ch == 3) [self answer:[_ask[@"ok"] length] > 0];
        return;
    }
    if ([[e charactersIgnoringModifiers] isEqualToString:@"f"] && ([e modifierFlags] & NSEventModifierFlagCommand))
        [[self window] makeFirstResponder:_search];
    else [super keyDown:e];
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate>
@end

@implementation AppDelegate {
    NSWindow *_win;
    NSString *_file, *_opened;    // beim Start übergebene und zuletzt geöffnete APK-Datei
}
- (void)applicationWillFinishLaunching:(NSNotification *)n
{
    // das Menü vor dem Start setzen: PDs AppKit meldet es der Menüleiste beim Aktivieren
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *ai = [[NSMenuItem alloc] init];
    NSMenu *am = [[NSMenu alloc] initWithTitle:@"App Store"];
    [am addItemWithTitle:NSLocalizedString(@"Quit App Store", @"") action:@selector(terminate:) keyEquivalent:@"q"];
    [ai setSubmenu:am];
    [bar addItem:ai];
    NSMenuItem *si = [[NSMenuItem alloc] init];
    NSMenu *sm = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Store", @"")];
    [sm addItemWithTitle:NSLocalizedString(@"Reload", @"") action:@selector(reloadStore:) keyEquivalent:@"r"];
    [si setSubmenu:sm];
    [bar addItem:si];
    [NSApp setMainMenu:bar];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{

    _win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 980, 640)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                                                 (ntMode() ? 0 : NSWindowStyleMaskFullSizeContentView)
                                         backing:NSBackingStoreBuffered defer:NO];
    [_win setTitle:@"App Store"];
    // Mac: keine eigene Titelleiste, die Ampel liegt über der Seitenleiste (NT: Titelleiste mit den Menüs)
    if (!ntMode()) {
        [_win setTitlebarAppearsTransparent:YES];
        [_win setTitleVisibility:NSWindowTitleHidden];
        // wie FKHideTitlebar (Fundus): PDs AppKit legt die Ampel-Ebene erst an, wenn eine Ansicht in den Rahmen kommt.
        // Kein setToolbarStyle: der ordnet PDs Titelleisten-Ansichten neu und ließ einen weißen Streifen über dem Inhalt.
        NSView *v = [_win contentView];
        [_win setContentView:[[NSView alloc] initWithFrame:[v frame]]];
        [_win setContentView:v];
    }
    [_win setMinSize:NSMakeSize(640, 420)];
    [_win setContentView:[[StoreView alloc] initWithFrame:NSMakeRect(0, 0, 980, 640)]];
    // PDs AppKit gibt dem Inhalt den alten Rahmen (unter der Titelleiste); mit FullSizeContentView bis ganz nach oben
    if (!ntMode()) [[_win contentView] setFrame:[[[_win contentView] superview] bounds]];
    [_win center];
    [_win makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    NSString *q = [[NSProcessInfo processInfo] environment][@"CLOKEOS_STORE_QUERY"];   // Test-Haken
    if ([q length]) {
        StoreView *v = (StoreView *)[_win contentView];
        for (NSView *s in [v subviews]) if ([s isKindOfClass:[NSTextField class]]) [(NSTextField *)s setStringValue:q];
        [v performSelector:@selector(doSearch:) withObject:nil];
    }
    NSArray *av = [[NSProcessInfo processInfo] arguments];
    if (!_file && [av count] > 1 && [[NSFileManager defaultManager] fileExistsAtPath:[av lastObject]]) _file = [av lastObject];
    if (_file) [self application:NSApp openFile:_file];
    // F-Droids Katalog im Hintergrund erneuern, damit die Suche Android-Apps findet (cloke tut das nur, wenn sie hier laufen)
    runCloke(@[ @"cache", @"refresh" ], ^(int st, NSData *d) {});
}
// Dateien kommen über LaunchServices oder, wenn PDs open die App erst startet, als Argument
- (BOOL)application:(NSApplication *)a openFile:(NSString *)f
{
    if (![[[f pathExtension] lowercaseString] isEqualToString:@"apk"]) return NO;
    if (!_win) { _file = f; return YES; }
    if ([f isEqual:_opened]) return YES;
    _opened = f;
    dispatch_async(dispatch_get_main_queue(), ^{ [(StoreView *)[_win contentView] openPackage:f]; });
    return YES;
}
- (void)reloadStore:(id)s { [(StoreView *)[_win contentView] performSelector:@selector(reload)]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *d = [[AppDelegate alloc] init];
        [app setDelegate:d];
        [app run];
    }
    return 0;
}
