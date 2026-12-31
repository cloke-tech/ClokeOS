// clmodel.c - ClokeOS: siehe clmodel.h
//
// Lesen: jedes Format füllt dieselben Felder (Punkte, Dreiecke, Material, wahlweise Farben, Texturpunkte, Normalen). Ohne Normalen werden
// sie berechnet: Flächen, die in weniger als 40 Grad aneinanderstoßen, gehen weich ineinander über, der Rest bleibt eine Kante.
// Zeichnen: Dreiecke in Streifen einsortieren, je Streifen das vorderste Dreieck je Bildpunkt merken, erst dann Farbe und Licht
// ausrechnen; alles auf allen Kernen. Jede Zahl aus der Datei wird geprüft, bevor sie einen Index bildet.
#include "clmodel.h"
#include <ctype.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define LARGEST (1500ll << 20)          // größere Dateien nicht
#define MOST_TRIANGLES 40000000u
#define PIECES 64

uint8_t *(*cl_model_picture)(const uint8_t *data, size_t length, int *w, int *h);

typedef struct { float x, y, z; } vec;
typedef struct { float m[12]; } mat;    // 3 Zeilen, 4 Spalten
#define LEVELS 14
typedef struct { uint8_t *px[LEVELS]; int w[LEVELS], h[LEVELS], n; } image;     // jede Stufe halb so groß wie die davor
typedef struct { float c[4], metal, rough; int texture; bool own, cut, clear; } paint;

struct cl_model {
	vec *pos;
	uint32_t *tri, *col;                // je Dreieck drei; Farben RGBA je Ecke, wahlweise, 0 = keine
	uint16_t *mat;
	float *uv;                          // je Dreieck sechs, wahlweise
	int16_t *nrm;                       // je Dreieck neun
	uint32_t nv, rv, nt, rt, rcol, ruv, rnrm;
	bool given, yUp, bad;               // Normalen stehen in der Datei; Y zeigt nach oben; kein Speicher mehr
	bool tinted, clear;                 // Farben je Ecke tönen das Material, statt es zu ersetzen (glTF); es gibt Durchsichtiges
	paint *paints;
	int np;
	image *images;
	int ni;
	vec middle;
	float radius;
	float *shade;                       // Schatten am Boden, SHADE x SHADE, dazu Ecke und Seitenlänge des Felds
	float sx, sy, side, floor;
	struct cl_model_info info;
};

#define SHADE 192

