// cd.c - ClokeOS: Audio-CD, siehe disc.h. Aus dem Laufwerk (Inhaltsverzeichnis, CD-Text und rohe Sektoren über die ioctls von IOCDMedia) oder
// aus einem Abbild (cue mit bin oder wav). Jeder Titel der CD ist ein Titel, die Sektoren laufen ohne Lücke durch.
#include "disc.h"
#include <IOKit/storage/IOCDMediaBSDClient.h>
#include <fcntl.h>
#include <libavutil/intreadwrite.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>

#define SECTOR 2352
#define ONCE 25                 // so viele Sektoren auf einmal, eine Drittelsekunde

typedef struct { int number, start, end; char title[128], artist[128]; } song;
typedef struct { int fd, start, count; off_t at; bool swap; } part;    // Abbild: welche Sektoren in welcher Datei stehen

typedef struct {
	const struct disc_host *h;
	disc_feed feed;
	int fd;                 // das Laufwerk
	part parts[99];
	int partCount;
	song songs[99];
	int count, now, at;     // now: Nummer in songs, at: nächster Sektor
	int bad;
	char name[256];
} cd;

// ---- Laufwerk ----

static CDTOC *toc(int fd)
{
	uint8_t head[4] = { 0 };
	dk_cd_read_toc_t r = { .format = kCDTOCFormatTOC, .formatAsTime = 1, .address.session = 1, .bufferLength = sizeof(head), .buffer = head };
	CDTOC *t;
	int size;

	if (ioctl(fd, DKIOCCDREADTOC, &r) < 0 || (size = AV_RB16(head) + 2) < 4 + 11)
		return NULL;
	t = calloc(1, size);
	r.buffer = t;
	r.bufferLength = (uint16_t)size;
	if (ioctl(fd, DKIOCCDREADTOC, &r) < 0) {
		free(t);
		return NULL;
	}
	return t;
}

static int sector(CDMSF m) { return m.minute * 60 * 75 + m.second * 75 + m.frame - 150; }

static int list(CDTOC *t, song *s)
{
	int n = 0, count = (int)CDTOCGetDescriptorCount(t), out[100] = { 0 };

	for (int i = 0; i < count; i++)         // 0xa2: hier endet die Sitzung
		if (t->descriptors[i].point == 0xa2 && t->descriptors[i].adr == 1 && t->descriptors[i].session < 100)
			out[t->descriptors[i].session] = sector(t->descriptors[i].p);
	for (int i = 0; i < count && n < 99; i++) {
		const CDTOCDescriptor *d = &t->descriptors[i];
		int end = d->session < 100 ? out[d->session] : 0;

		if (d->point < 1 || d->point > 99 || d->adr != 1 || (d->control & 4))   // 4: Daten
			continue;
		for (int j = 0; j < count; j++)
			if (t->descriptors[j].point == d->point + 1 && t->descriptors[j].adr == 1 && t->descriptors[j].session == d->session)
				end = sector(t->descriptors[j].p);
		s[n++] = (song){ .number = d->point, .start = sector(d->p), .end = end };
	}
	return n;
}

static song *numbered(cd *d, int number)
{
	for (int i = 0; i < d->count; i++)
		if (d->songs[i].number == number)
			return &d->songs[i];
	return NULL;
}

static void latin(char *out, int size, const uint8_t *in, int len)      // CD-Text ist meistens ISO 8859-1
{
	int n = 0;

	for (int i = 0; i < len && n < size - 2; i++)
		if (in[i] < 0x80)
			out[n++] = (char)in[i];
		else {
			out[n++] = (char)(0xc0 | in[i] >> 6);
			out[n++] = (char)(0x80 | (in[i] & 0x3f));
		}
	out[n] = 0;
}

