#ifndef SWC_COLOR_STAGE_H
#define SWC_COLOR_STAGE_H

/* ClokeOS: die letzte Farbstufe vor jedem Bildschirm, siehe color_stage.c */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct wld_color_stage;

void color_initialize(void);
// NULL: das Bild geht unverändert hinaus
const struct wld_color_stage *color_stage(int display);
// Bildpunkte einer Zeile an Ort und Stelle, x und y für das feine Raster
void color_row(int display, uint32_t *pixels, int count, int x, int y);
// das Zeigerbild, dessen Farben schon mit der Deckkraft malgenommen sind
void color_cursor(int display, uint32_t *pixels, size_t count);
// die Bildspeicher des ersten Bildschirms sind neu, siehe color_stage.c
void color_pictures_changed(void);
// hinter den Nummern steckt vielleicht ein anderer Bildschirm
void color_displays_changed(void);

#endif
