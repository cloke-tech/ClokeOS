// clmedia.c - ClokeOS: siehe clmedia.h
//
// Vier Fäden: einer liest die Datei, einer decodiert das Bild und bringt es gleich auf die Größe, in der es gezeichnet wird, einer
// decodiert den Ton in einen Ring, und das Tonsystem holt ihn dort ab. Die Uhr ist der Ton, der gerade zu hören ist (mit der Verzögerung
// des Ausgangs, bei Bluetooth über 100 ms), ohne Ton die Uhr des Rechners. Jeder Sprung erhöht "serial"; was älter ist, wird verworfen.
//
// Die Grafikkarte decodiert nur, was "cmedia hardware" auf diesem Rechner geprüft hat (hardware.c); sonst rechnet die CPU.
//
// Discs (disc/disc.h): Der Lesefaden führt statt av_read_frame den Navigator der Disc, der Rest ist derselbe. Weil dort mitten im
// Strom das Format wechselt, der Ton aussetzt oder ein Standbild wartet, stehen in den Schlangen neben Daten auch Marken dafür.
#include "clmedia.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <dlfcn.h>
#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/intreadwrite.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
#include <math.h>
#include <pthread.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <time.h>
#include "disc/disc.h"
#include "hardware.h"
#include "tone.h"

#define RATE 48000
#define RING RATE           // eine Sekunde
#define SHOWN 4             // fertige Bilder auf Vorrat
#define FULL (32 << 20)     // so viele Bytes werden höchstens vorausgelesen
#define AHEAD 2.5           // Disc: so viele Sekunden
#define MENU_AHEAD 1.
#define PLACES 64

// was in einer Schlange steht: Daten; hier ist (erst einmal) Schluss; ab hier ein anderes Format; bis "at" gibt es keinen Ton
enum { DATA, LAST, CHANGE, QUIET };
typedef struct node { int what, serial; AVPacket *p; AVCodecParameters *par; double at; struct node *next; } node;
typedef struct { node *head, *tail; int count; int64_t bytes; } queue;
typedef struct { uint8_t *data; int w, h, stride, wide, high; double at; int serial; bool glow; } picture;     // wide, high: so ist es gemeint
typedef struct { double from, to; char *text; } caption;
typedef struct { int a, b, c, d; } turn;    // wie das Bild gedreht wird: Quelle x = a X + b Y, y = c X + d Y
enum { SEEK, KEY, POINT, PLAY, SELECT, ANGLE };
typedef struct { int what, a, b; double x, y; } order;          // was der Nutzer von der Disc will
typedef struct { uint8_t *data; size_t room; int x, y, w, h, pw, ph; uint64_t id; } sheet;      // was darüber liegt, auf die Größe des Bildes gebracht

struct cl_media {
	AVFormatContext *f;
	int vi, ai, si;
	AVCodecContext *v, *a, *s;
	struct cl_info info;
	pthread_mutex_t lock;
	pthread_cond_t wake;
	pthread_t readT, videoT, audioT;
	bool threads, stop, eof, vdone, adone, playing, ended, seeking, first;
	bool sound;             // der Ton gibt die Zeit vor
	int serial;
	double seekTo, exact;   // exact: Bilder und Ton davor werden nicht gezeigt
	queue vq, aq;
	float *ring;
	uint64_t written, taken;
	double writtenAt;       // Zeit im Film am Ende des Rings
	double clockAt, clockPts, clockLen, latency;
	AudioUnit unit;
	bool running;
	float volume;
	picture shown[SHOWN], now;
	int head, count, wantW, wantH;
	float room;             // cl_room
	turn turn;
	int way;                // 0 = die CPU decodiert, sonst cl_way
	caption *captions;
	int captionCount;
	bool external;          // Untertitel aus einer eigenen Datei, sie bleiben beim Springen
	char captionNow[1024];

	// nur bei einer Disc
	bool disc, ready;       // ready: der Navigator steht, geschützt durch gate, solange ein anderer Faden ihn benutzt
	const struct disc_class *k;
	void *d;
	struct disc_host host;
	pthread_mutex_t gate;
	char *path, error[160];
	order orders[32];
	int orderCount;
	struct disc_place places[PLACES];       // die nächsten Sekunden, der erste gilt bis zum zweiten
	int placeCount;
	bool moved;             // gerade gesprungen: der nächste Ort löst alle ab
	bool stale;             // Spuren, Titel und Kapitel neu holen
	int posted, vmark, amark;               // Marken LAST: hineingelegt, vom Bild und vom Ton erreicht
	double readTo, heardTo; // so weit ist gelesen, so weit gibt es Ton
	AVRational sar;
	AVCodecParameters *vpar;
	struct disc_track tracks[2][40];
	struct disc_title titles[100];
	double starts[200];
	int trackCount[2], titleCount, startCount;
	bool hot;
	picture mix;            // das Bild von jetzt mit dem, was darüber liegt
	sheet sheet;
	double bare;            // seit wann nur ein Menü da ist und noch kein Bild
	float *blip;            // ein Knopfton, der gerade über allem anderen läuft
	int blipAt, blipLen;
};

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

static node *add(cl_media *m, queue *q, int what, AVPacket *p)
{
	node *n = calloc(1, sizeof(*n));

	n->what = what;
	n->p = p;
	n->serial = m->serial;
	if (q->tail)
		q->tail->next = n;
	else
		q->head = n;
	q->tail = n;
	q->count++;
	q->bytes += p ? p->size : 0;
	pthread_cond_broadcast(&m->wake);
	return n;
}

static node *get(queue *q)
{
	node *n = q->head;

	if (!n)
		return NULL;
	if (!(q->head = n->next))
		q->tail = NULL;
	q->count--;
	q->bytes -= n->p ? n->p->size : 0;
	return n;
}

static void done(node *n)
{
	av_packet_free(&n->p);
	avcodec_parameters_free(&n->par);
	free(n);
}

static void clear(queue *q)
{
	for (node *n; (n = get(q));)
		done(n);
}

// mit gehaltenem lock
static double timeNow(cl_media *m)
{
	double t = now();

	if (m->seeking && !m->disc)
		return m->seekTo;
	if (m->sound && !m->adone) {
		if (!m->clockAt)
			return m->clockPts;
		// höchstens bis zum Ende dessen, was das Tonsystem schon hat: stockt es, steht auch das Bild
		return m->clockPts + (m->playing ? fmin(t - m->clockAt, m->clockLen) : 0) - m->latency;
	}
	return m->clockPts + (m->playing && m->clockAt ? t - m->clockAt : 0);
}

static void setClock(cl_media *m, double pts)
{
	m->clockPts = pts;
	m->clockAt = m->sound && !m->adone ? 0 : now();
	m->clockLen = 0;
}

// ---- lesen ----

static void addCaption(cl_media *m, double from, double to, const char *text)
{
	char *t = strdup(text), *w = t;

	// ASS: {\...} sind Anweisungen, \N und \n Zeilen
	for (const char *r = text; *r; r++) {
		if (*r == '{' && r[1] == '\\') {
			while (*r && *r != '}')
				r++;
			if (!*r)
				break;
		} else if (*r == '\\' && (r[1] == 'N' || r[1] == 'n')) {
			*w++ = '\n';
			r++;
		} else if (*r != '\r') {
			*w++ = *r;
		}
	}
	while (w > t && (w[-1] == '\n' || w[-1] == ' '))
		w--;
	*w = 0;
	pthread_mutex_lock(&m->lock);
	m->captions = realloc(m->captions, (m->captionCount + 1) * sizeof(caption));
	m->captions[m->captionCount++] = (caption){ from, to, t };
	pthread_mutex_unlock(&m->lock);
}

static void dropCaptions(cl_media *m)
{
	for (int i = 0; i < m->captionCount; i++)
		free(m->captions[i].text);
	m->captionCount = 0;
}

static void decodeCaption(cl_media *m, AVCodecContext *c, AVStream *st, AVPacket *p)
{
	AVSubtitle s;
	int ok = 0;

	if (avcodec_decode_subtitle2(c, &s, &ok, p) < 0 || !ok)
		return;
	for (unsigned i = 0; i < s.num_rects; i++) {
		const char *text = s.rects[i]->text, *a = s.rects[i]->ass;
		double from = p->pts * av_q2d(st->time_base), len = p->duration > 0 ? p->duration * av_q2d(st->time_base) : s.end_display_time / 1000.0;

		// Text hinter dem achten Komma: ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text
		for (int n = 0; a && n < 8; n++)
			a = (a = strchr(a, ',')) ? a + 1 : NULL;
		if (a || text)
			addCaption(m, from, from + (len > 0 ? len : 4), a ? a : text);
	}
	avsubtitle_free(&s);
}

static void *readFile(void *arg)
{
	cl_media *m = arg;

	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		if (m->seeking) {
			double to = m->seekTo;
			int64_t ts = (to + (m->f->start_time == AV_NOPTS_VALUE ? 0 : m->f->start_time / (double)AV_TIME_BASE)) * AV_TIME_BASE;

			pthread_mutex_unlock(&m->lock);
			if (avformat_seek_file(m->f, -1, INT64_MIN, ts, ts, 0) < 0)
				av_seek_frame(m->f, -1, ts, AVSEEK_FLAG_BACKWARD);
			pthread_mutex_lock(&m->lock);
			clear(&m->vq);
			clear(&m->aq);
			if (!m->external)
				dropCaptions(m);
			m->serial++;
			m->eof = m->vdone = m->adone = m->ended = false;
			m->exact = to;
			m->taken = m->written;
			m->writtenAt = to;
			m->count = 0;
			m->first = true;
			if (m->seekTo == to)     // sonst kam inzwischen der nächste Sprung
				m->seeking = false;
			setClock(m, to);
			pthread_cond_broadcast(&m->wake);
			continue;
		}
		// genug voraus: beide Schlangen gefüllt, oder zusammen zu viele Bytes
		if (m->eof || m->vq.bytes + m->aq.bytes > FULL || ((!m->v || m->vq.count > 60) && (!m->a || m->aq.count > 100))) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		pthread_mutex_unlock(&m->lock);
		AVPacket *p = av_packet_alloc();
		int r = av_read_frame(m->f, p);

		if (r >= 0 && p->stream_index == m->si && m->s)
			decodeCaption(m, m->s, m->f->streams[m->si], p);
		pthread_mutex_lock(&m->lock);
		if (r < 0) {
			av_packet_free(&p);
			m->eof = true;
			if (m->v)
				add(m, &m->vq, LAST, NULL);
			if (m->a)
				add(m, &m->aq, LAST, NULL);
		} else if (m->seeking || (p->stream_index != m->vi && p->stream_index != m->ai)) {
			av_packet_free(&p);
		} else {
			add(m, p->stream_index == m->vi ? &m->vq : &m->aq, DATA, p);
		}
	}
	pthread_mutex_unlock(&m->lock);
	return NULL;
}

// ---- Bild ----

// Größe und Farben eines Bildes. HDR (PQ, HLG) rechnet tone.c auf das um, was der Bildschirm zeigen kann, die großen Farbräume macht
// swscale klein. Beides kostet je Bildpunkt viel, deshalb wird vorher verkleinert.
typedef struct { struct SwsContext *size, *tone; AVFrame *soft, *small, *out; uint8_t *flat; size_t room; float top, mean, bright; struct tone *hdr; } mill;

static void millFree(mill *k)
{
	sws_free_context(&k->size);
	sws_free_context(&k->tone);
	av_frame_free(&k->soft);
	av_frame_free(&k->small);
	av_frame_free(&k->out);
	free(k->flat);
	free(k->hdr);
	k->hdr = NULL;
	k->flat = NULL;
	k->room = 0;
}

