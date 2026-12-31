// chart.h: die Messtafel der Kalibrierung und das Lesen eines Handyfotos davon
//
// Gemessen wird ohne geeichte Kamera. Ein feines Muster, in dem jeder zweite Bildpunkt leuchtet, gibt genau die Hälfte des Lichts,
// gleich welche Tonkurve der Bildschirm hat. Daneben stehen einfarbige Felder in vier Stufen; wo sie im Foto gleich hell sind,
// geben sie dasselbe Licht. Verglichen wird nur Nachbarschaft im selben Foto und in derselben Farbe, damit fallen Belichtung, Tonkurve,
// Farbabgleich und Randabfall der Kamera heraus.
#ifndef CALIBRATION_CHART_H
#define CALIBRATION_CHART_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { CHART_CELLS = 30, CHART_LEVELS = 5 };

struct chart { int width, height, field, left, top; };      // field: Kante eines Messfelds in Bildpunkten, durch 4 teilbar

bool chart_place(struct chart *c, int width, int height);
void chart_draw(const struct chart *c, uint32_t *bgra, size_t perRow);     // perRow in Bildpunkten

// Licht über Wert für einen Farbkanal: Stützstellen in Logarithmen, aufsteigend, die letzte ist (0, 0) = volle Stärke
struct response { int count; float code[CHART_LEVELS + 1], light[CHART_LEVELS + 1]; };

float response_light(const struct response *r, float code);     // 0…255 → 0…1
float response_code(const struct response *r, float light);     // 0…1 → 0…255
void response_power(struct response *r, float gamma);           // eine reine Potenz, solange nichts gemessen ist
// eine Kurve aus Vergleichen: count Paare aus Wert und Licht
bool response_set(struct response *r, const float *code, const float *light, int count);

enum chart_result {
    CHART_GOOD,
    CHART_NOT_FOUND,        // die vier Ecken fehlen
    CHART_TOO_FAR,          // Felder zu klein
    CHART_TOO_CLOSE,        // die Kamera löst das Muster auf
    CHART_TOO_BRIGHT, CHART_TOO_DARK,
    CHART_UNSURE            // die beiden Messungen jeder Stufe passen nicht zusammen
};

struct reading {
    struct response channel[3];
    float gamma[3];         // Steigung bei halbem Licht
    float spread;           // größte Abweichung der beiden Messungen, in Stufen von 255
    float lines;            // Rest des Musters im Foto, 0 = glatt
    int field;              // Kante eines Felds im Foto
    float corner[4][2];     // Mitten der Eckmarken im Foto
};

enum chart_result chart_read(const struct chart *c, const uint8_t *rgb, int width, int height, size_t rowBytes, struct reading *out);

#endif
