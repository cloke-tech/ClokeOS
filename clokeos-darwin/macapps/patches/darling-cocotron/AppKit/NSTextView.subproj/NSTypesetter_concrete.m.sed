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
# ClokeOS: Tabstopps wie bei Apple (Test tbs): gemessen ab dem Textrand (Innenabstand des Behälters), rechts-, mittig- und dezimalbündige Stopps
# rücken den Text bis zum nächsten Tabulator heran. Gibt es keinen Stopp mehr, kommt der Tabulator in die nächste Zeile, am Zeilenanfang
# erst der Text dahinter. Logic Pro setzt so die Stellen der Taktpositionen.
s/^                    CGFloat x = _scanRect\.origin\.x \+ fragmentWidth;$/                    CGFloat clkLeft = _fullLineRect.origin.x;\
                    CGFloat x = _scanRect.origin.x + fragmentWidth - clkLeft;/
s/^                                              maxLocation: NSMaxX\(_scanRect\)\];$/                                              maxLocation: NSMaxX(_scanRect) - clkLeft];/
s/^                        nextx = \[tab location\];$/                        nextx = MAX(x, [tab location] - clkTabShift(_attributedString, _string, glyphIndex + 1, tab));/
s/^                            nextx = \(\(\(NSInteger\)\(x \/ interval\)\) \+ 1\) \*$/                            nextx = MAX([[[_currentParagraphStyle tabStops] lastObject] location],\
                                        (((NSInteger)(x \/ interval)) + 1) */
s/^                                    interval;$/                                    interval);/
s/^                            nextx = x;$/                            nextx = 1e9;/
s/^                    fragmentWidth \+= nextx - x;$/                    if (nextx > NSMaxX(_scanRect) - clkLeft \&\& _scanRect.size.width < 1e6) {\
                        if (_lineRange.length > 1) {\
                            _lineRange.length--;\
                            fragmentRange.length--;\
                        }\
                        advanceScanRect = YES;\
                    } else if (nextx < 1e9)\
                        fragmentWidth += nextx - x;/
s/^static void loadGlyphAndCharacterCacheForLocation\(NSTypesetter_concrete \*self,$/extern const void *CTLineCreateWithAttributedString(const void *);\
extern double CTLineGetTypographicBounds(const void *, double *, double *, double *);\
\/* wie weit der Text hinter einem Tabulator links von seinem Stopp beginnt *\/\
static CGFloat clkTabShift(NSAttributedString *text, NSString *string, NSUInteger from, NSTextTab *tab) {\
    NSTextTabType type = [tab tabStopType];\
    if (type == NSLeftTabStopType || from >= [string length])\
        return 0;\
    NSUInteger end = from, max = [string length];\
    for (; end < max; end++) {\
        unichar c = [string characterAtIndex: end];\
        if (c == '\\t' || c == '\\n' || c == '\\r' || c == 0x2028 || c == 0x2029 || (c == '.' \&\& type == NSDecimalTabStopType))\
            break;\
    }\
    if (end == from)\
        return 0;\
    const void *line = CTLineCreateWithAttributedString([text attributedSubstringFromRange: NSMakeRange(from, end - from)]);\
    CGFloat w = CTLineGetTypographicBounds(line, NULL, NULL, NULL);\
    if (line)\
        CFRelease(line);\
    return type == NSCenterTabStopType ? w \/ 2 : w;\
}\
\
&/
# ClokeOS: Leerzeichen am Ende einer umbrochenen Zeile zählen bei rechtsbündigem und mittigem Text nicht mit (Test drw)
s/^                totalUsedWidth = NSMaxX\(usedRect\);$/&\
                if ((_alignment == NSRightTextAlignment || _alignment == NSCenterTextAlignment) \&\& !endOfString \&\& !endOfLine) {\
                    NSUInteger clkEnd = MIN(NSMaxRange(_lineRange), [_string length]), clkFrom = clkEnd;\
                    while (clkFrom > _lineRange.location \&\& [_string characterAtIndex: clkFrom - 1] == ' ')\
                        clkFrom--;\
                    if (clkFrom < clkEnd) {\
                        const void *line = CTLineCreateWithAttributedString([_attributedString attributedSubstringFromRange: NSMakeRange(clkFrom, clkEnd - clkFrom)]);\
                        totalUsedWidth -= CTLineGetTypographicBounds(line, NULL, NULL, NULL);\
                        if (line)\
                            CFRelease(line);\
                    }\
                }/
# ClokeOS: ohne Zeichen von rechts nach links keine Umordnung (NSBidiHelper.m.sed)
/^- \(void\) _updateBidiLevelsForRange: \(NSRange\) range \{$/a\
    extern BOOL ClkHasRTL(NSString *s);\
    if (_bidiLevels == NULL \&\& !ClkHasRTL([[self attributedString] string]))\
        return;
# ClokeOS: Grundrichtung des Absatzes ist die kleinste Ebene darin. Vorher galt die des ersten Zeichens: beginnt arabischer Text mit einer Zahl (Ebene 2),
# lag sie über allen anderen, und die Umordnung kam in eine Endlosschleife.
s/^        _currentParagraphBidiLevel = _bidiLevels\[paragraphRange\.location\];$/        _currentParagraphBidiLevel = 2;\
        for (NSUInteger i = paragraphRange.location; i < NSMaxRange(paragraphRange); i++)\
            _currentParagraphBidiLevel = MIN(_currentParagraphBidiLevel, _bidiLevels[i]);\
        if (_currentParagraphBidiLevel > 1)   \/* nur Ziffern *\/\
            _currentParagraphBidiLevel = 0;/
# ClokeOS: ein neues Stück bei jeder anderen Ebene, nicht nur bei gerade gegen ungerade: in "abc سلام 42!" blieben 42 (Ebene 2) und "!" (Ebene 0) zusammen
s/^            if \(\(levels\[i - range\.location\] & 1\) != \(_currentBidiLevel & 1\)\) \{$/            if (levels[i - range.location] != _currentBidiLevel) {/
