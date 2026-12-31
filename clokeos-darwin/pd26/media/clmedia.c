// clmedia.c - ClokeOS: siehe clmedia.h
//
// Vier Fäden: einer liest die Datei, einer decodiert das Bild und bringt es gleich auf die Größe, in der es gezeichnet wird, einer
// decodiert den Ton in einen Ring, und das Tonsystem holt ihn dort ab. Die Uhr ist der Ton, der gerade zu hören ist (mit der Verzögerung
// des Ausgangs, bei Bluetooth über 100 ms), ohne Ton die Uhr des Rechners. Jeder Sprung erhöht "serial"; was älter ist, wird verworfen.
#include "clmedia.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/imgutils.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
#include <math.h>
#include <pthread.h>
#include <time.h>

#define RATE 48000
#define RING RATE           // eine Sekunde
#define SHOWN 4             // fertige Bilder auf Vorrat
#define FULL (32 << 20)     // so viele Bytes werden höchstens vorausgelesen

typedef struct node { AVPacket *p; int serial; struct node *next; } node;
typedef struct { node *head, *tail; int count; int64_t bytes; } queue;
typedef struct { uint8_t *data; int w, h, stride; double at; int serial; } picture;
typedef struct { double from, to; char *text; } caption;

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

static struct SwsContext *scaler(struct SwsContext *old, const AVFrame *f, int w, int h)
{
	struct SwsContext *s = sws_getCachedContext(old, f->width, f->height, f->format, w, h, AV_PIX_FMT_BGRA,
	                                            w * 2 < f->width ? SWS_AREA : SWS_BILINEAR, NULL, NULL, NULL);
	int space = f->colorspace == AVCOL_SPC_UNSPECIFIED ? (f->height > 576 ? SWS_CS_ITU709 : SWS_CS_ITU601)
	          : f->colorspace == AVCOL_SPC_BT2020_NCL ? SWS_CS_BT2020 : f->colorspace == AVCOL_SPC_BT709 ? SWS_CS_ITU709 : SWS_CS_ITU601;

	if (s)
		sws_setColorspaceDetails(s, sws_getCoefficients(space), f->color_range == AVCOL_RANGE_JPEG, sws_getCoefficients(space), 1, 0, 1 << 16, 1 << 16);
	return s;
}

static void convert(struct SwsContext **sws, const AVFrame *f, picture *p, int w, int h)
{
	if (p->w != w || p->h != h || !p->data) {
		free(p->data);
		p->w = w;
		p->h = h;
		p->stride = (w * 4 + 63) & ~63;
		posix_memalign((void **)&p->data, 64, (size_t)p->stride * h + 64);
	}
	*sws = scaler(*sws, f, w, h);
	if (*sws)
		sws_scale(*sws, (const uint8_t *const *)f->data, f->linesize, 0, f->height, (uint8_t *[]){ p->data }, (int[]){ p->stride });
}

