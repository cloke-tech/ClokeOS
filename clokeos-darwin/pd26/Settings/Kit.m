// Kit.m - ClokeOS: Farben, Schrift, Karten und Zeilen der Einstellungen (SettingsKit.h)
// Zeilenmodell nach PureDarwins Settings, Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

#import "SettingsKit.h"
#include <unistd.h>
uint32_t notify_post(const char *name);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_set_state(int token, uint64_t state64);
uint32_t notify_cancel(int token);

#pragma mark Farben und Schrift

BOOL darkNow(void)
{
    return [[NSAppearance currentDrawingAppearance] _isDark];
}

unsigned glassNow(void) { return darkNow() ? CLDark : 0; }

NSColor *rgba(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

NSColor *fixed(int r, int g, int b) { return rgba(r, g, b, 1); }

// hell und dunkel, entschieden beim Zeichnen; die Werte sind die der Dienstprogramme (PDUtility.m)
static NSColor *pair(unsigned light, unsigned dark)
{
    unsigned v = darkNow() ? dark : light;

    return fixed(v >> 16, (v >> 8) & 0xff, v & 0xff);
}

NSColor *ink(void)     { return pair(0x1b1920, 0xecebef); }
NSColor *soft(void)    { return pair(0x5d5966, 0xb4b0bb); }
NSColor *faint(void)   { return pair(0x7d7985, 0x98949f); }
NSColor *content(void) { return pair(0xffffff, 0x1e1d22); }
NSColor *side(void)    { return pair(0xeeecf2, 0x29272e); }
NSColor *surface(void) { return pair(0xf6f5f9, 0x29282e); }
NSColor *trough(void)  { return pair(0xdedce4, 0x45424c); }
NSColor *hair(void)    { return [NSColor colorWithCalibratedWhite:darkNow() ? 1 : 0 alpha:darkNow() ? .09 : .085]; }
NSColor *good(void)    { return fixed(0x4c, 0xae, 0x4f); }
NSColor *bad(void)     { return pair(0xd13b30, 0xff6b60); }

NSFont *font(NSString *name, CGFloat size)
{
    return [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
}

// Der Schlüssel nennt die Farbwerte. PDs Beschreibung einer Farbe enthält nur eine Adresse, und die gehört nach dem Freigeben
// irgendwann einer anderen Farbe; dann erschien Text mal grau statt schwarz oder umgekehrt
NSDictionary *attrs(NSString *face, CGFloat size, NSColor *color)
{
    static NSMutableDictionary *cache;
    CGFloat c[4] = { 0, 0, 0, 1 };
    NSString *key;
    NSDictionary *a;

    color = [color colorUsingColorSpaceName:NSCalibratedRGBColorSpace] ?: color;
    [color getRed:&c[0] green:&c[1] blue:&c[2] alpha:&c[3]];
    key = [NSString stringWithFormat:@"%@|%g|%.3f %.3f %.3f %.3f", face, size, c[0], c[1], c[2], c[3]];
    if ((a = cache[key]) != nil)
        return a;
    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    a = @{ NSFontAttributeName: font(face, size), NSForegroundColorAttributeName: color };
    cache[key] = a;
    return a;
}

// each try is a full text layout, so the answer is kept for the next draw
NSString *fitted(NSString *text, NSDictionary *a, CGFloat width)
{
    static NSMutableDictionary *cache;
    NSFont *f = a[NSFontAttributeName];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%g|%g", text, [f fontName], [f pointSize], width];
    NSString *result = cache[key];
    NSUInteger n = [text length];

    if (result != nil)
        return result;
    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    result = @"…";
    if ([text sizeWithAttributes:a].width <= width)
        result = text;
    while (result != text && n > 1) {
        NSString *cut = [[text substringToIndex:--n] stringByAppendingString:@"…"];

        if ([cut sizeWithAttributes:a].width <= width) {
            result = cut;
            break;
        }
    }
    if ([cache count] > 2000)
        [cache removeAllObjects];
    if (result != nil)
        cache[key] = result;
    return result;
}

// an Wortgrenzen umbrochen
NSArray *wrapped(NSString *text, NSDictionary *a, CGFloat width)
{
    static NSMutableDictionary *cache;
    NSFont *f = a[NSFontAttributeName];
    NSString *key = [NSString stringWithFormat:@"%@|%@|%g|%g", text, [f fontName], [f pointSize], width];
    NSMutableArray *lines = cache[key];
    NSString *line = nil;

    if (lines != nil)
        return lines;
    lines = [NSMutableArray array];
    for (NSString *paragraph in [text componentsSeparatedByString:@"\n"]) {
        line = nil;
        for (NSString *word in [paragraph componentsSeparatedByString:@" "]) {
            NSString *next = line != nil ? [NSString stringWithFormat:@"%@ %@", line, word] : word;

            if (line != nil && [next sizeWithAttributes:a].width > width) {
                [lines addObject:line];
                next = word;
            }
            line = next;
        }
        [lines addObject:line ?: @""];
    }
    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    if ([cache count] > 500)
        [cache removeAllObjects];
    cache[key] = lines;
    return lines;
}

NSImage *image(NSString *name)
{
    static NSMutableDictionary *cache;
    NSImage *img;

    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    if ((img = cache[name]) == nil) {
        NSString *path = [name isAbsolutePath] ? name : [[NSBundle mainBundle] pathForResource:name ofType:@"png"];

        img = path != nil ? [[[NSImage alloc] initWithContentsOfFile:path] autorelease] : nil;
        if (img == nil)
            return nil;
        cache[name] = img;
    }
    return img;
}

NSArray *action(NSString *title, BOOL button, void (^block)(void))
{
    return @[ title, @(button), [[block copy] autorelease] ];
}

NSImage *newSmallCopy(NSString *path, CGFloat side)
{
    NSImage *full = [[NSImage alloc] initWithContentsOfFile:path], *small = nil;
    NSSize s = [full size];
    CGFloat k = MIN(1, side / MAX(MAX(s.width, s.height), 1));
    int w = MAX(1, (int)round(s.width * k)), h = MAX(1, (int)round(s.height * k));

    if (full != nil && s.width > 0 && s.height > 0) {
        NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32] autorelease];

        memset([rep bitmapData], 0, (size_t)w * h * 4);
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
        [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
        [full drawInRect:NSMakeRect(0, 0, w, h) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
        [NSGraphicsContext restoreGraphicsState];
        small = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
        [small addRepresentation:rep];
    }
    [full release];
    return small;
}

// Ein Beschnitt mit runden Ecken legt in Onyx2D eine Maske in Fenstergröße an, bei 15 Bildern merkt man das.
// Darum wird jedes Bild einmal in seiner Größe gerechnet, mit durchsichtigen Ecken, und dann nur noch hingelegt
void drawPicture(NSImage *img, NSRect r, CGFloat radius, NSColor *empty)
{
    static NSMutableDictionary *cache;
    int w = (int)NSWidth(r), h = (int)NSHeight(r);
    NSString *key = [NSString stringWithFormat:@"%p|%d|%d|%g", img, w, h, radius];
    NSImage *ready = cache[key];
    NSSize s = [img size];

    if (img == nil || s.width <= 0 || s.height <= 0 || w < 1 || h < 1) {
        fillRounded(r, radius, empty);
        return;
    }
    if (ready == nil) {
        NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32] autorelease];
        CGFloat k = MAX(w / s.width, h / s.height);
        unsigned char *px = [rep bitmapData];

        memset(px, 0, (size_t)w * h * 4);
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
        [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
        [img drawInRect:NSMakeRect((w - s.width * k) / 2, (h - s.height * k) / 2, s.width * k, s.height * k) fromRect:NSZeroRect
              operation:NSCompositeSourceOver fraction:1];
        [NSGraphicsContext restoreGraphicsState];
        for (int cy = 0; cy < radius; cy++) {
            for (int cx = 0; cx < radius; cx++) {
                CGFloat in = MIN(MAX(radius + .5 - hypot(radius - cx - .5, radius - cy - .5), 0), 1);
                int xs[2] = { cx, w - 1 - cx }, ys[2] = { cy, h - 1 - cy };

                if (in >= 1)
                    continue;
                for (int c = 0; c < 4; c++) {
                    unsigned char *p = px + ((size_t)ys[c / 2] * w + xs[c % 2]) * 4;

                    for (int b = 0; b < 4; b++)
                        p[b] = (unsigned char)(p[b] * in);
                }
            }
        }
        ready = [[[NSImage alloc] initWithSize:NSMakeSize(w, h)] autorelease];
        [ready addRepresentation:rep];
        if (cache == nil)
            cache = [[NSMutableDictionary alloc] init];
        if ([cache count] > 80)
            [cache removeAllObjects];
        cache[key] = ready;
    }
    [ready drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
}

void fillRounded(NSRect r, CGFloat radius, NSColor *color)
{
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
}

NSString *byteString(double bytes)
{
    return CLDecimal(bytes >= 1e12 ? [NSString stringWithFormat:@"%.2f TB", bytes / 1e12] : bytes >= 1e11 ? [NSString stringWithFormat:@"%.0f GB", bytes / 1e9]
         : bytes >= 1e9 ? [NSString stringWithFormat:@"%.1f GB", bytes / 1e9] : bytes >= 1e6 ? [NSString stringWithFormat:@"%.0f MB", bytes / 1e6]
         : bytes >= 1e3 ? [NSString stringWithFormat:@"%.0f KB", bytes / 1e3] : [NSString stringWithFormat:@"%.0f B", bytes]);
}

// macOS's AppleAccentColor numbers, in the demo's swatch order
const SettingsAccent accents[8] = {
    { 4, 0x2f, 0x6f, 0xdb }, { 5, 0x7c, 0x5c, 0xf0 }, { 6, 0xe0, 0x45, 0x7b }, { 0, 0xe5, 0x48, 0x3f },
    { 1, 0xf0, 0x8a, 0x24 }, { 2, 0xf2, 0xc2, 0x30 }, { 3, 0x4c, 0xae, 0x4f }, { -1, 0x8c, 0x8c, 0x8c },
};

int accentValue(void)
{
    id v = PDGlobalPref(@"AppleAccentColor");

    return v != nil ? [v intValue] : 5;     // Standardakzent lila (macOS-Wert 5)
}

NSColor *accent(void) { return CLAccent(); }

NSArray *asAdmin(NSArray *argv)
{
    return getuid() == 0 ? argv : [@[ @"/usr/bin/sudo", @"-n" ] arrayByAddingObjectsFromArray:argv];
}

// Neustart aus der Sitzung: die Menüleiste fragt nach (außer mit ask NO), lässt die Programme sichern und gibt es an loginwindow weiter
void ckEndSession(const char *kind, BOOL ask)
{
    const char *k = getenv("PD_LOGIN_SESSION");
    char name[64];
    int token;

    snprintf(name, sizeof(name), "org.clokeos.end.%s", kind);
    if (notify_register_check(name, &token) != 0)
        return;
    notify_set_state(token, ask || k == NULL ? 0 : strtoull(k, NULL, 16));
    notify_post(name);
    notify_cancel(token);
}

// Version aus ClokeOSVersion.plist („4.0 Venus“), die Basis (PureDarwin) steht in „Info“ getrennt
NSString *clokeVersionString(void)
{
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/CoreServices/ClokeOSVersion.plist"];

    return d == nil ? @"ClokeOS" : [NSString stringWithFormat:@"%@ “%@”", d[@"ProductVersion"] ?: @"?", d[@"ProductCodename"] ?: @""];
}

#pragma mark Zeilen

@implementation SettingsHit
- (void)dealloc
{
    [block release];
    [super dealloc];
}
@end

@implementation SettingsView (Rows)

- (CGFloat)cardWidth
{
    return NSWidth([self bounds]) - SIDE_W - 2 * PAD;
}

- (void)setMessage:(NSString *)message
{
    NSString *new = [message copy];

    [_message release];
    _message = new;
}

- (void)hit:(NSRect)r block:(HitBlock)block
{
    SettingsHit *h = [[[SettingsHit alloc] init] autorelease];

    h->rect = r;
    h->block = [block copy];
    [_hits addObject:h];
}

// a row in a card: its height and how it draws itself into the rect it gets
- (NSDictionary *)row:(CGFloat)height draw:(DrawBlock)draw
{
    return @{ @"h": @(height), @"draw": [[draw copy] autorelease] };
}

static NSDictionary *subText(BOOL code)
{
    return code ? attrs(@"SourceCodePro-Regular", 11, faint()) : attrs(@"Inter-Regular", 11, faint());
}

// Höhe einer Zeile, deren Nebentext in width umbricht
static CGFloat rowHeight(NSString *sub, CGFloat width, BOOL code)
{
    return sub == nil ? ROW_MIN : MAX(48, 34 + 14 * [wrapped(sub, subText(code), width) count]);
}

- (void)drawLabel:(NSString *)label sub:(NSString *)sub in:(NSRect)r code:(BOOL)code
{
    NSDictionary *main = attrs(@"Inter-Regular", 13, ink()), *small = subText(code);
    NSArray *lines = sub == nil ? @[] : wrapped(sub, small, NSWidth(r));
    CGFloat y;

    if (34 + 14 * [lines count] > NSHeight(r) + 6 && [lines count] > 1)
        lines = @[ fitted(sub, small, NSWidth(r)) ];
    y = NSMinY(r) + floor((NSHeight(r) - 16 - ([lines count] > 0 ? 1 + 14 * [lines count] : 0)) / 2);
    [fitted(label, main, NSWidth(r)) drawAtPoint:NSMakePoint(NSMinX(r), y) withAttributes:main];
    y += 17;
    for (NSString *line in lines) {
        [fitted(line, small, NSWidth(r)) drawAtPoint:NSMakePoint(NSMinX(r), y) withAttributes:small];
        y += 14;
    }
}

- (NSDictionary *)valueRow:(NSString *)label value:(NSString *)value
{
    return [self row:ROW_MIN draw:^(NSRect r) {
        NSDictionary *a = attrs(@"Inter-Regular", 13, soft());
        NSString *v = fitted(value ?: @"", a, NSWidth(r) * 0.62);
        NSSize s = [v sizeWithAttributes:a];

        [self drawLabel:label sub:nil in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r), NSWidth(r) - 2 * INSET - s.width - 12, NSHeight(r)) code:NO];
        [v drawAtPoint:NSMakePoint(NSMaxX(r) - INSET - s.width, NSMinY(r) + floor((NSHeight(r) - s.height) / 2)) withAttributes:a];
    }];
}

