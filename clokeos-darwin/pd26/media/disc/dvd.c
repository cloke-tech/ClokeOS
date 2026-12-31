// dvd.c - ClokeOS: DVD-Video mit Menüs über libdvdnav, siehe disc.h
//
// libdvdnav führt das Programm der Disc aus und liefert Blöcke. Jeder VOBU (etwa eine halbe Sekunde) beginnt mit einem NAV-Paket: von wann
// bis wann er dauert und welche Knöpfe gelten. Beides merken wir uns mit seiner Zeit, damit Hervorhebung und Tastendruck zu dem Bild
// passen, das gerade zu sehen ist, nicht zu dem, das schon gelesen wurde.
//
// Kopierschutz: Hier steht nichts, was ihn aufhebt. Hat der Nutzer libdvdcss installiert, benutzt libdvdread sie von selbst.
#include "disc.h"
#include <dvdnav/dvdnav.h>
#include <libavutil/intreadwrite.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define NAVS 64
#define SPUS 24
#define STEPS 32

typedef struct { double at; bool on; uint8_t color[4], alpha[4]; } step;       // Farben und Deckkraft ändern sich, das Bild nicht
typedef struct {
	double from;
	bool forced;
	int x, y, w, h, steps;
	step step[STEPS];
	uint8_t *px;            // ein Byte je Punkt, 0 bis 3; NULL: nichts zu sehen
} spu;
typedef struct { double from; int button, height; pci_t pci; } nav;

typedef struct {
	const struct disc_host *h;
	dvdnav_t *dvd;
	disc_feed feed;
	char name[128];
	double end;                     // bis hierhin ist die Zeitachse belegt
	bool waited, asked, still, held, menu, forcedOnly;      // held: die Disc wartet, bis alles gezeigt ist, oder auf den Nutzer
	double stillFrom, length;       // stillFrom < 0: das Standbild ist noch nicht zu sehen
	double want;                    // Ziel eines Sprungs im Titel, < 0: keins
	double cell;                    // Länge der Zelle
	int tries, leapt;
	int title, titles, chapter, chapters, angle, angles, audio, sub, height, misses;
	struct disc_place last;
	uint32_t clut[16];
	uint8_t *raw;                   // ein Untertitelbild, das noch nicht ganz da ist
	int size, room;
	int64_t rawAt;
	struct disc_title list[100];
	double *marks[100];             // die Kapitelanfänge dazu
	int listed;
	pthread_mutex_t lock;           // schützt alles, was darunter steht
	nav navs[NAVS];
	int navCount;
	spu spus[SPUS];
	int spuCount;
	uint64_t change, drawn;
	uint8_t *sheet;
	size_t sheetRoom;
	struct disc_sheet out;
	int drawnNav, drawnSpu, drawnStep;
} dvd;

static bool ok(dvdnav_status_t s) { return s == DVDNAV_STATUS_OK; }

static void moving(dvd *d) { d->still = false; d->stillFrom = -1; }

// Vor einem Sprung in einen Titel: Ein Standbild, das noch wartet, wartet bei libdvdnav sonst danach weiter. dvdnav_still_skip übergeht auch
// das nächste; an den Anfang des Abschnitts zurückzugehen, beendet nur dieses
static void wake(dvd *d)
{
	if (d->held)
		dvdnav_top_pg_search(d->dvd);
	d->held = false;
}

static bool hop(dvd *d, dvdnav_status_t s)      // der Nutzer will woandershin
{
	d->asked |= ok(s);
	return ok(s);
}

static bool part(dvd *d, int title, int chapter)
{
	wake(d);
	return hop(d, chapter > 1 ? dvdnav_part_play(d->dvd, title, chapter) : dvdnav_title_play(d->dvd, title));
}

// die Knöpfe gelten nur in der Zeit, die im NAV-Paket steht
static bool buttons(const nav *n, double at)
{
	const hl_gi_t *g = &n->pci.hli.hl_gi;
	double t = n->pci.pci_gi.vobu_s_ptm / 90000.0 + at - n->from;

	return (g->hli_ss & 3) && (g->btn_ns & 63) && t > g->hli_s_ptm / 90000.0 - .02 && (g->hli_e_ptm == 0xffffffff || !g->hli_e_ptm || t < g->hli_e_ptm / 90000.0);
}

// ---- Untertitel und Menübilder ----

static unsigned nibble(const uint8_t *p, int at) { return at & 1 ? p[at / 2] & 15 : p[at / 2] >> 4; }

