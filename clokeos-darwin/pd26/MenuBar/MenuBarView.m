/*
 * MenuBarView.m - draws the bar and pops up the menus.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import "MenuBarView.h"
#include <notify.h>
#import "WiFiMenu.h"
#import "SoundMenu.h"
#import "PDWiFiUI.h"
#import "AboutPanel.h"
#import "ControlCenter.h"
#include <math.h>
#include <pwd.h>
#include <signal.h>

@interface NSMenu (PDCancelTracking)
+ (void)_pdSetTrackingExitRects:(NSArray *)rects;
+ (NSInteger)_pdTrackingExitIndex;
@end

static const CGFloat ItemPad = 9;
static const CGFloat IconSize = 16;
static const CGFloat FontSize = 12.5;   // ClokeOS: 12,5 wie CloakServer

// the beak menu is index -1, app menus count from 0
enum { BeakIndex = -1, NoMenu = -2 };

@interface MenuBarView (Lookout)
- (void)openLookout:(id)sender;
- (void)searchLookout:(id)sender;
- (void)launchLookoutResult:(id)sender;
- (void)closeLookout;
- (void)layoutLookout;
- (void)controlTextDidChange:(NSNotification *)note;
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector;
@end

@interface NSWindow (PDLookoutBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

// Lookout, laid out as the demo: a 680pt bar, then a grouped list on the left and a preview on the right
#define LookoutW 680
#define LookoutBarH 52
#define LookoutResH 320
#define LookoutListW 313
#define LookoutRowH 28
#define LookoutHeadH 24
#define LookoutRadius 26   // ClokeOS: wie CloakServers Suche (SP_W 620, Ecke 26)

static NSColor *lookoutRGB(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static BOOL darkNow(void)
{
    return [[NSAppearance currentDrawingAppearance] _isDark];
}

// one colour in the light appearance, another in the dark
static NSColor *lightDark(NSColor *light, NSColor *dark)
{
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        return [a _isDark] ? dark : light;
    }];
}

// the demo's #eee text on the dark panels
static NSColor *ink(void)
{
    return lightDark(lookoutRGB(0x1b, 0x1b, 0x1b, 1), lookoutRGB(0xee, 0xee, 0xee, 1));
}

// the icon's shape in the light ink, worked out on the pixels so it does not depend on compositing into an image's focus
static NSImage *lightTint(NSImage *image)
{
    static NSMutableDictionary *cache;
    NSValue *key = [NSValue valueWithNonretainedObject:image];
    NSImage *done = [cache objectForKey:key];

    if (done)
        return done;

    NSBitmapImageRep *src = [NSBitmapImageRep imageRepWithData:[image TIFFRepresentation]];
    if (!src || [src bitsPerSample] != 8 || [src samplesPerPixel] != 4 || [src isPlanar])
        return nil;

    NSInteger w = [src pixelsWide], h = [src pixelsHigh], row = [src bytesPerRow];
    BOOL alphaFirst = ([src bitmapFormat] & NSAlphaFirstBitmapFormat) != 0;
    BOOL premultiplied = ([src bitmapFormat] & NSAlphaNonpremultipliedBitmapFormat) == 0;
    NSBitmapImageRep *dst = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
        bitmapFormat:[src bitmapFormat] bytesPerRow:row bitsPerPixel:32];
    if (!dst)
        return nil;

    const unsigned char *in = [src bitmapData];
    unsigned char *out = [dst bitmapData];

    for (NSInteger y = 0; y < h; y++) {
        for (NSInteger x = 0; x < w; x++) {
            const unsigned char *p = in + y * row + x * 4;
            unsigned char *q = out + y * row + x * 4;
            unsigned char a = alphaFirst ? p[0] : p[3];
            unsigned char ink = premultiplied ? (unsigned char)(a * 0xf0 / 255) : 0xf0;

            if (alphaFirst) {
                q[0] = a;
                q[1] = q[2] = q[3] = ink;
            } else {
                q[0] = q[1] = q[2] = ink;
                q[3] = a;
            }
        }
    }

    done = [[NSImage alloc] initWithSize:[image size]];
    [done addRepresentation:dst];
    if (!cache)
        cache = [[NSMutableDictionary alloc] init];
    [cache setObject:done forKey:key];
    return done;
}

// monochrome icons are drawn light on the dark bar
static void drawIcon(NSImage *image, NSRect rect)
{
    if (!darkNow()) {
        [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
        return;
    }
    NSImage *tinted = lightTint(image);
    [(tinted ?: image) drawInRect:rect fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
}

static NSFont *lookoutFont(NSString *name, CGFloat size)
{
    return [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
}

static void lookoutCentred(NSString *text, NSDictionary *attrs, CGFloat midX, CGFloat y)
{
    NSSize size = [text sizeWithAttributes:attrs];

    [text drawAtPoint:NSMakePoint(floor(midX - size.width / 2), y) withAttributes:attrs];
}

// draws the bar, the list and the preview, the field is the one real control on it
@interface LookoutView : NSView {
@public
    NSArray *hits;
    NSInteger selection;
    NSImage *glass;
    NSTextField *field;
    MenuBarView *owner;
}
@end

// ClokeOS: Neustart oder Ausschalten aus der Sitzung: loginwindow (root) hört auf diese Meldung, mit dem Schlüssel der Sitzung als Status
static void ckPowerRequest(const char *name)
{
    const char *k = getenv("PD_LOGIN_SESSION");
    int token;

    if (k == NULL || notify_register_check(name, &token) != NOTIFY_STATUS_OK)
        return;
    notify_set_state(token, strtoull(k, NULL, 16));
    notify_post(name);
    notify_cancel(token);
}

@implementation LookoutView

- (BOOL)isFlipped
{
    return YES;
}

// rows and their group headers from the top of the list, a header comes first whenever the group changes
- (NSRect)rowRect:(NSInteger)index
{
    CGFloat y = LookoutBarH + 1 + 6;
    NSString *group = nil;

    for (NSInteger i = 0; i <= index && i < (NSInteger)[hits count]; i++) {
        if (![hits[i][@"group"] isEqualToString:group]) {
            group = hits[i][@"group"];
            y += LookoutHeadH;
        }
        if (i == index)
            return NSMakeRect(6, y, LookoutListW - 12, LookoutRowH);
        y += LookoutRowH;
    }
    return NSZeroRect;
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSBezierPath *panel = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.25, 0.25) xRadius:LookoutRadius yRadius:LookoutRadius];
    NSDictionary *row = @{ NSFontAttributeName: lookoutFont(@"Inter-Regular", 13), NSForegroundColorAttributeName: ink() };
    NSDictionary *rowOn = @{ NSFontAttributeName: lookoutFont(@"Inter-Regular", 13), NSForegroundColorAttributeName: [NSColor whiteColor] };
    NSDictionary *head = @{ NSFontAttributeName: lookoutFont(@"Inter-SemiBold", 11), NSForegroundColorAttributeName: lightDark(lookoutRGB(0x1e, 0x1a, 0x27, 0.72), lookoutRGB(0xf6, 0xf3, 0xfa, 0.78)) };
    NSDictionary *grey = @{ NSFontAttributeName: lookoutFont(@"Inter-Regular", 12), NSForegroundColorAttributeName: lightDark(lookoutRGB(0x1e, 0x1a, 0x27, 0.72), lookoutRGB(0xf6, 0xf3, 0xfa, 0.78)) };   // Text auf Glas: primäre Farbe, abgestuft über Gewicht
    NSDictionary *selected = selection < (NSInteger)[hits count] ? hits[selection] : nil;
    NSString *group = nil;

    [[NSColor clearColor] set];
    NSRectFill(b);
    // ClokeOS: Glas mit Tönung aus dem Thema (Tint 0xfaf8fd / 0x1c1824) und Lichtkante, oben heller als unten
    [(darkNow() ? lookoutRGB(0x1c, 0x18, 0x24, 0.58) : lookoutRGB(0xfa, 0xf8, 0xfd, 0.55)) setFill];   // Liquid Glass: klarer als Milchglas
    [panel fill];
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:b xRadius:LookoutRadius yRadius:LookoutRadius];
    [ring appendBezierPath:[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 1, 1) xRadius:LookoutRadius - 1 yRadius:LookoutRadius - 1] bezierPathByReversingPath]];
    NSGradient *rim = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithCalibratedWhite:1 alpha:darkNow() ? .30 : .95], 0.0,
                                                                     [NSColor colorWithCalibratedWhite:1 alpha:darkNow() ? .06 : .35], 0.5,
                                                                     [NSColor colorWithCalibratedWhite:1 alpha:darkNow() ? .14 : .6], 1.0, nil];
    [NSGraphicsContext saveGraphicsState];
    [ring addClip];
    [rim drawInRect:b angle:90];
    [NSGraphicsContext restoreGraphicsState];
    [(darkNow() ? lookoutRGB(0, 0, 0, 0.35) : lookoutRGB(0, 0, 0, 0.12)) setStroke];
    [panel setLineWidth:0.5];
    [panel stroke];

    [glass drawInRect:NSMakeRect(16, (LookoutBarH - 22) / 2, 22, 22) fromRect:NSZeroRect operation:NSCompositeSourceOver
             fraction:0.6 respectFlipped:YES hints:nil];
    if (selected[@"icon"] != nil)
        [(NSImage *)selected[@"icon"] drawInRect:NSMakeRect(LookoutW - 16 - 26, (LookoutBarH - 26) / 2, 26, 26) fromRect:NSZeroRect
                            operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    if ([hits count] == 0)
        return;

    // hairlines blend over the panel, NSRectFill would copy their alpha straight in
    [(darkNow() ? lookoutRGB(255, 255, 255, 0.1) : lookoutRGB(0, 0, 0, 0.1)) setFill];
    NSRectFillUsingOperation(NSMakeRect(0, LookoutBarH, LookoutW, 1), NSCompositeSourceOver);
    [(darkNow() ? lookoutRGB(255, 255, 255, 0.08) : lookoutRGB(0, 0, 0, 0.08)) setFill];
    NSRectFillUsingOperation(NSMakeRect(LookoutListW, LookoutBarH + 1, 1, LookoutResH), NSCompositeSourceOver);

    for (NSInteger i = 0; i < (NSInteger)[hits count]; i++) {
        NSDictionary *hit = hits[i];
        NSRect r = [self rowRect:i];
        BOOL on = i == selection;

        if (NSMaxY(r) > NSMaxY(b) - 6)
            break;
        if (![hit[@"group"] isEqualToString:group]) {
            group = hit[@"group"];
            [group drawAtPoint:NSMakePoint(14, NSMinY(r) - LookoutHeadH + 8) withAttributes:head];
        }
        if (on) {
            // ClokeOS-Akzent (lila), Ecke konzentrisch zum Panel
            [lookoutRGB(0x7c, 0x5c, 0xff, 1) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:8 yRadius:8] fill];
        }
        [(NSImage *)hit[@"icon"] drawInRect:NSMakeRect(NSMinX(r) + 8, NSMidY(r) - 10, 20, 20) fromRect:NSZeroRect
                       operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
        [hit[@"name"] drawAtPoint:NSMakePoint(NSMinX(r) + 36, NSMidY(r) - 8) withAttributes:on ? rowOn : row];
    }

    // the preview pane: the big icon, or the answer of a sum
    CGFloat mid = LookoutListW + (LookoutW - LookoutListW) / 2, centre = LookoutBarH + 1 + LookoutResH / 2;

    if (selected[@"answer"] != nil) {
        lookoutCentred(selected[@"answer"], @{ NSFontAttributeName: lookoutFont(@"Inter-Light", 40),
                                            NSForegroundColorAttributeName: ink() }, mid, centre - 40);
        lookoutCentred([field stringValue], grey, mid, centre + 12);
        lookoutCentred(NSLocalizedString(@"Return copies the result", @""), grey, mid, centre + 32);
        return;
    }
    [(NSImage *)selected[@"icon"] drawInRect:NSMakeRect(mid - 48, centre - 80, 96, 96) fromRect:NSZeroRect
                        operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    lookoutCentred(selected[@"name"], @{ NSFontAttributeName: lookoutFont(@"Inter-Bold", 17),
                                      NSForegroundColorAttributeName: ink() }, mid, centre + 26);
    lookoutCentred(selected[@"path"] ? [NSString stringWithFormat:@"%@ · %@", selected[@"kind"],
                                     [selected[@"path"] stringByAbbreviatingWithTildeInPath]] : selected[@"kind"],
                grey, mid, centre + 52);
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    for (NSInteger i = 0; i < (NSInteger)[hits count]; i++) {
        if (NSPointInRect(p, [self rowRect:i])) {
            selection = i;
            [owner launchLookoutResult:nil];
            return;
        }
    }
}

@end

// a small evaluator for the calculator row, digits, + - * / % ^ and brackets only
typedef struct { const char *p; BOOL bad; } LookoutExpr;

static double lookoutSum(LookoutExpr *e);

static void lookoutSkip(LookoutExpr *e)
{
    while (*e->p == ' ')
        e->p++;
}

static double lookoutAtom(LookoutExpr *e)
{
    double v;
    char *end;

    lookoutSkip(e);
    if (*e->p == '(') {
        e->p++;
        v = lookoutSum(e);
        lookoutSkip(e);
        if (*e->p++ != ')')
            e->bad = YES;
        return v;
    }
    if (*e->p == '-') {
        e->p++;
        return -lookoutAtom(e);
    }
    v = strtod(e->p, &end);
    if (end == e->p)
        e->bad = YES;
    e->p = end;
    return v;
}

static double lookoutPower(LookoutExpr *e)
{
    double base = lookoutAtom(e);

    lookoutSkip(e);
    if (*e->p == '^') {
        e->p++;
        return pow(base, lookoutPower(e));
    }
    return base;
}

static double lookoutProduct(LookoutExpr *e)
{
    double v = lookoutPower(e);

    for (;;) {
        char op;

        lookoutSkip(e);
        op = *e->p;
        if (op != '*' && op != '/' && op != '%')
            return v;
        e->p++;
        double r = lookoutPower(e);

        v = op == '*' ? v * r : op == '/' ? v / r : fmod(v, r);
    }
}

static double lookoutSum(LookoutExpr *e)
{
    double v = lookoutProduct(e);

    for (;;) {
        char op;

        lookoutSkip(e);
        op = *e->p;
        if (op != '+' && op != '-')
            return v;
        e->p++;
        v = op == '+' ? v + lookoutProduct(e) : v - lookoutProduct(e);
    }
}

// a sum when the text is only maths and has an operator in it
static NSString *lookoutAnswer(NSString *text)
{
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789.+-*/%^() "];
    LookoutExpr e;
    double v;

    if ([[text stringByTrimmingCharactersInSet:allowed] length] > 0 ||
        [text rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].location == NSNotFound ||
        [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"+-*/%^"]].location == NSNotFound)
        return nil;
    e.p = [text UTF8String];
    e.bad = NO;
    v = lookoutSum(&e);
    lookoutSkip(&e);
    if (e.bad || *e.p != '\0' || !isfinite(v))
        return nil;
    return [NSString stringWithFormat:@"%.12g", v];
}