// CD-Text: Pakete zu 18 Bytes, 0x80 Titel, 0x81 Interpret; die Texte laufen über die Pakete hinweg, einer je Titel, mit 0 getrennt
static void words(cd *d, const uint8_t *p, int size, int type)
{
	uint8_t text[128];
	int track = -1, len = 0;
	char out[128], last[128] = "";

	for (; size >= 18; p += 18, size -= 18) {
		if (p[0] != type || (p[3] & 0xf0))      // nur die erste Sprache und nur ein Byte je Zeichen
			continue;
		if (track < 0)
			track = p[1] & 127;
		for (int i = 4; i < 16; i++) {
			if (p[i]) {
				if (len < (int)sizeof(text))
					text[len++] = p[i];
				continue;
			}
			if (!len && track > 99)
				return;
			latin(out, sizeof(out), text, len);
			if (len == 1 && text[0] == '\t')        // wie beim vorigen
				strcpy(out, last);
			strcpy(last, out);
			len = 0;
			song *s = track ? numbered(d, track) : NULL;

			if (s)
				snprintf(type == 0x80 ? s->title : s->artist, sizeof(s->title), "%s", out);
			else if (!track && out[0] && type == 0x80)
				snprintf(d->name, sizeof(d->name), "%s", out);
			else if (!track && out[0] && type == 0x81 && d->name[0])
				snprintf(d->name + strlen(d->name), sizeof(d->name) - strlen(d->name), " – %s", out);
			track++;
		}
	}
}

static bool drive(cd *d, const char *path)
{
	CDTOC *t;
	uint8_t *text = calloc(1, 65535);
	dk_cd_read_toc_t r = { .format = kCDTOCFormatTEXT, .bufferLength = 65534, .buffer = text };

	if ((d->fd = open(path, O_RDONLY | O_NONBLOCK)) >= 0 && (t = toc(d->fd))) {
		d->count = list(t, d->songs);
		free(t);
		if (d->count && ioctl(d->fd, DKIOCCDREADTOC, &r) >= 0) {
			int size = FFMIN(AV_RB16(text) + 2, 65534) - 4;

			words(d, text + 4, size, 0x80);
			words(d, text + 4, size, 0x81);
		}
	}
	free(text);
	return d->count > 0;
}

int disc_cd_has(const char *path, char *name, int size)         // gibt es Tontitel darauf?
{
	cd *d = calloc(1, sizeof(*d));
	int n = drive(d, path) ? d->count : 0;

	snprintf(name, size, "%s", d->name);
	if (d->fd >= 0)
		close(d->fd);
	free(d);
	return n;
}

// ---- Abbild ----

static void quoted(const char *p, char *out, int size)
{
	int n;

	p += strspn(p, " \t");
	n = *p == '"' ? (int)strcspn(++p, "\"\r\n") : (int)strcspn(p, "\r\n");
	snprintf(out, size, "%.*s", n, p);
}

