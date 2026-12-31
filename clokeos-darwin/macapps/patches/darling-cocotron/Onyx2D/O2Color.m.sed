# ClokeOS: CMYK nach RGB mit den am Mac gemessenen Druckfarben (appkit/imageformats.m) statt (1-c)(1-k)
/^        \/\/ CMYK to CMY to RGB$/,/^#else$/{
/^#else$/!d
i\
        float clkIn[4] = {components[0], components[1], components[2], components[3]}, clkOut[3];\
        extern void ClkCMYKToRGB(const float *cmyk, float *rgb);\
        ClkCMYKToRGB(clkIn, clkOut);\
        rgbComponents[0] = clkOut[0], rgbComponents[1] = clkOut[1], rgbComponents[2] = clkOut[2], rgbComponents[3] = components[4];
}
