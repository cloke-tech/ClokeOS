// ControlCenter.m - Kontrollzentrum von ClokeOS auf PureDarwin 26.5
// Copyright (c) 2026 cloke-tech, MIT
//
// Aufbau wie unter macOS 26: oben links ein Block mit WLAN und Bluetooth, rechts Dunkelmodus und Bildschirmfoto,
// darunter Helligkeit (nur mit einem Bildschirm, der sich regeln lässt) und Lautstärke als Schieber, ganz unten der Weg in die
// Einstellungen. Das Panel ist Glas (Unschärfe vom
// Compositor über _setBackgroundBlurInset), die Kacheln darauf sind Füllungen, kein Glas auf Glas.
// WLAN über PDWiFi (wie das WLAN-Menü), Lautstärke über die CoreAudio-HAL (wie das Ton-Menü),
// Dunkelmodus über AppleInterfaceStyle und AppleInterfaceThemeChangedNotification (wie PDs Einstellungen).

#import "ControlCenter.h"
#import "CLGlass.h"
#import "CLBluetooth.h"
#import "CLSymbols.h"
#import "LevelHUD.h"
#import "MenuBarView.h"
#import "PDWiFiUI.h"
#import <CoreAudio/CoreAudio.h>
#include "clokepanel.h"

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

#define W 316
#define H 331   // mit der Kachel für den NT-Modus, ohne die für die Helligkeit
#define PAD 12
#define GAP 10
#define R 18 // Ecke des Panels; Kacheln konzentrisch: R - PAD + 4

extern NSString *const SoundChangedNotification;

BOOL CCDarkMode(void)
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
BOOL CCWindowsLayout(void)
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

typedef enum { HitNone, HitWiFi, HitBluetooth, HitDark, HitShot, HitVolume, HitSettings, HitNT, HitMute, HitLight } Hit;

// NT-Modus: Schnelleinstellungen wie Windows 11 (3 x 2 Schalter, Lautstärke, Zahnrad)
#define NW 360
#define NH 292

@interface CCView : NSView {
@public
    __unsafe_unretained ControlCenter *_owner;
    Hit _pressed;
    BOOL _bluetooth;        // statt der Kacheln die Seite mit den Bluetooth-Geräten
    NSString *_down;        // dort: gedrücktes Element
    CGFloat _light;         // Helligkeit des eingebauten Bildschirms, -1 ohne
}
- (CGFloat)height;
- (CGFloat)extra;
@end

// ein Element der Bluetooth-Seite
@interface CCItem : NSObject {
@public
    NSString *kind, *title, *symbol, *command;
    NSRect rect;
    NSDictionary *device;
    BOOL on;
}
@end
@implementation CCItem
@end

@interface ControlCenter () {
    NSPanel *_panel;
    CCView *_view;
}
- (void)fit;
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
// so viel höher wird das Fenster mit dem Regler für die Helligkeit
- (CGFloat)extra { return _light < 0 ? 0 : CCWindowsLayout() ? 40 : 62 + GAP; }
- (NSRect)lightRect { return NSMakeRect(PAD, PAD + 128 + GAP, W - 2 * PAD, 62); }
- (NSRect)lightTrack
{
    if (CCWindowsLayout()) return NSMakeRect(52, 204, NW - 52 - 24, 22);
    NSRect s = [self lightRect];
    return NSMakeRect(NSMinX(s) + 14, NSMinY(s) + 30, NSWidth(s) - 28, 22);
}
- (NSRect)soundRect { return NSMakeRect(PAD, PAD + 128 + GAP + [self extra], W - 2 * PAD, 62); }
- (NSRect)trackRect
{
    if (CCWindowsLayout()) return NSMakeRect(52, 204 + [self extra], NW - 52 - 24, 22);
    NSRect s = [self soundRect];
    return NSMakeRect(NSMinX(s) + 14, NSMinY(s) + 30, NSWidth(s) - 28, 22);
}
- (NSRect)ntButton:(int)i { CGFloat bw = (NW - 32 - 24) / 3.0; return NSMakeRect(16 + (i % 3) * (bw + 12), 16 + (i / 3) * 84, bw, 48); }
- (NSRect)ntGear { return NSMakeRect(NW - 16 - 32, NH + [self extra] - 8 - 36, 32, 32); }
- (NSRect)ntRect { return NSMakeRect(PAD, PAD + 128 + GAP + 62 + GAP + [self extra], W - 2 * PAD, 59); }
- (NSRect)settingsRect { return NSMakeRect(PAD, H + [self extra] - PAD - 34, W - 2 * PAD, 34); }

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