static void lines(spu *s, const uint8_t *p, int size, int at, int first)
{
	at *= 2;
	for (int y = first; y < s->h; y += 2) {
		for (int x = 0; x < s->w;) {
			unsigned v = 0;

			for (int n = 0; n < 4 && (n == 0 || v < 1u << (2 * n)); n++) {
				if (at >= size * 2)
					return;
				v = v << 4 | nibble(p, at++);
			}
			int run = v >> 2 ? (int)(v >> 2) : s->w - x;

			run = run > s->w - x ? s->w - x : run;
			memset(s->px + y * s->w + x, v & 3, run);
			x += run;
		}
		at = (at + 1) & ~1;
	}
}

static void keep(dvd *d, spu s)
{
	pthread_mutex_lock(&d->lock);
	if (d->spuCount == SPUS) {
		free(d->spus[0].px);
		memmove(d->spus, d->spus + 1, (SPUS - 1) * sizeof(spu));
		d->spuCount--;
	}
	d->spus[d->spuCount++] = s;
	d->change++;
	pthread_mutex_unlock(&d->lock);
}

static void blank(dvd *d)       // ab hier ist nichts mehr davon zu sehen, was vorher kam
{
	d->size = 0;
	keep(d, (spu){ .from = d->end, .steps = 1 });
}

static void addSpu(dvd *d, const uint8_t *p, int size, int64_t pts)
{
	int control = size >= 4 ? AV_RB16(p + 2) : 0, at = control, top = 0, bottom = 0;
	step now = { 0 };
	spu s = { 0 };

	if (control < 4 || control + 4 > size)
		return;
	s.from = pts / 90000.0 + d->feed.offset;
	for (int n = 0; n < STEPS && at + 4 <= size; n++) {
		int next = AV_RB16(p + at + 2), i = at + 4;
		bool changed = false;

		now.at = AV_RB16(p + at) * 1024 / 90000.0;
		for (bool more = true; more && i < size;)
			switch (p[i++]) {
			case 0x00:
				s.forced = true;        // fällt durch
			case 0x01:
				now.on = changed = true;
				break;
			case 0x02:
				now.on = false;
				changed = true;
				break;
			case 0x03: case 0x04:
				for (int k = 0; k < 4 && i + 1 < size; k++)
					(p[i - 1] == 3 ? now.color : now.alpha)[3 - k] = nibble(p + i, k);
				changed = true;
				i += 2;
				break;
			case 0x05:
				if (i + 6 > size)
					return;
				s.x = p[i] << 4 | p[i + 1] >> 4;
				s.w = ((p[i + 1] & 15) << 8 | p[i + 2]) - s.x + 1;
				s.y = p[i + 3] << 4 | p[i + 4] >> 4;
				s.h = ((p[i + 4] & 15) << 8 | p[i + 5]) - s.y + 1;
				i += 6;
				break;
			case 0x06:
				if (i + 4 > size)
					return;
				top = AV_RB16(p + i);
				bottom = AV_RB16(p + i + 2);
				i += 4;
				break;
			case 0x07:                      // Farbwechsel innerhalb des Bildes (Karaoke)
				i += i + 2 <= size ? AV_RB16(p + i) : size;
				break;
			default:
				more = false;
			}
		if (changed && s.steps < STEPS)
			s.step[s.steps++] = now;
		if (next <= at)
			break;
		at = next;
	}
	if (d->forcedOnly && !d->menu && !s.forced)     // Untertitel sind aus: nur, was die Disc unbedingt zeigen will
		return;
	if (s.w <= 0 || s.h <= 0 || s.w > 2048 || s.h > 1200 || !top || !s.steps || !(s.px = calloc(s.w, s.h)))
		return;
	lines(&s, p, control, top, 0);
	lines(&s, p, control, bottom, 1);
	keep(d, s);
}

static uint32_t paint(uint32_t c, int alpha)    // 0x00YYCrCb -> BGRA mit eingerechneter Deckkraft
{
	double y = 1.164 * ((c >> 16 & 255) - 16.0), cr = (c >> 8 & 255) - 128.0, cb = (c & 255) - 128.0;
	double v[3] = { y + 2.018 * cb, y - 0.813 * cr - 0.391 * cb, y + 1.596 * cr };
	uint32_t out = (uint32_t)(alpha * 17) << 24;

	for (int i = 0; i < 3; i++)
		out |= (uint32_t)(fmin(fmax(v[i], 0), 255) * alpha / 15 + .5) << (8 * i);
	return out;
}