// ein Absatz in einer Karte, umbrochen, so hoch wie nötig
- (NSDictionary *)textRow:(NSString *)string
{
    NSDictionary *a = attrs(@"Inter-Regular", 12, soft());
    NSArray *lines = wrapped(string, a, [self cardWidth] - 2 * INSET);

    return [self row:16 * [lines count] + 22 draw:^(NSRect r) {
        CGFloat y = NSMinY(r) + 11;

        for (NSString *line in lines) {
            [line drawAtPoint:NSMakePoint(NSMinX(r) + INSET, y) withAttributes:a];
            y += 16;
        }
    }];
}

- (NSDictionary *)progressRow:(NSString *)label value:(double)value
{
    return [self row:label != nil ? 50 : ROW_MIN draw:^(NSRect r) {
        NSRect bar = NSMakeRect(NSMinX(r) + INSET, label != nil ? NSMaxY(r) - 18 : NSMidY(r) - 3, NSWidth(r) - 2 * INSET, 6);

        if (label != nil)
            [self drawLabel:label sub:nil in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r) + 4, NSWidth(r) - 2 * INSET, 26) code:NO];
        fillRounded(bar, 3, trough());
        fillRounded(NSMakeRect(NSMinX(bar), NSMinY(bar), MAX(6, NSWidth(bar) * MIN(value, 1)), 6), 3, accent());
    }];
}