static bool cue(cd *d, const char *path)
{
	FILE *f = fopen(path, "r");
	char line[1024], word[1024], file[PATH_MAX], artist[128] = "";
	const char *slash = strrchr(path, '/');
	int total = 0, base = 0, number = 0, mm, ss, ff, index;
	bool audio = false;

	while (f && fgets(line, sizeof(line), f)) {
		char *p = line + strspn(line, " \t\xef\xbb\xbf");
		song *s = d->count && d->songs[d->count - 1].number == number ? &d->songs[d->count - 1] : NULL;

		if (!strncasecmp(p, "FILE ", 5) && d->partCount < 99) {
			part *x = &d->parts[d->partCount];
			struct stat st;
			uint8_t h[4096];
			const char *kind = strrchr(p, '"') ? strrchr(p, '"') + 1 : strrchr(p, ' ') ?: "";

			quoted(p + 5, word, sizeof(word));
			if (word[0] == '/' || !slash)
				snprintf(file, sizeof(file), "%s", word);
			else
				snprintf(file, sizeof(file), "%.*s/%s", (int)(slash - path), path, word);
			if ((x->fd = open(file, O_RDONLY)) < 0 || fstat(x->fd, &st) < 0) {
				d->h->log(d->h->m, "missing: %s", word);
				break;
			}
			x->swap = strcasestr(kind, "MOTOROLA") != NULL;
			if (strcasestr(kind, "WAVE") && pread(x->fd, h, sizeof(h), 0) == sizeof(h) && !memcmp(h, "RIFF", 4))
				for (int i = 12; i + 8 < (int)sizeof(h); i += 8 + (int)(AV_RL32(h + i + 4) + 1 & ~1u))
					if (!memcmp(h + i, "data", 4)) {
						x->at = i + 8;
						st.st_size = FFMIN(st.st_size, x->at + AV_RL32(h + i + 4));
						break;
					}
			x->start = base = total;
			x->count = (int)((st.st_size - x->at + SECTOR - 1) / SECTOR);
			total += x->count;
			d->partCount++;
		} else if (!strncasecmp(p, "TRACK ", 6)) {
			number = atoi(p + 6);
			audio = strcasestr(p, "AUDIO") != NULL;
		} else if (sscanf(p, "INDEX %d %d:%d:%d", &index, &mm, &ss, &ff) == 4 || sscanf(p, "index %d %d:%d:%d", &index, &mm, &ss, &ff) == 4) {
			int at = base + (mm * 60 + ss) * 75 + ff;

			if (index != 1)
				continue;
			if (d->count && !d->songs[d->count - 1].end)
				d->songs[d->count - 1].end = at;
			if (audio && d->count < 99) {
				song *n = &d->songs[d->count++];

				n->number = number;
				n->start = at;
				n->end = 0;
			}
		} else if (!strncasecmp(p, "TITLE ", 6) || !strncasecmp(p, "PERFORMER ", 10)) {
			bool title = p[0] == 'T' || p[0] == 't';

			quoted(p + (title ? 6 : 10), word, sizeof(word));
			if (!number)
				snprintf(title ? d->name : artist, title ? sizeof(d->name) : sizeof(artist), "%s", word);
			else if (d->count < 99 && !s) {         // steht vor INDEX: gehört zu dem Titel, der gleich kommt
				song *n = &d->songs[d->count];

				snprintf(title ? n->title : n->artist, sizeof(n->title), "%s", word);
			} else if (s)
				snprintf(title ? s->title : s->artist, sizeof(s->title), "%s", word);
		}
	}
	if (f)
		fclose(f);
	if (d->count && !d->songs[d->count - 1].end)
		d->songs[d->count - 1].end = total;
	for (int i = 0; i < d->count;)          // das Abbild ist kürzer, als es behauptet
		if ((d->songs[i].end = FFMIN(d->songs[i].end, total)) <= d->songs[i].start)
			memmove(d->songs + i, d->songs + i + 1, (--d->count - i) * sizeof(song));
		else
			i++;
	if (artist[0] && d->name[0])
		snprintf(d->name + strlen(d->name), sizeof(d->name) - strlen(d->name), " – %s", artist);
	return d->count > 0 && d->partCount > 0;
}

// ---- lesen ----

static bool get(cd *d, int at, int n, uint8_t *b)
{
	if (d->fd >= 0) {
		dk_cd_read_t r = { .offset = (uint64_t)at * SECTOR, .sectorArea = kCDSectorAreaUser, .sectorType = kCDSectorTypeCDDA, .bufferLength = n * SECTOR, .buffer = b };

		return ioctl(d->fd, DKIOCCDREAD, &r) >= 0 && r.bufferLength == (uint32_t)n * SECTOR;
	}
	for (int i = 0; i < n; i++, at++, b += SECTOR) {
		const part *p = NULL;
		ssize_t got;

		for (int j = 0; j < d->partCount; j++)
			if (at >= d->parts[j].start && at < d->parts[j].start + d->parts[j].count)
				p = &d->parts[j];
		if (!p || (got = pread(p->fd, b, SECTOR, p->at + (off_t)(at - p->start) * SECTOR)) <= 0)
			return false;
		memset(b + got, 0, SECTOR - got);
		for (int k = 0; p->swap && k < SECTOR; k += 2)
			AV_WL16(b + k, AV_RB16(b + k));
	}
	return true;
}

static void place(cd *d)
{
	const song *s = &d->songs[d->now];

	d->h->place(d->h->m, (struct disc_place){ .at = d->at / 75.0 + d->feed.offset, .title = s->number, .titles = d->count, .time = (d->at - s->start) / 75.0, .duration = (s->end - s->start) / 75.0 });
}

static void go(cd *d, int now, int at)
{
	double t = d->h->jump(d->h->m);

	d->now = now;
	d->at = at;
	d->bad = 0;
	d->feed.offset = t - at / 75.0;
	feed_reset(&d->feed, -1);
	place(d);
}