#pragma mark Bluetooth-Seite

// Kopfzeile, gekoppelte Geräte, unter dem verbundenen Kopfhörer Geräuschmodus und Raumklang, zuletzt der Weg in die Einstellungen
- (NSArray *)items
{
    NSMutableArray *out = [NSMutableArray array];
    __block CGFloat y = PAD;
    CGFloat w = W - 2 * PAD;
    CCItem *(^add)(NSString *, CGFloat, CGFloat, CGFloat) = ^CCItem *(NSString *kind, CGFloat x, CGFloat width, CGFloat h) {
        CCItem *i = [[CCItem alloc] init];
        i->kind = kind;
        i->rect = NSMakeRect(x, y, width, h);
        [out addObject:i];
        return i;
    };
    BOOL open = NO, any = NO;

    add(@"back", PAD, w - 60, 30);
    CCItem *power = add(@"power", W - PAD - 48, 44, 30);
    power->on = CLBluetoothPower();
    power->command = power->on ? @"power off" : @"power on";
    y += 38;
    for (NSDictionary *d in CLBluetoothPower() ? CLBluetoothDevices() : @[]) {
        if (![d[@"paired"] boolValue]) continue;
        any = YES;
        CCItem *i = add(@"device", PAD, w, 46);
        i->device = d;
        i->on = [d[@"connected"] boolValue];
        i->command = [d[@"kind"] isEqualToString:@"input"] ? nil : [NSString stringWithFormat:i->on ? @"disconnect %@" : @"connect %@", d[@"id"]];
        y += 46;
        if (!i->on || open || ![d[@"audio"] boolValue]) continue;
        open = YES;     // die Wahl nur für den ersten verbundenen Kopfhörer, die anderen stehen in den Einstellungen
        for (NSArray *set in @[ @[ @"mode", CLBluetoothModes(d) ], @[ @"spatial", CLBluetoothSpatial(d) ] ]) {
            NSArray *all = set[1];
            if ([all count] == 0) continue;
            for (NSUInteger k = 0; k < [all count]; k++) {
                CCItem *c = add(@"choice", PAD + 6 + k * ((w - 12) / [all count]), (w - 12) / [all count], 68);
                c->title = all[k][1];
                c->symbol = all[k][2];
                c->on = [d[set[0]] intValue] == [all[k][0] intValue];
                c->command = [NSString stringWithFormat:@"set %@ %@ %@", d[@"id"], set[0], all[k][0]];
            }
            y += 70;
        }
    }
    if (!any) {
        CCItem *i = add(@"note", PAD, w, 40);
        i->title = !CLBluetoothUsable() ? NSLocalizedString(@"No Bluetooth hardware", @"") : !CLBluetoothPower() ? NSLocalizedString(@"Bluetooth is off", @"")
                                                                                                             : NSLocalizedString(@"No devices yet", @"");
        y += 40;
    }
    y += 8;
    CCItem *s = add(@"settings", PAD, w, 34);
    s->title = NSLocalizedString(@"Bluetooth Settings…", @"");
    return out;
}

- (CGFloat)height
{
    return _bluetooth ? NSMaxY(((CCItem *)[[self items] lastObject])->rect) + PAD : H + [self extra];
}

- (CCItem *)itemAt:(NSPoint)p
{
    for (CCItem *i in [self items])
        if (![i->kind isEqualToString:@"note"] && NSPointInRect(p, i->rect)) return i;
    return nil;
}

