// flow.c - ClokeOS: aus den Datenströmen einer Disc ganze Bilder und Tonblöcke machen, siehe disc.h
#include "disc.h"
#include <libavutil/intreadwrite.h>
#include <math.h>
#include <string.h>

void feed_init(disc_feed *f, const struct disc_host *h)
{
	memset(f, 0, sizeof(*f));
	f->h = h;
	f->skip = -1;
	f->last = AV_NOPTS_VALUE;
}

static void end(disc_flow *w)
{
	av_parser_close(w->parser);
	avcodec_free_context(&w->hull);
	w->parser = NULL;
	w->size = 0;
	w->pts = w->dts = AV_NOPTS_VALUE;
}

void feed_free(disc_feed *f)
{
	for (int i = 0; i < DISC_FLOWS; i++) {
		end(&f->flow[i]);
		avcodec_parameters_free(&f->flow[i].par);
		av_freep(&f->flow[i].whole);
	}
}

static void begin(disc_flow *w)
{
	end(w);
	if (w->codec == AV_CODEC_ID_NONE)
		return;
	w->hull = avcodec_alloc_context3(NULL);
	w->hull->codec_id = w->codec;
	w->hull->codec_type = avcodec_get_type(w->codec);
	// Pulse-Code-Ton und Untertitel kommen schon in ganzen Stücken
	if (w->codec != AV_CODEC_ID_PCM_DVD && w->codec != AV_CODEC_ID_PCM_BLURAY && w->codec != AV_CODEC_ID_PCM_S16LE && w->codec != AV_CODEC_ID_HDMV_PGS_SUBTITLE)
		w->parser = av_parser_init(w->codec);
}

void feed_reset(disc_feed *f, int flow)
{
	for (int i = 0; i < DISC_FLOWS; i++)
		if (flow < 0 || flow == i)
			begin(&f->flow[i]);
	if (flow < 0)
		f->last = AV_NOPTS_VALUE;
}

void feed_codec(disc_feed *f, int flow, enum AVCodecID codec)
{
	disc_flow *w = &f->flow[flow];

	if (w->codec == codec)
		return;
	w->codec = codec;
	avcodec_parameters_free(&w->par);
	begin(w);
}

// VC-1 beginnt mit einem Kopf, ohne den der Decoder nicht aufgeht: alles vor dem ersten Bild (Startcode 0x0d)
static int head(const uint8_t *p, int size)
{
	bool sequence = false;

	for (int i = 0; i + 4 <= size; i++)
		if (!p[i] && !p[i + 1] && p[i + 2] == 1) {
			sequence |= p[i + 3] == 0x0f;
			if (p[i + 3] == 0x0d)
				return sequence ? i : 0;
		}
	return 0;
}

static bool same(const AVCodecParameters *a, const AVCodecParameters *b)
{
	return a && a->codec_id == b->codec_id && a->width == b->width && a->height == b->height && a->sample_rate == b->sample_rate && !av_cmp_q(a->sample_aspect_ratio, b->sample_aspect_ratio)
	    && a->ch_layout.nb_channels == b->ch_layout.nb_channels && a->extradata_size == b->extradata_size
	    && (!a->extradata_size || !memcmp(a->extradata, b->extradata, a->extradata_size));
}

static bool announce(disc_feed *f, int flow, const uint8_t *data, int size)
{
	disc_flow *w = &f->flow[flow];
	AVCodecParameters *p = avcodec_parameters_alloc();
	int n;

	avcodec_parameters_from_context(p, w->hull);
	p->codec_id = w->codec;
	p->codec_type = avcodec_get_type(w->codec);
	if (w->parser && p->codec_type == AVMEDIA_TYPE_VIDEO && w->parser->width > 0) {
		p->width = w->parser->width;
		p->height = w->parser->height;
		p->format = w->parser->format;
	}
	if (w->sar.num)
		p->sample_aspect_ratio = w->sar;
	if (w->rate) {
		p->sample_rate = w->rate;
		av_channel_layout_default(&p->ch_layout, w->channels);
	}
	if (w->codec == AV_CODEC_ID_VC1) {
		if (!(n = head(data, size))) {
			bool known = w->par != NULL;     // der Kopf steht nur vor manchen Bildern

			avcodec_parameters_free(&p);
			return known;
		}
		p->extradata = av_mallocz(n + AV_INPUT_BUFFER_PADDING_SIZE);
		memcpy(p->extradata, data, n);
		p->extradata_size = n;
	}
	if (same(w->par, p)) {
		avcodec_parameters_free(&p);
		return true;
	}
	avcodec_parameters_free(&w->par);
	w->par = p;
	f->h->stream(f->h->m, flow, p, w->fps > 0 ? w->fps : w->hull->framerate.num ? av_q2d(w->hull->framerate) : 0);
	return true;
}

static int64_t place(disc_feed *f, int64_t t)
{
	return t == AV_NOPTS_VALUE ? t : llrint((t / 90000.0 + f->offset) * 1e6);
}

static void give(disc_feed *f, int flow, const uint8_t *data, int size, int64_t pts, int64_t dts, bool key)
{
	disc_flow *w = &f->flow[flow];
	double t = pts == AV_NOPTS_VALUE ? -1 : pts / 90000.0;
	AVPacket *p;

	if (size <= 0 || !announce(f, flow, data, size) || !(p = av_packet_alloc()))
		return;
	if (av_new_packet(p, size) < 0) {
		av_packet_free(&p);
		return;
	}
	memcpy(p->data, data, size);
	p->pts = place(f, pts);
	p->dts = place(f, dts);
	if (key)
		p->flags |= AV_PKT_FLAG_KEY;
	// was nur mitläuft, damit die Bilder am Anfang des Clips vollständig sind, wird decodiert und nicht gezeigt
	if (t >= 0 && (t < f->skip - 0.001 || (f->until > 0 && t >= f->until - 0.001))) {
		if (flow != DISC_VIDEO) {
			av_packet_free(&p);
			return;
		}
		p->flags |= AV_PKT_FLAG_DISCARD;
	}
	w->open = true;
	f->h->packet(f->h->m, flow, p);
}

