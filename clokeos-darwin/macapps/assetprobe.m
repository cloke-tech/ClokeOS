/* Asset-Katalog-Probe: ruft +[NSColor colorNamed:] und +[NSImage imageNamed:] so auf, wie ein
 * Programm es tut, mit dem Bundle eines anderen Programms als Hauptbundle (+[NSBundle mainBundle]
 * wird umgebogen). Unter ClokeOS gegen Darlings AppKit (DYLD_FRAMEWORK_PATH=/Library/ClokeOS/
 * MacFrameworks), auf dem Mac gegen Apples als Vergleich.
 *
 *   clang -target x86_64-apple-macos11.0 -fobjc-arc -framework Cocoa \
 *     -o ~/ClokeOS-work/out/macapps/root/Library/ClokeOS/Probe/assetprobe macapps/assetprobe.m
 *   (probe-image.sh legt dann /Library/ClokeOS/Probe/assetprobe.sh an)
 *   assetprobe "/Applications/StuffIt Expander.app" [Farbname|-] [Bildname …] [-AppleLanguages '(de)']
 *
 *   Für lokalisierte Fassungen muss assetprobe in Contents/MacOS des Bundles liegen: Die Sprache
 *   kommt aus den .lproj-Ordnern des echten Hauptprogramms (CFBundle), nicht aus dem umgebogenen.
 *
 *   auf dem Mac: clang -fobjc-arc -framework Cocoa -o assetprobe macapps/assetprobe.m
 *
 * Gibt die Farbe (sRGB), Größe und Fassungen jedes Bilds aus, je Fassung eine FNV-1a-Prüfsumme
 * der Pixel, und zeichnet das erste Bild wie StuffIts IconView auf die Farbe (grob als Text).
 * Die Prüfsumme gilt für RGBA mit vormultipliertem Alpha, Zeilen ohne Füllung, oben zuerst; so
 * liegen Darlings Bitmap-Fassungen im Speicher. Apples Fassungen (NSCoreUIImageRep, CGImage aus
 * CoreUI, BGRA oder Grau + Alpha) werden dafür umgeordnet, die Werte selbst bleiben unverändert.
 * Auf dem Mac gilt Aqua, auch wenn er dunkel eingestellt ist. Benutzt Klassen, die Darling
 * vielleicht nicht hat, nur über NSClassFromString, damit dyld beim Start nichts vermisst. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <stdio.h>

static NSBundle *target;

static NSBundle *fake_main(id self, SEL _cmd) {
    (void)self, (void)_cmd;
    return target;
}

static uint32_t fnv1a(const unsigned char *p, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++)
        h = (h ^ p[i]) * 16777619u;
    return h;
}

/* Pixel eines CGImage als RGBA (vormultipliert, w * 4 Bytes je Zeile). NULL bei anderen Formaten.
 * Ohne Alpha (RGBX, CoreUI bei deckenden Bildern) gilt Alpha 255. */
