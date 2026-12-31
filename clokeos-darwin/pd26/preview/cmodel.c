// cmodel.c - clokeos-model: 3D-Dateien als Bild, für Fundus und zum Prüfen. Ein eigener Prozess: Eine kaputte Datei trifft nur ihn.
//
//   clokeos-model thumbs                                      je Zeile "PUNKTE<Tab>DATEI", Antwort "image B H" und Bildpunkte wie cmedia
//   clokeos-model info DATEI
//   clokeos-model picture DATEI B H BILD.png [YAW PITCH [wire]]
//   clokeos-model speed DATEI B H                             wie schnell es sich dreht
#include "../media/clmedia.h"
#include "clmodel.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

static uint8_t *picture(const uint8_t *data, size_t n, int *w, int *h)
{
	uint8_t *px = cl_still_data(data, n, 4096, w, h);

	for (size_t i = 0; px && i < (size_t)*w * (size_t)*h * 4; i += 4) {
		uint8_t b = px[i];

		px[i] = px[i + 2];
		px[i + 2] = b;
	}
	return px;
}
static void chunk(FILE *f, const char *name, const uint8_t *d, uint32_t n)
{
	uint8_t b[4] = { n >> 24, n >> 16, n >> 8, n };
	uint32_t c = (uint32_t)crc32(0, (const Bytef *)name, 4);

	if (n)
		c = (uint32_t)crc32(c, d, n);
	fwrite(b, 1, 4, f);
	fwrite(name, 1, 4, f);
	fwrite(d, 1, n, f);
	b[0] = c >> 24, b[1] = c >> 16, b[2] = c >> 8, b[3] = c;
	fwrite(b, 1, 4, f);
}
static int png(const char *path, const uint8_t *bgra, int w, int h)
{
	uLongf size = compressBound((uLong)(w * 4 + 1) * h);
	uint8_t *raw = malloc((size_t)(w * 4 + 1) * h), *z = malloc(size), head[13] = { w >> 24, w >> 16, w >> 8, w, h >> 24, h >> 16, h >> 8, h, 8, 6 };
	FILE *f = fopen(path, "wb");

	if (!raw || !z || !f)
		return 1;
	for (int y = 0; y < h; y++) {
		uint8_t *o = raw + (size_t)(w * 4 + 1) * y;

		*o++ = 0;
		for (int x = 0; x < w; x++, o += 4) {
			const uint8_t *p = bgra + ((size_t)y * w + x) * 4;
			unsigned a = p[3];

			for (int c = 0; c < 3; c++) {
				unsigned v = a ? (p[2 - c] * 255u + a / 2) / a : 0;
				o[c] = v > 255 ? 255 : (uint8_t)v;
			}
			o[3] = (uint8_t)a;
		}
	}
	compress2(z, &size, raw, (uLong)(w * 4 + 1) * h, 6);
	fwrite("\211PNG\r\n\032\n", 1, 8, f);
	chunk(f, "IHDR", head, 13);
	chunk(f, "IDAT", z, (uint32_t)size);
	chunk(f, "IEND", NULL, 0);
	free(raw);
	free(z);
	return fclose(f) ? 1 : 0;
}

static int thumbs(void)
{
	char *line = NULL, *path;
	size_t room = 0;
	ssize_t n;

	while ((n = getline(&line, &room, stdin)) > 0) {
		int max = atoi(line);
		cl_model *m;
		uint8_t *px;

		if (line[n - 1] == '\n')
			line[n - 1] = 0;
		if (!(path = strchr(line, '\t')) || max < 16 || max > 4096)
			return 64;
		alarm(30);              // hängt eine Datei, endet der Prozess; der Aufrufer startet einen neuen
		m = cl_model_open(path + 1, NULL, 0);
		px = m ? malloc((size_t)max * max * 4) : NULL;
		if (px) {
			cl_camera c = cl_model_camera(m);

			cl_model_fit(m, &c, max, max);
			cl_model_draw(m, &c, px, max, max, max * 4);
			for (size_t i = 0; i < (size_t)max * max * 4; i += 4) {
				uint8_t b = px[i];

				px[i] = px[i + 2];
				px[i + 2] = b;
			}
			printf("image %d %d\n", max, max);
			fwrite(px, 4, (size_t)max * max, stdout);
			free(px);
		} else
			printf("none\n");
		cl_model_close(m);
		alarm(0);
		if (fflush(stdout))
			break;
	}
	return 0;
}

int main(int argc, char **argv)
{
	char why[64] = "";

	cl_model_picture = picture;
	if (argc == 2 && !strcmp(argv[1], "thumbs")) {
		nice(10);
		return thumbs();
	}
	if (argc >= 3) {
		double m0 = now(), t0;
		cl_model *m = cl_model_open(argv[2], why, sizeof why);
		double t1 = now();

		if (!m) {
			printf("%s: %s\n", argv[2], why);
			return 1;
		}
		const struct cl_model_info *i = cl_model_info(m);
		if (!strcmp(argv[1], "info")) {
			printf("%s, %lld Dreiecke, %lld Punkte, %.2f x %.2f x %.2f%s, Volumen %.2f, Fläche %.2f%s, gelesen in %.0f ms\n", i->format, (long long)i->triangles,
			       (long long)i->vertices, i->size[0], i->size[1], i->size[2], i->millimeters ? " mm" : "", i->volume, i->area, i->colored ? ", farbig" : "", (t1 - m0) * 1000);
			return 0;
		}
		int w = argc > 4 ? atoi(argv[3]) : 0, h = argc > 4 ? atoi(argv[4]) : 0;
		uint8_t *px = w > 0 && h > 0 && w <= 8192 && h <= 8192 ? malloc((size_t)w * h * 4) : NULL;
		cl_camera c = cl_model_camera(m);
		if (px && !strcmp(argv[1], "picture") && argc > 5) {
			if (argc > 7)
				c.yaw = (float)atof(argv[6]), c.pitch = (float)atof(argv[7]);
			c.wire = argc > 8;
			cl_model_fit(m, &c, w, h);
			t0 = now();
			cl_model_draw(m, &c, px, w, h, w * 4);
			printf("%s: %lld Dreiecke, gelesen %.0f ms, gezeichnet %.0f ms\n", argv[2], (long long)i->triangles, (t1 - m0) * 1000, (now() - t0) * 1000);
			return png(argv[5], px, w, h);
		}
		if (px && !strcmp(argv[1], "speed")) {
			int n = 0;

			cl_model_fit(m, &c, w, h);
			c.fine = 1;
			for (t0 = now(); now() - t0 < 2; n++, c.yaw += 3)
				cl_model_draw(m, &c, px, w, h, w * 4);
			double each = (now() - t0) * 1000 / n;
			c.fine = 2;
			t0 = now();
			cl_model_draw(m, &c, px, w, h, w * 4);
			printf("%lld Dreiecke, gelesen in %.0f ms, beim Drehen %.1f ms je Bild (%.0f je Sekunde), fein %.0f ms\n", (long long)i->triangles, (t1 - m0) * 1000, each, 1000 / each, (now() - t0) * 1000);
			return 0;
		}
	}
	fprintf(stderr, "clokeos-model thumbs | info DATEI | picture DATEI B H BILD.png [YAW PITCH [wire]] | speed DATEI B H\n");
	return 64;
}
