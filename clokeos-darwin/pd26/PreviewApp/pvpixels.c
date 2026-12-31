// pvpixels.c - ClokeOS: siehe pvpixels.h
#include "pvpixels.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define BAND 64         // Zeilen je Teilaufgabe

static pv_image empty(int w, int h)
{
	pv_image o = { w > 0 && h > 0 ? malloc((size_t)w * h * 4) : NULL, w, h };

	return o;
}
static void bands(int h, void (^work)(int from, int to))
{
	dispatch_apply((size_t)(h + BAND - 1) / BAND, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^(size_t i) {
		int from = (int)i * BAND, to = from + BAND;

		work(from, to < h ? to : h);
	});
}

pv_image pv_turn(pv_image in, int quarters)
{
	int q = quarters & 3, W = in.w, H = in.h;
	pv_image o = q & 1 ? empty(H, W) : empty(W, H);
	const uint32_t *s = (const uint32_t *)(const void *)in.px;
	uint32_t *d = (uint32_t *)(void *)o.px;

	if (!d)
		return o;
	bands(o.h, ^(int from, int to) {
		if (!(q & 1)) {
			for (int y = from; y < to; y++)
				for (int x = 0; x < W; x++)
					d[(size_t)y * W + x] = q ? s[(size_t)(H - 1 - y) * W + (W - 1 - x)] : s[(size_t)y * W + x];
			return;
		}
		for (int cx = 0; cx < H; cx += 32)              // in Kacheln, sonst springt jeder Zugriff in eine andere Zeile
			for (int y = from; y < to; y++)
				for (int x = cx; x < cx + 32 && x < H; x++)
					d[(size_t)y * H + x] = q == 1 ? s[(size_t)(H - 1 - x) * W + y] : s[(size_t)x * W + (W - 1 - y)];
	});
	return o;
}
pv_image pv_flip(pv_image in, bool down)
{
	int W = in.w, H = in.h;
	pv_image o = empty(W, H);
	const uint32_t *s = (const uint32_t *)(const void *)in.px;
	uint32_t *d = (uint32_t *)(void *)o.px;

	if (d)
		bands(H, ^(int from, int to) {
			for (int y = from; y < to; y++)
				if (down)
					memcpy(d + (size_t)y * W, s + (size_t)(H - 1 - y) * W, (size_t)W * 4);
				else
					for (int x = 0; x < W; x++)
						d[(size_t)y * W + x] = s[(size_t)y * W + (W - 1 - x)];
		});
	return o;
}
pv_image pv_cut(pv_image in, int x, int y, int w, int h)
{
	x = x < 0 ? 0 : x > in.w - 1 ? in.w - 1 : x;
	y = y < 0 ? 0 : y > in.h - 1 ? in.h - 1 : y;
	pv_image o = empty(w > in.w - x ? in.w - x : w, h > in.h - y ? in.h - y : h);

	for (int i = 0; o.px && i < o.h; i++)
		memcpy(o.px + (size_t)i * o.w * 4, in.px + ((size_t)(y + i) * in.w + x) * 4, (size_t)o.w * 4);
	return o;
}

// ---- Größe ändern ----

typedef struct { int first, n; const float *w; } taps;