static bool overlay(void *v, double at, struct disc_sheet *out)
{
	dvd *d = v;
	const nav *n = NULL;
	const spu *s = NULL;
	int in = -1, is = -1, step = -1;

	pthread_mutex_lock(&d->lock);
	for (int i = 0; i < d->navCount; i++)
		if (d->navs[i].from <= at + .001)
			n = &d->navs[in = i];
	for (int i = 0; i < d->spuCount; i++)
		if (d->spus[i].from + d->spus[i].step[0].at <= at + .001)
			s = &d->spus[is = i];
	for (int i = 0; s && s->px && i < s->steps; i++)
		if (s->from + s->step[i].at <= at + .001)
			step = i;
	if (!s || step < 0 || !s->step[step].on) {
		pthread_mutex_unlock(&d->lock);
		*out = (struct disc_sheet){ 0 };
		return false;
	}
	if (d->drawn != d->change || d->drawnNav != in || d->drawnSpu != is || d->drawnStep != step) {
		dvdnav_highlight_area_t a = { 0 };
		uint32_t normal[4], lit[4], *to;
		bool light = n && n->button > 0 && buttons(n, at) && ok(dvdnav_get_highlight_area((pci_t *)&n->pci, n->button, 0, &a)) && a.palette;

		if (d->sheetRoom < (size_t)s->w * s->h * 4)
			d->sheet = realloc(d->sheet, d->sheetRoom = (size_t)s->w * s->h * 4);
		for (int i = 0; i < 4; i++) {
			normal[i] = paint(d->clut[s->step[step].color[i]], s->step[step].alpha[i]);
			lit[i] = paint(d->clut[a.palette >> (16 + 4 * i) & 15], a.palette >> (4 * i) & 15);
		}
		to = (uint32_t *)d->sheet;
		for (int y = 0; to && y < s->h; y++) {
			const uint8_t *p = s->px + y * s->w;
			bool row = light && y + s->y >= a.sy && y + s->y <= a.ey;

			for (int x = 0; x < s->w; x++)
				*to++ = (row && x + s->x >= a.sx && x + s->x <= a.ex ? lit : normal)[p[x]];
		}
		d->drawn = d->change;
		d->drawnNav = in;
		d->drawnSpu = is;
		d->drawnStep = step;
		d->out = (struct disc_sheet){ 720, n ? n->height : d->height, s->x, s->y, s->w, s->h, s->w * 4, d->sheet, d->out.id + 1 };
	}
	*out = d->out;
	pthread_mutex_unlock(&d->lock);
	return true;
}

// ---- lesen ----

static void pes(void *arg, int id, const uint8_t *p, int size, int64_t pts, int64_t dts)
{
	dvd *d = arg;
	int kind = id & 255, sub = id >> 8, n;
	enum AVCodecID codec;

	if (kind == 0xe0) {
		feed_data(&d->feed, DISC_VIDEO, p, size, pts, dts);
		return;
	}
	if ((kind & 0xe0) == 0xc0) {
		n = kind & 7;
		codec = AV_CODEC_ID_MP2;
	} else if (kind != 0xbd || size < 4) {
		return;
	} else if (sub >= 0x20 && sub < 0x40) {
		if ((sub & 31) != (d->sub < 0 && d->menu ? 0 : d->sub))
			return;
		if (pts != AV_NOPTS_VALUE) {
			d->size = 0;
			d->rawAt = pts;
		} else if (d->size == 0)
			return;
		if (d->size + size > d->room)
			d->raw = realloc(d->raw, d->room = d->size + size + 4096);
		memcpy(d->raw + d->size, p, size);
		d->size += size;
		if (d->size >= AV_RB16(d->raw)) {
			addSpu(d, d->raw, AV_RB16(d->raw), d->rawAt);
			d->size = 0;
		}
		return;
	} else if (sub >= 0x80 && sub < 0x90) {
		n = sub & 7;
		codec = sub & 8 ? AV_CODEC_ID_DTS : AV_CODEC_ID_AC3;
	} else if (sub >= 0xa0 && sub < 0xa8) {
		n = sub & 7;
		codec = AV_CODEC_ID_PCM_DVD;
	} else
		return;
	if (n != d->audio)
		return;
	if (codec != AV_CODEC_ID_MP2) {
		p += 3;
		size -= 3;
	}
	feed_codec(&d->feed, DISC_AUDIO, codec);
	if (codec == AV_CODEC_ID_PCM_DVD) {
		static const int rates[4] = { 48000, 96000, 44100, 32000 };

		d->feed.flow[DISC_AUDIO].rate = rates[p[1] >> 4 & 3];
		d->feed.flow[DISC_AUDIO].channels = 1 + (p[1] & 7);
	} else
		d->feed.flow[DISC_AUDIO].rate = 0;
	feed_data(&d->feed, DISC_AUDIO, p, size, pts, dts);
}

static void streams(dvd *d)
{
	int8_t a = dvdnav_get_active_audio_stream(d->dvd), s = dvdnav_get_active_spu_stream(d->dvd);
	int cur = 1, count = 1;

	if (a != d->audio) {
		d->audio = a;
		feed_reset(&d->feed, DISC_AUDIO);
	}
	d->sub = s == -1 ? -1 : s & 31;
	d->forcedOnly = s != -1 && (s & 0x80);
	if (ok(dvdnav_get_angle_info(d->dvd, &cur, &count))) {
		d->angle = cur;
		d->angles = count;
	}
}

