// clpdf.c - clokeos-pdf: Seiten aus PDF, EPUB, XPS, CBZ, Office-Dateien und Markdown als Bild, dazu Schriftproben. Ein eigener Prozess: Eine
// kaputte Datei trifft nur ihn, Fundus und Vorschau laufen weiter.
//
// Copyright (C) 2026 cloke-tech. Dieses Programm enthält MuPDF (https://mupdf.com, Artifex Software) und steht deshalb wie dieses unter der
// GNU Affero General Public License, Version 3 oder neuer. Quelltext: https://github.com/cloke-tech/ClokeOS, MuPDF: siehe mupdf.sh.
//
//   clokeos-pdf thumb DATEI PUNKTE BILD.png     die erste Seite, höchstens so viele Punkte breit und hoch
//   clokeos-pdf thumbs                          für viele: je Zeile "PUNKTE<Tab>DATEI", Antwort "image B H" und die Bildpunkte (RGBA, dicht,
//                                               Farben mit der Deckkraft malgenommen) oder "none"
//   clokeos-pdf session DATEI                   ein geöffnetes Dokument: zeichnen, suchen, bearbeiten (clsession.c)
//   clokeos-pdf text DATEI [SEITE]              der Text einer Seite (ab 1) oder des ganzen Dokuments
#include "clpdf.h"
#include "clhtml.h"
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

fz_context *ctx;

static void quiet(void *user, const char *message) {}

static bool ends(const char *path, const char *const *list)
{
	const char *dot = strrchr(path, '.');

	for (; dot && *list; list++)
		if (!strcasecmp(dot + 1, *list))
			return true;
	return false;
}
bool is_font(const char *path) { return ends(path, (const char *const[]){ "ttf", "otf", "ttc", "otc", "woff", "pfb", NULL }); }
// Bücher haben keine festen Seiten; alles andere fließt auf ein Blatt A4
static bool is_book(const char *path) { return ends(path, (const char *const[]){ "epub", "mobi", "fb2", NULL }); }

// Pakete anderer Programme (Pages, OpenDocument, Logic-Projekte) bringen ihre Vorschau mit, ältere von Apple sogar als PDF
static bool is_bundle(const char *path) { return ends(path, (const char *const[]){ "pages", "numbers", "key", "odt", "ods", "odp", "odg", "logicx", "band", NULL }); }
static fz_buffer *bundle_part(const char *path, const char **name)     // name: auch PDF ist recht
{
	static const char *const names[] = { "QuickLook/Preview.pdf", "QuickLook/Preview.jpg", "preview.jpg", "QuickLook/Thumbnail.jpg", "QuickLook/Thumbnail.png",
		"Thumbnails/thumbnail.png", "Alternatives/000/WindowImage.jpg", "WindowImage.jpg", "projectData/WindowImage.jpg", NULL };
	struct stat st;
	fz_archive *a = stat(path, &st) == 0 && S_ISDIR(st.st_mode) ? fz_open_directory(ctx, path) : fz_open_archive(ctx, path);
	fz_buffer *b = NULL;

	fz_var(b);
	fz_try(ctx) {
		for (int i = name ? 0 : 1; names[i] && !b; i++)
			if (fz_has_archive_entry(ctx, a, names[i])) {
				b = fz_read_archive_entry(ctx, a, names[i]);
				if (name)
					*name = names[i];
			}
		if (!b)
			fz_throw(ctx, FZ_ERROR_FORMAT, "no preview");
	}
	fz_always(ctx)
		fz_drop_archive(ctx, a);
	fz_catch(ctx)
		fz_rethrow(ctx);
	return b;
}