// ClokeOS: Programmsymbole wie im Dock und im Launchpad: erst die Liquid-Glass-Symbole des Docks, dann das Symbol im Bundle,
// sonst ein Ersatz. -[NSWorkspace iconForFile:] hängt auf PureDarwin 26.5 bei Bundles ohne Symbol.
static NSImage *ckAppIcon(NSString *path)
{
    NSString *key = [[[[path lastPathComponent] stringByDeletingPathExtension] lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    if ([key isEqualToString:@"fundus"]) key = @"files";
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:[NSString stringWithFormat:@"/System/Library/CoreServices/Dock.app/Contents/Resources/%@.png", key]];
    if (img) return img;
    NSBundle *b = [NSBundle bundleWithPath:path];
    NSString *res = [b resourcePath], *file = [b objectForInfoDictionaryKey:@"CFBundleIconFile"];
    NSMutableArray *c = [NSMutableArray array];
    if ([file length]) {
        [c addObject:[res stringByAppendingPathComponent:file]];
        [c addObject:[[res stringByAppendingPathComponent:file] stringByAppendingPathExtension:@"png"]];
        [c addObject:[[res stringByAppendingPathComponent:file] stringByAppendingPathExtension:@"icns"]];
    }
    [c addObject:[res stringByAppendingPathComponent:@"AppIcon.png"]];
    for (NSString *f in c)
        if ((img = [[NSImage alloc] initWithContentsOfFile:f])) return img;
    NSString *letter = [[[path lastPathComponent] substringToIndex:1] uppercaseString];
    return [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 6, 6) xRadius:12 yRadius:12];
        [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:.62 green:.60 blue:.70 alpha:1]
                                       endingColor:[NSColor colorWithCalibratedRed:.33 green:.31 blue:.40 alpha:1]] drawInBezierPath:p angle:-90];
        NSDictionary *at = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:28], NSForegroundColorAttributeName: [NSColor whiteColor] };
        NSSize sz = [letter sizeWithAttributes:at];
        [letter drawAtPoint:NSMakePoint(NSMidX(r) - sz.width / 2, NSMidY(r) - sz.height / 2) withAttributes:at];
        return YES;
    }];
}

