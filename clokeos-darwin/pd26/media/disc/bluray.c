// bluray.c - ClokeOS: Blu-ray und 4K-Blu-ray mit Menüs über libbluray, siehe disc.h
//
// libbluray führt das Programm der Disc aus (HDMV oder Java), zeichnet deren Menüs und Untertitel und liefert den Transportstrom. Was darin
// welcher Film und welche Spur ist, steht in der Playlist; der Strom wird deshalb hier zerlegt, ohne erst nach Tabellen darin zu suchen, und
// an jeder Schnittstelle stimmt vom ersten Paket an alles.
//
// Zwei Uhren: Gelesen wird voraus, gezeichnet sofort. Untertitel tragen Zeitstempel. Menüs nicht, bei ihnen zählt, wann ihre Seite
// aufgegangen ist: so weit das Lesen dem Bildschirm da voraus war (lead), so viel später gilt alles, was die Seite danach zeichnet. Drückt
// der Nutzer eine Taste, gilt es sofort.
//
// Kopierschutz: Hier steht nichts, was ihn aufhebt. Hat der Nutzer libaacs, libbdplus oder MakeMKVs libmmbd installiert, benutzt
// libbluray sie von selbst (disc/search.c).
#include "disc.h"
#include <dlfcn.h>
#include <glob.h>
#include <libavutil/intreadwrite.h>
#include <libbluray/bluray.h>
#include <libbluray/keys.h>
#include <libbluray/log_control.h>
#include <libbluray/overlay.h>
#include <libbluray/player_settings.h>
#include <mach-o/loader.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define SHOTS 40
#define UNIT 6144               // so viel liest und entschlüsselt libbluray am Stück
#define TICK .04                // so oft laufen Menüs weiter, wenn es sonst nichts zu tun gibt

enum { SUBTITLES, MENUS, BEHIND, PLANES };              // BEHIND: das Hintergrundbild eines Java-Menüs, nur ohne Film zu sehen
enum { TICKING, READING, PRESSING };

typedef struct {                // so sieht eine Ebene ab "at" aus
	double at;
	bool stamped;           // at ist noch ein Zeitstempel des Clips
	bool raw;               // px sind noch Palettenwerte, settle() macht Farben daraus
	int x, y, w, h;
	uint32_t *px;           // NULL: nichts zu sehen
	uint64_t id;
} shot;

typedef struct {
	int w, h, x0, y0, x1, y1;               // der Teil, in dem etwas sein kann
	uint32_t *px;
	shot shots[SHOTS];
	int count, told;        // told: so viele kennt settle() schon
} plane;

typedef struct { uint8_t *data; int size, room, want; bool on; int pid; } pes;
typedef struct { uint32_t vk; double x, y; bool click; } touch;         // vk BD_VK_NONE: die Maus

typedef struct {
	const struct disc_host *h;
	BLURAY *bd;
	const BLURAY_DISC_INFO *info;
	disc_feed feed;
	pes pes[2];
	char name[256];
	bool plain;                     // ohne Menüs der Disc: der Hauptfilm
	bool java;                      // ein Java-Programm hat das Sagen: es malt und hört auf Tasten, wann es will
	bool played;                    // es war schon etwas zu sehen
	BLURAY_TITLE_INFO *pl;          // die Playlist, die läuft
	int playlist, clip;
	double base;                    // Zeitachse minus Zeit im Titel
	double from;                    // ab hier im Titel ist etwas zu zeigen
	double end;                     // bis hierhin ist die Zeitachse belegt
	double want;                    // Ziel eines Sprungs im Titel, < 0: keins
	double entry, quiet;            // dort steigt das Bild ein; bis quiet zählen nur die Untertitel
	double mark;                    // das nächste Kapitel im Titel
	bool fresh, tell, asked, waited, idle, dry;     // fresh: seit dem letzten Sprung nichts gelesen; asked: der Nutzer will etwas anderes
	bool still, seen;               // ein Standbild wartet; es ist zu sehen
	double stillFrom, stillFor;     // stillFor 0: bis der Nutzer etwas tut
	int broken, misses, ends;
	int audio, sub, angle, phase;
	bool subOn, menu, popup, hold;  // menu: die Disc zeigt gerade ein Menü (gelesen, nicht unbedingt schon zu sehen)
	double lead;
	double epoch;                   // ab dann ist das Menü zu sehen, das libbluray jetzt kennt
	touch late[8];                  // Tasten von kurz davor, sie warten so lange
	int lateCount;
	bool recast;                    // die Disc hat auf eine Taste hin Ton oder Untertitel gewechselt
	uint8_t buf[UNIT];

	pthread_t lister;               // liest die Liste der Titel, während schon etwas läuft
	int listing;                    // 0 noch nicht, 1 läuft, 2 fertig
	bool reported;                  // sie steht auch in der Anzeige
	BLURAY_TITLE_INFO *list[100];
	int listed, main;

	pthread_mutex_t lock;           // schützt alles, was darunter steht
	plane plane[PLANES];
	uint64_t change, drawn[PLANES];
	uint32_t *sheet;
	size_t sheetRoom;
	struct disc_sheet out;
} bluray;

static const BLURAY_CLIP_INFO *clipOf(bluray *d) { return d->pl && d->clip >= 0 && d->clip < (int)d->pl->clip_count ? &d->pl->clips[d->clip] : NULL; }

// ---- Ebenen: Untertitel und Menüs ----

static double linear(double code)       // ST 2084 -> 1 ist das Weiß der Fenster (203 cd/m²)
{
	double p = pow(fmax(code, 0), 1 / 78.84375), v = pow(fmax(p - .8359375, 0) / (18.8515625 - 18.6875 * p), 1 / .1593017578125);

	return v * 10000 / 203;
}

// Die Farben der Palette sind gemessen wie der Film, über dem sie liegen: BT.601, BT.709 oder BT.2020 mit HDR
typedef struct { bool hdr; double kr, kb; int count; uint32_t from[1024], to[1024]; } tint;

static void tune(tint *t, const BLURAY_CLIP_INFO *c)
{
	const BLURAY_STREAM_INFO *v = c && c->video_stream_count ? &c->video_streams[0] : NULL;
	bool wide = v && v->color_space == BLURAY_COLOR_SPACE_BT2020;
	bool small = v && (v->format == BLURAY_VIDEO_FORMAT_480I || v->format == BLURAY_VIDEO_FORMAT_480P || v->format == BLURAY_VIDEO_FORMAT_576I || v->format == BLURAY_VIDEO_FORMAT_576P);

	memset(t, 0, sizeof(*t));
	t->hdr = v && v->dynamic_range_type != BLURAY_DYNAMIC_RANGE_SDR;
	t->kr = wide ? .2627 : small ? .299 : .2126;
	t->kb = wide ? .0593 : small ? .114 : .0722;
}

static uint32_t entry(const BD_PG_PALETTE_ENTRY *e) { return e->T ? (uint32_t)e->T << 24 | e->Y << 16 | e->Cr << 8 | e->Cb : 0; }

