# ClokeOS: Transparenzebenen (CGContextBeginTransparencyLayer) leiteten das Zeichnen nicht um: alles ging weiter direkt ins Ziel, und am
# Ende wurde eine leere Ebene darübergelegt. Eine Einfärbung in einer Ebene (Bild zeichnen, dann mit "source-in" füllen; Logic Pros
# Spursymbole) traf so den ganzen Hintergrund. Jetzt zeichnet der Kontext bis endTransparencyLayer in eine eigene, leere Fläche gleicher
# Größe und Art; am Ende wird sie im Clip-Bereich mit dem Alpha des Grafikzustands über das Ziel gelegt (source-over; Schatten wie bisher).
s|^#import <Onyx2D/VGPath.h>$|#import <Onyx2D/VGPath.h>\n#import <objc/runtime.h>\n#include <string.h>\nstatic char clk_surface_stack;|
/^- \(void\) beginTransparencyLayerWithInfo: \(NSDictionary \*\) unused \{$/,/^\}$/c\
- (void) beginTransparencyLayerWithInfo: (NSDictionary *) unused {\
    NSMutableArray *stack = objc_getAssociatedObject(self, &clk_surface_stack);\
    if (stack == nil) {\
        stack = [NSMutableArray array];\
        objc_setAssociatedObject(self, &clk_surface_stack, stack, OBJC_ASSOCIATION_RETAIN);\
    }\
    O2Surface *layer = [self createSurfaceWithWidth: O2ImageGetWidth(_surface) height: O2ImageGetHeight(_surface)];\
    if (layer == nil)\
        return;\
    unsigned char *lb = O2SurfaceGetPixelBytes(layer);\
    if (lb)\
        memset(lb, 0, O2ImageGetBytesPerRow(layer) * O2ImageGetHeight(layer));\
    [stack addObject: _surface];\
    [_surface release];\
    _surface = layer;\
    O2ContextSaveGState(self);\
    O2GStateSetBlendMode(O2ContextCurrentGState(self), kO2BlendModeNormal);\
    [O2ContextCurrentGState(self) setShadowOffset: O2SizeZero blur: 0. color: nil];\
    O2GStateSetAlpha(O2ContextCurrentGState(self), 1.);\
}
/^- \(void\) endTransparencyLayer \{$/,/^\}$/c\
- (void) endTransparencyLayer {\
    NSMutableArray *stack = objc_getAssociatedObject(self, &clk_surface_stack);\
    if ([stack count] == 0)\
        return;\
    O2Surface *layer = _surface;\
    _surface = [[stack lastObject] retain];\
    [stack removeLastObject];\
    O2ContextRestoreGState(self);\
    O2GState *g = O2ContextCurrentGState(self);\
    extern BOOL ClkContextHasShadow(O2ContextRef c);\
    extern void ClkDrawShadowOf(O2Context_builtin *c, O2Surface *layer, float alpha);   /* appkit/shadows.m */\
    if (ClkContextHasShadow(self))\
        ClkDrawShadowOf(self, layer, O2GStateAlpha(g));\
    if (g->_blendMode != kO2BlendModeNormal) {   /* anderer Mischmodus: als Bild auftragen */\
        O2ContextSaveGState(self);\
        g = O2ContextCurrentGState(self);\
        g->_deviceSpaceTransform = O2AffineTransformMake(1, 0, 0, -1, 0, O2ImageGetHeight(_surface));\
        g->_interpolationQuality = kO2InterpolationNone;\
        [g setShadowOffset: O2SizeZero blur: 0. color: nil];\
        [self drawImage: layer inRect: O2RectMake(0, 0, O2ImageGetWidth(_surface), O2ImageGetHeight(_surface))];\
        O2ContextRestoreGState(self);\
        [layer release];\
        return;\
    }\
    /* im Clip-Bereich (Viewport) vormultipliziert über das Ziel legen; Alphakanal je nach Bytefolge vorn oder hinten */\
    O2BitmapInfo info = O2ImageGetBitmapInfo(_surface);\
    int alphaFirst = ((info & kO2BitmapAlphaInfoMask) == kO2ImageAlphaPremultipliedFirst || (info & kO2BitmapAlphaInfoMask) == kO2ImageAlphaFirst || (info & kO2BitmapAlphaInfoMask) == kO2ImageAlphaNoneSkipFirst);\
    int little = (info & kO2BitmapByteOrderMask) == kO2BitmapByteOrder32Little;\
    int ai = (alphaFirst == little) ? 3 : 0;\
    unsigned char *src = O2SurfaceGetPixelBytes(layer), *dst = O2SurfaceGetPixelBytes(_surface);\
    size_t sbpr = O2ImageGetBytesPerRow(layer), dbpr = O2ImageGetBytesPerRow(_surface);\
    int w = (int) O2ImageGetWidth(_surface), h = (int) O2ImageGetHeight(_surface);\
    int x0 = MAX(0, _vpx), y0 = MAX(0, _vpy), x1 = MIN(w, _vpx + _vpwidth), y1 = MIN(h, _vpy + _vpheight);\
    int ga = (int) (O2GStateAlpha(g) * 255.0 + 0.5);\
    if (src && dst && O2ImageGetBitsPerPixel(_surface) == 32 && O2ImageGetBitsPerPixel(layer) == 32)\
        for (int y = y0; y < y1; y++) {\
            unsigned char *s = src + y * sbpr + x0 * 4, *d = dst + y * dbpr + x0 * 4;\
            for (int x = x0; x < x1; x++, s += 4, d += 4) {\
                int gm = _clkMask ? ga * _clkMask[(size_t) (y - _clkMaskY) * _clkMaskW + (x - _clkMaskX)] / 255 : ga;\
                int sa = s[ai] * gm / 255;\
                if (sa == 0)\
                    continue;\
                int inv = 255 - sa;\
                for (int k = 0; k < 4; k++)\
                    d[k] = (unsigned char) ((s[k] * gm / 255) + (d[k] * inv + 127) / 255);\
            }\
        }\
    [layer release];\
}
# ClokeOS: Globale Transparenz (CGContextSetAlpha) gehört zum Grafikzustand und multipliziert sich in jede Farbe und jedes Bild. Cocotron
# schrieb sie stattdessen einmalig in die gerade gesetzten Farben: eine danach gesetzte Farbe war wieder deckend, und Bilder erbten das
# Alpha der Füllfarbe. Jetzt wirkt sie beim Anlegen des Paints; Bilder nehmen nur noch die globale Transparenz.
/^ONYX2D_STATIC O2Paint \*paintFromColor\(/,/^\}$/{
s/^        const O2Float \*components = O2ColorGetComponents\(color\);$/&\n        O2Float clk_ga = O2GStateAlpha(O2ContextCurrentGState(self));/
s/alpha: components\[1\]$/alpha: components[1] * clk_ga/
s/alpha: components\[3\]$/alpha: components[3] * clk_ga/
s/^( *)alpha: 1$/\1alpha: clk_ga/
}
/^- \(void\) drawImage: /,/^\}$/{
# Bildmasken malen mit der Füllfarbe; ihr Leser (imageformats.m) liefert schon die Deckung
s/^    O2GState \*gState = O2ContextCurrentGState\(self\);$/    if (O2ImageIsMask(image)) {\
        O2ContextSaveGState(self);\
        O2ContextClipToMask(self, rect, image);\
        O2ContextFillRect(self, rect);\
        O2ContextRestoreGState(self);\
        return;\
    }\
&/
/^    O2Paint \*paint =$/{
N
c\
    O2Paint *paint = [[O2Paint_color alloc] initWithGray: 1 alpha: O2GStateAlpha(gState) surfaceToPaintTransform: surfaceToPaintMatrix];
}
}
s/^@implementation O2Context_builtin$/&\n- (BOOL) supportsGlobalAlpha {\n    return YES;\n}\n/
# ClokeOS: Clip-Pfade, die keine Rechtecke sind, schnitten nur auf ihr umschließendes Rechteck zu, und CGContextClipToMask tat gar nichts: runde
# Ecken blieben eckig (Logic Pros LCD), ein Verlauf im Oval füllte das ganze Rechteck. Jetzt entsteht je Clip-Zustand eine Maske mit 8 Bit
# Deckung im Bereich des Viewports; Flächen, Bilder, Verläufe, Ebenen und Text (O2Context_builtin_FT.m.sed) werden damit multipliziert.
/^void O2DContextClipAndFillEdges\(O2Context_builtin \*self, int fillRuleMask\);$/a\
\
/* --- Clip-Maske ---------------------------------------------------------------------------------------------------------------- */\
extern void O2ClipPhaseGetMaskGeometry(O2ClipPhase *self, O2Rect *rect, O2AffineTransform *transform);\
void O2DContextFillEdgesOnSurface(O2Context_builtin *self, O2Surface *surface, O2Image *mask, O2Paint *paint, int fillRuleMask);\
\
#define CLK_CLIPS 6\
struct ClkClip {\
    NSArray *phases;\
    int x, y, w, h;\
    unsigned char *m; /* NULL: überall volle Deckung */\
    unsigned long used;\
};\
typedef struct {\
    unsigned char *m;\
    int x, y, w;\
} ClkClipTarget;\

