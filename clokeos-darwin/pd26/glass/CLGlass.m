// CLGlass.m - siehe CLGlass.h. Ohne ARC, damit es in alle Programme passt.

#import "CLGlass.h"
#include <notify.h>
#include <unistd.h>
#include "cloke_glass.h"

#if __has_feature(objc_arc)
#error "CLGlass.m ohne ARC übersetzen"
#endif

static NSColor *accent;
static BOOL accentFixed;                // mit CLSetAccent gesetzt (Anmeldung: Farbe des gewählten Benutzers)
static NSMutableDictionary *cache;      // Schlüssel -> NSImage
static NSMutableArray *cacheOrder;
static unsigned serial;

#pragma mark Hintergrund

@implementation CLBackdrop

+ (CLBackdrop *)backdropWithImage:(NSImage *)image size:(NSSize)size base:(NSColor *)base shade:(NSColor *)shade
                              top:(CGFloat)top bottom:(CGFloat)bottom
{
    CLBackdrop *b = [[[self alloc] init] autorelease];
    int w = MAX(1, (int)size.width), h = MAX(1, (int)size.height);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];

    if (rep == nil)
        return nil;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
    [(base ?: [NSColor blackColor]) setFill];
    NSRectFill(NSMakeRect(0, 0, w, h));
    if (image != nil && [image size].width > 0 && [image size].height > 0) {
        NSSize s = [image size];
        CGFloat scale = MAX(w / s.width, h / s.height);
        NSRect from = NSMakeRect((s.width - w / scale) / 2, (s.height - h / scale) / 2, w / scale, h / scale);

        [image drawInRect:NSMakeRect(0, 0, w, h) fromRect:from operation:NSCompositeSourceOver fraction:1];
    }
    if (shade != nil) {
        [shade setFill];
        NSRectFillUsingOperation(NSMakeRect(0, 0, w, h), NSCompositeSourceOver);
    }
    [[NSGraphicsContext currentContext] flushGraphics];
    [NSGraphicsContext restoreGraphicsState];

    // oben und unten dunkler, damit Uhr und Beschriftungen auf jedem Bild lesbar sind
    unsigned char *px = [rep bitmapData];
    for (int y = 0; y < h; y++) {
        CGFloat t = 1 - MIN(1, y / (h * .45)), u = 1 - MIN(1, (h - 1 - y) / (h * .42)), k = 1 - top * t * t - bottom * u * u;
        int f = (int)(k * 256);

        if (f >= 256)
            continue;
        for (int x = 0; x < w * 4; x++) {
            if ((x & 3) != 3)
                px[(size_t)y * w * 4 + x] = (unsigned char)(px[(size_t)y * w * 4 + x] * f >> 8);
        }
    }
    b->_rep = rep;
    b->_px = px;
    b->_w = w;
    b->_h = h;
    b->_scale = 1;
    b->_serial = ++serial;
    b->_image = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [b->_image addRepresentation:rep];
    CLGlassFlush();
    return b;
}

- (void)dealloc
{
    [_image release];
    [_rep release];
    [super dealloc];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect r = NSIntersectionRect(NSIntegralRect(dirty), NSMakeRect(0, 0, _w, _h));

    if (NSIsEmptyRect(r))
        return;
    [_image drawInRect:r fromRect:NSMakeRect(NSMinX(r), _h - NSMaxY(r), NSWidth(r), NSHeight(r))
             operation:NSCompositeCopy fraction:1 respectFlipped:YES hints:nil];
}

@end

#pragma mark Vorlieben fürs Aussehen

static NSDictionary *borrowed;

void CLUseGlobalPrefs(NSDictionary *prefs)
{
    [borrowed release];
    borrowed = [prefs copy];
}

id CLGlobalPref(NSString *key)
{
    static int night = -1;      // Programme, die immer dunkel sind (Installer), sagen das in ihrer Info.plist; das gilt so auch für ihre Menüs

    if (night < 0)
        night = [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"ClokeOSDark"] boolValue];
    if (night && [key isEqualToString:@"AppleInterfaceStyle"])
        return @"Dark";
    if (borrowed != nil)
        return borrowed[key];
    return [(id)CFPreferencesCopyAppValue((CFStringRef)key, kCFPreferencesAnyApplication) autorelease];
}

static CGFloat glassTint = -1;
static int plain = -1, calm = -1;

CGFloat CLGlassTint(void)
{
    if (glassTint < 0) {
        const char *test = getenv("CLOKE_GLASS_TINT");   // Probe auf dem Mac
        id v = test != NULL ? [NSString stringWithUTF8String:test] : CLGlobalPref(@"ClokeGlassTint");

        glassTint = [v respondsToSelector:@selector(doubleValue)] ? MIN(MAX([v doubleValue] / 100, 0), 1) : .4;
    }
    return glassTint;
}

