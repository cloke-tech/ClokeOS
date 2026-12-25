# ClokeOS: Rahmen wie das heutige macOS (auf dem Mac gemessen, hell und dunkel): NSLineBorder und NSBezelBorder sind eine 1 Punkt breite,
# halbdurchsichtige Linie statt Schwarz bzw. der hellen 3D-Kante (stand in Logics Projektdialog als weißer Strich um die Seitenleiste).
/^    case NSLineBorder:$/,/^        break;$/{
s/^        \[\[NSColor blackColor\] set\];$/        [[[NSColor labelColor] colorWithAlphaComponent: 0.22] set];/
s/^        NSFrameRect\(_bounds\);$/        NSFrameRectWithWidthUsingOperation(_bounds, 1, NSCompositeSourceOver);/
}
s/^        NSDrawGrayBezel\(_bounds, rect\);$/        [[NSColor separatorColor] set];\
        NSFrameRectWithWidthUsingOperation(_bounds, 1, NSCompositeSourceOver);/

# ClokeOS: mit durchscheinender Hintergrundfarbe (Quellenliste) nicht deckend, sonst zeichnet jedes Teilbild Rahmen und Farbe über das alte
/^- \(BOOL\) isOpaque \{$/,/^\}$/s/^    return _drawsBackground;$/    return _drawsBackground \&\& [[self backgroundColor] alphaComponent] >= 1;/
# Rahmen einer Quellenliste: dunkle Linie wie auf dem Mac (Logic Pros Projektauswahl), nicht die helle Trennfarbe
/^- \(void\) drawRect: \(NSRect\) rect \{$/,/^\}$/s/^        \[\[NSColor separatorColor\] set\];/        [[[self documentView] respondsToSelector: @selector(effectiveStyle)] \&\& (NSInteger) [[self documentView] performSelector: @selector(effectiveStyle)] == 3\
                ? [NSColor colorWithDeviceWhite: 0 alpha: [[[NSColor labelColor] colorUsingColorSpaceName: NSDeviceRGBColorSpace] redComponent] > 0.5 ? 0.45 : 0.1] : [NSColor separatorColor] set];/
# tile ließ die Position ohne sichtbare Rollbalken auf 0 zurückspringen; auf dem Mac scrollt der Inhalt auch ohne sie
/^    if \(!\[self has(Vertical|Horizontal)Scroller\]\)$/,/^        frame\.origin\.[xy] = 0;$/d