// a home folder's icon, Finder's own artwork when it has one for that folder
static NSImage *lookoutFolderIcon(NSString *path)
{
    NSDictionary *special = @{ @"Documents": @"folder-documents", @"Downloads": @"folder-download", @"Desktop": @"user-desktop",
                               @"Music": @"folder-music", @"Pictures": @"folder-pictures", @"Movies": @"folder-videos" };
    NSString *name = special[[path lastPathComponent]] ?: @"folder";
    NSString *file = [NSString stringWithFormat:@"/System/Library/CoreServices/Finder.app/Contents/Resources/%@.png", name];
    NSImage *icon = [[NSImage alloc] initWithContentsOfFile:file];

    return icon ?: [[NSWorkspace sharedWorkspace] iconForFile:path];
}

// 3 for a prefix, 2 for a word that starts with it, 1 for anywhere in the name
static NSInteger lookoutScore(NSString *name, NSString *query)
{
    NSString *n = [name lowercaseString], *q = [query lowercaseString];

    if ([n hasPrefix:q])
        return 3;
    for (NSString *word in [n componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ._-"]]) {
        if ([word hasPrefix:q])
            return 2;
    }
    return [n rangeOfString:q].location != NSNotFound ? 1 : 0;
}

@implementation MenuBarView

static NSImage *loadImage(NSString *name)
{
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"png"];

    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}

- (id)initWithFrame:(NSRect)frame
{
    NSMutableArray *status = [NSMutableArray array];
    NSImage *image;

    self = [super initWithFrame:frame];
    _titleRects = [[NSMutableArray alloc] init];
    _beak = loadImage(@"beak");
    // wi-fi is drawn live from PDWiFi, left of these
    // ClokeOS: rechts wie CloakServer ... Lupe (Spotlight), Kontrollzentrum, Uhr
    for (NSString *name in @[ @"volume", @"battery", @"search", @"cc" ]) {
        image = loadImage(name);
        if (image != nil) {
            [status addObject:image];
        }
    }
    _status = status;
    _open = NoMenu;
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(backdropChanged:)
                                                            name:@"com.clokeos.MenuBarBackdropChanged" object:nil];
    // ClokeOS: die Suche öffnet sich auch über eine verteilte Mitteilung (Tastenkürzel, andere Programme);
    // CLOKEOS_LOOKOUT_QUERY=<text> öffnet sie nach dem Start mit diesem Text (Test in der VM)
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(openLookout:)
                                                            name:@"com.clokeos.Spotlight.open" object:nil];
    if (getenv("CLOKEOS_LOOKOUT_QUERY"))
        [self performSelector:@selector(testLookout) withObject:nil afterDelay:3];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wifiChanged:) name:PDWiFiChangedNotification object:nil];
    [PDWiFi shared];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wifiChanged:) name:SoundChangedNotification object:nil];
    [SoundMenu shared];
    return self;
}

- (void)wifiChanged:(NSNotification *)note
{
    [self setNeedsDisplay:YES];
}

// the left edge of the speaker's slot, the first image of the status items
- (CGFloat)volumeX
{
    return NSWidth([self bounds]) - ItemPad - [self widthOfText:[self clockText] bold:NO] - [_status count] * (IconSize + 2 * ItemPad);
}

// the left edge of the wi-fi glyph's slot, the first status item left of the image ones
- (CGFloat)wifiX
{
    return NSWidth([self bounds]) - ItemPad - [self widthOfText:[self clockText] bold:NO] - ([_status count] + 1) * (IconSize + 2 * ItemPad);
}

