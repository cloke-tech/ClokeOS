/* Mischmodi für Onyx2D: Cocotrons Fassungen waren zum Teil als „broken" markiert und rechneten bei halbtransparentem Ziel falsch. Hier alle nach der
 * PDF-Norm (vormultipliziert): Cr = (1 - ad) Cs + (1 - as) Cd + as ad B(cd, cs). Verglichen mit macOS im compat-Test shd. */
#import <Onyx2D/O2Context_builtin.h>
#import <Onyx2D/O2argb32f.h>
#include <math.h>

typedef struct { float c[3]; } rgbf;

static inline float lum(rgbf c) { return 0.30f * c.c[0] + 0.59f * c.c[1] + 0.11f * c.c[2]; }
static inline float hi(rgbf c) { return fmaxf(c.c[0], fmaxf(c.c[1], c.c[2])); }
static inline float lo(rgbf c) { return fminf(c.c[0], fminf(c.c[1], c.c[2])); }
static inline float sat(rgbf c) { return hi(c) - lo(c); }
static rgbf set_lum(rgbf c, float l) {
    float d = l - lum(c);
    for (int i = 0; i < 3; i++) c.c[i] += d;
    float L = lum(c), n = lo(c), x = hi(c);
    for (int i = 0; i < 3; i++) {
        if (n < 0 && L > n) c.c[i] = L + (c.c[i] - L) * L / (L - n);
        if (x > 1 && x > L) c.c[i] = L + (c.c[i] - L) * (1 - L) / (x - L);
    }
    return c;
}
static rgbf set_sat(rgbf c, float s) {
    float n = lo(c), x = hi(c);
    for (int i = 0; i < 3; i++) c.c[i] = x > n ? (c.c[i] - n) * s / (x - n) : 0;
    return c;
}

/* d = Ziel, s = Quelle, beide nicht vormultipliziert */
static inline __attribute__((always_inline)) float sep(int mode, float d, float s) {
    switch (mode) {
    case kO2BlendModeMultiply: return d * s;
    case kO2BlendModeScreen: return d + s - d * s;
    case kO2BlendModeOverlay: return d <= 0.5f ? 2 * d * s : 1 - 2 * (1 - d) * (1 - s);
    case kO2BlendModeDarken: return fminf(d, s);
    case kO2BlendModeLighten: return fmaxf(d, s);
    case kO2BlendModeHardLight: return s <= 0.5f ? 2 * d * s : 1 - 2 * (1 - d) * (1 - s);
    case kO2BlendModeSoftLight:
        if (s <= 0.5f) return d - (1 - 2 * s) * d * (1 - d);
        return d + (2 * s - 1) * ((d <= 0.25f ? ((16 * d - 12) * d + 4) * d : sqrtf(d)) - d);
    case kO2BlendModeDifference: return fabsf(d - s);
    case kO2BlendModeExclusion: return d + s - 2 * d * s;
    }
    return s;
}

static inline __attribute__((always_inline)) void span(int mode, O2argb32f *src, O2argb32f *dst, int n) {
    for (int i = 0; i < n; i++) {
        O2argb32f s = src[i], d = dst[i];
        if (s.a <= 0) { src[i] = d; continue; }
        if (d.a <= 0) continue;
        rgbf ps = {{s.r, s.g, s.b}}, pd = {{d.r, d.g, d.b}}, cs, cd, b, r;
        float ra = s.a + d.a - s.a * d.a;
        if (mode == kO2BlendModePlusDarker) {
            ra = fminf(1, s.a + d.a);
            for (int k = 0; k < 3; k++) r.c[k] = fmaxf(0, ra - (d.a - pd.c[k]) - (s.a - ps.c[k]));
        } else if (mode == kO2BlendModeColorDodge) {   /* Apple rechnet diese beiden ohne die Anteile außerhalb der Schnittmenge */
            for (int k = 0; k < 3; k++) r.c[k] = pd.c[k] <= 0 ? (1 - d.a) * ps.c[k] : s.a - ps.c[k] <= 1e-6f ? ra : fminf(ra, pd.c[k] * s.a / (s.a - ps.c[k]));
        } else if (mode == kO2BlendModeColorBurn) {
            for (int k = 0; k < 3; k++) r.c[k] = d.a - pd.c[k] <= 1e-6f ? (ps.c[k] <= 0 ? pd.c[k] : ra) : ps.c[k] <= 0 ? 0 : fmaxf(0, ra - (d.a - pd.c[k]) * s.a / ps.c[k]);
        } else {
            for (int k = 0; k < 3; k++) { cs.c[k] = fminf(1, ps.c[k] / s.a); cd.c[k] = fminf(1, pd.c[k] / d.a); }
            switch (mode) {
            case kO2BlendModeHue: b = set_lum(set_sat(cs, sat(cd)), lum(cd)); break;
            case kO2BlendModeSaturation: b = set_lum(set_sat(cd, sat(cs)), lum(cd)); break;
            case kO2BlendModeColor: b = set_lum(cs, lum(cd)); break;
            case kO2BlendModeLuminosity: b = set_lum(cd, lum(cs)); break;
            default: for (int k = 0; k < 3; k++) b.c[k] = sep(mode, cd.c[k], cs.c[k]);
            }
            for (int k = 0; k < 3; k++) r.c[k] = (1 - d.a) * ps.c[k] + (1 - s.a) * pd.c[k] + s.a * d.a * b.c[k];
        }
        src[i].r = r.c[0]; src[i].g = r.c[1]; src[i].b = r.c[2]; src[i].a = ra;
    }
}

#define MODES(X) X(Multiply) X(Screen) X(Overlay) X(Darken) X(Lighten) X(ColorDodge) X(ColorBurn) X(Difference) \
                 X(Exclusion) X(Hue) X(Saturation) X(Color) X(Luminosity) X(PlusDarker)
#define F(M) static void b_##M(O2argb32f *s, O2argb32f *d, int n) { span(kO2BlendMode##M, s, d, n); }
MODES(F) F(HardLight) F(SoftLight)

O2BlendSpan_argb32f ClkBlendSpan(int mode, O2BlendSpan_argb32f other) {
    /* Onyx2Ds Aufzählung vertauscht HardLight und SoftLight; vom Programm kommen CoreGraphics' Nummern (8 weich, 9 hart) */
    if (mode == 8) return b_SoftLight;
    if (mode == 9) return b_HardLight;
    switch (mode) {
#define C(M) case kO2BlendMode##M: return b_##M;
    MODES(C)
    }
    return other;
}