static uint8_t *rgba_of(CGImageRef cg) {
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg), bpr = CGImageGetBytesPerRow(cg);
    size_t bpp = CGImageGetBitsPerPixel(cg);
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(cg);
    CGBitmapInfo order = CGImageGetBitmapInfo(cg) & kCGBitmapByteOrderMask;
    int little = order == kCGBitmapByteOrder32Little || order == kCGBitmapByteOrder16Little;
    int skip = alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast;
    int first = alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst;
    int last = alpha == kCGImageAlphaPremultipliedLast || alpha == kCGImageAlphaNoneSkipLast;
    if (CGImageGetBitsPerComponent(cg) != 8 || !(first || last) || (bpp != 32 && bpp != 16) ||
        (bpp == 16 && (first || little)) || bpr < w * bpp / 8)
        return NULL;
    /* Lage von R, G, B, A in den 4 Bytes eines Pixels */
    int pos[4] = {0, 1, 2, 3};
    if (first && little)
        pos[0] = 2, pos[1] = 1, pos[2] = 0, pos[3] = 3;   /* BGRA */
    else if (first)
        pos[0] = 1, pos[1] = 2, pos[2] = 3, pos[3] = 0;   /* ARGB */
    else if (little)
        pos[0] = 3, pos[1] = 2, pos[2] = 1, pos[3] = 0;   /* ABGR */
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(cg));
    if (data == NULL)
        return NULL;
    const uint8_t *src = CFDataGetBytePtr(data);
    uint8_t *out = CFDataGetLength(data) >= (CFIndex)(bpr * (h - 1) + w * bpp / 8) ? malloc(w * h * 4) : NULL;
    for (size_t y = 0; out && y < h; y++)
        for (size_t x = 0; x < w; x++) {
            const uint8_t *s = src + y * bpr + x * bpp / 8;
            uint8_t *o = out + (y * w + x) * 4;
            if (bpp == 16)   /* Grau + Alpha */
                o[0] = o[1] = o[2] = s[0], o[3] = s[1];
            else
                o[0] = s[pos[0]], o[1] = s[pos[1]], o[2] = s[pos[2]], o[3] = skip ? 255 : s[pos[3]];
        }
    CFRelease(data);
    return out;
}