- (void)setDelegate:(id<MenuBarViewDelegate>)delegate
{
    _delegate = delegate;
}

- (void)setMenuData:(NSDictionary *)menuData
{
    _menuData = menuData;
    [self setNeedsDisplay:YES];
}

- (void)tick:(NSTimer *)timer
{
    [self setNeedsDisplay:YES];
}

- (NSFont *)fontBold:(BOOL)bold
{
    NSFont *font = [NSFont menuBarFontOfSize:FontSize];

    if (bold)
        font = [[NSFontManager sharedFontManager] convertFont:font toHaveTrait:NSBoldFontMask];
    return font;
}

- (NSArray *)topItems
{
    return [_menuData objectForKey:@"items"];
}

// the first top-level menu carries the app's name, shown bold as on macOS
- (NSString *)titleAtIndex:(NSUInteger)i
{
    NSDictionary *item = [[self topItems] objectAtIndex:i];
    NSString *title = [item objectForKey:@"title"];

    if (i == 0 && [title length] == 0)
        title = [[item objectForKey:@"submenu"] objectForKey:@"title"];
    return title ? title : @"";
}

- (void)drawText:(NSString *)text bold:(BOOL)bold atX:(CGFloat)x
{
    NSFont *font = [self fontBold:bold];
    // ClokeOS: menubar_fg aus CloakServers Thema
    NSDictionary *attrs = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : lightDark(lookoutRGB(0x16, 0x13, 0x1e, 1), lookoutRGB(0xf6, 0xf3, 0xfa, 1)) };
    CGFloat lineHeight = [font ascender] - [font descender];

    [text drawAtPoint:NSMakePoint(x, floor((MenuBarHeight - lineHeight) / 2)) withAttributes:attrs];
}

- (CGFloat)widthOfText:(NSString *)text bold:(BOOL)bold
{
    return [text sizeWithAttributes:@{ NSFontAttributeName : [self fontBold:bold] }].width;
}

- (void)drawHighlight:(NSRect)rect
{
    // ClokeOS: Glaskapsel 22 hoch mit Lichtkante oben, wie CloakServers geöffnetes Menü
    NSRect r = NSMakeRect(NSMinX(rect), floor((MenuBarHeight - 22) / 2), NSWidth(rect), 22);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:11 yRadius:11];
    BOOL dark = darkNow();

    [[NSColor colorWithCalibratedWhite:1 alpha:dark ? 0.16 : 0.63] setFill];
    [path fill];
    NSGradient *rim = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithCalibratedWhite:1 alpha:dark ? .34 : .9], 0.0,
                                                                     [NSColor colorWithCalibratedWhite:1 alpha:0], 0.4,
                                                                     [NSColor colorWithCalibratedWhite:1 alpha:dark ? .1 : .35], 1.0, nil];
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:r xRadius:11 yRadius:11];
    [ring appendBezierPath:[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 1, 1) xRadius:10 yRadius:10] bezierPathByReversingPath]];
    [NSGraphicsContext saveGraphicsState];
    [ring addClip];
    [rim drawInRect:r angle:-90];
    [NSGraphicsContext restoreGraphicsState];
}

// Settings' Date & Time switches, read on every tick so a change shows within the minute
- (NSString *)clockText
{
    static NSDateFormatter *dayFormat, *timeFormat;
    static NSString *current;
    id h24, date, iso;
    NSString *dayPattern, *timePattern, *wanted, *now;

    CFPreferencesAppSynchronize(CFSTR("org.puredarwin.MenuBar"));
    h24 = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Clock24"), CFSTR("org.puredarwin.MenuBar")));
    date = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("ShowDate"), CFSTR("org.puredarwin.MenuBar")));
    iso = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("ISO8601"), CFSTR("org.puredarwin.MenuBar")));

    // the locale orders and names the day, j takes its 12 or 24 hour clock unless Clock24 says otherwise
    if ([iso boolValue]) {
        dayPattern = @"yyyy-MM-dd";
        timePattern = @"HH:mm";
    }
    else {
        dayPattern = [NSDateFormatter dateFormatFromTemplate:@"EEEMMMd" options:0 locale:nil];
        timePattern = [NSDateFormatter dateFormatFromTemplate:h24 == nil ? @"jmm" : [h24 boolValue] ? @"HHmm" : @"hmma"
                                                       options:0 locale:nil];
    }
    if (date != nil && ![date boolValue])
        dayPattern = nil;
    wanted = [NSString stringWithFormat:@"%@|%@", dayPattern ?: @"", timePattern];
    if (dayFormat == nil) {
        dayFormat = [[NSDateFormatter alloc] init];
        timeFormat = [[NSDateFormatter alloc] init];
    }
    if (![wanted isEqualToString:current]) {
        current = [wanted copy];
        if (dayPattern != nil)
            [dayFormat setDateFormat:dayPattern];
        [timeFormat setDateFormat:timePattern];
    }
    now = [timeFormat stringFromDate:[NSDate date]];
    if (dayPattern == nil)
        return now;
    return [NSString stringWithFormat:[iso boolValue] ? @"%@ %@" : @"%@  %@", [dayFormat stringFromDate:[NSDate date]], now];
}

