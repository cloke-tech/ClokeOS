// tone.h: HDR (PQ, HLG) für den Bildschirm umrechnen, der da ist
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define TONE_WHITE 203.f        // so hell ist weißes Papier in einem HDR-Film (BT.2408); auf dem Bildschirm ist es das Weiß der Fenster

enum { TONE_PQ, TONE_HLG };

struct tone {
	int curve;                      // TONE_…
	bool ready;
	float peak, room;               // wofür die Tabellen gerechnet sind
	float light[4097];              // Code → Helligkeit, 1 = TONE_WHITE
	float squeeze[4097];            // hellster Kanal → Faktor
	float system[1025];             // nur HLG: Leuchtdichte der Szene → Faktor für den Bildschirm
	uint8_t code[8193];             // Helligkeit → sRGB
};

float tone_nits(float code);            // PQ, 0…1
float tone_code(float nits);

// peak: hellste Stelle des Films in cd/m²; room: wie viel heller als das Weiß der Fenster der Bildschirm werden kann (1 = normaler Bildschirm)
void tone_set(struct tone *t, int curve, float peak, float room);
// RGBA mit 16 Bit je Kanal (BT.2020 oder P3) → BGRA in sRGB
void tone_run(const struct tone *t, bool p3, const uint8_t *from, ptrdiff_t fromStride, uint8_t *to, ptrdiff_t toStride, int w, int h);
