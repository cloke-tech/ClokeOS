# ClokeOS: die erste Zeile eines Textbehälters wird wie bei Apple auch dann gesetzt, wenn sie höher ist als der Behälter (sie wird
# beim Zeichnen nur beschnitten). Vorher gab es 0 Glyphen: Logic Pros LCD-Beschriftungen (BAR, BEAT, TEMPO) in 12 Punkt hohen
# Rechtecken und jedes drawInRect: mit knapper Höhe blieben leer.
s/^    if \(_scanRect\.size\.height < wantedHeight\) \{$/    if (_scanRect.size.height > 0 \&\& _scanRect.size.height < wantedHeight \&\& proposedRect.origin.y <= 0 \&\&\
        [_glyphRangesInLine count] == 0)\
        _scanRect.size.height = wantedHeight;\
&/
# ClokeOS: Der Absatzstil gilt wie bei Apple für den ganzen Absatz und kommt vom ersten Zeichen (Test attt); vorher zählte der letzte Abschnitt der
# Zeile: mittige Texte aus zwei Schriften, von denen nur die erste einen Absatzstil hat, standen links (Logic Pros Tonart im LCD).
s/^    _alignment = \[_currentParagraphStyle alignment\];$/    if (characterIndex > 0 \&\& characterIndex < [_string length] \&\& [_string characterAtIndex: characterIndex - 1] != '\\n') {\
        NSUInteger clk_start = [_string paragraphRangeForRange: NSMakeRange(characterIndex, 0)].location;\
        if (clk_start < characterIndex) {\
            NSParagraphStyle *clk_style = [_attributedString attribute: NSParagraphStyleAttributeName atIndex: clk_start effectiveRange: NULL];\
            _currentParagraphStyle = clk_style ? clk_style : [NSParagraphStyle defaultParagraphStyle];\
        }\
    }\
&/
# ClokeOS: Grundlinie und Zeilenhöhe wie am Mac gemessen (Test swh)
s/^        _fontAscender = ceilf\(\[_font ascender\]\);$/        _fontAscender = roundf([_font ascender]);/
s/^        _fontDefaultLineHeight = ceilf\(\[_font defaultLineHeightForFont\]\);$/        _fontDefaultLineHeight = [_font clkTextLineHeight];/
s/^@implementation NSTypesetter_concrete$/@interface NSFont (ClkLineHeight)\
- (CGFloat) clkTextLineHeight;\
@end\
\
&/