// ClokeOS: die Leiste zeichnet sich im Erscheinungsbild, das zum Hintergrundbild unter ihr passt (vom Dock gemessen),
// nicht nach dem Systemmodus; ohne Messung gilt der Systemmodus. Menüs und Panels folgen weiter dem System.
static NSAppearance *backdropAppearance(void)
{
    CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Dock"));
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("ClokeMenuBarDarkBackdrop"), CFSTR("org.puredarwin.Dock"));
    if (!v) return nil;
    BOOL dark = CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue(v);
    CFRelease(v);
    return [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

- (void)drawRect:(NSRect)dirty
{
    if (_ntStrip) { [self drawNTStrip]; return; }
    NSAppearance *a = backdropAppearance();
    if (a) [a performAsCurrentDrawingAppearance:^{ [self drawBar:dirty]; }];
    else [self drawBar:dirty];
}

- (void)setNTStrip:(BOOL)on
{
    _ntStrip = on;
    [self setNeedsDisplay:YES];
}

// NT-Modus: die Menüs stehen in der Titelleiste des Fensters rechts neben der Ampel (die Leiste deckt den Titel ab).
// Farbe wie PD-AppKits Titelleiste (hell e2e2e2, gemessen); das Programmmenü (Index 0) entfällt wie unter Windows
- (void)drawNTStrip
{
    NSRect b = [self bounds];
    BOOL dark = darkNow();
    // Farbe der Titelleiste vom Compositor (com.clokeos.focus.titlecolor, ARGB), sonst PDs helles Grau
    static int colorToken = -1;
    uint64_t argb = 0;
    if (colorToken < 0 && notify_register_check("com.clokeos.focus.titlecolor", &colorToken) != NOTIFY_STATUS_OK) colorToken = -1;
    if (colorToken >= 0) notify_get_state(colorToken, &argb);
    NSColor *bar = (argb >> 24) == 0xff ? lookoutRGB(argb >> 16 & 255, argb >> 8 & 255, argb & 255, 1)
                                        : (dark ? lookoutRGB(0x2c, 0x2c, 0x2e, 1) : lookoutRGB(0xe2, 0xe2, 0xe2, 1));
    CGFloat luma = (argb >> 24) == 0xff ? (0.2126 * (argb >> 16 & 255) + 0.7152 * (argb >> 8 & 255) + 0.0722 * (argb & 255)) / 255 : (dark ? 0.2 : 0.9);
    [bar setFill];
    NSRectFill(b);
    NSColor *textColor = luma < 0.5 ? lookoutRGB(0xf6, 0xf3, 0xfa, 1) : lookoutRGB(0x16, 0x13, 0x1e, 1);
    [_titleRects removeAllObjects];
    NSUInteger count = [[self topItems] count];
    CGFloat x = 6;
    for (NSUInteger i = 0; i < count; i++) {
        if (i == 0) { [_titleRects addObject:[NSValue valueWithRect:NSZeroRect]]; continue; }
        NSString *title = [self titleAtIndex:i];
        CGFloat w = [self widthOfText:title bold:NO] + 2 * ItemPad;
        NSRect rect = NSMakeRect(x, 0, w, NSHeight(b));
        if (_open == (NSInteger)i) {
            [(dark ? lookoutRGB(255, 255, 255, .08) : lookoutRGB(0, 0, 0, .06)) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 1, 3) xRadius:4 yRadius:4] fill];
        }
        {
            // auf der Mittellinie der Ampel: Großbuchstabenhöhe mittig in der Leiste (die Leiste deckt die Titelleiste genau ab)
            NSFont *ft = [self fontBold:NO];
            NSDictionary *at = @{ NSFontAttributeName: ft, NSForegroundColorAttributeName: textColor };
            CGFloat mid = NSMidY(b);
            CGFloat y = [self isFlipped] ? mid + [ft capHeight] / 2 - [ft ascender] : mid - [ft capHeight] / 2 + [ft descender];
            // gemessen: Ampelmitte 231,5, Schrift (Groß- und Kleinbuchstaben gemittelt) 233,5 → 2 Pixel höher
            y += [self isFlipped] ? -2 : 2;
            [title drawAtPoint:NSMakePoint(x + ItemPad, round(y)) withAttributes:at];
        }
        [_titleRects addObject:[NSValue valueWithRect:rect]];
        x += w;
    }
}

- (void)backdropChanged:(NSNotification *)n
{
    [self setNeedsDisplay:YES];
}

- (void)drawBar:(NSRect)dirty
{
    NSRect bounds = [self bounds], beakRect, rect;
    NSString *clock = [self clockText];
    NSUInteger count = [[self topItems] count];
    CGFloat x, w;

    // ClokeOS: die Leiste ist durchsichtig, nur ein leichter Schleier hält die Schrift lesbar (CloakServers paint_menubar)
    [[NSColor clearColor] setFill];
    NSRectFill(bounds);
    NSGradient *veil = darkNow() ? [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0 alpha:.10] endingColor:[NSColor colorWithCalibratedWhite:0 alpha:.28]]
                                 : [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:1 alpha:.12] endingColor:[NSColor colorWithCalibratedWhite:1 alpha:.32]];
    [veil drawInRect:bounds angle:90];

    [_titleRects removeAllObjects];
    beakRect = NSMakeRect(4, 0, IconSize + 2 * 6, MenuBarHeight);
    if (_open == BeakIndex)
        [self drawHighlight:beakRect];
    drawIcon(_beak, NSMakeRect(NSMinX(beakRect) + 6, (MenuBarHeight - IconSize) / 2, IconSize, IconSize));

    x = NSMaxX(beakRect) + 2;
    for (NSUInteger i = 0; i < count; i++) {
        NSString *title = [self titleAtIndex:i];

        w = [self widthOfText:title bold:i == 0] + 2 * ItemPad;
        rect = NSMakeRect(x, 0, w, MenuBarHeight);
        if (_open == (NSInteger)i)
            [self drawHighlight:rect];
        [self drawText:title bold:i == 0 atX:x + ItemPad];
        [_titleRects addObject:[NSValue valueWithRect:rect]];
        x += w;
    }

    x = NSWidth(bounds) - ItemPad - [self widthOfText:clock bold:NO];
    [self drawText:clock bold:NO atX:x];
    for (NSImage *image in [_status reverseObjectEnumerator]) {
        x -= IconSize + 2 * ItemPad;
        // the speaker is highlighted while its menu is open and faint when the output is silent
        if (image == [_status firstObject] && [[SoundMenu shared] isOpen])
            [self drawHighlight:NSMakeRect(x, 0, IconSize + 2 * ItemPad, MenuBarHeight)];
        if (image == [_status firstObject] && [[SoundMenu shared] silent])
            [image drawInRect:NSMakeRect(x + ItemPad, (MenuBarHeight - IconSize) / 2, IconSize, IconSize) fromRect:NSZeroRect
                    operation:NSCompositeSourceOver fraction:0.35];
        else
            drawIcon(image, NSMakeRect(x + ItemPad, (MenuBarHeight - IconSize) / 2, IconSize, IconSize));
    }
    // the signal of the joined network, faint with the radio off, nothing without the hardware
    PDWiFi *wifi = [PDWiFi shared];
    if (wifi.hardware) {
        x -= IconSize + 2 * ItemPad;
        if ([[WiFiMenu shared] isOpen])
            [self drawHighlight:NSMakeRect(x, 0, IconSize + 2 * ItemPad, MenuBarHeight)];
        PDDrawWiFiGlyph(NSMakeRect(x + ItemPad, (MenuBarHeight - IconSize) / 2, IconSize, IconSize), wifi.current ? [wifi.current bars] : 0,
                        [ink() colorWithAlphaComponent:wifi.powered ? 1 : 0.35], NO);
    }
}

- (void)layoutLookout
{
    NSRect screen = [[NSScreen mainScreen] frame];
    CGFloat h = LookoutBarH + ([_lookoutResults count] > 0 ? 1 + LookoutResH : 0);
    // the bar stays put a little above the middle, the results open under it
    CGFloat top = NSMaxY(screen) - floor(NSHeight(screen) * 0.22);
    LookoutView *view = (LookoutView *)[_lookoutWindow contentView];

    view->hits = _lookoutResults;
    view->selection = _lookoutSelection;
    [_lookoutWindow setFrame:NSMakeRect(floor(NSMidX(screen) - LookoutW / 2), top - h, LookoutW, h) display:YES];
    [_lookoutField setFrame:NSMakeRect(48, (LookoutBarH - 32) / 2, LookoutW - 48 - 56, 32)];
    [_lookoutWindow _setBackgroundBlurInset:0 radius:LookoutRadius];
    // a resize swaps the backing store, draw into the new one now rather than on some later pass
    [view setNeedsDisplay:YES];
    [_lookoutWindow displayIfNeeded];
}