static bool scale(struct SwsContext **s, AVFrame *to, const AVFrame *from, int intent)
{
	if (!*s && !(*s = sws_alloc_context()))
		return false;
	(*s)->threads = 0;
	(*s)->flags = to->width * 2 < from->width ? SWS_AREA : SWS_BILINEAR;
	(*s)->intent = intent;
	return sws_scale_frame(*s, to, from) >= 0;
}

static bool rich(const AVFrame *f)
{
	return f->color_trc == AVCOL_TRC_SMPTE2084 || f->color_trc == AVCOL_TRC_ARIB_STD_B67 || f->color_primaries == AVCOL_PRI_BT2020
	    || f->color_primaries == AVCOL_PRI_SMPTE431 || f->color_primaries == AVCOL_PRI_SMPTE432;
}

// Fotos nennen ihren Farbraum oft nur im ICC-Profil. Display P3 (alle neueren iPhones) erkennt man an dessen Rot; alles andere bleibt, wie es ist.
static void name(AVFrame *f)
{
	const AVFrameSideData *d = f->color_primaries == AVCOL_PRI_UNSPECIFIED ? av_frame_get_side_data(f, AV_FRAME_DATA_ICC_PROFILE) : NULL;
	uint32_t count = d && d->size > 132 ? AV_RB32(d->data + 128) : 0;

	for (uint32_t i = 0; i < count && i < 100 && 132 + (i + 1) * 12 <= d->size; i++) {
		const uint8_t *tag = d->data + 132 + i * 12;
		uint32_t at = AV_RB32(tag + 4);

		if (AV_RB32(tag) != MKBETAG('r', 'X', 'Y', 'Z') || at > d->size - 20)
			continue;
		if (abs((int32_t)AV_RB32(d->data + at + 8) - (int)(0.5151 * 65536)) < 500) {
			f->color_primaries = AVCOL_PRI_SMPTE432;
			if (f->color_trc == AVCOL_TRC_UNSPECIFIED)
				f->color_trc = AVCOL_TRC_IEC61966_2_1;
		}
	}
}

// Wie hell dieses Bild wirklich ist (PQ): so bleiben dunkle Szenen hell genug, und nur wo Lichter sind, wird zusammengeschoben. Geglättet,
// damit nichts pumpt; ein Szenenwechsel gilt sofort.
static float measure(mill *k, const AVFrame *f, float limit)
{
	unsigned bins[1024] = { 0 }, count = 0, seen = 0;
	int top = 1023;
	double sum = 0;

	for (int y = 0; y < f->height; y += 4) {
		const uint16_t *p = (const uint16_t *)(f->data[0] + (ptrdiff_t)y * f->linesize[0]);

		for (int x = 0; x < f->width; x += 4, p += 16) {
			int v = FFMAX3(p[0], p[1], p[2]) >> 6;

			bins[v]++;
			sum += v;
			count++;
		}
	}
	while (top > 0 && (seen += bins[top]) <= count / 1000)
		top--;
	float high = top / 1023.f, mean = (float)(sum / count / 1023);

	if (k->mean <= 0 || fabsf(mean - k->mean) > 0.08f || high > k->top + 0.15f) {
		k->top = high;
		k->mean = mean;
	} else {
		k->top += (high - k->top) * 0.08f;
		k->mean += (mean - k->mean) * 0.08f;
	}
	return fminf(fmaxf(tone_nits(k->top), TONE_WHITE), limit);
}

// bis zu welcher Helligkeit der Film geht: danach richtet sich, wie stark Lichter zusammengeschoben werden
static float peak(const AVFrame *f)
{
	const AVFrameSideData *d = av_frame_get_side_data(f, AV_FRAME_DATA_MASTERING_DISPLAY_METADATA);
	const AVFrameSideData *e = av_frame_get_side_data(f, AV_FRAME_DATA_CONTENT_LIGHT_LEVEL);
	const AVContentLightMetadata *light = e ? (const AVContentLightMetadata *)e->data : NULL;
	const AVMasteringDisplayMetadata *m = d ? (const AVMasteringDisplayMetadata *)d->data : NULL;
	double top = m && m->has_luminance && m->max_luminance.den ? av_q2d(m->max_luminance) : 0;

	if (light && light->MaxCLL >= 100 && (top <= 0 || light->MaxCLL < top))
		top = light->MaxCLL;
	return top < 100 || top > 10000 ? 1000 : top;           // nicht angegeben: so wird das meiste abgemischt
}

static const turn upright = { 1, 0, 0, 1 };

// wie das Bild gemeint ist: Handys filmen quer und schreiben die Drehung dazu
static turn turnFrom(const int32_t *m)
{
	turn t = upright;

	if (m) {
		int v[4] = { m[0], m[1], m[3], m[4] }, big = 0;

		for (int i = 0; i < 4; i++)
			big = FFMAX(big, abs(v[i]));
		for (int i = 0; i < 4; i++)
			v[i] = abs(v[i]) * 2LL > big ? (v[i] > 0 ? 1 : -1) : 0;
		if (abs(v[0]) + abs(v[1]) == 1 && abs(v[2]) + abs(v[3]) == 1 && abs(v[0]) + abs(v[2]) == 1)
			t = (turn){ v[0], v[1], v[2], v[3] };
	}
	return t;
}
static turn turnOf(const AVPacketSideData *list, int count, const AVFrame *f)
{
	const AVPacketSideData *d = list ? av_packet_side_data_get(list, count, AV_PKT_DATA_DISPLAYMATRIX) : NULL;
	const AVFrameSideData *e = !d && f ? av_frame_get_side_data(f, AV_FRAME_DATA_DISPLAYMATRIX) : NULL;

	return turnFrom(d && d->size >= 36 ? (const int32_t *)d->data : e && e->size >= 36 ? (const int32_t *)e->data : NULL);
}

static void rotate(const uint8_t *from, int fw, int fh, ptrdiff_t stride, picture *p, turn t)
{
	ptrdiff_t step = t.a * 4 + t.c * stride;

	for (int top = 0; top < p->h; top += 32)        // in Kacheln, sonst springt jede Zeile durch den ganzen Speicher
		for (int left = 0; left < p->w; left += 32)
			for (int y = top; y < p->h && y < top + 32; y++) {
				int sx = t.a * left + t.b * y + (t.a + t.b < 0 ? fw - 1 : 0), sy = t.c * left + t.d * y + (t.c + t.d < 0 ? fh - 1 : 0);
				const uint8_t *s = from + sy * stride + sx * 4;
				uint32_t *d = (uint32_t *)(p->data + (size_t)y * p->stride) + left;

				for (int x = left; x < p->w && x < left + 32; x++, s += step)
					*d++ = *(const uint32_t *)s;
			}
}

static bool convert(mill *k, AVFrame *f, picture *p, int w, int h, turn t)
{
	bool straight = t.a == 1 && t.d == 1;
	int tw = t.a ? w : h, th = t.a ? h : w, stride = (tw * 4 + 63) & ~63;
	const AVPixFmtDescriptor *d;
	AVFrame *o;

	if (p->w != w || p->h != h || !p->data) {
		free(p->data);
		p->data = NULL;
		p->w = w;
		p->h = h;
		p->stride = (w * 4 + 63) & ~63;
		if (posix_memalign((void **)&p->data, 64, (size_t)p->stride * h + 64))
			return false;
	}
	if (!straight && k->room < (size_t)stride * th + 64) {
		free(k->flat);
		k->flat = NULL;
		if (posix_memalign((void **)&k->flat, 64, k->room = (size_t)stride * th + 64)) {
			k->room = 0;
			return false;
		}
	}
	if ((!k->soft && !(k->soft = av_frame_alloc())) || (!k->small && !(k->small = av_frame_alloc())) || (!k->out && !(k->out = av_frame_alloc())))
		return false;
	if (f->hw_frames_ctx) {         // von der Grafikkarte holen
		av_frame_unref(k->soft);
		if (av_hwframe_transfer_data(k->soft, f, 0) < 0 || av_frame_copy_props(k->soft, f) < 0)
			return false;
		f = k->soft;
	}
	d = av_pix_fmt_desc_get(f->format);
	if (d && !(d->flags & AV_PIX_FMT_FLAG_RGB) && (f->colorspace == AVCOL_SPC_UNSPECIFIED || f->colorspace == AVCOL_SPC_RGB))
		f->colorspace = f->height > 576 ? AVCOL_SPC_BT709 : AVCOL_SPC_SMPTE170M;
	name(f);
	p->glow = false;
	o = k->out;
	av_frame_unref(o);
	o->format = AV_PIX_FMT_BGRA;
	o->width = tw;
	o->height = th;
	o->data[0] = straight ? p->data : k->flat;
	o->linesize[0] = straight ? p->stride : stride;
	o->colorspace = AVCOL_SPC_RGB;
	o->color_range = AVCOL_RANGE_JPEG;
	if (rich(f)) {
		AVFrame *s = k->small;

		av_frame_unref(s);
		if (av_frame_copy_props(s, f) < 0)      // darin steht auch, wie hell der Film gemeint ist
			return false;
		s->format = AV_PIX_FMT_RGBA64;
		s->width = tw;
		s->height = th;
		s->colorspace = AVCOL_SPC_RGB;
		s->color_range = AVCOL_RANGE_JPEG;
		o->color_primaries = AVCOL_PRI_BT709;
		o->color_trc = AVCOL_TRC_IEC61966_2_1;
		if (!scale(&k->size, s, f, SWS_INTENT_RELATIVE_COLORIMETRIC))
			return false;
		if (f->color_trc == AVCOL_TRC_SMPTE2084 || f->color_trc == AVCOL_TRC_ARIB_STD_B67) {
			bool pq = f->color_trc == AVCOL_TRC_SMPTE2084;

			if (!k->hdr && !(k->hdr = calloc(1, sizeof(*k->hdr))))
				return false;
			tone_set(k->hdr, pq ? TONE_PQ : TONE_HLG, pq ? measure(k, s, peak(s)) : 1000, k->bright);
			tone_run(k->hdr, f->color_primaries == AVCOL_PRI_SMPTE432, s->data[0], s->linesize[0], o->data[0], o->linesize[0], tw, th);
			p->glow = k->bright > 1;
		} else if (!scale(&k->tone, o, s, SWS_INTENT_RELATIVE_COLORIMETRIC))
			return false;
	} else {
		o->color_primaries = f->color_primaries;
		o->color_trc = f->color_trc;
		if (!scale(&k->size, o, f, SWS_INTENT_RELATIVE_COLORIMETRIC))
			return false;
	}
	if (!straight)
		rotate(k->flat, tw, th, stride, p, t);
	return true;
}

// ---- Halbbilder ----

// Ein Film ist oft als Halbbilder gekennzeichnet und trotzdem ganz: Entflechten machte ihn nur unscharf. Nachgemessen wird deshalb, ob sich
// benachbarte Zeilen irgendwo stärker unterscheiden als die desselben Halbbilds, wie bei einem Kamm
static bool combed(const AVFrame *f)
{
	const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(f->format);
	int blocks = 0, hits = 0, deep = d ? d->comp[0].depth - 8 : 0;
	ptrdiff_t line = f->linesize[0];

	if (!d || d->comp[0].step != (deep > 0 ? 2 : 1))
		return true;
	for (int top = 8; top + 24 <= f->height; top += 16)
		for (int left = 0; left + 16 <= f->width; left += 16) {
			int a = 0, b = 0;

			for (int y = top; y < top + 16; y++) {
				const uint8_t *p = f->data[0] + y * line + left * (deep > 0 ? 2 : 1);

				for (int x = 0; x < 16; x += 4) {
#define AT(n) (deep > 0 ? ((const uint16_t *)(p + (n) * line))[x] >> deep : p[(n) * line + x])
					a += abs(AT(-1) + AT(1) - 2 * AT(0));
					b += abs(AT(-2) + AT(2) - 2 * AT(0));
#undef AT
				}
			}
			blocks++;
			hits += a > b + b / 2 + 64 * 5;
		}
	return hits * 400 > blocks;
}

