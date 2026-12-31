# ClokeOS: Bilder im normalen Modus nehmen die Deckkraft ihres Paints (globale Transparenz des Kontexts, siehe O2Context_builtin.m.sed).
# Vorher blieb sie ganz unbeachtet: CGContextSetAlpha wirkte nie auf Bilder.
/^@implementation O2Paint_image$/a\
\
static inline float clk_paintAlpha(O2Paint_image *self) {\
    if (self->_mode != VG_DRAW_IMAGE_NORMAL || self->_paint == nil)\
        return 1;\
    O2argb32f p;\
    O2PaintReadSpan_largb32f_PRE(self->_paint, 0, 0, &p, 1);\
    return p.a;\
}\
static void clk_alpha8(O2Paint_image *self, O2argb8u *span, int length) {\
    int a = (int) (clk_paintAlpha(self) * 255.0f + 0.5f);\
    if (a >= 255)\
        return;\
    for (int i = 0; i < length; i++) {\
        span[i].r = (span[i].r * a + 127) / 255;\
        span[i].g = (span[i].g * a + 127) / 255;\
        span[i].b = (span[i].b * a + 127) / 255;\
        span[i].a = (span[i].a * a + 127) / 255;\
    }\
}\
static void clk_alpha32(O2Paint_image *self, O2argb32f *span, int length) {\
    float a = clk_paintAlpha(self);\
    if (a >= 0.999f)\
        return;\
    for (int i = 0; i < length; i++) {\
        span[i].r *= a;\
        span[i].g *= a;\
        span[i].b *= a;\
        span[i].a *= a;\
    }\
}
/^ONYX2D_STATIC int O2PaintRead.*largb32f_PRE\(/,/^\}$/s/^    return length;$/    clk_alpha32(self, span, length);\n&/
/^ONYX2D_STATIC int O2PaintRead.*largb8u_PRE\(/,/^\}$/s/^    return length;$/    clk_alpha8(self, span, length);\n&/
# ClokeOS: Bilder in anderer Größe über appkit/imagescale.m
/^- initWithImage: \(O2Image \*\) image$/i\
struct ClkScaler;\
extern void ClkScalerFree(struct ClkScaler *k);\
extern BOOL ClkScaleApplies(O2AffineTransform t);\
extern void ClkScaleSpan(struct ClkScaler **keep, O2Image *image, int x, int y, O2argb8u *span, int length, O2AffineTransform t, int quality);\
\
static int clkScaled8(O2Paint *selfX, int x, int y, O2argb8u *span, int length) {\
    O2Paint_image *self = (O2Paint_image *) selfX;\
    ClkScaleSpan(&self->_clkImage, self->_image, x, y, span, length, self->m_surfaceToPaintMatrix, self->_interpolationQuality);\
    if (self->_mask != NULL) {\
        O2argb8u maskSpan[length];\
        if (ClkScaleApplies(self->_surfaceToMask))\
            ClkScaleSpan(&self->_clkMask, self->_mask, x, y, maskSpan, length, self->_surfaceToMask, self->_interpolationQuality);\
        else\
            O2ImageBilinear_largb8u_PRE(self->_mask, x, y, maskSpan, length, self->_surfaceToMask);\
        O2PaintApplyMaskSpan(span, maskSpan, length);\
    }\
    clk_alpha8(self, span, length);\
    return length;\
}\
\
static int clkScaled32(O2Paint *selfX, int x, int y, O2argb32f *span, int length) {\
    O2argb8u part[length];\
    clkScaled8(selfX, x, y, part, length);\
    for (int i = 0; i < length; i++)\
        span[i].r = part[i].r / 255.0f, span[i].g = part[i].g / 255.0f, span[i].b = part[i].b / 255.0f, span[i].a = part[i].a / 255.0f;\
    return length;\
}\

s/^        case kO2InterpolationLow:$/        case 4: \/\/ kCGInterpolationMedium\
&/
s/^    _surfaceToMask = surfaceToMask;$/&\
    if (mode == VG_DRAW_IMAGE_NORMAL \&\& interpolationQuality != kO2InterpolationNone \&\& !integerTranslate \&\& !floatTranslate \&\& ClkScaleApplies(surfaceToImage)) {\
        _paint_largb8u_PRE = clkScaled8;\
        _paint_largb32f_PRE = clkScaled32;\
    }/
s/^    \[_image release\];$/&\
    [_mask release];\
    ClkScalerFree(_clkImage);\
    ClkScalerFree(_clkMask);/