static vec sub(vec a, vec b) { return (vec){ a.x - b.x, a.y - b.y, a.z - b.z }; }
static vec cross(vec a, vec b) { return (vec){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
static float dot(vec a, vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static vec unit(vec a) { float l = sqrtf(dot(a, a)); return l > 1e-20f ? (vec){ a.x / l, a.y / l, a.z / l } : (vec){ 0, 0, 0 }; }
static float clamp(float v, float a, float b) { return v < a ? a : v > b ? b : v; }
static vec apply(const mat *t, vec p)
{
	return (vec){ t->m[0] * p.x + t->m[1] * p.y + t->m[2] * p.z + t->m[3], t->m[4] * p.x + t->m[5] * p.y + t->m[6] * p.z + t->m[7],
	              t->m[8] * p.x + t->m[9] * p.y + t->m[10] * p.z + t->m[11] };
}
static const mat same = { { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 } };
static mat times(const mat *a, const mat *b)            // erst b, dann a
{
	mat r;

	for (int i = 0; i < 3; i++)
		for (int k = 0; k < 4; k++)
			r.m[i * 4 + k] = a->m[i * 4] * b->m[k] + a->m[i * 4 + 1] * b->m[4 + k] + a->m[i * 4 + 2] * b->m[8 + k] + (k == 3 ? a->m[i * 4 + 3] : 0);
	return r;
}

// ---- Netz aufbauen ----

static bool grow(void **p, uint32_t *room, uint32_t need, size_t size)
{
	if (need <= *room)
		return true;
	uint32_t n = need > 1u << 31 ? need : (uint32_t)(need * 1.6) + 1024;
	void *q = realloc(*p, (size_t)n * size);

	if (!q)
		return false;
	memset((char *)q + (size_t)*room * size, 0, (size_t)(n - *room) * size);
	*p = q;
	*room = n;
	return true;
}
static uint32_t point(cl_model *m, vec p)
{
	if (m->bad || !grow((void **)&m->pos, &m->rv, m->nv + 1, sizeof(vec))) {
		m->bad = true;
		return 0;
	}
	m->pos[m->nv] = p;
	return m->nv++;
}
static int64_t face(cl_model *m, uint32_t a, uint32_t b, uint32_t c, int paintNumber)
{
	uint32_t room = m->rt;

	if (m->bad || m->nt >= MOST_TRIANGLES || !grow((void **)&m->tri, &room, m->nt + 1, 3 * sizeof(uint32_t)) || !grow((void **)&m->mat, &m->rt, m->nt + 1, sizeof(uint16_t))) {
		m->bad = true;
		return -1;
	}
	m->tri[m->nt * 3] = a;
	m->tri[m->nt * 3 + 1] = b;
	m->tri[m->nt * 3 + 2] = c;
	m->mat[m->nt] = (uint16_t)(paintNumber < 0 || paintNumber > 65535 ? 0 : paintNumber);
	return m->nt++;
}
static uint32_t *colors(cl_model *m, int64_t t)
{
	if (t < 0 || !grow((void **)&m->col, &m->rcol, (uint32_t)t + 1, 3 * sizeof(uint32_t))) {
		m->bad = true;
		return NULL;
	}
	return m->col + (size_t)t * 3;
}
static float *points(cl_model *m, int64_t t)
{
	if (t < 0 || !grow((void **)&m->uv, &m->ruv, (uint32_t)t + 1, 6 * sizeof(float))) {
		m->bad = true;
		return NULL;
	}
	return m->uv + (size_t)t * 6;
}
static void normal(cl_model *m, int64_t t, int corner, vec n)
{
	if (t < 0 || !grow((void **)&m->nrm, &m->rnrm, (uint32_t)t + 1, 9 * sizeof(int16_t))) {
		m->bad = true;
		return;
	}
	n = unit(n);
	int16_t *p = m->nrm + (size_t)t * 9 + corner * 3;
	p[0] = (int16_t)(n.x * 32767);
	p[1] = (int16_t)(n.y * 32767);
	p[2] = (int16_t)(n.z * 32767);
}
static int paintOf(cl_model *m, float r, float g, float b, float a)
{
	paint *p = m->np < 65535 ? realloc(m->paints, (size_t)(m->np + 1) * sizeof *p) : NULL;

	if (!p)
		return 0;
	m->paints = p;
	p[m->np] = (paint){ { r, g, b, a }, 0, .55f, -1, true, false, a < .98f };
	return m->np++;
}
static float toLinear(float v) { return v <= .04045f ? v / 12.92f : powf((v + .055f) / 1.055f, 2.4f); }
// "#RRGGBB" oder "#RRGGBBAA"
static bool hexColor(const char *s, float c[4])
{
	unsigned long v;
	size_t n;

	if (*s == '#')
		s++;
	n = strspn(s, "0123456789abcdefABCDEF");
	if (n != 6 && n != 8)
		return false;
	v = strtoul(s, NULL, 16);
	if (n == 6)
		v = v << 8 | 255;
	for (int i = 0; i < 4; i++)
		c[i] = (v >> (24 - 8 * i) & 255) / 255.f;
	for (int i = 0; i < 3; i++)
		c[i] = toLinear(c[i]);
	return true;
}
static int addImage(cl_model *m, const uint8_t *data, size_t n)
{
	int w = 0, h = 0;
	uint8_t *px = cl_model_picture && n ? cl_model_picture(data, n, &w, &h) : NULL;
	image *v = px ? realloc(m->images, (size_t)(m->ni + 1) * sizeof *v) : NULL;

	if (!v || w < 1 || h < 1) {
		free(px);
		return -1;
	}
	m->images = v;
	image *g = &v[m->ni];
	*g = (image){ { px }, { w }, { h }, 1 };
	while (g->n < LEVELS && (w > 1 || h > 1)) {
		const uint8_t *from = g->px[g->n - 1];
		int fw = w, fh = h;

		w = w > 1 ? w / 2 : 1;
		h = h > 1 ? h / 2 : 1;
		if (!(px = malloc((size_t)w * (size_t)h * 4)))
			break;
		for (int y = 0; y < h; y++)
			for (int x = 0; x < w; x++)
				for (int c = 0; c < 4; c++) {
					int x1 = x * 2 + 1 < fw ? x * 2 + 1 : fw - 1, y1 = y * 2 + 1 < fh ? y * 2 + 1 : fh - 1, x0 = x * 2 < fw ? x * 2 : fw - 1, y0 = y * 2 < fh ? y * 2 : fh - 1;

					px[((size_t)y * w + x) * 4 + c] = (uint8_t)((from[((size_t)y0 * fw + x0) * 4 + c] + from[((size_t)y0 * fw + x1) * 4 + c] + from[((size_t)y1 * fw + x0) * 4 + c] + from[((size_t)y1 * fw + x1) * 4 + c] + 2) / 4);
				}
		g->px[g->n] = px;
		g->w[g->n] = w;
		g->h[g->n++] = h;
	}
	return m->ni++;
}

// ---- Zeichen lesen ----

typedef struct { const char *p, *end; } text;

static void space(text *t, bool lines)
{
	while (t->p < t->end && (*t->p == ' ' || *t->p == '\t' || *t->p == '\r' || (lines && *t->p == '\n')))
		t->p++;
}
static void nextLine(text *t)
{
	const char *q = memchr(t->p, '\n', (size_t)(t->end - t->p));

	t->p = q ? q + 1 : t->end;
}
static bool real(text *t, float *out)       // strtof richtet sich nach der Sprache und ist bei Millionen Zahlen zu langsam
{
	const char *p = t->p, *end = t->end;
	bool minus = false, any = false;
	double v = 0, part = 1;
	int e = 0, sign = 1;

	if (p < end && (*p == '-' || *p == '+'))
		minus = *p++ == '-';
	for (; p < end && *p >= '0' && *p <= '9'; p++, any = true)
		v = v * 10 + (*p - '0');
	if (p < end && *p == '.')
		for (p++; p < end && *p >= '0' && *p <= '9'; p++, any = true)
			v += (*p - '0') * (part /= 10);
	if (!any)
		return false;
	if (p < end && (*p == 'e' || *p == 'E')) {
		const char *q = p + 1;

		if (q < end && (*q == '-' || *q == '+'))
			sign = *q++ == '-' ? -1 : 1;
		if (q < end && *q >= '0' && *q <= '9') {
			for (; q < end && *q >= '0' && *q <= '9'; q++)
				if (e < 400)
					e = e * 10 + (*q - '0');
			p = q;
			v *= pow(10, sign * e);
		}
	}
	*out = (float)(minus ? -v : v);
	if (!isfinite(*out))
		*out = 0;
	t->p = p;
	return true;
}
static float value(text *t) { float v = 0; space(t, false); if (!real(t, &v) && t->p < t->end && *t->p != '\n') t->p++; return v; }
static bool word(text *t, char *to, size_t room, bool lines)
{
	size_t n = 0;

	space(t, lines);
	while (t->p < t->end && !isspace((unsigned char)*t->p)) {
		if (n + 1 < room)
			to[n++] = *t->p;
		t->p++;
	}
	to[n] = 0;
	return n > 0;
}
static bool ascii(text *t) { for (const char *p = t->p, *e = t->end - p > 512 ? p + 512 : t->end; p < e; p++) if (!*p || (unsigned char)*p > 0xf4) return false; return true; }

// ---- STL, OFF, PLY, OBJ ----

static void readSTL(cl_model *m, const uint8_t *d, size_t n)
{
	uint32_t count = 0;

	m->info.millimeters = true;
	if (n >= 84)
		memcpy(&count, d + 80, 4);
	if (n >= 84 && count && 84 + (uint64_t)count * 50 <= n && !(84 + (uint64_t)count * 50 != n && !strncasecmp((const char *)d, "solid", 5) && memmem(d, n < 1000 ? n : 1000, "facet", 5))) {
		for (uint32_t i = 0; i < count && !m->bad; i++) {
			vec v[3];

			memcpy(v, d + 84 + (size_t)i * 50 + 12, 36);
			uint32_t a = point(m, v[0]), b = point(m, v[1]), c = point(m, v[2]);
			face(m, a, b, c, 0);
		}
		return;
	}
	text t = { (const char *)d, (const char *)d + n };
	int have = 0;
	uint32_t at[3];
	while (t.p < t.end && !m->bad) {
		space(&t, true);
		if (t.end - t.p > 7 && !strncasecmp(t.p, "vertex", 6)) {
			t.p += 6;
			float x = value(&t), y = value(&t), z = value(&t);

			at[have++] = point(m, (vec){ x, y, z });
			if (have == 3) {
				face(m, at[0], at[1], at[2], 0);
				have = 0;
			}
		} else if (t.end - t.p > 9 && !strncasecmp(t.p, "outer", 5))
			have = 0;
		nextLine(&t);
	}
}

static void readOFF(cl_model *m, const uint8_t *d, size_t n)
{
	text t = { (const char *)d, (const char *)d + n };
	char w[32];
	uint32_t first = m->nv, nv, nf;

	word(&t, w, sizeof w, true);
	bool tint = strchr(w, 'C') != NULL;
	#define SKIP do { space(&t, true); if (t.p < t.end && *t.p == '#') { nextLine(&t); continue; } break; } while (1)
	SKIP;
	nv = (uint32_t)value(&t);
	nf = (uint32_t)value(&t);
	nextLine(&t);
	for (uint32_t i = 0; i < nv && t.p < t.end && !m->bad; i++) {
		SKIP;
		float x = value(&t), y = value(&t), z = value(&t);

		point(m, (vec){ x, y, z });
		nextLine(&t);
	}
	for (uint32_t i = 0; i < nf && t.p < t.end && !m->bad; i++) {
		SKIP;
		int k = (int)value(&t);
		uint32_t a = 0, b = 0;
		int64_t from = m->nt;

		for (int j = 0; j < k && j < 1000; j++) {
			uint32_t c = first + (uint32_t)value(&t);

			if (!j) a = c;
			else if (j > 1) face(m, a, b, c, 0);
			b = c;
		}
		space(&t, false);
		if (t.p < t.end && *t.p != '\n' && *t.p != '#') {
			float r = value(&t), g = value(&t), bl = value(&t), k2 = r <= 1 && g <= 1 && bl <= 1 ? 255 : 1;
			uint32_t c = (uint32_t)clamp(r * k2, 0, 255) | (uint32_t)clamp(g * k2, 0, 255) << 8 | (uint32_t)clamp(bl * k2, 0, 255) << 16 | 0xff000000;

			for (int64_t q = from; q < m->nt; q++) {
				uint32_t *v = colors(m, q);
				if (v)
					v[0] = v[1] = v[2] = c;
			}
		}
		nextLine(&t);
	}
	(void)tint;
}

enum { I8, U8, I16, U16, I32, U32, F32, F64 };
static int plyType(const char *w)
{
	static const char *const n[][2] = { { "char", "int8" }, { "uchar", "uint8" }, { "short", "int16" }, { "ushort", "uint16" }, { "int", "int32" }, { "uint", "uint32" }, { "float", "float32" }, { "double", "float64" } };

	for (int i = 0; i < 8; i++)
		if (!strcmp(w, n[i][0]) || !strcmp(w, n[i][1]))
			return i;
	return -1;
}
static const uint8_t wide[8] = { 1, 1, 2, 2, 4, 4, 4, 8 };
typedef struct { int type, list; char name[24]; } property;     // list: Art der Anzahl oder -1
typedef struct { const uint8_t *p, *end; int how; bool over; } source;  // how: 0 Text, 1 klein, 2 groß zuerst
static double plyValue(source *s, int type)
{
	uint8_t b[8] = { 0 };

	if (!s->how) {
		text t = { (const char *)s->p, (const char *)s->end };
		float v = 0;

		space(&t, true);
		if (!real(&t, &v))
			s->over = true;
		s->p = (const uint8_t *)t.p;
		return v;
	}
	int n = wide[type];
	if (s->end - s->p < n) {
		s->over = true;
		return 0;
	}
	for (int i = 0; i < n; i++)
		b[s->how == 1 ? i : n - 1 - i] = s->p[i];
	s->p += n;
	switch (type) {
	case I8: return (int8_t)b[0];
	case U8: return b[0];
	case I16: { int16_t v; memcpy(&v, b, 2); return v; }
	case U16: { uint16_t v; memcpy(&v, b, 2); return v; }
	case I32: { int32_t v; memcpy(&v, b, 4); return v; }
	case U32: { uint32_t v; memcpy(&v, b, 4); return v; }
	case F32: { float v; memcpy(&v, b, 4); return isfinite(v) ? v : 0; }
	default: { double v; memcpy(&v, b, 8); return isfinite(v) ? v : 0; }
	}
}
static void readPLY(cl_model *m, const uint8_t *d, size_t n)
{
	text t = { (const char *)d, (const char *)d + n };
	char w[64];
	struct { char name[24]; uint64_t count; property p[32]; int np; } e[8];
	int ne = 0, how = 0;
	uint32_t *vc = NULL, first = m->nv, rc = 0;
	bool tint = false;

	memset(e, 0, sizeof e);
	while (word(&t, w, sizeof w, true) && strcmp(w, "end_header")) {
		if (!strcmp(w, "format")) {
			word(&t, w, sizeof w, false);
			how = !strcmp(w, "binary_little_endian") ? 1 : !strcmp(w, "binary_big_endian") ? 2 : 0;
		} else if (!strcmp(w, "element") && ne < 8) {
			word(&t, w, sizeof w, false);
			strlcpy(e[ne].name, w, sizeof e[ne].name);
			word(&t, w, sizeof w, false);
			e[ne++].count = strtoull(w, NULL, 10);
		} else if (!strcmp(w, "property") && ne && e[ne - 1].np < 32) {
			property *p = &e[ne - 1].p[e[ne - 1].np];

			p->list = -1;
			word(&t, w, sizeof w, false);
			if (!strcmp(w, "list")) {
				word(&t, w, sizeof w, false);
				p->list = plyType(w);
				word(&t, w, sizeof w, false);
				if (p->list < 0)
					return;
			}
			if ((p->type = plyType(w)) < 0)
				return;
			word(&t, w, sizeof w, false);
			strlcpy(p->name, w, sizeof p->name);
			e[ne - 1].np++;
		}
		nextLine(&t);
	}
	nextLine(&t);
	source s = { (const uint8_t *)t.p, (const uint8_t *)t.end, how, false };
	for (int i = 0; i < ne; i++) {
		bool verts = !strcmp(e[i].name, "vertex"), faces = !strcmp(e[i].name, "face");

		for (uint64_t k = 0; k < e[i].count && !s.over && !m->bad; k++) {
			vec at = { 0, 0, 0 };
			uint32_t c = 0xff000000, a = 0, b = 0;
			int64_t from = m->nt;
			bool fc = false;

			for (int q = 0; q < e[i].np && !s.over; q++) {
				const property *p = &e[i].p[q];
				int count = p->list >= 0 ? (int)plyValue(&s, p->list) : 1;
				bool corners = faces && p->list >= 0 && !strncmp(p->name, "vertex_ind", 10);

				for (int j = 0; j < count && !s.over; j++) {
					double v = plyValue(&s, p->type);

					if (corners) {
						uint32_t x = first + (uint32_t)v;

						if (!j) a = x;
						else if (j > 1) face(m, a, b, x, 0);
						b = x;
					} else if (p->list < 0) {
						const char *z = p->name;
						int part = !strcmp(z, "red") || !strcmp(z, "diffuse_red") ? 0 : !strcmp(z, "green") || !strcmp(z, "diffuse_green") ? 1 : !strcmp(z, "blue") || !strcmp(z, "diffuse_blue") ? 2 : -1;

						if (!strcmp(z, "x")) at.x = (float)v;
						else if (!strcmp(z, "y")) at.y = (float)v;
						else if (!strcmp(z, "z")) at.z = (float)v;
						else if (part >= 0) {
							c |= (uint32_t)clamp((float)(p->type >= F32 ? v * 255 : p->type == U16 ? v / 257 : v), 0, 255) << (8 * part);
							fc = true;
						}
					}
				}
			}
			if (verts) {
				uint32_t x = point(m, at);

				if (fc && grow((void **)&vc, &rc, x - first + 1, 4)) {
					vc[x - first] = c;
					tint = true;
				}
			} else if (faces && fc)
				for (int64_t q = from; q < m->nt; q++) {
					uint32_t *v = colors(m, q);
					if (v)
						v[0] = v[1] = v[2] = c;
				}
		}
	}
	if (!m->nt && m->nv > first) {          // Punktwolke: jeder Punkt ein kleines Kreuz aus Dreiecken
		vec lo = m->pos[first], hi = lo;
		uint32_t count = m->nv - first;

		for (uint32_t i = first; i < first + count; i++) {
			vec p = m->pos[i];
			lo = (vec){ fminf(lo.x, p.x), fminf(lo.y, p.y), fminf(lo.z, p.z) };
			hi = (vec){ fmaxf(hi.x, p.x), fmaxf(hi.y, p.y), fmaxf(hi.z, p.z) };
		}
		vec size = sub(hi, lo);
		float r = sqrtf(dot(size, size)) * clamp(.6f / sqrtf((float)count), .0009f, .01f);
		for (uint32_t i = first; i < first + count && !m->bad; i++)
			for (int k = 0; k < 2; k++) {
				vec p = m->pos[i];
				uint32_t a = point(m, (vec){ p.x - r, p.y, p.z - (k ? r : 0) }), b = point(m, (vec){ p.x + r, p.y + (k ? 0 : r), p.z - (k ? r : 0) }), c = point(m, (vec){ p.x, p.y - (k ? 0 : r), p.z + r });
				int64_t q = face(m, a, b, c, 0);
				uint32_t *v = tint && i - first < rc ? colors(m, q) : NULL;
				if (v)
					v[0] = v[1] = v[2] = vc[i - first];
			}
	} else if (tint)
		for (uint32_t q = 0; q < m->nt; q++) {
			uint32_t *v = colors(m, q);
			for (int k = 0; v && k < 3; k++)
				if (m->tri[q * 3 + k] - first < rc)
					v[k] = vc[m->tri[q * 3 + k] - first];
		}
	free(vc);
}

static uint8_t *load(const char *path, size_t *n)
{
	struct stat st;
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	uint8_t *d = NULL;

	*n = 0;
	if (fd >= 0 && fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size <= LARGEST && (d = malloc((size_t)st.st_size + 1))) {
		while (*n < (size_t)st.st_size) {
			ssize_t r = read(fd, d + *n, (size_t)st.st_size - *n);

			if (r <= 0)
				break;
			*n += (size_t)r;
		}
		d[*n] = 0;
	}
	if (fd >= 0)
		close(fd);
	return d;
}
// Nachbardatei (Material, Textur, Puffer): nur aus demselben Ordner oder darunter
static uint8_t *beside(const char *path, const char *name, size_t *n)
{
	char full[4096], *d;
	const char *slash = strrchr(path, '/');

	if (*name == '/' || strstr(name, "..") || snprintf(full, sizeof full, "%.*s%s", slash ? (int)(slash - path + 1) : 0, path, name) >= (int)sizeof full)
		return NULL;
	for (d = full; *d; d++)
		if (*d == '\\')
			*d = '/';
	char *w = full;                 // %20 und Verwandte
	for (char *r = full; *r; r++)
		if (*r == '%' && isxdigit((unsigned char)r[1]) && isxdigit((unsigned char)r[2])) {
			char two[3] = { r[1], r[2], 0 };
			*w++ = (char)strtol(two, NULL, 16);
			r += 2;
		} else
			*w++ = *r;
	*w = 0;
	return load(full, n);
}

typedef struct { char name[128]; int paint; } named;
static void readMTL(cl_model *m, const char *path, const char *file, named **list, int *count)
{
	size_t n;
	uint8_t *d = beside(path, file, &n);
	text t = { (const char *)d, (const char *)d + n };
	paint *p = NULL;
	char w[512];

	while (d && word(&t, w, sizeof w, true)) {
		if (!strcmp(w, "newmtl")) {
			named *v = realloc(*list, (size_t)(*count + 1) * sizeof *v);

			word(&t, w, sizeof w, false);
			if (!v)
				break;
			*list = v;
			strlcpy(v[*count].name, w, sizeof v->name);
			v[(*count)++].paint = paintOf(m, .6f, .6f, .6f, 1);
			p = &m->paints[m->np - 1];
		} else if (p && !strcmp(w, "Kd")) {
			for (int i = 0; i < 3; i++)
				p->c[i] = toLinear(clamp(value(&t), 0, 1));
		} else if (p && !strcmp(w, "d")) {
			p->c[3] = clamp(value(&t), 0, 1);
			p->clear = p->c[3] < .98f;
		} else if (p && !strcmp(w, "Tr")) {
			p->c[3] = 1 - clamp(value(&t), 0, 1);
			p->clear = p->c[3] < .98f;
		} else if (p && !strcmp(w, "Ns"))
			p->rough = sqrtf(2 / (clamp(value(&t), 1, 2000) + 2));
		else if (p && !strcmp(w, "map_Kd")) {
			size_t k = 0, size;
			uint8_t *picture;

			space(&t, false);
			while (t.p < t.end && *t.p != '\n' && *t.p != '\r' && k + 1 < sizeof w)
				w[k++] = *t.p++;
			w[k] = 0;
			if ((picture = beside(path, w, &size))) {
				p->texture = addImage(m, picture, size);
				if (p->texture >= 0)
					p->c[0] = p->c[1] = p->c[2] = 1;
				free(picture);
			}
		}
		nextLine(&t);
	}
	free(d);
}
static void readOBJ(cl_model *m, const uint8_t *d, size_t n, const char *path)
{
	text t = { (const char *)d, (const char *)d + n };
	vec *vn = NULL;
	float *vt = NULL;
	uint32_t nn = 0, rn = 0, nt = 0, rt = 0, rc = 0, *vc = NULL, first = m->nv;
	named *list = NULL;
	int count = 0, now = 0;
	bool tint = false, allNormals = true;
	char w[512];

	m->yUp = true;
	while (t.p < t.end && !m->bad) {
		space(&t, true);
		if (t.p >= t.end)
			break;
		if (*t.p == 'v' && t.end - t.p > 2) {
			char k = t.p[1];

			t.p += k == ' ' || k == '\t' ? 1 : 2;
			if (k == 'n') {
				vec v = { value(&t), 0, 0 };
				v.y = value(&t), v.z = value(&t);
				if (grow((void **)&vn, &rn, nn + 1, sizeof v)) vn[nn++] = v;
			} else if (k == 't') {
				float a = value(&t), b = value(&t);
				if (grow((void **)&vt, &rt, nt + 1, 8)) { vt[nt * 2] = a; vt[nt * 2 + 1] = 1 - b; nt++; }
			} else {
				vec v = { value(&t), 0, 0 };
				v.y = value(&t), v.z = value(&t);
				uint32_t x = point(m, v) - first;
				space(&t, false);
				if (t.p < t.end && *t.p != '\n' && *t.p != '#') {       // Farbe hinter dem Punkt
					float r = value(&t);

					space(&t, false);
					if (t.p < t.end && *t.p != '\n') {
						float g = value(&t), b = value(&t);

						if (grow((void **)&vc, &rc, x + 1, 4)) {
							vc[x] = 0xff000000 | (uint32_t)(clamp(r, 0, 1) * 255) | (uint32_t)(clamp(g, 0, 1) * 255) << 8 | (uint32_t)(clamp(b, 0, 1) * 255) << 16;
							tint = true;
						}
					}
				}
			}
		} else if (*t.p == 'f' && t.end - t.p > 2 && (t.p[1] == ' ' || t.p[1] == '\t')) {
			int64_t v[3][3] = { { 0 } };

			t.p++;
			for (int k = 0; k < 4096; k++) {
				int64_t c[3] = { 0, 0, 0 };
				int part = 0;

				space(&t, false);
				if (t.p >= t.end || *t.p == '\n' || *t.p == '#')
					break;
				for (; t.p < t.end && part < 3; t.p++) {
					bool minus = *t.p == '-';
					int64_t x = 0;
					bool any = false;

					if (minus)
						t.p++;
					for (; t.p < t.end && *t.p >= '0' && *t.p <= '9'; t.p++, any = true)
						if (x < 1ll << 40)
							x = x * 10 + *t.p - '0';
					if (any) {
						int64_t have = part == 0 ? m->nv - first : part == 1 ? nt : nn;
						c[part] = minus ? have - x + 1 : x;
					}
					part++;
					if (t.p >= t.end || *t.p != '/')
						break;
				}
				if (t.p < t.end && !isspace((unsigned char)*t.p))
					while (t.p < t.end && !isspace((unsigned char)*t.p))
						t.p++;
				memcpy(v[k < 2 ? k : 2], c, sizeof c);
				if (k < 2)
					continue;
				if (v[0][0] > 0 && v[1][0] > 0 && v[2][0] > 0) {
					int64_t q = face(m, first + (uint32_t)(v[0][0] - 1), first + (uint32_t)(v[1][0] - 1), first + (uint32_t)(v[2][0] - 1), now);
					bool uvs = nt > 0, ns = nn > 0;

					for (int i = 0; i < 3; i++) {
						uvs &= v[i][1] > 0 && v[i][1] <= nt;
						ns &= v[i][2] > 0 && v[i][2] <= nn;
					}
					if (uvs) {
						float *u = points(m, q);
						for (int i = 0; u && i < 3; i++)
							memcpy(u + i * 2, vt + (v[i][1] - 1) * 2, 8);
					}
					allNormals &= ns;
					for (int i = 0; ns && i < 3; i++)
						normal(m, q, i, vn[v[i][2] - 1]);
				}
				memcpy(v[1], v[2], sizeof v[2]);
			}
		} else if (word(&t, w, sizeof w, false)) {
			if (!strcmp(w, "usemtl")) {
				word(&t, w, sizeof w, false);
				now = 0;
				for (int i = 0; i < count; i++)
					if (!strcmp(list[i].name, w))
						now = list[i].paint;
			} else if (!strcmp(w, "mtllib")) {
				size_t k = 0;

				space(&t, false);
				while (t.p < t.end && *t.p != '\n' && *t.p != '\r' && k + 1 < sizeof w)
					w[k++] = *t.p++;
				w[k] = 0;
				readMTL(m, path, w, &list, &count);
			}
		}
		nextLine(&t);
	}
	m->given = allNormals && m->nrm;
	if (tint)
		for (uint32_t q = 0; q < m->nt; q++) {
			uint32_t *v = colors(m, q);
			for (int k = 0; v && k < 3; k++)
				if (m->tri[q * 3 + k] - first < rc && vc[m->tri[q * 3 + k] - first])
					v[k] = vc[m->tri[q * 3 + k] - first];
		}
	free(vn);
	free(vt);
	free(vc);
	free(list);
}

// ---- ZIP und XML ----

static uint32_t le32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint32_t le16(const uint8_t *p) { return p[0] | p[1] << 8; }
static uint64_t le64(const uint8_t *p) { return le32(p) | (uint64_t)le32(p + 4) << 32; }

typedef struct { const uint8_t *d; size_t n; uint64_t at, count; } archive;

static bool openZip(archive *z, const uint8_t *d, size_t n)
{
	*z = (archive){ d, n, 0, 0 };
	if (n < 22 || memcmp(d, "PK", 2))
		return false;
	for (size_t i = n - 22, stop = n > 70000 ? n - 70000 : 0; ; i--) {
		if (le32(d + i) == 0x06054b50) {
			z->count = le16(d + i + 10);
			z->at = le32(d + i + 16);
			if (i >= 20 && le32(d + i - 20) == 0x07064b50) {
				uint64_t e = le64(d + i - 12);

				if (e + 56 <= n && le32(d + e) == 0x06064b50) {
					z->count = le64(d + e + 32);
					z->at = le64(d + e + 48);
				}
			}
			return z->at < n;
		}
		if (i == stop)
			return false;
	}
}
static uint8_t *entry(const archive *z, const char *name, size_t *out)
{
	uint64_t p = z->at;

	if (*name == '/')
		name++;
	for (uint64_t i = 0; i < z->count && p + 46 <= z->n && le32(z->d + p) == 0x02014b50; i++) {
		const uint8_t *e = z->d + p;
		uint64_t nl = le16(e + 28), xl = le16(e + 30), cl = le16(e + 32), packed = le32(e + 20), size = le32(e + 24), at = le32(e + 42);

		if (p + 46 + nl + xl + cl > z->n)
			break;
		if (nl == strlen(name) && !strncasecmp((const char *)e + 46, name, nl)) {
			for (uint64_t x = 0; x + 4 <= xl;) {
				const uint8_t *q = e + 46 + nl + x;
				uint64_t l = le16(q + 2), o = 4;

				if (le16(q) == 1 && x + 4 + l <= xl) {
					if (size == 0xffffffff && o + 8 <= l + 4) { size = le64(q + o); o += 8; }
					if (packed == 0xffffffff && o + 8 <= l + 4) { packed = le64(q + o); o += 8; }
					if (at == 0xffffffff && o + 8 <= l + 4) at = le64(q + o);
				}
				x += 4 + l;
			}
			if (at + 30 > z->n || size > (uint64_t)LARGEST)
				return NULL;
			at += 30 + le16(z->d + at + 26) + (uint64_t)le16(z->d + at + 28);
			if (at > z->n || packed > z->n - at)
				return NULL;
			uint8_t *d = malloc(size + 1);
			if (!d)
				return NULL;
			d[size] = 0;
			*out = size;
			if (le16(e + 10) == 0 && packed == size) {
				memcpy(d, z->d + at, size);
				return d;
			}
			z_stream s = { .next_in = (Bytef *)(uintptr_t)(z->d + at), .avail_in = (uInt)packed, .next_out = d, .avail_out = (uInt)size };
			if (le16(e + 10) == 8 && inflateInit2(&s, -15) == Z_OK) {
				int r = inflate(&s, Z_FINISH);

				inflateEnd(&s);
				if (r == Z_STREAM_END && s.total_out == size)
					return d;
			}
			free(d);
			return NULL;
		}
		p += 46 + nl + xl + cl;
	}
	return NULL;
}

typedef struct { const char *p, *end, *attrs, *attrsEnd, *inner, *innerEnd; char name[48]; bool open, close; } xml;

static bool tag(xml *x)                 // der nächste; inner = der Text davor
{
	for (;;) {
		const char *q = memchr(x->p, '<', (size_t)(x->end - x->p));

		if (!q || q + 1 >= x->end)
			return false;
		x->inner = x->p;
		x->innerEnd = q;
		q++;
		if (*q == '!' || *q == '?') {
			const char *stop = x->end - q > 3 && !memcmp(q, "!--", 3) ? "-->" : ">";
			const char *e = memmem(q, (size_t)(x->end - q), stop, strlen(stop));

			if (!e)
				return false;
			x->p = e + strlen(stop);
			continue;
		}
		x->close = *q == '/';
		x->open = !x->close;
		q += x->close;
		const char *from = q;
		while (q < x->end && !isspace((unsigned char)*q) && *q != '>' && *q != '/') {
			if (*q == ':')
				from = q + 1;
			q++;
		}
		size_t n = (size_t)(q - from) < sizeof x->name - 1 ? (size_t)(q - from) : sizeof x->name - 1;
		memcpy(x->name, from, n);
		x->name[n] = 0;
		x->attrs = q;
		for (char quote = 0; q < x->end; q++)
			if (quote)
				quote = *q == quote ? 0 : quote;
			else if (*q == '"' || *q == '\'')
				quote = *q;
			else if (*q == '>')
				break;
		if (q >= x->end)
			return false;
		x->attrsEnd = q;
		if (q[-1] == '/' && x->open) {
			x->close = true;
			x->attrsEnd--;
		}
		x->p = q + 1;
		return true;
	}
}
static bool find(const xml *x, const char *name, text *out)
{
	size_t n = strlen(name);

	for (const char *p = x->attrs; p < x->attrsEnd;) {
		while (p < x->attrsEnd && isspace((unsigned char)*p))
			p++;
		const char *k = p;
		while (p < x->attrsEnd && *p != '=' && !isspace((unsigned char)*p)) {
			if (*p == ':')
				k = p + 1;
			p++;
		}
		size_t len = (size_t)(p - k);
		while (p < x->attrsEnd && (*p == '=' || isspace((unsigned char)*p)))
			p++;
		if (p >= x->attrsEnd || (*p != '"' && *p != '\''))
			return false;
		const char *v = p + 1, *e = memchr(v, *p, (size_t)(x->attrsEnd - v));
		if (!e)
			return false;
		if (len == n && !memcmp(k, name, n)) {
			*out = (text){ v, e };
			return true;
		}
		p = e + 1;
	}
	return false;
}
static bool get(const xml *x, const char *name, char *to, size_t room)
{
	text t;
	size_t n;

	*to = 0;
	if (!find(x, name, &t))
		return false;
	n = (size_t)(t.end - t.p) < room - 1 ? (size_t)(t.end - t.p) : room - 1;
	memcpy(to, t.p, n);
	to[n] = 0;
	return true;
}
static float real_(const xml *x, const char *name, float other) { text t; float v; return find(x, name, &t) && (space(&t, true), real(&t, &v)) ? v : other; }
static int whole(const xml *x, const char *name, int other)
{
	text t;
	int64_t v = 0;

	if (!find(x, name, &t) || t.p >= t.end || *t.p < '0' || *t.p > '9')
		return other;
	for (; t.p < t.end && *t.p >= '0' && *t.p <= '9'; t.p++)
		if (v < 1ll << 31)
			v = v * 10 + *t.p - '0';
	return v > INT32_MAX ? other : (int)v;
}

// ---- 3MF ----

typedef struct { int object; char path[96]; mat t; } component;
typedef struct { int id, pid, pindex, nc, filament; char path[96]; cl_model part; component *c; bool used; } thing;
typedef struct { int id, first, count; char path[96]; } palette;
typedef struct { int object, part, filament; } choice;
typedef struct {
	cl_model *m;
	thing *t;
	palette *p;
	component *items;
	choice *choices;
	int nt, np, ni, nc, filaments, nf;      // filaments: erstes Material der Druckfarben
	uint64_t made;
} package;

static mat matrix3MF(const xml *x)
{
	float v[12];
	text t;
	mat r = same;

	if (!find(x, "transform", &t))
		return r;
	for (int i = 0; i < 12; i++) {
		space(&t, true);
		if (!real(&t, &v[i]))
			return same;
	}
	for (int i = 0; i < 3; i++) {
		for (int k = 0; k < 3; k++)
			r.m[i * 4 + k] = v[k * 3 + i];
		r.m[i * 4 + 3] = v[9 + i];
	}
	return r;
}
static bool more(void **p, size_t size, int n)
{
	void *q = realloc(*p, size * (n ? (size_t)n * 2 : 1));

	if (q)
		*p = q;
	return q != NULL;
}
#define MORE(list, n) (((n) & ((n) - 1)) || more((void **)&(list), sizeof *(list), (n)))        // verdoppeln, wenn n eine Zweierpotenz ist

// Farbe von Hand aufgemalt (Bambu Studio, PrusaSlicer): je Dreieck eine Folge von Hexziffern, die es weiter zerlegt
typedef struct { const char *p, *end; } nibbles;
static int nibble(nibbles *s)
{
	if (s->p >= s->end)
		return -1;
	int c = tolower((unsigned char)*--s->end);
	return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}
static void painted(package *k, cl_model *q, nibbles *s, const uint32_t v[3], int deep, int own)
{
	int code = nibble(s), sides = code & 3, state;

	if (code < 0 || deep > 12)
		return;
	if (!sides) {
		state = code >> 2;
		if (state == 3) {
			int more = nibble(s);
			state = 3 + (more < 0 ? 0 : more);
		}
		face(q, v[0], v[1], v[2], state > 0 && state <= k->nf ? k->filaments + state - 1 : own);
		return;
	}
	uint32_t w[6];
	int special = code >> 2;
	for (int i = 0; i < 3; i++)
		w[i] = v[(special + i) % 3];
	#define HALF(a, b) point(q, (vec){ (q->pos[a].x + q->pos[b].x) / 2, (q->pos[a].y + q->pos[b].y) / 2, (q->pos[a].z + q->pos[b].z) / 2 })
	uint32_t child[4][3];
	int n;
	if (sides == 1) {
		uint32_t h = HALF(w[1], w[2]);
		uint32_t c[2][3] = { { w[0], w[1], h }, { h, w[2], w[0] } };
		memcpy(child, c, sizeof c), n = 2;
	} else if (sides == 2) {
		uint32_t a = HALF(w[0], w[1]), b = HALF(w[0], w[2]);
		uint32_t c[3][3] = { { w[0], a, b }, { a, w[1], b }, { w[1], w[2], b } };
		memcpy(child, c, sizeof c), n = 3;
	} else {
		uint32_t a = HALF(w[0], w[1]), b = HALF(w[1], w[2]), d = HALF(w[2], w[0]);
		uint32_t c[4][3] = { { w[0], a, d }, { a, w[1], b }, { b, w[2], d }, { a, b, d } };
		memcpy(child, c, sizeof c), n = 4;
	}
	for (int i = n - 1; i >= 0 && !q->bad; i--)
		painted(k, q, s, child[i], deep + 1, own);
}

static void read3MF(package *k, const char *path, const uint8_t *d, size_t n)
{
	xml x = { (const char *)d, (const char *)d + n };
	thing *o = NULL;
	palette *g = NULL;
	char v[96];
	float unitScale = 1;
	uint32_t base = 0;

	while (tag(&x) && !k->m->bad) {
		if (!x.open) {
			if (!strcmp(x.name, "object"))
				o = NULL;
			continue;
		}
		if (!strcmp(x.name, "vertex") && o) {
			point(&o->part, (vec){ real_(&x, "x", 0) * unitScale, real_(&x, "y", 0) * unitScale, real_(&x, "z", 0) * unitScale });
		} else if (!strcmp(x.name, "triangle") && o) {
			int a = whole(&x, "v1", -1), b = whole(&x, "v2", -1), c = whole(&x, "v3", -1), pid = whole(&x, "pid", o->pid), p1 = whole(&x, "p1", o->pindex);
			int p2 = whole(&x, "p2", p1), p3 = whole(&x, "p3", p1), own = 65535;       // 65535: bekommt die Farbe seines Teils
			const palette *use = NULL;
			text s;

			if (a < 0 || b < 0 || c < 0 || (uint32_t)a >= o->part.nv || (uint32_t)b >= o->part.nv || (uint32_t)c >= o->part.nv)
				continue;
			for (int i = 0; pid >= 0 && i < k->np && !use; i++)
				if (k->p[i].id == pid && !strcmp(k->p[i].path, path))
					use = &k->p[i];
			if (use && p1 >= 0 && p1 < use->count)
				own = use->first + p1;
			if ((find(&x, "paint_color", &s) || find(&x, "mmu_segmentation", &s)) && k->nf) {
				painted(k, &o->part, &(nibbles){ s.p, s.end }, (uint32_t[]){ (uint32_t)a, (uint32_t)b, (uint32_t)c }, 0, own);
				continue;
			}
			int64_t t = face(&o->part, (uint32_t)a, (uint32_t)b, (uint32_t)c, own);
			if (use && own != 65535 && (p2 != p1 || p3 != p1) && p2 >= 0 && p3 >= 0 && p2 < use->count && p3 < use->count) {
				uint32_t *w = colors(&o->part, t);
				int q[3] = { p1, p2, p3 };

				for (int i = 0; w && i < 3; i++) {
					const float *f = k->m->paints[use->first + q[i]].c;
					w[i] = 0xff000000;
					for (int j = 0; j < 3; j++)
						w[i] |= (uint32_t)(powf(f[j], 1 / 2.2f) * 255 + .5f) << (8 * j);
				}
			}
		} else if (!strcmp(x.name, "object")) {
			if (!MORE(k->t, k->nt))
				return;
			o = &k->t[k->nt++];
			memset(o, 0, sizeof *o);
			o->id = whole(&x, "id", -1);
			o->pid = whole(&x, "pid", -1);
			o->pindex = whole(&x, "pindex", 0);
			strlcpy(o->path, path, sizeof o->path);
		} else if (!strcmp(x.name, "component") && o) {
			if (!MORE(o->c, o->nc))
				return;
			component *c = &o->c[o->nc++];
			c->object = whole(&x, "objectid", -1);
			c->t = matrix3MF(&x);
			for (int i = 3; i < 12; i += 4)
				c->t.m[i] *= unitScale;
			if (get(&x, "path", v, sizeof v))
				strlcpy(c->path, v, sizeof c->path);
			else
				strlcpy(c->path, path, sizeof c->path);
		} else if (!strcmp(x.name, "item")) {
			if (!MORE(k->items, k->ni))
				return;
			component *c = &k->items[k->ni++];
			c->object = whole(&x, "objectid", -1);
			c->t = matrix3MF(&x);
			for (int i = 3; i < 12; i += 4)
				c->t.m[i] *= unitScale;
			strlcpy(c->path, get(&x, "path", v, sizeof v) ? v : path, sizeof c->path);
		} else if (!strcmp(x.name, "basematerials") || !strcmp(x.name, "colorgroup")) {
			if (!MORE(k->p, k->np))
				return;
			g = &k->p[k->np++];
			*g = (palette){ whole(&x, "id", -1), k->m->np, 0, "" };
			strlcpy(g->path, path, sizeof g->path);
		} else if ((!strcmp(x.name, "base") || !strcmp(x.name, "color")) && g) {
			float c[4] = { .5f, .5f, .5f, 1 };

			if (get(&x, *x.name == 'b' ? "displaycolor" : "color", v, sizeof v))
				hexColor(v, c);
			paintOf(k->m, c[0], c[1], c[2], c[3]);
			g->count = k->m->np - g->first;
		} else if (!strcmp(x.name, "model") && get(&x, "unit", v, sizeof v))
			unitScale = !strcmp(v, "micron") ? .001f : !strcmp(v, "centimeter") ? 10 : !strcmp(v, "inch") ? 25.4f : !strcmp(v, "foot") ? 304.8f : !strcmp(v, "meter") ? 1000 : 1;
	}
	(void)base;
}
static int chosen(const package *k, int object, int part)
{
	int r = -1;

	for (int i = 0; i < k->nc; i++)
		if (k->choices[i].object == object && (k->choices[i].part == part || (k->choices[i].part < 0 && r < 0)))
			r = k->choices[i].filament;
	return r;
}
static void place3MF(package *k, const component *c, const mat *outer, int top, int filament, int deep)
{
	thing *o = NULL;
	mat t = times(outer, &c->t);
	cl_model *m = k->m;

	for (int i = 0; i < k->nt && !o; i++)
		if (k->t[i].id == c->object && !strcasecmp(k->t[i].path + (k->t[i].path[0] == '/'), c->path + (c->path[0] == '/')))
			o = &k->t[i];
	if (!o || deep > 8 || ++k->made > 100000 || m->bad)
		return;
	o->used = true;
	if (top < 0)
		top = o->id;
	int f = chosen(k, top, deep ? o->id : -1);
	if (f >= 0)
		filament = f;
	int own = filament > 0 && filament <= k->nf ? k->filaments + filament - 1 : 0;
	uint32_t first = m->nv;
	for (uint32_t i = 0; i < o->part.nv && !m->bad; i++)
		point(m, apply(&t, o->part.pos[i]));
	bool flip = t.m[0] * (t.m[5] * t.m[10] - t.m[6] * t.m[9]) - t.m[1] * (t.m[4] * t.m[10] - t.m[6] * t.m[8]) + t.m[2] * (t.m[4] * t.m[9] - t.m[5] * t.m[8]) < 0;
	for (uint32_t i = 0; i < o->part.nt && !m->bad; i++) {
		const uint32_t *v = o->part.tri + (size_t)i * 3;
		int64_t q = face(m, first + v[0], first + v[flip ? 2 : 1], first + v[flip ? 1 : 2], o->part.mat[i] == 65535 ? own : o->part.mat[i]);

		if (i < o->part.rcol) {
			uint32_t *w = colors(m, q);
			const uint32_t *s = o->part.col + (size_t)i * 3;
			if (w)
				w[0] = s[0], w[1] = s[flip ? 2 : 1], w[2] = s[flip ? 1 : 2];
		}
	}
	for (int i = 0; i < o->nc; i++)
		place3MF(k, &o->c[i], &t, top, filament, deep + 1);
}
static void filamentColors(package *k, const char *s, size_t n)     // "filament_colour": ["#FFFFFF", …] oder "; filament_colour = #…;#…"
{
	const char *p = memmem(s, n, "filament_colour", 15), *end;

	if (!p || k->nf)
		return;
	p += 15;
	end = p;
	while (end < s + n && *end != ']' && *end != '\n' + (memchr(p, '[', (size_t)(s + n - p) < 8 ? (size_t)(s + n - p) : 8) != NULL) * 1000)
		end++;
	k->filaments = k->m->np;
	for (; p < end && k->nf < 64; p++)
		if (*p == '#') {
			char v[12] = "";
			float c[4];
			size_t len = (size_t)(end - p) < 10 ? (size_t)(end - p) : 10;

			memcpy(v, p, len);
			v[1 + strspn(v + 1, "0123456789abcdefABCDEF")] = 0;
			if (hexColor(v, c)) {
				paintOf(k->m, c[0], c[1], c[2], c[3]);
				k->nf++;
			}
		}
}
static void readPackage(cl_model *m, const archive *z)
{
	static const char root[] = "/3D/3dmodel.model";
	package k = { .m = m };
	size_t n;
	uint8_t *d;
	char v[64];

	m->info.millimeters = true;
	if ((d = entry(z, "Metadata/project_settings.config", &n)) || (d = entry(z, "Metadata/Slic3r_PE.config", &n)))
		filamentColors(&k, (const char *)d, n);
	free(d);
	if ((d = entry(z, "Metadata/model_settings.config", &n))) {
		xml x = { (const char *)d, (const char *)d + n };
		int object = -1, part = -1;

		while (tag(&x)) {
			if (x.open && !strcmp(x.name, "object"))
				object = whole(&x, "id", -1), part = -1;
			else if (x.open && !strcmp(x.name, "part"))
				part = whole(&x, "id", -1);
			else if (x.open && !strcmp(x.name, "metadata") && object >= 0 && get(&x, "key", v, sizeof v) && !strcmp(v, "extruder")) {
				if (!MORE(k.choices, k.nc))
					break;
				k.choices[k.nc++] = (choice){ object, part, whole(&x, "value", 1) };
			}
			if (x.close && !strcmp(x.name, "part"))
				part = -1;
			else if (x.close && !strcmp(x.name, "object"))
				object = -1;
		}
		free(d);
	}
	if ((d = entry(z, root, &n)))
		read3MF(&k, root, d, n);
	free(d);
	for (int i = 0; i < k.nt; i++)          // Teile in eigenen Dateien (Bambu Studio)
		for (int c = 0; c < k.t[i].nc; c++) {
			char path[96];
			bool known = false;

			strlcpy(path, k.t[i].c[c].path, sizeof path);
			for (int j = 0; j < k.nt; j++)
				known |= !strcasecmp(k.t[j].path, path);
			if (!known && k.nt < 5000 && (d = entry(z, path, &n))) {
				read3MF(&k, path, d, n);
				free(d);
			}
		}
	if (!k.nf && k.nc == 0)
		k.filaments = 0;
	for (int i = 0; i < k.ni; i++)
		place3MF(&k, &k.items[i], &same, -1, k.nf ? 1 : 0, 0);
	if (!m->nt)
		for (int i = 0; i < k.nt; i++)
			if (!k.t[i].used && k.t[i].part.nt) {
				component c = { .object = k.t[i].id, .t = same };

				strlcpy(c.path, k.t[i].path, sizeof c.path);
				place3MF(&k, &c, &same, -1, k.nf ? 1 : 0, 0);
			}
	for (int i = 0; i < k.nt; i++) {
		m->bad |= k.t[i].part.bad;
		free(k.t[i].part.pos);
		free(k.t[i].part.tri);
		free(k.t[i].part.mat);
		free(k.t[i].part.col);
		free(k.t[i].c);
	}
	free(k.t);
	free(k.p);
	free(k.items);
	free(k.choices);
}

static void readAMF(cl_model *m, const uint8_t *d, size_t n)
{
	xml x = { (const char *)d, (const char *)d + n };
	uint32_t first = 0;
	vec p = { 0, 0, 0 };
	float c[4] = { .6f, .6f, .6f, 1 }, v[3] = { -1, -1, -1 };
	int now = 0;
	bool tint = false;

	m->info.millimeters = true;
	while (tag(&x) && !m->bad) {
		text t = { x.inner, x.innerEnd };
		float f = 0;

		if (x.open && !strcmp(x.name, "mesh"))
			first = m->nv, now = 0;
		if (x.open && (!strcmp(x.name, "color") || !strcmp(x.name, "volume")))
			tint = *x.name == 'c';
		if (!x.close)
			continue;
		space(&t, true);
		real(&t, &f);
		if (!x.name[1]) {
			switch (x.name[0]) {
			case 'x': p.x = f; break;
			case 'y': p.y = f; break;
			case 'z': p.z = f; break;
			case 'r': c[0] = toLinear(clamp(f, 0, 1)); break;
			case 'g': c[1] = toLinear(clamp(f, 0, 1)); break;
			case 'b': c[2] = toLinear(clamp(f, 0, 1)); break;
			}
		} else if (!strcmp(x.name, "vertex"))
			point(m, p);
		else if (x.name[0] == 'v' && x.name[1] >= '1' && x.name[1] <= '3' && !x.name[2])
			v[x.name[1] - '1'] = f;
		else if (!strcmp(x.name, "color") && tint)
			now = paintOf(m, c[0], c[1], c[2], 1);
		else if (!strcmp(x.name, "triangle") && v[0] >= 0 && v[1] >= 0 && v[2] >= 0)
			face(m, first + (uint32_t)v[0], first + (uint32_t)v[1], first + (uint32_t)v[2], now);
	}
}

// ---- glTF ----

typedef struct json { char *key, *s; double v; struct json *items; int n; char type; } json;   // n Zahl, s Text, a Liste, o Objekt, b wahr/falsch, 0 nichts
typedef struct { char *p, *end; int left; } parser;

static void blank(parser *q) { while (q->p < q->end && isspace((unsigned char)*q->p)) q->p++; }
static char *string(parser *q)
{
	char *from = ++q->p, *w = from;

	while (q->p < q->end && *q->p != '"') {
		if (*q->p == '\\' && q->p + 1 < q->end) {
			q->p++;
			if (*q->p == 'u' && q->end - q->p > 4) {
				*w++ = '?';
				q->p += 5;
				continue;
			}
			*w++ = *q->p == 'n' ? '\n' : *q->p == 't' ? '\t' : *q->p;
			q->p++;
		} else
			*w++ = *q->p++;
	}
	if (q->p < q->end)
		q->p++;
	*w = 0;
	return from;
}
static void drop(json *j) { for (int i = 0; i < j->n; i++) drop(&j->items[i]); free(j->items); j->items = NULL; j->n = 0; }
static bool parse(parser *q, json *j, int deep)
{
	blank(q);
	if (q->p >= q->end || deep > 60 || --q->left < 0)
		return false;
	char c = *q->p;
	if (c == '{' || c == '[') {
		char stop = c == '{' ? '}' : ']';
		int room = 0;

		j->type = c == '{' ? 'o' : 'a';
		q->p++;
		for (;;) {
			blank(q);
			if (q->p >= q->end)
				return false;
			if (*q->p == stop) {
				q->p++;
				return true;
			}
			if (*q->p == ',') {
				q->p++;
				continue;
			}
			if (j->n == room) {
				json *more = realloc(j->items, (size_t)(room = room ? room * 2 : 4) * sizeof *more);

				if (!more)
					return false;
				j->items = more;
			}
			json *k = &j->items[j->n++];
			memset(k, 0, sizeof *k);
			if (c == '{') {
				if (*q->p != '"')
					return false;
				k->key = string(q);
				blank(q);
				if (q->p >= q->end || *q->p != ':')
					return false;
				q->p++;
			}
			if (!parse(q, k, deep + 1))
				return false;
		}
	}
	if (c == '"') {
		j->type = 's';
		j->s = string(q);
		return true;
	}
	if (c == 't' || c == 'f' || c == 'n') {
		j->type = c == 'n' ? 0 : 'b';
		j->v = c == 't';
		while (q->p < q->end && isalpha((unsigned char)*q->p))
			q->p++;
		return true;
	}
	char *e;
	j->type = 'n';
	j->v = strtod(q->p, &e);
	if (e == q->p)
		return false;
	q->p = e;
	return true;
}
static const json none;
static const json *at(const json *j, const char *key)
{
	for (int i = 0; j->type == 'o' && i < j->n; i++)
		if (!strcmp(j->items[i].key, key))
			return &j->items[i];
	return &none;
}
static const json *item(const json *j, int i) { return j->type == 'a' && i >= 0 && i < j->n ? &j->items[i] : &none; }
static int count(const json *j, const char *key, int other) { const json *k = at(j, key); return k->type == 'n' && k->v >= 0 && k->v < 2e9 ? (int)k->v : other; }
static float part(const json *j, int i, float other) { const json *k = item(j, i); return k->type == 'n' ? (float)k->v : other; }

typedef struct { uint8_t *d; size_t n; bool own; } blob;
typedef struct { const uint8_t *p; size_t stride; uint32_t n; int type, comps; bool norm; } stream;
typedef struct { cl_model *m; const json *root; blob *b; int nb; int *images, *paints; mat *world; int nn; uint64_t placed; } scene;

static uint8_t *unbase64(const char *s, size_t *n)
{
	uint8_t *d = malloc(strlen(s) * 3 / 4 + 4);
	uint32_t v = 0;
	int bits = 0;

	*n = 0;
	for (; d && *s && *s != '='; s++) {
		int c = *s >= 'A' && *s <= 'Z' ? *s - 'A' : *s >= 'a' && *s <= 'z' ? *s - 'a' + 26 : *s >= '0' && *s <= '9' ? *s - '0' + 52 : *s == '+' || *s == '-' ? 62 : *s == '/' || *s == '_' ? 63 : -1;

		if (c < 0)
			continue;
		v = v << 6 | (uint32_t)c;
		if ((bits += 6) >= 8)
			d[(*n)++] = (uint8_t)(v >> (bits -= 8));
	}
	return d;
}
static bool view(const scene *s, int i, const uint8_t **p, size_t *n, size_t *stride)
{
	const json *v = item(at(s->root, "bufferViews"), i);
	int b = count(v, "buffer", -1);
	size_t from = (size_t)count(v, "byteOffset", 0), len = (size_t)count(v, "byteLength", 0);

	if (b < 0 || b >= s->nb || !s->b[b].d || from > s->b[b].n || len > s->b[b].n - from)
		return false;
	*p = s->b[b].d + from;
	*n = len;
	*stride = (size_t)count(v, "byteStride", 0);
	return true;
}
static bool accessor(const scene *s, const json *index, stream *out)
{
	static const struct { const char *name; int n; } kinds[] = { { "SCALAR", 1 }, { "VEC2", 2 }, { "VEC3", 3 }, { "VEC4", 4 }, { "MAT4", 16 } };
	const json *a = index->type == 'n' ? item(at(s->root, "accessors"), (int)index->v) : &none, *t = at(a, "type");
	size_t n, stride, size, from = (size_t)count(a, "byteOffset", 0);

	memset(out, 0, sizeof *out);
	for (size_t i = 0; t->s && i < sizeof kinds / sizeof kinds[0]; i++)
		if (!strcmp(t->s, kinds[i].name))
			out->comps = kinds[i].n;
	switch (count(a, "componentType", 0)) {
	case 5120: out->type = I8; break;
	case 5121: out->type = U8; break;
	case 5122: out->type = I16; break;
	case 5123: out->type = U16; break;
	case 5125: out->type = U32; break;
	case 5126: out->type = F32; break;
	default: return false;
	}
	out->n = (uint32_t)count(a, "count", 0);
	out->norm = at(a, "normalized")->v != 0;
	if (!out->comps || !out->n || !view(s, count(a, "bufferView", -1), &out->p, &n, &stride))
		return false;
	size = (size_t)wide[out->type] * (size_t)out->comps;
	out->stride = stride ? stride : size;
	if (from > n || size > n - from || (uint64_t)(out->n - 1) * out->stride > n - from - size)
		return false;
	out->p += from;
	return true;
}
static float element(const stream *s, uint32_t i, int c)
{
	const uint8_t *p = s->p + (size_t)i * s->stride + (size_t)c * wide[s->type];

	if (i >= s->n || c >= s->comps)
		return 0;
	switch (s->type) {
	case I8: return s->norm ? fmaxf((int8_t)*p / 127.f, -1) : (int8_t)*p;
	case U8: return s->norm ? *p / 255.f : *p;
	case I16: { int16_t v; memcpy(&v, p, 2); return s->norm ? fmaxf(v / 32767.f, -1) : v; }
	case U16: { uint16_t v; memcpy(&v, p, 2); return s->norm ? v / 65535.f : v; }
	case U32: { uint32_t v; memcpy(&v, p, 4); return (float)v; }
	default: { float v; memcpy(&v, p, 4); return isfinite(v) ? v : 0; }
	}
}
static uint32_t position(const stream *s, uint32_t i)
{
	const uint8_t *p = s->p + (size_t)i * s->stride;
	uint32_t v = 0;

	memcpy(&v, p, wide[s->type]);
	return v;
}
static mat local(const json *n)
{
	const json *a = at(n, "matrix"), *t = at(n, "translation"), *q = at(n, "rotation"), *s = at(n, "scale");
	mat r = same;

	if (a->type == 'a' && a->n == 16) {
		for (int i = 0; i < 3; i++)
			for (int k = 0; k < 4; k++)
				r.m[i * 4 + k] = part(a, k * 4 + i, i == k);
		return r;
	}
	float x = part(q, 0, 0), y = part(q, 1, 0), z = part(q, 2, 0), w = part(q, 3, 1), sx = part(s, 0, 1), sy = part(s, 1, 1), sz = part(s, 2, 1);
	return (mat){ { (1 - 2 * (y * y + z * z)) * sx, 2 * (x * y - z * w) * sy, 2 * (x * z + y * w) * sz, part(t, 0, 0),
	                2 * (x * y + z * w) * sx, (1 - 2 * (x * x + z * z)) * sy, 2 * (y * z - x * w) * sz, part(t, 1, 0),
	                2 * (x * z - y * w) * sx, 2 * (y * z + x * w) * sy, (1 - 2 * (x * x + y * y)) * sz, part(t, 2, 0) } };
}
static void worlds(scene *s, int i, const mat *outer, int deep)
{
	const json *n = item(at(s->root, "nodes"), i), *k = at(n, "children");
	mat l = local(n);

	if (n == &none || deep > 200 || ++s->placed > 200000)
		return;
	s->world[i] = times(outer, &l);
	for (int c = 0; c < k->n; c++)
		worlds(s, (int)part(k, c, -1), &s->world[i], deep + 1);
}
static void mesh(scene *s, int node)
{
	const json *n = item(at(s->root, "nodes"), node), *list = at(item(at(s->root, "meshes"), count(n, "mesh", -1)), "primitives"), *skin = item(at(s->root, "skins"), count(n, "skin", -1));
	const json *joints = at(skin, "joints");
	stream inverse = { 0 };
	cl_model *m = s->m;
	bool bound = joints->n > 0;

	if (bound && at(skin, "inverseBindMatrices")->type == 'n' && (!accessor(s, at(skin, "inverseBindMatrices"), &inverse) || inverse.comps != 16))
		inverse.p = NULL;
	for (int i = 0; i < list->n; i++) {
		const json *p = &list->items[i], *a = at(p, "attributes"), *material = at(p, "material");
		stream pos, nrm, uv, col, idx, jt, wt;
		int mode = count(p, "mode", 4), use = material->type == 'n' && material->v >= 0 && material->v < at(s->root, "materials")->n ? s->paints[(int)material->v] : 0;
		uint32_t first = m->nv;

		if (mode < 4 || mode > 6 || !accessor(s, at(a, "POSITION"), &pos) || pos.comps != 3)
			continue;
		bool hasN = accessor(s, at(a, "NORMAL"), &nrm) && nrm.comps == 3, hasUV = accessor(s, at(a, "TEXCOORD_0"), &uv) && uv.comps == 2;
		bool hasC = accessor(s, at(a, "COLOR_0"), &col) && col.comps >= 3, hasI = at(p, "indices")->type == 'n';
		bool skinned = bound && accessor(s, at(a, "JOINTS_0"), &jt) && accessor(s, at(a, "WEIGHTS_0"), &wt) && jt.comps == 4 && wt.comps == 4;
		mat *bones = NULL;

		if (hasI && (!accessor(s, at(p, "indices"), &idx) || idx.comps != 1 || idx.type == F32))
			continue;
		if (skinned && (bones = malloc(sizeof(mat) * (size_t)joints->n)))
			for (int k = 0; k < joints->n; k++) {
				int j = (int)part(joints, k, -1);
				mat inv = same;

				for (int r = 0; inverse.p && r < 3; r++)
					for (int c = 0; c < 4; c++)
						inv.m[r * 4 + c] = element(&inverse, (uint32_t)k, c * 4 + r);
				bones[k] = j >= 0 && j < s->nn ? times(&s->world[j], &inv) : same;
			}
		mat *each = bones ? malloc(sizeof(mat) * pos.n) : NULL;
		for (uint32_t k = 0; k < pos.n && !m->bad; k++) {
			mat t = s->world[node];

			if (each) {
				float sum = 0;

				memset(&t, 0, sizeof t);
				for (int c = 0; c < 4; c++) {
					float w = element(&wt, k, c);
					int j = (int)element(&jt, k, c);

					if (w > 0 && j >= 0 && j < joints->n) {
						for (int r = 0; r < 12; r++)
							t.m[r] += bones[j].m[r] * w;
						sum += w;
					}
				}
				for (int r = 0; r < 12; r++)
					t.m[r] = sum > 0 ? t.m[r] / sum : s->world[node].m[r];
				each[k] = t;
			}
			point(m, apply(&t, (vec){ element(&pos, k, 0), element(&pos, k, 1), element(&pos, k, 2) }));
		}
		uint32_t all = hasI ? idx.n : pos.n;
		for (uint32_t k = 0; k + 2 < all && !m->bad; k += mode == 4 ? 3 : 1) {
			uint32_t v[3] = { mode == 6 ? 0 : k, k + 1 + (mode == 5 && k & 1), k + 2 - (mode == 5 && k & 1) };

			for (int c = 0; c < 3; c++)
				v[c] = hasI ? position(&idx, v[c]) : v[c];
			if (v[0] >= pos.n || v[1] >= pos.n || v[2] >= pos.n)
				continue;
			int64_t t = face(m, first + v[0], first + v[1], first + v[2], use);
			float *u = hasUV && m->paints[use].texture >= 0 ? points(m, t) : NULL;
			uint32_t *w = hasC ? colors(m, t) : NULL;
			for (int c = 0; c < 3; c++) {
				if (u) {
					u[c * 2] = element(&uv, v[c], 0);
					u[c * 2 + 1] = element(&uv, v[c], 1);
				}
				if (w) {
					w[c] = 0xff000000;
					for (int q = 0; q < 3; q++)
						w[c] |= (uint32_t)(powf(clamp(element(&col, v[c], q), 0, 1), 1 / 2.2f) * 255 + .5f) << (8 * q);
				}
				if (hasN) {
					const mat *g = each ? &each[v[c]] : &s->world[node];
					vec e = { element(&nrm, v[c], 0), element(&nrm, v[c], 1), element(&nrm, v[c], 2) };
					vec r0 = { g->m[0], g->m[1], g->m[2] }, r1 = { g->m[4], g->m[5], g->m[6] }, r2 = { g->m[8], g->m[9], g->m[10] };
					vec c0 = cross(r1, r2), c1 = cross(r2, r0), c2 = cross(r0, r1);      // Kofaktoren: richtig auch bei ungleicher Vergrößerung

					normal(m, t, c, (vec){ dot(c0, e), dot(c1, e), dot(c2, e) });
				}
			}
			m->given &= hasN;
		}
		free(each);
		free(bones);
	}
}
static void readGLTF(cl_model *m, uint8_t *d, size_t n, const char *path, const char **why)
{
	scene s = { .m = m };
	json root = { 0 };
	parser q = { (char *)d, (char *)d + n, 5000000 };
	const uint8_t *bin = NULL;
	size_t binSize = 0;

	m->yUp = true;
	m->given = true;
	m->tinted = true;
	if (n >= 20 && !memcmp(d, "glTF", 4)) {
		size_t len = le32(d + 12);

		if (len > n - 20)
			return;
		q = (parser){ (char *)d + 20, (char *)d + 20 + len, 5000000 };
		if (20 + len + 8 <= n && le32(d + 20 + len + 4) == 0x004e4942) {
			binSize = le32(d + 20 + len);
			if (binSize > n - 28 - len)
				binSize = n - 28 - len;
			bin = d + 28 + len;
		}
	}
	if (!parse(&q, &root, 0) || root.type != 'o') {
		drop(&root);
		return;
	}
	const json *need = at(&root, "extensionsRequired"), *b = at(&root, "buffers"), *v;
	for (int i = 0; i < need->n; i++)
		if (need->items[i].s && (strstr(need->items[i].s, "draco") || strstr(need->items[i].s, "meshopt")))
			*why = "compressed";
	s.root = &root;
	s.nb = b->n;
	s.b = calloc((size_t)b->n + 1, sizeof *s.b);
	for (int i = 0; i < b->n; i++) {
		const char *uri = at(&b->items[i], "uri")->s;

		if (!uri)
			s.b[i] = (blob){ (uint8_t *)(uintptr_t)bin, binSize, false };
		else if (!strncmp(uri, "data:", 5) && strchr(uri, ','))
			s.b[i].d = unbase64(strchr(uri, ',') + 1, &s.b[i].n), s.b[i].own = true;
		else
			s.b[i].d = beside(path, uri, &s.b[i].n), s.b[i].own = true;
	}
	v = at(&root, "images");
	s.images = calloc((size_t)v->n + 1, sizeof(int));
	for (int i = 0; i < v->n; i++) {
		const char *uri = at(&v->items[i], "uri")->s;
		const uint8_t *p;
		size_t len = 0, stride;
		uint8_t *own = NULL;

		if (uri)
			own = !strncmp(uri, "data:", 5) && strchr(uri, ',') ? unbase64(strchr(uri, ',') + 1, &len) : beside(path, uri, &len);
		else if (view(&s, count(&v->items[i], "bufferView", -1), &p, &len, &stride) && (own = malloc(len + 1)))
			memcpy(own, p, len);
		s.images[i] = own ? addImage(m, own, len) : -1;
		free(own);
	}
	int images = v->n;
	v = at(&root, "materials");
	s.paints = calloc((size_t)v->n + 1, sizeof(int));
	for (int i = 0; i < v->n; i++) {
		const json *k = &v->items[i], *pbr = at(k, "pbrMetallicRoughness"), *c = at(pbr, "baseColorFactor"), *t = at(pbr, "baseColorTexture"), *mode = at(k, "alphaMode");
		const json *gloss = at(at(k, "extensions"), "KHR_materials_pbrSpecularGlossiness");

		if (gloss->type == 'o')
			c = at(gloss, "diffuseFactor"), t = at(gloss, "diffuseTexture");
		s.paints[i] = paintOf(m, part(c, 0, 1), part(c, 1, 1), part(c, 2, 1), part(c, 3, 1));
		paint *p = &m->paints[s.paints[i]];
		p->metal = at(pbr, "metallicFactor")->type == 'n' ? (float)at(pbr, "metallicFactor")->v : at(pbr, "metallicRoughnessTexture")->type || gloss->type ? 0 : 1;
		p->rough = at(pbr, "roughnessFactor")->type == 'n' ? clamp((float)at(pbr, "roughnessFactor")->v, .05f, 1) : 1;
		p->clear = mode->s && !strcmp(mode->s, "BLEND");
		p->cut = mode->s && !strcmp(mode->s, "MASK");
		if (t->type == 'o') {
			const json *tex = item(at(&root, "textures"), count(t, "index", -1));
			int src = count(tex, "source", count(at(at(tex, "extensions"), "EXT_texture_webp"), "source", -1));

			if (src >= 0 && src < images)
				p->texture = s.images[src];
		}
	}
	s.nn = at(&root, "nodes")->n;
	s.world = malloc(sizeof(mat) * (size_t)(s.nn + 1));
	for (int i = 0; s.world && i < s.nn; i++)
		s.world[i] = same;
	v = at(item(at(&root, "scenes"), count(&root, "scene", 0)), "nodes");
	bool *shown = calloc((size_t)s.nn + 1, 1);
	if (s.world && shown) {
		int *stack = malloc(sizeof(int) * (size_t)(s.nn + 1)), top = 0;

		if (v->n) {
			for (int i = 0; i < v->n; i++)
				worlds(&s, (int)part(v, i, -1), &same, 0);
			for (int i = 0; stack && i < v->n; i++)
				if (part(v, i, -1) >= 0 && part(v, i, -1) < s.nn && !shown[(int)part(v, i, -1)] && top < s.nn)
					shown[stack[top++] = (int)part(v, i, -1)] = true;
			while (stack && top) {
				const json *k = at(item(at(&root, "nodes"), stack[--top]), "children");

				for (int i = 0; i < k->n; i++) {
					float c = part(k, i, -1);

					if (c >= 0 && c < s.nn && !shown[(int)c] && top < s.nn)
						shown[stack[top++] = (int)c] = true;
				}
			}
		} else
			memset(shown, 1, (size_t)s.nn);
		free(stack);
		for (int i = 0; i < s.nn && !m->bad; i++)
			if (shown[i] && at(item(at(&root, "nodes"), i), "mesh")->type == 'n')
				mesh(&s, i);
	}
	free(shown);
	free(s.world);
	free(s.paints);
	free(s.images);
	for (int i = 0; i < s.nb; i++)
		if (s.b[i].own)
			free(s.b[i].d);
	free(s.b);
	drop(&root);
}

// ---- Netz aufräumen, Normalen ----

static void parts(size_t n, void (^work)(size_t from, size_t to))      // auf alle Kerne verteilt
{
	size_t k = n < PIECES * 256 ? 1 : PIECES;

	dispatch_apply(k, DISPATCH_APPLY_AUTO, ^(size_t i) { work(n * i / k, n * (i + 1) / k); });
}
static void compact(cl_model *m)        // falsche Nummern und Dreiecke ohne Fläche weg
{
	uint32_t w = 0;

	for (uint32_t t = 0; t < m->nt; t++) {
		uint32_t *v = m->tri + (size_t)t * 3;

		if (v[0] >= m->nv || v[1] >= m->nv || v[2] >= m->nv || v[0] == v[1] || v[1] == v[2] || v[0] == v[2])
			continue;
		if (m->mat[t] >= m->np)
			m->mat[t] = 0;
		if (w != t) {
			memcpy(m->tri + (size_t)w * 3, v, 12);
			m->mat[w] = m->mat[t];
			if (t < m->rcol) memcpy(m->col + (size_t)w * 3, m->col + (size_t)t * 3, 12);
			if (t < m->ruv) memcpy(m->uv + (size_t)w * 6, m->uv + (size_t)t * 6, 24);
			if (t < m->rnrm) memcpy(m->nrm + (size_t)w * 9, m->nrm + (size_t)t * 9, 18);
		}
		w++;
	}
	m->nt = w;
}
static void weld(cl_model *m)           // gleiche Punkte zusammenlegen (STL schreibt jeden dreimal bis sechsmal)
{
	size_t room = 1024;
	uint32_t n = 0;

	while (room < (size_t)m->nv * 2)
		room *= 2;
	uint32_t *table = calloc(room, 4), *to = malloc((size_t)m->nv * 4 + 4);
	if (table && to) {
		for (uint32_t i = 0; i < m->nv; i++) {
			vec p = m->pos[i];
			uint32_t b[3];

			p.x += 0.f, p.y += 0.f, p.z += 0.f;             // -0 wird 0
			memcpy(b, &p, 12);
			uint64_t h = (b[0] * 0x9e3779b97f4a7c15ull) ^ (b[1] * 0xc2b2ae3d27d4eb4full) ^ (b[2] * 0x165667b19e3779f9ull);
			size_t s = (size_t)((h ^ h >> 29) * 0xbf58476d1ce4e5b9ull >> 20) & (room - 1);
			while (table[s] && memcmp(&m->pos[table[s] - 1], &p, 12))
				s = (s + 1) & (room - 1);
			if (!table[s]) {
				m->pos[n] = p;
				table[s] = ++n;
			}
			to[i] = table[s] - 1;
		}
		m->nv = n;
		parts((size_t)m->nt * 3, ^(size_t from, size_t end) {
			for (size_t i = from; i < end; i++)
				m->tri[i] = to[m->tri[i]];
		});
	}
	free(table);
	free(to);
}
static void smooth(cl_model *m)
{
	uint32_t *start = calloc((size_t)m->nv + 2, 4), *list = malloc((size_t)m->nt * 12 + 4);
	float (*fn)[4] = malloc((size_t)m->nt * 16 + 16);       // Richtung und Fläche

	if (start && list && fn && (m->rnrm >= m->nt || grow((void **)&m->nrm, &m->rnrm, m->nt, 9 * sizeof(int16_t)))) {
		parts(m->nt, ^(size_t from, size_t end) {
			for (size_t t = from; t < end; t++) {
				const uint32_t *v = m->tri + t * 3;
				vec n = cross(sub(m->pos[v[1]], m->pos[v[0]]), sub(m->pos[v[2]], m->pos[v[0]]));
				float l = sqrtf(dot(n, n));

				fn[t][0] = l > 0 ? n.x / l : 0;
				fn[t][1] = l > 0 ? n.y / l : 0;
				fn[t][2] = l > 0 ? n.z / l : 0;
				fn[t][3] = l;
			}
		});
		for (size_t i = 0; i < (size_t)m->nt * 3; i++)
			start[m->tri[i] + 2]++;
		for (uint32_t i = 2; i < m->nv + 2; i++)
			start[i] += start[i - 1];
		for (size_t i = 0; i < (size_t)m->nt * 3; i++)
			list[start[m->tri[i] + 1]++] = (uint32_t)(i / 3);
		parts(m->nt, ^(size_t from, size_t end) {
			for (size_t t = from; t < end; t++)
				for (int k = 0; k < 3; k++) {
					uint32_t v = m->tri[t * 3 + (size_t)k], a = start[v], b = start[v + 1];
					float x = fn[t][0] * fn[t][3], y = fn[t][1] * fn[t][3], z = fn[t][2] * fn[t][3];

					for (uint32_t i = a; i < b && b - a <= 512; i++) {
						const float *o = fn[list[i]];

						if (list[i] != t && o[0] * fn[t][0] + o[1] * fn[t][1] + o[2] * fn[t][2] > .766f)
							x += o[0] * o[3], y += o[1] * o[3], z += o[2] * o[3];
					}
					vec n = unit((vec){ x, y, z });
					int16_t *q = m->nrm + t * 9 + k * 3;
					q[0] = (int16_t)(n.x * 32767);
					q[1] = (int16_t)(n.y * 32767);
					q[2] = (int16_t)(n.z * 32767);
				}
		});
	} else
		m->bad = true;
	free(start);
	free(list);
	free(fn);
}
static void finish(cl_model *m)
{
	compact(m);
	if (!m->nt || m->bad)
		return;
	if (m->yUp) {
		for (uint32_t i = 0; i < m->nv; i++)
			m->pos[i] = (vec){ m->pos[i].x, -m->pos[i].z, m->pos[i].y };
		for (size_t i = 0; m->nrm && i < (size_t)m->nt * 3 && i < (size_t)m->rnrm * 3; i++) {
			int16_t *n = m->nrm + i * 3, y = n[1];

			n[1] = (int16_t)-n[2];
			n[2] = y;
		}
	}
	if (!m->given || m->rnrm < m->nt) {
		weld(m);
		compact(m);
		smooth(m);
		if (!m->nt || m->bad)
			return;
	}
	vec lo = m->pos[m->tri[0]], hi = lo;
	double volume = 0, area = 0;
	for (size_t i = 0; i < (size_t)m->nt * 3; i++) {
		vec p = m->pos[m->tri[i]];

		lo = (vec){ fminf(lo.x, p.x), fminf(lo.y, p.y), fminf(lo.z, p.z) };
		hi = (vec){ fmaxf(hi.x, p.x), fmaxf(hi.y, p.y), fmaxf(hi.z, p.z) };
	}
	m->middle = (vec){ (lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2 };
	float most = 0;
	for (uint32_t t = 0; t < m->nt; t++) {
		vec p[3];

		for (int k = 0; k < 3; k++) {
			p[k] = sub(m->pos[m->tri[(size_t)t * 3 + k]], m->middle);
			most = fmaxf(most, dot(p[k], p[k]));
		}
		vec n = cross(sub(p[1], p[0]), sub(p[2], p[0]));
		volume += dot(p[0], cross(p[1], p[2])) / 6.;
		area += sqrtf(dot(n, n)) / 2.;
		m->clear |= m->paints[m->mat[t]].clear;
	}
	m->radius = sqrtf(most);
	m->floor = lo.z;
	m->info.size[0] = hi.x - lo.x;
	m->info.size[1] = hi.y - lo.y;
	m->info.size[2] = hi.z - lo.z;
	m->info.triangles = m->nt;
	m->info.vertices = m->nv;
	m->info.volume = fabs(volume);
	m->info.area = area;
	m->info.colored = m->np > 1 || m->col || m->ni;
}

// Schatten am Boden: was nah darüber liegt, dunkelt stärker
static void shade(cl_model *m)
{
	float *g = calloc(SHADE * SHADE, sizeof(float)), *h = malloc(SHADE * SHADE * sizeof(float));
	float room = m->radius * .42f;

	m->side = fmaxf(m->info.size[0], m->info.size[1]) + 2 * room;
	m->sx = m->middle.x - m->side / 2;
	m->sy = m->middle.y - m->side / 2;
	if (!g || !h || !(m->side > 0)) {
		free(g);
		free(h);
		return;
	}
	float k = SHADE / m->side, reach = 1 / (.34f * m->radius);
	for (uint32_t t = 0; t < m->nt; t++) {
		vec p[3];
		float x0 = SHADE, y0 = SHADE, x1 = 0, y1 = 0, low = INFINITY;

		for (int i = 0; i < 3; i++) {
			p[i] = m->pos[m->tri[(size_t)t * 3 + i]];
			p[i].x = (p[i].x - m->sx) * k;
			p[i].y = (p[i].y - m->sy) * k;
			x0 = fminf(x0, p[i].x), x1 = fmaxf(x1, p[i].x), y0 = fminf(y0, p[i].y), y1 = fmaxf(y1, p[i].y);
			low = fminf(low, p[i].z);
		}
		float dark = expf(-(low - m->floor) * reach);
		int ax = (int)clamp(x0, 0, SHADE - 1), bx = (int)clamp(x1, 0, SHADE - 1), ay = (int)clamp(y0, 0, SHADE - 1), by = (int)clamp(y1, 0, SHADE - 1);
		if (dark < .02f)
			continue;
		for (int y = ay; y <= by; y++)
			for (int x = ax; x <= bx; x++) {
				float *c = g + y * SHADE + x, px = x + .5f, py = y + .5f, e[3], all = 0;

				if (*c >= dark)
					continue;
				for (int i = 0; i < 3; i++) {
					const vec *a = &p[i], *b = &p[(i + 1) % 3];
					e[i] = (b->x - a->x) * (py - a->y) - (b->y - a->y) * (px - a->x);
					all += e[i];
				}
				float slack = -.5f * (fabsf(p[1].x - p[0].x) + fabsf(p[1].y - p[0].y) + fabsf(p[2].x - p[0].x) + fabsf(p[2].y - p[0].y)) - 1e-6f;
				if (all < 0)
					e[0] = -e[0], e[1] = -e[1], e[2] = -e[2];
				if ((bx - ax < 2 && by - ay < 2) || (e[0] >= slack * .5f && e[1] >= slack * .5f && e[2] >= slack * .5f))
					*c = dark;
			}
	}
	for (int pass = 0; pass < 3; pass++) {          // dreimal weich, quer und längs
		const int r = SHADE / 22;

		for (int way = 0; way < 2; way++) {
			for (int i = 0; i < SHADE; i++) {
				float sum = 0;
				#define CELL(j) (way ? g[(j) * SHADE + i] : g[i * SHADE + (j)])
				for (int j = -r; j < SHADE; j++) {
					if (j + r < SHADE) sum += CELL(j + r);
					if (j - r - 1 >= 0) sum -= CELL(j - r - 1);
					if (j >= 0) {
						if (way) h[j * SHADE + i] = sum / (2 * r + 1);
						else h[i * SHADE + j] = sum / (2 * r + 1);
					}
				}
			}
			float *swap = g;
			g = h, h = swap;
		}
	}
	free(h);
	m->shade = g;
}

cl_model *cl_model_open(const char *path, char *error, size_t size)
{
	size_t n;
	uint8_t *d = load(path, &n);
	cl_model *m = calloc(1, sizeof *m);
	const char *dot = strrchr(path, '.'), *why = NULL, *kind = "";
	struct stat st;
	archive z;
	text t = { (const char *)d, (const char *)d + n };

	if (error && size)
		*error = 0;
	dot = dot ? dot + 1 : "";
	if (!d || !m)
		why = stat(path, &st) == 0 && st.st_size > LARGEST ? "large" : stat(path, &st) == 0 && st.st_size == 0 ? "empty" : "unreadable";
	else {
		paintOf(m, .40f, .39f, .46f, 1);
		m->paints[0].own = false;
		if (n > 4 && !memcmp(d, "glTF", 4))
			kind = "GLB";
		else if (openZip(&z, d, n))
			kind = "3MF";
		else if (n > 4 && !memcmp(d, "ply", 3) && isspace(d[3]))
			kind = "PLY";
		else if (!strcasecmp(dot, "gltf"))
			kind = "glTF";
		else if (!strcasecmp(dot, "obj"))
			kind = "OBJ";
		else if (!strcasecmp(dot, "off"))
			kind = "OFF";
		else if (!strcasecmp(dot, "amf") || (ascii(&t) && memmem(d, n < 600 ? n : 600, "<amf", 4)))
			kind = "AMF";
		else
			kind = "STL";
		strlcpy(m->info.format, kind, sizeof m->info.format);
		if (!strcmp(kind, "3MF")) {
			uint8_t *amf = NULL;
			size_t an = 0;

			if (!strcasecmp(dot, "amf")) {          // gepacktes AMF: eine Datei gleichen Namens im ZIP
				const char *slash = strrchr(path, '/');

				amf = entry(&z, slash ? slash + 1 : path, &an);
			}
			if (amf) {
				strlcpy(m->info.format, "AMF", sizeof m->info.format);
				readAMF(m, amf, an);
				free(amf);
			} else
				readPackage(m, &z);
		} else if (!strcmp(kind, "GLB") || !strcmp(kind, "glTF"))
			readGLTF(m, d, n, path, &why);
		else if (!strcmp(kind, "PLY"))
			readPLY(m, d, n);
		else if (!strcmp(kind, "OBJ"))
			readOBJ(m, d, n, path);
		else if (!strcmp(kind, "OFF"))
			readOFF(m, d, n);
		else if (!strcmp(kind, "AMF"))
			readAMF(m, d, n);
		else
			readSTL(m, d, n);
		free(d);
		d = NULL;
		if (!m->bad)
			finish(m);
		if (m->bad)
			why = "memory";
		else if (!m->nt || !(m->radius > 0) || !isfinite(m->radius))
			why = why ? why : "empty";
		else
			why = NULL;
	}
	free(d);
	if (why) {
		if (error)
			strlcpy(error, why, size);
		cl_model_close(m);
		return NULL;
	}
	shade(m);
	return m;
}
void cl_model_close(cl_model *m)
{
	if (!m)
		return;
	for (int i = 0; i < m->ni; i++)
		for (int k = 0; k < m->images[i].n; k++)
			free(m->images[i].px[k]);
	free(m->images);
	free(m->paints);
	free(m->pos);
	free(m->tri);
	free(m->mat);
	free(m->col);
	free(m->uv);
	free(m->nrm);
	free(m->shade);
	free(m);
}
const struct cl_model_info *cl_model_info(const cl_model *m) { return &m->info; }

// ---- Zeichnen ----

#define AWAY 4.f                // so viele Halbmesser steht die Kamera entfernt
#define MOST_STRIPS 64

typedef struct { float x, y, w; } spot;         // Bildpunkt und 1/Entfernung
typedef struct { uint32_t *list, at[MOST_STRIPS + 1]; } bin;
typedef struct { float r, g, b, a; } tone;
typedef struct {
	const cl_model *m;
	const cl_camera *c;
	uint8_t *out;
	int w, h, stride, ss, W, H, strips, sh;     // Ausgabe; darin gerechnet mit ss x ss Punkten
	vec right, up, ahead;
	float focal, cx, cy;                        // in gerechneten Punkten
	spot *at;
	uint32_t *id;                               // je gerechnetem Punkt: Dreieck + 1
	float *depth, *ao;
	bin *bins;
	size_t chunks;
} drawing;

static float linear[256];
static uint8_t srgb[4097];
static void tables(void)
{
	static dispatch_once_t once;

	dispatch_once(&once, ^{
		for (int i = 0; i < 256; i++)
			linear[i] = toLinear(i / 255.f);
		for (int i = 0; i <= 4096; i++) {
			float v = i / 4096.f;

			srgb[i] = (uint8_t)((v <= .0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - .055f) * 255 + .5f);
		}
	});
}

static bool look(drawing *d, const cl_model *m, const cl_camera *c, int W, int H)
{
	float y = c->yaw * (float)M_PI / 180, p = clamp(c->pitch, -90, 90) * (float)M_PI / 180;

	d->right = (vec){ cosf(y), sinf(y), 0 };
	d->ahead = (vec){ -sinf(y) * cosf(p), cosf(y) * cosf(p), -sinf(p) };
	d->up = cross(d->right, d->ahead);
	d->focal = (float)(W < H ? W : H) * .5f * sqrtf(AWAY * AWAY - 1) * (c->zoom > 0 ? c->zoom : 1);
	d->cx = W * (.5f + c->x);
	d->cy = H * .5f + W * c->y;
	return m->radius > 0;
}
static spot project(const drawing *d, vec p)
{
	const cl_model *m = d->m;
	vec q = sub(p, m->middle);
	float w = 1 / (dot(q, d->ahead) + AWAY * m->radius);

	return (spot){ d->cx + d->focal * dot(q, d->right) * w, d->cy - d->focal * dot(q, d->up) * w, w };
}

cl_camera cl_model_camera(const cl_model *m)
{
	(void)m;
	return (cl_camera){ .yaw = -32, .pitch = 24, .zoom = 1, .fine = 2, .floor = true };
}
void cl_model_fit(const cl_model *m, cl_camera *c, int w, int h)
{
	drawing d = { .m = m, .c = c };
	float x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
	size_t all = (size_t)m->nt * 3, step = all / 300000 * 2 + 1;     // ungerade, trifft alle drei Ecken

	c->zoom = 1;
	c->x = c->y = 0;
	if (w < 1 || h < 1 || !look(&d, m, c, w, h))
		return;
	for (size_t i = 0; i < all; i += step) {
		spot s = project(&d, m->pos[m->tri[i]]);

		x0 = fminf(x0, s.x), x1 = fmaxf(x1, s.x), y0 = fminf(y0, s.y), y1 = fmaxf(y1, s.y);
	}
	float zoom = fminf(w * .86f / fmaxf(x1 - x0, 1e-3f), h * .84f / fmaxf(y1 - y0, 1e-3f));
	c->zoom = clamp(zoom, .1f, 6);
	c->x = -((x0 + x1) / 2 - w / 2.f) * c->zoom / w;
	c->y = -((y0 + y1) / 2 - h / 2.f) * c->zoom / w;
}

static tone sample(const image *g, float u, float v, float level)
{
	int k = (int)clamp(level, 0, (float)(g->n - 1)), w = g->w[k], h = g->h[k];

	u = (u - floorf(u)) * w - .5f;
	v = (v - floorf(v)) * h - .5f;
	if (!isfinite(u) || !isfinite(v))
		return (tone){ 1, 1, 1, 1 };
	int x = (int)floorf(u), y = (int)floorf(v);
	float fx = u - x, fy = v - y;
	tone r = { 0, 0, 0, 0 };
	for (int i = 0; i < 4; i++) {
		int px = ((x + (i & 1)) % w + w) % w, py = ((y + (i >> 1)) % h + h) % h;
		float q = (i & 1 ? fx : 1 - fx) * (i >> 1 ? fy : 1 - fy);
		const uint8_t *p = g->px[k] + ((size_t)py * (size_t)w + (size_t)px) * 4;

		r.r += linear[p[0]] * q, r.g += linear[p[1]] * q, r.b += linear[p[2]] * q, r.a += p[3] / 255.f * q;
	}
	return r;
}

// Ein Dreieck, fertig zum Zeichnen
typedef struct { uint32_t t; spot p[3]; float area, wx, wy, w0, level; vec flat; } corner;

static bool prepare(const drawing *d, uint32_t t, corner *k)
{
	const uint32_t *v = d->m->tri + (size_t)t * 3;

	k->t = t;
	for (int i = 0; i < 3; i++)
		k->p[i] = d->at[v[i]];
	const spot *a = &k->p[0], *b = &k->p[1], *c = &k->p[2];
	float ux = b->x - a->x, uy = b->y - a->y, vx = c->x - a->x, vy = c->y - a->y;
	k->area = ux * vy - uy * vx;
	if (!(fabsf(k->area) > 1e-9f))
		return false;
	float e = b->w - a->w, f = c->w - a->w;
	k->wx = (e * vy - f * uy) / k->area;
	k->wy = (f * ux - e * vx) / k->area;
	k->w0 = a->w - k->wx * a->x - k->wy * a->y;
	return true;
}
static void weights(const corner *k, float x, float y, float *b, float *flat)
{
	float sum = 0;

	for (int i = 0; i < 3; i++) {
		const spot *p = &k->p[(i + 1) % 3], *q = &k->p[(i + 2) % 3];

		flat[i] = ((q->x - p->x) * (y - p->y) - (q->y - p->y) * (x - p->x)) / k->area;
		b[i] = flat[i] * k->p[i].w;
		sum += b[i];
	}
	for (int i = 0; i < 3; i++)
		b[i] = sum > 0 ? b[i] / sum : 1 / 3.f;
}
static const paint *paintAt(const cl_model *m, uint32_t t) { return &m->paints[m->mat[t]]; }
static float levelOf(const drawing *d, const corner *k)         // wie viele Texturpunkte auf einen Bildpunkt kommen
{
	const cl_model *m = d->m;
	const paint *p = paintAt(m, k->t);

	if (p->texture < 0 || k->t >= m->ruv)
		return 0;
	const float *u = m->uv + (size_t)k->t * 6;
	const image *g = &m->images[p->texture];
	float a = fabsf((u[2] - u[0]) * (u[5] - u[1]) - (u[3] - u[1]) * (u[4] - u[0])) * (float)g->w[0] * (float)g->h[0];
	return a > 0 ? clamp(.5f * log2f(a / fabsf(k->area)) + .2f, 0, LEVELS) : 0;
}
static tone textureAt(const cl_model *m, const corner *k, const float *b)
{
	const float *u = m->uv + (size_t)k->t * 6;

	return sample(&m->images[paintAt(m, k->t)->texture], u[0] * b[0] + u[2] * b[1] + u[4] * b[2], u[1] * b[0] + u[3] * b[1] + u[5] * b[2], k->level);
}

// das Studio, das sich in glatten Flächen spiegelt: heller Himmel, eine große Leuchte links oben, dunkler Boden
static float studio(vec r, float rough)
{
	float up = r.y * .5f + .5f, sky = .16f + .62f * up * up;
	float lamp = fmaxf(0, r.x * -.48f + r.y * .62f + r.z * -.62f), side = fmaxf(0, r.x * .86f + r.y * .1f + r.z * -.5f);
	float sharp = 4 + 60 * (1 - rough) * (1 - rough);

	return sky + 1.5f * powf(lamp, sharp) + .5f * powf(side, sharp * .7f);
}
static tone light(const drawing *d, const corner *k, float x, float y, float ao)
{
	const cl_model *m = d->m;
	const paint *p = paintAt(m, k->t);
	float b[3], flat[3], w = k->w0 + k->wx * x + k->wy * y, away = w > 0 ? 1 / w : 1;
	const uint32_t *v = m->tri + (size_t)k->t * 3;
	const int16_t *n = m->nrm + (size_t)k->t * 9;
	tone c = { p->c[0], p->c[1], p->c[2], p->c[3] };

	weights(k, x, y, b, flat);
	if (!p->own && d->c->color)
		c = (tone){ linear[d->c->color >> 16 & 255], linear[d->c->color >> 8 & 255], linear[d->c->color & 255], 1 };
	if (k->t < m->rcol && m->col[(size_t)k->t * 3] >> 24) {
		const uint32_t *q = m->col + (size_t)k->t * 3;
		float f[3] = { 0, 0, 0 };

		for (int i = 0; i < 3; i++)
			for (int j = 0; j < 3; j++)
				f[j] += linear[q[i] >> (8 * j) & 255] * b[i];
		if (m->tinted)
			c.r *= f[0], c.g *= f[1], c.b *= f[2];
		else
			c = (tone){ f[0], f[1], f[2], c.a };
	}
	if (p->texture >= 0 && k->t < m->ruv) {
		tone t = textureAt(m, k, b);

		c.r *= t.r, c.g *= t.g, c.b *= t.b;
		if (p->clear)
			c.a *= t.a;
	}
	vec world = { 0, 0, 0 }, see = unit((vec){ (d->cx - x) * away / d->focal, (y - d->cy) * away / d->focal, -away });
	for (int i = 0; i < 3; i++) {
		world.x += n[i * 3] * b[i];
		world.y += n[i * 3 + 1] * b[i];
		world.z += n[i * 3 + 2] * b[i];
	}
	vec face = unit(cross(sub(m->pos[v[1]], m->pos[v[0]]), sub(m->pos[v[2]], m->pos[v[0]])));
	world = unit(world);
	if (dot(world, world) < .5f)
		world = face;
	if (dot(world, face) < 0)
		face = (vec){ -face.x, -face.y, -face.z };
	vec N = { dot(world, d->right), dot(world, d->up), dot(world, d->ahead) }, F = { dot(face, d->right), dot(face, d->up), dot(face, d->ahead) };
	if (dot(F, see) < 0)                                    // von hinten gesehen: beide Seiten sind Oberfläche
		N = (vec){ -N.x, -N.y, -N.z };
	float seen = fmaxf(dot(N, see), .02f), sky = .5f + .5f * dot(N, d->up.z >= 0 ? (vec){ d->right.z, d->up.z, d->ahead.z } : (vec){ 0, 1, 0 });
	static const struct { vec to; float r, g, b; } lamps[3] = {
		{ { -.46f, .60f, -.655f }, .98f, .96f, .93f }, { { .80f, .16f, -.578f }, .24f, .26f, .31f }, { { .10f, .62f, .778f }, .30f, .31f, .36f },
	};
	float amb = (.17f + .30f * sky) * ao, lr = amb, lg = amb, lb = amb * 1.05f, sr = 0, rough = p->rough * p->rough, shine = 0;
	for (int i = 0; i < 3; i++) {
		float q = fmaxf(0, dot(N, lamps[i].to));

		lr += q * lamps[i].r, lg += q * lamps[i].g, lb += q * lamps[i].b;
		if (q > 0) {
			vec half = unit((vec){ see.x + lamps[i].to.x, see.y + lamps[i].to.y, see.z + lamps[i].to.z });
			float nh = fmaxf(0, dot(N, half)), a2 = rough * rough + 1e-4f, z = nh * nh * (a2 - 1) + 1;

			shine += lamps[i].g * q * a2 / (z * z) * .25f;
		}
	}
	vec R = { 2 * seen * N.x - see.x, 2 * seen * N.y - see.y, 2 * seen * N.z - see.z };
	float fresnel = powf(1 - fminf(seen, 1), 5), mirror = studio(R, p->rough) * ao, metal = p->metal;
	float base = .04f + (1 - p->rough * .8f) * .5f * fresnel;
	sr = shine * (base + .03f) + mirror * base;
	tone o = { c.r * lr * (1 - metal) + sr * (1 - metal), c.g * lg * (1 - metal) + sr * (1 - metal), c.b * lb * (1 - metal) + sr * (1 - metal), c.a };
	if (metal > 0) {
		float q = (mirror * 1.15f + shine * .5f + amb * .35f) * metal;

		o.r += (c.r + (1 - c.r) * fresnel * .6f) * q;
		o.g += (c.g + (1 - c.g) * fresnel * .6f) * q;
		o.b += (c.b + (1 - c.b) * fresnel * .6f) * q;
	}
	if (d->c->wire) {
		float near = 1e9f;

		for (int i = 0; i < 3; i++) {
			const spot *q = &k->p[(i + 1) % 3], *r = &k->p[(i + 2) % 3];

			near = fminf(near, flat[i] * fabsf(k->area) / fmaxf(hypotf(r->x - q->x, r->y - q->y), 1e-6f));
		}
		float line = clamp(1.1f - near / d->ss, 0, 1) * .72f;
		o.r += (.02f - o.r) * line, o.g += (.02f - o.g) * line, o.b += (.05f - o.b) * line;
	}
	return o;
}

// die Zeilen eines Dreiecks in einem Streifen; pixel == NULL: nur merken, wer vorn ist
static void fill(const drawing *d, const corner *k, int y0, int y1, tone *pixel)
{
	const spot *p = k->p;
	float top = fminf(p[0].y, fminf(p[1].y, p[2].y)), bottom = fmaxf(p[0].y, fmaxf(p[1].y, p[2].y));
	float left = fminf(p[0].x, fminf(p[1].x, p[2].x)), right = fmaxf(p[0].x, fmaxf(p[1].x, p[2].x)), s = k->area > 0 ? 1 : -1;
	int from = top - .5f > y0 ? (int)ceilf(top - .5f) : y0, to = bottom - .5f < y1 - 1 ? (int)floorf(bottom - .5f) : y1 - 1;
	const paint *look = paintAt(d->m, k->t);
	bool holes = !pixel && look->cut && look->texture >= 0 && k->t < d->m->ruv;

	if (from > to || right < 0 || left > d->W)
		return;
	for (int y = from; y <= to; y++) {
		float py = y + .5f, lo = left, hi = right;
		bool none = false;

		for (int i = 0; i < 3; i++) {
			const spot *q = &p[i], *r = &p[(i + 1) % 3];
			float A = -(r->y - q->y) * s, B = ((r->x - q->x) * (py - q->y) + (r->y - q->y) * q->x) * s;

			if (A > 0) lo = fmaxf(lo, -B / A);
			else if (A < 0) hi = fminf(hi, -B / A);
			else if (B < 0) none = true;
		}
		if (none || !(hi >= lo - .002f))
			continue;
		int x0 = lo - .501f > 0 ? (int)ceilf(lo - .501f) : 0, x1 = hi - .499f < d->W - 1 ? (int)floorf(hi - .499f) : d->W - 1;
		size_t row = (size_t)y * (size_t)d->W;
		float w = k->w0 + k->wx * (x0 + .5f) + k->wy * py;
		float *depth = d->depth + row;
		uint32_t *id = d->id + row;
		for (int x = x0; x <= x1; x++, w += k->wx) {
			if (w <= depth[x])
				continue;
			if (holes) {
				float b[3], flat[3];

				weights(k, x + .5f, py, b, flat);
				if (textureAt(d->m, k, b).a < .5f)
					continue;
			}
			if (!pixel) {
				depth[x] = w;
				id[x] = k->t + 1;
				continue;
			}
			tone c = light(d, k, x + .5f, py, 1), *o = pixel + (size_t)(y - y0) * (size_t)d->W + x;
			float a = clamp(c.a, 0, 1);
			o->r += (c.r - o->r) * a, o->g += (c.g - o->g) * a, o->b += (c.b - o->b) * a, o->a += (1 - o->a) * a;
		}
	}
}

// Ecken und Fugen dunkler: um jeden Punkt nachsehen, wie viel davor liegt
static void corners(drawing *d)
{
	int w = d->w, h = d->h, ss = d->ss;
	float reach = d->m->radius * .11f;
	float *raw = malloc((size_t)w * (size_t)h * sizeof(float));

	d->ao = malloc((size_t)w * (size_t)h * sizeof(float));
	if (!raw || !d->ao) {
		free(raw);
		free(d->ao);
		d->ao = NULL;
		return;
	}
	#define SEEN(px, py) ((size_t)((py) * ss + ss / 2) * (size_t)d->W + (size_t)((px) * ss + ss / 2))
	dispatch_apply((size_t)h, DISPATCH_APPLY_AUTO, ^(size_t row) {
		int y = (int)row;

		for (int x = 0; x < w; x++) {
			size_t at = SEEN(x, y);
			uint32_t id = d->id[at];
			corner k;

			raw[row * (size_t)w + (size_t)x] = 1;
			if (!id || !prepare(d, id - 1, &k))
				continue;
			const uint32_t *v = d->m->tri + (size_t)(id - 1) * 3;
			vec f = unit(cross(sub(d->m->pos[v[1]], d->m->pos[v[0]]), sub(d->m->pos[v[2]], d->m->pos[v[0]])));
			vec N = { dot(f, d->right), dot(f, d->up), dot(f, d->ahead) };
			float z = 1 / d->depth[at], per = z / d->focal * ss;     // Einheiten je Bildpunkt
			vec P = { ((x + .5f) * ss - d->cx) * per / ss, (d->cy - (y + .5f) * ss) * per / ss, z };
			if (dot(N, P) > 0)
				N = (vec){ -N.x, -N.y, -N.z };
			float r = clamp(reach / per, 3, 90), sum = 0;
			int turn = (x & 3) * 4 + (y & 3), order = (turn * 7) & 15;
			for (int i = 0; i < 12; i++) {
				float a = (i + order / 16.f) * 2.39996f, q = r * sqrtf((i + .5f) / 12);
				int tx = x + (int)lroundf(cosf(a) * q), ty = y + (int)lroundf(sinf(a) * q);

				if (tx < 0 || ty < 0 || tx >= w || ty >= h)
					continue;
				float dw = d->depth[SEEN(tx, ty)];
				if (dw <= 0)
					continue;
				float tz = 1 / dw, tp = tz / d->focal;
				vec Q = { ((tx + .5f) * ss - d->cx) * tp - P.x, (d->cy - (ty + .5f) * ss) * tp - P.y, tz - z };
				float len = dot(Q, Q), near = 1 - len / (reach * reach * 2.2f);
				if (near > 0)
					sum += fmaxf(0, dot(Q, N) / sqrtf(len + 1e-12f) - .06f) * near;
			}
			raw[row * (size_t)w + (size_t)x] = clamp(1 - sum / 12 * 2.1f, .12f, 1);
		}
	});
	dispatch_apply((size_t)h, DISPATCH_APPLY_AUTO, ^(size_t row) {         // das Muster aus 4 x 4 Punkten herausmitteln
		int y = (int)row;

		for (int x = 0; x < w; x++) {
			float z = d->depth[SEEN(x, y)], sum = 0, n = 0;

			for (int j = -2; j < 2 && z > 0; j++)
				for (int i = -2; i < 2; i++) {
					int tx = x + i, ty = y + j;

					if (tx < 0 || ty < 0 || tx >= w || ty >= h)
						continue;
					float q = d->depth[SEEN(tx, ty)];
					if (q > 0 && fabsf(1 / q - 1 / z) < reach * .5f)
						sum += raw[(size_t)ty * (size_t)w + (size_t)tx], n++;
				}
			d->ao[row * (size_t)w + (size_t)x] = n > 0 ? sum / n : 1;
		}
	});
	free(raw);
}
static float ground(const drawing *d, float x, float y)
{
	const cl_model *m = d->m;
	float a = (x - d->cx) / d->focal, b = (d->cy - y) / d->focal, down;
	vec ray = { d->ahead.x + d->right.x * a + d->up.x * b, d->ahead.y + d->right.y * a + d->up.y * b, d->ahead.z + d->right.z * a + d->up.z * b };
	float height = m->middle.z - m->floor - d->ahead.z * AWAY * m->radius;

	if (!(ray.z < -1e-4f) || height <= 0 || d->ahead.z >= -.02f)
		return 0;
	down = height / -ray.z;
	float u = (m->middle.x - d->ahead.x * AWAY * m->radius + ray.x * down - m->sx) / m->side * SHADE - .5f;
	float v = (m->middle.y - d->ahead.y * AWAY * m->radius + ray.y * down - m->sy) / m->side * SHADE - .5f;
	if (!(u >= 0 && v >= 0 && u < SHADE - 1 && v < SHADE - 1))
		return 0;
	int i = (int)u, j = (int)v;
	const float *g = m->shade + j * SHADE + i;
	u -= i, v -= j;
	float s = (g[0] * (1 - u) + g[1] * u) * (1 - v) + (g[SHADE] * (1 - u) + g[SHADE + 1] * u) * v;
	float edge = fminf(fminf(x, d->W - x), fminf(y, d->H - y)) / (.07f * (d->W < d->H ? d->W : d->H));      // am Bildrand auslaufen
	return s * .55f * clamp(-d->ahead.z * 3.2f, 0, 1) * clamp(edge, 0, 1);
}
static void strip(drawing *d, int s)
{
	const cl_model *m = d->m;
	int y0 = s * d->sh, y1 = y0 + d->sh < d->H ? y0 + d->sh : d->H, ss = d->ss, W = d->W;
	uint32_t *clear = NULL, n = 0;
	corner k = { .t = UINT32_MAX };

	tone *line = calloc((size_t)W * (size_t)(y1 - y0), sizeof *line);
	if (!line)
		return;
	for (int y = y0; y < y1; y++)
		for (int x = 0; x < W; x++) {
			size_t at = (size_t)y * (size_t)W + (size_t)x;
			uint32_t id = d->id[at];

			if (!id)
				continue;
			if (id - 1 != k.t) {
				if (!prepare(d, id - 1, &k))
					continue;
				k.level = levelOf(d, &k);
			}
			tone *o = line + (size_t)(y - y0) * (size_t)W + x;
			*o = light(d, &k, x + .5f, y + .5f, d->ao ? d->ao[(size_t)(y / ss) * (size_t)d->w + (size_t)(x / ss)] : 1);
			o->a = 1;
		}
	if (m->clear) {                                 // Durchsichtiges danach, das hinterste zuerst
		size_t all = 0;

		for (size_t c = 0; c < d->chunks; c++)
			all += d->bins[c].at[s + 1] - d->bins[c].at[s];
		clear = malloc(all * 4 + 4);
		for (size_t c = 0; clear && c < d->chunks; c++)
			for (uint32_t i = d->bins[c].at[s]; i < d->bins[c].at[s + 1]; i++)
				if (paintAt(m, d->bins[c].list[i])->clear)
					clear[n++] = d->bins[c].list[i];
		if (clear)
			qsort_b(clear, n, 4, ^int(const void *a, const void *b) {
				const uint32_t *p = m->tri + (size_t)*(const uint32_t *)a * 3, *q = m->tri + (size_t)*(const uint32_t *)b * 3;
				float x = d->at[p[0]].w + d->at[p[1]].w + d->at[p[2]].w, y = d->at[q[0]].w + d->at[q[1]].w + d->at[q[2]].w;

				return x < y ? -1 : x > y;
			});
		for (uint32_t i = 0; i < n; i++)
			if (prepare(d, clear[i], &k)) {
				k.level = levelOf(d, &k);
				fill(d, &k, y0, y1, line);
			}
		free(clear);
	}
	for (int y = y0 / ss; y < y1 / ss; y++) {
		uint8_t *o = d->out + (size_t)y * (size_t)d->stride;

		for (int x = 0; x < d->w; x++, o += 4) {
			tone c = { 0, 0, 0, 0 };

			for (int j = 0; j < ss; j++)
				for (int i = 0; i < ss; i++) {
					const tone *p = line + (size_t)(y * ss + j - y0) * (size_t)W + x * ss + i;
					float a = clamp(p->a, 0, 1);

					c.r += fminf(p->r, 1.6f), c.g += fminf(p->g, 1.6f), c.b += fminf(p->b, 1.6f), c.a += a;
				}
			float q = 1.f / (ss * ss), a = c.a * q, r[3] = { c.r * q, c.g * q, c.b * q };
			if (a > 0)
				for (int i = 0; i < 3; i++) {
					float v = r[i] / a;                     // Farbe ohne Rand, Lichter weich auslaufen lassen

					v = v > .8f ? .8f + .2f * (1 - expf((.8f - v) * 5)) : v;
					o[2 - i] = (uint8_t)(srgb[(int)(clamp(v, 0, 1) * 4096)] * a + .5f);
				}
			else
				o[0] = o[1] = o[2] = 0;
			if (a < 1 && d->c->floor && m->shade)
				a += (1 - a) * ground(d, (x + .5f) * ss, (y + .5f) * ss);
			o[3] = (uint8_t)(a * 255 + .5f);
		}
	}
	free(line);
}

void cl_model_draw(cl_model *m, const cl_camera *c, uint8_t *out, int w, int h, int stride)
{
	int ss = c->fine < 2 ? 1 : (int64_t)w * h <= 512 * 512 ? 3 : (int64_t)w * h <= 3200000 ? 2 : 1;
	drawing d = { .m = m, .c = c, .out = out, .w = w, .h = h, .stride = stride, .ss = ss, .W = w * ss, .H = h * ss };
	drawing *g = &d;

	if (w < 1 || h < 1 || w > 16384 || h > 16384 || !look(&d, m, c, d.W, d.H))
		return;
	tables();
	d.sh = (d.H / MOST_STRIPS / ss + 1) * ss;
	d.strips = (d.H + d.sh - 1) / d.sh;
	d.chunks = m->nt < 20000 ? 1 : PIECES;
	d.at = malloc((size_t)m->nv * sizeof(spot));
	d.id = calloc((size_t)d.W * (size_t)d.H, 4);
	d.depth = calloc((size_t)d.W * (size_t)d.H, 4);
	d.bins = calloc(d.chunks, sizeof(bin));
	if (d.at && d.id && d.depth && d.bins) {
		parts(m->nv, ^(size_t from, size_t to) {
			for (size_t i = from; i < to; i++)
				g->at[i] = project(g, m->pos[i]);
		});
		dispatch_apply(d.chunks, DISPATCH_APPLY_AUTO, ^(size_t n) {       // jedes Dreieck in die Streifen, die es berührt
			bin *b = &g->bins[n];
			uint32_t from = (uint32_t)((uint64_t)m->nt * n / g->chunks), to = (uint32_t)((uint64_t)m->nt * (n + 1) / g->chunks), next[MOST_STRIPS];

			for (int pass = 0; pass < 2; pass++) {
				for (uint32_t t = from; t < to; t++) {
					const uint32_t *v = m->tri + (size_t)t * 3;
					spot p = g->at[v[0]], q = g->at[v[1]], r = g->at[v[2]];
					float top = fminf(p.y, fminf(q.y, r.y)), bottom = fmaxf(p.y, fmaxf(q.y, r.y));

					if (!(bottom >= .5f && top <= g->H - .5f) || fmaxf(p.x, fmaxf(q.x, r.x)) < .5f || fminf(p.x, fminf(q.x, r.x)) > g->W - .5f || ceilf(top - .5f) > floorf(bottom - .5f))
						continue;
					int a = top < 0 ? 0 : (int)(top / g->sh), e = bottom >= g->H ? g->strips - 1 : (int)(bottom / g->sh);
					for (int s = a; s <= e && s < g->strips; s++)
						if (pass)
							b->list[next[s]++] = t;
						else
							b->at[s + 1]++;
				}
				if (!pass) {
					for (int s = 0; s < g->strips; s++) {
						b->at[s + 1] += b->at[s];
						next[s] = b->at[s];
					}
					if (!(b->list = malloc((size_t)b->at[g->strips] * 4 + 4))) {
						memset(b->at, 0, sizeof b->at);
						return;
					}
				}
			}
		});
		dispatch_apply((size_t)d.strips, DISPATCH_APPLY_AUTO, ^(size_t s) {
			int y0 = (int)s * g->sh, y1 = y0 + g->sh < g->H ? y0 + g->sh : g->H;
			corner k;

			for (size_t n = 0; n < g->chunks; n++)
				for (uint32_t i = g->bins[n].at[s]; i < g->bins[n].at[s + 1]; i++) {
					const paint *p = paintAt(m, g->bins[n].list[i]);

					if (p->clear || !prepare(g, g->bins[n].list[i], &k))
						continue;
					if (p->cut)
						k.level = levelOf(g, &k);
					fill(g, &k, y0, y1, NULL);
				}
		});
		if (c->fine > 1)
			corners(&d);
		dispatch_apply((size_t)d.strips, DISPATCH_APPLY_AUTO, ^(size_t s) { strip(g, (int)s); });
	}
	for (size_t i = 0; d.bins && i < d.chunks; i++)
		free(d.bins[i].list);
	free(d.bins);
	free(d.at);
	free(d.id);
	free(d.depth);
	free(d.ao);
}