static BOOL accessibility(CFStringRef key, int *kept)
{
    if (*kept < 0) {
        id v = [(id)CFPreferencesCopyAppValue(key, CFSTR("com.apple.universalaccess")) autorelease];
        *kept = [v respondsToSelector:@selector(boolValue)] && [v boolValue];
    }
    return *kept;
}

CGFloat CLScrollDelta(NSEvent *event)
{
    NSWindow *w = [event window];
    CGFloat y = [event deltaY];
    NSEvent *next;

    // nur was gleich dahinter wartet: ein Klick dazwischen behält seinen Platz
    while (w != nil && (next = [w nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate distantPast] inMode:NSEventTrackingRunLoopMode dequeue:NO]) != nil &&
           [next type] == NSScrollWheel && [next window] == w) {
        next = [w nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate distantPast] inMode:NSEventTrackingRunLoopMode dequeue:YES];
        y += [next deltaY];
    }
    return y;
}

CGFloat CLScrollPoints(NSEvent *event)
{
    static CFAbsoluteTime last;
    static CGFloat pace;                // Zeilen je Sekunde, geglättet
    CGFloat lines = CLScrollDelta(event);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent(), gap = now - last;

    if ([event hasPreciseScrollingDeltas])
        return lines;
    last = now;
    pace = gap > .3 ? 0 : pace * .6 + .4 * fabs(lines) / MAX(.004, gap);
    return lines * MIN(36, 18 + pace / 2);
}

BOOL CLReduceTransparency(void) { return accessibility(CFSTR("reduceTransparency"), &plain); }
BOOL CLReduceMotion(void) { return accessibility(CFSTR("reduceMotion"), &calm); }

CGFloat CLVeilAlpha(CGFloat base)
{
    CGFloat t = CLGlassTint(), mid = .4;

    if (CLReduceTransparency())
        return 1;
    return t < mid ? base * (.25 + .75 * t / mid) : base + (.95 - base) * (t - mid) / (1 - mid);
}

void CLPushWindowStyle(void)
{
    id round = CLGlobalPref(@"PDWindowRoundedCorners"), shadow = CLGlobalPref(@"PDWindowShadows");
    CGFloat t = CLGlassTint();
    // klar: nur 2 Pixel Unschärfe, Mitte (.4): 6 wie voreingestellt, ganz getönt: 12
    uint64_t blur = (uint64_t)(t < .4 ? 2 + t / .4 * 4 + .5 : 6 + (t - .4) / .6 * 6 + .5);
    uint64_t style = (round != nil && ![round boolValue] ? 1 : 0) | (shadow != nil && ![shadow boolValue] ? 2 : 0) | (blur == 6 ? 0 : blur << 32);
    // dunkles Glas dämpft helle, helles hebt dunkle Hintergründe, sonst wäre die Schrift darauf nicht überall lesbar
    style |= [[CLGlobalPref(@"AppleInterfaceStyle") description] isEqualToString:@"Dark"] ? 8 : 4;
    int token;

    if (notify_register_check("org.puredarwin.WindowServer.windowstyle", &token) != NOTIFY_STATUS_OK)
        return;
    notify_set_state(token, style);
    notify_post("org.puredarwin.WindowServer.windowstyle");
    notify_cancel(token);
}

static void (*flushers[8])(void);
static int flusherCount;

void CLLookRegister(void (*flush)(void))
{
    for (int i = 0; i < flusherCount; i++)
        if (flushers[i] == flush)
            return;
    if (flusherCount < 8)
        flushers[flusherCount++] = flush;
}

@interface CLLookObserver : NSObject {
    NSMutableArray *_blocks;
}
@end

@implementation CLLookObserver

- (void)add:(void (^)(void))block
{
    if (_blocks == nil) {
        NSDistributedNotificationCenter *nc = [NSDistributedNotificationCenter defaultCenter];

        _blocks = [[NSMutableArray alloc] init];
        [nc addObserver:self selector:@selector(changed:) name:CLLookChangedNotification object:nil];
        [nc addObserver:self selector:@selector(changed:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    }
    [_blocks addObject:[[block copy] autorelease]];
}

// Hell/Dunkel stellt das AppKit mit derselben Mitteilung um, vielleicht erst nach uns; mehrere Wechsel kurz nacheinander zählen einmal
- (void)changed:(NSNotification *)note
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(apply) object:nil];
    [self performSelector:@selector(apply) withObject:nil afterDelay:.05];
}