static void picture(dvd *d)
{
	uint32_t w = 0, h = 0;
	bool wide = dvdnav_get_video_aspect(d->dvd) == 3;

	if (!ok(dvdnav_get_video_resolution(d->dvd, &w, &h)) || h < 240)
		h = 576;
	d->height = h > 480 ? 576 : 480;
	d->feed.flow[DISC_VIDEO].sar = d->height == 576 ? wide ? (AVRational){ 64, 45 } : (AVRational){ 16, 15 } : wide ? (AVRational){ 32, 27 } : (AVRational){ 8, 9 };
	if (w && w < 700)       // halbe Breite: die Bildpunkte sind doppelt so breit
		d->feed.flow[DISC_VIDEO].sar.num *= w < 400 ? 2 : 1;
}

// libdvdnav springt nur ungefähr und landet bei mehreren Winkeln in irgendeinem oder am Anfang der Szene: also hinein in den ersten, der
// richtige kommt mit einem der nächsten Abschnitte. Was bis zum Ziel noch fehlt, wird unsichtbar mitdecodiert (navigate). Mit Untertiteln
// noch etwas früher: die Zeile, die am Ziel zu sehen ist, hat schon vorher angefangen
static bool leap(dvd *d, double t)
{
	int cur = 1, count = 1;
	uint64_t to;
	bool good;

	wake(d);
	dvdnav_get_angle_info(d->dvd, &cur, &count);
	to = (uint64_t)(fmax(0, t - (d->sub >= 0 ? 4 : count > 1 ? 3 : 1)) * 90000);
	if (cur > 1)
		dvdnav_angle_change(d->dvd, 1);
	good = ok(dvdnav_jump_to_sector_by_time(d->dvd, to, SEEK_SET)) || ok(dvdnav_time_search(d->dvd, to));
	if (cur > 1)
		dvdnav_angle_change(d->dvd, cur);
	d->leapt = good && cur > 1 ? 2 : 0;
	return hop(d, good ? DVDNAV_STATUS_OK : DVDNAV_STATUS_ERR);
}

static double elapsed(dvd *d)           // im Titel, am Anfang des Abschnitts
{
	const pci_t *p = dvdnav_get_current_nav_pci(d->dvd);
	const dsi_t *s = dvdnav_get_current_nav_dsi(d->dvd);
	double t = dvdnav_get_current_time(d->dvd) / 90000.0;
	bool block = false;

	// der zweite Winkel liegt als eigene Zelle hinter dem ersten: libdvdnav zählt den dann mit
	for (int i = 0; i < 9 && (s->sml_pbi.category & 0x4000); i++)
		block |= p->nsml_agli.nsml_agl_dsta[i] || s->sml_agli.data[i].address;
	return block && d->angle > 1 && !d->leapt ? fmax(0, t - d->cell) : t;
}

static void navigate(dvd *d)
{
	pci_t *p = dvdnav_get_current_nav_pci(d->dvd);
	double from = p->pci_gi.vobu_s_ptm / 90000.0, to = p->pci_gi.vobu_e_ptm / 90000.0, time = d->menu ? 0 : elapsed(d), left = 0, at;
	int button = 0;
	nav *n;

	if (d->waited)          // die Uhr lief weiter, während die Disc wartete
		d->end = fmax(d->end, d->h->now(d->h->m) + .04);
	d->waited = false;
	d->misses = 0;
	if (d->want >= 0) {
		left = d->want - time;
		if (left < -.2 && d->tries < 3 && leap(d, d->want - 2 * ++d->tries))    // schon daran vorbei
			return;
		left = fmax(0, left);
	}
	if (fabs(from + left + d->feed.offset - d->end) > .02) {
		// ein neuer Abschnitt mit eigener Zeitrechnung schließt nahtlos an; was noch im Zerleger steckt, gehört zum alten
		feed_flush(&d->feed);
		d->feed.offset = d->end - from - left;
		d->feed.skip = left > 0 ? from + left : -1;
		d->size = 0;
	}
	if (left > 0 && left >= to - from) {
		streams(d);
		return;
	}
	d->want = -1;
	at = from + left + d->feed.offset;
	d->end = at + fmax(to - from - left, 0);
	streams(d);
	dvdnav_get_current_highlight(d->dvd, &button);
	pthread_mutex_lock(&d->lock);
	if (d->navCount == NAVS) {
		memmove(d->navs, d->navs + 1, (NAVS - 1) * sizeof(nav));
		d->navCount--;
	}
	n = &d->navs[d->navCount++];
	n->from = at;
	n->button = button;
	n->height = d->height;
	n->pci = *p;
	d->change++;
	pthread_mutex_unlock(&d->lock);
	d->last = (struct disc_place){
		.at = at, .title = d->title, .titles = d->titles, .chapter = d->chapter, .chapters = d->chapters, .angle = d->angles > 1 ? d->angle : 0,
		.angles = d->angles, .time = time + left, .duration = d->menu ? 0 : d->length, .menu = d->menu,
	};
	d->h->place(d->h->m, d->last);
}

