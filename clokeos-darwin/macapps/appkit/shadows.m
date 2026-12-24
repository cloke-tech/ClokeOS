/* Schatten für Onyx2D. Cocotron merkt sich CGContextSetShadow… nur im Grafikzustand und malt ihn nie. Wie bei Apple (compat-Test shd) wirft hier
 * jeder Zeichenbefehl einen Schatten: Er malt zuerst ungeclippt in eine leere Fläche, deren Deckung weichgezeichnet (Streuung = blur / 2), gefärbt,
 * im Grundkoordinatensystem des Kontexts versetzt (y nach oben, unabhängig von der CTM) und mit Clip und Mischmodus aufgetragen wird; danach
 * kommt der Befehl selbst. Eine Transparenzebene wirft ihren Schatten als Ganzes beim Schließen. */
#import <Onyx2D/O2Context_builtin_FT.h>
#import <Onyx2D/O2GraphicsState.h>
#import <Onyx2D/O2MutablePath.h>
#import <Onyx2D/O2Surface.h>
#import <Onyx2D/O2Color.h>
#import <objc/runtime.h>
#include <math.h>
#include <pthread.h>

@interface O2Context_builtin (ClkShadowSurface)
- (O2Surface *) createSurfaceWithWidth: (size_t) width height: (size_t) height;
@end

@interface O2Context_builtin (ClkShadow)
@end

static IMP o_image;
static pthread_key_t k_busy;   /* in diesem Thread läuft schon ein Schattenauftrag */

BOOL ClkContextHasShadow(O2ContextRef c) {
    O2GState *g = c ? O2ContextCurrentGState(c) : nil;
    return g && g->_shadowColor && (g->_shadowBlur > 0 || g->_shadowOffset.width != 0 || g->_shadowOffset.height != 0) && O2ColorGetAlpha(g->_shadowColor) > 0;
}

static int alpha_index(O2ImageRef s) {
    O2BitmapInfo info = O2ImageGetBitmapInfo(s);
    int a = info & kO2BitmapAlphaInfoMask;
    BOOL first = a == kO2ImageAlphaPremultipliedFirst || a == kO2ImageAlphaFirst || a == kO2ImageAlphaNoneSkipFirst;
    return first == ((info & kO2BitmapByteOrderMask) == kO2BitmapByteOrder32Little) ? 3 : 0;
}

static void blur_line(const float *in, float *out, int n, const float *k, int r) {
    for (int i = 0; i < n; i++) {
        float v = in[i] * k[0];
        for (int j = 1; j <= r; j++) v += ((i - j >= 0 ? in[i - j] : 0) + (i + j < n ? in[i + j] : 0)) * k[j];
        out[i] = v;
    }
}

@implementation O2Context_builtin (ClkShadow)   /* nur, damit die Funktionen an die Instanzvariablen kommen */

