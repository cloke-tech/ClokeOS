// clmedia.c - ClokeOS: siehe clmedia.h
//
// Vier Fäden: einer liest die Datei, einer decodiert das Bild und bringt es gleich auf die Größe, in der es gezeichnet wird, einer
// decodiert den Ton in einen Ring, und das Tonsystem holt ihn dort ab. Die Uhr ist der Ton, der gerade zu hören ist (mit der Verzögerung
// des Ausgangs, bei Bluetooth über 100 ms), ohne Ton die Uhr des Rechners. Jeder Sprung erhöht "serial"; was älter ist, wird verworfen.
//
// Die Grafikkarte decodiert nur, was "cmedia hardware" auf diesem Rechner geprüft hat (hardware.c); sonst rechnet die CPU.
#include "clmedia.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <libavcodec/avcodec.h>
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
#include <time.h>
#include "hardware.h"
#include "tone.h"

#define RATE 48000
#define RING RATE           // eine Sekunde
#define SHOWN 4             // fertige Bilder auf Vorrat
#define FULL (32 << 20)     // so viele Bytes werden höchstens vorausgelesen

typedef struct node { AVPacket *p; int serial; struct node *next; } node;
typedef struct { node *head, *tail; int count; int64_t bytes; } queue;
typedef struct { uint8_t *data; int w, h, stride; double at; int serial; bool glow; } picture;
typedef struct { double from, to; char *text; } caption;
typedef struct { int a, b, c, d; } turn;    // wie das Bild gedreht wird: Quelle x = a X + b Y, y = c X + d Y

struct cl_media {
	AVFormatContext *f;
	int vi, ai, si;
	AVCodecContext *v, *a, *s;
	struct cl_info info;
	pthread_mutex_t lock;
	pthread_cond_t wake;
	pthread_t readT, videoT, audioT;
	bool threads, stop, eof, vdone, adone, playing, ended, seeking, first;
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
};

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

static void put(cl_media *m, queue *q, AVPacket *p)
{
	node *n = calloc(1, sizeof(*n));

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
}

static bool get(queue *q, AVPacket **p, int *serial)
{
	node *n = q->head;

	if (!n)
		return false;
	if (!(q->head = n->next))
		q->tail = NULL;
	q->count--;
	q->bytes -= n->p ? n->p->size : 0;
	*p = n->p;
	*serial = n->serial;
	free(n);
	return true;
}

static void clear(queue *q)
{
	AVPacket *p;
	int s;

	while (get(q, &p, &s))
		av_packet_free(&p);
}

