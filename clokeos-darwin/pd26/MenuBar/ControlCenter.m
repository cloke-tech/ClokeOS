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
#define H 331   // mit der Kachel für den NT-Modus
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

// ClokeOS NT-Modus (Windows-11-Oberfläche): globale Einstellung ClokeInterfaceMode = "NT"; Menüleiste und Dock folgen
static BOOL ntOn(void)
{
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("ClokeInterfaceMode"), kCFPreferencesAnyApplication);
    BOOL on = v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringCompare((CFStringRef)v, CFSTR("NT"), 0) == kCFCompareEqualTo;
    if (v) CFRelease(v);
    return on;
}

static void setNT(BOOL on)
{
    CFPreferencesSetValue(CFSTR("ClokeInterfaceMode"), on ? CFSTR("NT") : NULL, kCFPreferencesAnyApplication,
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.clokeos.InterfaceModeChanged" object:nil
                                                                 userInfo:nil deliverImmediately:YES];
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

typedef enum { HitNone, HitWiFi, HitBluetooth, HitDark, HitShot, HitVolume, HitSettings, HitNT, HitMute } Hit;

// NT-Modus: Schnelleinstellungen wie Windows 11 (3 x 2 Schalter, Lautstärke, Zahnrad)
#define NW 360
#define NH 292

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
- (NSRect)trackRect
{
    if (ntOn()) return NSMakeRect(52, 204, NW - 52 - 24, 22);
    NSRect s = [self soundRect];
    return NSMakeRect(NSMinX(s) + 14, NSMinY(s) + 30, NSWidth(s) - 28, 22);
}
- (NSRect)ntButton:(int)i { CGFloat bw = (NW - 32 - 24) / 3.0; return NSMakeRect(16 + (i % 3) * (bw + 12), 16 + (i / 3) * 84, bw, 48); }
- (NSRect)ntGear { return NSMakeRect(NW - 16 - 32, NH - 8 - 36, 32, 32); }
- (NSRect)ntRect { return NSMakeRect(PAD, PAD + 128 + GAP + 62 + GAP, W - 2 * PAD, 59); }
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

- (void)drawNT
{
    BOOL dark = isDark();
    NSColor *ink = dark ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x16, 0x13, 0x1e, 1);
    PDWiFi *wifi = [PDWiFi shared];
    NSRect b = [self bounds];

    [[NSColor clearColor] setFill];
    NSRectFill(b);
    // Fläche mit Ecken 8 wie Windows 11, im ClokeOS-Glas
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:8 yRadius:8];
    [(dark ? rgba(0x20, 0x1c, 0x28, .62) : rgba(0xf6, 0xf4, 0xfa, .58)) setFill];
    [bg fill];
    [[NSColor colorWithCalibratedWhite:1 alpha:dark ? .14 : .75] setStroke];
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, .5, .5) xRadius:7.5 yRadius:7.5];
    [rim stroke];

    BOOL wifiOn = wifi.hardware && wifi.powered;
    BOOL muted = output() != kAudioObjectUnknown && volume() < 0.005;
    NSString *labels[6] = { !wifi.hardware ? NSLocalizedString(@"No Wi-Fi", @"") : wifi.current.ssid ?: @"Wi-Fi", @"Bluetooth",
                            NSLocalizedString(@"Dark Mode", @""), NSLocalizedString(@"Screenshot", @""),
                            NSLocalizedString(@"Windows Layout", @""), NSLocalizedString(@"Mute", @"") };
    BOOL on[6] = { wifiOn, YES, dark, NO, YES, muted };
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setAlignment:NSTextAlignmentCenter];
    [ps setLineBreakMode:NSLineBreakByTruncatingTail];
    for (int i = 0; i < 6; i++) {
        NSRect r = [self ntButton:i];
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:5 yRadius:5];
        // an: Akzent gefüllt mit weißem Zeichen; aus: helle Fläche mit feiner Kante
        [(on[i] ? accent() : (dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.72])) setFill];
        [p fill];
        if (!on[i]) {
            [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.1] : [NSColor colorWithCalibratedWhite:0 alpha:.08]) setStroke];
            [p setLineWidth:.5];
            [p stroke];
        }
        if (_pressed == (Hit)(i == 0 ? HitWiFi : i == 1 ? HitBluetooth : i == 2 ? HitDark : i == 3 ? HitShot : i == 4 ? HitNT : HitMute)) {
            [[NSColor colorWithCalibratedWhite:on[i] ? 0 : 0 alpha:.08] setFill];
            [p fill];
        }
        NSColor *g = on[i] ? [NSColor whiteColor] : ink;
        NSPoint c = NSMakePoint(NSMidX(r), NSMidY(r));
        switch (i) {
        case 0: PDDrawWiFiGlyph(NSMakeRect(c.x - 9, c.y - 7, 18, 15), wifiOn ? 3 : 0, g, YES); break;
        case 1: bluetoothGlyph(c, g); break;
        case 2: moonGlyph(c, g); break;
        case 3: cameraGlyph(c, g); break;
        case 4:
            for (int k = 0; k < 4; k++) {
                [g setFill];
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(c.x - 7 + (k % 2) * 7.5, c.y - 7 + (k / 2) * 7.5, 6, 6) xRadius:1.2 yRadius:1.2] fill];
            }
            break;
        default: speakerGlyph(NSMakePoint(c.x - 3, c.y), g); break;
        }
        [labels[i] drawInRect:NSMakeRect(NSMinX(r) - 4, NSMaxY(r) + 7, NSWidth(r) + 8, 16)
               withAttributes:@{ NSFontAttributeName: [NSFont fontWithName:@"Inter-Regular" size:11.5] ?: [NSFont systemFontOfSize:11.5],
                                 NSForegroundColorAttributeName: ink, NSParagraphStyleAttributeName: ps }];
    }

    // Trennlinien und Lautstärke
    NSColor *line = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:0 alpha:.08];
    [line setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 186, NW, 1), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(0, NH - 52, NW, 1), NSCompositeSourceOver);
    speakerGlyph(NSMakePoint(28, 215), ink);
    NSRect tr = [self trackRect];
    BOOL hasOut = output() != kAudioObjectUnknown;
    CGFloat v = hasOut ? volume() : 0, ty = NSMidY(tr);
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.4] : [NSColor colorWithCalibratedWhite:0 alpha:.45]) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr) + 9, ty - 2, NSWidth(tr) - 18, 4) xRadius:2 yRadius:2] fill];
    if (hasOut) {
        CGFloat kx = NSMinX(tr) + 9 + (NSWidth(tr) - 18) * v;
        [accent() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr) + 9, ty - 2, kx - NSMinX(tr) - 9, 4) xRadius:2 yRadius:2] fill];
        [(dark ? rgba(0x45, 0x45, 0x45, 1) : [NSColor whiteColor]) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(kx - 10, ty - 10, 20, 20)] fill];
        [accent() setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(kx - 6, ty - 6, 12, 12)] fill];
    } else {
        [NSLocalizedString(@"No Output Device", @"") drawAtPoint:NSMakePoint(NSMinX(tr) + 10, ty + 6)
                                               withAttributes:font(10.5, NO, dark ? [NSColor colorWithCalibratedWhite:1 alpha:.6] : [NSColor colorWithCalibratedWhite:0 alpha:.5])];
    }

    // Fußzeile: Zahnrad öffnet die Einstellungen
    NSRect gr = [self ntGear];
    if (_pressed == HitSettings) {
        [line setFill];
        [[NSBezierPath bezierPathWithRoundedRect:gr xRadius:5 yRadius:5] fill];
    }
    NSBezierPath *gear = [NSBezierPath bezierPath];
    NSPoint gc = NSMakePoint(NSMidX(gr), NSMidY(gr));
    for (int k = 0; k < 16; k++) {
        CGFloat a = k * M_PI / 8, rr = (k % 2) ? 5.2 : 7.2;
        NSPoint q = NSMakePoint(gc.x + cos(a) * rr, gc.y + sin(a) * rr);
        if (k == 0) [gear moveToPoint:q]; else [gear lineToPoint:q];
    }
    [gear closePath];
    [gear appendBezierPathWithOvalInRect:NSMakeRect(gc.x - 2.4, gc.y - 2.4, 4.8, 4.8)];
    [gear setWindingRule:NSEvenOddWindingRule];
    [ink setFill];
    [gear fill];
}

