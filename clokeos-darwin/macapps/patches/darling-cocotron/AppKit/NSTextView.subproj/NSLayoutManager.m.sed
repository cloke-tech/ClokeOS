1i\
#import "clkclusters.h"
# ClokeOS: lineFragmentRectForGlyphAtIndex:effectiveRange:, locationForGlyphAtIndex: und lineFragmentUsedRectForGlyphAtIndex:effectiveRange:
# setzen wie bei Apple (und wie textContainerForGlyphAtIndex: hier) zuerst Glyphen und Layout bis zu dieser Glyphe. Ohne das lieferten sie
# direkt nach dem Aufbau eines Layouts Nullwerte: Logic Pros Zahlenfelder (+[MAKitSegmentedScrubberCell getXOffset:yOffset:…]) setzten ihre
# Ziffern an den Versatz 0, links neben ihren Clip (Transportanzeige, Inspektorwerte leer).
# Cocotrons Typesetter ruft diese Methoden selbst während des Layouts auf; dort wird nicht erneut gelayoutet (Tiefenzähler), sonst
# endlose Rekursion.
s/^@implementation NSLayoutManager$/static __thread int clk_lm_depth;\
@interface NSLayoutManager (ClkValidate)\
- (NSRange) clk_validateGlyphsAndLayoutForGlyphRange: (NSRange) glyphRange;\
@end\
static void clk_lm_validate(NSLayoutManager *lm, NSUInteger glyphIndex) {\
    if (clk_lm_depth > 0)\
        return;\
    [lm validateGlyphsAndLayoutForGlyphRange: NSMakeRange(glyphIndex, 1)];\
}\
\
@implementation NSLayoutManager/
/^- \(NSRect\) lineFragmentRectForGlyphAtIndex: \(NSUInteger\) glyphIndex$/,/^\}$/s/^(    NSGlyphFragment \*fragment =)$/    clk_lm_validate(self, glyphIndex);\
\1/
/^- \(NSPoint\) locationForGlyphAtIndex: \(NSUInteger\) glyphIndex \{$/,/^\}$/s/^(    NSGlyphFragment \*fragment = fragmentAtGlyphIndex\(self, glyphIndex, NULL\);)$/    clk_lm_validate(self, glyphIndex);\
\1/
/^- \(NSRect\) lineFragmentUsedRectForGlyphAtIndex: \(NSUInteger\) glyphIndex$/,/^\}$/s/^(    NSGlyphFragment \*fragment =)$/    clk_lm_validate(self, glyphIndex);\
\1/
# … dafür zählt jede Layout-Runde: die eigentliche Methode heißt clk_validateGlyphsAndLayoutForGlyphRange:, die alte Bezeichnung zählt mit
s/^- \(NSRange\) validateGlyphsAndLayoutForGlyphRange: \(NSRange\) glyphRange \{$/- (NSRange) validateGlyphsAndLayoutForGlyphRange: (NSRange) glyphRange {\
    clk_lm_depth++;\
    NSRange clk_r = [self clk_validateGlyphsAndLayoutForGlyphRange: glyphRange];\
    clk_lm_depth--;\
    return clk_r;\
}\
\
- (NSRange) clk_validateGlyphsAndLayoutForGlyphRange: (NSRange) glyphRange {/
# ClokeOS: lineFragmentRectForGlyphAtIndex: liefert wie bei Apple das Rechteck der ganzen Zeile (Anfang des Textbehälters, dessen Breite,
# Höhe des Fragments), nicht nur das der Glyphen: zentrierter Text "0" in 100 Punkt Breite -> {{0,0},{100,15}} (auf dem Mac nachgeprüft).
/^- \(NSRect\) lineFragmentRectForGlyphAtIndex: \(NSUInteger\) glyphIndex$/,/^\}$/s/^    return fragment->rect;$/    {\
        NSRect clk_line = fragment->rect;\
        NSTextContainer *clk_tc = fragment->container;\
        if (clk_tc != nil \&\& [clk_tc containerSize].width < 1e6) {\
            clk_line.origin.x = 0;\
            clk_line.size.width = [clk_tc containerSize].width;\
        }\
        return clk_line;\
    }/
# ClokeOS: Unterschneidung auch beim Zeichnen und beim Treffen von Zeichen: der Setzer rechnet sie über positionOfGlyph:precededByGlyph: schon ein
s/^    \[font getAdvancements: advances forGlyphs: nsglyphs count: cgGlyphsLength\];$/&\
    for (NSInteger i = 1; i < cgGlyphsLength; i++) {\
        BOOL ignore;\
        advances[i - 1].width += [font positionOfGlyph: nsglyphs[i] precededByGlyph: nsglyphs[i - 1] isNominal: \&ignore].x - advances[i].width;\
    }/
s/^                        NSSize advancement = \[font advancementForGlyph: glyph\];$/&\
                        if (i + 1 < length \&\& glyphs[i + 1] != NSControlGlyph) {\
                            BOOL ignore;\
                            advancement.width += [font positionOfGlyph: glyphs[i + 1] precededByGlyph: glyph isNominal: \&ignore].x -\
                                                 [font advancementForGlyph: glyphs[i + 1]].width;\
                        }/
# ClokeOS: die Position jeder Glyphe, nicht nur die des Laufs, zu dem sie gehört (Test tbs)
/^- \(NSPoint\) locationForGlyphAtIndex: /,/^\}$/{
s/    NSGlyphFragment \*fragment = fragmentAtGlyphIndex\(self, glyphIndex, NULL\);/    NSRange clkRun = NSMakeRange(glyphIndex, 0);\
    NSGlyphFragment *fragment = fragmentAtGlyphIndex(self, glyphIndex, \&clkRun);/
s/^    return fragment->location;$/    NSPoint clkAt = fragment->location;\
    if (clkRun.location < glyphIndex \&\& fragment->leftToRight) {\
        NSUInteger n = glyphIndex - clkRun.location + 1;\
        NSGlyph *glyphs = malloc(n * sizeof(NSGlyph)), previous = NSNullGlyph;\
        NSFont *font = [self _fontForGlyphRange: clkRun];\
        BOOL ignore;\
        n = [self getGlyphs: glyphs range: NSMakeRange(clkRun.location, n)];\
        for (NSUInteger i = 0; i < n; i++) {\
            NSGlyph glyph = glyphs[i] == NSControlGlyph ? NSNullGlyph : glyphs[i];\
            clkAt.x += [font positionOfGlyph: glyph precededByGlyph: previous isNominal: \&ignore].x;\
            previous = glyph;\
        }\
        clkAt.x -= [font advancementForGlyph: previous].width;\
        free(glyphs);\
    }\
    return clkAt;/
}
# ClokeOS: arabische Buchstaben in der Form, die ihre Nachbarn verlangen (NSBidiHelper.m.sed)
/^- \(NSUInteger\) getGlyphs: \(NSGlyph \*\) glyphs range: \(NSRange\) glyphRange \{$/,/^\}$/s/^    \[font getGlyphs: glyphs$/    ClkShapeArabic([_textStorage string], characterRange, buffer, font);\
&/
/^- \(NSUInteger\) getOrderedGlyphs: \(NSGlyph \*\) glyphs$/,/^\}$/s/^        result = \[font getGlyphs: glyphs$/        ClkShapeArabic([_textStorage string], characterRange, buffer, font);\
&/
s/^- \(NSUInteger\) getGlyphs: \(NSGlyph \*\) glyphs range: \(NSRange\) glyphRange \{$/extern void ClkShapeArabic(NSString *s, NSRange r, unichar *buf, NSFont *font);\
&/
# ClokeOS: NSBidiHelperProcessLine stellt Leerzeichen am Ende auf die Grundrichtung (Regel L1, gilt für das Zeilenende). Hier kommt aber jedes Stück einer
# Zeile einzeln an, "€ " vor einem arabischen Wort wurde nicht gedreht. Gespiegelt wird darum mit einer Kopie der Ebenen, geordnet mit den echten.
/^- \(NSUInteger\) getOrderedGlyphs: \(NSGlyph \*\) glyphs$/,/^\}$/s/^        NSBidiHelperProcessLine\(baseLevel, order, buffer, bidiLevels, true,$/        uint8_t clk_levels[glyphRange.length];\
        memcpy(clk_levels, bidiLevels, glyphRange.length);\
        NSBidiHelperProcessLine(baseLevel, NULL, buffer, clk_levels, true, characterRange.length);\
        NSBidiHelperProcessLine(baseLevel, order, NULL, bidiLevels, false,/
# ClokeOS: Hindi, Thai und Emoji formen (appkit/clusters.m)
/getGlyphs: \(NSGlyph \*\) glyphs range: \(NSRange\) glyphRange \{$/,/^\}$/s/^                   length: characterRange\.length\];$/&\
    ClkShapeGlyphs([_textStorage string], characterRange, glyphs, font);/
/^- \(NSUInteger\) getOrderedGlyphs: \(NSGlyph \*\) glyphs$/,/^\}$/s/^        \/\/ Reorder the glyph$/        ClkShapeGlyphs([_textStorage string], characterRange, glyphs, font);\
&/