- (void)testLookout
{
    [self openLookout:nil];
    [_lookoutField setStringValue:[NSString stringWithUTF8String:getenv("CLOKEOS_LOOKOUT_QUERY")]];
    [self searchLookout:nil];
}

- (void)openLookout:(id)sender
{
    if (_lookoutWindow == nil) {
        LookoutView *view = [[LookoutView alloc] initWithFrame:NSMakeRect(0, 0, LookoutW, LookoutBarH)];

        _lookoutWindow = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, LookoutW, LookoutBarH)
                                                       styleMask:NSBorderlessWindowMask
                                                         backing:NSBackingStoreBuffered defer:NO];
        // a modal panel takes the keyboard while it is up, menu levels never do
        [_lookoutWindow setLevel:NSModalPanelWindowLevel];
        [_lookoutWindow setOpaque:NO];
        [_lookoutWindow setBackgroundColor:[NSColor clearColor]];
        [_lookoutWindow setContentView:view];
        [view setAutoresizesSubviews:NO];
        _lookoutField = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [_lookoutField setBordered:NO];
        [_lookoutField setBezeled:NO];
        [_lookoutField setDrawsBackground:NO];
        [_lookoutField setFont:lookoutFont(@"Inter-Light", 24)];
        [_lookoutField setTextColor:ink()];
        // the cell draws the placeholder where the field editor puts the text
        [[_lookoutField cell] setPlaceholderAttributedString:[[NSAttributedString alloc] initWithString:NSLocalizedString(@"Lookout Search", @"")
            attributes:@{ NSFontAttributeName: lookoutFont(@"Inter-Light", 24), NSForegroundColorAttributeName: lightDark(lookoutRGB(0x9a, 0x9a, 0x9a, 1), lookoutRGB(0x7a, 0x7a, 0x7a, 1)) }]];
        [_lookoutField setTarget:self];
        [_lookoutField setAction:@selector(searchLookout:)];
        [_lookoutField setDelegate:self];
        [view addSubview:_lookoutField];
        view->field = _lookoutField;
        view->owner = self;
        view->glass = [[NSImage alloc] initWithContentsOfFile:[[NSBundle mainBundle] pathForResource:@"search-large" ofType:@"png"]];
        _lookoutResults = [[NSMutableArray alloc] init];
    }
    [_lookoutField setStringValue:@""];
    [_lookoutResults removeAllObjects];
    _lookoutSelection = 0;
    [self layoutLookout];
    // the cell sets the field editor up from its colour when it takes focus, so the concrete ink goes in first
    NSColor *text = darkNow() ? lookoutRGB(0xee, 0xee, 0xee, 1) : lookoutRGB(0x1b, 0x1b, 0x1b, 1);
    [_lookoutField setTextColor:text];
    [_lookoutWindow makeKeyAndOrderFront:nil];
    [_lookoutWindow makeFirstResponder:_lookoutField];

    // the cell hands the editor its text colour, the caret colour is the editor's own
    NSText *editor = [_lookoutWindow fieldEditor:YES forObject:_lookoutField];
    if ([editor isKindOfClass:[NSTextView class]])
        [(NSTextView *)editor setInsertionPointColor:text];
}

// every installed app once, Finder from CoreServices with them
- (NSArray *)lookoutApplications
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *apps = [NSMutableArray array];

    for (NSString *root in @[ @"/Applications", @"/System/Applications", @"/System/Library/CoreServices" ]) {
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
        NSString *relative;

        while ((relative = [enumerator nextObject]) != nil) {
            if (![[relative pathExtension] isEqualToString:@"app"])
                continue;
            // an app bundle holds nothing else worth listing
            [enumerator skipDescendants];

            NSString *name = [[relative lastPathComponent] stringByDeletingPathExtension];

            // the rest of CoreServices is the desktop itself, not something to open
            // ClokeOS: Fundus ist der Finder, Launchpad gehört dazu
            if ([root hasSuffix:@"CoreServices"] && ![name isEqualToString:@"Fundus"])
                continue;
            [apps addObject:@{ @"name": name, @"path": [root stringByAppendingPathComponent:relative] }];
        }
    }
    return apps;
}

- (void)searchLookout:(id)sender
{
    NSString *query = [[_lookoutField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    NSMutableArray *apps = [NSMutableArray array], *actions = [NSMutableArray array], *folders = [NSMutableArray array];
    NSString *answer = lookoutAnswer(query);
    NSComparator byScore = ^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        NSInteger a = [x[@"score"] integerValue], b = [y[@"score"] integerValue];

        return a > b ? NSOrderedAscending : a < b ? NSOrderedDescending : [x[@"name"] caseInsensitiveCompare:y[@"name"]];
    };
    NSString *terminal = nil, *finder = nil;

    [_lookoutResults removeAllObjects];
    _lookoutSelection = 0;
    if ([query length] == 0) {
        [self layoutLookout];
        return;
    }
    if (answer != nil)
        [_lookoutResults addObject:@{ @"group": NSLocalizedString(@"Calculator", @""), @"name": [NSString stringWithFormat:@"%@ = %@", query, answer],
                                        @"kind": NSLocalizedString(@"Calculator", @""), @"answer": answer, @"action": @"copy",
                                        @"icon": ckAppIcon(@"/Applications/Calculator.app") }];

    for (NSDictionary *app in [self lookoutApplications]) {
        // Finder.app is shown as Files, its bundle keeps the Finder name for compatibility
        BOOL isFinder = [app[@"name"] isEqualToString:@"Fundus"];
        NSString *shown = app[@"name"];
        NSInteger score = MAX(lookoutScore(shown, query), isFinder ? MAX(lookoutScore(@"Files", query), lookoutScore(@"Finder", query)) : 0);

        if ([app[@"name"] isEqualToString:@"Terminal"])
            terminal = app[@"path"];
        if (isFinder)
            finder = app[@"path"];
        if (score > 0)
            [apps addObject:@{ @"name": shown, @"path": app[@"path"], @"kind": NSLocalizedString(@"Application", @""), @"action": @"open",
                               @"score": @(score), @"icon": ckAppIcon(app[@"path"]) }];
    }
    for (NSArray *verb in @[ @[ NSLocalizedString(@"About ClokeOS", @""), @"about", NSLocalizedString(@"System", @"") ], @[ NSLocalizedString(@"New Terminal Window", @""), @"open", NSLocalizedString(@"Action", @""), terminal ?: @"" ],
                             @[ NSLocalizedString(@"New Fundus Window", @""), @"open", NSLocalizedString(@"Action", @""), finder ?: @"" ] ]) {
        NSInteger score = lookoutScore(verb[0], query);
        NSString *target = [verb count] > 3 ? verb[3] : nil;

        if (score > 0 && (target == nil || [target length] > 0))
            [actions addObject:@{ @"name": verb[0], @"action": verb[1], @"kind": verb[2], @"score": @(score), @"target": target ?: @"",
                                  @"icon": [target length] ? ckAppIcon(target)
                                                    : ([[NSImage alloc] initWithContentsOfFile:[[NSBundle mainBundle] pathForResource:@"beak-large" ofType:@"png"]]
                                                       ?: ckAppIcon(@"/System/Library/CoreServices/Fundus.app")) }];
    }
    // the folders a person keeps things in, one level under home
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:NSHomeDirectory() error:NULL]) {
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:name];
        BOOL dir = NO;
        NSInteger score = lookoutScore(name, query);

        if ([name hasPrefix:@"."] || score == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&dir] || !dir)
            continue;
        [folders addObject:@{ @"name": name, @"path": path, @"kind": NSLocalizedString(@"Folder", @""), @"action": @"open", @"score": @(score),
                              @"icon": lookoutFolderIcon(path) }];
    }
    [apps sortUsingComparator:byScore];
    [actions sortUsingComparator:byScore];
    [folders sortUsingComparator:byScore];

    // the best of everything leads as the top hit, then each group without it
    NSMutableArray *all = [NSMutableArray arrayWithArray:apps];

    [all addObjectsFromArray:actions];
    [all addObjectsFromArray:folders];
    [all sortUsingComparator:byScore];
    if ([all count] > 0) {
        NSMutableDictionary *top = [all[0] mutableCopy];

        top[@"group"] = NSLocalizedString(@"Top Hit", @"");
        [_lookoutResults addObject:top];
    }
    for (NSArray *group in @[ @[ NSLocalizedString(@"Applications", @""), apps ], @[ NSLocalizedString(@"Actions", @""), actions ], @[ NSLocalizedString(@"Folders", @""), folders ] ]) {
        for (NSDictionary *hit in group[1]) {
            NSMutableDictionary *row;

            if ([all count] > 0 && hit == all[0])
                continue;
            row = [hit mutableCopy];
            row[@"group"] = group[0];
            [_lookoutResults addObject:row];
        }
    }
    // a missing icon is left out of the row
    for (NSMutableDictionary *hit in _lookoutResults) {
        if ([hit isKindOfClass:[NSMutableDictionary class]] && hit[@"icon"] == [NSNull null])
            [hit removeObjectForKey:@"icon"];
    }
    [self layoutLookout];
}

