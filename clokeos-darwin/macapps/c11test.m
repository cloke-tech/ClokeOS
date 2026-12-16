/* Host-Test für Kompression 11 (Deepmap2) im Assets.car-Leser: dekodiert jede MLEC-Rendition mit
 * Kompression 11 einmal mit appkit/carreader.c und einmal mit Apples CoreUI (private Klassen über
 * die Laufzeit: -[CUIThemeRendition initWithCSIData:forKey:version:], -unslicedImage) und vergleicht
 * Byte für Byte. Anders als cartest.m auch Atlanten und Fassungen, die AppKit nicht auswählt.
 *
 * Renditionen mit 16-Bit-Kanälen ('RGBW', 'GA16', jede Kompression) prüft es doppelt: die
 * Halbfloat-Pixel aus decode_raw Bit für Bit gegen CoreUIs Bild (erweitertes sRGB bzw. Grau) und
 * das 8-Bit-Ergebnis aus decode_pixels gegen CoreGraphics, das CoreUIs Bild in einen 8-Bit-sRGB-
 * Kontext zeichnet (wie AppKit in cartest.m).
 *
 *   clang -fobjc-arc -O1 -Imacapps/appkit macapps/c11test.m macapps/appkit/lzfsedec.c \
 *     -framework Foundation -framework CoreGraphics -lz -o c11test
 *   ./c11test /Applications/IINA.app/Contents/Resources/Assets.car …
 *
 * Ausgabe je Katalog: Anzahl, pixelgleich, Abweichung, nicht gelesen; danach die Modi. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdio.h>
#include "carreader.c"

typedef struct {
    uint16_t id, val;
} keytoken;   /* CoreUIs _renditionkeytoken */

static int total, same, differ, unread, modes[8], kcbc, large;
static int wtotal, wsame, wdiffer, wunread, wrawdiff, whist[256];
static long wpx, wpxdiff;

/* CoreUIs Bild so zeichnen, wie AppKit es in eine 8-Bit-sRGB-Bitmap zeichnet (cartest.m) */
static uint8_t *draw_srgb8(CGImageRef img, int w, int h) {
    uint8_t *px = calloc((size_t)w * h, 4);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, (size_t)w * 4, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetBlendMode(ctx, kCGBlendModeCopy);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(srgb);
    return px;
}

/* 16 Bit: Halbfloat gegen CoreUI, 8 Bit gegen CoreGraphics */
static void check_wide(const csi *c, CGImageRef img, const char *name) {
    wtotal++;
    int bpp;
    size_t bpr;
    uint8_t *raw = decode_raw(c, &bpp, &bpr), *mine = decode_pixels(c);
    if (raw == NULL || mine == NULL || img == NULL) {
        wunread++;
        printf("  16 Bit %s %-40.40s %dx%d '%.4s' Kompression %u\n", img ? "nicht gelesen" : "CoreUI liefert nichts", name,
               c->width, c->height, (const char *)&c->format, le32(c->data + 8));
        free(raw);
        free(mine);
        return;
    }
    CFDataRef px = CGDataProviderCopyData(CGImageGetDataProvider(img));
    const uint8_t *a = CFDataGetBytePtr(px);
    size_t abpr = CGImageGetBytesPerRow(img);
    int skip = CGImageGetAlphaInfo(img) == kCGImageAlphaNoneSkipLast, rawd = 0;
    if (CGImageGetWidth(img) != (size_t)c->width || CGImageGetHeight(img) != (size_t)c->height ||
        CGImageGetBitsPerPixel(img) != (size_t)bpp * 8 || CGImageGetBitsPerComponent(img) != 16)
        rawd = -1;
    else
        for (int y = 0; y < c->height; y++)
            for (int x = 0; x < c->width * bpp / 2; x++) {
                if (skip && x % (bpp / 2) == bpp / 2 - 1)
                    continue;
                rawd += le16(raw + y * bpr + 2 * x) != le16(a + y * abpr + 2 * x);
            }
    CFRelease(px);
    uint8_t *ref = draw_srgb8(img, c->width, c->height);
    int maxd = 0, n = 0;
    for (size_t i = 0; i < (size_t)c->width * c->height * 4; i++) {
        /* Opak (NoneSkipLast): CoreGraphics zeichnet Alpha 255. Opake Atlanten (ZZZZPackedAsset-x.1.x)
         * haben zwischen den Bildern Füllpixel mit Alpha 0; kein Verweis zeigt darauf. */
        if (skip && i % 4 == 3)
            continue;
        int d = abs(mine[i] - ref[i]);
        whist[d]++;
        n += d != 0;
        maxd = d > maxd ? d : maxd;
    }
    wpx += (long)c->width * c->height;
    wpxdiff += n;
    if (rawd)
        wrawdiff++;
    if (rawd == 0 && maxd == 0)
        wsame++;
    else {
        wdiffer++;
        printf("  16 Bit ABWEICHUNG %-40.40s %dx%d '%.4s' Kompression %u: Halbfloat %d verschieden, 8 Bit max %d (%d Werte)\n",
               name, c->width, c->height, (const char *)&c->format, le32(c->data + 8), rawd, maxd, n);
    }
    free(ref);
    free(raw);
    free(mine);
}