- (void)drawBluetooth
{
    BOOL dark = CCDarkMode();
    NSColor *ink = dark ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x16, 0x13, 0x1e, 1);
    NSColor *sub = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.6] : [NSColor colorWithCalibratedWhite:0 alpha:.5];
    NSArray *items = [self items];
    CGFloat top = -1, bottom = 0;

    for (CCItem *i in items)
        if (![i->kind isEqualToString:@"back"] && ![i->kind isEqualToString:@"power"] && ![i->kind isEqualToString:@"settings"]) {
            if (top < 0) top = NSMinY(i->rect);
            bottom = MAX(bottom, NSMaxY(i->rect));
        }
    if (top >= 0) tile(NSMakeRect(PAD, top, W - 2 * PAD, bottom - top + 2), dark);
    for (CCItem *i in items) {
        NSRect r = i->rect;
        if ([i->kind isEqualToString:@"back"]) {
            CLDrawSymbol(@"chevron-left", NSMakeRect(NSMinX(r) + 1, NSMidY(r) - 8, 16, 16), ink, CLSymbolLine, 2.4);
            [@"Bluetooth" drawAtPoint:NSMakePoint(NSMinX(r) + 24, NSMidY(r) - 9) withAttributes:font(14, YES, ink)];
        } else if ([i->kind isEqualToString:@"power"]) {
            if (CLBluetoothUsable()) CLDrawSwitch(NSMakeRect(NSMinX(r) + 4, NSMidY(r) - 11, 38, 22), i->on, dark ? CLDark : 0);
        } else if ([i->kind isEqualToString:@"device"]) {
            NSString *sym = CLBluetoothSymbol(i->device), *status = CLBluetoothStatus(i->device);
            circle(NSMakePoint(NSMinX(r) + 26, NSMidY(r)), i->on, dark);
            CLDrawSymbol(sym, NSMakeRect(NSMinX(r) + 17, NSMidY(r) - 9, 18, 18), i->on ? [NSColor whiteColor] : ink, [sym hasPrefix:@"earbud"] ? CLSymbolFill : CLSymbolLine, 2.2);
            [CLBluetoothName(i->device) drawInRect:NSMakeRect(NSMinX(r) + 48, NSMidY(r) - (status ? 15 : 8), NSWidth(r) - 58, 16) withAttributes:font(12.5, YES, ink)];
            [status drawInRect:NSMakeRect(NSMinX(r) + 48, NSMidY(r) + 1, NSWidth(r) - 58, 15) withAttributes:font(11, NO, sub)];
        } else if ([i->kind isEqualToString:@"choice"]) {
            NSDictionary *a = font(9.5, i->on, i->on ? ink : sub);
            NSPoint c = NSMakePoint(floor(NSMidX(r)), NSMinY(r) + 21);
            NSString *t = i->title;
            circle(c, i->on, dark);
            CLDrawSymbol(i->symbol, NSMakeRect(c.x - 9, c.y - 9, 18, 18), i->on ? [NSColor whiteColor] : ink, [i->symbol hasPrefix:@"circle"] ? CLSymbolLine : CLSymbolFill, 2);
            // zu lange Namen in zwei Zeilen
            NSArray *words = [t sizeWithAttributes:a].width > NSWidth(r) - 2 ? [t componentsSeparatedByString:@" "] : @[ t ];
            CGFloat ty = NSMinY(r) + 41;
            for (NSString *part in words) {
                [part drawAtPoint:NSMakePoint(floor(c.x - [part sizeWithAttributes:a].width / 2), ty) withAttributes:a];
                ty += 11.5;
            }
        } else {
            BOOL settings = [i->kind isEqualToString:@"settings"];
            NSDictionary *a = font(12.5, NO, settings ? ink : sub);
            NSSize z = [i->title sizeWithAttributes:a];
            if (settings && [_down isEqualToString:@"settings"]) tile(r, dark);
            [i->title drawAtPoint:NSMakePoint(NSMidX(r) - z.width / 2, NSMidY(r) - z.height / 2) withAttributes:a];
        }
    }
}

- (void)press:(CCItem *)i
{
    if ([i->kind isEqualToString:@"back"]) {
        _bluetooth = NO;
        [_owner fit];
    } else if ([i->kind isEqualToString:@"settings"]) {
        CFPreferencesSetAppValue(CFSTR("OpenPane"), CFSTR("bluetooth"), CFSTR("org.puredarwin.Settings"));
        CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Settings"));
        [self open:@"/Applications/Settings.app"];
    } else if (i->command) {
        CLBluetoothSend(i->command);
    }
}

