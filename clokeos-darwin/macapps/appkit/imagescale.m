/* Bilder in anderer Größe zeichnen wie CoreGraphics. Cocotron nahm immer bilinear die vier nächsten Bildpunkte: beim Verkleinern (2x-Bilder auf einem
 * 1x-Bildschirm) fielen ganze Zeilen weg, und CGInterpolationMedium war gar nicht geglättet. Am Mac gemessen (Test skl):
 *   Standard, Hoch: Lanczos mit Radius 2 (in Einheiten des Zielpunkts); Mittel: Mittelwert der überdeckten Fläche;
 *   Niedrig und jedes Vergrößern: zwei Nachbarn mit weicher Kurve in 16 Stufen.
 * Erst waagerecht je Quellzeile (gemerkt, bis die Zeile nicht mehr gebraucht wird), dann senkrecht. */
#import <Foundation/Foundation.h>
#import <Onyx2D/O2Image.h>
#include <math.h>

typedef struct { int first, count; int16_t *w; } Taps;   /* Gewichte in 1/16384 */
typedef struct ClkScaler {
    int x, length, slots;
    Taps *taps;
    int16_t *weights;
    int *rows;
    int16_t *data;   /* slots Zeilen zu length * 4 */
} ClkScaler;

#define ONE 16384
static int stride(double s, int quality) { return s <= 1 || quality == kO2InterpolationLow ? 2 : quality == 4 ? (int) ceil(s) + 2 : (int) ceil(4 * s) + 2; }

static double lanczos(double d) {
    d = fabs(d);
    if (d < 1e-6) return 1;
    if (d >= 2) return 0;
    double p = M_PI * d;
    return sin(p) / p * sin(p / 2) / (p / 2);
}

/* Gewichte für den Zielpunkt, dessen Mitte im Bild bei c liegt; s Bildpunkte je Zielpunkt */
static void makeTaps(Taps *t, double c, double s, int quality) {
    if (s <= 1 || quality == kO2InterpolationLow) {
        double u = c - 0.5;
        int q = (int) floor((u - floor(u)) * 16 + 0.5), f = q <= 8 ? 2 * q * q / 16 : 16 - 2 * (16 - q) * (16 - q) / 16;
        t->first = (int) floor(u), t->count = 2, t->w[0] = (16 - f) * (ONE / 16), t->w[1] = f * (ONE / 16);
        return;
    }
    double r = quality == 4 ? s / 2 : 2 * s, sum = 0, v[4096];
    int a = (int) floor(c - r), b = (int) ceil(c + r), most = 0, total = 0;
    if (b - a > 4096) b = a + 4096;
    for (int i = a; i < b; i++) {
        double w = quality == 4 ? MAX(0, MIN(c + r, i + 1) - MAX(c - r, i)) : lanczos((i + 0.5 - c) / s);
        v[i - a] = w, sum += w;
        if (w > v[most]) most = i - a;
    }
    t->first = a, t->count = b - a;
    for (int i = 0; i < b - a; i++) total += t->w[i] = (int16_t) lrint(v[i] / sum * ONE);
    t->w[most] += ONE - total;
}

void ClkScalerFree(ClkScaler *k) {
    if (k == NULL) return;
    free(k->taps), free(k->weights), free(k->rows), free(k->data), free(k);
}

static const int16_t *filteredRow(ClkScaler *k, O2Image *image, int row) {
    int slot = row % k->slots, w = (int) O2ImageGetWidth(image), n = k->length;
    int16_t *out = k->data + (size_t) slot * n * 4;
    if (k->rows[slot] == row) return out;
    k->rows[slot] = row;
    int lo = INT_MAX, hi = INT_MIN;
    for (int i = 0; i < n; i++) lo = MIN(lo, k->taps[i].first), hi = MAX(hi, k->taps[i].first + k->taps[i].count);
    lo = MAX(0, MIN(lo, w - 1)), hi = MAX(lo + 1, MIN(hi, w));
    O2argb8u stack[1024], *buffer = hi - lo > 1024 ? malloc(sizeof(O2argb8u) * (hi - lo)) : stack;
    O2argb8u *src = O2Image_read_argb8u(image, lo, row, buffer, hi - lo);
    if (src == NULL) src = buffer;
    for (int i = 0; i < n; i++, out += 4) {
        const Taps *t = k->taps + i;
        int r = 512, g = r, b = r, a = r;
        for (int j = 0; j < t->count; j++) {
            int at = t->first + j, f = t->w[j];
            const O2argb8u *p = src + (at < lo ? 0 : at >= hi ? hi - lo - 1 : at - lo);
            r += p->r * f, g += p->g * f, b += p->b * f, a += p->a * f;
        }
        /* vier Bits mehr als das Ergebnis */
        out[0] = r >> 10, out[1] = g >> 10, out[2] = b >> 10, out[3] = a >> 10;
    }
    if (buffer != stack) free(buffer);
    return out - (size_t) n * 4;
}

static inline int clampTo(int v, int top) { return v < 0 ? 0 : v > top ? top : v; }

BOOL ClkScaleApplies(O2AffineTransform t) { return t.b == 0 && t.c == 0 && t.a != 0 && t.d != 0; }

void ClkScaleSpan(ClkScaler **keep, O2Image *image, int x, int y, O2argb8u *span, int length, O2AffineTransform t, int quality) {
    ClkScaler *k = *keep;
    double sx = fabs(t.a), sy = fabs(t.d);
    int h = (int) O2ImageGetHeight(image);
    if (length <= 0 || h <= 0 || O2ImageGetWidth(image) == 0) return;
    if (k == NULL || k->x != x || k->length != length) {
        ClkScalerFree(k);
        k = *keep = calloc(1, sizeof *k);
        int each = stride(sx, quality);
        k->x = x, k->length = length, k->slots = stride(sy, quality) + 1;
        k->taps = malloc(sizeof(Taps) * length), k->weights = malloc(sizeof(int16_t) * (size_t) each * length);
        k->rows = malloc(sizeof(int) * k->slots), k->data = malloc(sizeof(int16_t) * 4 * (size_t) length * k->slots);
        for (int i = 0; i < k->slots; i++) k->rows[i] = -1;
        for (int i = 0; i < length; i++) k->taps[i].w = k->weights + (size_t) i * each, makeTaps(k->taps + i, (x + i + 0.5) * t.a + t.tx, sx, quality);
    }
    int16_t w[stride(sy, quality)];
    Taps v = { .w = w };
    makeTaps(&v, (y + 0.5) * t.d + t.ty, sy, quality);
    int sum[256 * 4];
    for (int from = 0; from < length; from += 256) {
        int n = MIN(256, length - from) * 4;
        for (int i = 0; i < n; i++) sum[i] = ONE * 8;
        for (int j = 0; j < v.count; j++) {
            if (v.w[j] == 0) continue;
            const int16_t *p = filteredRow(k, image, clampTo(v.first + j, h - 1)) + from * 4;
            int f = v.w[j];
            for (int i = 0; i < n; i++) sum[i] += p[i] * f;
        }
        for (int i = 0; i < n; i += 4) {
            O2argb8u *o = span + from + i / 4;
            o->a = clampTo(sum[i + 3] >> 18, 255);
            o->r = clampTo(sum[i] >> 18, o->a), o->g = clampTo(sum[i + 1] >> 18, o->a), o->b = clampTo(sum[i + 2] >> 18, o->a);
        }
    }
}