- (void)apply
{
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPreferencesAppSynchronize(CFSTR("com.apple.universalaccess"));
    glassTint = -1;
    plain = calm = -1;
    if (!accentFixed) {
        [accent release];
        accent = nil;
    }
    CLGlassFlush();
    for (int i = 0; i < flusherCount; i++)
        flushers[i]();
    for (void (^block)(void) in _blocks)
        block();
}

@end

void CLLookObserve(void (^changed)(void))
{
    static CLLookObserver *observer;

    if (observer == nil)
        observer = [[CLLookObserver alloc] init];
    [observer add:changed];
}

void CLLookPost(void)
{
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:CLLookChangedNotification object:nil userInfo:nil deliverImmediately:YES];
}

#pragma mark Farben und Schrift

// Jedes Programm hat neben der Kopie im Thema seine eigene Kopie des Baukastens. Wer damit zeichnet, muss selbst von einer neuen
// Akzentfarbe erfahren, sonst färbt sich nur um, was das Thema malt
static void watchLook(void)
{
    static BOOL watching;

    if (watching || NSApp == nil)
        return;
    watching = YES;
    CLLookObserve(^{
        for (NSWindow *w in [NSApp windows]) {
            NSView *v = [[w contentView] superview] ?: [w contentView];

            if ([w isVisible])
                [v setNeedsDisplay:YES];
        }
    });
}

NSColor *CLAccent(void)
{
    watchLook();
    if (accent == nil) {
        static const struct { int value, r, g, b; } known[] = {
            { 4, 0x2f, 0x6f, 0xdb }, { 5, 0x7c, 0x5c, 0xff }, { 6, 0xe0, 0x45, 0x7b }, { 0, 0xe5, 0x48, 0x3f },
            { 1, 0xf0, 0x8a, 0x24 }, { 2, 0xf2, 0xc2, 0x30 }, { 3, 0x4c, 0xae, 0x4f }, { -1, 0x8c, 0x8c, 0x8c },
        };
        id v = CLGlobalPref(@"AppleAccentColor");
        int k = [v respondsToSelector:@selector(intValue)] ? [v intValue] : 5;

        accent = [[NSColor colorWithCalibratedRed:0x7c / 255.0 green:0x5c / 255.0 blue:1 alpha:1] retain];
        for (unsigned i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
            if (known[i].value == k) {
                [accent release];
                accent = [[NSColor colorWithCalibratedRed:known[i].r / 255.0 green:known[i].g / 255.0 blue:known[i].b / 255.0 alpha:1] retain];
            }
        }
    }
    return accent;
}

void CLSetAccent(NSColor *color)
{
    [color retain];
    [accent release];
    accent = color;
    accentFixed = color != nil;
    CLGlassFlush();
}

NSFont *CLFont(CGFloat size, int weight)
{
    NSString *name = weight >= 700 ? @"Inter-Bold" : weight >= 600 ? @"Inter-SemiBold" : weight >= 500 ? @"Inter-Medium" : @"Inter-Regular";

    return [NSFont fontWithName:name size:size] ?: weight >= 600 ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size];
}

static void components(NSColor *color, float out[4])
{
    CGFloat r = 0, g = 0, b = 0, a = 1;
    NSColor *c = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace] ?: color;

    [c getRed:&r green:&g blue:&b alpha:&a];
    out[0] = r, out[1] = g, out[2] = b, out[3] = a;
}

#pragma mark Aussehen

