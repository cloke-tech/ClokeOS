1i\
#import "clkclusters.h"
# ClokeOS: Ersatzschrift nur für Zeichen suchen, die der Schrift wirklich fehlen: nicht, wenn ihr Zeichenvorrat unbekannt ist (Schrift ohne
# Unicode-Tabelle), und nicht für halbe Ersatzpaare (keine Schrift hat sie einzeln, die Suche öffnete jedes Mal alle Schriften).
s/^                        if \(\[fontCharSet characterIsMember: charToTest\] == NO\) \{$/                        if (fontCharSet != nil \&\& (charToTest \& 0xf800) != 0xd800 \&\&\
                            [fontCharSet characterIsMember: charToTest] == NO) {/
# ClokeOS: die Ersatzschrift sucht fontconfig (appkit/fontnames.m)
/^- \(NSFont \*\) _bestFontForCharacter: \(unichar\) c userFont: \(NSFont \*\) font \{$/a\
    extern NSFont *ClkSubstituteFont(UTF32Char c, BOOL emoji, NSFont *font);\
    return ClkSubstituteFont(c, NO, font);
# ClokeOS: Emoji und Zeichen, die zum vorigen gehören (appkit/clusters.m)
s/^                    unichar charToTest = chars\[i\];$/&\
                    int clk_n = ClkFixCluster(self, i + testRange.location, font);\
                    if (clk_n > 0) {\
                        i += clk_n - 1;\
                        continue;\
                    }/