fz_document *open_file(const char *path, const char *password)
{
	fz_document *doc = NULL;
	fz_buffer *b = NULL;
	size_t n;
	char *html = cl_html_kind(path) ? cl_html_from(path, &n) : NULL;

	fz_var(doc);
	fz_var(b);
	if (html) {
		fz_try(ctx) {
			b = fz_new_buffer_from_copied_data(ctx, (unsigned char *)html, n);
			doc = fz_open_document_with_buffer(ctx, ".html", b);
		}
		fz_always(ctx) {
			fz_drop_buffer(ctx, b);
			free(html);
		}
		fz_catch(ctx)
			fz_rethrow(ctx);
	} else if (is_bundle(path)) {
		const char *name = NULL;

		b = bundle_part(path, &name);
		fz_try(ctx)
			doc = fz_open_document_with_buffer(ctx, name, b);
		fz_always(ctx)
			fz_drop_buffer(ctx, b);
		fz_catch(ctx)
			fz_rethrow(ctx);
	} else
		doc = fz_open_document(ctx, path);
	fz_try(ctx) {
		if (fz_needs_password(ctx, doc) && !(password && fz_authenticate_password(ctx, doc, password)))
			fz_throw(ctx, FZ_ERROR_ARGUMENT, "password");
		if (fz_is_document_reflowable(ctx, doc)) {
			if (is_book(path))
				fz_layout_document(ctx, doc, 450, 620, 12);
			else
				fz_layout_document(ctx, doc, 595, 842, 11);
		}
	}
	fz_catch(ctx) {
		fz_drop_document(ctx, doc);
		fz_rethrow(ctx);
	}
	return doc;
}

// eine Seite, eingepasst in w x h. Bricht der Inhalt mittendrin ab, bleibt stehen, was schon gezeichnet ist.
static fz_pixmap *draw_page(fz_document *doc, int number, float w, float h, fz_colorspace *cs)
{
	fz_page *page = NULL;
	fz_device *dev = NULL;
	fz_pixmap *pix = NULL;

	fz_var(page);
	fz_var(dev);
	fz_var(pix);
	fz_try(ctx) {
		page = fz_load_page(ctx, doc, number);
		fz_rect r = fz_bound_page(ctx, page);
		float pw = r.x1 - r.x0, ph = r.y1 - r.y0;

		if (!(pw > 0 && ph > 0))
			fz_throw(ctx, FZ_ERROR_FORMAT, "empty page");
		float k = fz_min(w / pw, h / ph);
		fz_irect box = { 0, 0, fz_maxi(1, (int)(pw * k + .5f)), fz_maxi(1, (int)(ph * k + .5f)) };

		pix = fz_new_pixmap_with_bbox(ctx, cs, box, NULL, 1);
		fz_clear_pixmap_with_value(ctx, pix, 255);
		dev = fz_new_draw_device(ctx, fz_concat(fz_translate(-r.x0, -r.y0), fz_scale(k, k)), pix);
		fz_run_page(ctx, page, dev, fz_identity, NULL);
		fz_close_device(ctx, dev);
	}
	fz_always(ctx) {
		fz_drop_device(ctx, dev);
		fz_drop_page(ctx, page);
	}
	fz_catch(ctx)
		fz_ignore_error(ctx);
	return pix;
}

static fz_pixmap *draw_bundle(const char *path, float w, float h, fz_colorspace *cs)
{
	fz_buffer *b = NULL;
	fz_image *image = NULL;
	fz_device *dev = NULL;
	fz_pixmap *pix = NULL;

	fz_var(b);
	fz_var(image);
	fz_var(dev);
	fz_var(pix);
	fz_try(ctx) {
		b = bundle_part(path, NULL);
		image = fz_new_image_from_buffer(ctx, b);
		float k = fz_min(1, fz_min(w / image->w, h / image->h));
		int iw = fz_maxi(1, (int)(image->w * k + .5f)), ih = fz_maxi(1, (int)(image->h * k + .5f));

		pix = fz_new_pixmap_with_bbox(ctx, cs, (fz_irect){ 0, 0, iw, ih }, NULL, 1);
		fz_clear_pixmap(ctx, pix);
		dev = fz_new_draw_device(ctx, fz_identity, pix);
		fz_fill_image(ctx, dev, image, fz_scale(iw, ih), 1, fz_default_color_params);
		fz_close_device(ctx, dev);
	}
	fz_always(ctx) {
		fz_drop_device(ctx, dev);
		fz_drop_image(ctx, image);
		fz_drop_buffer(ctx, b);
	}
	fz_catch(ctx) {
		fz_ignore_error(ctx);
		fz_drop_pixmap(ctx, pix);
		pix = NULL;
	}
	return pix;
}