static uint32_t shade(tint *t, uint32_t raw)            // entry() -> sRGB, mit der Deckkraft vormultipliziert
{
	unsigned k = (raw ^ raw >> 9 ^ raw >> 18) & 1023;
	double y = ((int)(raw >> 16 & 255) - 16) / 219., cr = ((int)(raw >> 8 & 255) - 128) / 224., cb = ((int)(raw & 255) - 128) / 224.;
	double red = y + 2 * (1 - t->kr) * cr, blue = y + 2 * (1 - t->kb) * cb, c[3] = { blue, (y - t->kr * red - t->kb * blue) / (1 - t->kr - t->kb), red };
	uint32_t a = raw >> 24, out = a << 24;

	for (; t->from[k]; k = (k + 1) & 1023)
		if (t->from[k] == raw)
			return t->to[k];
	if (t->hdr) {
		double r = linear(c[2]), g = linear(c[1]), b = linear(c[0]);

		c[2] = 1.6605 * r - .5876 * g - .0728 * b;
		c[1] = -.1246 * r + 1.1329 * g - .0083 * b;
		c[0] = -.0182 * r - .1006 * g + 1.1187 * b;
		for (int i = 0; i < 3; i++)
			c[i] = c[i] <= .0031308 ? 12.92 * c[i] : 1.055 * pow(c[i], 1 / 2.4) - .055;
	}
	for (int i = 0; i < 3; i++)
		out |= (uint32_t)(fmin(fmax(c[i], 0), 1) * a + .5) << (8 * i);
	if (t->count < 700) {
		t->from[k] = raw;
		t->to[k] = out;
		t->count++;
	}
	return out;
}

static void size(plane *p, int w, int h)
{
	free(p->px);
	p->w = w;
	p->h = h;
	p->px = calloc((size_t)w * h, 4);
	p->x0 = w;
	p->y0 = h;
	p->x1 = p->y1 = 0;
}

static void wipe(plane *p, int x, int y, int w, int h)
{
	for (int i = y; p->px && i < y + h && i < p->h; i++)
		if (x < p->w)
			memset(p->px + (size_t)i * p->w + x, 0, (size_t)(x + w > p->w ? p->w - x : w) * 4);
}

static void bare(plane *p)
{
	if (p->x1 > p->x0 && p->y1 > p->y0)
		wipe(p, p->x0, p->y0, p->x1 - p->x0, p->y1 - p->y0);
	p->x0 = p->w;
	p->y0 = p->h;
	p->x1 = p->y1 = 0;
}

static void grow(plane *p, int x, int y, int w, int h)
{
	p->x0 = x < p->x0 ? x : p->x0;
	p->y0 = y < p->y0 ? y : p->y0;
	p->x1 = x + w > p->x1 ? x + w : p->x1;
	p->y1 = y + h > p->y1 ? y + h : p->y1;
	p->x1 = p->x1 > p->w ? p->w : p->x1;
	p->y1 = p->y1 > p->h ? p->h : p->y1;
}

static void drop(plane *p, int i)
{
	free(p->shots[i].px);
	memmove(p->shots + i, p->shots + i + 1, (--p->count - i) * sizeof(shot));
	p->told -= p->told > i;
}

// so, wie die Ebene jetzt aussieht, gilt sie ab at; was dort schon für später stand, ist überholt
static void take(bluray *d, plane *p, double at, bool stamped, bool raw)
{
	shot s = { .at = at, .stamped = stamped, .raw = raw, .id = ++d->change };
	int x0 = p->w, x1 = 0, y0 = p->h, y1 = 0;

	for (int y = p->y0; p->px && y < p->y1; y++) {          // was wirklich bemalt ist
		const uint32_t *row = p->px + (size_t)y * p->w;
		int a = p->x0, b = p->x1;

		while (a < b && !row[a])
			a++;
		if (a == b)
			continue;
		while (!row[b - 1])
			b--;
		x0 = a < x0 ? a : x0;
		x1 = b > x1 ? b : x1;
		y0 = y < y0 ? y : y0;
		y1 = y + 1;
	}
	if (x1 > x0 && (s.px = malloc((size_t)(x1 - x0) * (y1 - y0) * 4))) {
		s.x = x0;
		s.y = y0;
		s.w = x1 - x0;
		s.h = y1 - y0;
		for (int y = 0; y < s.h; y++)
			memcpy(s.px + (size_t)y * s.w, p->px + (size_t)(y + y0) * p->w + x0, (size_t)s.w * 4);
	}
	while (!stamped && p->count && (p->shots[p->count - 1].stamped || p->shots[p->count - 1].at >= at - .0005))
		drop(p, p->count - 1);
	if (p->count == SHOTS)
		drop(p, 1);     // der erste ist vielleicht gerade zu sehen
	p->shots[p->count++] = s;
}

static double menuTime(bluray *d, bool anew)            // wann das zu sehen sein soll, was ein Menü jetzt zeichnet
{
	double now = d->h->now(d->h->m);

	if (d->phase == PRESSING || d->asked)
		d->lead = 0;
	else if (anew)
		d->lead = fmax(0, d->end - now);
	return now + d->lead;
}

static void draw(void *v, const BD_OVERLAY *o)
{
	bluray *d = v;
	double at;
	plane *p;

	if (!o)
		return;
	at = o->plane == BD_OVERLAY_IG ? menuTime(d, o->cmd == BD_OVERLAY_CLOSE || d->phase == READING) : o->pts < 0 ? d->end : o->pts / 90000.;
	if (o->plane == BD_OVERLAY_IG && (o->cmd == BD_OVERLAY_INIT || o->cmd == BD_OVERLAY_CLOSE))
		d->epoch = at;
	pthread_mutex_lock(&d->lock);
	p = &d->plane[o->plane == BD_OVERLAY_IG ? MENUS : SUBTITLES];
	switch (o->cmd) {
	case BD_OVERLAY_INIT:
		size(p, o->w, o->h);
		break;
	case BD_OVERLAY_CLOSE:
		bare(p);
		take(d, p, at, false, true);
		break;
	case BD_OVERLAY_CLEAR: case BD_OVERLAY_HIDE:
		bare(p);
		break;
	case BD_OVERLAY_WIPE:
		wipe(p, o->x, o->y, o->w, o->h);
		break;
	case BD_OVERLAY_DRAW: {
		const BD_PG_RLE_ELEM *e = o->img;
		uint32_t color[256] = { 0 };

		if (!p->px || !e || !o->palette)
			break;
		for (int i = 0; i < 255; i++)
			color[i] = entry(&o->palette[i]);
		grow(p, o->x, o->y, o->w, o->h);
		for (int y = o->y; y < o->y + o->h; y++)
			for (int x = 0; x < o->w; x += e++->len)        // eine Zeile endet mit einem leeren Stück
				if (e->len && y < p->h && o->x + x < p->w) {
					int n = o->x + x + e->len > p->w ? p->w - o->x - x : e->len;

					memset_pattern4(p->px + (size_t)y * p->w + o->x + x, &color[e->color & 255], (size_t)n * 4);
				}
		break;
	}
	case BD_OVERLAY_FLUSH:
		take(d, p, at, o->plane != BD_OVERLAY_IG && o->pts >= 0, true);
	}
	pthread_mutex_unlock(&d->lock);
}

static void paint(void *v, const BD_ARGB_OVERLAY *o)            // aus einem Faden von Java, gilt sofort
{
	bluray *d = v;
	double at;
	plane *p;

	if (!o)
		return;
	at = d->h->now(d->h->m);
	pthread_mutex_lock(&d->lock);
	p = &d->plane[o->plane == BD_OVERLAY_BG ? BEHIND : MENUS];
	switch (o->cmd) {
	case BD_ARGB_OVERLAY_INIT:
		size(p, o->w, o->h);
		break;
	case BD_ARGB_OVERLAY_CLOSE:
		bare(p);
		take(d, p, at, false, false);
		break;
	case BD_ARGB_OVERLAY_DRAW:
		if (!p->px || !o->argb)
			break;
		grow(p, o->x, o->y, o->w, o->h);
		for (int y = 0; y < o->h && o->y + y < p->h; y++) {
			const uint32_t *from = o->argb + (size_t)y * o->stride;
			uint32_t *to = p->px + (size_t)(o->y + y) * p->w + o->x;

			for (int x = 0; x < o->w && o->x + x < p->w; x++) {
				uint32_t c = from[x], a = c >> 24;

				to[x] = a == 255 ? c : a == 0 ? 0 : a << 24 | ((c >> 16 & 255) * a + 127) / 255 << 16 | ((c >> 8 & 255) * a + 127) / 255 << 8 | ((c & 255) * a + 127) / 255;
			}
		}
		break;
	case BD_ARGB_OVERLAY_FLUSH:
		take(d, p, at, false, false);
	}
	pthread_mutex_unlock(&d->lock);
}

