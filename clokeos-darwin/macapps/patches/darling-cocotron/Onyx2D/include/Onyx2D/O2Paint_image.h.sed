# ClokeOS: Zwischenspeicher des Skalierers (appkit/imagescale.m) für Bild und Maske
s/^    O2AffineTransform _surfaceToMask;$/&\
    struct ClkScaler *_clkImage, *_clkMask;/
