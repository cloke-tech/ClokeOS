// ControlCenter.m - Kontrollzentrum von ClokeOS auf PureDarwin 26.5
// Copyright (c) 2026 cloke-tech, MIT
//
// Aufbau wie unter macOS 26: oben links ein Block mit WLAN und Bluetooth, rechts Dunkelmodus und Bildschirmfoto,
// darunter die Lautstärke als Schieber, ganz unten der Weg in die Einstellungen. Das Panel ist Glas (Unschärfe vom
// Compositor über _setBackgroundBlurInset), die Kacheln darauf sind Füllungen, kein Glas auf Glas.
// WLAN über PDWiFi (wie das WLAN-Menü), Lautstärke über die CoreAudio-HAL (wie das Ton-Menü),
// Dunkelmodus über AppleInterfaceStyle und AppleInterfaceThemeChangedNotification (wie PDs Einstellungen).

#import "ControlCenter.h"
#import "MenuBarView.h"
#import "PDWiFiUI.h"
#import <CoreAudio/CoreAudio.h>

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

#define W 316
#define H 262
#define PAD 12
#define GAP 10
#define R 18 // Ecke des Panels; Kacheln konzentrisch: R - PAD + 4

extern NSString *const SoundChangedNotification;

static BOOL isDark(void)
{
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef style = CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication);
    BOOL d = NO;
    if (style && CFGetTypeID(style) == CFStringGetTypeID())
        d = CFStringCompare(style, CFSTR("Dark"), kCFCompareCaseInsensitive) == kCFCompareEqualTo;
    if (style) CFRelease(style);
    return d;
}

static void setDark(BOOL on)
{
    CFPreferencesSetAppValue(CFSTR("AppleInterfaceStyle"), on ? CFSTR("Dark") : NULL, kCFPreferencesAnyApplication);
    CFPreferencesSetAppValue(CFSTR("AppleInterfaceStyleSwitchesAutomatically"), NULL, kCFPreferencesAnyApplication);
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"AppleInterfaceThemeChangedNotification" object:nil
                                                                 userInfo:nil deliverImmediately:YES];
}

static AudioObjectPropertyAddress ccAddr(AudioObjectPropertySelector sel, AudioObjectPropertyScope scope)
{
    return (AudioObjectPropertyAddress){ sel, scope, kAudioObjectPropertyElementMain };
}

static AudioDeviceID output(void)
{
    AudioObjectPropertyAddress a = ccAddr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal);
    AudioDeviceID d = kAudioObjectUnknown;
    UInt32 size = sizeof(d);
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &d);
    return d;
}

static Float32 volume(void)
{
    AudioObjectPropertyAddress a = ccAddr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput);
    Float32 v = 0;
    UInt32 size = sizeof(v);
    if (output() == kAudioObjectUnknown) return 0;
    AudioObjectGetPropertyData(output(), &a, 0, NULL, &size, &v);
    return v;
}

static void setVolume(Float32 v)
{
    AudioObjectPropertyAddress a = ccAddr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput);
    AudioObjectPropertyAddress m = ccAddr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput);
    UInt32 off = 0;
    if (output() == kAudioObjectUnknown) return;
    v = MAX(0, MIN(1, v));
    AudioObjectSetPropertyData(output(), &a, 0, NULL, sizeof(v), &v);
    if (v > 0) AudioObjectSetPropertyData(output(), &m, 0, NULL, sizeof(off), &off);
    [[NSNotificationCenter defaultCenter] postNotificationName:SoundChangedNotification object:nil];
}