// mit gehaltenem lock
static double timeNow(cl_media *m)
{
	double t = now();

	if (m->seeking)
		return m->seekTo;
	if (m->a && !m->adone) {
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
	m->clockAt = m->a && !m->adone ? 0 : now();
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
				put(m, &m->vq, NULL);
			if (m->a)
				put(m, &m->aq, NULL);
		} else if (m->seeking || (p->stream_index != m->vi && p->stream_index != m->ai)) {
			av_packet_free(&p);
		} else {
			put(m, p->stream_index == m->vi ? &m->vq : &m->aq, p);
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

static AVCodecContext *decoder(AVFormatContext *f, int i, int threads, int way, int small);

// Die Grafikkarte kann diesen Film nicht oder nicht mehr: an derselben Stelle auf der CPU weiter
static void withoutCard(cl_media *m)
{
	AVCodecContext *c = decoder(m->f, m->vi, 0, CL_CPU, 0);

	pthread_mutex_lock(&m->lock);
	m->way = CL_CPU;
	m->info.hardware[0] = 0;
	if (c) {
		avcodec_free_context(&m->v);
		m->v = c;
		if (!m->seeking) {
			m->seekTo = timeNow(m);
			m->seeking = true;
		}
		pthread_cond_broadcast(&m->wake);
	}
	pthread_mutex_unlock(&m->lock);
}

static void *decodeVideo(void *arg)
{
	cl_media *m = arg;
	AVStream *st = m->f->streams[m->vi];
	AVFrame *f = av_frame_alloc();
	mill mill = { 0 };
	double start = m->f->start_time == AV_NOPTS_VALUE ? 0 : m->f->start_time / (double)AV_TIME_BASE;
	int serial = 0, skipped = 0;

	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		AVPacket *p;
		int s;

		if (!get(&m->vq, &p, &s)) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		pthread_cond_broadcast(&m->wake);
		pthread_mutex_unlock(&m->lock);
		if (s != serial) {
			avcodec_flush_buffers(m->v);
			serial = s;
		}
		int r = avcodec_send_packet(m->v, p);
		bool last = !p, failed = r < 0 && r != AVERROR(EAGAIN) && r != AVERROR_EOF;

		av_packet_free(&p);
		while (r >= 0 || r == AVERROR(EAGAIN) || last) {
			if ((r = avcodec_receive_frame(m->v, f)) < 0) {
				failed |= r != AVERROR(EAGAIN) && r != AVERROR_EOF;
				break;
			}
			if (m->way && (failed |= f->format != cl_way_format(m->way)))
				break;
			double at = (f->best_effort_timestamp == AV_NOPTS_VALUE ? 0 : f->best_effort_timestamp * av_q2d(st->time_base)) - start;

			pthread_mutex_lock(&m->lock);
			while (!m->stop && serial == m->serial && !m->seeking && m->count == SHOWN)
				pthread_cond_wait(&m->wake, &m->lock);
			// vor dem Ziel eines Sprungs oder längst vorbei: nicht erst umrechnen, aber jedes achte doch zeigen
			bool drop = m->stop || serial != m->serial || m->seeking || at < m->exact - 0.5 / fmax(m->info.fps, 1)
			         || (m->playing && !m->first && at < timeNow(m) - 0.08 && ++skipped % 8);
			int slot = (m->head + m->count) % SHOWN, w = m->wantW ? m->wantW : m->info.width, h = m->wantH ? m->wantH : m->info.height;

			mill.bright = m->room;
			pthread_mutex_unlock(&m->lock);
			if (drop)
				;
			else if (!convert(&mill, f, &m->shown[slot], w, h, m->turn))
				failed = true;
			else {
				pthread_mutex_lock(&m->lock);
				if (serial == m->serial && !m->seeking) {
					m->shown[slot].at = at;
					m->shown[slot].serial = serial;
					m->count++;
				}
				pthread_mutex_unlock(&m->lock);
			}
			av_frame_unref(f);
		}
		av_frame_unref(f);
		if (failed && m->way)
			withoutCard(m);
		pthread_mutex_lock(&m->lock);
		if (last && serial == m->serial && !m->seeking)
			m->vdone = true;
	}
	pthread_mutex_unlock(&m->lock);
	millFree(&mill);
	av_frame_free(&f);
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
	pthread_mutex_unlock(&m->lock);
	memset(to + 2 * n, 0, (frames - n) * 2 * sizeof(float));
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

static void *decodeAudio(void *arg)
{
	cl_media *m = arg;
	AVFrame *f = av_frame_alloc();
	struct SwrContext *swr = NULL;
	AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO, layout = { 0 };
	int serial = 0, rate = 0, format = -1, room = 0;
	float *buffer = NULL;
	double start = m->f->start_time == AV_NOPTS_VALUE ? 0 : m->f->start_time / (double)AV_TIME_BASE;

	pthread_mutex_lock(&m->lock);
	while (!m->stop) {
		AVPacket *p;
		int s;

		if (!get(&m->aq, &p, &s)) {
			pthread_cond_wait(&m->wake, &m->lock);
			continue;
		}
		pthread_cond_broadcast(&m->wake);
		pthread_mutex_unlock(&m->lock);
		if (s != serial) {
			avcodec_flush_buffers(m->a);
			swr_free(&swr);
			serial = s;
		}
		AVRational base = p ? m->f->streams[p->stream_index]->time_base : (AVRational){ 1, 1 };
		int r = avcodec_send_packet(m->a, p);
		bool last = !p;

		if (p)
			m->a->pkt_timebase = base;
		av_packet_free(&p);
		while (r >= 0 || r == AVERROR(EAGAIN) || last) {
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
			if (at < 0)
				at = m->writtenAt;
			if (at < m->exact)       // der Sprung zielt mitten hinein
				off = fmin(n, (m->exact - at) * RATE);
			while (off < n && !m->stop && serial == m->serial && !m->seeking) {
				uint64_t space = RING - (m->written - m->taken);

				if (!space) {
					pthread_cond_wait(&m->wake, &m->lock);
					continue;
				}
				m->ring[m->written % RING * 2] = buffer[2 * off];
				m->ring[m->written % RING * 2 + 1] = buffer[2 * off + 1];
				m->written++;
				m->writtenAt = at + ++off / (double)RATE;
			}
			pthread_mutex_unlock(&m->lock);
			av_frame_unref(f);
		}
		pthread_mutex_lock(&m->lock);
		while (last && !m->stop && serial == m->serial && !m->seeking && m->written != m->taken)
			pthread_cond_wait(&m->wake, &m->lock);
		if (last && !m->stop && serial == m->serial && !m->seeking) {
			// der Ton ist zu Ende, das Bild geht vielleicht weiter: ab hier läuft die Uhr des Rechners
			double t = m->writtenAt;

			m->adone = true;
			setClock(m, t);
		}
	}
	pthread_mutex_unlock(&m->lock);
	swr_free(&swr);
	free(buffer);
	av_frame_free(&f);
	return NULL;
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
static AVCodecContext *decoder(AVFormatContext *f, int i, int threads, int way, int small)
{
	const AVCodecParameters *par = i < 0 ? NULL : f->streams[i]->codecpar;
	const AVCodec *c = par ? cl_way_decoder(way, par->codec_id) : NULL;
	AVCodecContext *x = c ? avcodec_alloc_context3(c) : NULL;

	if (!x)
		return NULL;
	x->pkt_timebase = f->streams[i]->time_base;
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

cl_media *cl_open(const char *path, char *error, int size)
{
	cl_media *m = calloc(1, sizeof(*m));
	int r;
	char buf[24];

	av_log_set_level(AV_LOG_FATAL);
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
	if (m->a && !openOutput(m)) {   // kein Tonausgang: das Bild läuft trotzdem
		avcodec_free_context(&m->a);
		m->ai = -1;
	}
	setClock(m, 0);
	m->clockAt = 0;
	pthread_create(&m->readT, NULL, readFile, m);
	if (m->v)
		pthread_create(&m->videoT, NULL, decodeVideo, m);
	if (m->a)
		pthread_create(&m->audioT, NULL, decodeAudio, m);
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
	if (m->threads) {
		pthread_join(m->readT, NULL);
		if (m->videoT)
			pthread_join(m->videoT, NULL);
		if (m->audioT)
			pthread_join(m->audioT, NULL);
	}
	clear(&m->vq);
	clear(&m->aq);
	dropCaptions(m);
	free(m->captions);
	for (int i = 0; i < SHOWN; i++)
		free(m->shown[i].data);
	free(m->now.data);
	free(m->ring);
	avcodec_free_context(&m->v);
	avcodec_free_context(&m->a);
	avcodec_free_context(&m->s);
	avformat_close_input(&m->f);
	free(m);
}

void cl_play(cl_media *m)
{
	double at;

	start(m);
	if (m->ended || (m->info.duration > 0 && cl_time(m) >= m->info.duration - 0.05))
		cl_seek(m, 0);
	if (m->a)
		at = outputLatency();
	pthread_mutex_lock(&m->lock);
	if (m->a)
		m->latency = at;
	m->playing = true;
	m->clockAt = m->a && !m->adone ? 0 : now();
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
		m->clockPts = m->a && !m->adone ? t + m->latency : t;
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
	if (m->v || m->a)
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
	pthread_mutex_unlock(&m->lock);
	*pixels = m->now.data;
	*w = m->now.w;
	*h = m->now.h;
	*stride = m->now.stride;
	return fresh;
}

int cl_tracks(cl_media *m, int kind, struct cl_track *out, int max)
{
	int n = 0;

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
		if (m->a)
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
		if (m->a)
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
