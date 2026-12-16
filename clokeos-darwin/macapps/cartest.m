/* Host-Test für den Assets.car-Leser (appkit/carreader.c, appkit/lzfsedec.c): vergleicht auf dem
 * Mac jede benannte Farbe und jedes benannte Bild eines Programms mit Apples eigenem AppKit
 * (+[NSColor colorNamed:bundle:], -[NSBundle imageForResource:]), Erscheinungsbild Aqua.
 *
 *   clang -fobjc-arc -O1 -Imacapps/appkit macapps/cartest.m macapps/appkit/carreader.c \
 *     macapps/appkit/lzfsedec.c -framework AppKit -lz -o cartest
 *   ./cartest "/Applications/StuffIt Expander.app" [Ausgabeordner für PNGs] [Name …]
 *
 * Pro Bild: Abweichung je Kanal (max, mittel) gegen Apples Zeichnung in gleicher Pixelgröße.
 * Mit Ausgabeordner schreibt es beide Fassungen als PNG (<Name>@<Skalierung>x-cloke/-apple). */
#import <AppKit/AppKit.h>
#include "carreader.h"

static void collect(const char *name, void *ctx) {
    [(__bridge NSMutableArray *)ctx addObject: @(name)];
}

static NSBitmapImageRep *srgb_rep(int w, int h, const uint8_t *rgba) {
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: w pixelsHigh: h
        bitsPerSample: 8 samplesPerPixel: 4 hasAlpha: YES isPlanar: NO colorSpaceName: NSCalibratedRGBColorSpace
        bytesPerRow: w * 4 bitsPerPixel: 32];
    r = [r bitmapImageRepByRetaggingWithColorSpace: [NSColorSpace sRGBColorSpace]];
    if (rgba)
        memcpy(r.bitmapData, rgba, (size_t)w * h * 4);
    return r;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "Aufruf: cartest <Programm.app> [Ausgabeordner] [Name …]\n");
            return 2;
        }
        NSBundle *b = [NSBundle bundleWithPath: @(argv[1])];
        NSString *outdir = argc > 2 && argv[2][0] ? @(argv[2]) : nil;
        NSString *car = [b pathForResource: @"Assets" ofType: @"car"];
        cloke_car *c = car ? cloke_car_open(car.fileSystemRepresentation) : NULL;
        if (c == NULL) {
            fprintf(stderr, "kein lesbarer Katalog in %s\n", argv[1]);
            return 1;
        }
        /* Aqua, auch wenn der Mac dunkel eingestellt ist (dynamische Farben richten sich danach) */
        [NSApplication sharedApplication].appearance = [NSAppearance appearanceNamed: NSAppearanceNameAqua];
        int aqua = cloke_car_appearance(c, "NSAppearanceNameAqua");
        NSMutableArray *names = [NSMutableArray array];
        if (argc > 3)
            for (int i = 3; i < argc; i++)
                [names addObject: @(argv[i])];
        else
            cloke_car_each_name(c, collect, (__bridge void *)names);
        printf("%s: %lu Namen, Aqua-ID %d\n", car.fileSystemRepresentation, (unsigned long)names.count, aqua);
        int bad = 0, colors = 0, images = 0;
        for (NSString *name in names) {
            cloke_car_color col;
            if (cloke_car_find_color(c, name.UTF8String, aqua, &col) == 0) {
                colors++;
                NSColor *ac = [[NSColor colorNamed: name bundle: b] colorUsingColorSpace: [NSColorSpace sRGBColorSpace]];
                NSColor *mine = col.space == CLOKE_CAR_P3
                    ? [[NSColor colorWithDisplayP3Red: col.comp[0] green: col.comp[1] blue: col.comp[2] alpha: col.comp[3]]
                          colorUsingColorSpace: [NSColorSpace sRGBColorSpace]]
                    : [NSColor colorWithSRGBRed: col.comp[0] green: col.comp[1] blue: col.comp[2] alpha: col.comp[3]];
                double d = ac ? fmax(fmax(fabs(ac.redComponent - mine.redComponent), fabs(ac.greenComponent - mine.greenComponent)),
                                     fmax(fabs(ac.blueComponent - mine.blueComponent), fabs(ac.alphaComponent - mine.alphaComponent)))
                              : 1;
                printf("Farbe %-28s ClokeOS %.3f %.3f %.3f %.3f (Raum %d)  Apple %.3f %.3f %.3f %.3f  %s\n", name.UTF8String,
                       mine.redComponent, mine.greenComponent, mine.blueComponent, mine.alphaComponent, col.space,
                       ac.redComponent, ac.greenComponent, ac.blueComponent, ac.alphaComponent, d < 0.002 ? "ok" : "ABWEICHUNG");
                bad += d >= 0.002;
                continue;
            }
            cloke_car_image img[16];
            int n = cloke_car_find_images(c, name.UTF8String, aqua, img, 16);
            NSImage *ai = [b imageForResource: name];
            if (n == 0) {
                printf("Name  %-28s ClokeOS: nichts lesbar; Apple: %s\n", name.UTF8String,
                       ai ? [NSString stringWithFormat: @"Bild %gx%g", ai.size.width, ai.size.height].UTF8String : "nichts");
                bad += ai != nil;
                continue;
            }
            for (int i = 0; i < n; i++) {
                images++;
                int w = img[i].width, h = img[i].height, s = img[i].scale;
                NSBitmapImageRep *mine;
                if (img[i].encoded)
                    mine = [NSBitmapImageRep imageRepWithData: [NSData dataWithBytes: img[i].encoded length: img[i].encoded_len]];
                else
                    mine = srgb_rep(w, h, img[i].rgba);
                NSBitmapImageRep *ref = srgb_rep(w, h, NULL);
                ref.size = NSMakeSize((double)w / s, (double)h / s);
                NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep: ref];
                [NSGraphicsContext saveGraphicsState];
                [NSGraphicsContext setCurrentContext: g];
                g.imageInterpolation = NSImageInterpolationNone;
                [ai drawInRect: NSMakeRect(0, 0, (double)w / s, (double)h / s) fromRect: NSZeroRect
                     operation: NSCompositingOperationCopy fraction: 1];
                [NSGraphicsContext restoreGraphicsState];
                int maxd = 0;
                double sum = 0;
                if (!img[i].encoded)
                    for (size_t k = 0; k < (size_t)w * h * 4; k++) {
                        int d = abs((int)img[i].rgba[k] - (int)ref.bitmapData[k]);
                        maxd = d > maxd ? d : maxd;
                        sum += d;
                    }
                printf("Bild  %-28s %4dx%-4d @%dx  %s  Abweichung max %3d mittel %.3f  %s\n", name.UTF8String, w, h, s,
                       img[i].encoded ? "Datei" : "Pixel", maxd, sum / ((double)w * h * 4),
                       ai == nil ? "Apple: nichts" : maxd <= 2 ? "ok" : "ABWEICHUNG");
                bad += ai == nil || maxd > 2;
                if (outdir) {
                    NSString *base = [outdir stringByAppendingPathComponent: [NSString stringWithFormat: @"%@@%dx", name, s]];
                    [[mine representationUsingType: NSBitmapImageFileTypePNG properties: @{}]
                        writeToFile: [base stringByAppendingString: @"-cloke.png"] atomically: YES];
                    [[ref representationUsingType: NSBitmapImageFileTypePNG properties: @{}]
                        writeToFile: [base stringByAppendingString: @"-apple.png"] atomically: YES];
                }
            }
            cloke_car_free_images(img, n);
        }
        cloke_car_close(c);
        printf("%d Farben, %d Bildfassungen, %d Abweichungen\n", colors, images, bad);
        return bad != 0;
    }
}
