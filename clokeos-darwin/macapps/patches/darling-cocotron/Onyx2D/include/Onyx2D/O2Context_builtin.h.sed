# ClokeOS: Clip-Maske (8 Bit Deckung im Bereich des Viewports), siehe O2Context_builtin.m.sed
s/^    int _vpx, _vpy, _vpwidth, _vpheight;$/&\
\
    unsigned char *_clkMask; \/* NULL: der Viewport allein genügt *\/\
    int _clkMaskX, _clkMaskY, _clkMaskW, _clkMaskH;\
    struct ClkClip *_clkClips; \/* zuletzt gebaute Masken *\//