- (NSDictionary *)switchRow:(NSString *)label sub:(NSString *)sub on:(BOOL)on toggle:(void (^)(BOOL))toggle
{
    return [self switchRow:label sub:sub code:NO dot:nil on:on enabled:YES toggle:toggle];
}

- (NSDictionary *)switchRow:(NSString *)label sub:(NSString *)sub code:(BOOL)code dot:(NSColor *)dot
                         on:(BOOL)on enabled:(BOOL)enabled toggle:(void (^)(BOOL))toggle
{
    CGFloat left = INSET + (dot != nil ? 14 : 0);

    return [self row:rowHeight(sub, [self cardWidth] - left - INSET - 38 - 16, code) draw:^(NSRect r) {
        NSRect sw = NSMakeRect(NSMaxX(r) - INSET - 38, floor(NSMidY(r) - 11), 38, 22);
        CGFloat x = NSMinX(r) + left;

        if (dot != nil) {
            [dot setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(r) + INSET, NSMinY(r) + floor((NSHeight(r) - (sub != nil ? 30 : 16)) / 2) + 4, 8, 8)] fill];
        }
        [self drawLabel:label sub:sub in:NSMakeRect(x, NSMinY(r), NSMinX(sw) - 16 - x, NSHeight(r)) code:code];
        CLDrawSwitch(sw, on, glassNow() | (enabled ? 0 : CLDisabled));
        if (enabled) {
            [self hit:NSInsetRect(sw, -4, -6) block:^(NSPoint p, BOOL dragging) {
                if (!dragging)
                    toggle(!on);
            }];
        }
    }];
}

