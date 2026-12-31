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
s/^                             point\.y - slot->bitmap_top, paint\);$/                             (advances ? floor(point.y + 0.5) : point.y) - slot->bitmap_top, paint);/
s/^        point\.x \+= slot->advance\.x >> 6;$/        if (advances != NULL) {\
            point.x += advances[i].width * Trm.a + advances[i].height * Trm.c;\
            point.y += advances[i].width * Trm.b + advances[i].height * Trm.d;\
        } else\
            point.x += ClkFaceAdvance(face, glyphs[i], O2GStatePointSize(gState)) * Trm.a;/
# ClokeOS: Glyphen auf Viertelbildpunkte genau gesetzt (Breiten sind Bruchteile, siehe appkit\/sysfontmetrics.m); Systemschrift mittig in Apples Breite
s/^        ftError = FT_Render_Glyph\(face->glyph, FT_RENDER_MODE_NORMAL\);$/        O2Float clk_x = floor((point.x + ClkFaceShift(face, glyphs[i], O2GStatePointSize(gState)) * Trm.a) * 4 + 0.5) \/ 4;\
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