static void restart(dvd *d)
{
	d->end = d->h->jump(d->h->m);
	d->asked = d->waited = false;
	moving(d);
	d->size = 0;
	feed_reset(&d->feed, -1);
	d->feed.offset = d->end;
	d->feed.skip = -1;
	pthread_mutex_lock(&d->lock);
	for (int i = 0; i < d->spuCount; i++)
		free(d->spus[i].px);
	d->spuCount = d->navCount = 0;
	d->change++;
	pthread_mutex_unlock(&d->lock);
}

static int next(void *v, double *hold)
{
	dvd *d = v;
	uint8_t b[DVD_VIDEO_LB_LEN];
	int event = 0, len = 0;
	bool over = *hold > 0;

	if (!ok(dvdnav_get_next_block(d->dvd, b, &event, &len))) {
		// ein Kratzer: etwas dahinter weiter; nur wenn auch das oft hintereinander nicht geht, ist Schluss
		int64_t t = dvdnav_get_current_time(d->dvd) + ++d->misses * 90000LL;

		if (d->menu || d->misses > 20 || !ok(dvdnav_jump_to_sector_by_time(d->dvd, t, SEEK_SET))) {
			d->h->log(d->h->m, "%s", dvdnav_err_to_string(d->dvd));
			return DISC_FAIL;
		}
		return DISC_MORE;
	}
	switch (event) {
	case DVDNAV_BLOCK_OK:
		if (AV_RB32(b) == 0x1ba && (b[17] == 0xe0 || b[17] == 0xbd || (b[17] & 0xe0) == 0xc0) && (b[20] & 0x30)) {
			d->h->log(d->h->m, "encrypted:libdvdcss");
			return DISC_FAIL;
		}
		ps_block(b, len, pes, d);
		return DISC_MORE;
	case DVDNAV_NAV_PACKET:
		d->held = false;
		navigate(d);
		d->asked = false;
		return DISC_MORE;
	case DVDNAV_STILL_FRAME: {
		int length = ((dvdnav_still_event_t *)b)->length;
		double left;

		d->held = true;
		if (d->stillFrom < 0 && !(d->still && over)) {  // erst alles zeigen, was davor kommt
			if (!d->still) {
				feed_flush(&d->feed);
				d->last.time += d->last.menu ? 0 : d->end - d->last.at;
				d->last.at = d->end;
				d->last.still = d->still = true;
				d->h->place(d->h->m, d->last);
			}
			return DISC_DRAIN;
		}
		if (d->stillFrom < 0)
			d->stillFrom = d->h->now(d->h->m);
		d->waited = true;
		left = length - (d->h->now(d->h->m) - d->stillFrom);
		if (length < 0xff && left <= 0) {
			moving(d);
			dvdnav_still_skip(d->dvd);
			return DISC_MORE;
		}
		*hold = length < 0xff ? fmax(.02, left) : -1;
		return DISC_WAIT;
	}
	case DVDNAV_WAIT:
		d->held = true;
		if (!over) {
			feed_flush(&d->feed);
			return DISC_DRAIN;
		}
		d->waited = true;
		dvdnav_wait_skip(d->dvd);
		return DISC_MORE;
	case DVDNAV_SPU_CLUT_CHANGE:
		pthread_mutex_lock(&d->lock);
		memcpy(d->clut, b, sizeof(d->clut));
		d->change++;
		pthread_mutex_unlock(&d->lock);
		return DISC_MORE;
	case DVDNAV_AUDIO_STREAM_CHANGE: case DVDNAV_SPU_STREAM_CHANGE:
		streams(d);
		return DISC_MORE;
	case DVDNAV_VTS_CHANGE:
		picture(d);
		return DISC_MORE;
	case DVDNAV_CELL_CHANGE: {
		dvdnav_cell_change_event_t *c = (dvdnav_cell_change_event_t *)b;
		int title = 0, part = 0, parts = 0;
		bool menu = !dvdnav_is_domain_vts(d->dvd);

		moving(d);
		d->cell = c->cell_length / 90000.0;
		d->leapt -= d->leapt > 0;
		if (menu)
			d->want = -1;
		if (menu || !ok(dvdnav_current_title_info(d->dvd, &title, &part)) || title < 1)
			title = part = 0;
		if (title != d->title || menu || menu != d->menu)
			blank(d);
		if (title && title != d->title)
			dvdnav_get_number_of_parts(d->dvd, title, &parts);
		d->chapters = !title ? 0 : title != d->title ? parts : d->chapters;
		d->title = title;
		d->chapter = part;
		d->menu = menu;
		d->length = c->pgc_length / 90000.0;
		picture(d);
		streams(d);
		return DISC_MORE;
	}
	case DVDNAV_HOP_CHANNEL:
		moving(d);
		if (d->asked)           // der Nutzer wollte es: sofort. Springt die Disc selbst, läuft erst zu Ende, was schon gelesen ist
			restart(d);
		else
			blank(d);
		return DISC_MORE;
	case DVDNAV_HIGHLIGHT:
		pthread_mutex_lock(&d->lock);
		if (d->navCount)
			d->navs[d->navCount - 1].button = ((dvdnav_highlight_event_t *)b)->buttonN;
		d->change++;
		pthread_mutex_unlock(&d->lock);
		return DISC_MORE;
	case DVDNAV_STOP:
		feed_flush(&d->feed);
		return DISC_END;
	}
	return DISC_MORE;
}