static cg_style look(CLGlassStyle style, NSColor *tint, unsigned state, BOOL picture, CGFloat height)
{
    cg_style s;
    BOOL dark = (state & CLDark) != 0, hover = (state & CLHover) != 0, pressed = (state & CLPressed) != 0;
    float c[4];

    memset(&s, 0, sizeof(s));
    s.scale = 1;
    s.alpha = 1;
    s.lens = cg_clamp(height * .28f, 5, 18);
    s.power = pressed ? 1.7f : 1.25f;
    s.sat = picture ? 1.45f : 1;
    s.shadowBlur = cg_clamp(height * .55f, 6, 26);
    s.shadowY = cg_clamp(height * .10f, 1, 5);

    switch (style) {
    case CLGlassProminent:
        components(tint ?: CLAccent(), c);
        memcpy(s.tint, c, sizeof(c));
        if (pressed) {
            for (int i = 0; i < 3; i++)
                s.tint[i] *= .86f;
        } else if (hover) {
            for (int i = 0; i < 3; i++)
                s.tint[i] = cg_mix(s.tint[i], 1, .10f);
        }
        s.tint[3] = picture ? .80f : .97f;
        s.tintGradient = pressed ? .02f : .085f;
        s.glow = picture ? .30f : .16f;
        s.light = dark || picture ? .66f : .60f;
        s.shade = picture ? .20f : .06f;
        s.hair = picture ? 0 : .16f;
        s.shadow = dark ? .34f : .26f;
        for (int i = 0; i < 3; i++)
            s.shadowTint[i] = c[i] * .42f;
        break;
    case CLGlassField:
        s.fog[0] = s.fog[1] = s.fog[2] = 1;
        s.fog[3] = picture ? (dark ? .13f : .20f) : dark ? .065f : .92f;
        s.glow = picture ? .10f : 0;
        s.light = picture ? .55f : dark ? .24f : .0f;
        s.shade = picture ? .16f : dark ? .12f : 0;
        s.hair = picture ? 0 : dark ? .25f : .17f;
        s.shadow = picture ? .12f : 0;
        s.tintGradient = picture ? 0 : -.012f;
        break;
    case CLGlassClear:
        s.fog[0] = s.fog[1] = s.fog[2] = 1;
        s.fog[3] = pressed ? .22f : hover ? .13f : .05f;
        s.glow = .26f;
        s.light = .85f;
        s.shade = .16f;
        s.shadow = .20f;
        break;
    default:
        s.fog[0] = s.fog[1] = s.fog[2] = 1;
        if (picture)
            s.fog[3] = dark ? (pressed ? .32f : hover ? .24f : .15f) : pressed ? .40f : hover ? .30f : .20f;
        else
            s.fog[3] = dark ? (pressed ? .20f : hover ? .13f : 0) : pressed ? 0 : hover ? 1 : .80f;
        s.glow = picture ? .20f : dark ? .07f : .0f;
        s.light = picture ? .78f : dark ? .30f : .9f;
        s.shade = picture ? .14f : dark ? .10f : 0;
        s.hair = picture ? 0 : dark ? .30f : .115f;
        s.shadow = picture ? .20f : dark ? .30f : .13f;
        if (tint != nil) {
            components(tint, c);
            memcpy(s.tint, c, sizeof(c));
        }
        break;
    }
    if (state & CLFlat)
        s.shadow = 0;
    if (state & CLDisabled) {
        s.alpha = style == CLGlassProminent ? .42f : picture ? .5f : .72f;
        s.shadow = 0;
    }
    return s;
}

#pragma mark Zeichnen

static NSString *colorKey(NSColor *c)
{
    float v[4];

    if (c == nil)
        return @"-";
    components(c, v);
    return [NSString stringWithFormat:@"%.3f,%.3f,%.3f,%.3f", v[0], v[1], v[2], v[3]];
}

static void keep(NSImage *image, NSString *key)
{
    if (cache == nil) {
        cache = [[NSMutableDictionary alloc] init];
        cacheOrder = [[NSMutableArray alloc] init];
    }
    if ([cacheOrder count] >= 160) {
        [cache removeObjectForKey:cacheOrder[0]];
        [cacheOrder removeObjectAtIndex:0];
    }
    cache[key] = image;
    [cacheOrder addObject:key];
}

void CLGlassFlush(void)
{
    [cache removeAllObjects];
    [cacheOrder removeAllObjects];
}

static NSBitmapImageRep *bitmap(int w, int h)
{
    NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8
        samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32] autorelease];

    if (rep != nil)
        memset([rep bitmapData], 0, (size_t)w * h * 4);
    return rep;
}

// Ausschnitt des Hintergrunds, unscharf nach Art des Glases; der Aufrufer gibt px frei
static cg_backdrop excerpt(CLBackdrop *b, int x, int y, int w, int h, int margin, int blur)
{
    cg_backdrop out;
    int ew = w + 2 * margin, eh = h + 2 * margin;
    unsigned char *px = malloc((size_t)ew * eh * 4);

    memset(&out, 0, sizeof(out));
    if (px == NULL)
        return out;
    for (int j = 0; j < eh; j++) {
        int sy = MIN(MAX(y - margin + j, 0), b->_h - 1);
        for (int i = 0; i < ew; i++) {
            int sx = MIN(MAX(x - margin + i, 0), b->_w - 1);
            memcpy(px + ((size_t)j * ew + i) * 4, b->_px + ((size_t)sy * b->_w + sx) * 4, 4);
        }
    }
    if (blur > 0)
        cg_box(px, ew, eh, ew * 4, 4, blur);
    out.px = px;
    out.w = ew;
    out.h = eh;
    out.stride = ew * 4;
    out.x = out.y = margin;
    return out;
}

static int blurFor(CLGlassStyle style)
{
    switch (style) {
    case CLGlassClear: return 1;
    case CLGlassProminent: return 5;
    case CLGlassField: return 6;
    default: return 4;
    }
}