static const shot *shown(const plane *p, double t)
{
	const shot *s = NULL;

	for (int i = 0; i < p->count; i++)
		if (!p->shots[i].stamped && !p->shots[i].raw && p->shots[i].at <= t + .001)
			s = &p->shots[i];
	return s && s->px ? s : NULL;
}

static bool overlay(void *v, double at, struct disc_sheet *out)
{
	bluray *d = v;
	const shot *s[PLANES];
	const plane *big = NULL;
	int x0 = 1 << 20, y0 = 1 << 20, x1 = 0, y1 = 0;
	bool same = true;

	pthread_mutex_lock(&d->lock);
	for (int i = 0; i < PLANES; i++) {
		s[i] = i == BEHIND && !d->idle ? NULL : shown(&d->plane[i], at);
		if (s[i] && big && (d->plane[i].w != big->w || d->plane[i].h != big->h))
			s[i] = NULL;            // zwei Maße auf einmal gibt es nicht; die Untertitel müssen dann warten
		if (!s[i])
			continue;
		big = &d->plane[i];
		x0 = s[i]->x < x0 ? s[i]->x : x0;
		y0 = s[i]->y < y0 ? s[i]->y : y0;
		x1 = s[i]->x + s[i]->w > x1 ? s[i]->x + s[i]->w : x1;
		y1 = s[i]->y + s[i]->h > y1 ? s[i]->y + s[i]->h : y1;
	}
	for (int i = 0; i < PLANES; i++) {
		same &= d->drawn[i] == (s[i] ? s[i]->id : 0);
		d->drawn[i] = s[i] ? s[i]->id : 0;
	}
	if (!big) {
		pthread_mutex_unlock(&d->lock);
		*out = (struct disc_sheet){ 0 };
		return false;
	}
	if (!same) {
		static const int order[PLANES] = { BEHIND, SUBTITLES, MENUS };
		int w = x1 - x0, h = y1 - y0;

		if (d->sheetRoom < (size_t)w * h * 4)
			d->sheet = realloc(d->sheet, d->sheetRoom = (size_t)w * h * 4);
		memset(d->sheet, 0, (size_t)w * h * 4);
		for (int k = 0; k < PLANES; k++) {
			const shot *q = s[order[k]];

			for (int y = 0; q && y < q->h; y++) {
				const uint8_t *a = (const uint8_t *)(q->px + (size_t)y * q->w);
				uint8_t *b = (uint8_t *)(d->sheet + (size_t)(y + q->y - y0) * w + q->x - x0);

				for (int x = 0; x < q->w; x++, a += 4, b += 4)
					if (a[3] == 255 || !b[3])
						memcpy(b, a, 4);
					else if (a[3])
						for (int c = 0; c < 4; c++)
							b[c] = (uint8_t)(a[c] + (b[c] * (255 - a[3]) + 127) / 255);
			}
		}
		d->out = (struct disc_sheet){ big->w, big->h, x0, y0, w, h, w * 4, (uint8_t *)d->sheet, d->out.id + 1 };
	}
	*out = d->out;
	pthread_mutex_unlock(&d->lock);
	return true;
}

// Nach den Ereignissen: Zeitstempel der Untertitel auf die Achse, und ob ein Menü zu sehen ist
static void settle(bluray *d)
{
	double now = d->h->now(d->h->m), at[SHOTS];
	bool on[SHOTS], menu = d->menu;
	int n = 0;
	plane *p;
	tint t;
	bool tuned = false;

	pthread_mutex_lock(&d->lock);
	for (int k = SUBTITLES; k <= MENUS; k++)        // erst jetzt steht fest, zu welchem Clip sie gehören
		for (int i = 0; i < d->plane[k].count; i++) {
			shot *s = &d->plane[k].shots[i];
			uint32_t last = 0, out = 0;

			if (s->raw && s->px && !tuned)
				tune(&t, clipOf(d));
			tuned |= s->raw && s->px;
			for (int j = 0; s->raw && s->px && j < s->w * s->h; j++) {
				if (s->px[j] != last)
					out = (last = s->px[j]) ? shade(&t, last) : 0;
				s->px[j] = out;
			}
			s->raw = false;
		}
	p = &d->plane[SUBTITLES];
	for (int i = 0; i < p->count; i++)
		if (p->shots[i].stamped) {
			shot s = p->shots[i];

			s.at += d->feed.offset;
			s.stamped = false;
			for (; i > 0 && p->shots[i - 1].at > s.at; i--)
				p->shots[i] = p->shots[i - 1];
			p->shots[i] = s;
		}
	for (int k = 0; k < PLANES; k++) {              // was vorbei ist, vergessen
		while (d->plane[k].count > 1 && d->plane[k].told > (k == MENUS) && d->plane[k].shots[1].at < now - 1)
			drop(&d->plane[k], 0);
		if (k != MENUS)
			d->plane[k].told = d->plane[k].count;
	}
	for (p = &d->plane[MENUS]; p->told < p->count; p->told++)
		if ((p->shots[p->told].px != NULL) != menu) {
			menu = !menu;
			on[n] = menu;
			at[n++] = p->shots[p->told].at;
		}
	pthread_mutex_unlock(&d->lock);
	d->menu = menu;
	for (int i = 0; i < n; i++)
		d->h->state(d->h->m, at[i], on[i], d->popup);
}

// ---- der Ort ----

static struct disc_place spot(bluray *d, double t)              // t: Zeit im Titel
{
	struct disc_place p = { .at = d->base + t, .time = t, .menu = d->menu, .popup = d->popup, .own = (void *)(intptr_t)(d->playlist + 1) };

	d->mark = INFINITY;
	if (!d->pl)
		return p;
	p.duration = d->pl->duration / 90000.;
	p.angles = d->pl->angle_count > 1 ? d->pl->angle_count : 0;
	p.angle = p.angles ? d->angle : 0;
	p.chapters = (int)d->pl->chapter_count;
	for (int i = 0; i < p.chapters; i++) {
		double s = d->pl->chapters[i].start / 90000.;

		if (s <= t + .05)
			p.chapter = i + 1;
		else {
			d->mark = s;
			break;
		}
	}
	if (d->listing == 2)
		for (int i = 0; i < d->listed; i++)
			if ((int)d->list[i]->playlist == d->playlist) {
				p.title = i + 1;
				p.titles = d->listed;
			}
	return p;
}

static void map(bluray *d)              // die Zeitstempel des Clips auf die Achse
{
	const BLURAY_CLIP_INFO *c = clipOf(d);

	if (!c)
		return;
	d->feed.offset = d->base + ((double)c->start_time - (double)c->in_time) / 90000.;
	d->feed.skip = (c->in_time + fmax(0, d->from * 90000. - c->start_time)) / 90000.;
	d->feed.until = c->out_time / 90000.;
}