typedef struct {
	mill mill;
	AVFrame *f, *field;
	AVFilterGraph *graph;   // der Entflechter: aus 25 Bildern mit je zwei Halbbildern werden 50
	AVFilterContext *in, *out;
	int w, h, format, calm;
	AVRational base;
	double start, at, len;  // wann das letzte Bild kam und wie lange es steht: danach richten sich Bilder ohne eigene Zeit
	int serial, skipped;
	bool dry;               // der Decoder hat alles hergegeben und nimmt erst nach einem Neubeginn wieder etwas an
} reel;

static void smooth(reel *r) { avfilter_graph_free(&r->graph); }

static bool comb(reel *r, const AVFrame *f)
{
	char args[256];
	AVFilterContext *x = NULL;

	if (r->graph && r->w == f->width && r->h == f->height && r->format == f->format)
		return true;
	smooth(r);
	r->w = f->width;
	r->h = f->height;
	r->format = f->format;
	r->calm = 0;
	snprintf(args, sizeof(args), "video_size=%dx%d:pix_fmt=%d:time_base=1/1000000:pixel_aspect=1/1:colorspace=%d:range=%d", f->width, f->height, f->format, f->colorspace, f->color_range);
	if (!(r->graph = avfilter_graph_alloc()))
		return false;
	if (avfilter_graph_create_filter(&r->in, avfilter_get_by_name("buffer"), "in", args, NULL, r->graph) >= 0
	    && avfilter_graph_create_filter(&x, avfilter_get_by_name("bwdif"), "x", "mode=send_field:deint=interlaced", NULL, r->graph) >= 0
	    && avfilter_graph_create_filter(&r->out, avfilter_get_by_name("buffersink"), "out", NULL, NULL, r->graph) >= 0
	    && avfilter_link(r->in, 0, x, 0) >= 0 && avfilter_link(x, 0, r->out, 0) >= 0 && avfilter_graph_config(r->graph, NULL) >= 0)
		return true;
	smooth(r);
	return false;
}

static AVCodecContext *decoder(AVFormatContext *f, int i, int threads, int way, int small);
static AVCodecContext *decoderFor(const AVCodecParameters *par, AVRational base, int threads, int way, int small);
static const AVRational micro = { 1, 1000000 };

// Die Grafikkarte kann diesen Film nicht oder nicht mehr: an derselben Stelle auf der CPU weiter, bei einer Disc mit dem nächsten ganzen Bild
static void withoutCard(cl_media *m)
{
	AVCodecContext *c = m->disc ? decoderFor(m->vpar, micro, 0, CL_CPU, 0) : decoder(m->f, m->vi, 0, CL_CPU, 0);

	pthread_mutex_lock(&m->lock);
	m->way = CL_CPU;
	m->info.hardware[0] = 0;
	if (c) {
		avcodec_free_context(&m->v);
		m->v = c;
		if (!m->seeking && !m->disc) {
			m->seekTo = timeNow(m);
			m->seeking = true;
		}
		pthread_cond_broadcast(&m->wake);
	}
	pthread_mutex_unlock(&m->lock);
}

// so groß wird ein Bild gezeichnet, das w mal h Punkte haben soll: so, dass es in den Kasten von cl_size passt
static void fit(int boxW, int boxH, int *w, int *h)
{
	double k = boxW && boxH && *w && *h ? fmin(boxW / (double)*w, boxH / (double)*h) : 1;

	*w = FFMAX(1, (int)lrint(*w * k));
	*h = FFMAX(1, (int)lrint(*h * k));
}

// ein fertiges Bild: warten, bis Platz ist, umrechnen und hinstellen. false: umrechnen ging nicht
static bool show(cl_media *m, reel *r, AVFrame *f, double at)
{
	int slot, w, h, wide = m->info.width, high = m->info.height;
	bool drop, good = true;

	if (m->disc) {
		AVRational a = m->sar.num > 0 ? m->sar : f->sample_aspect_ratio;

		wide = a.num > 0 && a.den > 0 ? (int)lrint(f->width * av_q2d(a)) : f->width;
		high = f->height;
	}
	pthread_mutex_lock(&m->lock);
	while (!m->stop && r->serial == m->serial && !m->seeking && m->count == SHOWN)
		pthread_cond_wait(&m->wake, &m->lock);
	// ohne Ton läuft die Uhr weiter, auch wenn das Laufwerk stockt: dann wartet sie auf das Bild
	if (m->disc && !m->sound && !m->first && m->playing && r->serial == m->serial && at < timeNow(m) - 0.5)
		setClock(m, at);
	// vor dem Ziel eines Sprungs oder längst vorbei: nicht erst umrechnen, aber jedes achte doch zeigen
	drop = m->stop || r->serial != m->serial || m->seeking || at < m->exact - 0.5 / fmax(m->info.fps, 1)
	    || (m->playing && !m->first && at < timeNow(m) - 0.08 && ++r->skipped % 8);
	slot = (m->head + m->count) % SHOWN;
	w = wide;
	h = high;
	fit(m->wantW, m->wantH, &w, &h);
	r->mill.bright = m->room;
	pthread_mutex_unlock(&m->lock);
	if (!drop && (good = convert(&r->mill, f, &m->shown[slot], w, h, m->turn))) {
		pthread_mutex_lock(&m->lock);
		if (r->serial == m->serial && !m->seeking) {
			m->shown[slot].at = at;
			m->shown[slot].serial = r->serial;
			m->shown[slot].wide = wide;
			m->shown[slot].high = high;
			m->count++;
		}
		pthread_mutex_unlock(&m->lock);
	}
	return good;
}

static void pull(cl_media *m, reel *r)
{
	while (r->graph && av_buffersink_get_frame(r->out, r->field) >= 0) {
		show(m, r, r->field, r->field->pts / 2000000.0);
		av_frame_unref(r->field);
	}
}

// p ist NULL, wenn alles heraus soll, was noch im Decoder steckt
static void decode(cl_media *m, reel *r, AVPacket *p)
{
	int error;
	bool failed;

	if (!m->v)
		return;
	if (r->dry) {
		avcodec_flush_buffers(m->v);
		r->dry = false;
	}
	error = avcodec_send_packet(m->v, p);
	failed = error < 0 && error != AVERROR(EAGAIN) && error != AVERROR_EOF;
	while (error >= 0 || error == AVERROR(EAGAIN) || !p) {
		AVFrame *f = r->f;
		double at, fps = m->v->framerate.num > 0 ? av_q2d(m->v->framerate) : fmax(m->info.fps, 1);

		if ((error = avcodec_receive_frame(m->v, f)) < 0) {
			failed |= error != AVERROR(EAGAIN) && error != AVERROR_EOF;
			break;
		}
		if (m->way && (failed |= f->format != cl_way_format(m->way) || (f->flags & AV_FRAME_FLAG_INTERLACED)))  // Halbbilder entflechtet die CPU
			break;
		at = f->best_effort_timestamp == AV_NOPTS_VALUE ? r->at + r->len : f->best_effort_timestamp * av_q2d(r->base) - r->start;
		r->at = at;
		r->len = (1 + f->repeat_pict / 2.0) / fps;
		if (f->flags & AV_FRAME_FLAG_INTERLACED) {
			r->calm = combed(f) ? 0 : r->calm + 1;
			if (r->calm > 12 || (r->calm && !r->graph))
				f->flags &= ~AV_FRAME_FLAG_INTERLACED;
			else if (!comb(r, f))
				failed = true;
		}
		if (r->graph) {
			f->pts = llrint(at * 1000000);
			if (av_buffersrc_add_frame(r->in, f) < 0)
				smooth(r);
			pull(m, r);
		} else if (!show(m, r, f, at))
			failed = true;
		av_frame_unref(f);
	}
	av_frame_unref(r->f);
	if (!p) {
		r->dry = true;
		if (r->graph && av_buffersrc_add_frame(r->in, NULL) >= 0)
			pull(m, r);
		smooth(r);
	}
	if (failed && m->way)
		withoutCard(m);
}

// ab hier kommt ein anderes Format; was vom alten noch im Decoder ist, gehört davor
static void change(cl_media *m, reel *r, node *n)
{
	int way;
	AVCodecContext *c;

	decode(m, r, NULL);
	r->dry = false;
	way = cl_way_for(n->par);
	c = decoderFor(n->par, micro, 0, way, 0);
	avcodec_parameters_free(&m->vpar);
	m->vpar = n->par;
	n->par = NULL;
	pthread_mutex_lock(&m->lock);
	avcodec_free_context(&m->v);
	m->v = c;
	m->way = way;
	m->sar = m->vpar->sample_aspect_ratio;
	m->info.fps = n->at > 0 ? n->at : 25;
	m->info.hdr = m->vpar->color_trc == AVCOL_TRC_SMPTE2084 || m->vpar->color_trc == AVCOL_TRC_ARIB_STD_B67;
	snprintf(m->info.hardware, sizeof(m->info.hardware), "%s", cl_way_name(way));
	snprintf(m->info.vcodec, sizeof(m->info.vcodec), "%s", avcodec_get_name(m->vpar->codec_id));
	pthread_mutex_unlock(&m->lock);
}

static void *decodeVideo(void *arg)
{
	cl_media *m = arg;
	reel r = { .f = av_frame_alloc(), .field = av_frame_alloc(), .base = micro };

	if (!m->disc) {
		r.base = m->f->streams[m->vi]->time_base;
		r.start = m->f->start_time == AV_NOPTS_VALUE ? 0 : m->f->start_time / (double)AV_TIME_BASE;
	}
	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		node *n = get(&m->vq);

		if (!n) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		pthread_cond_broadcast(&m->wake);
		pthread_mutex_unlock(&m->lock);
		if (n->serial != r.serial) {
			if (m->v)
				avcodec_flush_buffers(m->v);
			smooth(&r);
			r.dry = false;
			r.at = r.len = 0;
			r.serial = n->serial;
		}
		if (n->what == CHANGE)
			change(m, &r, n);
		else
			decode(m, &r, n->p);
		pthread_mutex_lock(&m->lock);
		if (n->serial == m->serial && !m->seeking) {
			m->vdone = n->what == LAST;
			if (n->what == LAST)
				m->vmark = (int)n->at;
			pthread_cond_broadcast(&m->wake);
		}
		done(n);
	}
	pthread_mutex_unlock(&m->lock);
	smooth(&r);
	millFree(&r.mill);
	av_frame_free(&r.f);
	av_frame_free(&r.field);
	return NULL;
}

// ---- Ton ----

static OSStatus render(void *arg, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *out)
{
	cl_media *m = arg;
	float *to = out->mBuffers[0].mData;
	uint32_t n = 0;

	pthread_mutex_lock(&m->lock);
	if (m->playing && !m->seeking) {
		uint64_t have = m->written - m->taken;

		n = have < frames ? (uint32_t)have : frames;
		if (n) {
			m->clockPts = m->writtenAt - have / (double)RATE;
			m->clockAt = now();
			m->clockLen = n / (double)RATE + m->latency;
		}
		for (uint32_t i = 0; i < n; i++) {
			const float *s = m->ring + (m->taken + i) % RING * 2;

			to[2 * i] = s[0] * m->volume;
			to[2 * i + 1] = s[1] * m->volume;
		}
		m->taken += n;
		pthread_cond_broadcast(&m->wake);
	}
	memset(to + 2 * n, 0, (frames - n) * 2 * sizeof(float));
	for (uint32_t i = 0; i < 2 * frames && m->blipAt < m->blipLen; i++)
		to[i] += m->blip[m->blipAt++] * m->volume;
	pthread_mutex_unlock(&m->lock);
	return noErr;
}

