// LookPanes.m - ClokeOS: die Seiten „Erscheinungsbild“, „Bedienungshilfen“, „Menüleiste“, „Schreibtisch & Dock“ und „Hintergrundbild“

#import "SettingsKit.h"
#import "PDWiFiUI.h"

static BOOL dockBool(NSString *key, BOOL preset)
{
    id v = PDPref(PDDockDomain, key);

    return v != nil ? [v boolValue] : preset;
}

static BOOL barBool(NSString *key, BOOL preset)
{
    id v = PDPref(PDMenuBarDomain, key);

    return v != nil ? [v boolValue] : preset;
}

static NSArray *ownPictures;            // Bilder aus den Ordnern Bilder und Schreibtisch

@implementation SettingsView (LookPanes)

#pragma mark Erscheinungsbild

// kleine Bilder mit Namen darunter, das gewählte hat einen Ring; paint zeichnet in den Kasten
- (NSDictionary *)tilesRow:(NSString *)label size:(NSSize)size names:(NSArray *)names selected:(NSUInteger)selected
                     paint:(void (^)(NSUInteger i, NSRect r))paint pick:(void (^)(NSUInteger i))pick
{
    return [self row:size.height + 44 draw:^(NSRect r) {
        CGFloat gap = 14, before = 0, x;

        // lange Namen (Russisch, Polnisch) rücken die Kästen auseinander, statt ineinander zu laufen
        for (NSString *name in names) {
            CGFloat w = [name sizeWithAttributes:attrs(@"Inter-SemiBold", 11, ink())].width;

            if (before > 0)
                gap = MAX(gap, ceil((before + w) / 2 + 10 - size.width));
            before = w;
        }
        x = NSMaxX(r) - INSET - [names count] * size.width - ([names count] - 1) * gap - MAX(0, ceil((before - size.width) / 2 - INSET + 6));

        [self drawLabel:label sub:nil in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r), x - NSMinX(r) - INSET - 12, NSHeight(r)) code:NO];
        for (NSUInteger i = 0; i < [names count]; i++) {
            NSRect p = NSMakeRect(x, NSMinY(r) + 13, size.width, size.height);
            BOOL on = i == selected;
            NSDictionary *a = attrs(on ? @"Inter-SemiBold" : @"Inter-Regular", 11, on ? ink() : soft());
            NSSize s = [names[i] sizeWithAttributes:a];

            if (on)
                fillRounded(NSInsetRect(p, -3, -3), 11, accent());
            paint(i, p);
            [names[i] drawAtPoint:NSMakePoint(NSMidX(p) - s.width / 2, NSMaxY(p) + 7) withAttributes:a];
            [self hit:NSMakeRect(NSMinX(p) - 4, NSMinY(p) - 4, size.width + 8, size.height + 28) block:^(NSPoint pt, BOOL dragging) {
                if (!dragging)
                    pick(i);
            }];
            x += size.width + gap;
        }
    }];
}

// ein kleiner Schreibtisch mit Fenster, hell oder dunkel; clip: nur die rechte Hälfte (für „Automatisch“)
static void miniature(NSRect r, BOOL dark)
{
    NSRect w = NSMakeRect(NSMinX(r) + 12, NSMinY(r) + 11, NSWidth(r) - 12, NSHeight(r) - 11);

    fillRounded(r, 8, dark ? fixed(0x35, 0x2b, 0x5c) : fixed(0xb9, 0xa8, 0xf3));
    fillRounded(NSMakeRect(NSMinX(r), NSMinY(r), NSWidth(r), 6), 3, dark ? fixed(0x4a, 0x3e, 0x7a) : fixed(0xd9, 0xcf, 0xfb));
    fillRounded(w, 7, dark ? fixed(0x24, 0x22, 0x2a) : [NSColor whiteColor]);
    fillRounded(NSMakeRect(NSMinX(w), NSMinY(w), 16, NSHeight(w)), 7, dark ? fixed(0x33, 0x30, 0x3b) : fixed(0xec, 0xe9, 0xf4));
    for (int i = 0; i < 3; i++)
        fillRounded(NSMakeRect(NSMinX(w) + 21, NSMinY(w) + 7 + i * 7, i == 0 ? 20 : 26, 3), 1.5, i == 0 ? accent() : dark ? fixed(0x55, 0x51, 0x60) : fixed(0xd9, 0xd6, 0xe2));
}