void CLDrawGlass(NSRect r, CGFloat radius, CLGlassStyle style, NSColor *tint, unsigned state, CLBackdrop *backdrop)
{
    int w = (int)ceil(NSWidth(r)), h = (int)ceil(NSHeight(r)), m, iw, ih;
    int ox = (int)floor(NSMinX(r)), oy = (int)floor(NSMinY(r));
    NSString *key;
    NSImage *image;

    if (w < 2 || h < 2)
        return;
    if (radius < 0 || radius > MIN(w, h) / 2.0)
        radius = MIN(w, h) / 2.0;
    cg_style s = look(style, tint, state, backdrop != nil, MIN(w, h));
    m = s.shadow > 0 ? (int)ceil(s.shadowBlur / 2 + s.shadowY) + 1 : 1;
    iw = w + 2 * m;
    ih = h + 2 * m;
    key = backdrop ? [NSString stringWithFormat:@"%u %d,%d %dx%d %.1f %d %x %@", backdrop->_serial, ox, oy, w, h, radius, style, state & ~CLFocused, colorKey(tint)]
                   : [NSString stringWithFormat:@"%dx%d %.1f %d %x %@", w, h, radius, style, state & ~CLFocused, colorKey(tint)];
    if (style == CLGlassProminent && tint == nil)
        key = [key stringByAppendingString:colorKey(CLAccent())];
    image = cache[key];
    if (image == nil) {
        NSBitmapImageRep *rep = bitmap(iw, ih);
        cg_backdrop b;

        if (rep == nil)
            return;
        if (backdrop != nil) {
            b = excerpt(backdrop, ox - m, oy - m, iw, ih, 24, blurFor(style));
        } else {
            BOOL dark = (state & CLDark) != 0;
            memset(&b, 0, sizeof(b));
            // die Fläche eines Fensters unter dem Glas
            b.color[0] = dark ? .235f : .905f, b.color[1] = dark ? .225f : .90f, b.color[2] = dark ? .265f : .925f, b.color[3] = 1;
        }
        cg_glass_rect([rep bitmapData], iw, ih, iw * 4, m, m, w, h, radius, &s, &b);
        free((void *)b.px);
        image = [[[NSImage alloc] initWithSize:NSMakeSize(iw, ih)] autorelease];
        [image addRepresentation:rep];
        keep(image, key);
    }
    [image drawInRect:NSMakeRect(ox - m, oy - m, iw, ih) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1
       respectFlipped:YES hints:nil];
    if (state & CLFocused)
        CLDrawFocusRing(NSMakeRect(ox, oy, w, h), radius, nil);
}

// Farbe über o legen, o ist vormultipliziert
static void lay(float *o, float r, float g, float b, float a)
{
    o[0] = r * a + o[0] * (1 - a), o[1] = g * a + o[1] * (1 - a), o[2] = b * a + o[2] * (1 - a), o[3] = a + o[3] * (1 - a);
}

#define PANEL_DEPTH 9   // so weit reicht der Lichtsaum nach innen

// ein Punkt der Fläche: in = Tiefe unter dem Rand, (nx, ny) = Richtung nach außen, y nach unten; das Licht kommt von links oben
static void panelPoint(float *o, float in, float nx, float ny, const CGFloat *tint, float veil, BOOL dark)
{
    float up = -.45f * nx - .89f * ny, lit = MAX(up, 0), back = MAX(-up, 0), line = cg_clamp(1 - fabsf(in - 1.5f), 0, 1);

    o[0] = o[1] = o[2] = o[3] = 0;
    lay(o, tint[0], tint[1], tint[2], veil);
    lay(o, 1, 1, 1, line * (dark ? .09f + .38f * lit + .12f * back : .30f + .58f * lit + .20f * back));
    if (in > 1)
        lay(o, 1, 1, 1, expf(-(in - 1) / 2.2f) * lit * (dark ? .08f : .20f));
    lay(o, 0, 0, 0, cg_clamp(1 - fabsf(in - .5f), 0, 1) * (dark ? .55f : .17f));
    for (int k = 0; k < 4; k++)
        o[k] *= cg_clamp(in + .5f, 0, 1);
}

static NSColor *unpremult(const float *o)
{
    return o[3] <= 0 ? nil : [NSColor colorWithDeviceRed:o[0] / o[3] green:o[1] / o[3] blue:o[2] / o[3] alpha:o[3]];
}

