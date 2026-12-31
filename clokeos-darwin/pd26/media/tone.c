// tone.c: HDR für einen Bildschirm, der weniger hell wird als der Film. Bis zu einem Knick bleibt alles, wie es gemeint ist, darüber werden
// die Lichter zusammengeschoben (BT.2390). Gerechnet wird mit dem hellsten Kanal: alle drei bekommen denselben Faktor, der Farbton bleibt.
#include "tone.h"
#include <dispatch/dispatch.h>
#include <math.h>

float tone_nits(float code)
{
	float x = powf(fmaxf(code, 0), 1 / 78.84375f);

	return 10000 * powf(fmaxf(x - 0.8359375f, 0) / (18.8515625f - 18.6875f * x), 1 / 0.1593017578125f);
}

float tone_code(float nits)
{
	float y = powf(fmaxf(nits, 0) / 10000, 0.1593017578125f);

	return powf((0.8359375f + 18.8515625f * y) / (1 + 18.6875f * y), 78.84375f);
}

static float hlg(float e)       // Kamera-Seite: 0…1
{
	return e <= .5f ? e * e / 3 : (expf((e - 0.55991073f) / 0.17883277f) + 0.28466892f) / 12;
}

// BT.2390: Code vom Film (0…1 = bis zu dessen Spitze) auf den Bildschirm
static float bend(float e, float most)
{
	float knee = 1.5f * most - .5f, t, t2, t3;

	if (e < knee || most >= 1)
		return e;
	t = (e - knee) / (1 - knee);
	t2 = t * t;
	t3 = t2 * t;
	return (2 * t3 - 3 * t2 + 1) * knee + (t3 - 2 * t2 + t) * (1 - knee) + (-2 * t3 + 3 * t2) * most;
}

void tone_set(struct tone *t, int curve, float peak, float room)
{
	float film, white, bright, steps;

	peak = fmaxf(peak, TONE_WHITE);
	room = fmaxf(room, 1);
	if (t->ready && t->curve == curve && fabsf(t->peak - peak) < peak * .004f && t->room == room)
		return;
	if (!t->ready || t->curve != curve) {
		for (int i = 0; i <= 4096; i++)
			t->light[i] = (curve == TONE_HLG ? hlg(i / 4096.f) : tone_nits(i / 4096.f) / TONE_WHITE);
		for (int i = 0; i <= 1024; i++)         // BT.2100: 1000 cd/m², Gamma 1,2
			t->system[i] = 1000 / TONE_WHITE * powf(fmaxf(i, .25f) / 1024.f, .2f);
	}
	if (!t->ready)
		for (int i = 0; i <= 8192; i++) {
			float v = i / 8192.f;

			t->code[i] = lrintf(255 * (v <= .0031308f ? 12.92f * v : 1.055f * powf(v, 1 / 2.4f) - .055f));
		}
	film = tone_code(peak);
	white = tone_code(TONE_WHITE) / film;
	bright = tone_code(TONE_WHITE * room) / film;
	t->steps = steps = room > 1 ? 253 / log2f(room) : 0;
	for (int i = 0; i <= 4096; i++) {               // Zugriff bei PQ über den Code des hellsten Kanals, bei HLG über die Wurzel der Helligkeit
		float x = i / 4096.f, nit = curve == TONE_HLG ? x * x * 1000 : tone_nits(x), in = fminf(tone_code(nit) / film, 1);
		float shown = tone_nits(bend(in, white) * film);

		t->squeeze[i] = nit > .001f ? shown / nit : 1;
		t->glow[i] = steps && shown > .001f ? fmaxf(steps * log2f(tone_nits(bend(in, bright) * film) / shown), 0) : 0;
	}
	for (int i = 0; i <= 8192 && steps; i++) {
		float v = i / 8192.f, code = 255 * powf(v, 2 / 2.2f), whole = floorf(code + .001f);

		t->soft[i] = lrintf(code);
		t->down[i] = whole ? powf(whole / 255, 2.2f) / (v * v) : 1;
		t->fine[i] = whole ? fmaxf(-steps * log2f(t->down[i]), 0) : 0;
	}
	t->curve = curve;
	t->peak = peak;
	t->room = room;
	t->ready = true;
}

static inline float at(const float *table, float x)
{
	int i = (int)x;

	return table[i] + (table[i + 1] - table[i]) * (x - i);
}