- (void)setLook:(NSUInteger)i
{
    PDSetGlobalPref(@"AppleInterfaceStyle", i == 1 ? @"Dark" : nil);
    PDSetGlobalPref(@"AppleInterfaceStyleSwitchesAutomatically", i == 2 ? @YES : nil);
    // running apps restyle on the same notification macOS sends
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"AppleInterfaceThemeChangedNotification" object:nil];
    [self setNeedsDisplay:YES];
}

- (NSDictionary *)accentRow
{
    return [self row:44 draw:^(NSRect r) {
        CGFloat x = NSMaxX(r) - INSET - 8 * 18 - 7 * 9;

        [self drawLabel:T(@"Accent colour") sub:nil in:NSMakeRect(NSMinX(r) + INSET, NSMinY(r), 200, NSHeight(r)) code:NO];
        for (int i = 0; i < 8; i++) {
            NSRect dot = NSMakeRect(x, NSMidY(r) - 9, 18, 18);
            NSColor *c = fixed(accents[i].r, accents[i].g, accents[i].b);
            int value = accents[i].value;

            [c setFill];
            [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
            if (value == accentValue()) {
                [[NSColor whiteColor] setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dot, 6, 6)] fill];
            }
            [self hit:NSInsetRect(dot, -4, -6) block:^(NSPoint p, BOOL dragging) {
                if (dragging)
                    return;
                PDSetGlobalPref(@"AppleAccentColor", value == 5 ? nil : @(value));
                CLLookPost();   // Dock, Leiste und offene Programme färben sich gleich um
                [self setNeedsDisplay:YES];
            }];
            x += 18 + 9;
        }
    }];
}

- (CGFloat)drawAppearanceAt:(CGFloat)y
{
    BOOL automatic = [PDGlobalPref(@"AppleInterfaceStyleSwitchesAutomatically") boolValue];
    NSUInteger look = PDGlobalPref(@"AppleInterfaceStyle") != nil ? 1 : automatic ? 2 : 0;
    NSArray *styles = @[ @"default", @"dark", @"auto", @"clear", @"tinted" ];
    NSUInteger style = [styles indexOfObject:[PDGlobalPref(@"ClokeIconStyle") description] ?: @"default"];
    id tint = PDGlobalPref(@"ClokeGlassTint");
    static double held = -1;            // der Regler, solange er gezogen wird
    double glass = held >= 0 ? held : tint != nil ? [tint doubleValue] / 100 : .4;

    y = [self card:@[
        [self tilesRow:T(@"Mode") size:NSMakeSize(70, 46) names:@[ T(@"Light"), T(@"Dark"), T(@"Auto") ] selected:look paint:^(NSUInteger i, NSRect r) {
            miniature(r, i == 1);
            if (i == 2) {
                [NSGraphicsContext saveGraphicsState];
                [NSBezierPath clipRect:NSMakeRect(NSMidX(r), NSMinY(r), NSWidth(r) / 2, NSHeight(r))];
                miniature(r, YES);
                [NSGraphicsContext restoreGraphicsState];
            }
        } pick:^(NSUInteger i) { [self setLook:i]; }],
        [self accentRow],
    ] at:y];

    y = [self title:T(@"Icons") at:y];
    y = [self card:@[
        [self tilesRow:T(@"Icon style") size:NSMakeSize(54, 54) names:@[ T(@"Default"), T(@"Dark"), T(@"Auto"), T(@"Clear"), T(@"Tinted") ]
              selected:style == NSNotFound ? 0 : style paint:^(NSUInteger i, NSRect r) {
            static const CLIconStyle kinds[] = { CLIconStandard, CLIconDark, CLIconStandard, CLIconClear, CLIconTinted };

            // klar und getönt sind durchscheinend, darum ein Stück Hintergrundbild darunter
            fillRounded(r, 9, i == 1 ? fixed(0x35, 0x2b, 0x5c) : fixed(0xa9, 0x95, 0xef));
            CLDrawIcon(CLSystemAppIconIn(@"files", kinds[i]), NSInsetRect(r, 6, 6), 1);
            if (i == 2) {
                [NSGraphicsContext saveGraphicsState];
                [NSBezierPath clipRect:NSMakeRect(NSMidX(r), NSMinY(r), NSWidth(r) / 2, NSHeight(r))];
                fillRounded(r, 9, fixed(0x35, 0x2b, 0x5c));
                CLDrawIcon(CLSystemAppIconIn(@"files", CLIconDark), NSInsetRect(r, 6, 6), 1);
                [NSGraphicsContext restoreGraphicsState];
            }
        } pick:^(NSUInteger i) {
            PDSetGlobalPref(@"ClokeIconStyle", i == 0 ? nil : styles[i]);
            CLLookPost();
            [self setNeedsDisplay:YES];
        }],
    ] at:y];

    y = [self title:T(@"Windows") at:y];
    return [self card:@[
        [self sliderRow:T(@"Liquid Glass") low:T(@"Clear") high:T(@"Tinted") value:glass change:^(CGFloat v, BOOL dragging) {
            held = v;
            if (!dragging) {
                held = -1;
                // die Mitte der Voreinstellung ist leicht wiederzufinden
                PDSetGlobalPref(@"ClokeGlassTint", fabs(v - .4) < .03 ? nil : @(round(v * 100)));
                CLPushWindowStyle();
                CLLookPost();
            }
            [self setNeedsDisplay:YES];
        }],
        [self switchRow:T(@"Rounded window corners") sub:nil on:PDWindowStyleEnabled(@"PDWindowRoundedCorners") toggle:^(BOOL on) {
            PDSetGlobalPref(@"PDWindowRoundedCorners", on ? nil : @NO);
            PDPushWindowStyle();
            [self setNeedsDisplay:YES];
        }],
        [self switchRow:T(@"Window shadows") sub:nil on:PDWindowStyleEnabled(@"PDWindowShadows") toggle:^(BOOL on) {
            PDSetGlobalPref(@"PDWindowShadows", on ? nil : @NO);
            PDPushWindowStyle();
            [self setNeedsDisplay:YES];
        }],
    ] at:y];
}

