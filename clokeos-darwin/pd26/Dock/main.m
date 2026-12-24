/*
 * main.m - Dock: the desktop picture and the dock bar.
 *
 * Copyright (c) 2026 The PureDarwin Project
 * ClokeOS changes (c) 2026 cloke-tech: ClokeOS look (glass, rim, sizes and colours of CloakServer's dock), ARC
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import <AppKit/AppKit.h>
#import "PDMenuServer.h"
#import "clokemacapp.h"
#import "CLGlass.h"
#import "CLAsk.h"
#import "CLIcons.h"
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <libproc.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <signal.h>
#include <sys/wait.h>
#include <sys/ucontext.h>
#include <unistd.h>
#if __has_include(<notify.h>)
#include <notify.h>
#else
// libSystem exports notify(3) but this sdk does not ship its header
#define NOTIFY_STATUS_OK 0
uint32_t notify_post(const char *name);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_set_state(int token, uint64_t state64);
uint32_t notify_cancel(int token);
#endif

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

static NSString * const DesktopPictures = @"/System/Library/Desktop Pictures";

// fills the screen with the picture, cropped to keep its aspect like macOS's fill mode
@interface DesktopView : NSView {
    NSImage *_picture;
}
- (void)setPicture:(NSImage *)picture;
- (void)measureMenuBarBackdrop;
@end

@implementation DesktopView

- (void)setPicture:(NSImage *)picture
{
    _picture = picture;
    [self setNeedsDisplay:YES];
    [self measureMenuBarBackdrop];
}

// ClokeOS: wie unter macOS richtet sich die Schrift der Leiste nach dem Bild darunter, nicht nach Hell/Dunkel.
// Den oberen Streifen (so wie er nach dem Zuschnitt erscheint) klein rendern, die mittlere Helligkeit messen,
// das Ergebnis in den Einstellungen des Docks ablegen und der Leiste Bescheid sagen.
- (void)measureMenuBarBackdrop
{
    NSRect bounds = [[NSScreen mainScreen] frame];
    NSSize size = [_picture size];
    if (_picture == nil || size.width <= 0 || size.height <= 0 || NSWidth(bounds) <= 0) return;

    CGFloat scale = MAX(NSWidth(bounds) / size.width, NSHeight(bounds) / size.height);
    NSRect from;
    from.size = NSMakeSize(NSWidth(bounds) / scale, 30 / scale);   // 30 Punkte: Leiste plus etwas Rand
    from.origin = NSMakePoint((size.width - NSWidth(bounds) / scale) / 2, (size.height + NSHeight(bounds) / scale) / 2 - from.size.height);

    const int bw = 64, bh = 4;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:bw pixelsHigh:bh bitsPerSample:8
                                                               samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:bw * 4 bitsPerPixel:32];
    if (!rep) return;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [_picture drawInRect:NSMakeRect(0, 0, bw, bh) fromRect:from operation:NSCompositeCopy fraction:1];
    [NSGraphicsContext restoreGraphicsState];

    double sum = 0;
    unsigned char *px = [rep bitmapData];
    for (int i = 0; i < bw * bh; i++) {
        unsigned char *q = px + i * 4;
        sum += (0.2126 * q[0] + 0.7152 * q[1] + 0.0722 * q[2]) / 255.0;   // Rec. 709
    }
    double luma = sum / (bw * bh);
    BOOL darkBackdrop = luma < 0.55;
    NSLog(@"Dock: Helligkeit unter der Leiste %.2f -> %@ Schrift", luma, darkBackdrop ? @"helle" : @"dunkle");
    CFPreferencesSetAppValue(CFSTR("ClokeMenuBarDarkBackdrop"), darkBackdrop ? kCFBooleanTrue : kCFBooleanFalse, CFSTR("org.puredarwin.Dock"));
    CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Dock"));
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.clokeos.MenuBarBackdropChanged" object:nil
                                                                 userInfo:nil deliverImmediately:YES];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect bounds = [self bounds];
    NSSize size = [_picture size];
    CGFloat scale;
    NSRect from;

    [[NSColor colorWithCalibratedRed:0.85 green:0.47 blue:0.35 alpha:1] setFill];
    NSRectFill(bounds);
    if (_picture == nil || size.width <= 0 || size.height <= 0)
        return;

    scale = MAX(NSWidth(bounds) / size.width, NSHeight(bounds) / size.height);
    from.size = NSMakeSize(NSWidth(bounds) / scale, NSHeight(bounds) / scale);
    from.origin = NSMakePoint((size.width - from.size.width) / 2, (size.height - from.size.height) / 2);
    [_picture drawInRect:bounds fromRect:from operation:NSCompositeCopy fraction:1];
}

@end

// sizes from the demo's dock: 48px tiles, 6px gaps, 8px side padding, 16px corners
// the tile size and magnify switch come from Settings and can change while running
static CGFloat TILE = 50;   // ClokeOS: 50 wie CloakServers Dock
static BOOL magnify = YES;
static BOOL indicators = YES;     // Punkt unter laufenden Programmen
#define GAP 5
#define PAD_X 8
#define PAD_TOP 6
#define PAD_BOTTOM 6
// ClokeOS: Eckenradius wächst mit den Symbolen wie in CloakServer (ds * .42 + 6)
#define BAR_R (TILE * 0.42 + 6)
#define SEP_W 5
// room around the bar for its shadow, the magnified tile and the blur inset
#define MARGIN 16
#define SCREEN_GAP 6

// ClokeOS NT-Modus: Taskleiste wie Windows 11 (volle Breite, 48 hoch, Symbole mittig, rechts Uhr)
static BOOL ntMode;
#define NT_H 52
#define NT_CELL 46
#define NT_ICON 34
#define NT_GAP 4

// das Suchfeld neben dem Startknopf (wie Windows 11); ein Klick öffnet das Startmenü mit der Suche
static NSRect ntSearch;
#define NT_SEARCH_W 196

static BOOL ntModeWanted(void)
{
    if (getenv("CLOKEOS_NT")) return YES;
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("ClokeInterfaceMode"), kCFPreferencesAnyApplication);
    BOOL nt = v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringCompare((CFStringRef)v, CFSTR("NT"), 0) == kCFCompareEqualTo;
    if (v) CFRelease(v);
    return nt;
}

@interface DockItem : NSObject {
@public
    NSString *label;
    NSString *path;
    NSString *executable;
    NSString *name;     // Symbol im eigenen Satz, nil bei fremden Programmen
    NSImage *icon;
    BOOL separator;
    BOOL trash;
    BOOL running;
    BOOL start;     // NT-Modus: Startknopf
    BOOL active;    // NT-Modus: Programm im Vordergrund
    CFAbsoluteTime launching;   // Start des Programms: das Symbol hüpft, bis es läuft (höchstens 10 s)
    pid_t pid;
    NSRect frame;
}
@end

@implementation DockItem
@end

// ClokeOS-Thema (Werte aus CloakServer, cloakserver.c LIGHT/DARK): Glas, Lichtkante, Rand, Linien
static NSColor *ck(CGFloat r, CGFloat g, CGFloat b, CGFloat a) { return [NSColor colorWithCalibratedRed:r / 255 green:g / 255 blue:b / 255 alpha:a]; }
static NSColor *ckGlass(BOOL dark) { return dark ? ck(78, 74, 96, .26) : ck(248, 247, 252, .20); }
static NSColor *ckLineStrong(BOOL dark) { return dark ? [NSColor colorWithCalibratedWhite:1 alpha:.2] : ck(40, 25, 70, .22); }
static NSColor *ckFg(BOOL dark) { return dark ? ck(0xf1, 0xee, 0xf6, 1) : ck(0x1e, 0x1a, 0x27, 1); }

@class DockBarView;

@protocol DockBarDelegate
- (void)dockBar:(DockBarView *)bar clickedItem:(DockItem *)item;
- (NSMenu *)dockBar:(DockBarView *)bar menuForItem:(DockItem *)item;
- (void)dockBar:(DockBarView *)bar hoverItem:(DockItem *)item;
- (void)dockBar:(DockBarView *)bar pointer:(BOOL)inside;
@end

@interface DockBarView : NSView {
    NSArray *_items;
    DockItem *_hover;
    __unsafe_unretained id<DockBarDelegate> _delegate;   // der Controller besitzt die Leiste, nicht umgekehrt
}
- (instancetype)initWithItems:(NSArray *)items delegate:(id<DockBarDelegate>)delegate;
- (NSRect)barRect;
- (void)startBounce;
- (void)setHover:(DockItem *)item;
@end

@interface NSMenu (PDCancelTracking)
+ (void)_pdCancelTracking;
@end

static void menuOpen(BOOL open)
{
    static int state = NOTIFY_TOKEN_INVALID, dismiss;

    // die Schleife des Menüs belegt die Hauptwarteschlange; der Merker darf von überall kommen
    if (state == NOTIFY_TOKEN_INVALID) {
        notify_register_check("org.clokeos.menu.open", &state);
        notify_register_dispatch("org.clokeos.menu.dismiss", &dismiss, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(int t) {
            [NSMenu _pdCancelTracking];
        });
    }
    notify_set_state(state, open ? (uint64_t)getpid() : 0);
    notify_post("org.clokeos.menu.open");
}

@implementation DockBarView

+ (NSSize)sizeForItems:(NSArray *)items
{
    if (ntMode) return NSMakeSize(NSWidth([[NSScreen mainScreen] frame]), NT_H);
    CGFloat w = 2 * PAD_X + 2 + GAP * ((CGFloat)[items count] - 1);

    for (DockItem *item in items)
        w += item->separator ? SEP_W : TILE;
    return NSMakeSize(w + 2 * MARGIN, PAD_TOP + TILE + PAD_BOTTOM + 2 + 2 * MARGIN);
}

- (instancetype)initWithItems:(NSArray *)items delegate:(id<DockBarDelegate>)delegate
{
    NSSize size = [DockBarView sizeForItems:items];
    CGFloat x;

    if ((self = [super initWithFrame:NSMakeRect(0, 0, size.width, size.height)]) == nil)
        return nil;
    _items = items;
    _delegate = delegate;
    if (ntMode) {
        NSUInteger n = 0;
        for (DockItem *item in _items) if (!item->separator) n++;
        x = floor((size.width - (n * NT_CELL + (n ? n - 1 : 0) * NT_GAP + NT_SEARCH_W + NT_GAP)) / 2);
        for (DockItem *item in _items) {
            if (item->separator) { item->frame = NSZeroRect; continue; }
            item->frame = NSMakeRect(x, (NT_H - NT_CELL) / 2, NT_CELL, NT_CELL);
            x += NT_CELL + NT_GAP;
            if (item->start) {
                ntSearch = NSMakeRect(x, floor((NT_H - 34) / 2), NT_SEARCH_W, 34);
                x += NT_SEARCH_W + NT_GAP;
            }
        }
        return self;
    }
    x = MARGIN + 1 + PAD_X;
    for (DockItem *item in _items) {
        CGFloat w = item->separator ? SEP_W : TILE;

        item->frame = NSMakeRect(x, MARGIN + 1 + PAD_BOTTOM, w, TILE);
        x += w + GAP;
    }
    return self;
}


// Hüpf-Takt: 30 Bilder je Sekunde, solange ein Symbol startet (selektorbasiert: PDs Foundation kennt den Block-Timer vielleicht nicht)
static NSTimer *bounceTimer;

- (void)startBounce
{
    if (bounceTimer == nil)
        bounceTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(bounceTick:) userInfo:nil repeats:YES];
}

- (void)bounceTick:(NSTimer *)t
{
    BOOL any = NO;

    for (DockItem *item in _items) if (item->launching > 0) any = YES;
    [self setNeedsDisplay:YES];
    if (!any) { [t invalidate]; bounceTimer = nil; }
}

- (NSRect)barRect
{
    if (ntMode) return [self bounds];
    return NSInsetRect([self bounds], MARGIN, MARGIN);
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

// Windows-11-Startsymbol: vier Glasfelder im ClokeOS-Akzent
static void ntStartGlyph(NSRect r)
{
    CGFloat s = floor(NSWidth(r) * 0.36), g = 2;
    NSPoint o = NSMakePoint(floor(NSMidX(r) - s - g / 2), floor(NSMidY(r) - s - g / 2));
    NSGradient *gr = [[NSGradient alloc] initWithStartingColor:ck(0x9a, 0x7c, 0xff, 1) endingColor:ck(0x5b, 0x3c, 0xe6, 1)];
    for (int i = 0; i < 4; i++) {
        NSRect q = NSMakeRect(o.x + (i % 2) * (s + g), o.y + (i / 2) * (s + g), s, s);
        [gr drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:q xRadius:2 yRadius:2] angle:-45];
    }
}

- (void)drawNT
{
    NSRect b = [self bounds];
    BOOL dark = [[NSAppearance currentDrawingAppearance] _isDark];

    [[NSColor clearColor] setFill];
    NSRectFill(b);
    // Glas über die ganze Breite, oben eine Haarlinie wie bei Windows 11
    [[ckGlass(dark) colorWithAlphaComponent:CLVeilAlpha(dark ? .40 : .36)] setFill];
    NSRectFillUsingOperation(b, NSCompositeSourceOver);
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.12] : [NSColor colorWithCalibratedWhite:0 alpha:.10]) setFill];
    NSRectFillUsingOperation(NSMakeRect(0, NSMaxY(b) - 1, NSWidth(b), 1), NSCompositeSourceOver);

    for (DockItem *item in _items) {
        if (item->separator) continue;
        NSRect cell = item->frame;
        if (item == _hover || (item->running && (item->active || item->start))) {
            [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:item == _hover ? .12 : .08]
                   : [NSColor colorWithCalibratedWhite:1 alpha:item == _hover ? .6 : .45]) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:cell xRadius:5 yRadius:5] fill];
        }
        NSRect r = NSInsetRect(cell, (NT_CELL - NT_ICON) / 2, (NT_CELL - NT_ICON) / 2);
        if (item->start) ntStartGlyph(r);
        else CLDrawIcon(item->icon, r, 1);
        if (item->running && !item->start && indicators) {
            // laufend: kurzer Strich, im Vordergrund lang und im Akzent
            CGFloat w = item->active ? 16 : 6;
            [(item->active ? ck(0x7c, 0x5c, 0xff, 1) : [ckFg(dark) colorWithAlphaComponent:.55]) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(floor(NSMidX(cell) - w / 2), NSMinY(cell) + 1, w, 3) xRadius:1.5 yRadius:1.5] fill];
        }
    }

    // Suchfeld: Pille mit Lupe und „Suchen“
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:ntSearch xRadius:17 yRadius:17];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.1] : [NSColor colorWithCalibratedWhite:1 alpha:.75]) setFill];
    [pill fill];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.12] : [NSColor colorWithCalibratedWhite:0 alpha:.08]) setStroke];
    [pill setLineWidth:.5];
    [pill stroke];
    NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(ntSearch) + 14, NSMidY(ntSearch) - 3, 10, 10)];
    [lens moveToPoint:NSMakePoint(NSMinX(ntSearch) + 15.5, NSMidY(ntSearch) - 1.5)];
    [lens lineToPoint:NSMakePoint(NSMinX(ntSearch) + 11, NSMidY(ntSearch) - 6)];
    [lens setLineWidth:1.6];
    [ckFg(dark) setStroke];
    [lens stroke];
    NSFont *sf = [NSFont fontWithName:@"Inter-Regular" size:12.5] ?: [NSFont systemFontOfSize:12.5];
    NSDictionary *sat = @{ NSFontAttributeName: sf, NSForegroundColorAttributeName: [ckFg(dark) colorWithAlphaComponent:.7] };
    NSString *st = NSLocalizedString(@"Search", @"");
    [st drawAtPoint:NSMakePoint(NSMinX(ntSearch) + 34, NSMidY(ntSearch) - [st sizeWithAttributes:sat].height / 2) withAttributes:sat];

    // rechts: Uhrzeit und Datum, zweizeilig rechtsbündig
    NSDate *now = [NSDate date];
    NSDateFormatter *tf = [[NSDateFormatter alloc] init], *df = [[NSDateFormatter alloc] init];
    [tf setDateFormat:@"HH:mm"];
    [df setDateFormat:@"dd.MM.yyyy"];
    NSFont *f = [NSFont fontWithName:@"Inter-Regular" size:11.5] ?: [NSFont systemFontOfSize:11.5];
    NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: ckFg(dark) };
    NSString *t = [tf stringFromDate:now], *d = [df stringFromDate:now];
    NSSize ts = [t sizeWithAttributes:at], ds = [d sizeWithAttributes:at];
    CGFloat right = NSMaxX(b) - 14;
    [t drawAtPoint:NSMakePoint(right - ts.width, NSMidY(b) + 1) withAttributes:at];
    [d drawAtPoint:NSMakePoint(right - ds.width, NSMidY(b) - ds.height - 1) withAttributes:at];
    // Infobereich: Lautsprecher und Netz als schlichte Zeichen links der Uhr
    CGFloat tx = right - MAX(ts.width, ds.width) - 22;
    NSBezierPath *spk = [NSBezierPath bezierPath];
    [spk moveToPoint:NSMakePoint(tx - 10, NSMidY(b) - 3)]; [spk lineToPoint:NSMakePoint(tx - 7, NSMidY(b) - 3)];
    [spk lineToPoint:NSMakePoint(tx - 3, NSMidY(b) - 7)]; [spk lineToPoint:NSMakePoint(tx - 3, NSMidY(b) + 7)];
    [spk lineToPoint:NSMakePoint(tx - 7, NSMidY(b) + 3)]; [spk lineToPoint:NSMakePoint(tx - 10, NSMidY(b) + 3)]; [spk closePath];
    [ckFg(dark) setFill]; [spk fill];
    NSBezierPath *wave = [NSBezierPath bezierPath];
    [wave appendBezierPathWithArcWithCenter:NSMakePoint(tx - 3, NSMidY(b)) radius:5 startAngle:-40 endAngle:40];
    [wave setLineWidth:1.3]; [ckFg(dark) setStroke]; [wave stroke];
    // Netz: drei Bögen
    CGFloat nx = tx - 30;
    for (int i = 1; i <= 3; i++) {
        NSBezierPath *a = [NSBezierPath bezierPath];
        [a appendBezierPathWithArcWithCenter:NSMakePoint(nx, NSMidY(b) - 6) radius:2.6 + i * 3.6 startAngle:50 endAngle:130];
        [a setLineWidth:1.4]; [a stroke];
    }
    // unten der volle Keil wie beim WLAN-Zeichen von Windows 11 und macOS
    NSBezierPath *wedge = [NSBezierPath bezierPath];
    [wedge moveToPoint:NSMakePoint(nx, NSMidY(b) - 6)];
    [wedge appendBezierPathWithArcWithCenter:NSMakePoint(nx, NSMidY(b) - 6) radius:2.6 startAngle:50 endAngle:130];
    [wedge closePath];
    [ckFg(dark) setFill]; [wedge fill];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect bar = [self barRect];
    int i;

    if (ntMode) { [self drawNT]; return; }

    // the window is clear outside the bar, NSRectFill copies so this resets every pixel
    [[NSColor clearColor] setFill];
    NSRectFill([self bounds]);

    // weicher Schatten unter dem Glas
    for (i = 0; i < 8; i++) {
        NSRect r = NSOffsetRect(NSInsetRect(bar, -i - 1, -i - 1), 0, -4);

        [[NSColor colorWithCalibratedWhite:0 alpha:0.014] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:BAR_R + i yRadius:BAR_R + i] fill];
    }

    BOOL dark = [[NSAppearance currentDrawingAppearance] _isDark];
    // Tönung und Kanten; die Brechung am Rand und das Unscharfe dahinter kommen vom Compositor (Liquid Glass)
    CLDrawPanel(bar, BAR_R, nil, dark ? .28 : .22, dark ? CLDark : 0);

    for (DockItem *item in _items) {
        NSRect r = item->frame;

        if (item->separator) {
            [ckLineStrong(dark) setFill];
            NSRectFill(NSMakeRect(floor(NSMidX(r)), NSMinY(item->frame) + 2, 1, TILE - 4));
            continue;
        }
        // ClokeOS: das Symbol unter dem Zeiger hebt sich um 2 Punkte; mit Vergrößerung (Einstellung) wächst es dazu
        if (item == _hover) {
            if (magnify) r = NSInsetRect(r, -TILE * 0.06, -TILE * 0.06);
            r.origin.y += magnify ? 6 : 2;
        }
        // ClokeOS: Hüpfen beim Start wie bei macOS (Sprung mit abklingender Höhe, bis das Programm läuft)
        if (item->launching > 0) {
            CFAbsoluteTime t = CFAbsoluteTimeGetCurrent() - item->launching;

            if (item->running || t > 10 || CLReduceMotion()) item->launching = 0;
            else r.origin.y += fabs(sin(t * 2.6 * M_PI)) * TILE * 0.34 * exp(-t * 0.12);
        }
        // Kanten, Licht und Schatten sind Teil der Symbole (pd26/icons)
        CLDrawIcon(item->icon, r, 1);
        if (item->running && indicators) {
            [[ckFg(dark) colorWithAlphaComponent:dark ? .8 : .7] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(item->frame) - 2, NSMinY(item->frame) - 5, 4, 4)] fill];
        }
    }
}

- (DockItem *)itemAtPoint:(NSPoint)p
{
    for (DockItem *item in _items) {
        if (ntMode && !item->separator && NSPointInRect(p, item->frame)) return item;
        if (!ntMode && !item->separator && p.x >= NSMinX(item->frame) - GAP / 2 && p.x < NSMaxX(item->frame) + GAP / 2 &&
            NSPointInRect(p, [self barRect]))
            return item;
    }
    return nil;
}

- (void)setHover:(DockItem *)item
{
    if (item == _hover)
        return;
    _hover = item;
    [self setNeedsDisplay:YES];
    [_delegate dockBar:self hoverItem:item];
}

- (void)mouseMoved:(NSEvent *)event
{
    [_delegate dockBar:self pointer:YES];   // auch wenn sich das Dock unter den ruhenden Zeiger geschoben hat
    [self setHover:[self itemAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]]];
}

- (void)mouseEntered:(NSEvent *)event
{
    [_delegate dockBar:self pointer:YES];
}

- (void)mouseExited:(NSEvent *)event
{
    [self setHover:nil];
    [_delegate dockBar:self pointer:NO];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint at = [self convertPoint:[event locationInWindow] fromView:nil];
    // NT-Modus: WLAN, Ton und Uhr rechts öffnen das Kontrollzentrum (Schnelleinstellungen wie Windows 11)
    if (ntMode && at.x > NSMaxX([self bounds]) - 150) {
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.clokeos.ControlCenter.toggle" object:nil
                                                                     userInfo:nil deliverImmediately:YES];
        return;
    }
    if (ntMode && NSPointInRect(at, ntSearch)) {
        for (DockItem *it in _items)
            if (it->start) { [_delegate dockBar:self clickedItem:it]; return; }
    }
    DockItem *item = [self itemAtPoint:at];

    if (item != nil && ([event modifierFlags] & NSControlKeyMask))
        [self popUpMenuForItem:item];
    else if (item != nil)
        [_delegate dockBar:self clickedItem:item];
}

- (void)rightMouseDown:(NSEvent *)event
{
    DockItem *item = [self itemAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];

    if (item != nil)
        [self popUpMenuForItem:item];
}

- (void)popUpMenuForItem:(DockItem *)item
{
    NSMenu *menu = [_delegate dockBar:self menuForItem:item];
    NSView *measure;
    CGFloat height = 0;

    if (menu == nil)
        return;
    // die Stelle ist die linke obere Ecke des Menüs: um seine eigene Höhe angehoben, steht es über der Leiste
    measure = [[NSClassFromString(@"NSMenuView") alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    if ([measure respondsToSelector:@selector(setMenu:)]) {
        [(id)measure setMenu:menu];
        [(id)measure sizeToFit];
        height = MAX(0, NSHeight([measure frame]) - 32);    // 16 Punkte Schatten an jeder Seite
    }
    [self setHover:nil];
    // Klick daneben und Esc sieht nur der Compositor (neuswc, menus.c); er meldet beides, solange die Prozessnummer hier steht
    menuOpen(YES);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(item->frame), NSMaxY([self barRect]) + 4 + height) inView:self];
    menuOpen(NO);
}

@end

// the label above a hovered tile, its own small window so the bar stays compact
@interface DockTipView : NSView {
    NSString *_text;
}
- (void)setText:(NSString *)text;
+ (NSDictionary *)attributes;
@end

@implementation DockTipView

+ (NSDictionary *)attributes
{
    NSFont *font = [NSFont fontWithName:@"ClokeSans-Regular" size:12] ?: [NSFont fontWithName:@"Inter-Regular" size:12];

    if (font == nil)
        font = [NSFont systemFontOfSize:12];
    return @{ NSFontAttributeName: font, NSForegroundColorAttributeName: [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        return ckFg([a _isDark]);
    }] };
}

- (void)setText:(NSString *)text
{
    _text = [text copy];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = NSInsetRect([self bounds], 4, 4);
    NSSize size = [_text sizeWithAttributes:[DockTipView attributes]];

    [[NSColor clearColor] setFill];
    NSRectFill([self bounds]);
    // ClokeOS: Namensschild als Glaskapsel (CloakServers paint_tip), etwas deckender, weil es keine Unschärfe dahinter hat
    BOOL dark = [[NSAppearance currentDrawingAppearance] _isDark];
    CLDrawPanel(b, -1, nil, dark ? .86 : .82, dark ? CLDark : 0);
    [_text drawAtPoint:NSMakePoint(floor(NSMidX(b) - size.width / 2), floor(NSMidY(b) - size.height / 2))
        withAttributes:[DockTipView attributes]];
}

@end

@interface DockController : NSObject <DockBarDelegate, NSApplicationDelegate> {
    NSWindow *_desktop;
    DesktopView *_view;
    NSWindow *_dock;
    DockBarView *_bar;
    NSWindow *_tip;
    DockTipView *_tipView;
    NSArray *_items;
    NSString *_picture;
    BOOL _pictureDark;   // beim Bild "ClokeOS": für welches Erscheinungsbild es geladen ist
    NSArray *_extraPaths;    // laufende, nicht angeheftete Programme (Bundle-Pfade), wie bei macOS hinter den festen Kacheln
    NSDictionary *_seen;     // Prozess -> Programm mit eigener Kachel (dockAppOfProcess)
    NSString *_trash;        // Symbol des Papierkorbs: leer oder voll
    struct timespec _trashTime;
    BOOL _autohide, _inside; // Dock verschwindet unter dem Rand, bis der Zeiger dorthin kommt
    CGFloat _away;           // 0 ganz zu sehen, 1 ganz weg
    NSTimer *_slide;
}
- (void)reopenProcess:(pid_t)pid;
@end

@implementation DockController

// read fresh each time, Settings writes these from its own process
- (id)pref:(NSString *)key
{
    CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Dock"));
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR("org.puredarwin.Dock")));
}

// DesktopPicture is a name in Desktop Pictures or a full path, Sunset when unset
- (NSImage *)chosenPicture
{
    NSString *name = [self pref:@"DesktopPicture"];
    NSString *path;
    NSImage *image;

    // ClokeOS: Standard ist "ClokeOS", das helle oder dunkle ClokeOS-Bild je nach Erscheinungsbild (wie CloakServer)
    if ([name length] == 0)
        name = @"ClokeOS";
    if ([name isEqualToString:@"ClokeOS"]) {
        _pictureDark = [[NSApp effectiveAppearance] _isDark];
        name = _pictureDark ? @"ClokeOS Dark" : @"ClokeOS Light";
    }
    path = [name isAbsolutePath] ? name : [[DesktopPictures stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"jpg"];
    image = [[NSImage alloc] initWithContentsOfFile:path];
    if (image == nil)
        NSLog(@"Dock: no desktop picture at %@", path);
    return image;
}

// covers the screen, retried until the compositor has reported its size
- (void)placeDesktop:(NSTimer *)timer
{
    NSRect screen = [[NSScreen mainScreen] frame];

    if (NSWidth(screen) < 100) {
        [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(placeDesktop:) userInfo:nil repeats:NO];
        return;
    }
    // a tip left from before a resolution change would float at its old place
    [_tip orderOut:nil];
    [_desktop setFrame:screen display:YES];
    [_desktop orderFront:nil];
    [self placeDock];
}

static NSString *trashPath(void)
{
    return [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
}

// der Papierkorb zeigt, ob etwas darin liegt
static NSString *trashName(void)
{
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:trashPath() error:NULL])
        if (![f hasPrefix:@"."]) return @"trash-full";
    return @"trash";
}

// label, icon and bundle of each tile, nil marks the separator before the trash
- (NSArray *)makeItems
{
    NSArray *spec = @[
        // ClokeOS: Fundus statt PureDarwins Finder.app
        @[ @"Fundus", @"files", @"/System/Library/CoreServices/Fundus.app" ],
        @[ @"Launchpad", @"launchpad", @"/System/Applications/Launchpad.app" ],
        @[ NSLocalizedString(@"Web", @""), @"web", @"/Applications/Web.app" ],
        @[ NSLocalizedString(@"Calculator", @""), @"calculator", @"/Applications/Calculator.app" ],
        @[ NSLocalizedString(@"Maps", @""), @"maps", @"/Applications/Maps.app" ],
        @[ NSLocalizedString(@"Settings", @""), @"settings", @"/Applications/Settings.app" ],
        @[ @"App Store", @"appstore", @"/System/Applications/App Store.app" ],
        @[ NSLocalizedString(@"Terminal", @""), @"terminal", @"/Applications/Utilities/Terminal.app" ],
        @[ NSLocalizedString(@"Text Editor", @""), @"texteditor", @"/Applications/Text Editor.app" ],
        @[ NSLocalizedString(@"Activity", @""), @"activity", @"/Applications/Utilities/Activity.app" ],
        @[ NSLocalizedString(@"Logs", @""), @"logs", @"/Applications/Utilities/Logs.app" ],
        @[ NSLocalizedString(@"Image Viewer", @""), @"imageviewer", @"/Applications/Image Viewer.app" ],
        @[ NSLocalizedString(@"Screenshot", @""), @"screenshot", @"/Applications/Utilities/Screenshot.app" ],
        @[ NSLocalizedString(@"Disks", @""), @"disks", @"/Applications/Utilities/Disks.app" ],
        [NSNull null],
        @[ NSLocalizedString(@"Trash", @""), @"trash", @"" ],
    ];
    NSMutableArray *items = [NSMutableArray array];

    if (ntMode) {
        DockItem *start = [[DockItem alloc] init];
        start->start = YES;
        start->label = NSLocalizedString(@"Start", @"");
        start->path = @"/System/Applications/Launchpad.app";
        start->executable = @"Launchpad";
        [items addObject:start];
    }
    for (id entry in spec) {
        // Windows 11 hat kein Launchpad (der Startknopf ersetzt es) und keinen Papierkorb in der Leiste
        if (ntMode && (entry == [NSNull null] || [entry[1] isEqual:@"launchpad"] || [entry[1] isEqual:@"trash"])) continue;
        DockItem *item = [[DockItem alloc] init];

        if (entry == [NSNull null]) {
            item->separator = YES;
        } else {
            if ([[self appList:@"RemovedApps"] containsObject:entry[2]]) continue;     // „Im Dock behalten“ abgewählt
            // ClokeOS: nicht installierte Programme (das Image hat z. B. kein Web und keine Karten) nicht zeigen
            if ([entry[2] length] && ![[NSFileManager defaultManager] fileExistsAtPath:entry[2]]) continue;

            item->label = entry[0];
            item->path = entry[2];
            item->trash = [entry[1] isEqual:@"trash"];
            item->name = entry[1];
            item->icon = item->trash ? CLNamedIcon(_trash ?: @"trash") : CLSystemAppIcon(entry[1]);
            if ([item->path length] > 0)
                item->executable = [[[NSBundle bundleWithPath:item->path] executablePath] lastPathComponent];
        }
        [items addObject:item];
    }
    NSUInteger at = [items count];
    for (NSUInteger i = 0; i < [items count]; i++)
        if (((DockItem *)items[i])->separator) { at = i; break; }
    for (NSString *app in _extraPaths) {
        NSBundle *b = [NSBundle bundleWithPath:app];
        DockItem *item = [[DockItem alloc] init];
        item->label = [b objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [b objectForInfoDictionaryKey:@"CFBundleName"]
                      ?: [[app lastPathComponent] stringByDeletingPathExtension];
        item->path = app;
        item->executable = [[b executablePath] lastPathComponent];
        item->icon = CLAppIcon(app);
        [items insertObject:item atIndex:at++];
    }
    return items;
}

// ClokeOS: Bundle eines laufenden Programms, das eine eigene Kachel bekommt (nicht /System, kein Hintergrundprogramm)
static NSString *appOfProcess(pid_t pid)
{
    char buf[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, buf, sizeof buf) <= 0) return nil;
    NSString *exe = [NSString stringWithUTF8String:buf];
    NSRange r = [exe rangeOfString:@".app/Contents/MacOS/" options:NSBackwardsSearch];
    if (r.location == NSNotFound || [exe hasPrefix:@"/System/"]) return nil;
    NSString *app = [exe substringToIndex:r.location + 4];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if ([info[@"LSUIElement"] boolValue] || [info[@"LSBackgroundOnly"] boolValue]) return nil;
    return app;
}

// Die Leiste fragt jede Sekunde nach allen Prozessen: Pfad und Info.plist nur einmal je Prozess lesen. Ein Prozess kann nach
// seinem Start noch ein anderes Programm werden (exec), der Name gehört darum mit zum Schlüssel
static NSString *dockAppOfProcess(const struct kinfo_proc *p, NSDictionary *known, NSMutableDictionary *alive)
{
    NSString *key = [NSString stringWithFormat:@"%d.%ld.%d.%s", p->kp_proc.p_pid, (long)p->kp_proc.p_starttime.tv_sec, (int)p->kp_proc.p_starttime.tv_usec,
                                               p->kp_proc.p_comm];
    id app = known[key] ?: appOfProcess(p->kp_proc.p_pid) ?: (id)[NSNull null];

    alive[key] = app;
    return app == [NSNull null] ? nil : app;
}

// centred 6px above the bottom edge, the margin hangs below the screen
- (void)placeDock
{
    NSRect screen = [[NSScreen mainScreen] frame];
    NSRect frame = [_dock frame];

    frame.origin.x = floor(NSMidX(screen) - NSWidth(frame) / 2);
    frame.origin.y = NSMinY(screen) + SCREEN_GAP - MARGIN;
    if (ntMode) frame.origin = NSMakePoint(NSMinX(screen), NSMinY(screen));
    // ausgeblendet bleibt ein Streifen von 3 Punkten im Bild: er bemerkt den Zeiger am unteren Rand
    if (_autohide)
        frame.origin.y -= round(_away * (NSMaxY(frame) - NSMinY(screen) - 3));
    // beim Gleiten nur verschieben: alles neu zu zeichnen kostet bei jedem Schritt ein Vielfaches
    if (_slide != nil && [_dock isVisible]) {
        [_dock setFrameOrigin:frame.origin];
        return;
    }
    [_dock setFrame:frame display:YES];
    [_dock orderFront:nil];
}

// gleitet zum Rand oder zurück; der Weg wird zum Ende hin langsamer
- (void)slideStep:(NSTimer *)t
{
    CGFloat goal = _autohide && !_inside ? 1 : 0;

    _away += (goal - _away) * .34;
    if (fabs(goal - _away) < .01) {
        _away = goal;
        [_slide invalidate];
        _slide = nil;
    }
    [self placeDock];
}

- (void)slide
{
    if (_slide != nil || _away == (_autohide && !_inside ? 1 : 0))
        return;
    if (CLReduceMotion()) {
        _away = _autohide && !_inside ? 1 : 0;
        [self placeDock];
        return;
    }
    _slide = [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 target:self selector:@selector(slideStep:) userInfo:nil repeats:YES];
}

- (void)dockBar:(DockBarView *)bar pointer:(BOOL)inside
{
    if (_inside == inside)
        return;
    _inside = inside;
    if (!_autohide)
        return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(slide) object:nil];
    // kommt gleich, geht erst nach einem Augenblick, damit ein kurzes Verrutschen nichts ausblendet
    [self performSelector:@selector(slide) withObject:nil afterDelay:inside ? .08 : .45];
}

// the bar window is rebuilt whole when its tile size changes
- (void)makeBar
{
    NSSize size;

    if (_dock != nil) {
        [_dock orderOut:nil];
    }
    _items = [self makeItems];
    _bar = [[DockBarView alloc] initWithItems:_items delegate:self];
    size = [_bar frame].size;
    _dock = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                        styleMask:NSBorderlessWindowMask
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    [_dock setLevel:NSDockWindowLevel];
    // der Compositor (pdwm) gibt Fenstern mit diesem Titel keinen Fokus: Dock und Taskleiste nehmen ihn nie
    [_dock setTitle:@"com.clokeos.nofocus.dock"];
    [_dock setOpaque:NO];
    [_dock setBackgroundColor:[NSColor clearColor]];
    [_dock setAcceptsMouseMovedEvents:YES];
    [_dock setContentView:_bar];
    [_dock _setBackgroundBlurInset:ntMode ? 0 : MARGIN radius:ntMode ? 0 : BAR_R];
    [_bar addTrackingRect:[_bar bounds] owner:_bar userData:NULL assumeInside:NO];
}

- (BOOL)readIndicators
{
    id dots = [self pref:@"ShowIndicators"];
    BOOL before = indicators;

    indicators = dots == nil || [dots boolValue];
    return indicators != before;
}

- (void)checkPrefs
{
    NSString *picture = [self pref:@"DesktopPicture"] ?: @"ClokeOS";
    id size = [self pref:@"TileSize"], mag = [self pref:@"Magnify"];
    CGFloat tile = size != nil ? MIN(MAX([size doubleValue], 32), 72) : 50;
    BOOL themed = [picture isEqualToString:@"ClokeOS"];

    // ClokeOS: ohne Vergrößerung wie CloakServer (das Symbol hebt sich nur), einschaltbar in den Einstellungen
    magnify = mag != nil ? [mag boolValue] : NO;
    if ([self readIndicators])
        [_bar setNeedsDisplay:YES];
    if ([[self pref:@"AutoHide"] boolValue] != _autohide) {
        _autohide = !_autohide;
        if (_autohide)
            [self performSelector:@selector(slide) withObject:nil afterDelay:.45];
        else {
            [self slide];
            [self placeDock];
        }
    }
    if (![picture isEqualToString:_picture] || (themed && _pictureDark != [[NSApp effectiveAppearance] _isDark])) {
        _picture = [picture copy];
        [_view setPicture:[self chosenPicture]];
    }
    if (ntModeWanted() != ntMode) {
        ntMode = !ntMode;
        [_tip orderOut:nil];
        [self makeBar];
        [self updateRunning:nil];
        [self placeDock];
    }
    if (tile != TILE) {
        TILE = tile;
        [_tip orderOut:nil];
        [self makeBar];
        [self updateRunning:nil];
        [self placeDock];
    }
}

- (void)makeDock
{
    TILE = [self pref:@"TileSize"] != nil ? MIN(MAX([[self pref:@"TileSize"] doubleValue], 32), 72) : 50;
    ntMode = ntModeWanted();
    [self readIndicators];
    _autohide = [[self pref:@"AutoHide"] boolValue];
    _away = _autohide ? 1 : 0;
    [self makeBar];

    _tipView = [[DockTipView alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];
    _tip = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 30)
                                       styleMask:NSBorderlessWindowMask
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
    [_tip setLevel:NSPopUpMenuWindowLevel];
    [_tip setTitle:@"com.clokeos.nofocus.tip"];
    [_tip setOpaque:NO];
    [_tip setBackgroundColor:[NSColor clearColor]];
    [_tip setIgnoresMouseEvents:YES];
    [_tip setContentView:_tipView];

    [self updateRunning:nil];
    [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(updateRunning:) userInfo:nil repeats:YES];
    __weak DockController *me = self;
    CLLookObserve(^{ [me lookChanged]; });
}

// ClokeOS: der Papierkorb wird voll oder leer; gelesen wird er nur, wenn sich der Ordner geändert hat
- (BOOL)checkTrash
{
    struct stat st = { 0 };
    NSString *name;

    stat([trashPath() fileSystemRepresentation], &st);
    if (_trash != nil && st.st_mtimespec.tv_sec == _trashTime.tv_sec && st.st_mtimespec.tv_nsec == _trashTime.tv_nsec)
        return NO;
    _trashTime = st.st_mtimespec;
    name = trashName();
    if ([name isEqualToString:_trash])
        return NO;
    _trash = name;
    for (DockItem *item in _items)
        if (item->trash) item->icon = CLNamedIcon(name);
    return YES;
}

// Akzentfarbe, Symbolstil oder Hell/Dunkel gewechselt: neue Symbole, neu zeichnen
- (void)lookChanged
{
    for (DockItem *item in _items)
        if (!item->separator && !item->start)
            item->icon = item->trash ? CLNamedIcon(_trash) : item->name != nil ? CLSystemAppIcon(item->name) : CLAppIcon(item->path);
    [_bar setNeedsDisplay:YES];
    [self checkPrefs];
}

// die Einstellungen im Sekundentakt nur lesen, wenn sich eine ihrer Dateien geändert hat
static BOOL prefsTouched(void)
{
    static struct timespec seen[3];
    static NSString *files[3];
    BOOL touched = NO;

    if (files[0] == nil) {
        NSString *mine = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"];
        files[0] = [mine stringByAppendingPathComponent:@"org.puredarwin.Dock.plist"];
        files[1] = [mine stringByAppendingPathComponent:@".GlobalPreferences.plist"];
        files[2] = @"/Library/Preferences/.GlobalPreferences.plist";
    }
    for (int i = 0; i < 3; i++) {
        struct stat st = { 0 };

        stat([files[i] fileSystemRepresentation], &st);
        if (memcmp(&seen[i], &st.st_mtimespec, sizeof(seen[i])) == 0)
            continue;
        seen[i] = st.st_mtimespec;
        touched = YES;
    }
    return touched;
}

// a tile shows its dot while a process with the bundle's executable name is alive
- (void)updateRunning:(NSTimer *)timer
{
    static uint64_t lastProcesses;
    static time_t lastMinute;
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    struct kinfo_proc *procs = NULL;

    if (timer != nil && prefsTouched())
        [self checkPrefs];
    if (ntMode && time(NULL) / 60 != lastMinute) {   // die Uhr in der Leiste
        lastMinute = time(NULL) / 60;
        [_bar setNeedsDisplay:YES];
    }
    size_t len = 0;
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    NSMutableArray *apps = [NSMutableArray array];
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    BOOL changed = [self checkTrash];

    if (sysctl(mib, 3, NULL, &len, NULL, 0) == 0 && (procs = malloc(len + 16 * sizeof(*procs))) != NULL) {
        len += 16 * sizeof(*procs);
        if (sysctl(mib, 3, procs, &len, NULL, 0) == 0) {
            uint64_t sum = 14695981039346656037ull;

            // dieselben Prozesse wie vor einer Sekunde: an den Kacheln ändert sich nichts
            for (size_t i = 0; i < len / sizeof(*procs); i++) {
                const struct extern_proc *p = &procs[i].kp_proc;

                sum = (sum ^ (unsigned)p->p_pid ^ (p->p_stat == SZOMB ? 1u << 31 : 0)) * 1099511628211ull;
                for (const char *c = p->p_comm; *c && c < p->p_comm + sizeof(p->p_comm); c++)
                    sum = (sum ^ (unsigned char)*c) * 1099511628211ull;
            }
            if (timer != nil && sum == lastProcesses) {
                free(procs);
                if (changed)
                    [_bar setNeedsDisplay:YES];
                return;
            }
            lastProcesses = sum;
            for (size_t i = 0; i < len / sizeof(*procs); i++) {
                // an exited app that nobody has reaped yet is not running
                if (procs[i].kp_proc.p_stat == SZOMB)
                    continue;
                [names setObject:[NSNumber numberWithInt:procs[i].kp_proc.p_pid] forKey:[NSString stringWithUTF8String:procs[i].kp_proc.p_comm]];
                NSString *app = procs[i].kp_proc.p_pid > 0 ? dockAppOfProcess(&procs[i], _seen, seen) : nil;
                if (app && ![apps containsObject:app]) [apps addObject:app];
            }
        }
        free(procs);
    }
    _seen = seen;
    // angeheftete Programme haben schon ihre Kachel; die übrigen in der Reihenfolge, in der sie zuerst liefen
    NSMutableArray *extra = [NSMutableArray array];
    for (NSString *app in [self appList:@"KeptApps"]) if (access([app fileSystemRepresentation], F_OK) == 0) [extra addObject:app];
    for (NSString *app in _extraPaths) if ([apps containsObject:app] && ![extra containsObject:app]) [extra addObject:app];
    for (NSString *app in [apps sortedArrayUsingSelector:@selector(compare:)]) {
        BOOL pinned = [extra containsObject:app];
        for (DockItem *item in _items)
            if (!pinned && ![_extraPaths containsObject:item->path] && [[item->path stringByStandardizingPath] isEqual:app]) pinned = YES;
        if (!pinned) [extra addObject:app];
    }
    if (![extra isEqualToArray:_extraPaths ?: @[]]) {
        _extraPaths = extra;
        [_tip orderOut:nil];
        [self makeBar];
        [self placeDock];
    }
    for (DockItem *item in _items) {
        // p_comm keeps only the first MAXCOMLEN characters
        NSString *comm = [item->executable length] > MAXCOMLEN ? [item->executable substringToIndex:MAXCOMLEN] : item->executable;
        NSNumber *pid = comm != nil ? [names objectForKey:comm] : nil;
        BOOL running = pid != nil;

        item->pid = [pid intValue];
        if (running != item->running) {
            item->running = running;
            changed = YES;
        }
    }
    if (changed)
        [_bar setNeedsDisplay:YES];
}

- (void)dockBar:(DockBarView *)bar clickedItem:(DockItem *)item
{
    // Launchpad liegt über allen Fenstern: ein Klick ins Dock schließt es, der auf sein eigenes Symbol tut nur das (wie macOS)
    for (DockItem *i in _items)
        if (i->running && i->pid > 0 && [[i->path lastPathComponent] isEqualToString:@"Launchpad.app"]) {
            kill(i->pid, SIGTERM);
            if (i == item) return;
        }
    if (item->start) {
        // Startmenü: Launchpad im Windows-11-Stil (--start); läuft es schon, schließt ein Klick es
        if (item->running && item->pid > 0) { kill(item->pid, SIGTERM); return; }
        NSString *exe = @"/System/Applications/Launchpad.app/Contents/MacOS/Launchpad";
        @try { [NSTask launchedTaskWithLaunchPath:exe arguments:@[ @"--start" ]]; }
        @catch (NSException *e) { NSLog(@"Dock: Startmenü: %@", e); }
        return;
    }
    if (item->trash) {
        // Fundus zeigt den Papierkorb; jeder Aufruf ist ein eigenes Fenster
        [[NSFileManager defaultManager] createDirectoryAtPath:trashPath() withIntermediateDirectories:YES attributes:nil error:NULL];
        @try { [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[ trashPath() ]]; }
        @catch (NSException *e) { NSLog(@"Dock: Papierkorb: %@", e); }
        return;
    }
    if ([item->path length] == 0 || item->executable == nil) {
        NSLog(@"Dock: %@ is not installed", item->label);
        return;
    }
    // a running app is asked to reopen, like macOS's reopen event, it activates and opens a window if it has none
    if (item->running) {
        if (item->pid > 0)
            [self reopenProcess:item->pid];
        return;
    }
    // Mac-Programme (Apples SDK) mit ClokeOS' Mac-Frameworks, sonst über PureDarwins LaunchServices
    item->launching = CFAbsoluteTimeGetCurrent();
    [_bar startBounce];
    if (ClokeIsNativeApp(item->path)) {
        [self launchNative:item];
        return;
    }
    // Die Prüfung dauert bei fremden Programmen einen Augenblick; das Dock hüpft und zeichnet derweil weiter
    NSString *path = item->path;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *why = nil;
        int rc = ClokeRunMacTool(path, nil, &why);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (rc == 3) item->launching = 0;
            if (!ClokeMacToolDone(path, rc, why)) [self launchNative:item];
            else if (rc == 0) item->running = YES;
            [_bar setNeedsDisplay:YES];
        });
    });
}

#pragma mark Kontextmenü

- (NSArray *)appList:(NSString *)key
{
    id list = [self pref:key];

    return [list isKindOfClass:[NSArray class]] ? list : @[];
}

static void setList(NSString *domain, NSString *key, NSArray *list)
{
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)list, (__bridge CFStringRef)domain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)domain);
}

static NSArray *loginItems(void)
{
    CFPreferencesAppSynchronize(CFSTR("org.clokeos.loginitems"));
    id list = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Items"), CFSTR("org.clokeos.loginitems")));

    return [list isKindOfClass:[NSArray class]] ? list : @[];
}

- (NSMenuItem *)add:(NSString *)title to:(NSMenu *)menu action:(SEL)action item:(DockItem *)item
{
    NSMenuItem *entry = [menu addItemWithTitle:title action:action keyEquivalent:@""];

    [entry setTarget:self];
    [entry setRepresentedObject:item];
    return entry;
}

- (BOOL)isFixed:(DockItem *)item
{
    return ![_extraPaths containsObject:item->path];
}

- (NSMenu *)dockBar:(DockBarView *)bar menuForItem:(DockItem *)item
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""], *options;
    BOOL fundus = [[item->path lastPathComponent] isEqualToString:@"Fundus.app"], running = item->running && item->pid > 0;
    BOOL launchpad = [[item->path lastPathComponent] isEqualToString:@"Launchpad.app"], kept;

    [menu setAutoenablesItems:NO];
    if (item->trash) {
        [self add:NSLocalizedString(@"Open", @"") to:menu action:@selector(openItem:) item:item];
        [menu addItem:[NSMenuItem separatorItem]];
        [[self add:NSLocalizedString(@"Empty Trash\u2026", @"") to:menu action:@selector(emptyTrash:) item:item]
            setEnabled:[[[NSFileManager defaultManager] contentsOfDirectoryAtPath:trashPath() error:NULL] count] > 0];
        return menu;
    }
    if (item->separator || item->start || [item->path length] == 0 || item->executable == nil)
        return nil;
    if (!fundus) {
        options = [[NSMenu alloc] initWithTitle:@""];
        [options setAutoenablesItems:NO];
        kept = [self isFixed:item] || [[self appList:@"KeptApps"] containsObject:item->path];
        [[self add:NSLocalizedString(@"Keep in Dock", @"") to:options action:@selector(toggleKept:) item:item] setState:kept ? NSOnState : NSOffState];
        if (!launchpad)
            [[self add:NSLocalizedString(@"Open at Login", @"") to:options action:@selector(toggleLogin:) item:item]
                setState:[loginItems() containsObject:item->path] ? NSOnState : NSOffState];
        [self add:NSLocalizedString(@"Show in Fundus", @"") to:options action:@selector(showInFundus:) item:item];
        [[menu addItemWithTitle:NSLocalizedString(@"Options", @"") action:NULL keyEquivalent:@""] setSubmenu:options];
        [menu addItem:[NSMenuItem separatorItem]];
    }
    if (running && !fundus && !launchpad)
        [self add:NSLocalizedString(@"Quit", @"") to:menu action:@selector(quitItem:) item:item];
    else
        [self add:NSLocalizedString(@"Open", @"") to:menu action:@selector(openItem:) item:item];
    return menu;
}

- (void)openItem:(NSMenuItem *)sender
{
    [self dockBar:_bar clickedItem:[sender representedObject]];
}

- (void)showInFundus:(NSMenuItem *)sender
{
    DockItem *item = [sender representedObject];

    @try { [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[ [item->path stringByDeletingLastPathComponent] ]]; }
    @catch (NSException *e) { NSLog(@"Dock: Fundus: %@", e); }
}

- (void)toggleKept:(NSMenuItem *)sender
{
    DockItem *item = [sender representedObject];
    BOOL fixed = [self isFixed:item];
    NSString *key = fixed ? @"RemovedApps" : @"KeptApps";
    NSMutableArray *list = [[self appList:key] mutableCopy];

    // ein festes Programm, das jemand entfernt hatte und wieder behalten will, steht unter den laufenden
    if (!fixed && [[self appList:@"RemovedApps"] containsObject:item->path]) {
        list = [[self appList:@"RemovedApps"] mutableCopy];
        [list removeObject:item->path];
        setList(@"org.puredarwin.Dock", @"RemovedApps", list);
    } else {
        if ([list containsObject:item->path]) [list removeObject:item->path]; else [list addObject:item->path];
        setList(@"org.puredarwin.Dock", key, list);
    }
    _extraPaths = nil;
    [self updateRunning:nil];
    [_tip orderOut:nil];
    [self makeBar];
    [self placeDock];
    [self updateRunning:nil];
}

- (void)toggleLogin:(NSMenuItem *)sender
{
    DockItem *item = [sender representedObject];
    NSMutableArray *list = [loginItems() mutableCopy];

    if ([list containsObject:item->path]) [list removeObject:item->path]; else [list addObject:item->path];
    setList(@"org.clokeos.loginitems", @"Items", [list count] > 0 ? list : nil);
}

// wie "Beenden" im Menü des Programms: es darf nach dem Sichern fragen. Linux-Programme schließen ihre Fenster
- (void)quitItem:(NSMenuItem *)sender
{
    DockItem *item = [sender representedObject];
    BOOL linux = access([[item->path stringByAppendingString:@"/Contents/Resources/tux-command"] fileSystemRepresentation], F_OK) == 0;
    int token;

    if (item->pid <= 0)
        return;
    if (!linux) {
        notify_post([[NSString stringWithFormat:@"org.clokeos.app.quit.%d", item->pid] UTF8String]);
    } else if (notify_register_check("com.clokeos.app.close", &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, (uint64_t)item->pid);
        notify_post("com.clokeos.app.close");
        notify_cancel(token);
    }
}

- (void)emptyTrash:(id)sender
{
    [CLAsk ask:NSLocalizedString(@"Are you sure you want to permanently erase the items in the Trash?", @"")
       message:NSLocalizedString(@"You can\u2019t undo this action.", @"") symbol:@"trash-2" color:@"graphite"
            go:NSLocalizedString(@"Empty Trash", @"") destructive:YES cancel:NSLocalizedString(@"Cancel", @"") done:^(BOOL yes) {
        NSFileManager *files = [NSFileManager defaultManager];

        if (!yes)
            return;
        for (NSString *name in [files contentsOfDirectoryAtPath:trashPath() error:NULL])
            [files removeItemAtPath:[trashPath() stringByAppendingPathComponent:name] error:NULL];
        if ([self checkTrash])
            [_bar setNeedsDisplay:YES];
    }];
}

- (void)launchNative:(DockItem *)item
{
    if (![[NSWorkspace sharedWorkspace] launchApplication:item->path]) {
        NSLog(@"Dock: could not launch %@ at %@", item->label, item->path);
        item->launching = 0;
        return;
    }
    item->running = YES;
    [_bar setNeedsDisplay:YES];
}

- (void)reopenProcess:(pid_t)pid
{
    int token;

    if (notify_register_check("org.puredarwin.appkit.reopen", &token) != NOTIFY_STATUS_OK)
        return;
    notify_set_state(token, (uint64_t)pid);
    notify_post("org.puredarwin.appkit.reopen");
    notify_cancel(token);
}

- (void)dockBar:(DockBarView *)bar hoverItem:(DockItem *)item
{
    NSSize size;
    NSRect frame;
    NSPoint tile;

    if (item == nil) {
        [_tip orderOut:nil];
        return;
    }
    size = [item->label sizeWithAttributes:[DockTipView attributes]];
    tile = [_dock convertBaseToScreen:NSMakePoint(NSMidX(item->frame), NSMinY(item->frame))];
    // the demo's tip sits 62px above the tile's bottom, 9px side and 3px vertical padding
    frame.size = NSMakeSize(ceil(size.width) + 18 + 8, ceil(size.height) + 6 + 8);
    frame.origin = NSMakePoint(floor(tile.x - frame.size.width / 2), tile.y + 62 - 4);
    [_tipView setText:item->label];
    [_tip setFrame:frame display:YES];
    [_tipView setFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [_tip orderFront:nil];
    [_tip display];
    // ein gerade erst wieder eingeblendetes Fenster zeigt sonst manchmal noch das vorige Schild: der Compositor nimmt neue Bilder erst
    // an, wenn er das Fenster bestätigt hat. Startet gerade ein Programm, kommt die Bestätigung später, daher ein zweites Mal
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(redrawTip) object:nil];
    [self performSelector:@selector(redrawTip) withObject:nil afterDelay:.1];
    [self performSelector:@selector(redrawTip) withObject:nil afterDelay:.5];
    [self performSelector:@selector(redrawTip) withObject:nil afterDelay:2];
}

- (void)redrawTip
{
    [_tipView setNeedsDisplay:YES];
    [_tip display];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect frame = NSMakeRect(0, 0, 1024, 768);

    // a display mode change moves the screen edges
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(placeDesktop:)
                                                 name:NSApplicationDidChangeScreenParametersNotification object:nil];

    _desktop = [[NSWindow alloc] initWithContentRect:frame
                                           styleMask:NSBorderlessWindowMask
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
    [_desktop setLevel:NSDesktopWindowLevel];
    [_desktop setTitle:@"com.clokeos.nofocus.desktop"];   // der Schreibtisch nimmt Programmen nie den Fokus
    _view = [[DesktopView alloc] initWithFrame:frame];
    [_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [_view setPicture:[self chosenPicture]];
    [_desktop setContentView:_view];
    // ClokeOS Recovery (Markierung oder Installationsmedium): nur der Schreibtisch, kein Dock
    if (access("/var/db/.ClokeOSRecovery", F_OK) != 0 && access("/.pd-install-media", F_OK) != 0)
        [self makeDock];
    [self placeDesktop:nil];
}

@end

// a crash prints where it happened, the kernel alone only reports the signal
static void crashed(int sig, siginfo_t *info, void *context)
{
    void *frames[48];
    int count = backtrace(frames, 48);

    ucontext_t *uc = context;
    // glibc keeps the registers in an array, Darwin in the thread state
#if defined(__linux__)
    void *pc = (void *)uc->uc_mcontext.gregs[REG_RIP];
#elif defined(__x86_64__)
    void *pc = (void *)uc->uc_mcontext->__ss.__rip;
#else
    // arm64 names them pc and fp
    void *pc = (void *)uc->uc_mcontext->__ss.__pc;
#endif
    Dl_info at;

    fprintf(stderr, "Dock: signal %d at %p\n", sig, info->si_addr);
    // the faulting instruction first, the backtrace below may not survive a corrupted stack
    if (dladdr(pc, &at) && at.dli_sname != NULL)
        fprintf(stderr, "  pc %s + %ld (%s)\n", at.dli_sname, (long)((char *)pc - (char *)at.dli_saddr), at.dli_fname);
    else
        fprintf(stderr, "  pc %p\n", pc);
    // callers from the saved frame pointers
#if defined(__linux__)
    void **fp = (void **)uc->uc_mcontext.gregs[REG_RBP];
#elif defined(__x86_64__)
    void **fp = (void **)uc->uc_mcontext->__ss.__rbp;
#else
    void **fp = (void **)uc->uc_mcontext->__ss.__fp;
#endif

    for (int i = 0; i < 16 && fp != NULL && ((uintptr_t)fp & 7) == 0; i++) {
        void *ret = fp[1];

        if (dladdr(ret, &at) && at.dli_sname != NULL)
            fprintf(stderr, "  fp%-2d %s + %ld\n", i, at.dli_sname, (long)((char *)ret - (char *)at.dli_saddr));
        else
            fprintf(stderr, "  fp%-2d %p\n", i, ret);
        if ((void **)fp[0] <= fp)
            break;
        fp = (void **)fp[0];
    }
    fflush(stderr);
    for (int i = 0; i < count; i++) {
        Dl_info where;

        if (dladdr(frames[i], &where) && where.dli_sname != NULL)
            fprintf(stderr, "  %2d %s + %ld (%s)\n", i, where.dli_sname, (long)((char *)frames[i] - (char *)where.dli_saddr),
                    where.dli_fname ? where.dli_fname : "?");
        else
            fprintf(stderr, "  %2d %p\n", i, frames[i]);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

int main(int argc, const char *argv[])
{
    struct sigaction action = { 0 };
    // its own stack, so a stack overflow can still be reported
    stack_t altstack = { .ss_sp = malloc(1 << 16), .ss_size = 1 << 16 };

    sigaltstack(&altstack, NULL);
    action.sa_sigaction = crashed;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &action, NULL);
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGABRT, &action, NULL);
    // CF's HALT and __builtin_trap raise SIGILL, they were the crashes that went unreported
    sigaction(SIGILL, &action, NULL);
    sigaction(SIGTRAP, &action, NULL);
    sigaction(SIGFPE, &action, NULL);
    // the apps the Dock launches are its children, reaped as they quit
    // ClokeOS: nicht SIG_IGN. Das erbten die gestarteten Programme (ihr waitpid ginge ins Leere), und waitpid im Dock selbst wartete dann,
    // bis alle Kinder beendet sind: nach dem ersten offenen Programm hing das Dock beim nächsten Klick
    static dispatch_source_t ended;
    ended = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGCHLD, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(ended, ^{
        while (waitpid(-1, NULL, WNOHANG) > 0)
            ;
    });
    dispatch_resume(ended);

    @autoreleasepool {
        [NSApplication sharedApplication];
        CLQuietAgent();
        // NSApp hält seinen Delegaten nur schwach: der Controller lebt so lange wie main
        DockController *controller = [[DockController alloc] init];
        [NSApp setDelegate:controller];
        [NSApp run];
    }
    return 0;
}