# (Funktionen in der Klasse, damit sie an die Instanzvariablen kommen)
/^- \(void\) clipToState: \(O2ClipState \*\) clipState \{$/i\
/* Schreibt statt Farbe die Deckung (0..256) eines Clip-Pfads; surface ist hier ein ClkClipTarget */\
static void clkWriteClip(O2Surface *surface, O2Surface *mask, O2Paint *paint, int x, int y, int coverage, int length, O2BlendSpan_argb8u blend) {\
    ClkClipTarget *t = (ClkClipTarget *) (void *) surface;\
    memset(t->m + (size_t) (y - t->y) * t->w + (x - t->x), (coverage * 255 + 128) >> 8, length);\
}\
\
/* Bildmaske: Bildmasken decken, wo sie malen würden; Graustufenbilder nach ihrer Helligkeit. Außerhalb des Bildes ist nichts gedeckt. */\
static void clkRenderImageMask(O2ClipPhase *phase, ClkClipTarget *t, int h) {\
    O2Image *image = O2ClipPhaseObject(phase);\
    O2Rect r;\
    O2AffineTransform tr;\
    int iw = (int) O2ImageGetWidth(image), ih = (int) O2ImageGetHeight(image);\
    O2ClipPhaseGetMaskGeometry(phase, &r, &tr);\
    if (iw <= 0 || ih <= 0 || r.size.width == 0 || r.size.height == 0)\
        return;\
    O2argb8u *px = malloc(sizeof(O2argb8u) * iw * ih);\
    if (px == NULL)\
        return;\
    for (int y = 0; y < ih; y++) {\
        O2argb8u *direct = O2Image_read_argb8u(image, 0, y, px + (size_t) y * iw, iw);\
        if (direct != NULL)\
            memcpy(px + (size_t) y * iw, direct, sizeof(O2argb8u) * iw);\
    }\
    O2AffineTransform inv = O2AffineTransformInvert(tr);\
    for (int y = 0; y < h; y++)\
        for (int x = 0; x < t->w; x++) {\
            O2Point p = O2PointApplyAffineTransform(O2PointMake(t->x + x + 0.5, t->y + y + 0.5), inv);\
            O2Float u = (p.x - r.origin.x) / r.size.width * iw, v = (1 - (p.y - r.origin.y) / r.size.height) * ih;\
            if (u < 0 || v < 0 || u >= iw || v >= ih)\
                continue;\
            /* bilinear zwischen den Bildpunkten, am Rand festgehalten */\
            u = MAX(0, MIN(u - 0.5, iw - 1));\
            v = MAX(0, MIN(v - 0.5, ih - 1));\
            int u0 = (int) u, v0 = (int) v, u1 = MIN(u0 + 1, iw - 1), v1 = MIN(v0 + 1, ih - 1);\
            O2Float fu = u - u0, fv = v - v0;\
            O2Float g = (px[v0 * (size_t) iw + u0].g * (1 - fu) + px[v0 * (size_t) iw + u1].g * fu) * (1 - fv) +\
                        (px[v1 * (size_t) iw + u0].g * (1 - fu) + px[v1 * (size_t) iw + u1].g * fu) * fv;\
            int c = (int) (g + 0.5);\
            t->m[(size_t) y * t->w + x] = c;\
        }\
    free(px);\
}\
\
static BOOL clkPhaseIsRect(O2ClipPhase *phase) {\
    O2Rect r;\
    return O2ClipPhasePhaseType(phase) != O2ClipPhaseMask && O2PathIsRect(O2ClipPhaseObject(phase), &r);\
}\
\
static void clkBuildClip(O2Context_builtin *self, NSArray *phases) {\
    static unsigned long clock;\
    NSUInteger i, count = [phases count];\
    int w = self->_vpwidth, h = self->_vpheight;\
    BOOL need = NO;\
\
    self->_clkMask = NULL;\
    for (i = 0; i < count && !need; i++)\
        need = !clkPhaseIsRect([phases objectAtIndex: i]);\
    if (!need || w <= 0 || h <= 0)\
        return;\
    if (self->_clkClips == NULL && (self->_clkClips = calloc(CLK_CLIPS, sizeof(struct ClkClip))) == NULL)\
        return;\
\
    struct ClkClip *e = NULL, *old = self->_clkClips;\
    for (int k = 0; k < CLK_CLIPS && e == NULL; k++) {\
        struct ClkClip *c = self->_clkClips + k;\
        if (c->used < old->used)\
            old = c;\
        if (c->phases == nil || c->x != self->_vpx || c->y != self->_vpy || c->w != w || c->h != h || [c->phases count] != count)\
            continue;\
        /* Clip-Schritte sind unveränderlich und werden von Kopien des Grafikzustands geteilt: gleiche Objekte, gleiche Maske */\
        for (i = 0; i < count && [c->phases objectAtIndex: i] == [phases objectAtIndex: i]; i++)\
            ;\
        if (i == count)\
            e = c;\
    }\
    if (e == NULL) {\
        e = old;\
        [e->phases release];\
        free(e->m);\
        e->phases = [[NSArray alloc] initWithArray: phases];\
        e->x = self->_vpx, e->y = self->_vpy, e->w = w, e->h = h;\
        e->m = NULL;\
        void (*write)() = self->_writeCoverageFunction;\
        O2RasterizerSetShouldAntialias(self, YES, MAX(4, O2ContextCurrentGState(self)->_antialiasingQuality));\
        for (i = 0; i < count; i++) {\
            O2ClipPhase *phase = [phases objectAtIndex: i];\
            if (clkPhaseIsRect(phase))\
                continue; /* steckt schon im Viewport */\
            ClkClipTarget t = { calloc((size_t) w * h, 1), e->x, e->y, w };\
            if (t.m == NULL)\
                break;\
            if (O2ClipPhasePhaseType(phase) == O2ClipPhaseMask)\
                clkRenderImageMask(phase, &t, h);\
            else {\
                VGPath *path = [[VGPath alloc] initWithKGPath: O2ClipPhaseObject(phase)];\
                VGPathFill(path, O2AffineTransformIdentity, self);\
                self->_writeCoverageFunction = (void (*)()) clkWriteClip;\
                O2DContextFillEdgesOnSurface(self, (O2Surface *) (void *) &t, nil, nil,\
                                             O2ClipPhasePhaseType(phase) == O2ClipPhaseEOPath ? VG_EVEN_ODD : VG_NON_ZERO);\
                self->_writeCoverageFunction = write;\
                O2RasterizerClear(self);\
                [path release];\
            }\
            if (e->m == NULL)\
                e->m = t.m;\
            else {\
                for (size_t k = 0; k < (size_t) w * h; k++)\
                    e->m[k] = (e->m[k] * t.m[k] + 127) / 255;\
                free(t.m);\
            }\
        }\
        size_t k = 0;\
        while (e->m != NULL && k < (size_t) w * h && e->m[k] == 255)\
            k++;\
        if (e->m != NULL && k == (size_t) w * h) {\
            free(e->m);\
            e->m = NULL;\
        }\
    }\
    e->used = ++clock;\
    self->_clkMask = e->m;\
    self->_clkMaskX = e->x, self->_clkMaskY = e->y, self->_clkMaskW = w, self->_clkMaskH = h;\
}\
\
/* Eine Spanne durch die Clip-Maske schreiben: gleiche Deckung am Stück */\
static void clkWriteSpan(O2Context_builtin *self, O2Surface *surface, O2Surface *mask, O2Paint *paint, int x, int y, int coverage, int length, void (*blend)()) {\
    O2WriteCoverage_argb8u write = (O2WriteCoverage_argb8u) self->_writeCoverageFunction;\
    if (self->_clkMask == NULL) {\
        write(surface, mask, paint, x, y, coverage, length, (O2BlendSpan_argb8u) blend);\
        return;\
    }\
    int end = MIN(x + length, self->_clkMaskX + self->_clkMaskW);\
    x = MAX(x, self->_clkMaskX);\
    if (y < self->_clkMaskY || y >= self->_clkMaskY + self->_clkMaskH)\
        return;\
    const unsigned char *row = self->_clkMask + (size_t) (y - self->_clkMaskY) * self->_clkMaskW - self->_clkMaskX;\
    while (x < end) {\
        int run = x + 1, m = row[x];\
        while (run < end && row[run] == m)\
            run++;\
        int c = m == 255 ? coverage : (coverage * m + 127) / 255;\
        if (c > 0)\
            write(surface, mask, paint, x, y, c, run - x, (O2BlendSpan_argb8u) blend);\
        x = run;\
    }\
}\

/^- \(void\) dealloc \{$/a\
    if (_clkClips != NULL) {\
        for (int k = 0; k < CLK_CLIPS; k++) {\
            [_clkClips[k].phases release];\
            free(_clkClips[k].m);\
        }\
        free(_clkClips);\
    }
/^- \(void\) clipToState: /,/^\}$/s/^\}$/    clkBuildClip(self, phases);\
}/
/^void O2RasterizerSetViewport\(/,/^\}$/s/^    self->_vpx = x;$/    self->_clkMask = NULL;\
&/
/^void O2DContextFillEdgesOnSurface\(/,/^\}$/{
s/^( *)self->_writeCoverageFunction\($/\1clkWriteSpan(self,/
s/^( *)self->_writeCoverageFunction\(surface, mask, paint, node->scanx,$/\1clkWriteSpan(self, surface, mask, paint, node->scanx,/
}
# der Clip-Pfad wirkt über die Maske: Verläufe füllen immer die ganze Fläche (sonst zählte die Kantenglättung doppelt)
/^- \(void\) drawShading: /,/^\}$/s/^    switch \(O2ClipStateGetType\(clipState\)\) \{$/    switch (O2ClipStateTypeNone) {/
# Farbmischende Modi nach der PDF-Norm (appkit/blending.m)
/^    if \(self->_writeCoverage_argb8u_PRE != NULL\) \{$/i\
    extern O2BlendSpan_argb32f ClkBlendSpan(int mode, O2BlendSpan_argb32f other);\
    self->_blend_argb32f_PRE = ClkBlendSpan(blendMode, self->_blend_argb32f_PRE);
# ClokeOS: Standardgüte ist bei Apple dieselbe wie Hoch (appkit/imagescale.m)
s/^        iq = kO2InterpolationLow;$/        iq = kO2InterpolationHigh;/