#pragma mark Bedienungshilfen

- (NSDictionary *)accessRow:(NSString *)label sub:(NSString *)sub key:(NSString *)key
{
    BOOL on = [PDPref(@"com.apple.universalaccess", key) boolValue];

    return [self switchRow:label sub:sub on:on toggle:^(BOOL now) {
        PDSetPref(@"com.apple.universalaccess", key, now ? @YES : nil);
        CLPushWindowStyle();
        CLLookPost();
        [self setNeedsDisplay:YES];
    }];
}

- (CGFloat)drawAccessibilityAt:(CGFloat)y
{
    static double held = -1;
    double size = held >= 0 ? held : ([PDArgonValue(@"POINTER_SIZE", @"1") doubleValue] - 1) / 1.5;

    y = [self noticeAt:y];
    y = [self title:T(@"Vision") at:y];
    y = [self card:@[
        [self accessRow:T(@"Reduce transparency") sub:T(@"Solid surfaces instead of glass in the menu bar, the Dock and windows.") key:@"reduceTransparency"],
        [self accessRow:T(@"Reduce motion") sub:T(@"Icons in the Dock don't bounce, and the Dock appears without sliding.") key:@"reduceMotion"],
    ] at:y];
    y = [self title:T(@"Pointer") at:y];
    y = [self card:@[
        [self sliderRow:T(@"Pointer size") low:T(@"Normal") high:T(@"Large") value:size change:^(CGFloat v, BOOL dragging) {
            held = v;
            if (!dragging) {
                held = -1;
                [self setArgon:@"POINTER_SIZE" to:v < .04 ? @"1" : [NSString stringWithFormat:@"%.2f", 1 + v * 1.5] standard:@"1"];
            }
            [self setNeedsDisplay:YES];
        }],
    ] at:y];
    return [self card:@[ [self pageRow:@"keyboard" value:nil], [self pageRow:@"mouse" value:nil], [self pageRow:@"appearance" value:nil] ] at:y];
}

#pragma mark Menüleiste

- (void)setBar:(NSString *)key to:(id)value
{
    PDSetPref(PDMenuBarDomain, key, value);
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"org.clokeos.MenuBarChanged" object:nil userInfo:nil deliverImmediately:YES];
    [self setNeedsDisplay:YES];
}

- (NSDictionary *)barRow:(NSString *)label sub:(NSString *)sub key:(NSString *)key preset:(BOOL)preset
{
    return [self switchRow:label sub:sub on:barBool(key, preset) toggle:^(BOOL on) { [self setBar:key to:@(on)]; }];
}

// Uhr der Menüleiste, auch auf der Seite „Datum & Uhrzeit“
- (NSArray *)clockRows
{
    // until the switch is used the clock follows the locale, so it shows the locale's hour cycle
    NSString *localeTime = [NSDateFormatter dateFormatFromTemplate:@"jmm" options:0 locale:nil];
    BOOL h24 = barBool(@"Clock24", [localeTime rangeOfString:@"H"].location != NSNotFound), iso = barBool(@"ISO8601", NO);

    return @[
        [self switchRow:T(@"24-hour clock") sub:nil code:NO dot:nil on:h24 || iso enabled:!iso toggle:^(BOOL on) { [self setBar:@"Clock24" to:@(on)]; }],
        [self barRow:T(@"Show the date") sub:nil key:@"ShowDate" preset:YES],
        [self barRow:T(@"ISO 8601") sub:T(@"Dates as 2026-10-10, times as 14:05") key:@"ISO8601" preset:NO],
    ];
}