static NSColor *rgba(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

// die Akzentfarbe von ClokeOS (lila), wenn in den Einstellungen keine gewählt ist
static NSColor *accent(void)
{
    CFPropertyListRef a = CFPreferencesCopyAppValue(CFSTR("AppleAccentColor"), kCFPreferencesAnyApplication);
    if (a) { CFRelease(a); return PDSystemAccent(); }
    return rgba(0x7c, 0x5c, 0xff, 1);
}

typedef enum { HitNone, HitWiFi, HitBluetooth, HitDark, HitShot, HitVolume, HitSettings } Hit;

@interface CCView : NSView {
@public
    __unsafe_unretained ControlCenter *_owner;
    Hit _pressed;
}
@end

@interface ControlCenter () {
    NSPanel *_panel;
    CCView *_view;
}
- (void)close;
@end

@implementation CCView

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

- (NSRect)connectRect { return NSMakeRect(PAD, PAD, (W - 2 * PAD - GAP) / 2, 128); }
- (NSRect)wifiRow { NSRect c = [self connectRect]; return NSMakeRect(NSMinX(c), NSMinY(c), NSWidth(c), 64); }
- (NSRect)btRow { NSRect c = [self connectRect]; return NSMakeRect(NSMinX(c), NSMinY(c) + 64, NSWidth(c), 64); }
- (NSRect)darkRect { NSRect c = [self connectRect]; return NSMakeRect(NSMaxX(c) + GAP, PAD, NSWidth(c), 59); }
- (NSRect)shotRect { NSRect c = [self connectRect]; return NSMakeRect(NSMaxX(c) + GAP, PAD + 69, NSWidth(c), 59); }
- (NSRect)soundRect { return NSMakeRect(PAD, PAD + 128 + GAP, W - 2 * PAD, 62); }
- (NSRect)trackRect { NSRect s = [self soundRect]; return NSMakeRect(NSMinX(s) + 14, NSMinY(s) + 30, NSWidth(s) - 28, 22); }
- (NSRect)settingsRect { return NSMakeRect(PAD, H - PAD - 34, W - 2 * PAD, 34); }

static NSDictionary *font(CGFloat size, BOOL bold, NSColor *c)
{
    NSFont *f = [NSFont fontWithName:bold ? @"Inter-SemiBold" : @"Inter-Regular" size:size]
                    ?: (bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size]);
    return @{ NSFontAttributeName: f, NSForegroundColorAttributeName: c };
}

// Kachel: Füllung auf dem Glas mit feiner Kante oben
static void tile(NSRect r, BOOL dark)
{
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:R - PAD + 4 yRadius:R - PAD + 4];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.10] : [NSColor colorWithCalibratedWhite:1 alpha:.38]) setFill];
    [p fill];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.12] : [NSColor colorWithCalibratedWhite:1 alpha:.7]) setStroke];
    [p setLineWidth:.5];
    [p stroke];
}

// runder Knopf: an = Akzent mit weißem Zeichen, aus = neutral
static void circle(NSPoint c, BOOL on, BOOL dark)
{
    NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - 15, c.y - 15, 30, 30)];
    [(on ? accent() : (dark ? [NSColor colorWithCalibratedWhite:1 alpha:.16] : [NSColor colorWithCalibratedWhite:0 alpha:.08])) setFill];
    [p fill];
}

static void bluetoothGlyph(NSPoint c, NSColor *ink)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(c.x - 4.5, c.y - 4)];
    [p lineToPoint:NSMakePoint(c.x + 4.5, c.y + 4.5)];
    [p lineToPoint:NSMakePoint(c.x, c.y + 9)];
    [p lineToPoint:NSMakePoint(c.x, c.y - 9)];
    [p lineToPoint:NSMakePoint(c.x + 4.5, c.y - 4.5)];
    [p lineToPoint:NSMakePoint(c.x - 4.5, c.y + 4)];
    [p setLineWidth:1.7];
    [p setLineJoinStyle:NSLineJoinStyleRound];
    [p setLineCapStyle:NSLineCapStyleRound];
    [ink setStroke];
    [p stroke];
}