static taps *filter(int from, int to, float **store)
{
	double r = (double)from / to, wide = r > 1 ? r : 1, reach = 3 * wide;
	int most = (int)ceil(reach) * 2 + 2;
	taps *t = malloc((size_t)to * sizeof *t);
	float *w = malloc((size_t)to * (size_t)most * sizeof *w);

	*store = w;
	if (!t || !w) {
		free(t);
		return NULL;
	}
	for (int i = 0; i < to; i++) {
		double c = (i + .5) * r - .5, sum = 0;
		int a = (int)ceil(c - reach), b = (int)floor(c + reach), n = 0;
		float *v = w + (size_t)i * (size_t)most;

		a = a < 0 ? 0 : a;
		b = b > from - 1 ? from - 1 : b;
		for (int k = a; k <= b && n < most; k++, n++) {
			double x = (k - c) / wide * M_PI, l = fabs(x) < 1e-6 ? 1 : 3 * sin(x) * sin(x / 3) / (x * x);

			v[n] = (float)l;
			sum += l;
		}
		for (int k = 0; k < n; k++)
			v[k] = (float)(v[k] / sum);
		t[i] = (taps){ a, n, v };
	}
	return t;
}
static void across(const uint8_t *s, float *d, const taps *t, int w)
{
	for (int x = 0; x < w; x++, d += 4) {
		const uint8_t *p = s + (size_t)t[x].first * 4;
		float a = 0, b = 0, c = 0, e = 0;

		for (int k = 0; k < t[x].n; k++, p += 4) {
			float v = t[x].w[k];

			a += v * p[0], b += v * p[1], c += v * p[2], e += v * p[3];
		}
		d[0] = a, d[1] = b, d[2] = c, d[3] = e;
	}
}
pv_image pv_scale(pv_image in, int w, int h)
{
	pv_image o = empty(w, h);
	float *sx = NULL, *sy = NULL;
	taps *tx = NULL, *ty = NULL;
	__block bool bad = false;

	if (o.px) {
		tx = filter(in.w, w, &sx);
		ty = filter(in.h, h, &sy);
	}
	if (tx && ty) {
		int most = 1;

		for (int i = 0; i < h; i++)
			most = ty[i].n > most ? ty[i].n : most;
		bands(h, ^(int from, int to) {
			// waagerecht gerechnete Zeilen des Eingangs, jede liegt auf dem Platz ihrer Nummer modulo most
			float *rows = malloc((size_t)most * (size_t)w * 4 * sizeof *rows);
			int *have = malloc((size_t)most * sizeof *have);

			if (!rows || !have) {
				bad = true;
				free(rows);
				free(have);
				return;
			}
			for (int i = 0; i < most; i++)
				have[i] = -1;
			for (int y = from; y < to; y++) {
				uint8_t *d = o.px + (size_t)y * w * 4;

				for (int k = 0; k < ty[y].n; k++) {
					int r = ty[y].first + k;

					if (have[r % most] != r) {
						across(in.px + (size_t)r * in.w * 4, rows + (size_t)(r % most) * w * 4, tx, w);
						have[r % most] = r;
					}
				}
				for (int x = 0; x < w; x++, d += 4) {
					float v[4] = { 0 };

					for (int k = 0; k < ty[y].n; k++) {
						const float *p = rows + ((size_t)((ty[y].first + k) % most) * w + x) * 4;
						float f = ty[y].w[k];

						v[0] += f * p[0], v[1] += f * p[1], v[2] += f * p[2], v[3] += f * p[3];
					}
					int a = (int)(v[3] + .5f);

					a = a < 0 ? 0 : a > 255 ? 255 : a;
					d[3] = (uint8_t)a;
					for (int k = 0; k < 3; k++) {
						int c = (int)(v[k] + .5f);

						d[k] = (uint8_t)(c < 0 ? 0 : c > a ? a : c);
					}
				}
			}
			free(rows);
			free(have);
		});
	} else
		bad = true;
	free(tx);
	free(ty);
	free(sx);
	free(sy);
	if (bad) {
		free(o.px);
		o.px = NULL;
	}
	return o;
}

// ---- Farben ----

static float to_linear(float v) { return v <= .04045f ? v / 12.92f : powf((v + .055f) / 1.055f, 2.4f); }
static float to_gamma(float v) { return v <= .0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - .055f; }
static float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