static enum AVCodecID codec(int type)
{
	switch (type) {
	case BLURAY_STREAM_TYPE_VIDEO_MPEG1: return AV_CODEC_ID_MPEG1VIDEO;
	case BLURAY_STREAM_TYPE_VIDEO_MPEG2: return AV_CODEC_ID_MPEG2VIDEO;
	case BLURAY_STREAM_TYPE_VIDEO_H264: return AV_CODEC_ID_H264;
	case BLURAY_STREAM_TYPE_VIDEO_VC1: return AV_CODEC_ID_VC1;
	case BLURAY_STREAM_TYPE_VIDEO_HEVC: return AV_CODEC_ID_HEVC;
	case BLURAY_STREAM_TYPE_AUDIO_MPEG1: case BLURAY_STREAM_TYPE_AUDIO_MPEG2: return AV_CODEC_ID_MP2;
	case BLURAY_STREAM_TYPE_AUDIO_LPCM: return AV_CODEC_ID_PCM_BLURAY;
	case BLURAY_STREAM_TYPE_AUDIO_AC3: return AV_CODEC_ID_AC3;
	case BLURAY_STREAM_TYPE_AUDIO_AC3PLUS: case BLURAY_STREAM_TYPE_AUDIO_AC3PLUS_SECONDARY: return AV_CODEC_ID_EAC3;
	case BLURAY_STREAM_TYPE_AUDIO_TRUHD: return AV_CODEC_ID_TRUEHD;
	case BLURAY_STREAM_TYPE_AUDIO_DTS: case BLURAY_STREAM_TYPE_AUDIO_DTSHD: case BLURAY_STREAM_TYPE_AUDIO_DTSHD_MASTER: case BLURAY_STREAM_TYPE_AUDIO_DTSHD_SECONDARY: return AV_CODEC_ID_DTS;
	}
	return AV_CODEC_ID_NONE;
}

static void route(bluray *d, int flow, const BLURAY_STREAM_INFO *s)
{
	static const double rates[8] = { 0, 24000 / 1001., 24, 25, 30000 / 1001., 0, 50, 60000 / 1001. };
	int pid = s ? s->pid : 0;

	feed_codec(&d->feed, flow, s ? codec(s->coding_type) : AV_CODEC_ID_NONE);
	if (flow == DISC_VIDEO && s)
		d->feed.flow[flow].fps = rates[s->rate & 7];
	if (pid == d->pes[flow].pid)
		return;
	feed_reset(&d->feed, flow);
	d->pes[flow].pid = pid;
	d->pes[flow].on = false;
	d->pes[flow].size = 0;
}

static void streams(bluray *d)
{
	const BLURAY_CLIP_INFO *c = clipOf(d);

	if (!c)
		return;
	route(d, DISC_VIDEO, c->video_stream_count ? &c->video_streams[0] : NULL);
	route(d, DISC_AUDIO, d->audio >= 1 && d->audio <= c->audio_stream_count ? &c->audio_streams[d->audio - 1] : NULL);
}

static void restart(bluray *d)          // sofort woanders weiter
{
	d->end = d->h->jump(d->h->m);
	d->waited = d->still = false;
	d->lead = d->epoch = 0;
	feed_reset(&d->feed, -1);
	for (int i = 0; i < 2; i++) {
		d->pes[i].on = false;
		d->pes[i].size = 0;
	}
	pthread_mutex_lock(&d->lock);
	while (d->plane[SUBTITLES].count)
		drop(&d->plane[SUBTITLES], 0);
	for (plane *p = &d->plane[MENUS]; p->count && p->shots[p->count - 1].at > d->end;)
		drop(p, p->count - 1);
	pthread_mutex_unlock(&d->lock);
}

static void deliver(bluray *d, int flow);

static void spill(bluray *d)            // was noch im Zerleger steckt, gehört zum alten Clip
{
	deliver(d, DISC_VIDEO);
	deliver(d, DISC_AUDIO);
	feed_flush(&d->feed);
}

static void load(bluray *d, int playlist)
{
	bd_free_title_info(d->pl);
	d->pl = bd_get_playlist_info(d->bd, playlist, d->angle > 1 ? d->angle - 1 : 0);
	d->playlist = playlist;
}

static void enter(bluray *d, int playlist)
{
	if (d->asked)
		restart(d);
	else if (!d->fresh)
		spill(d);
	if (d->waited)          // die Uhr lief weiter, während die Disc wartete
		d->end = fmax(d->end, d->h->now(d->h->m) + .04);
	if (!d->pl || d->playlist != playlist)
		load(d, playlist);
	d->clip = -1;
	d->base = d->end;
	d->from = d->quiet = 0;
	d->fresh = d->tell = true;
	d->still = d->waited = d->idle = d->dry = false;
	d->misses = 0;
}

static void item(bluray *d, int n)
{
	const BLURAY_CLIP_INFO *c;

	if (!d->fresh) {
		spill(d);
		if ((c = clipOf(d)) && n == d->clip + 1)        // nahtlos: genau da, wo der vorige aufhört
			d->end = d->base + (c->start_time + c->out_time - c->in_time) / 90000.;
	}
	d->clip = n;
	d->still = false;
	map(d);
	streams(d);
}

static void leapt(bluray *d, double t)          // libbluray liest jetzt ab t im Titel; das ist der Einstiegspunkt vor dem Ziel
{
	if (!d->fresh)
		restart(d);
	d->from = d->want >= 0 ? d->want : t;
	d->want = -1;
	d->entry = t;
	d->quiet = 0;
	d->base = d->end - d->from;
	d->fresh = d->tell = true;
	d->idle = d->dry = false;
	map(d);
}

static void film(bluray *d);

static void event(bluray *d, const BD_EVENT *e)
{
	switch (e->event) {
	case BD_EVENT_ERROR: d->broken = e->param ? (int)e->param : BD_ERROR_HDMV; break;
	case BD_EVENT_ENCRYPTED: d->broken = BD_ERROR_AACS; break;
	case BD_EVENT_READ_ERROR: d->misses++; break;
	case BD_EVENT_ANGLE:
		if (d->angle != (int)e->param) {
			d->angle = (int)e->param;
			if (d->pl)
				load(d, d->playlist);
			map(d);
		}
		break;
	case BD_EVENT_TITLE: {
		const BLURAY_TITLE *t = e->param == BLURAY_TITLE_FIRST_PLAY ? d->info->first_play : e->param == 0 ? d->info->top_menu : e->param <= d->info->num_titles ? d->info->titles[e->param] : NULL;

		d->java = t && t->bdj;
		break;
	}
	case BD_EVENT_PLAYLIST: enter(d, (int)e->param); break;
	case BD_EVENT_PLAYITEM: item(d, (int)e->param); break;
	case BD_EVENT_SEEK: leapt(d, e->param / 45000.); break;
	case BD_EVENT_PLAYLIST_STOP:
		if (!d->fresh)
			restart(d);
		d->fresh = true;
		break;
	case BD_EVENT_AUDIO_STREAM:
		d->recast |= d->asked && !d->fresh;
		d->audio = e->param == 0xff ? 0 : (int)e->param;
		streams(d);
		break;
	case BD_EVENT_PG_TEXTST:
		d->recast |= d->asked && !d->fresh;
		d->subOn = e->param;
		break;
	case BD_EVENT_PG_TEXTST_STREAM:
		d->recast |= d->asked && !d->fresh;
		d->sub = e->param == 0xfff ? 0 : (int)e->param;
		break;
	case BD_EVENT_STILL_TIME:
		if (!d->still) {
			d->still = true;
			d->seen = false;
			d->stillFor = e->param;
		}
		break;
	case BD_EVENT_STILL: d->hold = e->param; break;
	case BD_EVENT_END_OF_TITLE: d->ends++; break;
	case BD_EVENT_IDLE: d->idle = true; break;
	case BD_EVENT_POPUP:
		d->popup = e->param;
		d->h->state(d->h->m, d->phase == READING && !d->asked ? d->end : menuTime(d, false), d->menu, d->popup);
		break;
	case BD_EVENT_SOUND_EFFECT: {
		BLURAY_SOUND_EFFECT s;

		if (bd_get_sound_effect(d->bd, e->param, &s) > 0 && s.samples && s.num_frames)
			d->h->sound(d->h->m, s.samples, (int)s.num_frames, s.num_channels);
	}
	}
}

