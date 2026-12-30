// hardware.c - ClokeOS: siehe hardware.h
//
// Welche Codecs eine Karte kann, sagt der Treiber; ob das Bild stimmt, zeigt erst ein Versuch. "cmedia hardware" decodiert je Codec einen
// kleinen Film (test/, 320 x 240) auf der CPU und auf jedem Weg und vergleicht. Das Ergebnis gilt für diesen Kernel und diese Treiber.
#include "hardware.h"
#include <fcntl.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vulkan.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <pthread.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#define HOME "/Library/ClokeOS/Media"

extern char **environ;

static const struct { enum AVHWDeviceType type; enum AVPixelFormat format; const char *name; } ways[CL_WAYS] = {
	[CL_CPU] = { AV_HWDEVICE_TYPE_NONE, AV_PIX_FMT_NONE, "" },
	[CL_VULKAN] = { AV_HWDEVICE_TYPE_VULKAN, AV_PIX_FMT_VULKAN, "Vulkan" },
	[CL_VIDEOTOOLBOX] = { AV_HWDEVICE_TYPE_VIDEOTOOLBOX, AV_PIX_FMT_VIDEOTOOLBOX, "VideoToolbox" },
};
static const struct { enum AVCodecID id; const char *film; } codecs[] = {
	{ AV_CODEC_ID_H264, "h264.mp4" }, { AV_CODEC_ID_HEVC, "hevc.mp4" }, { AV_CODEC_ID_AV1, "av1.mp4" }, { AV_CODEC_ID_VP9, "vp9.webm" },
	{ AV_CODEC_ID_MPEG2VIDEO, "mpeg2.ts" }, { AV_CODEC_ID_MPEG4, "mpeg4.mp4" },
};
#define CODECS (int)(sizeof(codecs) / sizeof(codecs[0]))

static AVBufferRef *devices[CL_WAYS];
static int found[CODECS];
static pthread_once_t opened[CL_WAYS] = { PTHREAD_ONCE_INIT, PTHREAD_ONCE_INIT, PTHREAD_ONCE_INIT }, asked = PTHREAD_ONCE_INIT;

enum AVPixelFormat cl_way_format(int way) { return ways[way].format; }
const char *cl_way_name(int way) { return ways[way].name; }
const AVCodec *cl_way_decoder(int way, enum AVCodecID id)
{
	// AV1 rechnet sonst dav1d; mit der Karte kann nur FFmpegs eigener Decoder reden
	return way && id == AV_CODEC_ID_AV1 ? avcodec_find_decoder_by_name("av1") : avcodec_find_decoder(id);
}

// ---- Geräte ----

static void openVulkan(void)
{
	AVBufferRef *d = NULL;
	bool decodes = false;

	if (av_hwdevice_ctx_create(&d, AV_HWDEVICE_TYPE_VULKAN, NULL, NULL, 0) < 0)
		return;
	const AVVulkanDeviceContext *v = ((AVHWDeviceContext *)d->data)->hwctx;
	for (int i = 0; i < v->nb_qf; i++)              // Mesas Rechnung auf der CPU ist auch ein Vulkan-Gerät, decodiert aber nichts
		decodes |= (v->qf[i].flags & VK_QUEUE_VIDEO_DECODE_BIT_KHR) != 0;
	if (decodes)
		devices[CL_VULKAN] = d;
	else
		av_buffer_unref(&d);
}
static void openToolbox(void) { av_hwdevice_ctx_create(&devices[CL_VIDEOTOOLBOX], AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0); }

AVBufferRef *cl_way_device(int way)
{
	if (way == CL_VULKAN)
		pthread_once(&opened[way], openVulkan);
	else if (way == CL_VIDEOTOOLBOX)
		pthread_once(&opened[way], openToolbox);
	return devices[way] ? av_buffer_ref(devices[way]) : NULL;
}

// ---- gemerktes Ergebnis ----

static const char *notes(void)
{
	static char path[1024];

	if (!path[0]) {
		const char *home = getenv("HOME");
		struct passwd *pw = home && *home ? NULL : getpwuid(getuid());

		snprintf(path, sizeof(path), "%s/Library/Caches", home && *home ? home : pw ? pw->pw_dir : "/tmp");
		mkdir(path, 0700);
		strlcat(path, "/com.clokeos.media.hardware", sizeof(path));
	}
	return path;
}

