// sbc.c - SBC-Encoder nach der A2DP-Spezifikation (Anhang B), eigene Umsetzung in Gleitkomma
//
// Fest auf das, was jeder Kopfhörer können muss: 8 Teilbänder, 16 Blöcke, Joint Stereo, Zuteilung nach Lautheit. Nur Abtastrate und
// Bitpool sind einstellbar. Ein Rahmen trägt 128 Stereopaare, bei 48 kHz sind das 2,67 ms.

#include <math.h>
#include <string.h>

#include "sbc.h"

static const float proto[80] = {
	0.00000000E+00f, 1.56575398E-04f, 3.43256425E-04f, 5.54620202E-04f, 8.23919506E-04f, 1.13992507E-03f, 1.47640169E-03f, 1.78371725E-03f,
	2.01182542E-03f, 2.10371989E-03f, 1.99454554E-03f, 1.61656283E-03f, 9.02154502E-04f, -1.78805361E-04f, -1.64973098E-03f, -3.49717454E-03f,
	5.65949473E-03f, 8.02941163E-03f, 1.04584443E-02f, 1.27472335E-02f, 1.46525263E-02f, 1.59045603E-02f, 1.62208471E-02f, 1.53184106E-02f,
	1.29371806E-02f, 8.85757540E-03f, 2.92408442E-03f, -4.91578024E-03f, -1.46404076E-02f, -2.61098752E-02f, -3.90751381E-02f, -5.31873032E-02f,
	6.79989431E-02f, 8.29847578E-02f, 9.75753918E-02f, 1.11196689E-01f, 1.23264548E-01f, 1.33264415E-01f, 1.40753505E-01f, 1.45389847E-01f,
	1.46955068E-01f, 1.45389847E-01f, 1.40753505E-01f, 1.33264415E-01f, 1.23264548E-01f, 1.11196689E-01f, 9.75753918E-02f, 8.29847578E-02f,
	-6.79989431E-02f, -5.31873032E-02f, -3.90751381E-02f, -2.61098752E-02f, -1.46404076E-02f, -4.91578024E-03f, 2.92408442E-03f, 8.85757540E-03f,
	1.29371806E-02f, 1.53184106E-02f, 1.62208471E-02f, 1.59045603E-02f, 1.46525263E-02f, 1.27472335E-02f, 1.04584443E-02f, 8.02941163E-03f,
	-5.65949473E-03f, -3.49717454E-03f, -1.64973098E-03f, -1.78805361E-04f, 9.02154502E-04f, 1.61656283E-03f, 1.99454554E-03f, 2.10371989E-03f,
	2.01182542E-03f, 1.78371725E-03f, 1.47640169E-03f, 1.13992507E-03f, 8.23919506E-04f, 5.54620202E-04f, 3.43256425E-04f, 1.56575398E-04f,
};

static float matrix[8][16];       // cos((k + 1/2)(i - 4) pi / 8)

void
sbc_init(struct sbc *s, int rate, int bitpool)
{
	memset(s, 0, sizeof(*s));
	s->rate = rate;
	s->bitpool = bitpool;
	for (int k = 0; k < 8; k++)
		for (int i = 0; i < 16; i++)
			matrix[k][i] = (float)cos((k + 0.5) * (i - 4) * M_PI / 8);
}

int
sbc_size(const struct sbc *s)
{
	return 4 + 8 + (16 * s->bitpool + 8 + 7) / 8;
}

// acht neue Werte eines Kanals in acht Teilbänder; x[0] ist der jüngste
static void
analyse(const float *x, float out[8])
{
	float y[16];

	for (int i = 0; i < 16; i++) {
		float v = 0;
		for (int j = 0; j < 5; j++)
			v += proto[i + 16 * j] * x[i + 16 * j];
		y[i] = v;
	}
	for (int k = 0; k < 8; k++) {
		float v = 0;
		for (int i = 0; i < 16; i++)
			v += matrix[k][i] * y[i];
		out[k] = v;
	}
}

static int
scale(float peak)
{
	int f = 0;

	while (f < 15 && (float)(2 << f) <= peak)
		f++;
	return f;
}

static void
allocate(const int sf[2][8], int pool, int bits[2][8])
{
	static const int8_t offset[8] = { -4, 0, 0, 0, 0, 0, 1, 2 };   // 44,1 und 48 kHz
	int need[2][8], max = 0, count = 0, slice = 0, level;

	for (int c = 0; c < 2; c++)
		for (int b = 0; b < 8; b++) {
			int loud = sf[c][b] - offset[b];
			need[c][b] = sf[c][b] == 0 ? -5 : loud > 0 ? loud / 2 : loud;
			if (need[c][b] > max)
				max = need[c][b];
		}
	level = max + 1;
	do {
		level--;
		count += slice;
		slice = 0;
		for (int c = 0; c < 2; c++)
			for (int b = 0; b < 8; b++) {
				if (need[c][b] > level + 1 && need[c][b] < level + 16)
					slice++;
				else if (need[c][b] == level + 1)
					slice += 2;
			}
	} while (count + slice < pool);
	if (count + slice == pool) {
		count += slice;
		level--;
	}
	for (int c = 0; c < 2; c++)
		for (int b = 0; b < 8; b++) {
			int n = need[c][b] - level;
			bits[c][b] = need[c][b] < level + 2 ? 0 : n > 16 ? 16 : n;
		}
	for (int b = 0; b < 8; b++)
		for (int c = 0; c < 2 && count < pool; c++) {
			if (bits[c][b] >= 2 && bits[c][b] < 16) {
				bits[c][b]++;
				count++;
			} else if (need[c][b] == level + 1 && pool > count + 1) {
				bits[c][b] = 2;
				count += 2;
			}
		}
	for (int b = 0; b < 8; b++)
		for (int c = 0; c < 2 && count < pool; c++)
			if (bits[c][b] < 16) {
				bits[c][b]++;
				count++;
			}
}