// Schieber im NT-Modus: dünne Linie mit rundem Knopf wie Windows 11
static void ntSlider(NSRect tr, CGFloat v, BOOL dark)
{
    CGFloat ty = NSMidY(tr), kx = NSMinX(tr) + 9 + (NSWidth(tr) - 18) * v;
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.4] : [NSColor colorWithCalibratedWhite:0 alpha:.45]) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr) + 9, ty - 2, NSWidth(tr) - 18, 4) xRadius:2 yRadius:2] fill];
    if (v < 0) return;
    [accent() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(tr) + 9, ty - 2, kx - NSMinX(tr) - 9, 4) xRadius:2 yRadius:2] fill];
    [(dark ? rgba(0x45, 0x45, 0x45, 1) : [NSColor whiteColor]) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(kx - 10, ty - 10, 20, 20)] fill];
    [accent() setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(kx - 6, ty - 6, 12, 12)] fill];
}

- (void)drawNT
{
    BOOL dark = CCDarkMode();
    NSColor *ink = dark ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x16, 0x13, 0x1e, 1);
    PDWiFi *wifi = [PDWiFi shared];
    NSRect b = [self bounds];

    [[NSColor clearColor] setFill];
    NSRectFill(b);
    // Fläche mit Ecken 8 wie Windows 11, im ClokeOS-Glas
    CLDrawPanel(b, 8, nil, dark ? .64 : .60, dark ? CLDark : 0);

    BOOL wifiOn = wifi.hardware && wifi.powered;
    BOOL muted = output() != kAudioObjectUnknown && volume() < 0.005;
    NSString *labels[6] = { !wifi.hardware ? NSLocalizedString(@"No Wi-Fi", @"") : wifi.current.ssid ?: @"Wi-Fi", @"Bluetooth",
                            NSLocalizedString(@"Dark Mode", @""), NSLocalizedString(@"Screenshot", @""),
                            NSLocalizedString(@"Windows Layout", @""), NSLocalizedString(@"Mute", @"") };
    BOOL on[6] = { wifiOn, CLBluetoothPower(), dark, NO, YES, muted };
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

    // Trennlinien, Helligkeit und Lautstärke
    NSColor *line = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:0 alpha:.08];
    [line setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 186, NW, 1), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(0, NH + [self extra] - 52, NW, 1), NSCompositeSourceOver);
    NSRect tr = [self trackRect];
    if (_light >= 0) {
        CCSunGlyph(NSMakePoint(28, NSMidY([self lightTrack])), ink);
        ntSlider([self lightTrack], _light, dark);
    }
    speakerGlyph(NSMakePoint(28, NSMidY(tr)), ink);
    BOOL hasOut = output() != kAudioObjectUnknown;
    ntSlider(tr, hasOut ? volume() : -1, dark);
    if (!hasOut)
        [NSLocalizedString(@"No Output Device", @"") drawAtPoint:NSMakePoint(NSMinX(tr) + 10, NSMidY(tr) + 6)
                                               withAttributes:font(10.5, NO, dark ? [NSColor colorWithCalibratedWhite:1 alpha:.6] : [NSColor colorWithCalibratedWhite:0 alpha:.5])];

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
    if (CCWindowsLayout()) { [self drawNT]; return; }
    BOOL dark = CCDarkMode();
    NSColor *ink = dark ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x16, 0x13, 0x1e, 1);
    NSColor *sub = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.6] : [NSColor colorWithCalibratedWhite:0 alpha:.5];
    PDWiFi *wifi = [PDWiFi shared];

    // Panel: Tönung über der Unschärfe, Glanzkante
    [[NSColor clearColor] setFill];
    NSRectFill([self bounds]);
    CLDrawPanel([self bounds], R, nil, dark ? .42 : .34, dark ? CLDark : 0);

    if (_bluetooth) { [self drawBluetooth]; return; }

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

    BOOL btOn = CLBluetoothPower();
    NSDictionary *first = [CLBluetoothDevices() firstObject];
    NSString *bs = !CLBluetoothUsable() ? NSLocalizedString(@"No Hardware", @"") : !btOn ? NSLocalizedString(@"Off", @"")
                 : [first[@"connected"] boolValue] ? CLBluetoothName(first) : NSLocalizedString(@"Not Connected", @"");
    circle(NSMakePoint(NSMinX(br) + 26, NSMidY(br)), btOn, dark);
    bluetoothGlyph(NSMakePoint(NSMinX(br) + 26, NSMidY(br)), btOn ? [NSColor whiteColor] : ink);
    [@"Bluetooth" drawAtPoint:NSMakePoint(NSMinX(br) + 48, NSMidY(br) - 15) withAttributes:font(12.5, YES, ink)];
    [bs drawInRect:NSMakeRect(NSMinX(br) + 48, NSMidY(br) + 1, NSWidth(br) - 52, 16) withAttributes:font(11, NO, sub)];
    CLDrawSymbol(@"chevron-right", NSMakeRect(NSMaxX(br) - 20, NSMidY(br) - 13, 12, 12), sub, CLSymbolLine, 2.6);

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

    // Bildschirm
    if (_light >= 0) {
        NSRect li = [self lightRect], lt = [self lightTrack];
        tile(li, dark);
        [NSLocalizedString(@"Display", @"") drawAtPoint:NSMakePoint(NSMinX(li) + 14, NSMinY(li) + 8) withAttributes:font(12.5, YES, ink)];
        CCDrawTrack(lt, _light, dark);
        CCSunGlyph(NSMakePoint(NSMinX(lt) + 11, NSMidY(lt)), rgba(0x16, 0x13, 0x1e, .7));
    }

    // Ton
    NSRect so = [self soundRect];
    tile(so, dark);
    [NSLocalizedString(@"Sound", @"") drawAtPoint:NSMakePoint(NSMinX(so) + 14, NSMinY(so) + 8) withAttributes:font(12.5, YES, ink)];
    NSRect tr = [self trackRect];
    BOOL hasOut = output() != kAudioObjectUnknown;
    CCDrawTrack(tr, hasOut ? volume() : -1, dark);
    if (hasOut) {
        speakerGlyph(NSMakePoint(NSMinX(tr) + 13, NSMidY(tr)), rgba(0x16, 0x13, 0x1e, .7));
    } else {
        [NSLocalizedString(@"No Output Device", @"") drawAtPoint:NSMakePoint(NSMinX(tr) + 10, NSMinY(tr) + 3) withAttributes:font(11, NO, sub)];
    }

    // Windows-Oberfläche (NT-Modus): Taskleiste, Startmenü, Menüs im Fenster
    NSRect nr = [self ntRect];
    BOOL nt = CCWindowsLayout();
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
    if (CCWindowsLayout()) {
        Hit order[6] = { HitWiFi, HitBluetooth, HitDark, HitShot, HitNT, HitMute };
        for (int i = 0; i < 6; i++)
            if (NSPointInRect(p, [self ntButton:i])) return order[i];
        if (_light >= 0 && NSPointInRect(p, NSInsetRect([self lightTrack], 0, -6))) return HitLight;
        if (NSPointInRect(p, NSInsetRect([self trackRect], 0, -6))) return HitVolume;
        if (NSPointInRect(p, [self ntGear])) return HitSettings;
        return HitNone;
    }
    if (NSPointInRect(p, [self wifiRow])) return HitWiFi;
    if (NSPointInRect(p, [self btRow])) return HitBluetooth;
    if (NSPointInRect(p, [self darkRect])) return HitDark;
    if (NSPointInRect(p, [self shotRect])) return HitShot;
    if (_light >= 0 && NSPointInRect(p, NSInsetRect([self lightTrack], 0, -6))) return HitLight;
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