static void moonGlyph(NSPoint c, NSColor *ink)
{
    // Sichel als ein Pfad aus zwei Bögen (PDs AppKit beachtet die Füllregel beim Clippen nicht):
    // außen Radius 7 um c von 50° über links bis 310°, innen Radius 5,5 um c + (4, 0) von 275° zurück bis 85°
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p appendBezierPathWithArcWithCenter:c radius:7 startAngle:50 endAngle:310 clockwise:NO];
    [p appendBezierPathWithArcWithCenter:NSMakePoint(c.x + 4, c.y) radius:5.5 startAngle:275 endAngle:85 clockwise:YES];
    [p closePath];
    [ink setFill];
    [p fill];
}

static void cameraGlyph(NSPoint c, NSColor *ink)
{
    NSBezierPath *body = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(c.x - 8, c.y - 5, 16, 12) xRadius:3 yRadius:3];
    [body moveToPoint:NSMakePoint(c.x - 3, c.y - 5)];
    [body lineToPoint:NSMakePoint(c.x - 1.5, c.y - 8)];
    [body lineToPoint:NSMakePoint(c.x + 1.5, c.y - 8)];
    [body lineToPoint:NSMakePoint(c.x + 3, c.y - 5)];
    [body setLineWidth:1.5];
    [ink setStroke];
    [body stroke];
    NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - 3, c.y - 2, 6, 6)];
    [lens setLineWidth:1.5];
    [lens stroke];
}

static void speakerGlyph(NSPoint c, NSColor *ink)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:NSMakePoint(c.x - 6, c.y - 2.5)];
    [p lineToPoint:NSMakePoint(c.x - 3, c.y - 2.5)];
    [p lineToPoint:NSMakePoint(c.x + 1, c.y - 6)];
    [p lineToPoint:NSMakePoint(c.x + 1, c.y + 6)];
    [p lineToPoint:NSMakePoint(c.x - 3, c.y + 2.5)];
    [p lineToPoint:NSMakePoint(c.x - 6, c.y + 2.5)];
    [p closePath];
    [ink setFill];
    [p fill];
}