- (NSDictionary *)sliderRow:(NSString *)label value:(CGFloat)value change:(void (^)(CGFloat, BOOL))change
{
    return [self sliderRow:label low:nil high:nil value:value change:change];
}

- (NSDictionary *)sliderRow:(NSString *)label low:(NSString *)low high:(NSString *)high value:(CGFloat)value
                     change:(void (^)(CGFloat, BOOL))change
{
    return [self row:low != nil ? 54 : ROW_MIN draw:^(NSRect r) {
        CGFloat mid = low != nil ? NSMinY(r) + 20 : NSMidY(r), w = MIN(220, floor(NSWidth(r) * .45));
        NSRect track = NSMakeRect(NSMaxX(r) - INSET - w, mid - 2.5, w, 5);
        CGFloat v = MIN(MAX(value, 0), 1), kx = NSMinX(track) + 11 + v * (w - 22);

        [self drawLabel:label sub:nil in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r), NSMinX(track) - 20 - INSET - NSMinX(r), low != nil ? 40 : NSHeight(r)) code:NO];
        fillRounded(track, 2.5, trough());
        fillRounded(NSMakeRect(NSMinX(track), NSMinY(track), kx - NSMinX(track), 5), 2.5, accent());
        CLDrawGlass(NSMakeRect(kx - 11, mid - 8, 22, 16), -1, CLGlassRegular, [NSColor colorWithCalibratedWhite:1 alpha:.97], glassNow(), nil);
        if (low != nil) {
            NSDictionary *a = attrs(@"Inter-Regular", 10.5, faint());

            [low drawAtPoint:NSMakePoint(NSMinX(track), mid + 13) withAttributes:a];
            [high drawAtPoint:NSMakePoint(NSMaxX(track) - [high sizeWithAttributes:a].width, mid + 13) withAttributes:a];
        }
        [self hit:NSMakeRect(NSMinX(track) - 8, mid - 14, w + 16, 28) block:^(NSPoint p, BOOL dragging) {
            change(MIN(MAX((p.x - NSMinX(track) - 11) / (w - 22), 0), 1), dragging);
        }];
    }];
}