static int check(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    const cloke_car *car = ctx;
    csi c;
    if (parse_csi(v, vlen, &c) || c.datalen < 48 || memcmp(c.data, "MLEC", 4) != 0)
        return 0;
    int wide = c.format == 0x52474257 || c.format == 0x47413136;   /* 'RGBW', 'GA16' */
    if (le32(c.data + 8) != 11 && !wide)
        return 0;
    total += !wide;
    const uint8_t *p = c.data + 16;
    if (memcmp(p, "KCBC", 4) == 0) {
        kcbc++;
        p += 20;
    }
    if (c.data + c.datalen - p >= 24 && memcmp(p + 16, "dmp2", 4) == 0) {
        modes[p[20] & 7]++;
        large += le32(p + 8) > (1u << 20);   /* CoreUI nimmt dann die Stream-Variante */
    }
    uint8_t *mine = wide ? NULL : decode_pixels(&c);
    keytoken keys[MAXKEY + 1];
    int n = 0;
    for (int i = 0; i < car->nkey && 2 * (uint32_t)i + 2 <= klen; i++)
        if (le16(k + 2 * i))
            keys[n++] = (keytoken){car->keyfmt[i], le16(k + 2 * i)};
    keys[n] = (keytoken){0, 0};
    const char *name = (const char *)v + 40;
    @autoreleasepool {
        Class cls = ((Class(*)(id, SEL, long, unsigned))objc_msgSend)(objc_getClass("CUIThemeRendition"),
            sel_registerName("renditionClassForRenditionType:andPixelFormat:"), c.layout, c.format);
        id r = ((id(*)(id, SEL, id, const keytoken *, unsigned))objc_msgSend)([cls alloc],
            sel_registerName("initWithCSIData:forKey:version:"), [NSData dataWithBytes: v length: vlen], keys, 17);
        CGImageRef img = r ? ((CGImageRef(*)(id, SEL))objc_msgSend)(r, sel_registerName("unslicedImage")) : NULL;
        if (wide) {
            check_wide(&c, img, name);
            return 0;
        }
        if (img == NULL || mine == NULL) {
            unread++;
            printf("  %s %-40.40s %dx%d '%.4s'\n", mine ? "nur ClokeOS" : img ? "nicht gelesen" : "beide nichts",
                   name, c.width, c.height, (const char *)&c.format);
            free(mine);
            return 0;
        }
        /* CoreUI liefert RGBA bzw. Grau + Alpha (Alpha zuletzt, vormultipliert) oder RGBX */
        CFDataRef px = CGDataProviderCopyData(CGImageGetDataProvider(img));
        const uint8_t *a = CFDataGetBytePtr(px);
        size_t abpr = CGImageGetBytesPerRow(img), abpp = CGImageGetBitsPerPixel(img) / 8;
        int skip = CGImageGetAlphaInfo(img) == kCGImageAlphaNoneSkipLast, maxd = 0;
        if (CGImageGetWidth(img) != (size_t)c.width || CGImageGetHeight(img) != (size_t)c.height ||
            (abpp != 4 && abpp != 2) || (CGImageGetBitmapInfo(img) & kCGBitmapByteOrderMask))
            maxd = 999;
        else
            for (int y = 0; y < c.height; y++)
                for (int x = 0; x < c.width; x++) {
                    const uint8_t *m = mine + ((size_t)y * c.width + x) * 4, *q = a + y * abpr + x * abpp;
                    int d[4] = {abs(m[0] - q[0]), abpp == 4 ? abs(m[1] - q[1]) : 0, abpp == 4 ? abs(m[2] - q[2]) : 0,
                                abpp == 4 ? (skip ? 0 : abs(m[3] - q[3])) : abs(m[3] - q[1])};
                    for (int j = 0; j < 4; j++)
                        maxd = d[j] > maxd ? d[j] : maxd;
                }
        CFRelease(px);
        if (maxd == 0)
            same++;
        else {
            differ++;
            printf("  ABWEICHUNG %-40.40s %dx%d '%.4s' max %d\n", name, c.width, c.height, (const char *)&c.format, maxd);
        }
    }
    free(mine);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "Aufruf: c11test <Assets.car> …\n");
        return 2;
    }
    dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
    for (int i = 1; i < argc; i++) {
        cloke_car *car = cloke_car_open(argv[i]);
        if (car == NULL)
            continue;
        int t = total, s = same, d = differ, u = unread, wt = wtotal, ws = wsame, wd = wdiffer, wu = wunread;
        tree_each(car, car->renditions, check, car);
        if (total > t)
            printf("%s: %d mit Kompression 11, %d pixelgleich, %d Abweichung, %d nicht gelesen\n", argv[i], total - t,
                   same - s, differ - d, unread - u);
        if (wtotal > wt)
            printf("%s: %d mit 16 Bit, %d gleich, %d Abweichung, %d nicht gelesen\n", argv[i], wtotal - wt, wsame - ws,
                   wdiffer - wd, wunread - wu);
        cloke_car_close(car);
    }
    printf("Summe: %d Renditionen, %d pixelgleich, %d Abweichung, %d nicht gelesen\n", total, same, differ, unread);
    printf("16 Bit: %d Renditionen, %d gleich, %d Abweichung (Halbfloat verschieden in %d), %d nicht gelesen; "
           "8 Bit: %ld Pixel, %ld Kanalwerte verschieden, Abstand", wtotal, wsame, wdiffer, wrawdiff, wunread, wpx, wpxdiff);
    for (int i = 1; i < 256; i++)
        if (whist[i])
            printf(" %d: %d", i, whist[i]);
    printf("\n");
    printf("Modi: 1 roh %d, 2 Standard %d, 3 verlustfrei %d, 4 Palette %d; in KCBC-Blöcken %d, über 1 MB %d\n",
           modes[1], modes[2], modes[3], modes[4], kcbc, large);
    return differ != 0 || wdiffer != 0;
}