void CLDrawPanel(NSRect r, CGFloat radius, NSColor *tint, CGFloat veil, unsigned state)
{
    BOOL dark = (state & CLDark) != 0, flipped = [[NSGraphicsContext currentContext] isFlipped];
    int x = (int)floor(NSMinX(r)), y = (int)floor(NSMinY(r)), w = (int)round(NSWidth(r)), h = (int)round(NSHeight(r)), c;
    CGFloat t[4] = { dark ? .135 : .975, dark ? .13 : .97, dark ? .155 : .985, 1 };
    NSString *key;
    float o[4];
    BOOL whole;

    if (w < 2 || h < 2)
        return;
    if (!(state & CLFlat))
        veil = CLVeilAlpha(veil);
    if (radius < 0 || radius > MIN(w, h) / 2.0)
        radius = MIN(w, h) / 2.0;
    if (tint != nil)
        [[tint colorUsingColorSpaceName:NSDeviceRGBColorSpace] getRed:&t[0] green:&t[1] blue:&t[2] alpha:&t[3]];
    c = MAX((int)ceil(radius), PANEL_DEPTH) + 1;
    whole = w < 2 * c || h < 2 * c;
    // Ecken als Bild (kleine Flächen ganz), Kanten und Mitte als Rechtecke: so kostet die Größe nichts
    key = [NSString stringWithFormat:@"p%.1f %.2f %d %.3f,%.3f,%.3f %dx%d", radius, veil, dark, t[0], t[1], t[2], whole ? w : 0, whole ? h : 0];
    for (int part = 0; part < (whole ? 1 : 4); part++) {
        int iw = whole ? w : c, ih = whole ? h : c;                       // part: 0 links oben, 1 rechts oben, 2 links unten, 3 rechts unten
        NSString *k = [key stringByAppendingFormat:@" %d", part];
        NSImage *image = cache[k];

        if (image == nil) {
            NSBitmapImageRep *rep = bitmap(iw, ih);
            unsigned char *px = [rep bitmapData];
            float hw = whole ? w / 2.f : c + 64, hh = whole ? h / 2.f : c + 64;   // halbe Größe der gedachten Fläche

            if (px == NULL)
                return;
            for (int j = 0; j < ih; j++)
                for (int i = 0; i < iw; i++) {
                    float ax = (part & 1 ? 2 * hw - iw : 0) + i + .5f - hw, ay = (part & 2 ? 2 * hh - ih : 0) + j + .5f - hh;
                    float qx = fabsf(ax) - (hw - (float)radius), qy = fabsf(ay) - (hh - (float)radius), nx = 0, ny = 0, d;

                    if (qx > 0 && qy > 0) {
                        float l = sqrtf(qx * qx + qy * qy);
                        d = l - (float)radius, nx = qx / l, ny = qy / l;
                    } else if (qx > qy)
                        d = qx - (float)radius, nx = 1;
                    else
                        d = qy - (float)radius, ny = 1;
                    panelPoint(o, -d, ax < 0 ? -nx : nx, ay < 0 ? -ny : ny, t, veil, dark);
                    for (int n = 0; n < 4; n++)
                        px[(j * iw + i) * 4 + n] = (unsigned char)(cg_clamp(o[n], 0, 1) * 255 + .5f);
                }
            image = [[[NSImage alloc] initWithSize:NSMakeSize(iw, ih)] autorelease];
            [image addRepresentation:rep];
            keep(image, k);
        }
        BOOL low = (part & 2) != 0;   // untere Hälfte auf dem Bildschirm
        [image drawInRect:NSMakeRect(part & 1 ? x + w - iw : x, low == flipped ? y + h - ih : y, iw, ih) fromRect:NSZeroRect
                operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    if (whole)
        return;
    for (int side = 0; side < 4; side++)       // oben, unten, links, rechts
        for (int k = 0; k < PANEL_DEPTH; k++) {
            int top = flipped ? y + k : y + h - 1 - k, bottom = flipped ? y + h - 1 - k : y + k;
            NSColor *color;

            panelPoint(o, k + .5f, side == 2 ? -1 : side == 3 ? 1 : 0, side == 0 ? -1 : side == 1 ? 1 : 0, t, veil, dark);
            if ((color = unpremult(o)) == nil)
                continue;
            [color setFill];
            NSRectFillUsingOperation(side == 0 ? NSMakeRect(x + c, top, w - 2 * c, 1) : side == 1 ? NSMakeRect(x + c, bottom, w - 2 * c, 1)
                                     : NSMakeRect(side == 2 ? x + k : x + w - 1 - k, y + c, 1, h - 2 * c), NSCompositeSourceOver);
        }
    panelPoint(o, 99, 0, 0, t, veil, dark);
    if (unpremult(o) == nil)
        return;
    [unpremult(o) setFill];
    NSRectFillUsingOperation(NSMakeRect(x + c, y + PANEL_DEPTH, w - 2 * c, h - 2 * PANEL_DEPTH), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(x + PANEL_DEPTH, y + c, c - PANEL_DEPTH, h - 2 * c), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(x + w - c, y + c, c - PANEL_DEPTH, h - 2 * c), NSCompositeSourceOver);
}

void CLDrawFocusRing(NSRect r, CGFloat radius, NSColor *color)
{
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, -3, -3) xRadius:radius + 3 yRadius:radius + 3];

    [[(color ?: CLAccent()) colorWithAlphaComponent:.55] setStroke];
    [ring setLineWidth:3];
    [ring stroke];
}

