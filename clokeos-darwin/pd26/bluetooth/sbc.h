// sbc.h - SBC-Encoder für A2DP: 8 Teilbänder, 16 Blöcke, Joint Stereo, Zuteilung nach Lautheit
#ifndef CLOKE_SBC_H
#define CLOKE_SBC_H

#include <stdint.h>

struct sbc {
	int rate, bitpool;
	float x[2][160];              // Verlauf je Kanal, doppelt lang, damit das Fenster ohne Umbruch liegt
	int pos;
};

#define SBC_SAMPLES 128           // je Kanal und Rahmen

void sbc_init(struct sbc *s, int rate, int bitpool);
int sbc_size(const struct sbc *s);
int sbc_encode(struct sbc *s, const float *in, uint8_t *out);   // 128 Stereopaare, -1..1; liefert die Länge

#endif