static void events(bluray *d, BD_EVENT *e)
{
	do
		if (e->event != BD_EVENT_NONE)
			event(d, e);
	while (bd_get_event(d->bd, e));
	settle(d);
}

static bool leap(bluray *d, struct disc_place p, double t);
static bool give(bluray *d, touch t);

static void tick(bluray *d)             // das Programm der Disc und bewegte Knöpfe, ohne zu lesen
{
	BD_EVENT e = { 0 };

	while (d->lateCount && d->h->now(d->h->m) >= d->epoch) {
		touch t = d->late[0];

		memmove(d->late, d->late + 1, --d->lateCount * sizeof(t));
		give(d, t);
	}
	d->phase = TICKING;
	for (int i = 0; i < 200; i++) {         // solange etwas passiert
		bd_read_ext(d->bd, NULL, 0, &e);
		if (e.event == BD_EVENT_NONE)
			break;
		events(d, &e);
		e = (BD_EVENT){ 0 };
	}
	settle(d);
	if (d->recast) {                // was schon gelesen ist, hat noch die alten Spuren
		struct disc_place p = d->h->shown(d->h->m);

		d->recast = false;
		if (!d->fresh && !d->still && p.own == (void *)(intptr_t)(d->playlist + 1) && p.duration > 0 && (!p.menu || p.popup))
			leap(d, p, p.time);
	}
}

// ---- lesen ----

static int64_t stamp(const uint8_t *p) { return (int64_t)(p[0] & 0x0e) << 29 | (AV_RB16(p + 1) >> 1) << 15 | AV_RB16(p + 3) >> 1; }

static void deliver(bluray *d, int flow)
{
	pes *w = &d->pes[flow];
	const uint8_t *p = w->data;
	int size = w->size, data, flags, x = 9, sub = -1;
	int64_t pts = AV_NOPTS_VALUE, dts;

	w->size = 0;
	if (!w->on || size < 9 || p[0] || p[1] || p[2] != 1 || (data = 9 + p[8]) >= size)
		return;
	flags = p[7];
	if (flags & 0x80 && data >= 14) {
		pts = stamp(p + x);
		x += 5;
	}
	dts = pts;
	if ((flags & 0xc0) == 0xc0 && data >= 19) {
		dts = stamp(p + x);
		x += 5;
	}
	if (flags & 1 && x < data) {            // Erweiterung: welcher Teilstrom das ist
		int e;

		x += (flags & 0x20 ? 6 : 0) + (flags & 0x10 ? 3 : 0) + (flags & 8 ? 1 : 0) + (flags & 4 ? 1 : 0) + (flags & 2 ? 2 : 0);
		e = x < data ? p[x++] : 0;
		x += (e & 0x80 ? 16 : 0) + (e & 0x40 ? 1 + (x < data ? p[x] : 0) : 0) + (e & 0x20 ? 2 : 0) + (e & 0x10 ? 2 : 0);
		if (e & 1 && x + 1 < data && !(p[x + 1] & 0x80))
			sub = p[x + 1];
	}
	if (flow == DISC_AUDIO) {
		disc_flow *f = &d->feed.flow[flow];

		if (f->codec == AV_CODEC_ID_TRUEHD && sub == 0x76)      // derselbe Ton noch einmal als Dolby Digital
			return;
		f->rate = 0;
		if (f->codec == AV_CODEC_ID_PCM_BLURAY && data + 4 < size) {
			static const uint8_t channels[16] = { 0, 1, 0, 2, 3, 3, 4, 4, 5, 6, 7, 8 };
			int r = p[data + 2] & 15;

			f->rate = r == 5 ? 192000 : r == 4 ? 96000 : 48000;
			if (!(f->channels = channels[p[data + 2] >> 4]))
				return;
		}
	}
	if (d->quiet > 0 && pts != AV_NOPTS_VALUE) {
		if (pts / 90000. + d->feed.offset - d->base < d->quiet - .0005)
			return;
		if (flow == DISC_VIDEO)
			d->quiet = 0;
	} else if (d->quiet > 0)
		return;
	feed_data(&d->feed, flow, p + data, size - data, pts, dts);
	if (pts != AV_NOPTS_VALUE) {
		double t = pts / 90000. + d->feed.offset - d->base;

		if (pts / 90000. < d->feed.skip || (d->feed.until > 0 && pts / 90000. >= d->feed.until))
			return;
		d->end = fmax(d->end, d->base + t + .04);
		if (flow == DISC_VIDEO && t >= d->mark - .001)
			d->h->place(d->h->m, spot(d, d->mark));
	}
}

static void units(bluray *d, const uint8_t *b, int n)
{
	for (; n >= 192; b += 192, n -= 192) {
		const uint8_t *p = b + 4;
		int pid = AV_RB16(p + 1) & 0x1fff, from = p[3] & 0x20 ? 5 + p[4] : 4, flow, size;
		pes *w;

		if (p[0] != 0x47 || p[1] & 0x80 || !(p[3] & 0x10) || from >= 188 || !pid)
			continue;
		for (flow = 0; flow < 2 && d->pes[flow].pid != pid; flow++)
			;
		if (flow == 2)
			continue;
		w = &d->pes[flow];
		size = 188 - from;
		if (p[1] & 0x40) {
			deliver(d, flow);
			w->on = true;
			w->want = size >= 6 && AV_RB16(p + from + 4) ? 6 + AV_RB16(p + from + 4) : 0;
		}
		if (!w->on)
			continue;
		if (w->size + size > w->room)
			w->data = realloc(w->data, w->room = (w->size + size) * 2 + 65536);
		memcpy(w->data + w->size, p + from, size);
		w->size += size;
		if (w->want && w->size >= w->want) {    // ganz da: nicht erst auf das nächste warten
			w->size = w->want;
			deliver(d, flow);
			w->on = false;
		}
	}
}

static int trouble(bluray *d)
{
	int what = d->broken;

	d->broken = 0;
	if (what == BD_ERROR_AACS || what == BD_ERROR_BDPLUS) {
		d->h->log(d->h->m, "encrypted:%s", what == BD_ERROR_BDPLUS ? "libbdplus" : "libaacs");
		return DISC_FAIL;
	}
	if (d->plain) {
		d->h->log(d->h->m, "libbluray");
		return DISC_FAIL;
	}
	film(d);
	if (d->info->bdj_detected && !d->info->bdj_handled)
		d->h->log(d->h->m, "menu:java");
	return DISC_MORE;
}