struct writer { uint8_t *p; uint32_t acc; int n; };

static void
put(struct writer *w, uint32_t v, int bits)
{
	w->acc = w->acc << bits | v;
	w->n += bits;
	while (w->n >= 8) {
		w->n -= 8;
		*w->p++ = (uint8_t)(w->acc >> w->n);
	}
}

static uint8_t
crc8(uint8_t crc, uint32_t v, int bits)
{
	while (bits-- > 0) {
		int hi = (crc >> 7 ^ v >> bits) & 1;
		crc = (uint8_t)(crc << 1);
		if (hi)
			crc ^= 0x1d;
	}
	return crc;
}

int
sbc_encode(struct sbc *s, const float *in, uint8_t *out)
{
	float sb[2][16][8], peak[2][8] = { { 0 } };
	int sf[2][8], bits[2][8];
	uint32_t join = 0;

	for (int t = 0; t < 16; t++) {
		// rückwärts füllen: das Fenster beginnt immer beim jüngsten Wert
		s->pos -= 8;
		if (s->pos < 0) {
			for (int c = 0; c < 2; c++)
				memcpy(&s->x[c][88], &s->x[c][s->pos + 8], 72 * sizeof(float));
			s->pos = 80;
		}
		for (int c = 0; c < 2; c++) {
			float *x = &s->x[c][s->pos];
			for (int i = 0; i < 8; i++)
				x[7 - i] = in[2 * (8 * t + i) + c] * 32767.0f;
			analyse(x, sb[c][t]);
		}
	}
	for (int c = 0; c < 2; c++)
		for (int b = 0; b < 8; b++) {
			for (int t = 0; t < 16; t++) {
				float a = fabsf(sb[c][t][b]);
				if (a > peak[c][b])
					peak[c][b] = a;
			}
			sf[c][b] = scale(peak[c][b]);
		}
	// Mitte und Seite, wo sie zusammen kleiner sind als links und rechts; das oberste Band nie
	for (int b = 0; b < 7; b++) {
		float pm = 0, ps = 0;
		for (int t = 0; t < 16; t++) {
			float m = (sb[0][t][b] + sb[1][t][b]) * 0.5f, d = (sb[0][t][b] - sb[1][t][b]) * 0.5f;
			pm = fmaxf(pm, fabsf(m));
			ps = fmaxf(ps, fabsf(d));
		}
		int fm = scale(pm), fs = scale(ps);
		if ((2 << sf[0][b]) + (2 << sf[1][b]) > (2 << fm) + (2 << fs)) {
			join |= 0x80u >> b;
			sf[0][b] = fm;
			sf[1][b] = fs;
			for (int t = 0; t < 16; t++) {
				float l = sb[0][t][b], r = sb[1][t][b];
				sb[0][t][b] = (l + r) * 0.5f;
				sb[1][t][b] = (l - r) * 0.5f;
			}
		}
	}
	allocate((const int (*)[8])sf, s->bitpool, bits);

	uint8_t h1 = (uint8_t)((s->rate == 48000 ? 3 : 2) << 6 | 3 << 4 | 3 << 2 | 0 << 1 | 1);
	uint8_t crc = crc8(crc8(0x0f, h1, 8), (uint32_t)s->bitpool, 8);
	struct writer w = { out + 4, 0, 0 };
	out[0] = 0x9c;
	out[1] = h1;
	out[2] = (uint8_t)s->bitpool;
	put(&w, join, 8);
	crc = crc8(crc, join, 8);
	for (int c = 0; c < 2; c++)
		for (int b = 0; b < 8; b++) {
			put(&w, (uint32_t)sf[c][b], 4);
			crc = crc8(crc, (uint32_t)sf[c][b], 4);
		}
	out[3] = crc;
	for (int t = 0; t < 16; t++)
		for (int c = 0; c < 2; c++)
			for (int b = 0; b < 8; b++) {
				if (bits[c][b] == 0)
					continue;
				float levels = (float)((1u << bits[c][b]) - 1);
				float v = (sb[c][t][b] / (float)(2 << sf[c][b]) + 1.0f) * levels * 0.5f;
				uint32_t q = v <= 0 ? 0 : v >= levels ? (uint32_t)levels : (uint32_t)v;
				put(&w, q > (1u << bits[c][b]) - 1 ? (1u << bits[c][b]) - 1 : q, bits[c][b]);
			}
	if (w.n > 0)
		put(&w, 0, 8 - w.n);
	return (int)(w.p - out);
}