- (void)lightAt:(NSPoint)p
{
    NSRect tr = [self lightTrack];
    _light = MAX(0, MIN(1, (p.x - NSMinX(tr) - 11) / (NSWidth(tr) - 22)));
    ClokePanelSetLevel(_light);
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    if (_bluetooth) {
        CCItem *i = [self itemAt:p];
        _down = i ? i->command ?: i->kind : nil;
        [self setNeedsDisplay:YES];
        return;
    }
    _pressed = [self hitAt:p];
    if (_pressed == HitVolume) [self volumeAt:p];
    if (_pressed == HitLight) [self lightAt:p];
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)e
{
    if (_pressed == HitVolume) [self volumeAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    if (_pressed == HitLight) [self lightAt:[self convertPoint:[e locationInWindow] fromView:nil]];
}

- (void)open:(NSString *)app
{
    [_owner close];
    [[NSWorkspace sharedWorkspace] launchApplication:app];
}

- (void)mouseUp:(NSEvent *)e
{
    if (_bluetooth) {
        CCItem *i = [self itemAt:[self convertPoint:[e locationInWindow] fromView:nil]];
        BOOL same = i && [_down isEqualToString:i->command ?: i->kind];
        _down = nil;
        [self setNeedsDisplay:YES];
        if (same) [self press:i];
        return;
    }
    Hit h = [self hitAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    Hit was = _pressed;
    _pressed = HitNone;
    if (h != was) { [self setNeedsDisplay:YES]; return; }
    switch (h) {
    case HitWiFi:
        if ([PDWiFi shared].hardware) [[PDWiFi shared] setPower:![PDWiFi shared].powered];
        break;
    case HitBluetooth: {
        // der runde Knopf schaltet, daneben geht es zu den Geräten; im NT-Modus schaltet die ganze Fläche
        CGFloat x = [self convertPoint:[e locationInWindow] fromView:nil].x;
        if (CLBluetoothUsable() && (CCWindowsLayout() || x < NSMinX([self btRow]) + 46)) CLBluetoothSend(CLBluetoothPower() ? @"power off" : @"power on");
        else if (!CCWindowsLayout()) { _bluetooth = YES; [_owner fit]; }
        break;
    }
    case HitDark: setDark(!CCDarkMode()); break;
    case HitShot: [self open:@"/Applications/Utilities/Screenshot.app"]; return;
    case HitSettings: [self open:@"/Applications/Settings.app"]; return;
    case HitNT: [_owner close]; setNT(!CCWindowsLayout()); return;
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
    // die Tasten ändern die Helligkeit auch; beim Ziehen gilt der Regler
    if ([self isOpen] && _view->_pressed != HitLight) _view->_light = ClokePanelLevel();
    if ([self isOpen] && _view->_bluetooth) [self fit];
    [_view setNeedsDisplay:YES];
}

// Fenster oben rechts, so hoch wie sein Inhalt
- (void)fit
{
    NSRect screen = [[NSScreen mainScreen] frame], f = [_panel frame];
    CGFloat h = [_view height];

    if (CCWindowsLayout() || NSHeight(f) == h) return;
    [_panel setFrame:NSMakeRect(NSMaxX(screen) - W - 8, NSMaxY(screen) - MenuBarHeight - 6 - h, W, h) display:NO];
    [_view setFrame:NSMakeRect(0, 0, W, h)];
    if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_panel _setBackgroundBlurInset:0 radius:R];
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
        [nc addObserver:self selector:@selector(redraw:) name:PanelLevelChangedNotification object:nil];
        [nc addObserver:self selector:@selector(redraw:) name:CLBluetoothChanged object:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(redraw:)
                                                                name:@"AppleInterfaceThemeChangedNotification" object:nil];
    }
    NSRect screen = [[NSScreen mainScreen] frame];
    _view->_bluetooth = NO;
    _view->_light = ClokePanelLevel();
    CGFloat extra = [_view extra];
    // im NT-Modus wie die Schnelleinstellungen von Windows 11: unten rechts über der Taskleiste (52 hoch)
    if (CCWindowsLayout()) {
        [_panel setFrame:NSMakeRect(NSMaxX(screen) - NW - 12, NSMinY(screen) + 52 + 12, NW, NH + extra) display:NO];
        [_view setFrame:NSMakeRect(0, 0, NW, NH + extra)];
        if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_panel _setBackgroundBlurInset:0 radius:8];
    }
    else {
        [_panel setFrame:NSMakeRect(NSMaxX(screen) - W - 8, NSMaxY(screen) - MenuBarHeight - 6 - H - extra, W, H + extra) display:NO];
        [_view setFrame:NSMakeRect(0, 0, W, H + extra)];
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