static int next(void *v, double *hold)
{
	bluray *d = v;
	bool over = *hold > 0;
	BD_EVENT e = { 0 };
	int n;

	tick(d);
	if (d->broken)
		return trouble(d);
	if (d->still || d->hold) {
		double now = d->h->now(d->h->m);

		if (!d->seen && !over) {        // erst alles zeigen, was davor kommt
			struct disc_place p;

			spill(d);
			if (d->tell)
				d->h->place(d->h->m, spot(d, d->from));
			d->tell = false;
			p = spot(d, d->end - d->base);
			p.still = true;
			d->h->place(d->h->m, p);
			return DISC_DRAIN;
		}
		if (!d->seen)
			d->stillFrom = now;
		d->seen = d->waited = true;
		if (d->still && d->stillFor > 0 && now >= d->stillFrom + d->stillFor) {
			d->still = false;
			bd_read_skip_still(d->bd);
			return DISC_MORE;
		}
		*hold = TICK;
		return DISC_WAIT;
	}
	d->phase = READING;
	d->idle = false;
	for (int i = 0; i < 16; i++) {
		n = bd_read_ext(d->bd, d->buf, UNIT, &e);
		events(d, &e);
		if (d->broken)
			return trouble(d);
		if (n <= 0)
			break;
		if (d->tell)
			d->h->place(d->h->m, spot(d, d->from));
		d->tell = d->fresh = d->asked = d->dry = false;
		d->played = true;
		d->misses = d->ends = 0;
		units(d, d->buf, n);
		if (d->still || d->hold)
			break;
		e = (BD_EVENT){ 0 };
	}
	if (n > 0)
		return DISC_MORE;
	if (d->idle) {          // ein Java-Menü ohne Film
		if (!d->dry) {
			spill(d);
			d->dry = true;
			return DISC_DRAIN;
		}
		d->waited = true;
		*hold = TICK;
		return DISC_WAIT;
	}
	if (d->ends && (d->plain || d->ends > 3)) {
		spill(d);
		return DISC_END;
	}
	if (d->misses) {        // ein Kratzer: etwas dahinter weiter; nur wenn auch das oft hintereinander nicht geht, ist Schluss
		if (d->misses > 20 || !d->pl) {
			d->h->log(d->h->m, "read error");
			return DISC_FAIL;
		}
		if (d->misses > 2) {
			d->want = -1;
			bd_seek_time(d->bd, (uint64_t)((d->end - d->base + d->misses) * 90000));
		}
		return DISC_MORE;
	}
	if (n < 0 && !d->plain && !d->played)   // das Programm der Disc ist zu Ende, ohne etwas zu spielen
		film(d);
	else if (n < 0)
		return DISC_END;
	return DISC_MORE;
}

// ---- Titel ----

static void *listing(void *v)
{
	bluray *d = v;
	int n = (int)bd_get_titles(d->bd, TITLES_RELEVANT, 0), all = 0;
	uint64_t longest = 0;

	for (int i = 0; i < n && all < 100; i++)
		if ((d->list[all] = bd_get_title_info(d->bd, i, 0))) {
			if (d->list[all]->duration > longest)
				longest = d->list[d->main = all]->duration;
			all++;
		}
	for (int i = 0, best = d->main; i < all; i++) {
		BLURAY_TITLE_INFO *t = d->list[i];

		if (i == best)
			d->main = d->listed;
		if (t->duration >= fmin(60 * 90000., longest / 10.))
			d->list[d->listed++] = t;
		else                    // Logos und Warntafeln
			bd_free_title_info(t);
	}
	__atomic_store_n(&d->listing, 2, __ATOMIC_RELEASE);
	return NULL;
}

// Der Reader hat genug voraus: Menüs laufen weiter, und einmal werden die Titel gelesen (auf einem Laufwerk dauert das Sekunden)
static double look(void *v)
{
	bluray *d = v;

	tick(d);
	if (!d->listing) {
		d->listing = 1;
		if (pthread_create(&d->lister, NULL, listing, d)) {
			d->lister = NULL;
			d->listing = 2;
		}
	}
	if (__atomic_load_n(&d->listing, __ATOMIC_ACQUIRE) == 2 && !d->reported) {
		d->reported = true;
		if (d->pl)              // jetzt ist bekannt, der wievielte Titel das ist
			d->h->place(d->h->m, spot(d, fmax(d->from, d->end - d->base)));
		return 0;
	}
	return d->menu || d->java ? TICK : d->reported ? -1 : .2;
}

static void gather(bluray *d)
{
	if (d->lister)
		pthread_join(d->lister, NULL);
	d->lister = NULL;
}

static void film(bluray *d)             // ohne die Menüs der Disc
{
	int best;

	d->plain = true;
	d->java = false;
	d->broken = d->ends = 0;
	gather(d);
	bd_get_titles(d->bd, TITLES_RELEVANT, 0);
	best = bd_get_main_title(d->bd);
	bd_get_event(d->bd, NULL);
	if (!bd_select_title(d->bd, best < 0 ? 0 : best))
		d->broken = BD_ERROR_HDMV;
}

static const BLURAY_TITLE_INFO *title(bluray *d, int id)
{
	return d->listing == 2 && id > 0 && id <= d->listed ? d->list[id - 1] : NULL;
}

static int titles(void *v, struct disc_title *out, int max)
{
	bluray *d = v;
	int n = 0;

	for (; __atomic_load_n(&d->listing, __ATOMIC_ACQUIRE) == 2 && n < d->listed && n < max; n++)
		out[n] = (struct disc_title){ .id = n + 1, .chapters = (int)d->list[n]->chapter_count, .duration = d->list[n]->duration / 90000., .main = n == d->main };
	return n;
}

static int chapters(void *v, int id, double *starts, int max)
{
	bluray *d = v;
	const BLURAY_TITLE_INFO *t = title(d, id) ?: d->pl;
	int n = t ? (int)t->chapter_count : 0;

	n = n > max ? max : n;
	for (int i = 0; i < n; i++)
		starts[i] = t->chapters[i].start / 90000.;
	return n;
}

static int tracks(void *v, int flow, struct disc_track *out, int max)
{
	bluray *d = v;
	const BLURAY_CLIP_INFO *c = clipOf(d);
	int n = !c ? 0 : flow == DISC_AUDIO ? c->audio_stream_count : c->pg_stream_count;

	n = n > max ? max : n;
	for (int i = 0; i < n; i++) {
		const BLURAY_STREAM_INFO *s = flow == DISC_AUDIO ? &c->audio_streams[i] : &c->pg_streams[i];
		struct disc_track *t = &out[i];
		const char *what = "";

		memset(t, 0, sizeof(*t));
		t->id = i + 1;
		snprintf(t->lang, sizeof(t->lang), "%s", strcmp((const char *)s->lang, "und") ? disc_lang2((const char *)s->lang) : "");
		if (flow != DISC_AUDIO) {
			t->on = d->subOn && d->sub == i + 1;
			continue;
		}
		switch (s->coding_type) {
		case BLURAY_STREAM_TYPE_AUDIO_LPCM: what = "PCM"; break;
		case BLURAY_STREAM_TYPE_AUDIO_AC3: what = "Dolby Digital"; break;
		case BLURAY_STREAM_TYPE_AUDIO_AC3PLUS: what = "Dolby Digital Plus"; break;
		case BLURAY_STREAM_TYPE_AUDIO_TRUHD: what = "Dolby TrueHD"; break;
		case BLURAY_STREAM_TYPE_AUDIO_DTS: what = "DTS"; break;
		case BLURAY_STREAM_TYPE_AUDIO_DTSHD: what = "DTS-HD"; break;
		case BLURAY_STREAM_TYPE_AUDIO_DTSHD_MASTER: what = "DTS-HD Master Audio"; break;
		}
		snprintf(t->name, sizeof(t->name), "%s%s", what, s->format == BLURAY_AUDIO_FORMAT_MONO ? " 1.0" : s->format == BLURAY_AUDIO_FORMAT_STEREO ? " 2.0" : " Surround");
		t->on = d->audio == i + 1;
	}
	return n;
}

// ---- bedienen ----

static bool on(bluray *d, struct disc_place p)          // die Playlist, die zu sehen ist, soll auch gelesen werden
{
	int playlist = (int)(intptr_t)p.own - 1;

	d->asked = true;
	return playlist >= 0 && (playlist == d->playlist || bd_select_playlist(d->bd, playlist));
}