// ------------------------------------------------------------------------------------------------ Schriftproben
static float text_width(fz_font *font, float size, const char *s)
{
	return fz_measure_string(ctx, font, fz_scale(size, size), s, 0, 0, FZ_BIDI_LTR, FZ_LANG_UNSET).e;
}
static void text_line(fz_device *dev, fz_font *font, float size, float x, float y, const char *s, float gray)
{
	float color[3] = { gray, gray, gray };
	fz_text *t = fz_new_text(ctx);

	fz_try(ctx) {
		fz_show_string(ctx, t, font, fz_make_matrix(size, 0, 0, -size, x, y), s, 0, 0, FZ_BIDI_LTR, FZ_LANG_UNSET);
		fz_fill_text(ctx, dev, t, fz_identity, fz_device_rgb(ctx), color, 1, fz_default_color_params);
	}
	fz_always(ctx)
		fz_drop_text(ctx, t);
	fz_catch(ctx)
		fz_rethrow(ctx);
}
// Schriften ohne lateinische Buchstaben zeigen ihre ersten eigenen Zeichen
static const char *sample(fz_font *font, const char *latin, char *buffer, int count)
{
	int n = 0;
	char *p = buffer;

	if (fz_encode_character(ctx, font, 'A') > 0 && fz_encode_character(ctx, font, 'g') > 0)
		return latin;
	for (int u = 0xa1; u < 0x1f900 && n < count; u++) {
		if ((u >= 0x300 && u < 0x370) || (u >= 0xd800 && u < 0xe000) || fz_encode_character(ctx, font, u) <= 0)
			continue;
		p += fz_runetochar(p, u);
		n++;
	}
	*p = 0;
	return n ? buffer : latin;
}
fz_pixmap *draw_font(const char *path, int w, int h, bool sheet, fz_colorspace *cs)
{
	static const char *const rows[] = { "ABCDEFGHIJKLM", "NOPQRSTUVWXYZ", "abcdefghijklm", "nopqrstuvwxyz", "1234567890 &!?€@" };
	char own[256];
	fz_font *font = NULL, *label = NULL;
	fz_device *dev = NULL;
	fz_pixmap *pix = NULL;

	fz_var(font);
	fz_var(label);
	fz_var(dev);
	fz_var(pix);
	fz_try(ctx) {
		font = fz_new_font_from_file(ctx, NULL, path, 0, 1);
		pix = fz_new_pixmap_with_bbox(ctx, cs, (fz_irect){ 0, 0, (int)w, (int)h }, NULL, 1);
		fz_clear_pixmap_with_value(ctx, pix, 255);
		dev = fz_new_draw_device(ctx, fz_identity, pix);
		if (!sheet) {
			const char *s = sample(font, "Ag", own, 2);
			float size = h * .56f, sw = text_width(font, size, s);

			if (sw > w * .8f) {
				size *= w * .8f / sw;
				sw = w * .8f;
			}
			text_line(dev, font, size, (w - sw) / 2, h * .5f + size * .27f, s, .12f);
		} else {
			const char *first = sample(font, rows[0], own, 13);
			int n = first == rows[0] ? 5 : 1;
			float size = h * .115f, y = h * .30f, widest = 1;

			label = fz_new_base14_font(ctx, "Helvetica");
			text_line(dev, label, h * .034f, w * .06f, h * .10f, fz_font_name(ctx, font), .45f);
			for (int i = 0; i < n; i++)
				widest = fz_max(widest, text_width(font, size, i ? rows[i] : first));
			if (widest > w * .88f)
				size *= w * .88f / widest;
			for (int i = 0; i < n; i++, y += h * .145f) {
				const char *s = i ? rows[i] : first;

				text_line(dev, font, size, (w - text_width(font, size, s)) / 2, y, s, .12f);
			}
		}
		fz_close_device(ctx, dev);
	}
	fz_always(ctx) {
		fz_drop_device(ctx, dev);
		fz_drop_font(ctx, label);
		fz_drop_font(ctx, font);
	}
	fz_catch(ctx) {
		fz_ignore_error(ctx);
		fz_drop_pixmap(ctx, pix);
		pix = NULL;
	}
	return pix;
}

// ------------------------------------------------------------------------------------------------ Befehle
static fz_pixmap *small(const char *path, int max)
{
	fz_document *doc = NULL;
	fz_pixmap *pix = NULL;

	if (max < 16 || max > 8192)
		return NULL;
	if (is_font(path))
		return draw_font(path, max, max, false, fz_device_rgb(ctx));
	if (is_bundle(path))
		return draw_bundle(path, max, max, fz_device_rgb(ctx));
	fz_var(doc);
	fz_var(pix);
	fz_try(ctx) {
		doc = open_file(path, NULL);
		pix = draw_page(doc, 0, max, max, fz_device_rgb(ctx));
	}
	fz_always(ctx)
		fz_drop_document(ctx, doc);
	fz_catch(ctx)
		fz_ignore_error(ctx);
	return pix;
}