/* Schatten der Fläche `layer` in den Kontext malen */
void ClkDrawShadowOf(O2Context_builtin *c, O2Surface *layer, float alpha) {
    O2GState *g = O2ContextCurrentGState(c);
    unsigned char *src = O2SurfaceGetPixelBytes(layer);
    int w = (int) O2ImageGetWidth(layer), h = (int) O2ImageGetHeight(layer), ai = alpha_index(layer);
    size_t bpr = O2ImageGetBytesPerRow(layer);
    if (!src || O2ImageGetBitsPerPixel(layer) != 32) return;
    int x0 = w, x1 = -1, y0 = -1, y1 = -1;
    for (int y = 0; y < h; y++) {
        const uint32_t *p = (const uint32_t *) (src + y * bpr);
        int a = 0, b = w - 1;
        while (a < w && !p[a]) a++;
        if (a == w) continue;
        while (!p[b]) b--;
        x0 = MIN(x0, a); x1 = MAX(x1, b);
        if (y0 < 0) y0 = y;
        y1 = y;
    }
    if (x1 < 0) return;
    float sigma = MIN(g->_shadowBlur, 200) / 2;
    int r = sigma > 0 ? (int) ceilf(sigma * 3) : 0, dx = (int) floor(g->_shadowOffset.width + 0.5), dy = (int) floor(-g->_shadowOffset.height + 0.5);
    /* nur, was nach dem Versetzen im Clip-Rechteck liegt */
    x0 = MAX(x0 - r, c->_vpx - dx); x1 = MIN(x1 + r, c->_vpx + c->_vpwidth - 1 - dx);
    y0 = MAX(y0 - r, c->_vpy - dy); y1 = MIN(y1 + r, c->_vpy + c->_vpheight - 1 - dy);
    int sw = x1 - x0 + 1, sh = y1 - y0 + 1;
    if (sw <= 0 || sh <= 0) return;
    float k[r + 1], sum = 1;
    k[0] = 1;
    for (int i = 1; i <= r; i++) { k[i] = expf(-(float) i * i / (2 * sigma * sigma)); sum += 2 * k[i]; }
    for (int i = 0; i <= r; i++) k[i] /= sum;
    int tw = sw + 2 * r, th = sh + 2 * r;   /* mit Rand, aus dem noch Deckung hereinreicht */
    float *a = calloc((size_t) tw * th, sizeof(float)), *line = malloc(sizeof(float) * MAX(tw, th) * 2);
    O2Surface *s = [c createSurfaceWithWidth: sw height: sh];
    unsigned char *out = s ? O2SurfaceGetPixelBytes(s) : NULL;
    if (a && line && out) {
        for (int y = 0; y < th; y++) {
            int yy = y0 - r + y;
            if (yy < 0 || yy >= h) continue;
            for (int x = MAX(0, r - x0); x < tw && x0 - r + x < w; x++) a[(size_t) y * tw + x] = src[yy * bpr + (x0 - r + x) * 4 + ai] / 255.0f;
            if (r) { blur_line(a + (size_t) y * tw, line, tw, k, r); memcpy(a + (size_t) y * tw, line, sizeof(float) * tw); }
        }
        for (int x = r; r && x < tw - r; x++) {
            for (int y = 0; y < th; y++) line[y] = a[(size_t) y * tw + x];
            blur_line(line, line + th, th, k, r);
            for (int y = 0; y < th; y++) a[(size_t) y * tw + x] = line[th + y];
        }
        size_t n = O2ColorGetNumberOfComponents(g->_shadowColor);
        const O2Float *q = O2ColorGetComponents(g->_shadowColor);
        float rgb[3] = {0, 0, 0}, ca = O2ColorGetAlpha(g->_shadowColor);
        if (n == 2) rgb[0] = rgb[1] = rgb[2] = q[0];
        else if (n == 4) for (int i = 0; i < 3; i++) rgb[i] = q[i];
        else if (n == 5) for (int i = 0; i < 3; i++) rgb[i] = (1 - q[i]) * (1 - q[3]);
        /* Bytefolge der Fläche: mit Alpha hinten im Speicher BGRA oder RGBA, sonst ARGB oder ABGR */
        O2BitmapInfo info = O2ImageGetBitmapInfo(s);
        int m = info & kO2BitmapAlphaInfoMask;
        BOOL little = (info & kO2BitmapByteOrderMask) == kO2BitmapByteOrder32Little;
        BOOL first = m == kO2ImageAlphaPremultipliedFirst || m == kO2ImageAlphaFirst || m == kO2ImageAlphaNoneSkipFirst;
        int ri = first ? (little ? 2 : 1) : (little ? 3 : 0), step = little ? -1 : 1;
        size_t obpr = O2ImageGetBytesPerRow(s);
        for (int y = 0; y < sh; y++)
            for (int x = 0; x < sw; x++) {
                float v = MIN(1, a[(size_t) (y + r) * tw + x + r]) * ca * 255;
                unsigned char *p = out + y * obpr + x * 4;
                p[ai] = v + 0.5f;
                for (int i = 0; i < 3; i++) p[ri + i * step] = rgb[i] * v + 0.5f;
            }
        O2ContextSaveGState(c);
        O2GState *t = O2ContextCurrentGState(c);
        int H = (int) O2ImageGetHeight(c->_surface);
        t->_deviceSpaceTransform = O2AffineTransformMake(1, 0, 0, -1, 0, H);
        t->_interpolationQuality = kO2InterpolationNone;
        O2GStateSetAlpha(t, alpha);
        ((void (*)(id, SEL, O2Image *, O2Rect)) o_image)(c, @selector(drawImage:inRect:), s, O2RectMake(x0 + dx, H - (y0 + dy + sh), sw, sh));
        O2ContextRestoreGState(c);
    }
    free(a); free(line);
    [s release];
}

