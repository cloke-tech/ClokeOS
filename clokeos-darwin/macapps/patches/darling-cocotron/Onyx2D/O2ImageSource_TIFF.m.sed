# ClokeOS: Bilder ohne Alphakanal auch so melden (hasAlpha, CGImageGetAlphaInfo), wie bei Apple
s/^@implementation O2ImageSource_TIFF$/@interface O2TIFFImageDirectory (Clk)\
- (BOOL) _clkHasAlpha;\
@end\
\
&/
s/^( *)kO2ImageAlphaPremultipliedLast$/\1([directory _clkHasAlpha] ? kO2ImageAlphaPremultipliedLast : kO2ImageAlphaNoneSkipLast)/
