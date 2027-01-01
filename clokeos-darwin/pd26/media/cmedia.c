// cmedia.c - ClokeOS: Vorschaubilder und Angaben zu Mediendateien, in einem eigenen Prozess: eine kaputte Datei trifft nur ihn
//   cmedia thumb DATEI PUNKTE BILD.png     cmedia info DATEI     cmedia hash DATEI [BILDER]     cmedia play DATEI [SEKUNDEN]
//   cmedia thumbs      Vorschaubilder für viele: je Zeile "PUNKTE<Tab>DATEI", Antwort "image B H" mit den Bildpunkten (RGBA, dicht, Farben
//                      mit der Deckkraft malgenommen) oder "none"
//   cmedia hardware    prüfen, welche Codecs die Grafikkarte decodiert (hardware.c)
#include "clmedia.h"
#include "hardware.h"
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/imgutils.h>
#include <libavutil/md5.h>
#include <libavutil/mem.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

static void chunk(FILE *f, const char *type, const uint8_t *data, uint32_t n)
{
	uint8_t b[8] = { n >> 24, n >> 16, n >> 8, n, type[0], type[1], type[2], type[3] };
	uint32_t c = (uint32_t)crc32(crc32(0, b + 4, 4), data, n);

	fwrite(b, 1, 8, f);
	fwrite(data, 1, n, f);
	fwrite((uint8_t[]){ c >> 24, c >> 16, c >> 8, c }, 1, 4, f);
}

static int png(const char *path, const uint8_t *bgra, int w, int h)
{
	size_t row = (size_t)w * 4 + 1, n = row * h;
	uint8_t *raw = malloc(n), *z;
	uLongf zn = compressBound(n);
	FILE *f;
	char tmp[1100];

	for (int y = 0; y < h; y++) {
		uint8_t *to = raw + y * row;
		const uint8_t *s = bgra + (size_t)y * w * 4;

		*to++ = 0;
		for (int x = 0; x < w; x++, s += 4, to += 4)
			to[0] = s[2], to[1] = s[1], to[2] = s[0], to[3] = s[3];
	}
	z = malloc(zn);
	compress2(z, &zn, raw, n, 3);
	snprintf(tmp, sizeof(tmp), "%s.%d", path, getpid());    // fertig umbenennen: niemand liest ein halbes Bild
	if (!(f = fopen(tmp, "wb")))
		return 1;
	fwrite("\x89PNG\r\n\x1a\n", 1, 8, f);
	chunk(f, "IHDR", (uint8_t[]){ w >> 24, w >> 16, w >> 8, w, h >> 24, h >> 16, h >> 8, h, 8, 6, 0, 0, 0 }, 13);
	chunk(f, "IDAT", z, (uint32_t)zn);
	chunk(f, "IEND", NULL, 0);
	return fclose(f) || rename(tmp, path);
}

static void say(const char *key, const char *v, const char *end)
{
	printf("\"%s\": \"", key);
	for (; *v; v++)
		if (*v == '"' || *v == '\\')
			printf("\\%c", *v);
		else if ((uint8_t)*v >= 32)
			putchar(*v);
	printf("\"%s", end);
}

static int info(const char *path)
{
	char why[200] = "";
	cl_media *m = cl_open(path, why, sizeof(why));
	const struct cl_info *i;

	if (!m) {
		fprintf(stderr, "%s: %s\n", path, why);
		return 1;
	}
	i = cl_info(m);
	printf("{\"duration\": %.3f, \"width\": %d, \"height\": %d, \"fps\": %.3f, \"rate\": %d, \"channels\": %d, \"track\": %d, \"year\": %d, \"cover\": %s, ",
	       i->duration, i->width, i->height, i->fps, i->rate, i->channels, i->track, i->year, i->cover ? "true" : "false");
	say("title", i->title, ", ");
	say("artist", i->artist, ", ");
	say("album", i->album, ", ");
	say("video", i->vcodec, ", ");
	say("audio", i->acodec, ", ");
	say("container", i->container, ", ");
	say("hardware", i->hardware, ", ");     // leer = der Prozessor
	printf("\"hdr\": %s}\n", i->hdr ? "true" : "false");
	cl_close(m);
	return 0;
}

// wie "ffmpeg -map 0:v -f framemd5": MD5 jedes Bilds, zum Vergleich mit einem anderen Rechner
static int hash(const char *path, int max)
{
	AVFormatContext *f = NULL;
	AVCodecContext *c;
	AVPacket *p = av_packet_alloc();
	AVFrame *fr = av_frame_alloc();
	const AVCodec *d;
	uint8_t *buf = NULL, sum[16];
	int i, n = 0, r = 0;
	double t = now();

	if (avformat_open_input(&f, path, NULL, NULL) < 0 || avformat_find_stream_info(f, NULL) < 0 || (i = av_find_best_stream(f, AVMEDIA_TYPE_VIDEO, -1, -1, &d, 0)) < 0)
		return 1;
	c = avcodec_alloc_context3(d);
	c->thread_count = 0;
	avcodec_parameters_to_context(c, f->streams[i]->codecpar);
	avcodec_open2(c, d, NULL);
	while (n < max && r >= 0) {
		r = av_read_frame(f, p);
		if (r < 0 || p->stream_index == i)
			avcodec_send_packet(c, r < 0 ? NULL : p);
		av_packet_unref(p);
		while (n < max && avcodec_receive_frame(c, fr) >= 0) {
			int size = av_image_get_buffer_size(fr->format, fr->width, fr->height, 1);

			buf = realloc(buf, size);
			av_image_copy_to_buffer(buf, size, (const uint8_t *const *)fr->data, fr->linesize, fr->format, fr->width, fr->height, 1);
			av_md5_sum(sum, buf, size);
			for (int b = 0; b < 16; b++)
				printf("%02x", sum[b]);
			putchar('\n');
			n++;
		}
	}
	fprintf(stderr, "%d Bilder, %.1f/s\n", n, n / (now() - t));
	return 0;
}

