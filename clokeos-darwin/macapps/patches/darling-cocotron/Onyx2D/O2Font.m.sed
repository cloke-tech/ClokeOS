# ClokeOS: Vorschübe großer Schriften einzeln holen (O2Font_freetype.m.sed, fetchAdvances)
1i\
#include "clkcluster.h"\
extern FT_Face O2FontFreeTypeFace(void *font);
s/^BOOL O2FontGetGlyphAdvances\(O2FontRef self, const O2Glyph \*glyphs, size_t count,$/extern NSInteger ClkLazyAdvance(O2Font *font, O2Glyph glyph);\
&/
s/^        if \(glyph < self->_numberOfGlyphs\)$/        const ClkCluster *clk_c = ClkClusterGet(O2FontFreeTypeFace((void *) self), glyph);\
        if (clk_c) {\
            advances[i] = clk_c->advance;\
            continue;\
        }\
        if (glyph < self->_numberOfGlyphs \&\& self->_advances[glyph] == NSIntegerMin)\
            self->_advances[glyph] = ClkLazyAdvance(self, glyph);\
&/
