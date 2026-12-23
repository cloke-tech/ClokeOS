# ClokeOS: Bytefolge "Standard" wie bei Apple (siehe O2Image.m.sed), dazu die fehlenden Zielformate ARGB, RGBX, XRGB und BGRX. Ein
# CGBitmapContext mit einem dieser Formate ließ sich nicht anlegen; das übersprungene Byte wird wie auf dem Mac 255.
/^static BOOL initFunctionsForParameters\(/i\
#define CLK_WRITER(name, c0, c1, c2, c3) \\\
    static void name(O2Surface *self, int x, int y, O2argb8u *span, int length) { \\\
        uint8_t *p = self->_pixelBytes + y * self->_bytesPerRow + x * 4; \\\
        for (int i = 0; i < length; i++) { \\\
            O2argb8u s = span[i]; \\\
            *p++ = c0; \\\
            *p++ = c1; \\\
            *p++ = c2; \\\
            *p++ = c3; \\\
        } \\\
    }\
CLK_WRITER(clk_write_ARGB, s.a, s.r, s.g, s.b)\
CLK_WRITER(clk_write_RGBX, s.r, s.g, s.b, 255)\
CLK_WRITER(clk_write_XBGR, 255, s.b, s.g, s.r)\
CLK_WRITER(clk_write_XRGB, 255, s.r, s.g, s.b)\
CLK_WRITER(clk_write_BGRX, s.b, s.g, s.r, 255)\

s/^    self->_writeargb32f = O2SurfaceWrite_argb32f_to_argb8u_to_ANY; \/\/ default$/&\
    if (bitsPerComponent == 8 \&\& bitsPerPixel == 32) {\
        if ((bitmapInfo \& kO2BitmapByteOrderMask) == kO2BitmapByteOrderDefault)\
            bitmapInfo |= kO2BitmapByteOrder32Big;\
        BOOL big = (bitmapInfo \& kO2BitmapByteOrderMask) == kO2BitmapByteOrder32Big ||\
                   (bitmapInfo \& kO2BitmapByteOrderMask) == kO2BitmapByteOrder16Big;\
        if ([colorSpace type] == kO2ColorSpaceModelRGB) {\
            switch (bitmapInfo \& kO2BitmapAlphaInfoMask) {\
            case kO2ImageAlphaPremultipliedFirst:\
                if (big) {\
                    self->_writeargb8u = clk_write_ARGB;\
                    return YES;\
                }\
                break;\
            case kO2ImageAlphaNoneSkipLast:\
                self->_writeargb8u = big ? clk_write_RGBX : clk_write_XBGR;\
                return YES;\
            case kO2ImageAlphaNoneSkipFirst:\
                self->_writeargb8u = big ? clk_write_XRGB : clk_write_BGRX;\
                return YES;\
            default:\
                break;\
            }\
        }\
    }/