static struct disc_title *find(dvd *d, int id);

static int chapters(void *v, int title, double *starts, int max)
{
	dvd *d = v;
	struct disc_title *t = find(d, title);
	int n = t ? t->chapters : 0;

	n = n > max ? max : n;
	for (int i = 0; i < n; i++)
		starts[i] = d->marks[t - d->list][i];
	return n;
}

// ---- bedienen ----

static bool current(dvd *d, nav *out)           // die Knöpfe, die gerade zu sehen sind
{
	double at = d->h->now(d->h->m);
	bool found = false;

	pthread_mutex_lock(&d->lock);
	for (int i = 0; i < d->navCount; i++)
		if (d->navs[i].from <= at + .001 || !found) {
			*out = d->navs[i];
			found = true;
		}
	pthread_mutex_unlock(&d->lock);
	return found && buttons(out, fmax(at, out->from));
}

static void lit(dvd *d)         // der gewählte Knopf gilt für alles, was schon gelesen ist
{
	int button = 0;

	dvdnav_get_current_highlight(d->dvd, &button);
	pthread_mutex_lock(&d->lock);
	for (int i = 0; i < d->navCount; i++)
		d->navs[i].button = button;
	d->change++;
	pthread_mutex_unlock(&d->lock);
}

static bool key(void *v, int k)
{
	dvd *d = v;
	nav n;
	struct disc_place p = d->h->shown(d->h->m);     // danach geht es, nicht nach dem, was schon vorausgelesen ist
	bool have = current(d, &n), good = false;

	d->want = -1;
	switch (k) {
	case DISC_UP: good = have && ok(dvdnav_upper_button_select(d->dvd, &n.pci)); break;
	case DISC_DOWN: good = have && ok(dvdnav_lower_button_select(d->dvd, &n.pci)); break;
	case DISC_LEFT: good = have && ok(dvdnav_left_button_select(d->dvd, &n.pci)); break;
	case DISC_RIGHT: good = have && ok(dvdnav_right_button_select(d->dvd, &n.pci)); break;
	case DISC_ENTER:
		if (have)
			good = ok(dvdnav_button_activate(d->dvd, &n.pci));
		else if (d->still) {
			moving(d);
			good = ok(dvdnav_still_skip(d->dvd));
		}
		d->asked = good;
		break;
	case DISC_MENU: case DISC_POPUP:
		// aus dem Menü führt dieselbe Taste zurück in den Film
		good = p.menu && d->menu && ok(dvdnav_menu_call(d->dvd, DVD_MENU_Escape));
		good = good || ok(dvdnav_menu_call(d->dvd, k == DISC_MENU ? DVD_MENU_Title : DVD_MENU_Root)) || ok(dvdnav_menu_call(d->dvd, k == DISC_MENU ? DVD_MENU_Root : DVD_MENU_Title));
		d->asked = good;
		break;
	case DISC_BACK: good = hop(d, dvdnav_go_up(d->dvd)); break;
	case DISC_NEXT:
		if (!d->menu && d->title == p.title && d->chapter == p.chapter + 1)
			good = hop(d, dvdnav_top_pg_search(d->dvd));
		else if ((d->menu || d->title != p.title || d->chapter != p.chapter) && p.chapter && p.chapter < p.chapters)
			good = part(d, p.title, p.chapter + 1);
		else
			good = hop(d, dvdnav_next_pg_search(d->dvd));
		break;
	case DISC_PREVIOUS: {
		double starts[100];
		int n = chapters(d, p.title, starts, 100);

		// kurz nach dem Anfang eines Kapitels zum vorigen, sonst an seinen Anfang
		if (p.chapter > 1 && p.chapter <= n && p.time - starts[p.chapter - 1] < 3)
			good = part(d, p.title, p.chapter - 1);
		else if (p.chapter && (d->menu || d->title != p.title || d->chapter != p.chapter))
			good = part(d, p.title, p.chapter);
		else
			good = hop(d, dvdnav_top_pg_search(d->dvd));
		break;
	}
	default:
		if (k >= DISC_DIGIT && have) {
			d->asked = good = ok(dvdnav_button_select_and_activate(d->dvd, &n.pci, k - DISC_DIGIT ?: 10));
			break;
		}
		return false;
	}
	lit(d);
	return good;
}

