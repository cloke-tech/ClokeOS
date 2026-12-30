// LevelHUD.m - zeigt die neue Helligkeit, wenn jemand eine Helligkeitstaste drückt: oben rechts unter der Menüleiste, wie macOS 26
// Copyright (c) 2026 cloke-tech, MIT
//
// Die Tasten bedient der Kernel (PDDisplayPanel) und zählt sie; hier wird nur gezeigt, was er eingestellt hat.

#import "LevelHUD.h"
#import "ControlCenter.h"
#import "CLGlass.h"
#import "MenuBarView.h"
#include "clokepanel.h"

#define W 292
#define H 62
#define SECONDS 1.4

NSString *const PanelLevelChangedNotification = @"PanelLevelChangedNotification";

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

void CCDrawTrack(NSRect tr, CGFloat v, BOOL dark)
{
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:tr xRadius:11 yRadius:11];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.14] : [NSColor colorWithCalibratedWhite:0 alpha:.08]) setFill];
    [track fill];
    if (v < 0) return;
    CGFloat fw = 22 + (NSWidth(tr) - 22) * MIN(v, 1);
    [[NSColor whiteColor] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr), NSMinY(tr), fw, 22) xRadius:11 yRadius:11] fill];
    NSShadow *s = [[NSShadow alloc] init];
    [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.25]];
    [s setShadowBlurRadius:3];
    [NSGraphicsContext saveGraphicsState];
    [s set];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(tr) + fw - 22, NSMinY(tr), 22, 22)] fill];
    [NSGraphicsContext restoreGraphicsState];
}

void CCSunGlyph(NSPoint c, NSColor *ink)
{
    NSBezierPath *rays = [NSBezierPath bezierPath];
    for (int i = 0; i < 8; i++) {
        CGFloat a = i * M_PI / 4;
        [rays moveToPoint:NSMakePoint(c.x + cos(a) * 5.2, c.y + sin(a) * 5.2)];
        [rays lineToPoint:NSMakePoint(c.x + cos(a) * 7.2, c.y + sin(a) * 7.2)];
    }
    [rays setLineWidth:1.5];
    [rays setLineCapStyle:NSLineCapStyleRound];
    [ink set];
    [rays stroke];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - 3.2, c.y - 3.2, 6.4, 6.4)] fill];
}

@interface LevelHUDView : NSView
@end

@implementation LevelHUDView

- (BOOL)isFlipped { return YES; }

- (void)drawRect:(NSRect)dirty
{
    BOOL dark = CCDarkMode();
    NSColor *ink = dark ? [NSColor colorWithCalibratedRed:.965 green:.953 blue:.98 alpha:1] : [NSColor colorWithCalibratedRed:.086 green:.075 blue:.118 alpha:1];
    NSFont *f = [NSFont fontWithName:@"Inter-SemiBold" size:12.5] ?: [NSFont boldSystemFontOfSize:12.5];
    NSRect tr = NSMakeRect(14, 30, W - 28, 22);

    [[NSColor clearColor] setFill];
    NSRectFill([self bounds]);
    CLDrawPanel([self bounds], CCWindowsLayout() ? 8 : 18, nil, dark ? .42 : .34, dark ? CLDark : 0);
    [NSLocalizedString(@"Display", @"") drawAtPoint:NSMakePoint(14, 8)
                                     withAttributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: ink }];
    CCDrawTrack(tr, ClokePanelLevel(), dark);
    CCSunGlyph(NSMakePoint(NSMinX(tr) + 11, NSMidY(tr)), [NSColor colorWithCalibratedRed:.086 green:.075 blue:.118 alpha:.7]);
}

@end

@implementation LevelHUD

static NSPanel *panel;
static NSTimer *timer;

+ (void)hide:(NSTimer *)t
{
    timer = nil;
    [panel orderOut:nil];
}

+ (void)show
{
    NSRect screen = [[NSScreen mainScreen] frame];
    // oben rechts, im NT-Modus unten in der Mitte über der Taskleiste (52 hoch) wie Windows 11
    NSRect r = CCWindowsLayout() ? NSMakeRect(floor(NSMidX(screen) - W / 2), NSMinY(screen) + 52 + 12, W, H)
                                 : NSMakeRect(NSMaxX(screen) - W - 8, NSMaxY(screen) - MenuBarHeight - 6 - H, W, H);

    if (!panel) {
        panel = [[NSPanel alloc] initWithContentRect:r styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        // über allem und ohne Tastatur und Maus, wie die Namen über dem Dock
        [panel setLevel:NSPopUpMenuWindowLevel];
        [panel setTitle:@"com.clokeos.nofocus.level"];   // so lässt der Compositor die Tastatur, wo sie ist
        [panel setIgnoresMouseEvents:YES];
        [panel setOpaque:NO];
        [panel setBackgroundColor:[NSColor clearColor]];
        [panel setContentView:[[LevelHUDView alloc] initWithFrame:NSMakeRect(0, 0, W, H)]];
    }
    [panel setFrame:r display:NO];
    if ([panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [panel _setBackgroundBlurInset:0 radius:CCWindowsLayout() ? 8 : 18];
    [[panel contentView] setNeedsDisplay:YES];
    [panel orderFront:nil];
    [timer invalidate];
    timer = [NSTimer scheduledTimerWithTimeInterval:SECONDS target:self selector:@selector(hide:) userInfo:nil repeats:NO];
}

static void changed(void)
{
    static int64_t seen = -1;
    int64_t keys = ClokePanelKeySeed();
    BOOL pressed = seen >= 0 && keys != seen;

    seen = keys;
    [[NSNotificationCenter defaultCenter] postNotificationName:PanelLevelChangedNotification object:nil];
    // im offenen Kontrollzentrum bewegt sich der Regler selbst
    if (pressed && ClokePanelLevel() >= 0 && ![[ControlCenter shared] isOpen]) [LevelHUD show];
}

+ (void)start
{
    ClokePanelWatch(changed);
}

@end
