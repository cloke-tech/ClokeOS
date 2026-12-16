/* Host-Test für die 16-Bit-Umrechnung im Assets.car-Leser (appkit/carreader.c, half_row_to_srgb8):
 * zeichnet Halbfloat-Bilder in erweitertem sRGB bzw. erweitertem Grau (so liefert CoreUI 'RGBW' und
 * 'GA16') mit CoreGraphics in einen 8-Bit-sRGB-Kontext, wie AppKit es tut, und vergleicht mit dem
 * Leser. Vollständig: jeder der 65 536 Halbfloat-Werte als Farbe (auch negativ, über 1, unendlich,
 * NaN) mit jeder Alpha-Stufe a/255 und mit Sonderwerten für Alpha (0, -0, subnormal, über 1,
 * negativ, unendlich, NaN, Zufall).
 *
 *   clang -fobjc-arc -O1 -Imacapps/appkit macapps/f16test.m macapps/appkit/lzfsedec.c \
 *     -framework Foundation -framework CoreGraphics -lz -o f16test
 *   ./f16test
 *
 * Rückgabe 1, wenn ein Wert abweicht. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include "carreader.c"

static uint8_t *draw(const uint8_t *px, size_t w, int gray) {
    size_t bpp = gray ? 4 : 8;
    CFDataRef d = CFDataCreate(NULL, px, (CFIndex)(w * bpp));
    CGDataProviderRef dp = CGDataProviderCreateWithCFData(d);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(gray ? kCGColorSpaceExtendedGray : kCGColorSpaceExtendedSRGB);
    CGImageRef img = CGImageCreate(w, 1, 16, bpp * 8, w * bpp, cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder16Little | kCGBitmapFloatComponents, dp, NULL,
        false, kCGRenderingIntentDefault);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    uint8_t *out = calloc(w, 4);
    CGContextRef ctx = CGBitmapContextCreate(out, w, 1, 8, w * 4, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetBlendMode(ctx, kCGBlendModeCopy);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, 1), img);
    CGContextRelease(ctx);
    CGImageRelease(img);
    CGColorSpaceRelease(cs);
    CGColorSpaceRelease(srgb);
    CGDataProviderRelease(dp);
    CFRelease(d);
    return out;
}

int main(void) {
    enum { W = 65536 };
    uint16_t alphas[300];
    int na = 0;
    for (int a8 = 0; a8 < 256; a8++)
        alphas[na++] = half_from_float(a8 * (1 / 255.0f));
    static const uint16_t special[] = {0x8000, 0x0001, 0x03ff, 0x3bff, 0x3c01, 0x4000, 0x5bf8, 0xbc00, 0xb800, 0x7c00,
                                       0xfc00, 0x7e00, 0xfe01, 0x1c00, 0x2000, 0x3555};
    for (size_t i = 0; i < sizeof special / sizeof *special; i++)
        alphas[na++] = special[i];
    uint32_t seed = 12345;
    while (na < 300) {
        seed = seed * 1103515245 + 12345;
        alphas[na++] = (uint16_t)(seed >> 16) & 0x3fff;   /* zufällig in 0 .. 2 */
    }
    uint8_t gray[4097];
    gray_table(gray);
    uint8_t *px = malloc(W * 8), *mine = malloc(W * 4);
    long bad[2] = {0, 0}, total[2] = {0, 0};
    for (int g = 0; g < 2; g++)
        for (int i = 0; i < na; i++) {
            for (int c = 0; c < W; c++)
                if (g) {
                    put16(px + 4 * c, (uint16_t)c);
                    put16(px + 4 * c + 2, alphas[i]);
                } else {   /* drei verschiedene Werte je Pixel: Kanäle unabhängig? */
                    put16(px + 8 * c, (uint16_t)c);
                    put16(px + 8 * c + 2, (uint16_t)(c + 12345));
                    put16(px + 8 * c + 4, (uint16_t)(c ^ 0x8000));
                    put16(px + 8 * c + 6, alphas[i]);
                }
            uint8_t *ref = draw(px, W, g);
            half_row_to_srgb8(mine, px, W, g ? gray : NULL);
            for (int k = 0; k < W * 4; k++) {
                total[g]++;
                if (mine[k] != ref[k] && ++bad[g] <= 10)
                    printf("%s: Alpha %04x Pixel %04x Kanal %d: ClokeOS %d, CoreGraphics %d\n", g ? "Grau" : "Farbe", alphas[i],
                           k / 4, k % 4, mine[k], ref[k]);
            }
            free(ref);
        }
    printf("Farbe (erweitertes sRGB): %ld Werte, %ld verschieden\n", total[0], bad[0]);
    printf("Grau (erweitertes Grau): %ld Werte, %ld verschieden\n", total[1], bad[1]);
    free(px);
    free(mine);
    return bad[0] || bad[1];
}