- (void)drawRect:(NSRect)dirty
{
    BOOL dark = isDark();
    NSColor *ink = dark ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x16, 0x13, 0x1e, 1);
    NSColor *sub = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.6] : [NSColor colorWithCalibratedWhite:0 alpha:.5];
    PDWiFi *wifi = [PDWiFi shared];

    // Panel: Tönung über der Unschärfe, Glanzkante
    [[NSColor clearColor] setFill];
    NSRectFill([self bounds]);
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:[self bounds] xRadius:R yRadius:R];
    [(dark ? rgba(0x1c, 0x18, 0x24, .30) : rgba(0xfa, 0xf8, 0xfd, .18)) setFill];   // Liquid Glass: klar, kaum getönt
    [bg fill];
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect([self bounds], .5, .5) xRadius:R - .5 yRadius:R - .5];
    [rim setLineWidth:1];
    [[NSColor colorWithCalibratedWhite:1 alpha:dark ? .18 : .65] setStroke];
    [rim stroke];

    // WLAN + Bluetooth
    tile([self connectRect], dark);
    NSRect wr = [self wifiRow], br = [self btRow];
    BOOL wifiOn = wifi.hardware && wifi.powered;
    circle(NSMakePoint(NSMinX(wr) + 26, NSMidY(wr)), wifiOn, dark);
    PDDrawWiFiGlyph(NSMakeRect(NSMinX(wr) + 17, NSMidY(wr) - 8, 18, 15), wifiOn ? 3 : 0, wifiOn ? [NSColor whiteColor] : ink, YES);
    [@"Wi-Fi" drawAtPoint:NSMakePoint(NSMinX(wr) + 48, NSMidY(wr) - 15) withAttributes:font(12.5, YES, ink)];
    NSString *ws = !wifi.hardware ? NSLocalizedString(@"No Hardware", @"") : !wifi.powered ? NSLocalizedString(@"Off", @"")
                 : wifi.current.ssid ?: NSLocalizedString(@"Not Connected", @"");
    [ws drawInRect:NSMakeRect(NSMinX(wr) + 48, NSMidY(wr) + 1, NSWidth(wr) - 54, 16) withAttributes:font(11, NO, sub)];

    circle(NSMakePoint(NSMinX(br) + 26, NSMidY(br)), YES, dark);
    bluetoothGlyph(NSMakePoint(NSMinX(br) + 26, NSMidY(br)), [NSColor whiteColor]);
    [@"Bluetooth" drawAtPoint:NSMakePoint(NSMinX(br) + 48, NSMidY(br) - 15) withAttributes:font(12.5, YES, ink)];
    [NSLocalizedString(@"Devices…", @"") drawAtPoint:NSMakePoint(NSMinX(br) + 48, NSMidY(br) + 1) withAttributes:font(11, NO, sub)];

    // Dunkelmodus
    NSRect dr = [self darkRect];
    tile(dr, dark);
    circle(NSMakePoint(NSMinX(dr) + 26, NSMidY(dr)), dark, dark);
    moonGlyph(NSMakePoint(NSMinX(dr) + 26, NSMidY(dr)), dark ? [NSColor whiteColor] : ink);
    [NSLocalizedString(@"Dark Mode", @"") drawInRect:NSMakeRect(NSMinX(dr) + 48, NSMidY(dr) - 15, NSWidth(dr) - 52, 16) withAttributes:font(12.5, YES, ink)];
    [(dark ? NSLocalizedString(@"On", @"") : NSLocalizedString(@"Off", @"")) drawAtPoint:NSMakePoint(NSMinX(dr) + 48, NSMidY(dr) + 1)
                                                                          withAttributes:font(11, NO, sub)];

    // Bildschirmfoto
    NSRect sr = [self shotRect];
    tile(sr, dark);
    circle(NSMakePoint(NSMinX(sr) + 26, NSMidY(sr)), NO, dark);
    cameraGlyph(NSMakePoint(NSMinX(sr) + 26, NSMidY(sr)), ink);
    [NSLocalizedString(@"Screenshot", @"") drawInRect:NSMakeRect(NSMinX(sr) + 48, NSMidY(sr) - 8, NSWidth(sr) - 52, 16) withAttributes:font(12.5, YES, ink)];

    // Ton
    NSRect so = [self soundRect];
    tile(so, dark);
    [NSLocalizedString(@"Sound", @"") drawAtPoint:NSMakePoint(NSMinX(so) + 14, NSMinY(so) + 8) withAttributes:font(12.5, YES, ink)];
    NSRect tr = [self trackRect];
    BOOL hasOut = output() != kAudioObjectUnknown;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:tr xRadius:11 yRadius:11];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.14] : [NSColor colorWithCalibratedWhite:0 alpha:.08]) setFill];
    [track fill];
    if (hasOut) {
        CGFloat v = volume(), fw = 22 + (NSWidth(tr) - 22) * v;
        NSBezierPath *fill = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr), NSMinY(tr), fw, 22) xRadius:11 yRadius:11];
        [[NSColor whiteColor] setFill];
        [fill fill];
        NSShadow *s = [[NSShadow alloc] init];
        [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.25]];
        [s setShadowBlurRadius:3];
        [NSGraphicsContext saveGraphicsState];
        [s set];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(tr) + fw - 22, NSMinY(tr), 22, 22)] fill];
        [NSGraphicsContext restoreGraphicsState];
        speakerGlyph(NSMakePoint(NSMinX(tr) + 13, NSMidY(tr)), rgba(0x16, 0x13, 0x1e, .7));
    } else {
        [NSLocalizedString(@"No Output Device", @"") drawAtPoint:NSMakePoint(NSMinX(tr) + 10, NSMinY(tr) + 3) withAttributes:font(11, NO, sub)];
    }

    // Einstellungen
    NSRect st = [self settingsRect];
    if (_pressed == HitSettings) tile(st, dark);
    NSString *s = NSLocalizedString(@"Control Center Settings…", @"");
    NSDictionary *f = font(12.5, NO, ink);
    NSSize sz = [s sizeWithAttributes:f];
    [s drawAtPoint:NSMakePoint(NSMidX(st) - sz.width / 2, NSMidY(st) - sz.height / 2) withAttributes:f];
}