// Kernel, Treiber und dieses Werkzeug: ändert sich etwas davon, wird neu geprüft
static void machine(char *to, size_t size)
{
	static const char *const files[] = { "/usr/lib/libvulkan_radeon.dylib", "/usr/lib/libvulkan_intel.dylib", "/usr/lib/libvulkan_intel_hasvk.dylib",
		"/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox", HOME "/cmedia" };
	char kernel[512] = "";
	size_t n = sizeof(kernel);
	uint64_t h = 14695981039346656037ull;

	sysctlbyname("kern.version", kernel, &n, NULL, 0);
	for (const char *s = kernel; *s; s++)
		h = (h ^ (unsigned char)*s) * 1099511628211ull;
	for (size_t i = 0; i < sizeof(files) / sizeof(files[0]); i++) {
		struct stat st;

		if (stat(files[i], &st) == 0)
			h = (h ^ (uint64_t)st.st_size ^ (uint64_t)st.st_mtime << 20) * 1099511628211ull;
	}
	snprintf(to, size, "%016llx", (unsigned long long)h);
}

static void ask(void)
{
	char line[128], key[32];
	FILE *f;

	if (getenv("CLOKE_NO_HWVIDEO"))
		return;
	machine(key, sizeof(key));
	if ((f = fopen(notes(), "r"))) {
		bool ours = fgets(line, sizeof(line), f) && !strncmp(line, key, 16);

		while (ours && fgets(line, sizeof(line), f)) {
			char name[64];
			int way;

			if (sscanf(line, "%63s %d", name, &way) == 2 && way > CL_CPU && way < CL_WAYS)
				for (int i = 0; i < CODECS; i++)
					if (!strcmp(avcodec_get_name(codecs[i].id), name))
						found[i] = way;
		}
		fclose(f);
		if (ours)
			return;
	}
	// noch nicht geprüft: im Hintergrund nachholen, dieser Film läuft auf der CPU
	pid_t pid;
	posix_spawnattr_t at;
	posix_spawn_file_actions_t fa;
	sigset_t none;

	sigemptyset(&none);
	posix_spawnattr_init(&at);
	posix_spawnattr_setsigmask(&at, &none);
	posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID);
	posix_spawn_file_actions_init(&fa);
	for (int i = 0; i < 3; i++)
		posix_spawn_file_actions_addopen(&fa, i, "/dev/null", O_RDWR, 0);
	posix_spawn(&pid, HOME "/cmedia", &fa, &at, (char *[]){ "cmedia", "hardware", NULL }, environ);
	posix_spawn_file_actions_destroy(&fa);
	posix_spawnattr_destroy(&at);
}

int cl_way_for(const AVCodecParameters *par)
{
	pthread_once(&asked, ask);
	for (int i = 0; i < CODECS; i++)
		if (codecs[i].id == par->codec_id)
			return found[i];
	return CL_CPU;
}

// ---- prüfen ----

static enum AVPixelFormat only(AVCodecContext *c, const enum AVPixelFormat *list)
{
	for (const enum AVPixelFormat *p = list; *p != AV_PIX_FMT_NONE; p++)
		if (*p == *(enum AVPixelFormat *)c->opaque)
			return *p;
	return AV_PIX_FMT_NONE;
}