- (CGFloat)drawMenuBarAt:(CGFloat)y
{
    NSMutableArray *rows = [NSMutableArray array];

    y = [self title:T(@"Clock") at:y];
    y = [self card:[self clockRows] at:y];
    y = [self title:T(@"Menu Bar Controls") at:y];
    if ([PDWiFi shared].hardware)
        [rows addObject:[self barRow:@"Wi-Fi" sub:nil key:@"ShowWiFi" preset:YES]];
    [rows addObject:[self barRow:T(@"Sound") sub:nil key:@"ShowSound" preset:YES]];
    if (PDBattery() != nil) {
        [rows addObject:[self barRow:T(@"Battery") sub:nil key:@"ShowBattery" preset:YES]];
        if (barBool(@"ShowBattery", YES))
            [rows addObject:[self barRow:T(@"Battery percentage") sub:nil key:@"BatteryPercentage" preset:NO]];
    }
    y = [self card:rows at:y];
    return [self lead:T(@"Search and Control Center always stay in the menu bar.") at:y];
}

#pragma mark Schreibtisch und Dock

- (CGFloat)drawDockAt:(CGFloat)y
{
    id tile = PDPref(PDDockDomain, @"TileSize");
    double size = tile != nil ? MIN(MAX([tile doubleValue], 32), 72) : 50;
    BOOL nt = [[PDGlobalPref(@"ClokeInterfaceMode") description] isEqualToString:@"NT"];

    y = [self title:T(@"Dock") at:y];
    y = [self card:@[
        [self sliderRow:T(@"Size") low:T(@"Small") high:T(@"Large") value:(size - 32) / 40 change:^(CGFloat v, BOOL dragging) {
            double s = round(32 + v * 40);

            PDSetPref(PDDockDomain, @"TileSize", s == 50 ? nil : @(s));
            [self setNeedsDisplay:YES];
        }],
        [self switchRow:T(@"Magnification") sub:T(@"The icon under the pointer grows.") on:dockBool(@"Magnify", NO) toggle:^(BOOL on) {
            PDSetPref(PDDockDomain, @"Magnify", on ? @YES : nil);
            [self setNeedsDisplay:YES];
        }],
        [self switchRow:T(@"Automatically hide and show the Dock") sub:nil on:dockBool(@"AutoHide", NO) toggle:^(BOOL on) {
            PDSetPref(PDDockDomain, @"AutoHide", on ? @YES : nil);
            [self setNeedsDisplay:YES];
        }],
        [self switchRow:T(@"Show indicators for open applications") sub:nil on:dockBool(@"ShowIndicators", YES) toggle:^(BOOL on) {
            PDSetPref(PDDockDomain, @"ShowIndicators", on ? nil : @NO);
            [self setNeedsDisplay:YES];
        }],
    ] at:y];
    y = [self title:T(@"Desktop") at:y];
    return [self card:@[
        [self switchRow:T(@"Taskbar like on Windows") sub:T(@"A taskbar with a Start button replaces the Dock, and windows get their buttons on the right.") on:nt toggle:^(BOOL on) {
            // wie im Kontrollzentrum: Dock, Leiste und Compositor lesen die Vorgabe selbst
            PDSetGlobalPref(@"ClokeInterfaceMode", on ? @"NT" : nil);
            [self setNeedsDisplay:YES];
        }],
        [self pageRow:@"wallpaper" value:nil],
    ] at:y];
}

#pragma mark Hintergrundbild

- (void)loadWallpapers
{
    NSArray *kinds = @[ @"png", @"jpg", @"jpeg", @"tif", @"tiff", @"heic", @"webp" ];
    NSMutableArray *found = [NSMutableArray array];

    for (NSString *d in @[ @"Pictures", @"Desktop" ]) {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:d];

        for (NSString *f in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)])
            if (![f hasPrefix:@"."] && [kinds containsObject:[[f pathExtension] lowercaseString]] && [found count] < 12)
                [found addObject:[dir stringByAppendingPathComponent:f]];
    }
    [ownPictures release];
    ownPictures = [found copy];
}

