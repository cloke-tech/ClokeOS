// clwrite.c - ClokeOS: Bildpunkte als Bilddatei schreiben: JPEG, JPEG 2000 und PDF mit MuPDF, PNG, TIFF und BMP selbst
// (Lizenz: AGPL-3.0-or-later wie MuPDF)
//
//   clokeos-pdf write png|jpeg|jp2|tiff|bmp|pdf|page GÜTE BREITE HÖHE DPI DATEI EXIF < Bildpunkte, danach EXIF Bytes Aufnahmedaten
//
// Bildpunkte: BGRA, dicht, Farben mit der Deckkraft malgenommen. "page": schnell, für die eigene Zwischendatei beim Beschriften.
#include "clpdf.h"
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>

static bool full(void *to, size_t n)
{
	return fread(to, 1, n, stdin) == n;
}
static void le(fz_buffer *b, uint32_t v, int bytes)
{
	while (bytes--)
		fz_append_byte(ctx, b, (int)(v & 255)), v >>= 8;
}
static void entry(fz_buffer *b, int tag, int type, uint32_t n, uint32_t v)
{
	le(b, (uint32_t)tag, 2), le(b, (uint32_t)type, 2), le(b, n, 4), le(b, v, 4);
}
static fz_buffer *tiff(const uint8_t *px, int w, int h, int alpha, int dpi)
{
	int c = 3 + alpha, tags = 14 + alpha;
	size_t line = (size_t)w * c;
	uint8_t *raw = fz_malloc(ctx, line * h);
	uLongf n = compressBound((uLong)(line * h));
	uint8_t *z = fz_malloc(ctx, n);
	fz_buffer *b = fz_new_buffer(ctx, 1 << 16);
	uint32_t at = 8 + 2 + (uint32_t)tags * 12 + 4;

	for (int y = 0; y < h; y++) {
		uint8_t *d = raw + y * line;
		const uint8_t *s = px + (size_t)y * w * 4;

		for (int x = 0; x < w; x++, s += 4)
			for (int k = 0; k < c; k++)
				d[x * c + k] = s[k == 3 ? 3 : 2 - k];
		for (int x = (int)line - 1; x >= c; x--)        // Unterschiede zum Nachbarn packen sich besser
			d[x] -= d[x - c];
	}
	compress2(z, &n, raw, (uLong)(line * h), 6);
	fz_append_data(ctx, b, "II*\0\10\0\0\0", 8);
	le(b, (uint32_t)tags, 2);
	entry(b, 256, 4, 1, (uint32_t)w), entry(b, 257, 4, 1, (uint32_t)h);
	entry(b, 258, 3, (uint32_t)c, at), entry(b, 259, 3, 1, 8), entry(b, 262, 3, 1, 2);
	entry(b, 273, 4, 1, at + 24), entry(b, 274, 3, 1, 1), entry(b, 277, 3, 1, (uint32_t)c), entry(b, 278, 4, 1, (uint32_t)h), entry(b, 279, 4, 1, (uint32_t)n);
	entry(b, 282, 5, 1, at + 8), entry(b, 283, 5, 1, at + 16), entry(b, 296, 3, 1, 2), entry(b, 317, 3, 1, 2);
	if (alpha)
		entry(b, 338, 3, 1, 1);
	le(b, 0, 4);
	for (int k = 0; k < 4; k++)
		le(b, 8, 2);
	for (int k = 0; k < 2; k++)
		le(b, (uint32_t)dpi, 4), le(b, 1, 4);
	fz_append_data(ctx, b, z, n);
	fz_free(ctx, raw);
	fz_free(ctx, z);
	return b;
}
static fz_buffer *bmp(const uint8_t *px, int w, int h, int dpi)
{
	size_t line = ((size_t)w * 3 + 3) & ~(size_t)3, n = line * h;
	fz_buffer *b = fz_new_buffer(ctx, n + 54);
	uint32_t per = (uint32_t)(dpi / .0254);

	fz_append_data(ctx, b, "BM", 2);
	le(b, (uint32_t)n + 54, 4), le(b, 0, 4), le(b, 54, 4), le(b, 40, 4), le(b, (uint32_t)w, 4), le(b, (uint32_t)h, 4), le(b, 1, 2), le(b, 24, 2);
	le(b, 0, 4), le(b, (uint32_t)n, 4), le(b, per, 4), le(b, per, 4), le(b, 0, 4), le(b, 0, 4);
	for (int y = h - 1; y >= 0; y--) {
		const uint8_t *s = px + (size_t)y * w * 4;

		for (int x = 0; x < w; x++, s += 4)
			for (int k = 0; k < 3; k++)
				fz_append_byte(ctx, b, s[k] + 255 - s[3]);      // ohne Deckkraft kommt Weiß darunter
		le(b, 0, (int)(line - (size_t)w * 3));
	}
	return b;
}
static void chunk(fz_buffer *b, const char *kind, const uint8_t *data, size_t n)
{
	uint8_t v[4] = { (uint8_t)(n >> 24), (uint8_t)(n >> 16), (uint8_t)(n >> 8), (uint8_t)n };
	uLong crc = crc32(crc32(0, (const Bytef *)kind, 4), n ? data : (const Bytef *)"", (uInt)n);

	fz_append_data(ctx, b, v, 4);
	fz_append_data(ctx, b, kind, 4);
	fz_append_data(ctx, b, data, n);
	for (int i = 0; i < 4; i++)
		fz_append_byte(ctx, b, (int)(crc >> (24 - 8 * i) & 255));
}
// MuPDF schreibt PNG ohne Vorhersage, das wird leicht zehnmal so groß
static fz_buffer *png(const uint8_t *px, int w, int h, int alpha, int dpi)
{
	int c = 3 + alpha;
	size_t line = (size_t)w * c, room = (line + 1) * h;
	uint8_t *raw = fz_malloc(ctx, room), *row = fz_calloc(ctx, 2, line), *up = row + line, *try = fz_malloc(ctx, line);
	uLongf n = compressBound((uLong)room);
	uint8_t *z = fz_malloc(ctx, n), head[13] = { (uint8_t)(w >> 24), (uint8_t)(w >> 16), (uint8_t)(w >> 8), (uint8_t)w, (uint8_t)(h >> 24), (uint8_t)(h >> 16), (uint8_t)(h >> 8), (uint8_t)h,
		8, (uint8_t)(alpha ? 6 : 2), 0, 0, 0 }, size[9], srgb = 0;
	uint32_t per = (uint32_t)(dpi / .0254 + .5);
	fz_buffer *b = fz_new_buffer(ctx, 1 << 16);

	for (int y = 0; y < h; y++) {
		const uint8_t *s = px + (size_t)y * w * 4;
		uint8_t *to = raw + (line + 1) * y;
		long best = -1;

		for (int x = 0; x < w; x++, s += 4) {
			int a = s[3];

			for (int k = 0; k < 3; k++)
				row[x * c + k] = (uint8_t)(a == 255 ? s[2 - k] : a ? fz_mini(255, (s[2 - k] * 255 + a / 2) / a) : 0);      // PNG will die Farbe ohne Deckkraft
			if (alpha)
				row[x * c + 3] = (uint8_t)a;
		}
		for (int f = 0; f < 5; f++) {   // je Zeile die Vorhersage mit den kleinsten Resten
			long sum = 0;

			for (size_t i = 0; i < line; i++) {
				int l = i >= (size_t)c ? row[i - c] : 0, o = up[i], ol = i >= (size_t)c ? up[i - c] : 0, guess = 0;

				if (f == 1) guess = l;
				else if (f == 2) guess = o;
				else if (f == 3) guess = (l + o) / 2;
				else if (f == 4) {
					int pl = abs(o - ol), po = abs(l - ol), pd = abs(l + o - 2 * ol);

					guess = pl <= po && pl <= pd ? l : po <= pd ? o : ol;
				}
				try[i] = (uint8_t)(row[i] - guess);
				sum += try[i] < 128 ? try[i] : 256 - try[i];
			}
			if (best < 0 || sum < best) {
				best = sum;
				to[0] = (uint8_t)f;
				memcpy(to + 1, try, line);
			}
		}
		memcpy(up, row, line);
	}
	compress2(z, &n, raw, (uLong)room, 6);
	for (int i = 0; i < 4; i++)
		size[i] = size[4 + i] = (uint8_t)(per >> (24 - 8 * i));
	size[8] = 1;
	fz_append_data(ctx, b, "\x89PNG\r\n\x1a\n", 8);
	chunk(b, "IHDR", head, 13);
	chunk(b, "sRGB", &srgb, 1);
	chunk(b, "pHYs", size, 9);
	chunk(b, "IDAT", z, n);
	chunk(b, "IEND", NULL, 0);
	fz_free(ctx, raw), fz_free(ctx, row), fz_free(ctx, try), fz_free(ctx, z);
	return b;
}
static void pdf_page_of(fz_pixmap *pix, int dpi, bool fast, const char *path)
{
	pdf_document *d = pdf_create_document(ctx);
	fz_image *image = fz_new_image_from_pixmap(ctx, pix, NULL);
	int w = fz_pixmap_width(ctx, pix), h = fz_pixmap_height(ctx, pix);
	fz_rect box = { 0, 0, fast ? w : w * 72.f / dpi, fast ? h : h * 72.f / dpi };
	pdf_obj *res = pdf_new_dict(ctx, d, 1), *x = pdf_dict_put_dict(ctx, res, PDF_NAME(XObject), 1), *page;
	fz_buffer *b = fz_new_buffer(ctx, 64);
	pdf_write_options o = pdf_default_write_options;

	pdf_dict_puts_drop(ctx, x, "I", pdf_add_image(ctx, d, image));
	fz_append_printf(ctx, b, "q %g 0 0 %g 0 0 cm /I Do Q\n", box.x1, box.y1);
	page = pdf_add_page(ctx, d, box, 0, res, b);
	pdf_insert_page(ctx, d, -1, page);
	pdf_drop_obj(ctx, page);
	pdf_drop_obj(ctx, res);
	if (!fast)
		o.do_compress = o.do_compress_images = 1;
	pdf_save_document(ctx, d, path, &o);
	fz_drop_buffer(ctx, b);
	fz_drop_image(ctx, image);
	pdf_drop_document(ctx, d);
}
static fz_buffer *with_exif(fz_buffer *b, const uint8_t *exif, size_t n)        // hinter den Anfang der JPEG-Datei
{
	unsigned char *d;
	size_t all = fz_buffer_storage(ctx, b, &d);
	fz_buffer *o;

	if (!n || n > 65000 || all < 4)
		return b;
	o = fz_new_buffer(ctx, all + n + 16);
	fz_append_data(ctx, o, d, 2);
	fz_append_byte(ctx, o, 0xff), fz_append_byte(ctx, o, 0xe1), fz_append_byte(ctx, o, (int)((n + 8) >> 8)), fz_append_byte(ctx, o, (int)((n + 8) & 255));
	fz_append_data(ctx, o, "Exif\0\0", 6);
	fz_append_data(ctx, o, exif, n);
	fz_append_data(ctx, o, d + 2, all - 2);
	fz_drop_buffer(ctx, b);
	return o;
}
int write_picture(char **v)
{
	const char *kind = v[0], *path = v[5];
	int good = atoi(v[1]), w = atoi(v[2]), h = atoi(v[3]), dpi = atoi(v[4]), failed = 0, alpha = 0;
	size_t exif = (size_t)atol(v[6]), n;
	uint8_t *px, *info;
	char part[4096];

	if (w < 1 || h < 1 || w > 60000 || h > 60000 || (int64_t)w * h > 400 << 20 || snprintf(part, sizeof part, "%s.%d.part", path, getpid()) >= (int)sizeof part)
		return 64;
	n = (size_t)w * h * 4;
	px = malloc(n);
	info = malloc(exif + 1);
	if (!px || !info || !full(px, n) || !full(info, exif))
		return 1;
	for (size_t i = 3; i < n && !alpha; i += 4)
		alpha = px[i] != 255;
	if (dpi < 1)
		dpi = 72;
	fz_try(ctx) {
		bool jpeg = !strcmp(kind, "jpeg"), jp2 = !strcmp(kind, "jp2");
		int c = alpha && !jpeg && !jp2 ? 4 : 3;
		fz_buffer *b = NULL;

		if (!strcmp(kind, "tiff"))
			b = tiff(px, w, h, alpha, dpi);
		else if (!strcmp(kind, "bmp"))
			b = bmp(px, w, h, dpi);
		else if (!strcmp(kind, "png"))
			b = png(px, w, h, alpha, dpi);
		else {
			fz_pixmap *pix = fz_new_pixmap(ctx, fz_device_rgb(ctx), w, h, NULL, c == 4);
			unsigned char *d = fz_pixmap_samples(ctx, pix);

			for (size_t i = 0; i < n; i += 4, d += c) {     // ohne Deckkraft kommt Weiß darunter
				int white = c == 4 ? 0 : 255 - px[i + 3];

				d[0] = (uint8_t)(px[i + 2] + white), d[1] = (uint8_t)(px[i + 1] + white), d[2] = (uint8_t)(px[i] + white);
				if (c == 4)
					d[3] = px[i + 3];
			}
			fz_set_pixmap_resolution(ctx, pix, dpi, dpi);
			if (!strcmp(kind, "pdf") || !strcmp(kind, "page"))
				pdf_page_of(pix, dpi, kind[1] == 'a', part);
			else if (jpeg)
				b = with_exif(fz_new_buffer_from_pixmap_as_jpeg(ctx, pix, fz_default_color_params, good, 0), info, exif);
			else
				fz_save_pixmap_as_jpx(ctx, pix, part, good);
			fz_drop_pixmap(ctx, pix);
		}
		if (b)
			fz_save_buffer(ctx, b, part);
		fz_drop_buffer(ctx, b);
		if (rename(part, path))
			fz_throw(ctx, FZ_ERROR_SYSTEM, "%s", strerror(errno));
	}
	fz_catch(ctx) {
		fprintf(stderr, "%s\n", fz_convert_error(ctx, NULL));
		unlink(part);
		failed = 1;
	}
	return failed;
}