- (void)popupPicked:(NSMenuItem *)item
{
    void (^pick)(void) = [item representedObject];

    pick();
}

- (NSMenuItem *)addTo:(NSMenu *)menu title:(NSString *)title on:(BOOL)on action:(void (^)(void))action
{
    NSMenuItem *item = [menu addItemWithTitle:title action:@selector(popupPicked:) keyEquivalent:@""];

    [item setTarget:self];
    [item setRepresentedObject:[[action copy] autorelease]];
    if (on)
        [item setState:NSOnState];
    return item;
}

// a pop-up button like macOS's, the menu opens over it with the chosen item under the pointer
- (NSDictionary *)menuRow:(NSString *)label sub:(NSString *)sub title:(NSString *)title menu:(NSMenu *(^)(void))menu
{
    CGFloat w = [self cardWidth], tw = MIN([title sizeWithAttributes:attrs(@"Inter-Regular", 13, ink())].width, w * .55);

    return [self row:rowHeight(sub, w - 2 * INSET - tw - 40, NO) draw:^(NSRect r) {
        NSDictionary *a = attrs(@"Inter-Regular", 13, ink());
        NSString *t = fitted(title, a, NSWidth(r) * .55);
        NSSize s = [t sizeWithAttributes:a];
        NSRect b = NSMakeRect(NSMaxX(r) - INSET - s.width - 20 - 10, NSMidY(r) - 13, s.width + 20 + 18, 26);

        [self drawLabel:label sub:sub in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r), NSMinX(b) - 12 - INSET - NSMinX(r), NSHeight(r)) code:NO];
        [t drawAtPoint:NSMakePoint(NSMinX(b) + 10, floor(NSMidY(b) - s.height / 2)) withAttributes:a];
        CLDrawSymbol(@"chevrons-up-down", NSMakeRect(NSMinX(b) + 10 + s.width + 5, NSMidY(b) - 7, 14, 14), soft(), CLSymbolLine, 2.6);
        [self hit:b block:^(NSPoint p, BOOL dragging) {
            NSMenu *m;
            NSMenuItem *chosen = nil;

            // opens on the press like a pop-up button, the menu then owns the drag and the release
            if (!dragging || [NSApp currentEvent] == nil || [[NSApp currentEvent] type] != NSLeftMouseDown)
                return;
            m = menu();
            for (NSMenuItem *item in [m itemArray])
                if ([item state] == NSOnState)
                    chosen = item;
            // b gilt rechts der Seitenleiste, die Ansicht beginnt links davon
            [m popUpMenuPositioningItem:chosen atLocation:NSMakePoint(SIDE_W + NSMinX(b) - 8, NSMidY(b)) inView:self];
            [_drag release];
            _drag = nil;
        }];
    }];
}

