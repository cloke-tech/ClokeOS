/* Zusammengesetzte Glyphen (clusterglyphs.c); Maße in Schrifteinheiten */
#pragma once
#include <ft2build.h>
#include FT_FREETYPE_H
#ifndef SHOWN
#define SHOWN __attribute__((visibility("default")))
#endif
typedef struct { int glyph, x, y; } ClkPart;
typedef struct { int n, advance, color; ClkPart part[]; } ClkCluster;   /* color: Glyphe in ClokeOSEmoji.ttf oder 0 */
SHOWN const ClkCluster *ClkClusterGet(FT_Face face, unsigned glyph);   /* NULL: gewöhnliche Glyphe */
/* Farbbild eines Emoji für em Pixel Schriftgröße: BGRA, mit Alpha multipliziert, mit free freigeben; left/top: Lage zur Grundlinie. NULL: keins da */
SHOWN unsigned char *ClkColorImage(int color, double em, int *width, int *height, int *left, int *top);
SHOWN void ClkShapeText(FT_Face face, const unsigned short *text, int len, int from, int n, unsigned long *out);