static int next(void *v, double *hold)
{
	cd *d = v;
	uint8_t b[ONCE * SECTOR];
	int n;

	if (d->at >= d->songs[d->now].end) {
		if (d->now + 1 >= d->count)
			return DISC_END;
		d->now++;
		if (d->songs[d->now].start != d->at) {          // dazwischen liegt etwas anderes: ohne Pause weiter
			d->feed.offset += (d->at - d->songs[d->now].start) / 75.0;
			d->at = d->songs[d->now].start;
		}
		place(d);
	}
	n = FFMIN(ONCE, d->songs[d->now].end - d->at);
	if (!get(d, d->at, n, b))
		for (int i = 0; i < n; i++)     // ein Kratzer: einzeln versuchen, was nicht geht, bleibt still
			if (get(d, d->at + i, 1, b + i * SECTOR))
				d->bad = 0;
			else {
				memset(b + i * SECTOR, 0, SECTOR);
				d->bad++;
			}
	else
		d->bad = 0;
	if (d->bad > 75 * 4) {
		d->h->log(d->h->m, "unreadable");
		return DISC_FAIL;
	}
	feed_data(&d->feed, DISC_AUDIO, b, n * SECTOR, (int64_t)d->at * 1200, AV_NOPTS_VALUE);
	d->at += n;
	return DISC_MORE;
}

// ---- bedienen ----

static int shown(cd *d)
{
	int number = d->h->shown(d->h->m).title;

	for (int i = 0; i < d->count; i++)
		if (d->songs[i].number == number)
			return i;
	return d->now;
}

static bool key(void *v, int k)
{
	cd *d = v;
	int i = shown(d);

	if (k == DISC_NEXT && i + 1 < d->count)
		i++;
	else if (k == DISC_PREVIOUS)
		i -= i > 0 && d->h->shown(d->h->m).time < 3;
	else
		return false;
	go(d, i, d->songs[i].start);
	return true;
}

static bool point(void *v, double x, double y, bool click) { return false; }

static bool seek(void *v, double t)
{
	cd *d = v;
	int i = shown(d);

	go(d, i, d->songs[i].start + av_clip((int)lrint(t * 75), 0, FFMAX(0, d->songs[i].end - d->songs[i].start - 1)));
	return true;
}

static void play(void *v, int title, int chapter)
{
	cd *d = v;
	int i = title < 0 ? 0 : shown(d);

	for (int j = 0; j < d->count; j++)
		if (d->songs[j].number == title)
			i = j;
	go(d, i, d->songs[i].start);
}

static void choose(void *v, int flow, int id) {}
static void angle(void *v, int n) {}
static int tracks(void *v, int flow, struct disc_track *out, int max) { return 0; }
static int chapters(void *v, int title, double *starts, int max) { return 0; }
static const char *name(void *v) { return ((cd *)v)->name; }

static int titles(void *v, struct disc_title *out, int max)
{
	cd *d = v;

	for (int i = 0; i < d->count && i < max; i++) {
		out[i] = (struct disc_title){ .id = d->songs[i].number, .duration = (d->songs[i].end - d->songs[i].start) / 75.0 };
		snprintf(out[i].name, sizeof(out[i].name), "%s", d->songs[i].title);
		snprintf(out[i].artist, sizeof(out[i].artist), "%s", d->songs[i].artist);
	}
	return FFMIN(d->count, max);
}

static void finish(void *v)
{
	cd *d = v;

	if (d->fd >= 0)
		close(d->fd);
	for (int i = 0; i < d->partCount; i++)
		close(d->parts[i].fd);
	feed_free(&d->feed);
	free(d);
}

static void *begin(const char *path, const struct disc_host *h, char *error, int size)
{
	cd *d = calloc(1, sizeof(*d));
	const char *dot = strrchr(path, '.');
	uint16_t speed = kCDSpeedMin * 8;

	d->h = h;
	d->fd = -1;
	feed_init(&d->feed, h);
	if (!(dot && !strcasecmp(dot, ".cue") ? cue(d, path) : drive(d, path))) {
		snprintf(error, size, "no disc");
		finish(d);
		return NULL;
	}
	if (d->fd >= 0)
		ioctl(d->fd, DKIOCCDSETSPEED, &speed);          // schnell genug und leiser
	feed_codec(&d->feed, DISC_AUDIO, AV_CODEC_ID_PCM_S16LE);
	d->feed.flow[DISC_AUDIO].rate = 44100;
	d->feed.flow[DISC_AUDIO].channels = 2;
	go(d, 0, d->songs[0].start);
	return d;
}

const struct disc_class disc_cd = { DISC_CD, begin, finish, next, NULL, key, point, seek, play, choose, angle, tracks, titles, chapters, NULL, name };