- (NSDictionary *)popupRow:(NSString *)label sub:(NSString *)sub items:(NSArray *)items selected:(NSUInteger)selected pick:(void (^)(NSUInteger))pick
{
    return [self menuRow:label sub:sub title:selected < [items count] ? items[selected] : @"" menu:^NSMenu *{
        NSMenu *menu = [[[NSMenu alloc] initWithTitle:label] autorelease];

        for (NSUInteger i = 0; i < [items count]; i++)
            [self addTo:menu title:items[i] on:i == selected action:^{ pick(i); }];
        return menu;
    }];
}

- (NSDictionary *)popupRow:(NSString *)label items:(NSArray *)items selected:(NSUInteger)selected pick:(void (^)(NSUInteger))pick
{
    return [self popupRow:label sub:nil items:items selected:selected pick:pick];
}

// a link or a button at the right of a row, laid out right to left
- (CGFloat)control:(NSString *)title button:(BOOL)button right:(CGFloat)right mid:(CGFloat)mid action:(void (^)(void))action
{
    NSDictionary *a = attrs(@"Inter-Medium", 12.5, accent());
    CGFloat w = button ? ceil(CLButtonWidth(title, 26)) : [title sizeWithAttributes:a].width;
    NSRect b = NSMakeRect(right - w, mid - 13, w, 26);

    if (button)
        CLDrawButton(b, title, CLGlassRegular, glassNow(), nil);
    else
        [title drawAtPoint:NSMakePoint(NSMinX(b), floor(mid - [title sizeWithAttributes:a].height / 2)) withAttributes:a];
    [self hit:NSInsetRect(b, -3, 0) block:^(NSPoint p, BOOL dragging) {
        if (!dragging)
            action();
    }];
    return NSMinX(b) - 12;
}

