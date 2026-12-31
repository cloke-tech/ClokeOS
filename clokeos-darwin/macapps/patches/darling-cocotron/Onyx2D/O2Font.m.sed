# ClokeOS: Vorschübe großer Schriften einzeln holen (O2Font_freetype.m.sed, fetchAdvances)
s/^BOOL O2FontGetGlyphAdvances\(O2FontRef self, const O2Glyph \*glyphs, size_t count,$/extern NSInteger ClkLazyAdvance(O2Font *font, O2Glyph glyph);\
&/
s/^        if \(glyph < self->_numberOfGlyphs\)$/        if (glyph < self->_numberOfGlyphs \&\& self->_advances[glyph] == NSIntegerMin)\
            self->_advances[glyph] = ClkLazyAdvance(self, glyph);\
&/
