// pvpixels.h - ClokeOS: Rechnen mit Bildpunkten für die Vorschau (BGRA, dicht, Farben mit der Deckkraft malgenommen)
#ifndef PVPIXELS_H
#define PVPIXELS_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { uint8_t *px; int w, h; } pv_image;

// Regler von -1 bis 1, 0 ändert nichts; sepia und sharpness nur von 0 bis 1
typedef struct { float light, contrast, highlights, shadows, saturation, warmth, tint, sepia, sharpness; } pv_look;

// Alle liefern ein neues Bild (free) oder px = NULL, wenn der Speicher nicht reicht
pv_image pv_turn(pv_image in, int quarters);            // nach rechts
pv_image pv_flip(pv_image in, bool down);               // an der Senkrechten spiegeln, down: an der Waagerechten
pv_image pv_cut(pv_image in, int x, int y, int w, int h);
pv_image pv_scale(pv_image in, int w, int h);           // Lanczos, verkleinert ohne Treppen und Flimmern
pv_image pv_adjust(pv_image in, const pv_look *l);
bool pv_look_is_plain(const pv_look *l);
void pv_histogram(pv_image in, float bars[3][64]);      // Rot, Grün, Blau, die höchste ist 1
#endif