- (NSDictionary *)buttonRow:(NSString *)title note:(NSString *)note action:(void (^)(void))action
{
    return [self buttonRow:title note:note primary:NO action:action];
}

// primary rows carry the accent fill with white text, like a default button
- (NSDictionary *)buttonRow:(NSString *)title note:(NSString *)note primary:(BOOL)primary action:(void (^)(void))action
{
    NSDictionary *a = attrs(@"Inter-Regular", 13, ink());
    CGFloat bw = ceil(CLButtonWidth(title, 28));
    NSArray *lines = note != nil ? wrapped(note, a, [self cardWidth] - 2 * INSET - bw - 16) : @[];

    return [self row:MAX(48, 18 * [lines count] + 22) draw:^(NSRect r) {
        NSRect b = NSMakeRect(NSMaxX(r) - INSET - bw, floor(NSMidY(r) - 14), bw, 28);
        CGFloat y = floor(NSMidY(r) - 9 * [lines count]) + 1;

        for (NSString *line in lines) {
            [line drawAtPoint:NSMakePoint(NSMinX(r) + INSET, y) withAttributes:a];
            y += 18;
        }
        CLDrawButton(b, title, primary ? CLGlassProminent : CLGlassRegular, glassNow(), nil);
        [self hit:b block:^(NSPoint p, BOOL dragging) {
            if (!dragging)
                action();
        }];
    }];
}

- (NSDictionary *)itemRow:(NSString *)name sub:(NSString *)sub icon:(NSImage *)icon actions:(NSArray *)actions
{
    return [self row:sub != nil ? 50 : 44 draw:^(NSRect r) {
        CGFloat right = NSMaxX(r) - INSET, x = NSMinX(r) + INSET;

        if (icon != nil) {
            CLDrawIcon(icon, NSMakeRect(x - 2, NSMidY(r) - 15, 30, 30), 1);
            x += 38;
        }
        for (NSArray *act in [actions reverseObjectEnumerator])
            right = [self control:act[0] button:[act[1] boolValue] right:right mid:NSMidY(r) action:act[2]];
        [self drawLabel:name sub:sub in:NSMakeRect(x, NSMinY(r), right - x, NSHeight(r)) code:NO];
    }];
}

- (NSDictionary *)pageRow:(NSString *)page value:(NSString *)value
{
    NSArray *info = [self pageInfo:page];

    return [self row:44 draw:^(NSRect r) {
        NSDictionary *a = attrs(@"Inter-Regular", 13, soft());
        CGFloat x = NSMinX(r) + INSET, right = NSMaxX(r) - INSET - 14;
        NSString *v = value != nil ? fitted(value, a, NSWidth(r) * .45) : nil;

        CLDrawTile(NSMakeRect(x, NSMidY(r) - 13, 26, 26), CLTileColor(info[3]), info[2], glassNow());
        CLDrawSymbol(@"chevron-right", NSMakeRect(NSMaxX(r) - INSET - 13, NSMidY(r) - 7.5, 15, 15), faint(), CLSymbolLine, 2.4);
        if (v != nil) {
            NSSize s = [v sizeWithAttributes:a];

            right -= s.width + 6;
            [v drawAtPoint:NSMakePoint(right, floor(NSMidY(r) - s.height / 2)) withAttributes:a];
        }
        [self drawLabel:info[1] sub:nil in:NSMakeRect(x + 38, NSMinY(r), right - x - 50, NSHeight(r)) code:NO];
        [self hit:r block:^(NSPoint p, BOOL dragging) {
            if (!dragging)
                [self showPane:page];
        }];
    }];
}