- (void)drawRect:(NSRect)dirty
{
    if (ntOn()) { [self drawNT]; return; }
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

    // Windows-Oberfläche (NT-Modus): Taskleiste, Startmenü, Menüs im Fenster
    NSRect nr = [self ntRect];
    BOOL nt = ntOn();
    tile(nr, dark);
    circle(NSMakePoint(NSMinX(nr) + 26, NSMidY(nr)), nt, dark);
    for (int i = 0; i < 4; i++) {
        NSRect q = NSMakeRect(NSMinX(nr) + 19 + (i % 2) * 7.5, NSMidY(nr) - 7 + (i / 2) * 7.5, 6, 6);
        [(nt ? [NSColor whiteColor] : ink) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:q xRadius:1.2 yRadius:1.2] fill];
    }
    [NSLocalizedString(@"Windows Layout", @"") drawAtPoint:NSMakePoint(NSMinX(nr) + 48, NSMidY(nr) - 15) withAttributes:font(12.5, YES, ink)];
    [(nt ? NSLocalizedString(@"NT mode · On", @"") : NSLocalizedString(@"NT mode · Off", @"")) drawAtPoint:NSMakePoint(NSMinX(nr) + 48, NSMidY(nr) + 1)
                                                                                           withAttributes:font(11, NO, sub)];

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
    if (ntOn()) {
        Hit order[6] = { HitWiFi, HitBluetooth, HitDark, HitShot, HitNT, HitMute };
        for (int i = 0; i < 6; i++)
            if (NSPointInRect(p, [self ntButton:i])) return order[i];
        if (NSPointInRect(p, NSInsetRect([self trackRect], 0, -6))) return HitVolume;
        if (NSPointInRect(p, [self ntGear])) return HitSettings;
        return HitNone;
    }
    if (NSPointInRect(p, [self wifiRow])) return HitWiFi;
    if (NSPointInRect(p, [self btRow])) return HitBluetooth;
    if (NSPointInRect(p, [self darkRect])) return HitDark;
    if (NSPointInRect(p, [self shotRect])) return HitShot;
    if (NSPointInRect(p, NSInsetRect([self trackRect], 0, -6))) return HitVolume;
    if (NSPointInRect(p, [self ntRect])) return HitNT;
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
    case HitNT: [_owner close]; setNT(!ntOn()); return;
    case HitMute: {
        // stumm und zurück auf die Lautstärke davor
        static Float32 before = 0.5;
        if (volume() < 0.005) setVolume(before);
        else { before = volume(); setVolume(0); }
        break;
    }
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
    // im NT-Modus wie die Schnelleinstellungen von Windows 11: unten rechts über der Taskleiste (52 hoch)
    if (ntOn()) {
        [_panel setFrame:NSMakeRect(NSMaxX(screen) - NW - 12, NSMinY(screen) + 52 + 12, NW, NH) display:NO];
        [_view setFrame:NSMakeRect(0, 0, NW, NH)];
        if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_panel _setBackgroundBlurInset:0 radius:8];
    }
    else {
        [_panel setFrame:NSMakeRect(NSMaxX(screen) - W - 8, NSMaxY(screen) - MenuBarHeight - 6 - H, W, H) display:NO];
        [_view setFrame:NSMakeRect(0, 0, W, H)];
        if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_panel _setBackgroundBlurInset:0 radius:R];
    }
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