static int thumb(const char *path, int max, const char *out)
{
	char part[4096];
	fz_pixmap *pix = small(path, max);
	int ok = 0;

	if (!pix || snprintf(part, sizeof part, "%s.%d", out, getpid()) >= (int)sizeof part)
		return 0;
	fz_var(ok);
	fz_try(ctx) {
		fz_save_pixmap_as_png(ctx, pix, part);
		ok = rename(part, out) == 0;
	}
	fz_always(ctx)
		fz_drop_pixmap(ctx, pix);
	fz_catch(ctx)
		fz_ignore_error(ctx);
	if (!ok)
		unlink(part);
	return ok;
}

// "image B H" und die Bildpunkte oder "none"; false, wenn niemand mehr zuhört
static bool emit(fz_pixmap *pix)
{
	if (pix) {
		int w = fz_pixmap_width(ctx, pix), h = fz_pixmap_height(ctx, pix), stride = fz_pixmap_stride(ctx, pix);
		unsigned char *px = fz_pixmap_samples(ctx, pix);

		printf("image %d %d\n", w, h);
		for (int y = 0; y < h; y++)
			fwrite(px + (size_t)y * stride, 4, w, stdout);
		fz_drop_pixmap(ctx, pix);
	} else
		printf("none\n");
	return fflush(stdout) == 0;
}

static int thumbs(void)
{
	char *line = NULL, *path;
	size_t room = 0;
	ssize_t n;
	bool on = true;

	while (on && (n = getline(&line, &room, stdin)) > 0) {
		if (line[n - 1] == '\n')
			line[n - 1] = 0;
		if (!(path = strchr(line, '\t')))
			return 64;
		alarm(20);              // hängt eine Datei, endet der Prozess; der Aufrufer startet einen neuen
		on = emit(small(path + 1, atoi(line)));
		alarm(0);
		fz_empty_store(ctx);
	}
	return 0;
}

static int text(const char *path, int number)
{
	fz_document *doc = NULL;
	fz_buffer *b = NULL;
	fz_output *out = NULL;
	int failed = 0;

	fz_var(doc);
	fz_var(b);
	fz_var(out);
	fz_try(ctx) {
		out = fz_stdout(ctx);
		doc = open_file(path, NULL);
		for (int i = number ? number - 1 : 0, n = number ? number : fz_count_pages(ctx, doc); i < n; i++) {
			b = fz_new_buffer_from_page_number(ctx, doc, i, NULL);
			fz_write_buffer(ctx, out, b);
			fz_drop_buffer(ctx, b);
			b = NULL;
		}
	}
	fz_always(ctx) {
		fz_drop_buffer(ctx, b);
		fz_drop_document(ctx, doc);
	}
	fz_catch(ctx) {
		fprintf(stderr, "clokeos-pdf: %s\n", fz_convert_error(ctx, NULL));
		failed = 1;
	}
	return failed;
}

int main(int argc, char **argv)
{
	if (!(ctx = fz_new_context(NULL, NULL, 96 << 20)))
		return 1;
	fz_set_warning_callback(ctx, quiet, NULL);
	fz_set_error_callback(ctx, quiet, NULL);
	fz_register_document_handlers(ctx);
	if (argc == 5 && !strcmp(argv[1], "thumb")) {
		nice(10);
		alarm(20);
		return !thumb(argv[2], atoi(argv[3]), argv[4]);
	}
	if (argc == 2 && !strcmp(argv[1], "thumbs")) {
		nice(10);
		return thumbs();
	}
	if (argc == 3 && !strcmp(argv[1], "session"))
		return session(argv[2]);
	if (argc >= 3 && !strcmp(argv[1], "text"))
		return text(argv[2], argc > 3 ? atoi(argv[3]) : 0);
	if (argc == 9 && !strcmp(argv[1], "write"))
		return write_picture(argv + 2);
	fprintf(stderr, "clokeos-pdf thumb DATEI PUNKTE BILD.png | thumbs | session DATEI | text DATEI [SEITE] | write ART GUETE B H DPI DATEI EXIF\n");
	return 64;
}
