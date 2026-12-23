# ClokeOS: Titel im Tabellenkopf senkrecht mittig (der feste Abstand von 2,5 pt passte nur zu Cocotrons 17 pt hohem Kopf)
/^- \(NSRect\) titleRectForBounds: \(NSRect\) rect \{$/,/^\}$/s/^    rect.origin.y \+= 2.5;$/    CGFloat clk_h = [[self attributedStringValue] size].height;\
    if (clk_h > 0 \&\& clk_h < rect.size.height) {\
        rect.origin.y += floor((rect.size.height - clk_h) \/ 2);\
        rect.size.height = clk_h;\
    }/
