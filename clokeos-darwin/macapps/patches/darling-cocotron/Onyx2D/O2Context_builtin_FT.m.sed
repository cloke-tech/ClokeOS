# ClokeOS: nach dem Zeichnen rückt die Textposition wie bei CoreGraphics um die Summe der Vorschübe vor (mit advances: deren Breiten und
# Höhen, sonst die Glyphenbreiten in Schriftgröße), entlang der Textmatrix. Onyx2D rechnete die Summe aus, setzte sie aber nicht: Logic Pros
# Transportanzeige zeichnet "00" (gedimmt) und "1" nacheinander ab der jeweils aktuellen Textposition, beide landeten übereinander.
s/^    total = \(total \/ O2FontGetUnitsPerEm\(font\)\) \* gState->_pointSize;$/    total = 0;\
    for (i = 0; i < count; i++)\
        total += ClkFaceAdvance(face, glyphs[i], gState->_pointSize);\
    {\
        O2Float clk_dx = total, clk_dy = 0;\
        if (advances != NULL) {\
            clk_dx = 0;\
            for (i = 0; i < count; i++) {\
                clk_dx += advances[i].width;\
                clk_dy += advances[i].height;\
            }\
        }\
        _textMatrix.tx += clk_dx * _textMatrix.a + clk_dy * _textMatrix.c;\
        _textMatrix.ty += clk_dx * _textMatrix.b + clk_dy * _textMatrix.d;\
    }/
# ClokeOS: Die Deckung (0..255) wurde mit 256 verrechnet und beide Hälften getrennt abgerundet. Selbst Deckend auf Deckend ergab 254, und jedes
# erneute Zeichnen derselben Beschriftung nahm allen Kanälen samt Alpha wieder 1 weg: oft neu gezeichnete Texte wurden durchsichtig (Logic Pro:
# "Version 12.3", "Q-Swing:"). Jetzt eine gemeinsame, gerundete Teilung durch 255; gleiche Werte bleiben exakt gleich.
/^static void applyCoverageToSpan_lRGBA8888_PRE\(/,/^\}$/c\
#define CLK_COV(s, d, c) (((unsigned) (s) * (c) + (unsigned) (d) * (255 - (c)) + 127) / 255)\
static void applyCoverageToSpan_lRGBA8888_PRE(O2argb8u *dst,\
                                              unsigned char *coverageSpan,\
                                              O2argb8u *src, int length)\
{\
    for (int i = 0; i < length; i++, src++, dst++) {\
        unsigned c = coverageSpan[i];\
        if (c == 0)\
            continue;\
        dst->r = CLK_COV(src->r, dst->r, c);\
        dst->g = CLK_COV(src->g, dst->g, c);\
        dst->b = CLK_COV(src->b, dst->b, c);\
        dst->a = CLK_COV(src->a, dst->a, c);\
    }\
}
# ClokeOS: Der Text nahm den Mischmodus, den die letzte Füllung hinterließ. Für deckende Füllungen stellt O2ContextSetupPaintAndBlendMode auf
# "Kopieren" um; halbdurchsichtige Schrift danach ersetzte den Grund samt Alpha und stanzte Löcher ins Fenster (Hintergrundbild schien durch).
# Modi ohne 8-Bit-Mischer (Multiplizieren usw.) fallen für Text auf Normal zurück.
/^static O2Paint \*paintFromColor\(/i\
extern void O2ContextSetupPaintAndBlendMode(O2Context_builtin *self, O2PaintRef paint, O2BlendMode blendMode);\

s/^    O2Paint \*paint = paintFromColor\(gState->_fillColor\);$/    O2Paint *paint = paintFromColor(gState->_fillColor, O2GStateAlpha(gState));\
    O2ContextSetupPaintAndBlendMode(self, paint, gState->_blendMode);\
    if (self->_blend_argb8u_PRE == NULL)\
        O2ContextSetupPaintAndBlendMode(self, paint, kO2BlendModeNormal);/
# ClokeOS: globale Transparenz (CGContextSetAlpha) auch für Text, siehe O2Context_builtin.m.sed
/^static O2Paint \*paintFromColor\(/,/^\}$/{
s/\(O2ColorRef color\)/(O2ColorRef color, O2Float clk_ga)/
s/alpha: components\[1\]$/alpha: components[1] * clk_ga/
s/alpha: components\[3\]$/alpha: components[3] * clk_ga/
s/^( *)alpha: 1$/\1alpha: clk_ga/
}
# ClokeOS: Clip-Maske (siehe O2Context_builtin.m.sed) auch für Text
/^static void renderFreeTypeBitmap\(/,/^\}$/{
s/^    O2argb8u \*srcBuffer = .*$/&\
    unsigned char *clipped = self->_clkMask ? __builtin_alloca(renderWidth) : NULL;/
s/^        O2argb8u \*src = srcBuffer;$/        if (clipped != NULL) {\
            const unsigned char *m = self->_clkMask + (curY - self->_clkMaskY) * self->_clkMaskW + (curX - self->_clkMaskX);\
            for (NSInteger i = 0; i < renderWidth; i++)\
                clipped[i] = (coverage[i] * m[i] + 127) \/ 255;\
            coverage = clipped;\
        }\
&/
}
# ClokeOS: CGContextShowGlyphsWithAdvances setzte die Glyphen trotzdem nach ihrer eigenen Breite. Mit advances gelten deren Abstände (im
# Textsystem, also durch Textmatrix und CTM); gezeichnet wird auf Viertelbildpunkte genau.
/^- \(void\) showGlyphs: /,/^\}$/{
s/^    \/\/ FIXME: use advances if not NULL$//
s/^                             point\.x \+ slot->bitmap_left,$/                             floor(clk_x) + slot->bitmap_left,/
s/^                             point\.y - slot->bitmap_top, paint\);$/                             (advances || clk_c ? floor(clk_p.y + 0.5) : clk_p.y) - slot->bitmap_top, paint);\
        }/