// wie lange ein Ton vom Abholen bis zum Ohr braucht
static double outputLatency(void)
{
	AudioObjectPropertyAddress a = { kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMaster };
	AudioDeviceID d = 0;
	UInt32 size = sizeof(d), sum = 0, v;
	Float64 rate = RATE;

	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &d) != noErr || !d)
		return 0;
	a.mScope = kAudioDevicePropertyScopeOutput;
	for (int i = 0; i < 3; i++) {
		a.mSelector = (AudioObjectPropertySelector[]){ kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyBufferFrameSize }[i];
		size = sizeof(v);
		if (AudioObjectGetPropertyData(d, &a, 0, NULL, &size, &v) == noErr)
			sum += v;
	}
	a.mSelector = kAudioDevicePropertyNominalSampleRate;
	a.mScope = kAudioObjectPropertyScopeGlobal;
	size = sizeof(rate);
	AudioObjectGetPropertyData(d, &a, 0, NULL, &size, &rate);
	return fmin(sum / fmax(rate, 8000), 1);
}

static bool openOutput(cl_media *m)
{
	AudioComponentDescription d = { kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput, kAudioUnitManufacturer_Apple, 0, 0 };
	AudioComponent c = AudioComponentFindNext(NULL, &d);
	AudioStreamBasicDescription f = { RATE, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 1, 8, 2, 32, 0 };
	AURenderCallbackStruct cb = { render, m };

	if (!c || AudioComponentInstanceNew(c, &m->unit) != noErr)
		return false;
	return AudioUnitSetProperty(m->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof(f)) == noErr
	    && AudioUnitSetProperty(m->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb)) == noErr
	    && AudioUnitInitialize(m->unit) == noErr;
}

// Ton in den Ring, der Reihe nach; data NULL: Stille. Mit gehaltenem lock, wartet auf Platz
static void pour(cl_media *m, int serial, const float *data, int n)
{
	for (int i = 0; i < n && !m->stop && serial == m->serial && !m->seeking;) {
		int space = (int)(RING - (m->written - m->taken)), at = (int)(m->written % RING), k = FFMIN3(n - i, space, RING - at);

		if (!space) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		if (data)
			memcpy(m->ring + 2 * at, data + 2 * i, k * 2 * sizeof(float));
		else
			memset(m->ring + 2 * at, 0, k * 2 * sizeof(float));
		m->written += k;
		m->writtenAt += k / (double)RATE;
		i += k;
	}
}

static void *decodeAudio(void *arg)
{
	cl_media *m = arg;
	AVFrame *f = av_frame_alloc();
	struct SwrContext *swr = NULL;
	AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO, layout = { 0 };
	int serial = 0, rate = 0, format = -1, room = 0;
	float *buffer = NULL;
	double start = m->disc || m->f->start_time == AV_NOPTS_VALUE ? 0 : m->f->start_time / (double)AV_TIME_BASE;
	bool dry = false;

	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		node *x = get(&m->aq);

		if (!x) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		pthread_cond_broadcast(&m->wake);
		if (m->disc && m->adone && x->what != LAST && x->serial == m->serial) {         // die Disc hatte gewartet, jetzt gibt wieder der Ton die Zeit vor
			double t = timeNow(m);

			m->adone = false;
			m->writtenAt = t;
			setClock(m, t);
		}
		// eine Lücke im Ton: Stille, sonst bliebe die Uhr stehen und mit ihr das Bild. Auch dann, wenn sich der Ton nicht decodieren lässt
		if (m->disc && x->serial == m->serial && (x->what == QUIET || (x->what == DATA && x->p->pts != AV_NOPTS_VALUE))) {
			double gap = (x->what == QUIET ? x->at : x->p->pts / 1e6 - .1) - m->writtenAt;

			if (gap > (x->what == QUIET ? 0 : .2) && gap < 8)
				pour(m, x->serial, NULL, (int)(gap * RATE));
		}
		pthread_mutex_unlock(&m->lock);
		if (x->serial != serial || (dry && x->what == DATA)) {
			if (m->a)
				avcodec_flush_buffers(m->a);
			swr_free(&swr);
			serial = x->serial;
			dry = false;
		}
		bool last = x->what == LAST || x->what == CHANGE;
		int r = AVERROR_EOF;

		if (m->a && x->what != QUIET) {
			if (x->p && !m->disc)
				m->a->pkt_timebase = m->f->streams[x->p->stream_index]->time_base;
			r = avcodec_send_packet(m->a, x->p);
			dry |= last;
		}
		while (m->a && (r >= 0 || r == AVERROR(EAGAIN) || last)) {
			if ((r = avcodec_receive_frame(m->a, f)) < 0)
				break;
			if (!swr || f->sample_rate != rate || f->format != format || av_channel_layout_compare(&f->ch_layout, &layout)) {
				swr_free(&swr);
				rate = f->sample_rate;
				format = f->format;
				av_channel_layout_copy(&layout, &f->ch_layout);
				if (swr_alloc_set_opts2(&swr, &stereo, AV_SAMPLE_FMT_FLT, RATE, &f->ch_layout, format, rate, 0, NULL) < 0 || swr_init(swr) < 0)
					break;
			}
			int need = swr_get_out_samples(swr, f->nb_samples), n, off = 0;

			if (need > room)
				buffer = realloc(buffer, (size_t)(room = need) * 8);
			double at = f->best_effort_timestamp == AV_NOPTS_VALUE ? -1 : f->best_effort_timestamp * av_q2d(m->a->pkt_timebase) - start;

			n = swr_convert(swr, (uint8_t *[]){ (uint8_t *)buffer }, room, (const uint8_t **)f->extended_data, f->nb_samples);
			pthread_mutex_lock(&m->lock);
			if (at < 0 || (m->disc && fabs(at - m->writtenAt) > 8))
				at = m->writtenAt;
			if (m->disc && at > m->writtenAt + .03)         // zwei Abschnitte, die nicht genau aneinander passen: Lücke füllen, Überlappung weg
				pour(m, serial, NULL, (int)((at - m->writtenAt) * RATE));
			else if (m->disc && at < m->writtenAt - .03)
				off = fmin(n, (m->writtenAt - at) * RATE);
			if (at < m->exact)       // der Sprung zielt mitten hinein
				off = fmin(n, (m->exact - at) * RATE);
			if (serial == m->serial && !m->seeking) {
				m->writtenAt = at + off / (double)RATE;
				pour(m, serial, buffer + 2 * off, n - off);
			}
			pthread_mutex_unlock(&m->lock);
			av_frame_unref(f);
		}
		if (x->what == CHANGE) {
			AVCodecContext *c = decoderFor(x->par, micro, 1, 0, 0);

			pthread_mutex_lock(&m->lock);
			avcodec_free_context(&m->a);
			m->a = c;
			dry = false;
			m->info.rate = x->par->sample_rate;
			m->info.channels = x->par->ch_layout.nb_channels;
			snprintf(m->info.acodec, sizeof(m->info.acodec), "%s", avcodec_get_name(x->par->codec_id));
			pthread_mutex_unlock(&m->lock);
		}
		pthread_mutex_lock(&m->lock);
		int mark = (int)x->at;

		last = x->what == LAST;
		done(x);
		while (last && !m->stop && serial == m->serial && !m->seeking && m->written != m->taken)
			pthread_cond_wait(&m->wake, &m->lock);
		if (last && !m->stop && serial == m->serial && !m->seeking) {
			if (!m->adone) {        // der Ton ist zu Ende, das Bild geht vielleicht weiter: ab hier läuft die Uhr des Rechners
				m->adone = true;
				setClock(m, m->writtenAt - m->latency);
			}
			m->amark = mark;
			pthread_cond_broadcast(&m->wake);
		}
	}
	pthread_mutex_unlock(&m->lock);
	swr_free(&swr);
	free(buffer);
	av_frame_free(&f);
	return NULL;
}

// ---- Disc ----

// ein Menü über dem Film hält ihn nicht an
static bool runs(const struct disc_place *p) { return (!p->menu || p->popup) && !p->still; }

// mit gehaltenem lock: der Ort, der gerade zu sehen ist, die Zeit im Titel bis jetzt weitergezählt
static struct disc_place placeNow(cl_media *m)
{
	double t = timeNow(m);
	struct disc_place p = { 0 };

	for (int i = 0; i < m->placeCount; i++)
		if (!i || m->places[i].at <= t + .001)
			p = m->places[i];
	if (runs(&p) && t > p.at)
		p.time += t - p.at;
	if (p.duration > 0)
		p.time = fmin(p.time, p.duration);
	return p;
}

static bool drained(cl_media *m)
{
	if (m->vmark != m->posted || m->count)
		return false;
	return m->sound ? m->amark == m->posted : m->info.video || timeNow(m) >= m->readTo;       // Audio-CD ohne Tonausgang: nur die Uhr läuft
}

static double hostNow(void *arg)
{
	cl_media *m = arg;
	double t;

	pthread_mutex_lock(&m->lock);
	t = timeNow(m);
	pthread_mutex_unlock(&m->lock);
	return t;
}

static struct disc_place hostShown(void *arg)
{
	cl_media *m = arg;
	struct disc_place p;

	pthread_mutex_lock(&m->lock);
	p = placeNow(m);
	pthread_mutex_unlock(&m->lock);
	return p;
}

static void hostPlace(void *arg, struct disc_place p)
{
	cl_media *m = arg;

	pthread_mutex_lock(&m->lock);
	if (m->moved)
		m->placeCount = 0;
	m->moved = false;
	while (m->placeCount == PLACES || (m->placeCount > 1 && m->places[1].at <= timeNow(m)))
		memmove(m->places, m->places + 1, --m->placeCount * sizeof(p));
	m->places[m->placeCount++] = p;
	m->readTo = fmax(m->readTo, p.at);
	m->seeking = false;     // die Disc hat den Sprung nicht erlaubt
	m->stale = true;
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
}

static double hostJump(void *arg)
{
	cl_media *m = arg;
	struct disc_place p;
	double t;

	pthread_mutex_lock(&m->lock);
	p = placeNow(m);
	p.at = t = timeNow(m);
	m->places[0] = p;
	m->placeCount = 1;
	m->moved = true;
	clear(&m->vq);
	clear(&m->aq);
	m->serial++;
	m->eof = m->vdone = m->adone = m->ended = m->seeking = false;
	m->posted = m->vmark = m->amark = m->count = 0;
	m->exact = 0;
	m->taken = m->written;
	m->writtenAt = m->readTo = m->heardTo = t;
	m->first = true;
	setClock(m, t);
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
	return t;
}

static void hostStream(void *arg, int flow, const AVCodecParameters *par, double fps)
{
	cl_media *m = arg;

	pthread_mutex_lock(&m->lock);
	if (flow == DISC_VIDEO || m->sound) {
		node *n = add(m, flow == DISC_VIDEO ? &m->vq : &m->aq, CHANGE, NULL);

		n->at = fps;
		n->par = avcodec_parameters_alloc();
		avcodec_parameters_copy(n->par, par);
	}
	pthread_mutex_unlock(&m->lock);
}

static void hostPacket(void *arg, int flow, AVPacket *p)
{
	cl_media *m = arg;
	int64_t t = p->dts == AV_NOPTS_VALUE ? p->pts : p->dts;
	double at = t == AV_NOPTS_VALUE ? -1 : t / 1e6;

	pthread_mutex_lock(&m->lock);
	m->eof = false;
	if (flow == DISC_VIDEO || m->sound)
		add(m, flow == DISC_VIDEO ? &m->vq : &m->aq, DATA, p);
	else
		av_packet_free(&p);
	m->readTo = fmax(m->readTo, at);
	if (flow == DISC_AUDIO)
		m->heardTo = fmax(m->heardTo, at);
	else if (m->sound && at - m->heardTo > 1.2)     // so weit liegt der Ton nie zurück: hier hat die Disc keinen
		add(m, &m->aq, QUIET, NULL)->at = m->heardTo = at - 1;
	pthread_mutex_unlock(&m->lock);
}