static int play(const char *path, double seconds)
{
	char why[200] = "";
	cl_media *m = cl_open(path, why, sizeof(why));
	const uint8_t *px;
	int w, h, stride, shown = 0;
	double from = now(), said = 0, worst = 0;

	if (!m)
		return 1;
	cl_play(m);
	while (now() - from < seconds && !cl_ended(m)) {
		shown += cl_picture(m, &px, &w, &h, &stride);
		if (now() - said > 1) {
			const char *c = cl_caption(m);

			printf("%.2f s: Zeit %.3f, %d Bilder%s%s\n", now() - from, cl_time(m), shown, c ? ", Text: " : "", c ? c : "");
			said = now();
		}
		usleep(4000);
	}
	printf("Ende bei %.3f nach %.3f s, %d Bilder\n", cl_time(m), now() - from, shown);
	cl_seek(m, 1.5);
	for (from = now(); now() - from < 3 && !cl_picture(m, &px, &w, &h, &stride); usleep(2000))
		;
	worst = now() - from;
	printf("Sprung auf 1.5: Zeit %.3f, Bild nach %.0f ms\n", cl_time(m), worst * 1000);
	cl_close(m);
	return 0;
}

static int thumbs(void)
{
	char *line = NULL, *path;
	size_t room = 0;
	ssize_t n;

	while ((n = getline(&line, &room, stdin)) > 0) {
		int w, h, max = atoi(line);
		uint8_t *px;

		if (line[n - 1] == '\n')
			line[n - 1] = 0;
		if (!(path = strchr(line, '\t')) || max < 16 || max > 16384)
			return 64;
		alarm(20);              // hängt eine Datei, endet der Prozess; der Aufrufer startet einen neuen
		px = cl_still(path + 1, max, &w, &h);
		alarm(0);
		if (px) {
			for (uint8_t *p = px, *end = px + (size_t)w * h * 4; p < end; p += 4) {
				unsigned a = p[3], r = p[2], g = p[1], b = p[0];

				p[0] = a == 255 ? r : (r * a + 127) / 255;
				p[1] = a == 255 ? g : (g * a + 127) / 255;
				p[2] = a == 255 ? b : (b * a + 127) / 255;
			}
			printf("image %d %d\n", w, h);
			fwrite(px, 4, (size_t)w * h, stdout);
			free(px);
		} else
			printf("none\n");
		if (fflush(stdout))
			break;
	}
	return 0;
}

// was für eine Disc das ist, für macsys/discs.c: "dvd<Tab>Name"
static int disc(const char *path)
{
	static const char *const kinds[] = { "data", "cd", "dvd", "bluray", "hddvd" };
	void *lib = dlopen("/Library/ClokeOS/Media/libcldisc.dylib", RTLD_LAZY);
	int (*kindOf)(char *, char *, int) = lib ? (int (*)(char *, char *, int))dlsym(lib, "disc_kind") : NULL;
	char copy[1024], name[256] = "";
	int kind;

	if (!kindOf)
		return 1;
	alarm(120);
	snprintf(copy, sizeof(copy), "%s", path);
	kind = kindOf(copy, name, sizeof(name));
	printf("%s\t%s\n", kinds[kind > 0 && kind < 5 ? kind : 0], name);
	return 0;
}

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "thumbs")) {
		nice(10);
		return thumbs();
	}
	if (argc == 2 && !strcmp(argv[1], "hardware"))
		return cl_hardware_test(true);
	if (argc == 5 && !strcmp(argv[1], "thumb")) {
		int w, h;
		uint8_t *px;

		nice(10);
		alarm(20);
		px = cl_still(argv[2], atoi(argv[3]), &w, &h);
		return px ? png(argv[4], px, w, h) : 1;
	}
	if (argc == 3 && !strcmp(argv[1], "disc"))
		return disc(argv[2]);
	if (argc >= 3 && !strcmp(argv[1], "info"))
		return info(argv[2]);
	if (argc >= 3 && !strcmp(argv[1], "hash"))
		return hash(argv[2], argc > 3 ? atoi(argv[3]) : 1 << 30);
	if (argc >= 3 && !strcmp(argv[1], "play"))
		return play(argv[2], argc > 3 ? atof(argv[3]) : 1e9);
	fprintf(stderr, "cmedia thumb DATEI PUNKTE BILD.png | info DATEI | hash DATEI [BILDER] | play DATEI [SEKUNDEN] | disc DATEI | thumbs | hardware\n");
	return 64;
}
