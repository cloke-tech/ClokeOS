// spatial.c - zwei virtuelle Lautsprecher in einem kleinen Raum, für Kopfhörer berechnet
//
// Jeder Weg vom Lautsprecher zum Ohr, direkt oder über eine Wand, bekommt drei Dinge: seine Laufzeit samt dem Unterschied zwischen den
// Ohren (Woodworth), den Schatten des Kopfes (Kugelmodell von Brown und Duda, 1998: ein Filter erster Ordnung, dessen Höhen vom Winkel
// abhängen) und die Dämpfung durch Entfernung und Wand. Gemessene Ohrkurven braucht das nicht. Die Lautsprecher stehen im Raum fest;
// dreht sich der Kopf, ändern sich nur die Winkel.
//
// Grenzen: Eine Kugel hat keine Ohrmuscheln, oben und unten klingen deshalb fast gleich. Und über A2DP hört man die Bewegung erst nach
// dem Puffer der Kopfhörer (etwa 0,2 s), das kann keine Rechnung einholen.

#include <math.h>
#include <string.h>

#include "spatial.h"

#define BLOCK 64
#define HEAD 0.0875f                   // Radius in Metern
#define SOUND 343.0f
#define PI 3.14159265f

static void
normalize(float v[3], float *len)
{
	*len = sqrtf(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
	for (int i = 0; i < 3; i++)
		v[i] /= *len;
}

// x rechts, y vorn, z oben, in Metern vom Kopf
void
spatial_init(struct spatial *s, int rate)
{
	static const float room[6] = { -2.3f, 2.6f, -3.1f, 2.7f, -1.2f, 1.5f };      // Wände links, rechts, hinten, vorn, Boden, Decke
	const float r = 1.9f, az = 30.0f * PI / 180.0f;
	int n = 0;

	memset(s, 0, sizeof(*s));
	s->rate = rate;
	for (int c = 0; c < 2; c++) {
		const float src[3] = { (c == 0 ? -1.0f : 1.0f) * r * sinf(az), r * cosf(az), 0.0f };
		struct sp_path *p = &s->path[n++];
		float len;
		memcpy(p->dir, src, sizeof(src));
		normalize(p->dir, &len);
		p->src = c;
		p->gain = 1.0f;
		p->delay = 0.0f;
		for (int w = 0; w < 6; w++) {      // Spiegelbild an jeder Wand
			p = &s->path[n++];
			memcpy(p->dir, src, sizeof(src));
			p->dir[w / 2] = 2.0f * room[w] - src[w / 2];
			normalize(p->dir, &len);
			p->src = 2 + c;
			p->gain = 0.42f * r / len;
			p->delay = (len - r) / SOUND * (float)rate;
		}
	}
	static const float t[4] = { 0.0297f, 0.0371f, 0.0411f, 0.0437f };
	for (int i = 0; i < 4; i++)
		s->tlen[i] = (int)(t[i] * (float)rate);
	for (int e = 0; e < 2; e++)
		for (int i = 0; i < SP_PATHS; i++)
			s->ear[e][i].delay = -1.0f;
	s->level = 1.0f;
}

// Richtung im Raum, vom gedrehten Kopf aus gesehen
static void
turned(const float d[3], float yaw, float pitch, float out[3])
{
	float cy = cosf(yaw), sy = sinf(yaw), cp = cosf(pitch), sp = sinf(pitch);
	float x = d[0] * cy + d[1] * sy, y = d[1] * cy - d[0] * sy;

	out[0] = x;
	out[1] = y * cp + d[2] * sp;
	out[2] = d[2] * cp - y * sp;
}

static void
target(const struct spatial *s, int ear, const struct sp_path *p, const float dir[3], struct sp_ear *t)
{
	float c = ear == 0 ? -dir[0] : dir[0];           // Kosinus des Winkels zwischen Quelle und Ohrachse
	c = c > 1.0f ? 1.0f : c < -1.0f ? -1.0f : c;
	float th = acosf(c), a = HEAD / SOUND;
	float itd = c >= 0.0f ? -a * c : a * (th - PI / 2.0f);
	float alpha = 1.05f + 0.95f * cosf(th * (180.0f / 150.0f));
	float beta = 2.0f * SOUND / HEAD, k = 2.0f * (float)s->rate, n = k + beta;

	t->delay = p->delay + (itd + a) * (float)s->rate + 2.0f;
	t->b0 = p->gain * (alpha * k + beta) / n;
	t->b1 = p->gain * (beta - alpha * k) / n;
	t->a1 = (beta - k) / n;
}

// ein Wert zwischen den Abtastpunkten (Hermite, vier Punkte)
static inline float
between(const float *b, unsigned at, float delay)
{
	unsigned i = (unsigned)delay;
	float f = delay - (float)i;
	float y0 = b[(at - i + 1) & (SP_BUF - 1)], y1 = b[(at - i) & (SP_BUF - 1)], y2 = b[(at - i - 1) & (SP_BUF - 1)],
	    y3 = b[(at - i - 2) & (SP_BUF - 1)];
	float c1 = 0.5f * (y2 - y0), c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3, c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);

	return ((c3 * f + c2) * f + c1) * f + y1;
}

