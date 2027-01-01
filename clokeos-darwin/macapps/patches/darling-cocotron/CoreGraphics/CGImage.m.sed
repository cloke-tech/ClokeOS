# ClokeOS: ungültige Angaben ergeben NULL wie bei Apple (appkit/imageformats.m, Test cgi)
/^CGImageRef CGImageCreate\(size_t width/i\
extern BOOL ClkImageParametersValid(size_t w, size_t h, size_t bpc, size_t bpp, size_t bpr, O2ColorSpaceRef cs, O2BitmapInfo info, id provider);\

/^CGImageRef CGImageCreate\(size_t width/,/^\}$/s/^\{$/{\
    if (!ClkImageParametersValid(width, height, bitsPerComponent, bitsPerPixel, bytesPerRow, (O2ColorSpaceRef) colorSpace, bitmapInfo, (id) dataProvider))\
        return NULL;/
s/^    return \(CGColorSpaceRef\)O2ImageGetColorSpace\(/    if (O2ImageIsMask((O2ImageRef) self))\
        return NULL;\
&/