static bool point(void *v, double x, double y, bool click)
{
	dvd *d = v;
	nav n;
	int px, py;

	if (!current(d, &n))
		return false;
	px = (int)(x * 720);
	py = (int)(y * n.height);
	if (!ok(click ? dvdnav_mouse_activate(d->dvd, &n.pci, px, py) : dvdnav_mouse_select(d->dvd, &n.pci, px, py)))
		return false;
	d->asked = click;
	d->want = click ? -1 : d->want;
	lit(d);
	return true;
}

static bool seek(void *v, double t)
{
	dvd *d = v;
	struct disc_place p = d->h->shown(d->h->m);

	// kurz vor dem Ende ist die Disc schon weiter, vielleicht im Menü: erst zurück in den Titel, der zu sehen ist
	if (p.title < 1 || ((d->menu || d->title != p.title) && !part(d, p.title, 0)) || !leap(d, t))
		return false;
	d->want = t;
	d->tries = 0;
	return true;
}

static void play(void *v, int title, int chapter)
{
	dvd *d = v;

	d->want = -1;
	if (title < 0) {
		dvdnav_reset(d->dvd);
		restart(d);
		return;
	}
	if (title == 0)
		title = d->h->shown(d->h->m).title;
	if (title > 0)
		part(d, title, chapter);
}

static void choose(void *v, int flow, int id)
{
	dvd *d = v;
	struct disc_place p = d->h->shown(d->h->m);

	if (flow == DISC_AUDIO)
		dvdnav_set_active_stream(d->dvd, id, DVD_AUDIO_STREAM);
	else {
		if (id >= 0)
			dvdnav_set_active_stream(d->dvd, id, DVD_SUBTITLE_STREAM);
		dvdnav_toggle_spu_stream(d->dvd, id >= 0);
	}
	streams(d);
	if (!p.menu)
		seek(d, p.time);        // was schon gelesen ist, hat noch die alte Spur
}

static void angle(void *v, int n)
{
	dvd *d = v;
	struct disc_place p = d->h->shown(d->h->m);

	if (ok(dvdnav_angle_change(d->dvd, n)) && !p.menu)
		seek(d, p.time);
}

static void language(uint16_t code, char out[4])
{
	char two[3] = { code >> 8, code & 255, 0 };

	snprintf(out, 4, "%s", code && code != 0xffff ? disc_lang2(two) : "");
}

static int tracks(void *v, int flow, struct disc_track *out, int max)
{
	dvd *d = v;
	int n = 0;

	for (int i = 0; !d->menu && i < (flow == DISC_AUDIO ? 8 : 32) && n < max; i++) {
		struct disc_track *t = &out[n];
		int logical = flow == DISC_AUDIO ? dvdnav_get_audio_logical_stream(d->dvd, i) : dvdnav_get_spu_logical_stream(d->dvd, i);

		if (logical < 0)
			continue;
		memset(t, 0, sizeof(*t));
		t->id = i;
		if (flow == DISC_AUDIO) {
			static const char *const formats[8] = { "Dolby Digital", "", "MPEG", "MPEG", "PCM", "", "DTS", "SDDS" };
			audio_attr_t a;

			if (!ok(dvdnav_get_audio_attr(d->dvd, logical, &a)))
				continue;
			language(dvdnav_audio_stream_to_lang(d->dvd, logical), t->lang);
			snprintf(t->name, sizeof(t->name), "%s %s%s", formats[a.audio_format], a.channels == 5 ? "5.1" : a.channels == 1 ? "2.0" : a.channels == 0 ? "1.0" : a.channels == 6 ? "6.1" : "",
			         a.code_extension == 3 || a.code_extension == 4 ? " · Commentary" : a.code_extension == 2 ? " · Audio Description" : "");
			t->on = i == d->audio;
		} else {
			subp_attr_t a;

			if (!ok(dvdnav_get_spu_attr(d->dvd, logical, &a)))
				continue;
			language(dvdnav_spu_stream_to_lang(d->dvd, logical), t->lang);
			snprintf(t->name, sizeof(t->name), "%s", a.code_extension >= 5 && a.code_extension <= 7 ? "Closed Captions" : a.code_extension == 9 ? "Forced" : a.code_extension >= 13 ? "Commentary" : "");
			t->on = i == d->sub && !d->forcedOnly;
		}
		n++;
	}
	return n;
}