static void
block(struct spatial *s, float *pcm, int n, float yaw, float pitch, int on)
{
	float wet[2][BLOCK] = { { 0 } };
	unsigned start = s->at;

	// Kopfbewegung: Zeitkonstante 25 ms, damit die Schritte des Sensors nicht zu hören sind
	float k = 1.0f - expf(-(float)n / (0.025f * (float)s->rate));
	float dy = yaw - s->yaw;
	while (dy > 180.0f)
		dy -= 360.0f;
	while (dy < -180.0f)
		dy += 360.0f;
	s->yaw += dy * k;
	s->pitch += (pitch - s->pitch) * k;

	float damp = 1.0f - expf(-2.0f * PI * 4500.0f / (float)s->rate);
	for (int f = 0; f < n; f++) {
		unsigned w = (start + (unsigned)f) & (SP_BUF - 1);
		for (int c = 0; c < 2; c++) {
			s->wall[c] += (pcm[2 * f + c] - s->wall[c]) * damp;
			s->in[c][w] = pcm[2 * f + c];
			s->in[2 + c][w] = s->wall[c];
		}
	}
	for (int i = 0; i < SP_PATHS; i++) {
		const struct sp_path *p = &s->path[i];
		const float *b = s->in[p->src];
		float dir[3];
		turned(p->dir, s->yaw * PI / 180.0f, s->pitch * PI / 180.0f, dir);
		for (int e = 0; e < 2; e++) {
			struct sp_ear t = { 0 }, *q = &s->ear[e][i];
			target(s, e, p, dir, &t);
			if (q->delay < 0.0f) {
				t.x1 = t.y1 = 0.0f;
				*q = t;
			}
			float d = q->delay, b0 = q->b0, b1 = q->b1, a1 = q->a1, inv = 1.0f / (float)n;
			float dd = (t.delay - d) * inv, db0 = (t.b0 - b0) * inv, db1 = (t.b1 - b1) * inv, da1 = (t.a1 - a1) * inv;
			float x1 = q->x1, y1 = q->y1;
			for (int f = 0; f < n; f++) {
				d += dd, b0 += db0, b1 += db1, a1 += da1;
				float x = between(b, start + (unsigned)f, d), y = b0 * x + b1 * x1 - a1 * y1;
				x1 = x;
				y1 = y;
				wet[e][f] += y;
			}
			q->delay = t.delay, q->b0 = t.b0, q->b1 = t.b1, q->a1 = t.a1;
			q->x1 = x1;
			q->y1 = fabsf(y1) < 1e-15f ? 0.0f : y1;
		}
	}
	// ein kurzer, leiser Nachhall trägt den Klang aus dem Kopf heraus
	for (int f = 0; f < n; f++) {
		unsigned w = (start + (unsigned)f) & (SP_BUF - 1);
		float v[4], sum = 0.0f;
		for (int i = 0; i < 4; i++) {
			v[i] = s->tail[i][(w - (unsigned)s->tlen[i]) & (SP_BUF - 1)];
			s->damp[i] += (v[i] - s->damp[i]) * 0.55f;
			v[i] = s->damp[i];
			sum += v[i];
		}
		for (int i = 0; i < 4; i++)
			s->tail[i][w] = 0.72f * (v[i] - 0.5f * sum) + 0.5f * s->in[2 + (i & 1)][w] + 1e-18f;
		wet[0][f] += 0.11f * (v[0] + v[2]);
		wet[1][f] += 0.11f * (v[1] + v[3]);
	}
	s->at = (start + (unsigned)n) & (SP_BUF - 1);

	// ein- und ausblenden in 30 ms; ein sanfter Begrenzer fängt Spitzen, die beide Lautsprecher zusammen ergeben
	float step = 1.0f / (0.03f * (float)s->rate), rel = 1.0f - expf(-1.0f / (0.15f * (float)s->rate));
	for (int f = 0; f < n; f++) {
		s->mix += on ? step : -step;
		s->mix = s->mix > 1.0f ? 1.0f : s->mix < 0.0f ? 0.0f : s->mix;
		float l = pcm[2 * f] * (1.0f - s->mix) + 0.66f * wet[0][f] * s->mix, r = pcm[2 * f + 1] * (1.0f - s->mix) + 0.66f * wet[1][f] * s->mix;
		float peak = fmaxf(fabsf(l), fabsf(r)), want = peak > 0.98f ? 0.98f / peak : 1.0f;
		s->level = want < s->level ? want : s->level + (want - s->level) * rel;
		pcm[2 * f] = l * s->level;
		pcm[2 * f + 1] = r * s->level;
	}
}

void
spatial_run(struct spatial *s, float *pcm, int frames, float yaw, float pitch, int on)
{
	if (!on && s->mix <= 0.0f)
		return;
	for (int n; frames > 0; frames -= n, pcm += 2 * n)
		block(s, pcm, n = frames < BLOCK ? frames : BLOCK, yaw, pitch, on);
}