- (void)controlTextDidChange:(NSNotification *)note
{
    if ([note object] == _lookoutField)
        [self searchLookout:nil];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector
{
    NSInteger count = (NSInteger)[_lookoutResults count];

    if (control != _lookoutField)
        return NO;
    if (selector == @selector(moveDown:) || selector == @selector(moveUp:)) {
        _lookoutSelection = MAX(0, MIN(count - 1, _lookoutSelection + (selector == @selector(moveDown:) ? 1 : -1)));
        [self layoutLookout];
        return YES;
    }
    if (selector == @selector(insertNewline:)) {
        [self launchLookoutResult:nil];
        return YES;
    }
    // Esc clears the search first and closes on the second press
    if (selector == @selector(cancelOperation:)) {
        // mid-edit the text lives in the field editor, the field's own value can trail it
        if ([[textView string] length] > 0) {
            // edited like a person would, so the editor's selection stays valid (setString: mid-command crashed it)
            [textView selectAll:nil];
            [textView deleteBackward:nil];
            [self searchLookout:nil];
        } else {
            // the editor is still inside this command, so it ends editing on the next pass
            [self performSelector:@selector(closeLookout) withObject:nil afterDelay:0];
        }
        return YES;
    }
    return NO;
}

// editing ends before the panel goes, a hidden field editor left first responder took no keys on the next open
- (void)closeLookout
{
    [_lookoutWindow makeFirstResponder:_lookoutWindow];
    [_lookoutWindow orderOut:nil];
}

- (void)toggleLookout
{
    if ([_lookoutWindow isVisible])
        [self closeLookout];
    else
        [self openLookout:nil];
}

- (void)launchLookoutResult:(id)sender
{
    NSInteger index = ((LookoutView *)[_lookoutWindow contentView])->selection;
    NSDictionary *hit;

    if (index < 0 || index >= (NSInteger)[_lookoutResults count])
        return;
    hit = _lookoutResults[index];
    [self closeLookout];
    if ([hit[@"action"] isEqualToString:@"copy"]) {
        NSPasteboard *pb = [NSPasteboard generalPasteboard];

        [pb declareTypes:@[ NSStringPboardType ] owner:nil];
        [pb setString:hit[@"answer"] forType:NSStringPboardType];
    } else if ([hit[@"action"] isEqualToString:@"about"]) {
        [[AboutPanel sharedPanel] show];
    } else if ([hit[@"kind"] isEqualToString:@"Folder"]) {
        [[NSWorkspace sharedWorkspace] openFile:hit[@"path"]];
    } else {
        [[NSWorkspace sharedWorkspace] launchApplication:[hit[@"target"] length] ? hit[@"target"] : hit[@"path"]];
    }
}

// rebuilds a published menu as a real NSMenu whose items report their index path
- (NSMenu *)menuFromData:(NSDictionary *)data path:(NSArray *)path
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:[data objectForKey:@"title"] ?: @""];
    NSArray *items = [data objectForKey:@"items"];

    [menu setAutoenablesItems:NO];
    for (NSUInteger i = 0; i < [items count]; i++) {
        NSDictionary *d = [items objectAtIndex:i];
        NSArray *here = [path arrayByAddingObject:[NSNumber numberWithUnsignedInteger:i]];
        NSMenuItem *item;

        if ([[d objectForKey:@"isSeparator"] boolValue]) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        item = [[NSMenuItem alloc] initWithTitle:[d objectForKey:@"title"] ?: @""
                                          action:@selector(pick:)
                                   keyEquivalent:[d objectForKey:@"keyEquivalent"] ?: @""];
        [item setKeyEquivalentModifierMask:[[d objectForKey:@"keyEquivalentModifierMask"] unsignedIntegerValue]];
        [item setTarget:self];
        [item setRepresentedObject:here];
        [item setEnabled:[[d objectForKey:@"enabled"] boolValue]];
        [item setState:[[d objectForKey:@"state"] integerValue]];
        if ([d objectForKey:@"submenu"] != nil)
            [item setSubmenu:[self menuFromData:[d objectForKey:@"submenu"] path:here]];
        [menu addItem:item];
    }
    return menu;
}

