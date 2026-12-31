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
	float steps;                    // Stufen je Blende, siehe glow
	float light[4097];              // Code → Helligkeit, 1 = TONE_WHITE
	float squeeze[4097];            // hellster Kanal → Faktor, damit nichts heller wird als das Weiß der Fenster
	float system[1025];             // nur HLG: Leuchtdichte der Szene → Faktor für den Bildschirm
	uint8_t code[8193];             // Helligkeit → sRGB
	// nur für einen HDR-Bildschirm (room > 1); gemessen wird in Stufen zu log2(room) / 253 Blenden
	float glow[4097];               // hellster Kanal → um so viel heller leuchtet der Punkt dort
	uint8_t soft[8193];             // Wurzel der Helligkeit → Wert mit Gamma 2,2
	float down[8193], fine[8193];   // … → was das Abrunden auf 8 Bit wegnimmt: Faktor und Stufen, die es zurückholen
};

float tone_nits(float code);            // PQ, 0…1
float tone_code(float nits);

// peak: hellste Stelle des Films in cd/m²; room: wie viel heller als das Weiß der Fenster der Bildschirm werden kann, 1 = normaler Bildschirm
void tone_set(struct tone *t, int curve, float peak, float room);
// RGBA mit 16 Bit je Kanal (BT.2020 oder P3) → BGRA in sRGB mit voller Deckkraft. Für einen HDR-Bildschirm in P3 mit Gamma 2,2, und in der
// Deckkraft steht, wie viel heller der Punkt leuchtet (include/clokecolor.h)
void tone_run(const struct tone *t, bool p3, const uint8_t *from, ptrdiff_t fromStride, uint8_t *to, ptrdiff_t toStride, int w, int h);
