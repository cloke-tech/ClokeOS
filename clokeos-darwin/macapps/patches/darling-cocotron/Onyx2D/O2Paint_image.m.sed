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
