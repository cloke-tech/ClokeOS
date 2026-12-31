# ClokeOS: Ersatzschrift nur für Zeichen suchen, die der Schrift wirklich fehlen: nicht, wenn ihr Zeichenvorrat unbekannt ist (Schrift ohne
# Unicode-Tabelle), und nicht für halbe Ersatzpaare (keine Schrift hat sie einzeln, die Suche öffnete jedes Mal alle Schriften).
s/^                        if \(\[fontCharSet characterIsMember: charToTest\] == NO\) \{$/                        if (fontCharSet != nil \&\& (charToTest \& 0xf800) != 0xd800 \&\&\
                            [fontCharSet characterIsMember: charToTest] == NO) {/
# ClokeOS: die Ersatzschrift sucht fontconfig (appkit/fontnames.m)
/^- \(NSFont \*\) _bestFontForCharacter: \(unichar\) c userFont: \(NSFont \*\) font \{$/a\
    extern NSFont *ClkSubstituteFont(unichar c, NSFont *font);\
    return ClkSubstituteFont(c, font);