static void hostLog(void *arg, const char *fmt, ...)
{
	cl_media *m = arg;
	va_list v;

	pthread_mutex_lock(&m->lock);
	va_start(v, fmt);
	vsnprintf(m->error, sizeof(m->error), fmt, v);
	va_end(v);
	pthread_mutex_unlock(&m->lock);
	if (getenv("CLDISC_LOG"))
		fprintf(stderr, "disc: %s\n", m->error);
}

static void hostState(void *arg, double at, bool menu, bool popup)
{
	cl_media *m = arg;
	int i;

	pthread_mutex_lock(&m->lock);
	at = fmax(at, timeNow(m));
	for (i = m->placeCount; i > 0 && m->places[i - 1].at >= at; i--) {
		m->places[i - 1].menu = menu;
		m->places[i - 1].popup = popup;
	}
	if (i > 0 && (m->places[i - 1].menu != menu || m->places[i - 1].popup != popup) && (i == m->placeCount || m->places[i].at > at)) {
		struct disc_place p = m->places[i - 1];

		if (m->placeCount == PLACES)
			memmove(m->places, m->places + 1, --i * sizeof(p));
		else
			memmove(m->places + i + 1, m->places + i, (m->placeCount++ - i) * sizeof(p));
		p.time += runs(&p) ? at - p.at : 0;
		p.at = at;
		p.menu = menu;
		p.popup = popup;
		m->places[i] = p;
	}
	pthread_mutex_unlock(&m->lock);
}

static void hostSound(void *arg, const int16_t *samples, int frames, int channels)
{
	cl_media *m = arg;
	float *to = malloc((size_t)frames * 2 * sizeof(float));

	for (int i = 0; i < 2 * frames; i++)
		to[i] = samples[i / 2 * channels + (channels > 1 ? i & 1 : 0)] / 32768.f;
	pthread_mutex_lock(&m->lock);
	free(m->blip);
	m->blip = to;
	m->blipAt = 0;
	m->blipLen = 2 * frames;
	pthread_mutex_unlock(&m->lock);
}

// Spuren, Titel und Kapitel für die Menüs des Programms; der Navigator verträgt nur den Lesefaden
static void lists(cl_media *m)
{
	struct disc_track t[2][40];
	struct disc_title title[100];
	double starts[200];
	int n[2], titles = m->k->titles(m->d, title, 100), marks, now;

	pthread_mutex_lock(&m->lock);
	now = placeNow(m).title;
	m->stale = false;
	pthread_mutex_unlock(&m->lock);
	for (int i = 0; i < 2; i++)
		n[i] = m->k->tracks(m->d, i ? DISC_TEXT : DISC_AUDIO, t[i], 40);
	marks = m->k->chapters(m->d, now, starts, 200);
	pthread_mutex_lock(&m->lock);
	for (int i = 0; i < 2; i++)
		memcpy(m->tracks[i], t[i], (m->trackCount[i] = n[i]) * sizeof(t[i][0]));
	memcpy(m->titles, title, (m->titleCount = titles) * sizeof(title[0]));
	memcpy(m->starts, starts, (m->startCount = marks) * sizeof(starts[0]));
	pthread_mutex_unlock(&m->lock);
}

// Was es ist und wie man es liest, steht in einer eigenen Bibliothek: nur wer eine Disc öffnet, lädt sie
static bool beginDisc(cl_media *m)
{
	static const char *const names[] = { "", "Audio CD", "DVD", "Blu-ray", "HD DVD" };
	void *lib = dlopen("/Library/ClokeOS/Media/libcldisc.dylib", RTLD_LAZY);
	int (*kind)(char *, char *, int) = lib ? (int (*)(char *, char *, int))dlsym(lib, "disc_kind") : NULL;
	const struct disc_class *(*class)(int) = lib ? (const struct disc_class *(*)(int))dlsym(lib, "disc_class") : NULL;
	int what = kind && class ? kind(m->path, m->info.title, sizeof(m->info.title)) : DISC_NONE;
	char error[sizeof(m->error)] = "";

	m->host = (struct disc_host){ m, hostStream, hostPacket, hostPlace, hostNow, hostJump, hostShown, hostLog, hostState, hostSound };
	m->k = what ? class(what) : NULL;
	m->d = m->k ? m->k->open(m->path, &m->host, error, sizeof(error)) : NULL;
	pthread_mutex_lock(&m->lock);
	if (!m->d) {
		if (error[0] || !m->error[0])
			snprintf(m->error, sizeof(m->error), "%s", !lib ? "libcldisc.dylib is missing" : !m->k ? "no disc" : error);
	} else {
		if (m->k->name(m->d)[0])
			snprintf(m->info.title, sizeof(m->info.title), "%s", m->k->name(m->d));
		snprintf(m->info.container, sizeof(m->info.container), "%s", names[what]);
		m->info.video = what != DISC_CD;
		m->info.audio = true;
	}
	pthread_mutex_unlock(&m->lock);
	pthread_mutex_lock(&m->gate);
	m->ready = m->d != NULL;
	pthread_mutex_unlock(&m->gate);
	return m->d != NULL;
}

static void carry(cl_media *m, const order *o)
{
	bool hot;

	switch (o->what) {
	case SEEK:
		if (!m->k->seek(m->d, o->x)) {
			pthread_mutex_lock(&m->lock);
			m->seeking = false;
			pthread_cond_broadcast(&m->wake);
			pthread_mutex_unlock(&m->lock);
		}
		break;
	case KEY: m->k->key(m->d, o->a); break;
	case PLAY: m->k->play(m->d, o->a, o->b); break;
	case SELECT: m->k->select(m->d, o->a, o->b); break;
	case ANGLE: m->k->angle(m->d, o->a); break;
	case POINT:
		hot = m->k->point(m->d, o->x, o->y, o->a);
		pthread_mutex_lock(&m->lock);
		m->hot = hot;
		pthread_mutex_unlock(&m->lock);
	}
}

// In einem Menü weniger weit voraus: jede Runde baut es neu auf, und eine Taste gilt dem, das zu sehen ist
static bool inMenu(cl_media *m) { return m->placeCount && m->places[m->placeCount - 1].menu && !m->places[m->placeCount - 1].popup; }

// Genug voraus? Hat die Disc gerade keinen Ton, erst wenn die Stille feststeht (hostPacket): sonst wartet die Uhr auf Ton und der Leser auf die Uhr
static bool ahead(cl_media *m)
{
	double t = timeNow(m);

	return m->vq.bytes + m->aq.bytes > 2 * FULL || (m->readTo - t > (inMenu(m) ? MENU_AHEAD : AHEAD) && (!m->sound || m->heardTo - t > .2));
}

static void *readDisc(void *arg)
{
	cl_media *m = arg;
	bool open = beginDisc(m);
	int state = open ? DISC_MORE : DISC_FAIL;
	double until = 0, hold, again = 0;

	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		if (open && m->orderCount) {
			order o = m->orders[0];

			memmove(m->orders, m->orders + 1, --m->orderCount * sizeof(o));
			pthread_mutex_unlock(&m->lock);
			carry(m, &o);
			lists(m);
			pthread_mutex_lock(&m->lock);
			state = DISC_MORE;
			hold = again = 0;
		} else if (state == DISC_FAIL || state == DISC_END) {
			m->eof = true;
			m->seeking = false;
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		} else if (state == DISC_DRAIN || state == DISC_WAIT) {
			if (state == DISC_DRAIN ? !drained(m) : until < 0 || timeNow(m) < until) {
				pthread_cond_timedwait_relative_np(&m->wake, &m->lock, &(struct timespec){ 0, 30000000 });
				continue;
			}
			hold = 1;
		} else if (ahead(m)) {
			if (again <= now()) {
				pthread_mutex_unlock(&m->lock);
				again = m->k->idle ? m->k->idle(m->d) : -1;
				if (again <= 0 || m->stale)
					lists(m);
				again = again < 0 ? INFINITY : now() + again;
				pthread_mutex_lock(&m->lock);
			} else if (m->playing)
				pthread_cond_timedwait_relative_np(&m->wake, &m->lock, &(struct timespec){ 0, (long)(fmin(fmax(again - now(), .001), .3) * 1e9) });
			else
				pthread_cond_wait(&m->wake, &m->lock);
			continue;
		} else
			hold = 0;
		pthread_mutex_unlock(&m->lock);
		state = m->k->read(m->d, &hold);
		if (m->stale) {
			lists(m);
			again = 0;
		}
		pthread_mutex_lock(&m->lock);
		if (state == DISC_WAIT)
			until = hold < 0 ? -1 : timeNow(m) + hold;
		else if (state != DISC_MORE) {
			m->posted++;
			add(m, &m->vq, LAST, NULL)->at = m->posted;
			if (m->sound)
				add(m, &m->aq, LAST, NULL)->at = m->posted;
		}
	}
	pthread_mutex_unlock(&m->lock);
	return NULL;
}

static void post(cl_media *m, order o)
{
	pthread_mutex_lock(&m->lock);
	order *last = m->orderCount ? &m->orders[m->orderCount - 1] : NULL;

	if (last && last->what == o.what && (o.what == SEEK || (o.what == POINT && !last->a)))
		*last = o;      // nur der letzte zählt
	else if (m->orderCount < 32)
		m->orders[m->orderCount++] = o;
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
}

// ---- was über dem Bild liegt ----

// Gewichte für w Zielpunkte aus from Quellpunkten: ein Dreieck, beim Verkleinern so breit, dass jeder Quellpunkt zählt
static int weights(int from, int w, int **first, int16_t **weight)
{
	double k = from / (double)w, half = fmax(1, k);
	int n = (int)ceil(half * 2) + 1;

	*first = malloc(w * sizeof(int));
	*weight = calloc((size_t)w * n, sizeof(int16_t));
	for (int i = 0; i < w; i++) {
		double mid = (i + .5) * k - .5, sum = 0, v[64 + 8];
		int a = (int)ceil(mid - half), left = 16384;

		if (n > 64)
			return 0;
		for (int j = 0; j < n; j++)
			sum += v[j] = fmax(0, 1 - fabs(a + j - mid) / half);
		(*first)[i] = a;
		for (int j = 0; j < n; j++)
			left -= (*weight)[i * n + j] = (int16_t)lrint(v[j] / sum * 16384);
		(*weight)[i * n + n / 2] += left;
	}
	return n;
}

static void resize(const uint8_t *from, int fw, int fh, int stride, uint8_t *to, int w, int h)
{
	int *fx, *fy;
	int16_t *wx, *wy;
	int nx = weights(fw, w, &fx, &wx), ny = weights(fh, h, &fy, &wy);
	int16_t *rows = malloc((size_t)FFMAX(ny, 1) * w * 4 * sizeof(int16_t));
	int *have = malloc(FFMAX(ny, 1) * sizeof(int));

	for (int i = 0; i < ny; i++)
		have[i] = -1;
	for (int y = 0; nx && ny && y < h; y++, to += w * 4) {
		const int16_t *line[64];

		for (int j = 0; j < ny; j++) {          // die Quellzeilen, waagrecht schon auf Maß
			int sy = av_clip(fy[y] + j, 0, fh - 1), at = sy % ny;
			int16_t *r = rows + (size_t)at * w * 4;

			line[j] = r;
			if (have[at] == sy)
				continue;
			have[at] = sy;
			for (int x = 0; x < w; x++) {
				int sum[4] = { 0 };

				for (int i = 0; i < nx; i++) {
					const uint8_t *s = from + (ptrdiff_t)sy * stride + av_clip(fx[x] + i, 0, fw - 1) * 4;

					for (int c = 0; c < 4; c++)
						sum[c] += s[c] * wx[x * nx + i];
				}
				for (int c = 0; c < 4; c++)
					r[4 * x + c] = (int16_t)(sum[c] >> 7);
			}
		}
		for (int x = 0; x < w * 4; x++) {
			int sum = 1 << 20;

			for (int j = 0; j < ny; j++)
				sum += line[j][x] * wy[y * ny + j];
			to[x] = av_clip_uint8(sum >> 21);
		}
	}
	free(fx);
	free(fy);
	free(wx);
	free(wy);
	free(rows);
	free(have);
}