// das letzte Bild des Films als Helligkeit, 8 Bit; NULL, wenn der Weg es nicht kann
static uint8_t *last(const char *film, int way, int *w, int *h, double *ms)
{
	AVFormatContext *f = NULL;
	AVCodecContext *c = NULL;
	AVPacket *p = av_packet_alloc();
	AVFrame *a = av_frame_alloc(), *b = av_frame_alloc();
	uint8_t *out = NULL;
	int i, count = 0;
	enum AVPixelFormat want = ways[way].format;
	double t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;

	if (avformat_open_input(&f, film, NULL, NULL) < 0 || avformat_find_stream_info(f, NULL) < 0 || (i = av_find_best_stream(f, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0)) < 0)
		goto out;
	const AVCodec *codec = cl_way_decoder(way, f->streams[i]->codecpar->codec_id);
	if (!codec || !(c = avcodec_alloc_context3(codec)) || avcodec_parameters_to_context(c, f->streams[i]->codecpar) < 0)
		goto out;
	if (way) {
		c->opaque = &want;
		c->get_format = only;
		if (!(c->hw_device_ctx = cl_way_device(way)))
			goto out;
	}
	if (avcodec_open2(c, codec, NULL) < 0)
		goto out;
	for (bool more = true; more;) {
		int r = av_read_frame(f, p);

		more = r >= 0;
		if (more && p->stream_index != i) {
			av_packet_unref(p);
			continue;
		}
		if (avcodec_send_packet(c, more ? p : NULL) < 0)
			goto out;
		av_packet_unref(p);
		while (avcodec_receive_frame(c, a) >= 0) {
			if (way && a->format != want)
				goto out;
			av_frame_unref(b);
			av_frame_move_ref(b, a);
			count++;
		}
	}
	if (count) {
		const AVFrame *s = b;
		const AVPixFmtDescriptor *d;

		if (way) {
			if (av_hwframe_transfer_data(a, b, 0) < 0)
				goto out;
			s = a;
		}
		d = av_pix_fmt_desc_get(s->format);
		*w = s->width;
		*h = s->height;
		if (d && (out = malloc((size_t)*w * *h)))
			for (int y = 0; y < *h; y++)
				for (int x = 0; x < *w; x++) {
					const uint8_t *q = s->data[0] + (ptrdiff_t)y * s->linesize[0] + x * d->comp[0].step;

					out[(size_t)y * *w + x] = d->comp[0].depth > 8 ? (uint8_t)((q[0] | q[1] << 8) >> (d->comp[0].shift + d->comp[0].depth - 8)) : q[0];
				}
		*ms = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6 - t0) / count;
	}
out:
	av_packet_free(&p);
	av_frame_free(&a);
	av_frame_free(&b);
	avcodec_free_context(&c);
	avformat_close_input(&f);
	return out;
}

static void note(const char *key, const char *text)
{
	char part[1100];
	FILE *f;

	snprintf(part, sizeof(part), "%s.%d", notes(), getpid());
	if (!(f = fopen(part, "w")))
		return;
	fprintf(f, "%s\n%s", key, text);
	fflush(f);
	fcntl(fileno(f), F_FULLFSYNC);          // steht auch nach einem Absturz des Rechners da
	fclose(f);
	rename(part, notes());
}

int cl_hardware_test(bool talk)
{
	char key[32], text[1024] = "";
	const char *dir = getenv("CLOKE_MEDIA_TEST");

	av_log_set_level(talk ? AV_LOG_ERROR : AV_LOG_QUIET);
	machine(key, sizeof(key));
	note(key, "testing\n");
	alarm(60);
	for (int i = 0; i < CODECS; i++) {
		char film[1024];
		int w, h, w2, h2, best = CL_CPU;
		double cpu, card;
		uint8_t *right;

		snprintf(film, sizeof(film), "%s/%s", dir ?: HOME "/test", codecs[i].film);
		if (!(right = last(film, CL_CPU, &w, &h, &cpu))) {
			if (talk)
				printf("%-12s kein Prüffilm\n", avcodec_get_name(codecs[i].id));
			continue;
		}
		for (int way = CL_VULKAN; way < CL_WAYS && !best; way++) {
			uint8_t *got = last(film, way, &w2, &h2, &card);
			long wrong = 0;

			if (got && w2 == w && h2 == h) {
				for (size_t n = 0; n < (size_t)w * h; n++)
					wrong += abs(got[n] - right[n]) > 2;
				if (wrong <= w * h / 1000)
					best = way;
			}
			if (talk)
				printf("%-12s %-12s %s (CPU %.1f ms, Karte %.1f ms je Bild)\n", avcodec_get_name(codecs[i].id), ways[way].name,
				       !got ? "geht nicht" : best ? "gut" : "falsches Bild", cpu, got ? card : 0);
			free(got);
		}
		free(right);
		if (best)
			snprintf(text + strlen(text), sizeof(text) - strlen(text), "%s %d\n", avcodec_get_name(codecs[i].id), best);
	}
	note(key, text);
	return 0;
}
