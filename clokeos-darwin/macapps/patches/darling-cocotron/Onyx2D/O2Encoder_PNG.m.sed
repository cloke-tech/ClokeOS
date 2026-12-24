# ClokeOS: PNG hat RGBA in Speicherfolge ohne eingerechnete Deckung. Der Encoder reichte die Bildzeilen unverändert durch und tauschte bei der
# Bytefolge "Standard" Rot und Blau (representationUsingType:, CGImageDestination); halb durchsichtige Punkte wurden zu dunkel. Jetzt werden
# die Zeilen mit den Lesefunktionen des Bildes umgerechnet, das gilt für jedes Pixelformat.
/^#ifdef LIBPNG_PRESENT$/,/^#else$/{
s/^    int bpr = O2ImageGetBytesPerRow\(image\);$/    size_t bpr = width * 4;\
    O2argb8u *clk_span = malloc(MAX(1, width) * sizeof(O2argb8u));\
    uint8_t *clk_rows = calloc(MAX(1, height), MAX(1, bpr));\
    BOOL clk_pre = NO;\
    switch (O2ImageGetBitmapInfo(image) \& kO2BitmapAlphaInfoMask) {\
    case kO2ImageAlphaPremultipliedFirst: case kO2ImageAlphaPremultipliedLast: clk_pre = YES;\
    }\
    BOOL clk_opaque = O2ImageGetAlphaInfo(image) == kO2ImageAlphaNone || O2ImageGetAlphaInfo(image) == kO2ImageAlphaNoneSkipFirst ||\
                      O2ImageGetAlphaInfo(image) == kO2ImageAlphaNoneSkipLast;\
    for (int y = 0; y < height; y++) {\
        O2argb8u *s = O2Image_read_argb8u(image, 0, y, clk_span, width) ?: clk_span;\
        uint8_t *d = clk_rows + y * bpr;\
        for (int x = 0; x < width; x++, d += 4) {\
            unsigned a = clk_opaque ? 255 : s[x].a, r = s[x].r, g = s[x].g, b = s[x].b;\
            if (clk_pre \&\& a \&\& a < 255) r = MIN(255, (r * 255 + a \/ 2) \/ a), g = MIN(255, (g * 255 + a \/ 2) \/ a), b = MIN(255, (b * 255 + a \/ 2) \/ a);\
            d[0] = r, d[1] = g, d[2] = b, d[3] = a;\
        }\
    }\
    free(clk_span);/
s/^    const uint8_t \*bytes = \[image directBytes\];$/    const uint8_t *bytes = clk_rows;/
s/^        switch \(O2ImageGetBitmapInfo\(image\) & kO2BitmapAlphaInfoMask\) \{$/        switch (-1) {/
s/^    switch \(O2ImageGetBitmapInfo\(image\) & kO2BitmapByteOrderMask\) \{$/    switch (kO2BitmapByteOrder32Big) {/
s/^    free\(row_pointers\);$/&\
    free(clk_rows);/
}