CGFloat CLButtonWidth(NSString *title, CGFloat height)
{
    CGFloat size = height >= 40 ? 15 : height >= 32 ? 13.5 : 13;

    return ceil([title sizeWithAttributes:@{ NSFontAttributeName: CLFont(size, 600) }].width) + height;
}

void CLDrawButton(NSRect r, NSString *title, CLGlassStyle style, unsigned state, CLBackdrop *backdrop)
{
    CGFloat size = NSHeight(r) >= 40 ? 15 : NSHeight(r) >= 32 ? 13.5 : 13;
    BOOL light = style == CLGlassProminent || backdrop != nil || (state & CLDark);
    NSColor *color = light ? [NSColor colorWithCalibratedWhite:1 alpha:state & CLDisabled ? .62 : 1]
                           : [NSColor colorWithCalibratedRed:.10 green:.085 blue:.14 alpha:state & CLDisabled ? .4 : .92];
    NSDictionary *a = @{ NSFontAttributeName: CLFont(size, style == CLGlassProminent ? 600 : 500), NSForegroundColorAttributeName: color };
    NSSize s = [title sizeWithAttributes:a];

    CLDrawGlass(r, -1, style, nil, state, backdrop);
    [title drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(NSMidY(r) - s.height / 2)) withAttributes:a];
}

void CLDrawRoundButton(NSRect r, CLGlassStyle style, unsigned state, CLBackdrop *backdrop)
{
    CLDrawGlass(r, -1, style, nil, state, backdrop);
}

// leicht gewölbt, die Zeichen erst unter dem Zeiger
void CLDrawLight(NSRect r, int which, BOOL over, BOOL grey, BOOL dark)
{
    static const float tint[3][3] = { { 1, .37f, .345f }, { 1, .74f, .18f }, { .19f, .80f, .29f } }, arm[3] = { 2.5f, 3.2f, 3 };
    const float *t = tint[which];
    CGFloat s = NSWidth(r) / 14, x = NSMidX(r), y = NSMidY(r), a = arm[which] * s;
    NSBezierPath *p = [NSBezierPath bezierPath];

    CLDrawGlass(r, -1, CLGlassProminent, grey ? [NSColor colorWithCalibratedWhite:dark ? .36 : .80 alpha:1]
                                              : [NSColor colorWithCalibratedRed:t[0] green:t[1] blue:t[2] alpha:1], CLFlat, nil);
    if (!over || grey)
        return;
    [p moveToPoint:NSMakePoint(x - a, which ? y : y - a)];
    [p lineToPoint:NSMakePoint(x + a, which ? y : y + a)];
    if (which != 1) {
        [p moveToPoint:NSMakePoint(which ? x : x + a, y - a)];
        [p lineToPoint:NSMakePoint(which ? x : x - a, y + a)];
    }
    [p setLineWidth:(which == 1 ? 1.6 : 1.5) * s];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [[NSColor colorWithCalibratedRed:t[0] * .42 green:t[1] * .30 blue:t[2] * .22 alpha:.95] setStroke];
    [p stroke];
}

void CLDrawArrow(NSPoint c, CGFloat size, BOOL right, NSColor *color, CGFloat width)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat d = right ? 1 : -1;

    [p moveToPoint:NSMakePoint(c.x - d * size, c.y)];
    [p lineToPoint:NSMakePoint(c.x + d * size, c.y)];
    [p moveToPoint:NSMakePoint(c.x + d * size * .2, c.y - size * .8)];
    [p lineToPoint:NSMakePoint(c.x + d * size, c.y)];
    [p lineToPoint:NSMakePoint(c.x + d * size * .2, c.y + size * .8)];
    [p setLineWidth:width];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [p setLineJoinStyle:NSRoundLineJoinStyle];
    [color setStroke];
    [p stroke];
}