// Verkleinerung eines eigenen Bildes, im Hintergrund gerechnet; bis dahin nil
- (NSImage *)smallPicture:(NSString *)path
{
    static NSMutableDictionary *small;
    id img = small[path];

    if (img != nil)
        return [img isKindOfClass:[NSImage class]] ? img : nil;
    if (small == nil)
        small = [[NSMutableDictionary alloc] init];
    small[path] = [NSNull null];
    [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSImage *copy = newSmallCopy(path, 480);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (copy != nil)
                small[path] = copy;
            [copy release];
            [self display];
            [self release];
        });
        [pool release];
    });
    return nil;
}

- (NSImage *)wallpaper:(NSString *)name
{
    return [name isAbsolutePath] ? [self smallPicture:name] : image([NSString stringWithFormat:@"/System/Library/Desktop Pictures/.thumbnails/%@.jpg", name]);
}

static CGFloat pictureGrid(CGFloat width, NSUInteger n, CGFloat *w, CGFloat *h)
{
    NSUInteger cols = MAX(3, (NSUInteger)floor((width - 2 * INSET + 12) / 148));

    *w = floor((width - 2 * INSET - (cols - 1) * 12) / cols);
    *h = floor(*w * .625);
    return ((n + cols - 1) / cols) * (*h + 12) + 2 * INSET - 12;
}

- (NSDictionary *)picturesRow:(NSArray *)names chosen:(NSString *)chosen
{
    CGFloat w, h, total = pictureGrid([self cardWidth], [names count], &w, &h);

    return [self row:total draw:^(NSRect r) {
        CGFloat x = NSMinX(r) + INSET, y = NSMinY(r) + INSET;

        for (NSString *name in names) {
            NSRect t = NSMakeRect(x, y, w, h);
            NSImage *img = [self wallpaper:name];
            BOOL on = [chosen isEqualToString:name];

            if (on)
                fillRounded(NSInsetRect(t, -4, -4), 12, accent());
            drawPicture(img, t, 8, trough());
            [self hit:t block:^(NSPoint p, BOOL dragging) {
                if (dragging)
                    return;
                PDSetPref(PDDockDomain, @"DesktopPicture", [name isEqualToString:@"ClokeOS"] ? nil : name);
                [self setNeedsDisplay:YES];
            }];
            if ((x += w + 12) + w > NSMaxX(r) - INSET + 1)
                x = NSMinX(r) + INSET, y += h + 12;
        }
    }];
}

- (CGFloat)drawWallpaperAt:(CGFloat)y
{
    NSString *chosen = PDPref(PDDockDomain, @"DesktopPicture") ?: @"ClokeOS";
    NSMutableArray *art = [NSMutableArray array];
    NSString *name = [chosen isEqualToString:@"ClokeOS"] ? T(@"ClokeOS, follows light and dark") : [chosen isEqualToString:@"ClokeOS Dark"] ? T(@"ClokeOS, always dark")
                   : [chosen isAbsolutePath] ? [chosen lastPathComponent] : chosen;

    y = [self card:@[ [self row:148 draw:^(NSRect r) {
        NSRect screen = NSMakeRect(NSMinX(r) + INSET, NSMinY(r) + INSET, 192, 120);

        drawPicture([self wallpaper:chosen], screen, 10, trough());
        [self drawLabel:name sub:[chosen isAbsolutePath] ? [[chosen stringByDeletingLastPathComponent] stringByAbbreviatingWithTildeInPath]
                                                         : [chosen hasPrefix:@"ClokeOS Art"] ? T(@"Picture by Pixel Makes Art") : nil
                     in:NSMakeRect(NSMaxX(screen) + 18, NSMinY(r), NSMaxX(r) - INSET - NSMaxX(screen) - 18, NSHeight(r)) code:NO];
    }] ] at:y];
    y = [self title:@"ClokeOS" at:y];
    // „ClokeOS“ folgt hell und dunkel, danach die dunkle Fassung fest
    y = [self card:@[ [self picturesRow:@[ @"ClokeOS", @"ClokeOS Dark" ] chosen:chosen] ] at:y];
    for (int n = 1; n <= 13; n++)
        [art addObject:[NSString stringWithFormat:@"ClokeOS Art %02d", n]];
    y = [self title:T(@"Art") at:y];
    y = [self card:@[ [self picturesRow:art chosen:chosen] ] at:y];
    y = [self title:T(@"Your Pictures") at:y];
    if ([ownPictures count] == 0)
        return [self card:@[ [self textRow:T(@"Pictures in your Pictures and Desktop folders appear here.")] ] at:y];
    return [self card:@[ [self picturesRow:ownPictures chosen:chosen] ] at:y];
}

@end