static bool copyInto(picture *to, const picture *from)
{
	if (to->w != from->w || to->h != from->h || !to->data) {
		free(to->data);
		to->data = NULL;
		if (posix_memalign((void **)&to->data, 64, (size_t)from->stride * from->h + 64))
			return false;
	}
	uint8_t *data = to->data;

	memcpy(data, from->data, (size_t)from->stride * from->h);
	*to = *from;
	to->data = data;
	return true;
}

// Knöpfe und Untertitel der Disc auf das Bild von jetzt; true, wenn sich daran etwas geändert hat
static bool cover(cl_media *m, double t, bool fresh)
{
	struct disc_sheet s = { 0 };
	sheet *z = &m->sheet;
	uint64_t was = z->id;

	pthread_mutex_lock(&m->gate);
	if (m->ready && m->k->overlay && m->k->overlay(m->d, t, &s) && s.w > 0 && s.h > 0 && s.pw > 0 && s.ph > 0) {
		m->bare = m->now.data || m->bare ? m->bare : now();
		if (!m->now.data && now() - m->bare > .8) {     // ein Menü ganz ohne Film darunter: auf Schwarz
			int w = 1920, h = 1080;

			fit(m->wantW, m->wantH, &w, &h);
			m->now = (picture){ .w = w, .h = h, .stride = (w * 4 + 63) & ~63, .wide = 1920, .high = 1080 };
			if (posix_memalign((void **)&m->now.data, 64, (size_t)m->now.stride * h + 64) == 0)
				memset_pattern4(m->now.data, &(uint32_t){ 0xff000000 }, (size_t)m->now.stride * h);
			else
				m->now.data = NULL;
		}
		if (m->now.data && (s.id != z->id || z->pw != m->now.w || z->ph != m->now.h)) {
			double kx = m->now.w / (double)s.pw, ky = m->now.h / (double)s.ph;
			int x = (int)lrint(s.x * kx), y = (int)lrint(s.y * ky), w = FFMAX(1, (int)lrint((s.x + s.w) * kx) - x), h = FFMAX(1, (int)lrint((s.y + s.h) * ky) - y);

			if (z->room < (size_t)w * h * 4)
				z->data = realloc(z->data, z->room = (size_t)w * h * 4);
			*z = (sheet){ z->data, z->room, x, y, w, h, m->now.w, m->now.h, s.id };
			resize(s.data, s.w, s.h, s.stride, z->data, w, h);
			fresh = true;
		}
	} else
		z->id = 0;
	pthread_mutex_unlock(&m->gate);
	if (z->id && fresh && copyInto(&m->mix, &m->now))
		for (int y = FFMAX(0, -z->y); y < z->h && y + z->y < m->mix.h; y++) {
			const uint8_t *a = z->data + (size_t)y * z->w * 4;
			uint8_t *b = m->mix.data + (size_t)(y + z->y) * m->mix.stride + z->x * 4;

			for (int x = 0; x < z->w && x + z->x < m->mix.w; x++, a += 4, b += 4) {
				int n = 255 - a[3];

				if (n == 255 || x + z->x < 0)
					continue;
				for (int c = 0; c < 3; c++)
					b[c] = (uint8_t)FFMIN(255, a[c] + (b[c] * n + 127) / 255);
				b[3] = (uint8_t)(255 - ((255 - b[3]) * n + 127) / 255);        // HDR: wo etwas darüber liegt, leuchtet es nicht
			}
		}
	return fresh || was != z->id;
}

// ---- öffnen ----

static enum AVPixelFormat pick(AVCodecContext *c, const enum AVPixelFormat *list)
{
	int way = (int)(intptr_t)c->opaque;

	for (const enum AVPixelFormat *p = list; way && *p != AV_PIX_FMT_NONE; p++)
		if (*p == cl_way_format(way))
			return *p;
	return avcodec_default_get_format(c, list);     // kann es die Karte doch nicht, fragt FFmpeg noch einmal ohne sie
}

// way: 0 oder die Grafikkarte; small: ein Bild darf schon beim Decodieren bis auf diese Breite schrumpfen (JPEG)
static AVCodecContext *decoderFor(const AVCodecParameters *par, AVRational base, int threads, int way, int small)
{
	const AVCodec *c = par ? cl_way_decoder(way, par->codec_id) : NULL;
	AVCodecContext *x = c ? avcodec_alloc_context3(c) : NULL;

	if (!x)
		return NULL;
	x->pkt_timebase = base;
	if (avcodec_parameters_to_context(x, par) < 0)
		goto bad;
	x->thread_count = way ? 1 : threads;
	if (way) {
		x->opaque = (void *)(intptr_t)way;
		x->get_format = pick;
		x->hw_device_ctx = cl_way_device(way);
		if (!x->hw_device_ctx)
			x->opaque = NULL;
	}
	while (small && x->lowres < c->max_lowres && FFMIN(par->width, par->height) >> (x->lowres + 1) >= small)
		x->lowres++;
	if (avcodec_open2(x, c, NULL) >= 0)
		return x;
bad:
	avcodec_free_context(&x);
	return NULL;
}

static AVCodecContext *decoder(AVFormatContext *f, int i, int threads, int way, int small)
{
	return i < 0 ? NULL : decoderFor(f->streams[i]->codecpar, f->streams[i]->time_base, threads, way, small);
}

static void text(AVFormatContext *f, int i, const char *key, char *to, int size)
{
	AVDictionaryEntry *e = av_dict_get(f->metadata, key, NULL, 0);

	if (!e && i >= 0)
		e = av_dict_get(f->streams[i]->metadata, key, NULL, 0);
	if (e)
		snprintf(to, size, "%s", e->value);
}

static bool textual(enum AVCodecID id)
{
	const AVCodecDescriptor *d = avcodec_descriptor_get(id);

	return d && (d->props & AV_CODEC_PROP_TEXT_SUB);
}

static void shape(const AVStream *st, int w, int h, turn t, int *outW, int *outH)
{
	AVRational r = st->sample_aspect_ratio.num ? st->sample_aspect_ratio : st->codecpar->sample_aspect_ratio;

	if (r.num > 0 && r.den > 0)
		w = (int)lrint(w * av_q2d(r));
	*outW = t.a ? w : h;
	*outH = t.a ? h : w;
}

// ein Laufwerk, ein Ordner oder ein Abbild; ob wirklich eine Disc daraus wird, zeigt sich beim Lesen
static bool discLike(const char *path)
{
	static const char *const ends[] = { ".iso", ".img", ".cue", ".ifo", ".bdmv", ".mpls" };
	const char *e = strrchr(path, '.');
	struct stat st;

	if (!strncmp(path, "/dev/", 5) || (stat(path, &st) == 0 && S_ISDIR(st.st_mode)))
		return true;
	for (int i = 0; e && i < 6; i++)
		if (!strcasecmp(e, ends[i]))
			return true;
	return false;
}