void CLDrawGlassText(NSString *text, NSPoint at, NSDictionary *attributes, CLBackdrop *backdrop, unsigned state, CGFloat alpha)
{
    NSSize size = [text sizeWithAttributes:attributes];
    int m = 22, w = (int)ceil(size.width) + 8, h = (int)ceil(size.height) + 8, iw = w + 2 * m, ih = h + 2 * m;
    int ox = (int)floor(at.x) - 4 - m, oy = (int)floor(at.y) - 4 - m;
    NSFont *font = attributes[NSFontAttributeName];
    NSString *key = [NSString stringWithFormat:@"t%u %d,%d %@ %.1f %x %@", backdrop ? backdrop->_serial : 0, ox, oy, [font fontName], [font pointSize], state, text];
    NSImage *image = cache[key];

    if (image == nil && size.width > 0) {
        NSBitmapImageRep *shape = bitmap(w, h), *rep = bitmap(iw, ih);
        NSMutableDictionary *a = [[attributes mutableCopy] autorelease];
        unsigned char *mask = malloc((size_t)w * h), *px;
        cg_style s;
        cg_backdrop b;

        if (shape == nil || rep == nil || mask == NULL) {
            free(mask);
            return;
        }
        [a removeObjectForKey:NSShadowAttributeName];
        a[NSForegroundColorAttributeName] = [NSColor whiteColor];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:shape]];
        [text drawAtPoint:NSMakePoint(4, 4) withAttributes:a];
        [[NSGraphicsContext currentContext] flushGraphics];
        [NSGraphicsContext restoreGraphicsState];
        px = [shape bitmapData];
        for (size_t i = 0; i < (size_t)w * h; i++)
            mask[i] = px[i * 4 + 3];

        memset(&s, 0, sizeof(s));
        s.scale = 1, s.alpha = 1;
        s.lens = cg_clamp([font pointSize] * .085f, 3, 11);
        s.power = 1.5f, s.sat = 1.35f;
        // Ziffern müssen auf jedem Bild lesbar bleiben: heller Schleier, das Bild scheint noch durch
        s.fog[0] = s.fog[1] = s.fog[2] = 1, s.fog[3] = state & CLDark ? .64f : .74f;
        s.tintGradient = .10f;
        s.glow = .55f, s.light = 1, s.shade = .07f;
        s.shadow = .30f, s.shadowBlur = 20, s.shadowY = 3;
        if (backdrop != nil)
            b = excerpt(backdrop, ox, oy, iw, ih, 16, 3);
        else {
            memset(&b, 0, sizeof(b));
            b.color[0] = b.color[1] = b.color[2] = b.color[3] = 1;
        }
        cg_glass_mask([rep bitmapData], iw, ih, iw * 4, mask, w, h, m, m, &s, &b);
        free((void *)b.px);
        free(mask);
        image = [[[NSImage alloc] initWithSize:NSMakeSize(iw, ih)] autorelease];
        [image addRepresentation:rep];
        keep(image, key);
    }
    [image drawInRect:NSMakeRect(ox, oy, iw, ih) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:alpha
       respectFlipped:YES hints:nil];
}

void CLDrawSwitch(NSRect r, BOOL on, unsigned state)
{
    CGFloat h = NSHeight(r), k = h - 4, kw = floor(k * 1.36);
    NSRect knob = NSMakeRect(on ? NSMaxX(r) - 2 - kw : NSMinX(r) + 2, NSMinY(r) + 2, kw, k);
    BOOL dark = (state & CLDark) != 0;
    NSColor *off = dark ? [NSColor colorWithCalibratedWhite:1 alpha:.17] : [NSColor colorWithCalibratedWhite:0 alpha:.13];
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:r xRadius:h / 2 yRadius:h / 2];

    [(on ? [CLAccent() colorWithAlphaComponent:state & CLDisabled ? .45 : 1] : off) setFill];
    [track fill];
    [[NSColor colorWithCalibratedWhite:0 alpha:on ? .10 : .06] setStroke];
    [track setLineWidth:.5];
    [track stroke];
    CLDrawGlass(knob, -1, CLGlassRegular, [NSColor colorWithCalibratedWhite:1 alpha:.97], (state & (CLHover | CLPressed)) | (state & CLDisabled ? CLFlat : 0), nil);
}

@interface NSMenu (PDCancelTracking)
+ (void)_pdCancelTracking;
@end

void CLMenuOpen(BOOL open)
{
    static int state = NOTIFY_TOKEN_INVALID, dismiss;
    static _Atomic(BOOL) own;

    // die Schleife des Menüs belegt die Hauptwarteschlange; der Merker darf von überall kommen
    if (state == NOTIFY_TOKEN_INVALID) {
        notify_register_check("org.clokeos.menu.open", &state);
        notify_register_dispatch("org.clokeos.menu.dismiss", &dismiss, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(int t) {
            // die Meldung geht an alle: ohne eigenes offenes Menü bräche sie das nächste ab
            if (own)
                [NSMenu _pdCancelTracking];
        });
    }
    own = open;
    notify_set_state(state, open ? (uint64_t)getpid() : 0);
    notify_post("org.clokeos.menu.open");
}
