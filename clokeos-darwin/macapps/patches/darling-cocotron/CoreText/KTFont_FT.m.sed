# ClokeOS: zusammengesetzte Glyphen (appkit/clusterglyphs.c)
1i\
#include "clkcluster.h"
# ClokeOS: Umrisse von Glyphen (FreeType-Metriken, 26.6-Festkomma, y nach oben wie bei CoreGraphics) für CTFontGetBoundingRectsForGlyphs;
# boundingRect (Rechteck um alle Glyphen) war nur in der abstrakten Klasse da und warf eine Ausnahme (-[NSFont boundingRectForFont])
/^- \(void\) getAdvancements: \(CGSize \*\) advancements$/i\
- (CGRect) boundingRect {\
    FT_Face face = [(O2Font_freetype *) _font face];\
    CGFloat k = _size / face->units_per_EM;\
    return CGRectMake(face->bbox.xMin * k, face->bbox.yMin * k, (face->bbox.xMax - face->bbox.xMin) * k, (face->bbox.yMax - face->bbox.yMin) * k);\
}\
\
- (void) getBoundingRects: (CGRect *) rects forGlyphs: (const CGGlyph *) glyphs count: (NSUInteger) count {\
    O2Font_freetype *o2Font = (O2Font_freetype *) _font;\
    FT_Face face = [o2Font face];\
    FT_Set_Char_Size(face, 0, _size * ClkFaceScale(face) * 64, 72, 72);\
    for (NSUInteger i = 0; i < count; i++) {\
        if (ClkClusterGet(face, glyphs[i])) {\
            CGFloat k = _size / face->units_per_EM;\
            rects[i] = CGRectMake(0, face->descender * k, ClkFaceAdvance(face, glyphs[i], _size), (face->ascender - face->descender) * k);\
            continue;\
        }\
        if (FT_Load_Glyph(face, glyphs[i], FT_LOAD_DEFAULT | FT_LOAD_NO_BITMAP) != 0) {\
            rects[i] = CGRectZero;\
            continue;\
        }\
        FT_Glyph_Metrics *m = \&face->glyph->metrics;\
        rects[i] = CGRectMake(m->horiBearingX / 64.0 + ClkFaceShift(face, glyphs[i], _size), (m->horiBearingY - m->height) / 64.0, m->width / 64.0, m->height / 64.0);\
    }\
}\

# ClokeOS: Breiten als Bruchteile, für die Systemschrift Apples Werte samt Unterschneidung (appkit/sysfontmetrics.m). FreeType rundete jede Breite
# auf ganze Bildpunkte (und die Schriftgröße auf ganze Punkte)
s/^@implementation KTFont_FT$/extern double ClkFaceAdvance(FT_Face face, unsigned glyph, double size);\
extern double ClkFaceKern(FT_Face face, unsigned left, unsigned right, double size);\
extern double ClkFaceShift(FT_Face face, unsigned glyph, double size);\
extern double ClkFaceScale(FT_Face face);\
\
&/
/^- \(void\) getAdvancements: \(CGSize \*\) advancements$/,/^\}$/{
/^    FT_Set_Pixel_Sizes\(face, _size, _size\);$/d
/^        FT_Load_Glyph\(face, glyphs\[i\], FT_LOAD_DEFAULT\);$/d
s/^        advancements\[i\] = CGSizeMake\(face->glyph->advance\.x \/ \(O2Float\)\(2 << 5\),$/        advancements[i] = CGSizeMake(ClkFaceAdvance(face, glyphs[i], _size), 0);/
/^ *face->glyph->advance\.y \/ \(O2Float\)\(2 << 5\)\);$/d
}
/^- \(CGPoint\) positionOfGlyph: \(CGGlyph\) current$/,/^\}$/{
/^    FT_Set_Pixel_Sizes\(face, _size, _size\);$/d
/^    FT_Load_Glyph\(face, current, FT_LOAD_DEFAULT\);$/d
s/^    return NSMakePoint\(face->glyph->advance\.x \/ \(O2Float\)\(2 << 5\),$/    return NSMakePoint(ClkFaceAdvance(face, current, _size) + (previous ? ClkFaceKern(face, previous, current, _size) : 0), 0);/
/^ *face->glyph->advance\.y \/ \(O2Float\)\(2 << 5\)\);$/d
}
# Zeilenhöhe der Schrift
/^- \(CGPoint\) positionOfGlyph: \(CGGlyph\) current$/i\
/* Höhe einer Textzeile, am Mac nachgemessen: Ober- und Unterlänge einzeln gerundet; bei der Systemschrift unter 24 pt die Unterlänge aufgerundet */\
- (CGFloat) clkTextLineHeight {\
    CGFloat d = [self descender];\
    d = d < 0 ? -d : d;\
    return round([self ascender]) + (ClkFaceScale([(O2Font_freetype *) _font face]) != 1 \&\& _size < 24 ? ceil(d) : round(d)) + round([self leading]);\
}\