- (Hit)hitAt:(NSPoint)p
{
    if (NSPointInRect(p, [self wifiRow])) return HitWiFi;
    if (NSPointInRect(p, [self btRow])) return HitBluetooth;
    if (NSPointInRect(p, [self darkRect])) return HitDark;
    if (NSPointInRect(p, [self shotRect])) return HitShot;
    if (NSPointInRect(p, NSInsetRect([self trackRect], 0, -6))) return HitVolume;
    if (NSPointInRect(p, [self settingsRect])) return HitSettings;
    return HitNone;
}

- (void)volumeAt:(NSPoint)p
{
    NSRect tr = [self trackRect];
    setVolume((p.x - NSMinX(tr) - 11) / (NSWidth(tr) - 22));
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    _pressed = [self hitAt:p];
    if (_pressed == HitVolume) [self volumeAt:p];
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)e
{
    if (_pressed == HitVolume) [self volumeAt:[self convertPoint:[e locationInWindow] fromView:nil]];
}

- (void)open:(NSString *)app
{
    [_owner close];
    [[NSWorkspace sharedWorkspace] launchApplication:app];
}

- (void)mouseUp:(NSEvent *)e
{
    Hit h = [self hitAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    Hit was = _pressed;
    _pressed = HitNone;
    if (h != was) { [self setNeedsDisplay:YES]; return; }
    switch (h) {
    case HitWiFi:
        if ([PDWiFi shared].hardware) [[PDWiFi shared] setPower:![PDWiFi shared].powered];
        break;
    case HitBluetooth: [self open:@"/Applications/Settings.app"]; return;
    case HitDark: setDark(!isDark()); break;
    case HitShot: [self open:@"/Applications/Utilities/Screenshot.app"]; return;
    case HitSettings: [self open:@"/Applications/Settings.app"]; return;
    default: break;
    }
    [self setNeedsDisplay:YES];
}

- (void)keyDown:(NSEvent *)e
{
    if ([[e characters] isEqualToString:@"\e"]) [_owner close];
}

@end

@implementation ControlCenter

+ (ControlCenter *)shared
{
    static ControlCenter *shared;
    if (!shared) shared = [[ControlCenter alloc] init];
    return shared;
}

- (BOOL)isOpen
{
    return _panel != nil && [_panel isVisible];
}

- (void)redraw:(id)unused
{
    [_view setNeedsDisplay:YES];
}

- (void)resigned:(NSNotification *)n
{
    [self close];
}

- (void)toggle
{
    if ([self isOpen]) { [self close]; return; }
    if (!_panel) {
        _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, W, H) styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered defer:NO];
        [_panel setLevel:NSModalPanelWindowLevel];
        [_panel setOpaque:NO];
        [_panel setBackgroundColor:[NSColor clearColor]];
        if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_panel _setBackgroundBlurInset:0 radius:R];
        _view = [[CCView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
        _view->_owner = self;
        [_panel setContentView:_view];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(resigned:) name:NSWindowDidResignKeyNotification object:_panel];
        [nc addObserver:self selector:@selector(redraw:) name:PDWiFiChangedNotification object:nil];
        [nc addObserver:self selector:@selector(redraw:) name:SoundChangedNotification object:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(redraw:)
                                                                name:@"AppleInterfaceThemeChangedNotification" object:nil];
    }
    NSRect screen = [[NSScreen mainScreen] frame];
    [_panel setFrame:NSMakeRect(NSMaxX(screen) - W - 8, NSMaxY(screen) - MenuBarHeight - 6 - H, W, H) display:NO];
    [[PDWiFi shared] refresh];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_view];
    [_view setNeedsDisplay:YES];
}

- (void)close
{
    [_panel orderOut:nil];
}

@end
