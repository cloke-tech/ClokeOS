/* TIFF → RGBA (8 Bit, Alpha vormultipliziert) für Onyx2Ds O2TIFFImageDirectory. Cocotron konnte nur 8-Bit-RGB und -RGBA und den horizontalen
 * Prädiktor nur bei vier Kanälen; Bilder ohne Alpha wurden sonst fast schwarz (Tabellenköpfe und Klaviaturen in Logic Pro). Hier: 1 bis 16 Bit und
 * 32-Bit-Gleitkomma, Schwarzweiß/Grau/RGB/Palette/CMYK, zusätzliche Kanäle, getrennte Ebenen, LZW, Deflate, PackBits, Prädiktor 2 und 3. */
#import <Foundation/Foundation.h>
#import <Onyx2D/O2LZW.h>
#include <zlib.h>
#include <math.h>

typedef struct {
    unsigned width, height, bits, spp, format;                  /* format: 1 ganzzahlig, 2 mit Vorzeichen, 3 Gleitkomma */
    unsigned photometric, planar, compression, predictor, rowsPerStrip, extra;   /* extra: 1 vormultipliziert, 2 nicht, 0 unbekannt, ~0 kein Zusatzkanal */
    unsigned strips, *offsets, *counts, mapSize, *map;
    BOOL big;
} ClkTIFF;

static NSData *unpack(NSData *in, unsigned want, unsigned how) {
    if (how == 5) return LZWDecodeWithExpectedResultLength(in, want);
    NSMutableData *out = [NSMutableData dataWithLength: want];
    if (how == 32773) {
        const signed char *p = [in bytes], *e = p + [in length];
        unsigned char *o = [out mutableBytes], *oe = o + want;
        while (p < e && o < oe) {
            int n = *p++;
            if (n >= 0) { for (n++; n-- && p < e && o < oe;) *o++ = *p++; }
            else if (n != -128 && p < e) { for (n = 1 - n; n-- && o < oe;) *o++ = *p; p++; }
        }
    } else {
        uLongf n = want;
        z_stream z = {0};
        z.next_in = (Bytef *) [in bytes], z.avail_in = (uInt) [in length], z.next_out = [out mutableBytes], z.avail_out = (uInt) n;
        if (inflateInit(&z) == Z_OK) { inflate(&z, Z_FINISH); inflateEnd(&z); }
    }
    return out;
}

/* Vorhersage einer Zeile zurücknehmen; n Werte je Bildpunkt in dieser Ebene */
static void depredict(unsigned char *r, unsigned row, unsigned width, unsigned n, const ClkTIFF *t) {
    if (t->predictor == 2 && t->bits == 8) {
        for (unsigned i = n; i < row; i++) r[i] += r[i - n];
    } else if (t->predictor == 2 && t->bits == 16) {
        int hi = t->big ? 0 : 1;
        for (unsigned i = n; i < width * n; i++) {
            unsigned a = r[2 * (i - n) + hi] << 8 | r[2 * (i - n) + 1 - hi], b = r[2 * i + hi] << 8 | r[2 * i + 1 - hi];
            a += b;
            r[2 * i + hi] = a >> 8, r[2 * i + 1 - hi] = a;
        }
    } else if (t->predictor == 3 && t->bits == 32) {             /* Bytes nach Wertigkeit sortiert, höchstes zuerst */
        unsigned v = width * n;
        for (unsigned i = n; i < row; i++) r[i] += r[i - n];
        unsigned char *c = malloc(row);
        memcpy(c, r, row);
        for (unsigned i = 0; i < v; i++) for (int b = 0; b < 4; b++) r[4 * i + (t->big ? b : 3 - b)] = c[b * v + i];
        free(c);
    }
}

/* Wert Nummer i einer Zeile, 0 bis 1; raw: ganzzahlig (Palette) */
static float value(const unsigned char *r, unsigned i, const ClkTIFF *t, unsigned *raw) {
    unsigned v;
    switch (t->bits) {
        case 8: v = r[i]; break;
        case 16: v = t->big ? r[2 * i] << 8 | r[2 * i + 1] : r[2 * i + 1] << 8 | r[2 * i]; break;
        case 32: {
            const unsigned char *p = r + 4 * i;
            union { unsigned u; float f; } x = {t->big ? (unsigned) p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3] : (unsigned) p[3] << 24 | p[2] << 16 | p[1] << 8 | p[0]};
            if (raw) *raw = x.u;
            return t->format == 3 ? MIN(1, MAX(0, x.f)) : x.u / 4294967295.;
        }
        default: v = r[i * t->bits / 8] >> (8 - t->bits - i * t->bits % 8) & ((1 << t->bits) - 1);
    }
    if (raw) *raw = v;
    return v / (float) ((1u << t->bits) - 1);
}