bool pv_look_is_plain(const pv_look *l)
{
	const float *v = &l->light;

	for (size_t i = 0; i < sizeof *l / sizeof *v; i++)
		if (fabsf(v[i]) > .002f)
			return false;
	return true;
}
pv_image pv_adjust(pv_image in, const pv_look *look)
{
	pv_look l = *look;
	int W = in.w, H = in.h;
	pv_image o = empty(W, H);
	float *lut = malloc(4 * 256 * sizeof *lut);
	uint8_t *mid = l.sharpness > .002f ? malloc((size_t)W * H * 4) : o.px;

	if (!o.px || !lut || !mid) {
		free(o.px);
		free(lut);
		if (mid != o.px)
			free(mid);
		o.px = NULL;
		return o;
	}
	// Kurven je Farbe: Helligkeit und Farbtemperatur in Lichtmengen, Kontrast in gesehenen Stufen
	float gain[3] = { powf(2, -.45f * l.warmth + .18f * l.tint), powf(2, -.36f * l.tint), powf(2, .45f * l.warmth + .18f * l.tint) };   // Blau, Grün, Rot
	float keep = .114f * gain[0] + .587f * gain[1] + .299f * gain[2], slope = l.contrast >= 0 ? 1 + 2.2f * l.contrast : 1 + .75f * l.contrast;

	for (int c = 0; c < 3; c++)
		for (int i = 0; i < 256; i++) {
			float v = to_linear(i / 255.f) * gain[c] / keep * powf(2, 2 * l.light);

			// was über Weiß hinausginge, läuft weich darauf zu, statt abzureißen
			if (l.light > 0 && v > .7f)
				v = .7f + .3f * (1 - expf(-(v - .7f) / .3f));
			v = to_gamma(clamp01(v));
			if (l.contrast > 0) {           // S-Kurve, Schwarz und Weiß bleiben
				float k = slope * 2, a = 1 / (1 + expf(k)), s = 1 / (1 + expf(-k * (2 * v - 1)));

				v = v + (((s - a) / (1 - 2 * a)) - v) * fminf(1, l.contrast * 1.4f);
			} else
				v = .5f + (v - .5f) * slope;
			lut[c * 256 + i] = clamp01(v) * 255;
		}
	for (int i = 0; i < 256; i++) {         // Tiefen und Lichter nach der Helligkeit des Punkts
		float y = i / 255.f, dark = (1 - y) * (1 - y) * y * 4, bright = y * y * (1 - y) * 4;

		lut[768 + i] = (l.shadows * .42f * dark + l.highlights * .42f * bright) * 255;
	}
	float sat = l.saturation >= 0 ? 1 + 1.4f * l.saturation : 1 + l.saturation;
	bands(H, ^(int from, int to) {
		for (int y = from; y < to; y++) {
			const uint8_t *s = in.px + (size_t)y * W * 4;
			uint8_t *d = mid + (size_t)y * W * 4;

			for (int x = 0; x < W; x++, s += 4, d += 4) {
				int a = s[3], u[3] = { s[0], s[1], s[2] };

				d[3] = (uint8_t)a;
				if (!a) {
					d[0] = d[1] = d[2] = 0;
					continue;
				}
				if (a < 255)
					for (int k = 0; k < 3; k++)
						u[k] = u[k] * 255 / a > 255 ? 255 : u[k] * 255 / a;
				float b = lut[u[0]], g = lut[256 + u[1]], r = lut[512 + u[2]], luma = .114f * b + .587f * g + .299f * r, add = lut[768 + (int)luma];

				b = luma + (b - luma) * sat + add;
				g = luma + (g - luma) * sat + add;
				r = luma + (r - luma) * sat + add;
				if (l.sepia > 0) {
					luma += add;
					r += (fminf(255, luma * 1.08f + 14) - r) * l.sepia;
					g += (luma * .93f + 6 - g) * l.sepia;
					b += (luma * .72f - b) * l.sepia;
				}
				float v[3] = { b, g, r };
				for (int k = 0; k < 3; k++) {
					int c = v[k] < 0 ? 0 : v[k] > 255 ? 255 : (int)(v[k] + .5f);

					d[k] = (uint8_t)(a == 255 ? c : (c * a + 127) / 255);
				}
			}
		}
	});
	if (mid != o.px) {                      // Schärfe: Unterschied der Helligkeit zur Umgebung verstärken
		float k = l.sharpness * 1.6f;

		bands(H, ^(int from, int to) {
			for (int y = from; y < to; y++) {
				const uint8_t *m = mid + (size_t)y * W * 4, *u = y ? m - (size_t)W * 4 : m, *n = y + 1 < H ? m + (size_t)W * 4 : m;
				uint8_t *d = o.px + (size_t)y * W * 4;

				for (int x = 0; x < W; x++) {
					int i = x * 4, le = x ? i - 4 : i, ri = x + 1 < W ? i + 4 : i, sum = 0, here;
#define LUMA(p, j) (29 * (p)[j] + 150 * (p)[(j) + 1] + 77 * (p)[(j) + 2])
					here = LUMA(m, i);
					sum = LUMA(u, le) + 2 * LUMA(u, i) + LUMA(u, ri) + 2 * LUMA(m, le) + 4 * here + 2 * LUMA(m, ri) + LUMA(n, le) + 2 * LUMA(n, i) + LUMA(n, ri);
					float more = (here - sum / 16.f) / 256 * k;
#undef LUMA
					for (int c = 0; c < 3; c++) {
						float v = m[i + c] + more;

						d[i + c] = (uint8_t)(v < 0 ? 0 : v > m[i + 3] ? m[i + 3] : v + .5f);
					}
					d[i + 3] = m[i + 3];
				}
			}
		});
		free(mid);
	}
	free(lut);
	return o;
}
void pv_histogram(pv_image in, float bars[3][64])
{
	unsigned n[3][64] = { { 0 } }, most = 1;
	int step = in.w * (int64_t)in.h > 1000000 ? 3 : 1;

	for (int y = 0; y < in.h; y += step)
		for (int x = 0; x < in.w; x += step) {
			const uint8_t *p = in.px + ((size_t)y * in.w + x) * 4;

			if (p[3])
				n[0][p[2] >> 2]++, n[1][p[1] >> 2]++, n[2][p[0] >> 2]++;
		}
	for (int c = 0; c < 3; c++)             // die Enden zählen nicht mit, sonst drückt ein weißer Rand alles platt
		for (int i = 1; i < 63; i++)
			most = n[c][i] > most ? n[c][i] : most;
	for (int c = 0; c < 3; c++)
		for (int i = 0; i < 64; i++)
			bars[c][i] = n[c][i] >= most ? 1 : (float)n[c][i] / most;
}