s/^        point\.x \+= slot->advance\.x >> 6;$/        if (advances != NULL) {\
            point.x += advances[i].width * Trm.a + advances[i].height * Trm.c;\
            point.y += advances[i].width * Trm.b + advances[i].height * Trm.d;\
        } else\
            point.x += ClkFaceAdvance(face, glyphs[i], O2GStatePointSize(gState)) * Trm.a;/
# ClokeOS: Glyphen auf Viertelbildpunkte genau gesetzt (Breiten sind Bruchteile, siehe appkit\/sysfontmetrics.m); Systemschrift mittig in Apples Breite
s/^        ftError = FT_Render_Glyph\(face->glyph, FT_RENDER_MODE_NORMAL\);$/        O2Float clk_x = floor((clk_p.x + ClkFaceShift(face, glyphs[i], O2GStatePointSize(gState)) * Trm.a) * 4 + 0.5) \/ 4;\
        O2Float clk_fx = clk_x - floor(clk_x);\
        if (slot->format != FT_GLYPH_FORMAT_OUTLINE)\
            clk_x = floor(clk_x + 0.5);\
        else if (clk_fx > 0)\
            FT_Outline_Translate(\&slot->outline, clk_fx * 64, 0);\
&/
}
s/^@implementation O2Context_builtin_FT$/extern double ClkFaceAdvance(FT_Face face, unsigned glyph, double size);\
extern double ClkFaceShift(FT_Face face, unsigned glyph, double size);\
extern double ClkFaceScale(FT_Face face);\
\
&/
s/^#import <Onyx2D\/O2Context_builtin_FT\.h>$/&\
#include <ft2build.h>\
#include FT_OUTLINE_H/
# ClokeOS: Systemschrift in Apples Versalhöhe
s/^                 FT_Set_Char_Size\(face, 0, fontSize\.height \* 64, 72\.0, 72\.0\)\)\) \{$/                 FT_Set_Char_Size(face, 0, fontSize.height * ClkFaceScale(face) * 64, 72.0, 72.0))) {/
# ClokeOS: zusammengesetzte Glyphen (appkit/clusterglyphs.c) Teil für Teil zeichnen
1i\
#include "clkcluster.h"
s/^        ftError = FT_Load_Glyph\(face, glyphs\[i\], FT_LOAD_DEFAULT\);$/        const ClkCluster *clk_c = ClkClusterGet(face, glyphs[i]);\
        O2Float clk_u = face->units_per_EM ? O2GStatePointSize(gState) \/ face->units_per_EM : 0;\
        for (int clk_k = 0; clk_k < (clk_c ? clk_c->n : 1); clk_k++) {\
        NSPoint clk_p = point;\
        if (clk_c) {\
            clk_p.x += clk_c->part[clk_k].x * clk_u * Trm.a + clk_c->part[clk_k].y * clk_u * Trm.c;\
            clk_p.y += clk_c->part[clk_k].x * clk_u * Trm.b + clk_c->part[clk_k].y * clk_u * Trm.d;\
        }\
        if (clk_c \&\& clk_c->color) {\
            int w, h, left, top;\
            unsigned char *bits = ClkColorImage(clk_c->color, fontSize.height, \&w, \&h, \&left, \&top);\
            if (bits != NULL) {\
                clkRenderColor(self, _surface, (O2argb8u *) bits, w, h, floor(point.x + 0.5) + left, floor(point.y + 0.5) - top, O2ColorGetAlpha(gState->_fillColor) * O2GStateAlpha(gState));\
                free(bits);\
                break;\
            }\
        }\
        ftError = FT_Load_Glyph(face, clk_c ? clk_c->part[clk_k].glyph : glyphs[i], FT_LOAD_DEFAULT);\
        if (clk_turned \&\& ftError == 0 \&\& slot->format == FT_GLYPH_FORMAT_OUTLINE)\
            FT_Outline_Transform(\&slot->outline, \&clk_turn);/
# ClokeOS: Glyphen folgen Spiegelung, Drehung und Verzerrung aus Textmatrix und CTM wie bei Apple. Cocotron malte sie immer aufrecht in den Speicher;
# Programme, die in einen Puffer zeichnen und ihn gespiegelt ausgeben (Logic Pros Ultrabeat), hatten ihren Text auf dem Kopf.
s/^    FT_GlyphSlot slot = face->glyph;$/&\
    BOOL clk_turned = scaleY > 0 \&\& !(fabs(Trm.b) < 1e-4 * scaleY \&\& fabs(Trm.c) < 1e-4 * scaleY \&\& Trm.d < 0 \&\& fabs(Trm.a + Trm.d) < 0.01 * scaleY);\
    FT_Matrix clk_turn = {0};\
    if (clk_turned)\
        clk_turn = (FT_Matrix) {(FT_Fixed) (Trm.a \/ scaleY * 65536), (FT_Fixed) (Trm.c \/ scaleY * 65536),\
                (FT_Fixed) (-Trm.b \/ scaleY * 65536), (FT_Fixed) (-Trm.d \/ scaleY * 65536)};/
# Farbiges Emoji über die Fläche legen, mit Clip-Maske und Deckkraft der Schriftfarbe
/^- \(void\) showGlyphs: \(const O2Glyph \*\) glyphs$/i\
static void clkRenderColor(O2Context_builtin_FT *self, O2Surface *surface, const O2argb8u *bits, NSInteger w, NSInteger h, NSInteger x, NSInteger y, O2Float alpha) {\
    NSInteger x0 = MAX(x, self->_vpx), x1 = MIN(x + w, self->_vpx + self->_vpwidth);\
    NSInteger y0 = MAX(y, self->_vpy), y1 = MIN(y + h, self->_vpy + self->_vpheight);\
    if (x0 >= x1 || y0 >= y1) return;\
    O2argb8u buffer[x1 - x0];\
    int all = alpha * 255 + 0.5;\
    for (NSInteger j = y0; j < y1; j++) {\
        O2argb8u *direct = surface->_read_argb8u(surface, x0, j, buffer, x1 - x0), *d = direct ? direct : buffer;\
        const O2argb8u *s = bits + (j - y) * w + (x0 - x);\
        const unsigned char *m = self->_clkMask ? self->_clkMask + (j - self->_clkMaskY) * self->_clkMaskW + (x0 - self->_clkMaskX) : NULL;\
        for (NSInteger i = 0; i < x1 - x0; i++) {\
            int c = m ? (all * m[i] + 127) / 255 : all, rest = 255 - (s[i].a * c + 127) / 255;\
            d[i].r = (s[i].r * c + d[i].r * rest + 127) / 255;\
            d[i].g = (s[i].g * c + d[i].g * rest + 127) / 255;\
            d[i].b = (s[i].b * c + d[i].b * rest + 127) / 255;\
            d[i].a = (s[i].a * c + d[i].a * rest + 127) / 255;\
        }\
        if (direct == NULL) O2SurfaceWriteSpan_argb8u_PRE(surface, x0, j, buffer, x1 - x0);\
    }\
}\

