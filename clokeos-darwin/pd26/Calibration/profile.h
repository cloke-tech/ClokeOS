// profile.h: aus Messung, Reglern und den Angaben des Bildschirms die Farbe für den Compositor machen (include/clokecolor.h)
#ifndef CALIBRATION_PROFILE_H
#define CALIBRATION_PROFILE_H

#include "chart.h"
#include "clokecolor.h"

// was der Bildschirm über sich sagt (EDID)
struct panel {
    bool colors;                        // die Grundfarben sind glaubhaft
    float red[2], green[2], blue[2];    // x, y nach CIE 1931
    int width, height;                  // seine eigene Auflösung, 0 = unbekannt
    char name[16];
};

void panel_read(struct panel *p, const uint8_t *edid, size_t length);

struct wish {
    struct response tone[3];
    bool measured;                      // sonst bleiben die Tonkurven, wie sie sind
    float warm, pink;                   // Weiß, je -1…1
    float dark;                         // Wert (0…255), ab dem man etwas sieht; darunter rückt die Kurve an
    bool primaries;                     // Farben nach den Angaben des Bildschirms umrechnen
};

#define DARK_USUAL 5.f                  // so weit unten sieht man auf einem guten Bildschirm in einem dunklen Raum etwas

void wish_color(const struct wish *w, const struct panel *p, struct cloke_color *out);
void white_gains(float warm, float pink, float gain[3]);        // größter Wert 1, lineares Licht
float primaries_share(const struct panel *p, float matrix[9]);  // Matrix sRGB → Bildschirm; zurück der Anteil, der ohne Abschneiden geht

#endif