- (CGFloat)card:(NSArray *)rows at:(CGFloat)y
{
    CGFloat x = PAD, w = [self cardWidth], h = 0, ry;
    NSRect box;

    for (NSDictionary *row in rows)
        h += [row[@"h"] doubleValue];
    box = NSMakeRect(x, y, w, h);
    fillRounded(box, CARD_R, surface());
    [hair() setStroke];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(box, .5, .5) xRadius:CARD_R - .5 yRadius:CARD_R - .5] stroke];
    ry = y;
    for (NSUInteger i = 0; i < [rows count]; i++) {
        CGFloat rh = [rows[i][@"h"] doubleValue];

        if (i > 0 && rh > 0) {
            [hair() setFill];
            NSRectFillUsingOperation(NSMakeRect(x + INSET, ry, w - 2 * INSET, 1), NSCompositeSourceOver);
        }
        ((DrawBlock)rows[i][@"draw"])(NSMakeRect(x, ry, w, rh));
        ry += rh;
    }
    return y + h + 16;
}

- (CGFloat)title:(NSString *)text at:(CGFloat)y
{
    [text drawAtPoint:NSMakePoint(PAD + 2, y + 4) withAttributes:attrs(@"Inter-SemiBold", 13, ink())];
    return y + 28;
}

- (CGFloat)lead:(NSString *)text at:(CGFloat)y
{
    NSDictionary *a = attrs(@"Inter-Regular", 12, faint());

    y -= 4;
    for (NSString *line in wrapped(text, a, [self cardWidth] - 4)) {
        [line drawAtPoint:NSMakePoint(PAD + 2, y) withAttributes:a];
        y += 16;
    }
    return y + 12;
}

- (CGFloat)noticeAt:(CGFloat)y
{
    NSString *message = _message;
    NSArray *lines;

    if ([message length] == 0)
        return y;
    lines = wrapped(message, attrs(@"Inter-Regular", 12.5, ink()), [self cardWidth] - 2 * INSET - 28);
    return [self card:@[ [self row:17 * [lines count] + 22 draw:^(NSRect r) {
        CGFloat ly = NSMinY(r) + 11;

        CLDrawSymbol(@"triangle-alert", NSMakeRect(NSMinX(r) + INSET, ly, 17, 17), fixed(0xe0, 0x8a, 0x1a), CLSymbolDuo, 2.2);
        for (NSString *line in lines) {
            [line drawAtPoint:NSMakePoint(NSMinX(r) + INSET + 28, ly) withAttributes:attrs(@"Inter-Regular", 12.5, ink())];
            ly += 17;
        }
    }] ] at:y];
}

- (void)setArgon:(NSString *)key to:(NSString *)value standard:(NSString *)standard
{
    [self setMessage:PDSetArgonValue(key, value, standard) ? nil : T(@"This could not be changed. Settings for all users can only be changed by an administrator.")];
    [self setNeedsDisplay:YES];
}

- (void)admin:(NSArray *)argv done:(void (^)(BOOL))done
{
    NSMutableString *said = [[NSMutableString alloc] init];
    NSString *pane = [_pane copy];

    [self setMessage:nil];
    [self retain];
    CKRunTool(asAdmin(argv), ^(NSString *line) { [said appendString:line]; }, ^(int status) {
        if (done != nil)
            done(status == 0);
        if (status != 0 && [_pane isEqualToString:pane]) {
            [self loadPane:pane];
            [self setMessage:[said length] > 0 && status > 1 ? said : T(@"This could not be changed. Settings for all users can only be changed by an administrator.")];
        }
        [self display];
        [said release];
        [pane release];
        [self release];
    });
}

@end