void tone_run(const struct tone *t, bool p3, const uint8_t *from, ptrdiff_t fromStride, uint8_t *to, ptrdiff_t toStride, int w, int h)
{
	static const float wide[9] = { 1.660491f, -.587641f, -.072850f, -.124550f, 1.132900f, -.008350f, -.018151f, -.100579f, 1.118730f };
	static const float dci[9] = { 1.224940f, -.224940f, 0, -.042057f, 1.042057f, 0, -.019638f, -.078636f, 1.098274f };
	static const float to3[9] = { 1.343578f, -.282180f, -.061399f, -.065297f, 1.075788f, -.010490f, .002822f, -.019598f, 1.016777f };
	static const float same[9] = { 1, 0, 0, 0, 1, 0, 0, 0, 1 };
	const bool glow = t->room > 1;
	const float *m = glow ? p3 ? same : to3 : p3 ? dci : wide;
	const float wr = glow ? .228975f : .2126f, wg = glow ? .691739f : .7152f, wb = glow ? .079287f : .0722f;
	int parts = h >= 64 ? 8 : 1;

	dispatch_apply(parts, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t part) {
		for (int y = (int)(h * part / parts), end = (int)(h * (part + 1) / parts); y < end; y++) {
			const uint16_t *p = (const uint16_t *)(from + y * fromStride);
			uint8_t *q = to + y * toStride;

			for (int x = 0; x < w; x++, p += 4, q += 4) {
				float r = t->light[p[0] >> 4], g = t->light[p[1] >> 4], b = t->light[p[2] >> 4], k, more = 0;

				if (t->curve == TONE_HLG) {     // die Kurve hängt an der Leuchtdichte der Szene
					k = t->system[(int)(fminf(.2627f * r + .678f * g + .0593f * b, 1) * 1024)];
					r *= k, g *= k, b *= k;
					float top = sqrtf(fminf(fmaxf(fmaxf(r, g), b) * (TONE_WHITE / 1000), .9999f)) * 4096;

					k = at(t->squeeze, top);
					if (glow)
						more = at(t->glow, top);
				} else {
					int top = p[0] > p[1] ? p[0] : p[1];

					top = (top > p[2] ? top : p[2]) >> 4;
					k = t->squeeze[top];
					if (glow)
						more = t->glow[top];
				}
				r *= k, g *= k, b *= k;
				float R = m[0] * r + m[1] * g + m[2] * b, G = m[3] * r + m[4] * g + m[5] * b, B = m[6] * r + m[7] * g + m[8] * b;
				float grey = wr * R + wg * G + wb * B, low = fminf(fminf(R, G), B), high = fmaxf(fmaxf(R, G), B);

				grey = fminf(fmaxf(grey, 0), 1);
				if (low < 0) {                  // Farben, die sRGB (P3) nicht hat: halb zum Grau, den Rest abschneiden; so bleibt Rot ein Rot
					float f = 1 - .5f * -low / (grey - low);

					R = grey + (R - grey) * f, G = grey + (G - grey) * f, B = grey + (B - grey) * f;
					high = grey + (high - grey) * f;
				}
				if (high > 1 && glow) {         // hier darf der Punkt heller leuchten und behält seine Farbe
					R /= high, G /= high, B /= high;
					more += t->steps * log2f(high);
				} else if (high > 1) {
					float f = (1 - grey) / (high - grey);

					R = grey + (R - grey) * f, G = grey + (G - grey) * f, B = grey + (B - grey) * f;
				}
				if (glow) {
					// der hellste Kanal wird abgerundet, die feinen Stufen der Helligkeit holen es zurück: so hat auch
					// ein dunkler Himmel keine Streifen
					int i = (int)(sqrtf(fminf(fmaxf(fmaxf(R, G), fmaxf(B, 0)), 1)) * 8192 + .5f);
					float d = t->down[i];

					q[0] = t->soft[(int)(sqrtf(fminf(fmaxf(B, 0) * d, 1)) * 8192 + .5f)];
					q[1] = t->soft[(int)(sqrtf(fminf(fmaxf(G, 0) * d, 1)) * 8192 + .5f)];
					q[2] = t->soft[(int)(sqrtf(fminf(fmaxf(R, 0) * d, 1)) * 8192 + .5f)];
					q[3] = 254 - (int)fminf(more + t->fine[i] + .5f, 253);
					continue;
				}
				q[0] = t->code[(int)(fminf(fmaxf(B, 0), 1) * 8192 + .5f)];
				q[1] = t->code[(int)(fminf(fmaxf(G, 0), 1) * 8192 + .5f)];
				q[2] = t->code[(int)(fminf(fmaxf(R, 0), 1) * 8192 + .5f)];
				q[3] = 255;
			}
		}
	});
}