static bool leap(bluray *d, struct disc_place p, double t)
{
	if (!on(d, p))
		return false;
	d->want = t = fmax(0, fmin(t, p.duration - .1));
	if (bd_seek_time(d->bd, (uint64_t)(t * 90000)) < 0) {
		d->want = -1;
		return d->asked = false;
	}
	if (d->subOn && t > 0) {        // der Untertitel, der dort gerade steht, kam schon früher; das Bild beginnt trotzdem erst dort
		BD_EVENT e;
		double entry;

		while (bd_get_event(d->bd, &e))
			event(d, &e);
		entry = d->entry;
		d->want = t;
		if (bd_seek_time(d->bd, (uint64_t)(fmax(0, t - 3) * 90000)) < 0)
			bd_seek_time(d->bd, (uint64_t)(t * 90000));
		while (bd_get_event(d->bd, &e))
			event(d, &e);
		d->quiet = entry;
	}
	return true;
}

static bool seek(void *v, double t)
{
	bluray *d = v;
	struct disc_place p = d->h->shown(d->h->m);

	return p.own && p.duration > 0 && (!p.menu || p.popup) && leap(d, p, t);
}

static void play(void *v, int id, int chapter)
{
	bluray *d = v;
	struct disc_place p = d->h->shown(d->h->m);
	const BLURAY_TITLE_INFO *t = title(d, id);

	d->want = -1;
	d->asked = true;
	if (id < 0) {           // von vorn
		d->ends = 0;
		if (d->plain || bd_play(d->bd) <= 0)
			film(d);
		return;
	}
	if (t && (int)t->playlist != d->playlist)
		bd_select_playlist(d->bd, t->playlist);
	else if (!t)
		on(d, p);
	if (chapter > 1 || (t && (int)t->playlist == d->playlist) || !t)
		bd_seek_chapter(d->bd, chapter > 1 ? chapter - 1 : 0);
}

static void choose(void *v, int flow, int id)
{
	bluray *d = v;
	if (flow == DISC_AUDIO)
		bd_select_stream(d->bd, BLURAY_AUDIO_STREAM, id, 1);
	else
		bd_select_stream(d->bd, BLURAY_PG_TEXTST_STREAM, id > 0 ? id : d->sub, id > 0);
	tick(d);
	seek(d, d->h->shown(d->h->m).time);     // was schon gelesen ist, hat noch die alte Spur
}

static void angle(void *v, int n)
{
	bluray *d = v;
	struct disc_place p = d->h->shown(d->h->m);

	if (n > 0 && on(d, p) && bd_select_angle(d->bd, n - 1))
		leap(d, p, p.time);
}

static bool press(bluray *d, uint32_t vk)
{
	bool good;

	d->phase = PRESSING;
	good = bd_user_input(d->bd, -1, vk) >= 0;
	settle(d);
	return good;
}

static bool give(bluray *d, touch t)            // eine Taste oder die Maus an das Menü
{
	int w, h, over;

	if (!d->java && !d->popup && d->h->now(d->h->m) < d->epoch) {
		int i = d->lateCount && t.vk == BD_VK_NONE && !t.click ? d->lateCount - 1 : d->lateCount;

		if (i < d->lateCount && (d->late[i].vk != BD_VK_NONE || d->late[i].click))
			i++;            // von mehreren Mausbewegungen zählt die letzte
		if (i < 8) {
			d->late[i] = t;
			d->lateCount = i + 1;
		}
		return true;
	}
	if (t.vk != BD_VK_NONE) {
		d->asked = true;
		return press(d, t.vk);
	}
	pthread_mutex_lock(&d->lock);
	w = d->plane[MENUS].w;
	h = d->plane[MENUS].h;
	pthread_mutex_unlock(&d->lock);
	if (!w)
		return false;
	d->phase = PRESSING;
	over = bd_mouse_select(d->bd, -1, (uint16_t)(fmin(fmax(t.x, 0), .9999) * w), (uint16_t)(fmin(fmax(t.y, 0), .9999) * h));
	settle(d);
	if (t.click && (over > 0 || d->java)) {
		d->asked = true;
		press(d, BD_VK_MOUSE_ACTIVATE);
	}
	return over > 0 || (t.click && d->java);
}

static bool key(void *v, int k)
{
	bluray *d = v;
	struct disc_place p = d->h->shown(d->h->m);     // danach geht es, nicht nach dem, was schon vorausgelesen ist
	static const uint32_t keys[] = { BD_VK_UP, BD_VK_DOWN, BD_VK_LEFT, BD_VK_RIGHT, BD_VK_ENTER, BD_VK_ROOT_MENU, BD_VK_POPUP, BD_VK_NONE, BD_VK_NONE, BD_VK_NONE, BD_VK_RED, BD_VK_GREEN, BD_VK_GREEN + 1 /* Gelb; in keys.h verschrieben */, BD_VK_BLUE };
	bool good;

	switch (k) {
	case DISC_MENU: case DISC_POPUP:
		d->asked = true;
		if (d->plain)           // der Film läuft ohne Menüs: vielleicht geht es ja jetzt
			good = false;
		else if (k == DISC_POPUP && (d->popup || d->java) && press(d, BD_VK_POPUP))
			good = true;
		else
			good = bd_menu_call(d->bd, -1) > 0;
		d->asked = good;
		return good;
	case DISC_BACK:         // ein Menü über dem Film geht damit zu
		return p.menu && d->popup && press(d, BD_VK_POPUP);
	case DISC_NEXT: case DISC_PREVIOUS: {
		double starts[200], t = 0;
		int n = chapters(d, p.title, starts, 200);

		if (!p.own || (p.menu && !p.popup))
			return false;
		if (k == DISC_NEXT)     // nach dem letzten Kapitel macht die Disc weiter
			t = p.chapter < n ? starts[p.chapter] : p.duration;
		else if (p.chapter > 0 && p.chapter <= n)       // kurz nach dem Anfang eines Kapitels zum vorigen, sonst an seinen Anfang
			t = starts[p.chapter - 1 - (p.chapter > 1 && p.time - starts[p.chapter - 1] < 3)];
		return leap(d, p, t);
	}
	}
	if (!d->java && !p.menu)        // das Menü ist gelesen, aber noch nicht zu sehen
		return false;
	return give(d, (touch){ .vk = k >= DISC_DIGIT ? (uint32_t)(BD_VK_0 + k - DISC_DIGIT) : keys[k] });
}

static bool point(void *v, double x, double y, bool click)
{
	bluray *d = v;

	return (d->java || d->h->shown(d->h->m).menu) && give(d, (touch){ BD_VK_NONE, x, y, click });
}

// ---- auf und zu ----

static const char *name(void *v) { return ((bluray *)v)->name; }

// Der Name, den der Film selbst hat, steht in einer kleinen XML-Datei, in mehreren Sprachen; sonst der des Datenträgers
static void naming(bluray *d, const char *lang)
{
	char path[64], raw[256] = "";
	void *data = NULL;
	int64_t size = 0;

	for (int i = 0; i < 2 && !raw[0]; i++) {
		snprintf(path, sizeof(path), "BDMV/META/DL/bdmt_%s.xml", i ? "eng" : lang);
		if (bd_read_file(d->bd, path, &data, &size) && data && size > 0) {
			char *text = calloc(1, (size_t)size + 1), *a, *b;

			memcpy(text, data, (size_t)size);
			if ((a = strstr(text, "<di:name>")) && (b = strstr(a, "</di:name>")) && b - a - 9 < (int)sizeof(raw))
				snprintf(raw, sizeof(raw), "%.*s", (int)(b - a - 9), a + 9);
			free(text);
		}
		free(data);
		data = NULL;
	}
	for (char *p; (p = strstr(raw, "&amp;"));)
		memmove(p + 1, p + 5, strlen(p + 5) + 1);
	for (char *p; (p = strstr(raw, "&apos;"));) {
		*p = '\'';
		memmove(p + 1, p + 6, strlen(p + 6) + 1);
	}
	if (raw[strspn(raw, " \t\r\n")] && strcasecmp(raw, "Blu-ray"))
		snprintf(d->name, sizeof(d->name), "%s", raw + strspn(raw, " \t\r\n"));
	else if (d->info->udf_volume_id)
		disc_pretty(d->info->udf_volume_id, d->name, sizeof(d->name));
}