static void print_rep(NSImageRep *rep) {
    printf("assetprobe:   %s %.0fx%.0f Punkte, %ldx%ld Pixel", class_getName([rep class]), rep.size.width,
           rep.size.height, (long)rep.pixelsWide, (long)rep.pixelsHigh);
    CGImageRef cg = NULL;
    if ([rep isKindOfClass: [NSBitmapImageRep class]])
        cg = [(NSBitmapImageRep *)rep CGImage];
    else if ([rep respondsToSelector: @selector(CGImageForProposedRect:context:hints:)]) {
        NSRect r = NSMakeRect(0, 0, rep.size.width, rep.size.height);
        cg = [rep CGImageForProposedRect: &r context: nil hints: nil];
    }
    uint8_t *px = cg ? rgba_of(cg) : NULL;
    if (px) {
        size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
        printf(", FNV %08x", fnv1a(px, w * h * 4));
        if (w != (size_t)rep.pixelsWide || h != (size_t)rep.pixelsHigh)
            printf(" (CGImage %zux%zu)", w, h);
        free(px);
    } else if (cg)
        printf(", Format? (%zu Bit, Info %#x)", CGImageGetBitsPerPixel(cg), (unsigned)CGImageGetBitmapInfo(cg));
    printf("\n");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "Aufruf: assetprobe <Programm.app> [Farbname|-] [Bildname …]\n");
            return 2;
        }
        target = [NSBundle bundleWithPath: @(argv[1])];
        if (target == nil) {
            fprintf(stderr, "kein Bundle: %s\n", argv[1]);
            return 1;
        }
        method_setImplementation(class_getClassMethod([NSBundle class], @selector(mainBundle)), (IMP)fake_main);
        Class appearance = NSClassFromString(@"NSAppearance");
        if ([appearance respondsToSelector: @selector(setCurrentAppearance:)])   /* nur Apple */
            [appearance performSelector: @selector(setCurrentAppearance:)
                             withObject: [appearance performSelector: @selector(appearanceNamed:)
                                                          withObject: @"NSAppearanceNameAqua"]];
        NSString *cname = argc > 2 ? @(argv[2]) : @"expanderIconColor";
        NSMutableArray *inames = [NSMutableArray array];
        for (int i = 3; i < argc; i++) {
            if ((strncmp(argv[i], "-Apple", 6) == 0 || strncmp(argv[i], "-NS", 3) == 0) && i + 1 < argc) {
                i++;   /* Einstellung als Argument (-AppleLanguages '(de)'), liest CFBundle selbst */
                continue;
            }
            [inames addObject: @(argv[i])];
        }
        /* Lokalisierte Fassungen richten sich nach der Sprache des Hauptprogramms (akcompat.m,
         * „Sprache“); dafür muss assetprobe selbst in diesem Bundle liegen (Contents/MacOS). */
        printf("assetprobe: Hauptbundle %s, preferredLocalizations %s\n",
               [[[[NSBundle mainBundle] bundlePath] lastPathComponent] UTF8String],
               [[[[NSBundle mainBundle] preferredLocalizations] componentsJoinedByString: @","] UTF8String]);
        if (inames.count == 0)
            [inames addObject: @"expander_drop_icon"];

        NSColor *c = nil;
        if (![cname isEqual: @"-"]) {
            c = [NSColor colorNamed: cname];
            Class space = NSClassFromString(@"NSColorSpace");
            if (c && space && [space respondsToSelector: @selector(sRGBColorSpace)])
                c = [c colorUsingColorSpace: [space performSelector: @selector(sRGBColorSpace)]] ?: c;
            CGFloat r = -1, g = -1, b = -1, a = -1;
            if (c)
                [c getRed: &r green: &g blue: &b alpha: &a];
            printf("assetprobe: Farbe %s: %s %.3f %.3f %.3f %.3f\n", cname.UTF8String, c ? "da" : "nil", r, g, b, a);
        }

        NSImage *img = nil;
        int missing = 0;
        for (NSString *iname in inames) {
            NSImage *i = [NSImage imageNamed: iname];
            printf("assetprobe: Bild %s: %s %.0fx%.0f, %lu Fassungen\n", iname.UTF8String, i ? "da" : "nil",
                   i.size.width, i.size.height, (unsigned long)i.representations.count);
            for (NSImageRep *rep in i.representations)
                print_rep(rep);
            missing += i == nil;
            img = img ?: i;
        }
        /* Wie StuffIts IconView: Fläche in der Farbe füllen, Bild mit drawInRect:…fraction: darüber.
         * Ausgabe: Eck- und Mittelpixel (RGBA) und grob als Text, # wo ein Pixel vom Eckpixel
         * abweicht (je 3x3 Pixel). */
        if (img && c) {
            NSBitmapImageRep *bm = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: 90 pixelsHigh: 90
                bitsPerSample: 8 samplesPerPixel: 4 hasAlpha: YES isPlanar: NO colorSpaceName: NSDeviceRGBColorSpace
                bytesPerRow: 90 * 4 bitsPerPixel: 32];
            NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep: bm];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext: g];
            [[NSColor colorWithCalibratedRed: 0 green: 0 blue: 0.3 alpha: 1] setFill];   /* "Schreibtisch" */
            NSRectFill(NSMakeRect(0, 0, 90, 90));
            [c setFill];
            NSRectFillUsingOperation(NSMakeRect(0, 0, 90, 90), NSCompositingOperationSourceOver);
            [img drawInRect: NSMakeRect(0, 0, 90, 90) fromRect: NSZeroRect operation: NSCompositingOperationSourceOver
                   fraction: 1];
            [NSGraphicsContext restoreGraphicsState];
            const unsigned char *p = bm.bitmapData, *k = p, *m = p + (45 * 90 + 45) * 4;
            printf("assetprobe: Ecke %02x%02x%02x%02x, Mitte %02x%02x%02x%02x\n", k[0], k[1], k[2], k[3], m[0], m[1], m[2],
                   m[3]);
            for (int y = 0; y < 90; y += 3) {
                char line[31];
                for (int x = 0; x < 90; x += 3) {
                    const unsigned char *q = p + (y * 90 + x) * 4;
                    int d = abs(q[0] - k[0]) + abs(q[1] - k[1]) + abs(q[2] - k[2]);
                    line[x / 3] = d > 48 ? '#' : d > 16 ? '+' : '.';
                }
                line[30] = 0;
                printf("assetprobe: |%s|\n", line);
            }
        }
        printf("assetprobe: Ende\n");
        return (c || [cname isEqual: @"-"]) && missing == 0 ? 0 : 1;
    }
}
