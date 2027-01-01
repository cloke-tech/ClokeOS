# ClokeOS: wie bei Apple liefert ein NULL-Bild NULL statt eines Absturzes (Logic Pro gibt ein fehlendes @2x-Bild weiter)
s/^(O2ImageRef O2ImageCreateWithImageInRect\(O2ImageRef self, O2Rect rect\) \{)$/\1\n    if (self == NULL)\n        return NULL;/
# ClokeOS: "Standard" als Bytefolge heißt bei Apple für 8 Bit je Farbe die Reihenfolge im Speicher (RGBA/ARGB), nicht die der Maschine. Hier galt
# es auf x86/arm64 als "little": Bitmaps aus NSBitmapImageRep wurden als ABGR gelesen und geschrieben (Blau wurde zu Gelb mit Deckung 0).
/^    if \(\(bitmapInfo & kO2BitmapByteOrderMask\) == kO2BitmapByteOrderDefault\) \{$/i\
    if ((bitmapInfo \& kO2BitmapByteOrderMask) == kO2BitmapByteOrderDefault \&\& bitsPerComponent == 8)\
        bitmapInfo |= kO2BitmapByteOrder32Big;
# ... und ARGB mit Deckung vorn war gar nicht lesbar
/^            case kO2ImageAlphaPremultipliedFirst:$/,/^                break;$/s/^                    self->_read_argb8u = O2ImageRead_BGRA8888_to_argb8u;$/&\
                    return YES;\
\
                case kO2BitmapByteOrder16Big:\
                case kO2BitmapByteOrder32Big:\
                    self->_read_argb8u = clk_read_ARGB8888;/
/^ONYX2D_STATIC BOOL initFunctionsForRGBColorSpace\(/i\
ONYX2D_STATIC_INLINE const void *scanlineAtY(O2Image *self, int y);\
static O2argb8u *clk_read_ARGB8888(O2Image *self, int x, int y, O2argb8u *span, int length) {\
    const uint8_t *p = scanlineAtY(self, y);\
    if (p == NULL)\
        return NULL;\
    p += x * 4;\
    for (int i = 0; i < length; i++, p += 4) {\
        span[i].a = p[0];\
        span[i].r = p[1];\
        span[i].g = p[2];\
        span[i].b = p[3];\
    }\
    return NULL;\
}\

# ClokeOS: alle übrigen Pixelformate, Decode-Tabellen, Bildmasken und Maskierungsfarben: appkit/imageformats.m
/^@implementation O2Image$/i\
@interface O2Image (ClkFormats)\
- (BOOL) _clkSetupDecode: (const O2Float *) decode known: (BOOL) ok;\
@end\
O2ImageRef ClkImageCopyRect(O2ImageRef image, O2Rect rect);\

/^    if \(!initFunctionsForParameters\(self, bitsPerComponent, bitsPerPixel,$/,/colorSpace, bitmapInfo\)\) \{$/{
s/^    if \(!initFunctionsForParameters\(self, bitsPerComponent, bitsPerPixel,$/    if (![self _clkSetupDecode: decode known: initFunctionsForParameters(self, bitsPerComponent, bitsPerPixel,/
s/colorSpace, bitmapInfo\)\) \{$/colorSpace, bitmapInfo)]) {/
}
s/^    _isMask = YES;$/&\
    [self _clkSetupDecode: NULL known: YES];/
s/^        NSZoneFree\(NULL, _decode\);$/&\
    if (_clkKey != NULL)\
        NSZoneFree(NULL, _clkKey);/
/^- \(O2Image \*\) copyWithColorSpace: /,/^\}$/d
/^- copyWithMask: \(O2Image \*\) image \{$/,/^\}$/d
/^- copyWithMaskingColors: /,/^\}$/d
/^O2ImageRef O2ImageCreateWithImageInRect\(/,/^\}$/{
/^    rect = O2RectIntegral\(rect\);$/,/^    return result;$/c\
    return ClkImageCopyRect(self, rect);
}