static void *decodeVideo(void *arg)
{
	cl_media *m = arg;
	AVStream *st = m->f->streams[m->vi];
	AVFrame *f = av_frame_alloc();
	struct SwsContext *sws = NULL;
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
		bool last = !p;

		av_packet_free(&p);
		while (r >= 0 || r == AVERROR(EAGAIN) || last) {
			if ((r = avcodec_receive_frame(m->v, f)) < 0)
				break;
			double at = (f->best_effort_timestamp == AV_NOPTS_VALUE ? 0 : f->best_effort_timestamp * av_q2d(st->time_base)) - start;

			pthread_mutex_lock(&m->lock);
			while (!m->stop && serial == m->serial && !m->seeking && m->count == SHOWN)
				pthread_cond_wait(&m->wake, &m->lock);
			// vor dem Ziel eines Sprungs oder längst vorbei: nicht erst umrechnen, aber jedes achte doch zeigen
			bool drop = m->stop || serial != m->serial || m->seeking || at < m->exact - 0.5 / fmax(m->info.fps, 1)
			         || (m->playing && !m->first && at < timeNow(m) - 0.08 && ++skipped % 8);
			int slot = (m->head + m->count) % SHOWN, w = m->wantW ? m->wantW : m->info.width, h = m->wantH ? m->wantH : m->info.height;

			pthread_mutex_unlock(&m->lock);
			if (!drop) {
				convert(&sws, f, &m->shown[slot], w, h);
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
		pthread_mutex_lock(&m->lock);
		if (last && serial == m->serial)
			m->vdone = true;
	}
	pthread_mutex_unlock(&m->lock);
	sws_freeContext(sws);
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

static AVCodecContext *decoder(AVFormatContext *f, int i, int threads)
{
	const AVCodec *c = i < 0 ? NULL : avcodec_find_decoder(f->streams[i]->codecpar->codec_id);
	AVCodecContext *x = c ? avcodec_alloc_context3(c) : NULL;

	if (!x)
		return NULL;
	x->thread_count = threads;
	x->pkt_timebase = f->streams[i]->time_base;
	if (avcodec_parameters_to_context(x, f->streams[i]->codecpar) < 0 || avcodec_open2(x, c, NULL) < 0)
		avcodec_free_context(&x);
	return x;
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

static void shape(const AVStream *st, int w, int h, int *outW, int *outH)
{
	AVRational r = st->sample_aspect_ratio.num ? st->sample_aspect_ratio : st->codecpar->sample_aspect_ratio;

	*outW = r.num > 0 && r.den > 0 ? (int)lrint(w * av_q2d(r)) : w;
	*outH = h;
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
	m->v = decoder(m->f, m->vi, 0);
	m->a = decoder(m->f, m->ai, 1);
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

		shape(st, m->v->width, m->v->height, &m->info.width, &m->info.height);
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
	AVCodecContext *c = id < 0 ? NULL : decoder(m->f, id, 1);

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
	c = i >= 0 && textual(f->streams[i]->codecpar->codec_id) ? decoder(f, i, 1) : NULL;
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

uint8_t *cl_still(const char *path, int max, int *outW, int *outH)
{
	AVFormatContext *f = NULL;
	AVCodecContext *c = NULL;
	AVPacket *p = av_packet_alloc();
	AVFrame *frame = av_frame_alloc();
	struct SwsContext *sws = NULL;
	picture pic = { 0 };
	int i = -1, w, h;
	bool got = false;

	av_log_set_level(AV_LOG_FATAL);
	if (avformat_open_input(&f, path, NULL, NULL) < 0 || avformat_find_stream_info(f, NULL) < 0)
		goto out;
	for (unsigned n = 0; n < f->nb_streams && i < 0; n++)
		if (f->streams[n]->disposition & AV_DISPOSITION_ATTACHED_PIC)
			i = n;
	if (i >= 0) {
		if ((c = decoder(f, i, 1)) && avcodec_send_packet(c, &f->streams[i]->attached_pic) >= 0 && avcodec_send_packet(c, NULL) >= 0)
			got = avcodec_receive_frame(c, frame) >= 0;
	} else if ((i = av_find_best_stream(f, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0)) >= 0 && (c = decoder(f, i, 0))) {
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
		shape(f->streams[i], frame->width, frame->height, &w, &h);
		double k = fmin(1, max / (double)(w > h ? w : h));

		convert(&sws, frame, &pic, *outW = fmax(1, lrint(w * k)), *outH = fmax(1, lrint(h * k)));
		if (pic.data)            // dicht gepackt zurückgeben
			for (int y = 1; y < *outH; y++)
				memmove(pic.data + (size_t)y * *outW * 4, pic.data + (size_t)y * pic.stride, *outW * 4);
	}
out:
	sws_freeContext(sws);
	av_packet_free(&p);
	av_frame_free(&frame);
	avcodec_free_context(&c);
	avformat_close_input(&f);
	return pic.data;
}