// Alle Titel anzusehen dauert auf einem Laufwerk Sekunden: einer nach dem anderen, wenn gerade nichts zu lesen ist, der jetzige zuerst
static struct disc_title *find(dvd *d, int id)
{
	for (int i = 0; i < d->listed; i++)
		if (d->list[i].id == id)
			return &d->list[i];
	return NULL;
}

static bool look(void *v)
{
	dvd *d = v;
	uint64_t *times = NULL, all = 0;
	int t = d->title, n;

	if (t < 1 || find(d, t))
		for (t = 1; t <= d->titles && find(d, t);)
			t++;
	if (t > d->titles || d->listed == 100)
		return false;
	n = (int)dvdnav_describe_title_chapters(d->dvd, t, &times, &all);
	d->marks[d->listed] = calloc(n + 1, sizeof(double));
	for (int i = 1; i < n; i++)
		d->marks[d->listed][i] = times[i - 1] / 90000.0;
	d->list[d->listed++] = (struct disc_title){ .id = t, .chapters = n, .duration = all / 90000.0 };
	free(times);
	return true;
}

static int titles(void *v, struct disc_title *out, int max)
{
	dvd *d = v;
	int n = 0, best = 0;

	for (int t = 1; t <= d->titles && n < max; t++)
		if (find(d, t))
			out[n++] = *find(d, t);
	for (int i = 1; i < n; i++)
		if (out[i].duration > out[best].duration)
			best = i;
	if (n)
		out[best].main = true;
	return n;
}

static const char *title(void *v) { return ((dvd *)v)->name; }

static void finish(void *v)
{
	dvd *d = v;

	if (d->dvd)
		dvdnav_close(d->dvd);
	feed_free(&d->feed);
	for (int i = 0; i < d->spuCount; i++)
		free(d->spus[i].px);
	for (int i = 0; i < d->listed; i++)
		free(d->marks[i]);
	free(d->raw);
	free(d->sheet);
	pthread_mutex_destroy(&d->lock);
	free(d);
}

static void note(void *v, dvdnav_logger_level_t level, const char *fmt, va_list a)
{
	if (level > DVDNAV_LOGGER_LEVEL_WARN || !getenv("CLDISC_LOG"))
		return;
	vfprintf(stderr, fmt, a);
	fputc('\n', stderr);
}

static void *begin(const char *path, const struct disc_host *h, char *error, int size)
{
	dvd *d = calloc(1, sizeof(*d));
	static const dvdnav_logger_cb quiet = { note };
	char lang[3], country[3];
	const char *name = NULL;

	d->h = h;
	pthread_mutex_init(&d->lock, NULL);
	feed_init(&d->feed, h);
	d->audio = d->sub = -1;
	d->height = 576;
	d->stillFrom = d->want = -1;
	if (!ok(dvdnav_open2(&d->dvd, NULL, &quiet, path)) || !d->dvd) {
		snprintf(error, size, "%s", d->dvd ? dvdnav_err_to_string(d->dvd) : "libdvdnav");
		finish(d);
		return NULL;
	}
	dvdnav_set_readahead_flag(d->dvd, 1);
	dvdnav_set_PGC_positioning_flag(d->dvd, 1);
	disc_user_lang(lang, country);
	dvdnav_menu_language_select(d->dvd, lang);
	dvdnav_audio_language_select(d->dvd, lang);
	dvdnav_spu_language_select(d->dvd, lang);
	// Region wie bei einem Gerät, das in diesem Land gekauft wurde
	int region = 2;
	static const char *const zones[6] = { "US CA", "", "KR TW HK ID MY PH SG TH VN", "AU NZ MX AR BR CL CO PE VE", "RU UA BY KZ IN PK NG KE", "CN" };

	for (int i = 0; i < 6; i++)
		if (strstr(zones[i], country))
			region = i + 1;
	dvdnav_set_region_mask(d->dvd, 1 << (region - 1));
	dvdnav_get_number_of_titles(d->dvd, &d->titles);
	if (ok(dvdnav_get_title_string(d->dvd, &name)) && name)
		disc_pretty(name, d->name, sizeof(d->name));
	feed_codec(&d->feed, DISC_VIDEO, AV_CODEC_ID_MPEG2VIDEO);
	restart(d);
	return d;
}

const struct disc_class disc_dvd = { DISC_DVD, begin, finish, next, look, key, point, seek, play, choose, angle, tracks, titles, chapters, overlay, title };