cl_media *cl_open(const char *path, char *error, int size)
{
	cl_media *m = calloc(1, sizeof(*m));
	int r;
	char buf[24];

	av_log_set_level(AV_LOG_FATAL);
	if (discLike(path)) {           // ein Laufwerk braucht Sekunden, bis es liest: das macht der Lesefaden
		pthread_mutex_init(&m->lock, NULL);
		pthread_mutex_init(&m->gate, NULL);
		pthread_cond_init(&m->wake, NULL);
		m->path = calloc(1, PATH_MAX);
		snprintf(m->path, PATH_MAX, "%s", path);
		m->disc = m->first = true;
		m->vi = m->ai = m->si = -1;
		m->turn = upright;
		m->volume = 1;
		m->ring = calloc(RING * 2, sizeof(float));
		return m;
	}
	if ((r = avformat_open_input(&m->f, path, NULL, NULL)) < 0 || (r = avformat_find_stream_info(m->f, NULL)) < 0) {
		if (error)
			av_strerror(r, error, size);
		avformat_close_input(&m->f);
		free(m);
		return NULL;
	}
	pthread_mutex_init(&m->lock, NULL);
	pthread_cond_init(&m->wake, NULL);
	m->vi = av_find_best_stream(m->f, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
	m->ai = av_find_best_stream(m->f, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
	m->si = -1;
	if (m->vi >= 0 && (m->f->streams[m->vi]->disposition & AV_DISPOSITION_ATTACHED_PIC)) {
		m->info.cover = true;
		m->vi = -1;
	}
	m->way = m->vi < 0 ? 0 : cl_way_for(m->f->streams[m->vi]->codecpar);
	m->v = decoder(m->f, m->vi, 0, m->way, 0);
	m->a = decoder(m->f, m->ai, 1, 0, 0);
	if (!m->v)
		m->vi = -1;
	if (!m->a)
		m->ai = -1;
	if (!m->v && !m->a) {
		if (error)
			snprintf(error, size, "no decoder");
		cl_close(m);
		return NULL;
	}
	m->info.duration = m->f->duration > 0 ? m->f->duration / (double)AV_TIME_BASE : 0;
	m->info.video = m->v != NULL;
	m->info.audio = m->a != NULL;
	snprintf(m->info.container, sizeof(m->info.container), "%s", m->f->iformat->long_name ?: m->f->iformat->name);
	if (m->v) {
		AVStream *st = m->f->streams[m->vi];

		m->turn = turnOf(st->codecpar->coded_side_data, st->codecpar->nb_coded_side_data, NULL);
		shape(st, m->v->width, m->v->height, m->turn, &m->info.width, &m->info.height);
		m->info.hdr = st->codecpar->color_trc == AVCOL_TRC_SMPTE2084 || st->codecpar->color_trc == AVCOL_TRC_ARIB_STD_B67;
		snprintf(m->info.hardware, sizeof(m->info.hardware), "%s", cl_way_name(m->way));
		m->info.fps = av_q2d(st->avg_frame_rate.num && st->avg_frame_rate.den ? st->avg_frame_rate : (AVRational){ 25, 1 });
		snprintf(m->info.vcodec, sizeof(m->info.vcodec), "%s", avcodec_get_name(m->v->codec_id));
	}
	if (m->a) {
		m->info.rate = m->a->sample_rate;
		m->info.channels = m->a->ch_layout.nb_channels;
		snprintf(m->info.acodec, sizeof(m->info.acodec), "%s", avcodec_get_name(m->a->codec_id));
	}
	text(m->f, m->ai, "title", m->info.title, sizeof(m->info.title));
	text(m->f, m->ai, "artist", m->info.artist, sizeof(m->info.artist));
	text(m->f, m->ai, "album", m->info.album, sizeof(m->info.album));
	buf[0] = 0;
	text(m->f, m->ai, "track", buf, sizeof(buf));
	m->info.track = atoi(buf);
	buf[0] = 0;
	text(m->f, m->ai, "date", buf, sizeof(buf));
	m->info.year = atoi(buf);
	m->volume = 1;
	m->first = true;
	m->ring = calloc(RING * 2, sizeof(float));
	return m;
}

const struct cl_info *cl_info(cl_media *m) { return &m->info; }

static void start(cl_media *m)
{
	if (m->threads)
		return;
	m->threads = true;
	m->sound = (m->a || m->disc) && openOutput(m);
	if (!m->sound) {                // kein Tonausgang: das Bild läuft trotzdem
		avcodec_free_context(&m->a);
		m->ai = -1;
	}
	setClock(m, 0);
	m->clockAt = 0;
	pthread_create(&m->readT, NULL, m->disc ? readDisc : readFile, m);
	if (m->v || m->disc)
		pthread_create(&m->videoT, NULL, decodeVideo, m);
	if (m->sound)
		pthread_create(&m->audioT, NULL, decodeAudio, m);
}

static int leaving;            // Discs, die noch zugemacht werden

static void *bury(void *arg)
{
	cl_media *m = arg;
	bool disc = m->disc;

	if (m->threads) {
		pthread_join(m->readT, NULL);
		if (m->videoT)
			pthread_join(m->videoT, NULL);
		if (m->audioT)
			pthread_join(m->audioT, NULL);
	}
	if (m->d)
		m->k->close(m->d);
	clear(&m->vq);
	clear(&m->aq);
	dropCaptions(m);
	free(m->captions);
	for (int i = 0; i < SHOWN; i++)
		free(m->shown[i].data);
	free(m->now.data);
	free(m->mix.data);
	free(m->sheet.data);
	free(m->blip);
	free(m->ring);
	free(m->path);
	avcodec_free_context(&m->v);
	avcodec_free_context(&m->a);
	avcodec_free_context(&m->s);
	avcodec_parameters_free(&m->vpar);
	avformat_close_input(&m->f);
	free(m);
	if (disc)
		__atomic_sub_fetch(&leaving, 1, __ATOMIC_SEQ_CST);
	return NULL;
}

void cl_settle(double seconds)
{
	for (double end = now() + seconds; __atomic_load_n(&leaving, __ATOMIC_SEQ_CST) > 0 && now() < end;)
		usleep(20000);
}

void cl_close(cl_media *m)
{
	if (!m)
		return;
	if (m->unit) {
		if (m->running)
			AudioOutputUnitStop(m->unit);
		AudioUnitUninitialize(m->unit);
		AudioComponentInstanceDispose(m->unit);
	}
	pthread_mutex_lock(&m->lock);
	m->stop = true;
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
	if (m->disc) {          // ein Laufwerk antwortet manchmal erst nach Sekunden, so lange soll das Fenster nicht stehen
		pthread_t t;

		__atomic_add_fetch(&leaving, 1, __ATOMIC_SEQ_CST);
		if (pthread_create(&t, NULL, bury, m) == 0) {
			pthread_detach(t);
			return;
		}
	}
	bury(m);
}

void cl_play(cl_media *m)
{
	double at;

	start(m);
	if (m->disc && m->ended)
		post(m, (order){ PLAY, -1, 0, 0, 0 });
	else if (!m->disc && (m->ended || (m->info.duration > 0 && cl_time(m) >= m->info.duration - 0.05)))
		cl_seek(m, 0);
	if (m->sound)
		at = outputLatency();
	pthread_mutex_lock(&m->lock);
	if (m->sound)
		m->latency = at;
	m->playing = true;
	m->ended = false;
	m->clockAt = m->sound && !m->adone ? 0 : now();
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
	if (m->unit && !m->running)
		m->running = AudioOutputUnitStart(m->unit) == noErr;
}

void cl_pause(cl_media *m)
{
	pthread_mutex_lock(&m->lock);
	if (m->playing) {
		double t = timeNow(m);

		m->playing = false;
		m->clockPts = m->sound && !m->adone ? t + m->latency : t;
		m->clockAt = m->clockLen = 0;
	}
	pthread_mutex_unlock(&m->lock);
	if (m->unit && m->running) {
		AudioOutputUnitStop(m->unit);    // damit der Ausgang (und der Rechner) schlafen kann
		m->running = false;
	}
}

bool cl_playing(cl_media *m) { return m->playing; }

bool cl_ended(cl_media *m)
{
	bool end;

	pthread_mutex_lock(&m->lock);
	if (m->disc)
		end = m->eof && drained(m);
	else if (m->v || m->a)
		end = m->threads && m->eof && !m->seeking && (!m->v || (m->vdone && !m->count)) && (!m->a || m->adone);
	else            // Musik ohne Tonausgang: nur die Uhr läuft
		end = m->threads && !m->seeking && timeNow(m) >= m->info.duration;
	if (end)
		m->ended = true;
	pthread_mutex_unlock(&m->lock);
	if (end && m->playing)
		cl_pause(m);
	return m->ended;
}

void cl_seek(cl_media *m, double t)
{
	start(m);
	if (m->disc)
		post(m, (order){ SEEK, 0, 0, fmax(0, t), 0 });
	pthread_mutex_lock(&m->lock);
	m->seekTo = fmax(0, m->info.duration > 0 ? fmin(t, m->info.duration - 0.05) : t);
	m->seeking = true;
	m->ended = false;
	pthread_cond_broadcast(&m->wake);
	pthread_mutex_unlock(&m->lock);
}

double cl_time(cl_media *m)
{
	double t;

	pthread_mutex_lock(&m->lock);
	if (m->disc)
		t = m->seeking ? m->seekTo : placeNow(m).time;
	else
		t = m->ended ? m->info.duration : timeNow(m);
	pthread_mutex_unlock(&m->lock);
	return fmax(0, m->info.duration > 0 ? fmin(t, m->info.duration) : t);
}

void cl_volume(cl_media *m, float v) { m->volume = v < 0 ? 0 : v > 1 ? 1 : v; }

void cl_size(cl_media *m, int w, int h)
{
	pthread_mutex_lock(&m->lock);
	if (w > 0 && h > 0) {
		m->wantW = w;
		m->wantH = h;
	}
	pthread_mutex_unlock(&m->lock);
}

void cl_room(cl_media *m, float room)
{
	pthread_mutex_lock(&m->lock);
	m->room = room;
	pthread_mutex_unlock(&m->lock);
}

bool cl_glows(cl_media *m) { return m->now.glow; }

bool cl_picture(cl_media *m, const uint8_t **pixels, int *w, int *h, int *stride)
{
	bool fresh = false;

	start(m);
	pthread_mutex_lock(&m->lock);
	double t = timeNow(m);
	while (m->count && (m->first || m->shown[m->head].at <= t + 0.004)) {
		picture old = m->now;

		m->now = m->shown[m->head];
		m->shown[m->head] = old;
		m->head = (m->head + 1) % SHOWN;
		m->count--;
		m->first = false;
		fresh = true;
	}
	if (fresh)
		pthread_cond_broadcast(&m->wake);
	struct disc_place p = m->disc ? placeNow(m) : (struct disc_place){ 0 };
	pthread_mutex_unlock(&m->lock);
	if (m->disc) {
		fresh = cover(m, t, fresh);
		m->info.duration = p.duration;
		if (m->now.data) {
			m->info.width = m->now.wide;
			m->info.height = m->now.high;
		}
	}
	const picture *now = m->disc && m->sheet.id && m->mix.data ? &m->mix : &m->now;

	*pixels = now->data;
	*w = now->w;
	*h = now->h;
	*stride = now->stride;
	return fresh;
}

// ---- Disc: was der Nutzer davon hat ----

bool cl_disc(cl_media *m, struct cl_disc *out)
{
	struct disc_place p;

	memset(out, 0, sizeof(*out));
	if (!m->disc)
		return false;
	pthread_mutex_lock(&m->lock);
	p = placeNow(m);
	out->kind = m->ready ? m->k->kind : CL_NO_DISC;
	out->reading = m->threads && !m->error[0] && (!m->ready || (m->info.video && !m->now.data));
	snprintf(out->name, sizeof(out->name), "%s", m->info.title);
	if (!strncmp(m->error, "menu:", 5))
		snprintf(out->lacks, sizeof(out->lacks), "%s", m->error + 5);
	else if (m->eof)
		snprintf(out->error, sizeof(out->error), "%s", m->error);
	out->hot = m->hot && p.menu;
	pthread_mutex_unlock(&m->lock);
	m->info.duration = p.duration;
	out->title = p.title;
	out->titles = p.titles;
	out->chapter = p.chapter;
	out->chapters = p.chapters;
	out->angle = p.angle;
	out->angles = p.angles;
	out->menu = p.menu;
	out->still = p.still;
	out->popup = p.popup;
	return true;
}

void cl_key(cl_media *m, int key)
{
	if (!m->disc)
		return;
	post(m, (order){ KEY, key, 0, 0, 0 });
	if (!m->playing && key >= CL_ENTER)     // was die Disc daraufhin zeigt, soll auch laufen
		cl_play(m);
}

void cl_point(cl_media *m, double x, double y, bool click)
{
	if (!m->disc)
		return;
	post(m, (order){ POINT, click, 0, x, y });
	if (click && !m->playing && m->hot)
		cl_play(m);
}

void cl_go(cl_media *m, int title, int chapter)
{
	if (!m->disc)
		return;
	post(m, (order){ PLAY, title, chapter, 0, 0 });
	m->ended = false;
	if (!m->playing)
		cl_play(m);
}

void cl_angle(cl_media *m, int angle)
{
	if (m->disc)
		post(m, (order){ ANGLE, angle, 0, 0, 0 });
}

int cl_titles(cl_media *m, struct cl_title *out, int max)
{
	int n;

	pthread_mutex_lock(&m->lock);
	n = FFMIN(max, m->titleCount);
	for (int i = 0; i < n; i++) {
		const struct disc_title *t = &m->titles[i];

		out[i] = (struct cl_title){ t->id, t->chapters, t->duration, t->main, "", "" };
		snprintf(out[i].name, sizeof(out[i].name), "%s", t->name);
		snprintf(out[i].artist, sizeof(out[i].artist), "%s", t->artist);
	}
	pthread_mutex_unlock(&m->lock);
	return n;
}

int cl_chapters(cl_media *m, double *starts, int max)
{
	int n;

	pthread_mutex_lock(&m->lock);
	n = FFMIN(max, m->startCount);
	memcpy(starts, m->starts, n * sizeof(double));
	pthread_mutex_unlock(&m->lock);
	return n;
}

int cl_tracks(cl_media *m, int kind, struct cl_track *out, int max)
{
	int n = 0;

	if (m->disc) {
		pthread_mutex_lock(&m->lock);
		for (; n < max && n < m->trackCount[kind]; n++) {
			const struct disc_track *t = &m->tracks[kind][n];

			out[n].id = t->id;
			out[n].on = t->on;
			snprintf(out[n].name, sizeof(out[n].name), "%s%s%s", t->lang, t->lang[0] && t->name[0] ? " · " : "", t->name);
			if (!out[n].name[0])
				snprintf(out[n].name, sizeof(out[n].name), "%d", n + 1);
		}
		pthread_mutex_unlock(&m->lock);
		return n;
	}
	for (unsigned i = 0; i < m->f->nb_streams && n < max; i++) {
		AVStream *st = m->f->streams[i];
		AVDictionaryEntry *l = av_dict_get(st->metadata, "language", NULL, 0), *t = av_dict_get(st->metadata, "title", NULL, 0);

		if (st->codecpar->codec_type != (kind == CL_AUDIO ? AVMEDIA_TYPE_AUDIO : AVMEDIA_TYPE_SUBTITLE) || (kind == CL_SUBTITLE && !textual(st->codecpar->codec_id)))
			continue;
		out[n].id = i;
		out[n].on = (int)i == (kind == CL_AUDIO ? m->ai : m->si);
		snprintf(out[n].name, sizeof(out[n].name), "%s%s%s", l && strcmp(l->value, "und") ? l->value : "", l && t && strcmp(l->value, "und") ? " · " : "", t ? t->value : "");
		if (!out[n].name[0])
			snprintf(out[n].name, sizeof(out[n].name), "%d", n + 1);
		n++;
	}
	return n;
}

void cl_select(cl_media *m, int kind, int id)
{
	double t = cl_time(m);
	bool played = m->playing;

	if (m->disc) {
		post(m, (order){ SELECT, kind == CL_AUDIO ? DISC_AUDIO : DISC_TEXT, id, 0, 0 });
		return;
	}
	AVCodecContext *c = id < 0 ? NULL : decoder(m->f, id, 1, 0, 0);

	if (kind == CL_AUDIO && !c)
		return;
	// die Fäden halten, umstellen, an derselben Stelle weiter
	if (m->threads) {
		cl_pause(m);
		pthread_mutex_lock(&m->lock);
		m->stop = true;
		pthread_cond_broadcast(&m->wake);
		pthread_mutex_unlock(&m->lock);
		pthread_join(m->readT, NULL);
		if (m->v)
			pthread_join(m->videoT, NULL);
		if (m->sound)
			pthread_join(m->audioT, NULL);
		clear(&m->vq);
		clear(&m->aq);
		m->stop = false;
	}
	if (kind == CL_AUDIO) {
		avcodec_free_context(&m->a);
		m->a = c;
		m->ai = id;
	} else {
		avcodec_free_context(&m->s);
		dropCaptions(m);
		m->external = false;
		m->s = c;
		m->si = c ? id : -1;
	}
	if (m->threads) {
		m->seekTo = t;
		m->seeking = true;
		pthread_create(&m->readT, NULL, readFile, m);
		if (m->v)
			pthread_create(&m->videoT, NULL, decodeVideo, m);
		if (m->sound)
			pthread_create(&m->audioT, NULL, decodeAudio, m);
		if (played)
			cl_play(m);
	}
}

bool cl_attach(cl_media *m, const char *path)
{
	AVFormatContext *f = NULL;
	AVPacket *p;
	AVCodecContext *c;
	int i;

	if (avformat_open_input(&f, path, NULL, NULL) < 0)
		return false;
	avformat_find_stream_info(f, NULL);
	i = av_find_best_stream(f, AVMEDIA_TYPE_SUBTITLE, -1, -1, NULL, 0);
	c = i >= 0 && textual(f->streams[i]->codecpar->codec_id) ? decoder(f, i, 1, 0, 0) : NULL;
	if (c) {
		p = av_packet_alloc();
		m->external = true;
		while (av_read_frame(f, p) >= 0) {
			if (p->stream_index == i)
				decodeCaption(m, c, f->streams[i], p);
			av_packet_unref(p);
		}
		av_packet_free(&p);
		avcodec_free_context(&c);
	}
	avformat_close_input(&f);
	return m->captionCount > 0;
}

const char *cl_caption(cl_media *m)
{
	double t = cl_time(m);

	m->captionNow[0] = 0;
	pthread_mutex_lock(&m->lock);
	for (int i = 0; i < m->captionCount; i++)
		if (m->captions[i].from <= t && t < m->captions[i].to)
			snprintf(m->captionNow + strlen(m->captionNow), sizeof(m->captionNow) - strlen(m->captionNow), "%s%s", m->captionNow[0] ? "\n" : "", m->captions[i].text);
	pthread_mutex_unlock(&m->lock);
	return m->captionNow[0] ? m->captionNow : NULL;
}

// ---- Standbild ----

// Fotos vom iPhone (HEIC) und viele AVIF bestehen aus Kacheln, jede ein eigener Strom
static AVFrame *tiled(AVFormatContext *f, const AVStreamGroup *group)
{
	const AVStreamGroupTileGrid *g = group->params.tile_grid;
	AVFrame *whole = av_frame_alloc(), *tile = av_frame_alloc();
	AVPacket *p = av_packet_alloc();
	AVCodecContext *c = NULL;
	unsigned done = 0;

	while (whole && tile && p && done < g->nb_tiles && av_read_frame(f, p) >= 0) {
		int n = -1;

		for (unsigned i = 0; i < g->nb_tiles && n < 0; i++)
			if (g->offsets[i].idx < group->nb_streams && group->streams[g->offsets[i].idx]->index == p->stream_index)
				n = (int)i;
		if (n >= 0 && (c || (c = decoder(f, p->stream_index, 0, 0, 0))) && avcodec_send_packet(c, p) >= 0 && avcodec_send_packet(c, NULL) >= 0
		    && avcodec_receive_frame(c, tile) >= 0) {
			const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(tile->format);

			if (!whole->buf[0]) {
				whole->format = tile->format;
				whole->width = g->coded_width;
				whole->height = g->coded_height;
				if (g->coded_width > 32768 || g->coded_height > 32768 || av_frame_get_buffer(whole, 0) < 0 || av_frame_copy_props(whole, tile) < 0)
					break;
			}
			for (unsigned i = n; i < g->nb_tiles; i++) {        // eine Kachel darf mehrmals vorkommen
				int x = g->offsets[i].horizontal, y = g->offsets[i].vertical;

				if (group->streams[g->offsets[i].idx]->index != p->stream_index || tile->format != whole->format)
					continue;
				done++;
				if (x < 0 || y < 0 || x >= whole->width || y >= whole->height)
					continue;
				for (int plane = 0; plane < 4 && tile->data[plane] && whole->data[plane]; plane++) {
					bool chroma = plane == 1 || plane == 2;
					int sx = chroma ? d->log2_chroma_w : 0, sy = chroma ? d->log2_chroma_h : 0, bytes = d->comp[plane < d->nb_components ? plane : 0].step;
					int w = FFMIN(tile->width, whole->width - x), h = FFMIN(tile->height, whole->height - y);

					av_image_copy_plane(whole->data[plane] + (ptrdiff_t)(y >> sy) * whole->linesize[plane] + (x >> sx) * bytes, whole->linesize[plane],
					                    tile->data[plane], tile->linesize[plane], AV_CEIL_RSHIFT(w, sx) * bytes, AV_CEIL_RSHIFT(h, sy));
				}
			}
			av_frame_unref(tile);
		}
		if (c)
			avcodec_flush_buffers(c);
		av_packet_unref(p);
	}
	avcodec_free_context(&c);
	av_packet_free(&p);
	av_frame_free(&tile);
	if (whole && whole->buf[0] && done) {
		whole->crop_left = g->horizontal_offset;
		whole->crop_top = g->vertical_offset;
		whole->crop_right = FFMAX(0, g->coded_width - g->horizontal_offset - g->width);
		whole->crop_bottom = FFMAX(0, g->coded_height - g->vertical_offset - g->height);
		av_frame_apply_cropping(whole, AV_FRAME_CROP_UNALIGNED);
	} else
		av_frame_free(&whole);
	return whole;
}

// ein Bild, das im Speicher liegt (Texturen in 3D-Dateien)
typedef struct { const uint8_t *data; size_t size, at; } memory;

static int readMemory(void *arg, uint8_t *to, int n)
{
	memory *m = arg;
	size_t left = m->size - m->at, k = (size_t)n < left ? (size_t)n : left;

	memcpy(to, m->data + m->at, k);
	m->at += k;
	return k ? (int)k : AVERROR_EOF;
}
static int64_t seekMemory(void *arg, int64_t offset, int whence)
{
	memory *m = arg;

	if (whence == AVSEEK_SIZE)
		return (int64_t)m->size;
	whence &= ~AVSEEK_FORCE;
	offset += whence == SEEK_CUR ? (int64_t)m->at : whence == SEEK_END ? (int64_t)m->size : 0;
	if (offset < 0 || offset > (int64_t)m->size)
		return AVERROR(EINVAL);
	return (int64_t)(m->at = (size_t)offset);
}

static uint8_t *still(const char *path, memory *mem, int max, int *outW, int *outH)
{
	AVFormatContext *f = NULL;
	AVIOContext *io = NULL;
	AVCodecContext *c = NULL;
	AVPacket *p = av_packet_alloc();
	AVFrame *frame = av_frame_alloc();
	const AVStreamGroup *grid = NULL;
	mill mill = { 0 };
	picture pic = { 0 };
	int i = -1, w, h;
	bool got = false;

	av_log_set_level(AV_LOG_FATAL);
	if (mem) {
		uint8_t *b = av_malloc(32768);

		if (!b || !(f = avformat_alloc_context()) || !(io = avio_alloc_context(b, 32768, 0, mem, readMemory, NULL, seekMemory))) {
			av_free(b);
			goto out;
		}
		f->pb = io;
	}
	if (avformat_open_input(&f, path, NULL, NULL) < 0 || avformat_find_stream_info(f, NULL) < 0)
		goto out;
	for (unsigned n = 0; n < f->nb_streams && i < 0; n++)
		if (f->streams[n]->disposition & AV_DISPOSITION_ATTACHED_PIC)
			i = n;
	for (unsigned n = 0; n < f->nb_stream_groups && !grid; n++)
		if (f->stream_groups[n]->type == AV_STREAM_GROUP_PARAMS_TILE_GRID && f->stream_groups[n]->params.tile_grid->nb_tiles)
			grid = f->stream_groups[n];
	if (grid) {
		AVFrame *whole = tiled(f, grid);

		if (whole) {
			turn t = turnOf(grid->params.tile_grid->coded_side_data, grid->params.tile_grid->nb_coded_side_data, whole);

			w = t.a ? whole->width : whole->height;
			h = t.a ? whole->height : whole->width;
			double k = fmin(1, max / (double)(w > h ? w : h));

			got = convert(&mill, whole, &pic, *outW = fmax(1, lrint(w * k)), *outH = fmax(1, lrint(h * k)), t);
			av_frame_free(&whole);
		}
		goto out;
	}
	if (i >= 0) {
		if ((c = decoder(f, i, 1, 0, max)) && avcodec_send_packet(c, &f->streams[i]->attached_pic) >= 0 && avcodec_send_packet(c, NULL) >= 0)
			got = avcodec_receive_frame(c, frame) >= 0;
	} else if ((i = av_find_best_stream(f, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0)) >= 0 && (c = decoder(f, i, 0, 0, max))) {
		// nicht der schwarze Anfang: ein Zehntel hinein, höchstens eine Minute
		if (f->duration > 2 * AV_TIME_BASE)
			av_seek_frame(f, -1, (f->start_time == AV_NOPTS_VALUE ? 0 : f->start_time) + FFMIN(f->duration / 10, 60LL * AV_TIME_BASE), AVSEEK_FLAG_BACKWARD);
		while (!got && av_read_frame(f, p) >= 0) {
			if (p->stream_index == i && avcodec_send_packet(c, p) >= 0)
				got = avcodec_receive_frame(c, frame) >= 0;
			av_packet_unref(p);
		}
		if (!got && avcodec_send_packet(c, NULL) >= 0)
			got = avcodec_receive_frame(c, frame) >= 0;
	}
	if (got) {
		const AVCodecParameters *par = f->streams[i]->codecpar;
		turn t = turnOf(par->coded_side_data, par->nb_coded_side_data, frame);

		shape(f->streams[i], frame->width, frame->height, t, &w, &h);
		double k = fmin(1, max / (double)(w > h ? w : h));

		got = convert(&mill, frame, &pic, *outW = fmax(1, lrint(w * k)), *outH = fmax(1, lrint(h * k)), t);
	}
out:
	if (!got) {
		free(pic.data);
		pic.data = NULL;
	}
	if (pic.data)                    // dicht gepackt zurückgeben
		for (int y = 1; y < *outH; y++)
			memmove(pic.data + (size_t)y * *outW * 4, pic.data + (size_t)y * pic.stride, *outW * 4);
	millFree(&mill);
	av_packet_free(&p);
	av_frame_free(&frame);
	avcodec_free_context(&c);
	avformat_close_input(&f);
	if (io) {
		av_freep(&io->buffer);
		avio_context_free(&io);
	}
	return pic.data;
}
uint8_t *cl_still(const char *path, int max, int *w, int *h) { return still(path, NULL, max, w, h); }
uint8_t *cl_still_data(const void *data, size_t size, int max, int *w, int *h) { return still(NULL, &(memory){ data, size, 0 }, max, w, h); }
