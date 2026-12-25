# ClokeOS: vollständige Umrechnung zwischen Grau, RGB und CMYK (macapps/appkit/modern.m, ClkConvertColor); Darling
# lieferte für viele Paare nil, z. B. für jede sRGB-Farbe nach kalibriertem RGB.
s/^@implementation NSColor_CGColor.*$/NSColor *ClkConvertColor(CGColorRef ref, NSString *dst);\n&/
s/^    \/\/ Most of these are crude$/    NSColor *clk = ClkConvertColor(_colorRef, otherSpaceName);\n    if (clk != nil)\n        return clk;\n\n&/
# ClokeOS: das Musterbild gehört dem CGPattern (dessen releaseInfo gibt es frei). Die zweite Freigabe hier nahm Logic Pro die zwischengespeicherten Bilder weg.
s/^    \[_pattern release\];$/    _pattern = nil;/