// the system menu from the demo: about, settings, a terminal, then power
- (NSMenu *)beakMenu
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"PureDarwin"];
    NSMenuItem *item;

    [menu setAutoenablesItems:NO];
    item = [menu addItemWithTitle:NSLocalizedString(@"About ClokeOS", @"") action:@selector(openAbout:) keyEquivalent:@""];
    [item setTarget:self];
    [menu addItem:[NSMenuItem separatorItem]];
    item = [menu addItemWithTitle:NSLocalizedString(@"Settings\u2026", @"") action:@selector(openSettings:) keyEquivalent:@""];
    [item setTarget:self];
    [menu addItem:[NSMenuItem separatorItem]];
    item = [menu addItemWithTitle:@"Terminal" action:@selector(openTerminal:) keyEquivalent:@""];
    [item setTarget:self];
    [menu addItem:[NSMenuItem separatorItem]];
    [[menu addItemWithTitle:NSLocalizedString(@"Sleep", @"") action:NULL keyEquivalent:@""] setEnabled:NO];
    // Neustart und Ausschalten gehen über loginwindow und gibt es nur in einer Sitzung, die es gestartet hat
    BOOL power = getenv("PD_LOGIN_SESSION") != NULL;
    item = [menu addItemWithTitle:NSLocalizedString(@"Restart\u2026", @"") action:power ? @selector(restartMachine:) : NULL keyEquivalent:@""];
    [item setTarget:self]; [item setEnabled:power];
    item = [menu addItemWithTitle:NSLocalizedString(@"Restart in Recovery\u2026", @"") action:power ? @selector(restartRecovery:) : NULL keyEquivalent:@""];
    [item setTarget:self]; [item setEnabled:power];
    item = [menu addItemWithTitle:NSLocalizedString(@"Shut Down\u2026", @"") action:power ? @selector(shutDownMachine:) : NULL keyEquivalent:@""];
    [item setTarget:self]; [item setEnabled:power];

    // a session loginwindow started belongs to a person, the root desktop has nobody to log out
    if (getuid() != 0) {
        struct passwd *pw = getpwuid(getuid());
        NSString *who = pw && pw->pw_gecos && pw->pw_gecos[0] ? [NSString stringWithUTF8String:pw->pw_gecos] :
                        pw ? [NSString stringWithUTF8String:pw->pw_name] : @"";

        [menu addItem:[NSMenuItem separatorItem]];
        item = [menu addItemWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Log Out %@\u2026", @""), who]
                               action:@selector(logOut:) keyEquivalent:@""];
        [item setTarget:self];
    }
    return menu;
}

// the session is one process group, so ending the group ends every app in it and loginwindow comes back
- (void)logOut:(id)sender
{
    kill(0, SIGTERM);
}

- (void)restartMachine:(id)sender { ckPowerRequest("org.puredarwin.loginwindow.restart"); }
- (void)restartRecovery:(id)sender { ckPowerRequest("org.clokeos.loginwindow.recovery"); }
- (void)shutDownMachine:(id)sender { ckPowerRequest("org.puredarwin.loginwindow.shutdown"); }

- (void)openAbout:(id)sender
{
    [[AboutPanel sharedPanel] show];
}

- (void)openSettings:(id)sender
{
    [[NSWorkspace sharedWorkspace] launchApplication:@"/Applications/Settings.app"];
}

- (void)openTerminal:(id)sender
{
    [[NSWorkspace sharedWorkspace] launchApplication:@"/Applications/Utilities/Terminal.app"];
}

- (void)pick:(NSMenuItem *)item
{
    [_delegate menuBarView:self pickedPath:[item representedObject]];
}

// the menu for the beak (-1) or an app title, and where it drops down from
- (NSMenu *)menuAtIndex:(NSInteger)i left:(CGFloat *)left
{
    NSDictionary *sub;
    NSRect rect;

    if (i == BeakIndex) {
        *left = 4;
        return [self beakMenu];
    }
    rect = [[_titleRects objectAtIndex:i] rectValue];
    sub = [[[self topItems] objectAtIndex:i] objectForKey:@"submenu"];
    *left = NSMinX(rect);
    return sub ? [self menuFromData:sub path:@[ [NSNumber numberWithUnsignedInteger:i] ]] : nil;
}

// the other titles, in screen coordinates, so sliding onto one switches menus as on macOS
- (NSArray *)exitRectsExcept:(NSInteger)open indexes:(NSMutableArray *)indexes
{
    NSMutableArray *rects = [NSMutableArray array];
    NSRect beak = NSMakeRect(4, 0, IconSize + 2 * 6, MenuBarHeight);

    for (NSInteger i = BeakIndex; i < (NSInteger)[_titleRects count]; i++) {
        NSRect r = (i == BeakIndex) ? beak : [[_titleRects objectAtIndex:i] rectValue];

        if (i == open)
            continue;
        // the same conversion the menu tracking applies to events, so both agree on screen coordinates
        r = [self convertRect:r toView:nil];
        r.origin = [[self window] convertBaseToScreen:r.origin];
        [rects addObject:[NSValue valueWithRect:r]];
        [indexes addObject:[NSNumber numberWithInteger:i]];
    }
    return rects;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger open = NoMenu;
    NSMenu *menu;
    CGFloat left;

    if (_ntStrip) goto titles;   // NT-Modus: nur Menütitel
    // ClokeOS: links neben der Uhr das Kontrollzentrum, daneben die Suche
    CGFloat slot = IconSize + 2 * ItemPad;
    CGFloat ccX = NSWidth([self bounds]) - ItemPad - [self widthOfText:[self clockText] bold:NO] - slot;
    if (p.x >= ccX && p.x < ccX + slot) {
        [[ControlCenter shared] toggle];
        return;
    }
    CGFloat searchX = ccX - slot;
    if (p.x >= searchX && p.x < searchX + IconSize + 2 * ItemPad) {
        [self openLookout:nil];
        return;
    }
    if ([_status count] >= 3 && p.x >= [self volumeX] && p.x < [self volumeX] + IconSize + 2 * ItemPad) {
        NSPoint screen = [[self window] convertBaseToScreen:[self convertPoint:NSMakePoint([self volumeX], 0) toView:nil]];
        [[SoundMenu shared] toggleAtX:screen.x];
        [self setNeedsDisplay:YES];
        return;
    }
    if ([PDWiFi shared].hardware && p.x >= [self wifiX] && p.x < [self wifiX] + IconSize + 2 * ItemPad) {
        NSPoint screen = [[self window] convertBaseToScreen:[self convertPoint:NSMakePoint([self wifiX], 0) toView:nil]];
        [[WiFiMenu shared] toggleAtX:screen.x];
        [self setNeedsDisplay:YES];
        return;
    }

titles:
    if (!_ntStrip && p.x < IconSize + 2 * 6 + 4) {
        open = BeakIndex;
    } else {
        for (NSUInteger i = 0; i < [_titleRects count]; i++) {
            if (NSPointInRect(p, [[_titleRects objectAtIndex:i] rectValue])) {
                open = i;
                break;
            }
        }
    }

    // each pass shows one menu, sliding onto another title ends it and the loop opens that one
    while (open != NoMenu && (menu = [self menuAtIndex:open left:&left]) != nil) {
        NSMutableArray *indexes = [NSMutableArray array];
        NSInteger exit;

        _open = open;
        // the highlight is drawn before the menu takes over the run loop
        [self display];
        [NSMenu _pdSetTrackingExitRects:[self exitRectsExcept:open indexes:indexes]];
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(left, 0) inView:self];
        exit = [NSMenu _pdTrackingExitIndex];
        open = exit >= 0 ? [[indexes objectAtIndex:exit] integerValue] : NoMenu;
    }
    _open = NoMenu;
    [self setNeedsDisplay:YES];
}

@end