static void finish(void *v)
{
	bluray *d = v;

	gather(d);
	if (d->bd) {
		bd_register_overlay_proc(d->bd, NULL, NULL);
		bd_register_argb_overlay_proc(d->bd, NULL, NULL, NULL);
		bd_free_title_info(d->pl);
		for (int i = 0; i < d->listed; i++)
			bd_free_title_info(d->list[i]);
		bd_close(d->bd);
	}
	feed_free(&d->feed);
	for (int i = 0; i < 2; i++)
		free(d->pes[i].data);
	for (int k = 0; k < PLANES; k++) {
		while (d->plane[k].count)
			drop(&d->plane[k], 0);
		free(d->plane[k].px);
	}
	free(d->sheet);
	pthread_mutex_destroy(&d->lock);
	free(d);
}

static void note(const char *text) { fputs(text, stderr); }

static bool runs(const char *home)      // ein Java für diesen Prozessor
{
	char path[1024];
	struct mach_header_64 head;
	bool ok = false;
	FILE *f;

	snprintf(path, sizeof(path), "%s/lib/server/libjvm.dylib", home);
	if (!(f = fopen(path, "rb")))
		return false;
	if (fread(&head, sizeof(head), 1, f) == 1)
		ok = head.magic != MH_MAGIC_64 || head.cputype ==
#ifdef __arm64__
			CPU_TYPE_ARM64;
#else
			CPU_TYPE_X86_64;
#endif
	fclose(f);
	return ok;
}

// Menüs in Java: die Laufzeit neben dieser Bibliothek, sonst eine, die der Nutzer installiert hat. Java 17 zuerst, damit sind die Menüs geprüft
static bool java(char *home, int size)
{
	static const char *const places[] = {
		"/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home", "/usr/local/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home",
		"/Library/Java/JavaVirtualMachines/*17*/Contents/Home", "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home",
		"/usr/local/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home", "/Library/Java/JavaVirtualMachines/*/Contents/Home",
		"/opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home", "/usr/local/opt/openjdk/libexec/openjdk.jdk/Contents/Home",
	};
	const char *own = getenv("JAVA_HOME");
	Dl_info here;
	glob_t g = { 0 };
	bool found = false;

	if (own && runs(own))
		return snprintf(home, size, "%s", own) > 0;
	if (dladdr((void *)java, &here) && here.dli_fname && strrchr(here.dli_fname, '/')) {
		snprintf(home, size, "%.*s/Java", (int)(strrchr(here.dli_fname, '/') - here.dli_fname), here.dli_fname);
		if (runs(home))
			return true;
	}
	for (int i = 0; i < (int)(sizeof(places) / sizeof(places[0])) && !found; i++) {
		if (glob(places[i], 0, NULL, &g) == 0)
			for (size_t k = 0; k < g.gl_pathc && !found; k++)
				if ((found = runs(g.gl_pathv[k])))
					snprintf(home, size, "%s", g.gl_pathv[k]);
		globfree(&g);
	}
	return found;
}

static void *begin(const char *path, const struct disc_host *h, char *error, int size)
{
	bluray *d = calloc(1, sizeof(*d));
	const char *log = getenv("CLDISC_LOG");
	char lang[3], country[3], home[1024];

	d->h = h;
	pthread_mutex_init(&d->lock, NULL);
	feed_init(&d->feed, h);
	d->want = -1;
	d->playlist = d->clip = -1;
	d->mark = INFINITY;
	d->fresh = true;
	bd_set_debug_mask(log ? (uint32_t)strtoul(log, NULL, 0) | DBG_CRIT : 0);
	if (log)
		bd_set_debug_handler(note);
	d->bd = bd_init();
	if (d->bd && java(home, sizeof(home)))
		bd_set_player_setting_str(d->bd, BLURAY_PLAYER_JAVA_HOME, home);
	if (d->bd && getenv("HOME")) {          // was sich solche Discs merken, etwa die Stelle im Film
		snprintf(home, sizeof(home), "%s/Library/Application Support/org.clokeos.Player/Discs", getenv("HOME"));
		bd_set_player_setting_str(d->bd, BLURAY_PLAYER_PERSISTENT_ROOT, home);
		snprintf(home, sizeof(home), "%s/Library/Caches/org.clokeos.Player/Discs", getenv("HOME"));
		bd_set_player_setting_str(d->bd, BLURAY_PLAYER_CACHE_ROOT, home);
	}
	if (!d->bd || !bd_open_disc(d->bd, path, NULL) || !(d->info = bd_get_disc_info(d->bd)) || !d->info->bluray_detected) {
		snprintf(error, size, "%s", d->info && d->info->aacs_detected ? "encrypted:libaacs" : "libbluray");
		finish(d);
		return NULL;
	}
	if ((d->info->aacs_detected && !d->info->aacs_handled) || (d->info->bdplus_detected && !d->info->bdplus_handled)) {
		snprintf(error, size, "encrypted:%s", d->info->aacs_detected && !d->info->aacs_handled ? "libaacs" : "libbdplus");
		finish(d);
		return NULL;
	}
	disc_user_lang(lang, country);
	bd_set_player_setting_str(d->bd, BLURAY_PLAYER_SETTING_AUDIO_LANG, disc_lang3(lang));
	bd_set_player_setting_str(d->bd, BLURAY_PLAYER_SETTING_PG_LANG, disc_lang3(lang));
	bd_set_player_setting_str(d->bd, BLURAY_PLAYER_SETTING_MENU_LANG, disc_lang3(lang));
	bd_set_player_setting_str(d->bd, BLURAY_PLAYER_SETTING_COUNTRY_CODE, country);
	// Region wie bei einem Gerät, das in diesem Land gekauft wurde
	bd_set_player_setting(d->bd, BLURAY_PLAYER_SETTING_REGION_CODE, !country[0] ? BLURAY_REGION_B : strstr("US CA MX BR AR CL CO PE VE JP KR TW HK MO TH SG MY ID PH VN KH LA MM", country) ? BLURAY_REGION_A
	                    : strstr("CN RU IN PK BD NP LK MN KZ UZ TM TJ KG BY UA MD", country) ? BLURAY_REGION_C : BLURAY_REGION_B);
	bd_set_player_setting(d->bd, BLURAY_PLAYER_SETTING_PARENTAL, 99);
	bd_set_player_setting(d->bd, BLURAY_PLAYER_SETTING_AUDIO_CAP, 0xffff);
	bd_set_player_setting(d->bd, BLURAY_PLAYER_SETTING_VIDEO_CAP, BLURAY_VCAP_SECONDARY_HD | BLURAY_VCAP_25Hz_50Hz);
	bd_set_player_setting(d->bd, BLURAY_PLAYER_SETTING_DECODE_PG, 1);
	naming(d, disc_lang3(lang));
	bd_register_overlay_proc(d->bd, d, draw);
	bd_register_argb_overlay_proc(d->bd, d, paint, NULL);
	restart(d);
	if (d->info->no_menu_support || bd_play(d->bd) <= 0)
		film(d);
	if (d->info->bdj_detected && !d->info->bdj_handled && d->plain)
		h->log(h->m, "menu:java");
	return d;
}

const struct disc_class disc_bluray = { DISC_BLURAY, begin, finish, next, look, key, point, seek, play, choose, angle, tracks, titles, chapters, overlay, name };