static void with_shadow(O2Context_builtin *c, void (^draw)(void)) {
    if (pthread_getspecific(k_busy) || !ClkContextHasShadow(c)) { draw(); return; }
    O2Surface *real = c->_surface, *layer = [c createSurfaceWithWidth: O2ImageGetWidth(real) height: O2ImageGetHeight(real)];
    unsigned char *p = layer ? O2SurfaceGetPixelBytes(layer) : NULL;
    if (p && O2ImageGetBitsPerPixel(real) == 32) {
        memset(p, 0, O2ImageGetBytesPerRow(layer) * O2ImageGetHeight(layer));
        O2MutablePathRef path = c->_path ? O2PathCreateMutableCopy(c->_path) : NULL;
        O2AffineTransform tm = c->_textMatrix;
        pthread_setspecific(k_busy, (void *) 1);
        O2ContextSaveGState(c);
        O2GStateSetBlendMode(O2ContextCurrentGState(c), kO2BlendModeNormal);
        c->_surface = layer;
        O2ContextResetClip(c);
        draw();
        c->_surface = real;
        O2ContextRestoreGState(c);
        ClkDrawShadowOf(c, layer, 1);
        pthread_setspecific(k_busy, NULL);
        c->_textMatrix = tm;
        if (path) { O2PathRelease(c->_path); c->_path = path; }
    }
    [layer release];
    draw();
}

@end

static IMP o_path, o_shading, o_glyphs;
static void s_path(O2Context_builtin *s, SEL c, O2PathDrawingMode m) { with_shadow(s, ^{ ((void (*)(id, SEL, O2PathDrawingMode)) o_path)(s, c, m); }); }
static void s_shading(O2Context_builtin *s, SEL c, id sh) { with_shadow(s, ^{ ((void (*)(id, SEL, id)) o_shading)(s, c, sh); }); }
static void s_image(O2Context_builtin *s, SEL c, O2Image *i, O2Rect r) { with_shadow(s, ^{ ((void (*)(id, SEL, O2Image *, O2Rect)) o_image)(s, c, i, r); }); }
static void s_glyphs(O2Context_builtin *s, SEL c, const O2Glyph *g, const O2Size *a, NSUInteger n) {
    with_shadow(s, ^{ ((void (*)(id, SEL, const O2Glyph *, const O2Size *, NSUInteger)) o_glyphs)(s, c, g, a, n); });
}

__attribute__((constructor)) static void clk_shadows_init(void) {
    pthread_key_create(&k_busy, NULL);
    Class b = [O2Context_builtin class], f = [O2Context_builtin_FT class];
    o_path = method_setImplementation(class_getInstanceMethod(b, @selector(drawPath:)), (IMP) s_path);
    o_shading = method_setImplementation(class_getInstanceMethod(b, @selector(drawShading:)), (IMP) s_shading);
    o_image = method_setImplementation(class_getInstanceMethod(b, @selector(drawImage:inRect:)), (IMP) s_image);
    o_glyphs = method_setImplementation(class_getInstanceMethod(f, @selector(showGlyphs:advances:count:)), (IMP) s_glyphs);
}