BOOL ClkTIFFPixels(const ClkTIFF *in, NSData *file, unsigned char *out) {
    ClkTIFF t = *in;
    if (!t.width || !t.height || !t.spp || !t.strips || (t.bits != 1 && t.bits != 2 && t.bits != 4 && t.bits != 8 && t.bits != 16 && t.bits != 32)) return NO;
    if (t.compression != 1 && t.compression != 5 && t.compression != 8 && t.compression != 32946 && t.compression != 32773) {
        NSLog(@"TIFF: Kompression %u nicht unterstützt", t.compression);
        return NO;
    }
    if (!t.rowsPerStrip || t.rowsPerStrip > t.height) t.rowsPerStrip = t.height;
    unsigned color = t.photometric == 2 ? 3 : t.photometric == 5 ? 4 : 1, per = t.planar == 2 ? 1 : t.spp, planes = t.planar == 2 ? t.spp : 1;
    if (t.spp < color || (t.photometric > 3 && t.photometric != 5)) { NSLog(@"TIFF: Farbart %u mit %u Kanälen nicht unterstützt", t.photometric, t.spp); return NO; }
    if (t.extra == 0) t.extra = 2;                               /* unbekannter Zusatzkanal: wie Apple als nicht vormultipliziertes Alpha */
    BOOL alpha = t.spp > color && t.extra != ~0u;
    unsigned row = (t.width * per * t.bits + 7) / 8, perPlane = (t.height + t.rowsPerStrip - 1) / t.rowsPerStrip, length = (unsigned) [file length];
    NSMutableData *all = [NSMutableData dataWithLength: (NSUInteger) row * t.height * planes];
    unsigned char *base = [all mutableBytes];
    for (unsigned s = 0; s < t.strips && s < perPlane * planes; s++) {
        unsigned first = s % perPlane * t.rowsPerStrip, rows = MIN(t.rowsPerStrip, t.height - first), off = t.offsets[s], n = t.counts[s];
        if (off > length) return NO;
        n = MIN(n, length - off);
        unsigned char *to = base + (NSUInteger) row * (s / perPlane * t.height + first);
        NSAutoreleasePool *pool = [NSAutoreleasePool new];
        NSData *d = [NSData dataWithBytesNoCopy: (char *) [file bytes] + off length: n freeWhenDone: NO];
        if (t.compression != 1) d = unpack(d, row * rows, t.compression);
        memcpy(to, [d bytes], MIN((NSUInteger) row * rows, [d length]));
        [pool release];
        if (t.predictor > 1) for (unsigned y = 0; y < rows; y++) depredict(to + (NSUInteger) y * row, row, t.width, per, &t);
    }
    if (t.bits == 8 && color == 3 && planes == 1) {              /* der Regelfall ohne Umweg über Gleitkomma */
        const unsigned char *p = base;
        for (NSUInteger i = 0, n = (NSUInteger) t.width * t.height; i < n; i++, p += t.spp, out += 4) {
            unsigned a = alpha ? p[3] : 255;
            if (alpha && t.extra == 2) for (int k = 0; k < 3; k++) out[k] = (p[k] * a + 127) / 255;
            else for (int k = 0; k < 3; k++) out[k] = MIN(p[k], a);
            out[3] = a;
        }
        return YES;
    }
    for (unsigned y = 0; y < t.height; y++) for (unsigned x = 0; x < t.width; x++, out += 4) {
        float c[5] = {0}, rgb[3], a = 1;
        unsigned raw = 0;
        for (unsigned k = 0; k < color + alpha; k++) {
            const unsigned char *r = base + (NSUInteger) row * (y + (planes > 1 ? k * t.height : 0));
            c[k] = value(r, x * per + (planes > 1 ? 0 : k), &t, k ? NULL : &raw);
        }
        if (alpha) a = c[color];
        if (t.format == 3 && t.bits == 32 && color == 3)         /* RGB in Gleitkomma ist lineares Licht */
            for (int k = 0; k < 3; k++) c[k] = c[k] <= .0031308f ? 12.92f * c[k] : 1.055f * powf(c[k], 1 / 2.4f) - .055f;
        if (t.photometric == 3) {
            unsigned n = t.mapSize / 3;
            for (int k = 0; k < 3; k++) rgb[k] = raw < n ? t.map[k * n + raw] / 65535.f : 0;
        } else if (color == 4) for (int k = 0; k < 3; k++) rgb[k] = (1 - c[k]) * (1 - c[3]);
        else if (color == 3) for (int k = 0; k < 3; k++) rgb[k] = c[k];
        else rgb[0] = rgb[1] = rgb[2] = t.photometric == 0 ? 1 - c[0] : c[0];
        for (int k = 0; k < 3; k++) out[k] = lrintf(255 * (alpha && t.extra != 2 && t.photometric != 3 ? MIN(rgb[k], a) : rgb[k] * a));
        out[3] = lrintf(255 * a);
    }
    return YES;
}