void feed_data(disc_feed *f, int flow, const uint8_t *data, int size, int64_t pts, int64_t dts)
{
	disc_flow *w = &f->flow[flow];

	if (w->codec == AV_CODEC_ID_NONE || size <= 0)
		return;
	if (!w->hull)
		begin(w);
	if (dts == AV_NOPTS_VALUE)
		dts = pts;
	if (!w->parser) {
		give(f, flow, data, size, pts, dts, true);
		return;
	}
	// Der Parser liest über das Ende hinaus: mit Rand kopieren
	av_fast_padded_malloc(&w->whole, (unsigned *)&w->room, size);
	if (!w->whole)
		return;
	memcpy(w->whole, data, size);
	for (const uint8_t *p = w->whole, *stuck = NULL; size > 0;) {
		uint8_t *out = NULL;
		int n = 0, used = av_parser_parse2(w->parser, w->hull, &out, &n, p, size, pts, dts, 0);

		pts = dts = AV_NOPTS_VALUE;
		if (used < 0)
			return;
		p += used;
		size -= used;
		if (n > 0) {
			give(f, flow, out, n, w->parser->pts, w->parser->dts, w->parser->key_frame == 1 || w->parser->pict_type == AV_PICTURE_TYPE_I);
			// Nach "Ende der Folge" kommt vielleicht lange nichts mehr: der Decoder soll das Bild jetzt herausgeben
			if (flow == DISC_VIDEO && w->codec == AV_CODEC_ID_MPEG2VIDEO && n > 4 && AV_RB32(out + n - 4) == 0x1b7)
				give(f, flow, out + n - 4, 4, AV_NOPTS_VALUE, AV_NOPTS_VALUE, false);
		} else if (used == 0) {         // TrueHD: "hier fängt es an", das Stück selbst will er noch einmal sehen
			if (stuck == p)
				return;
			stuck = p;
		}
	}
}

void feed_flush(disc_feed *f)
{
	for (int i = 0; i < DISC_FLOWS; i++) {
		disc_flow *w = &f->flow[i];
		uint8_t *out = NULL;
		int n = 0;

		if (!w->parser)
			continue;
		av_parser_parse2(w->parser, w->hull, &out, &n, NULL, 0, AV_NOPTS_VALUE, AV_NOPTS_VALUE, 0);
		if (n > 0)
			give(f, i, out, n, w->parser->pts, w->parser->dts, w->parser->key_frame == 1);
		begin(w);
	}
}

static int64_t stamp(const uint8_t *p)
{
	return (int64_t)(p[0] & 0x0e) << 29 | (AV_RB16(p + 1) >> 1) << 15 | AV_RB16(p + 3) >> 1;
}

void ps_block(const uint8_t *b, int size, void (*pes)(void *arg, int id, const uint8_t *data, int size, int64_t pts, int64_t dts), void *arg)
{
	int at = 0;

	if (size >= 14 && AV_RB32(b) == 0x1ba)
		at = 14 + (b[13] & 7);
	while (at + 6 <= size && !b[at] && !b[at + 1] && b[at + 2] == 1) {
		int id = b[at + 3], len = AV_RB16(b + at + 4), end = at + 6 + len, from = at + 6;
		int64_t pts = AV_NOPTS_VALUE, dts = AV_NOPTS_VALUE;

		if (id == 0xb9)
			return;
		if (end > size)
			end = size;
		at = end;
		if (id == 0xbb || id == 0xbe)           // Systemkopf, Füllung
			continue;
		if (id == 0xbf) {
			pes(arg, id, b + from, end - from, pts, dts);
			continue;
		}
		if (from + 3 > end || (b[from] & 0xc0) != 0x80)
			continue;
		int flags = b[from + 1], data = from + 3 + b[from + 2], sub = -1, x = from + 3;

		if (data > end)
			continue;
		if (flags & 0x80 && x + 5 <= data) {
			pts = dts = stamp(b + x);
			x += 5;
			if (flags & 0x40 && x + 5 <= data) {
				dts = stamp(b + x);
				x += 5;
			}
		}
		if (flags & 1 && x < data) {            // Erweiterung: der Unterstrom von 0xfd steht darin
			x += (flags & 0x20 ? 6 : 0) + (flags & 0x10 ? 3 : 0) + (flags & 8 ? 1 : 0) + (flags & 4 ? 1 : 0) + (flags & 2 ? 2 : 0);
			if (x < data) {
				int e = b[x++];

				x += (e & 0x80 ? 16 : 0) + (e & 0x40 ? 1 + (x < data ? b[x] : 0) : 0) + (e & 0x20 ? 2 : 0) + (e & 0x10 ? 2 : 0);
				if (e & 1 && x + 1 < data)
					sub = b[x + 1] & 0x80 ? -1 : b[x + 1];
			}
		}
		if (id == 0xbd && data < end)
			pes(arg, id | b[data] << 8, b + data + 1, end - data - 1, pts, dts);
		else if (id == 0xfd)
			pes(arg, id | (sub & 0xff) << 8, b + data, end - data, pts, dts);
		else
			pes(arg, id, b + data, end - data, pts, dts);
	}
}
