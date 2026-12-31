// cledit.c - ClokeOS: den Inhalt einer PDF-Seite ändern: vorhandenen Text neu schreiben, schwärzen, beschneiden, Seiten herauslösen
// (Lizenz: AGPL-3.0-or-later wie MuPDF). Befehle der Sitzung, siehe clsession.c
#include "clpdf.h"
#include <mupdf/ucdn.h>
#include <math.h>
#include <string.h>

bool blackened;

// ---- Text an einer Stelle ----

// zusammenhängende Zeichen einer Zeile in derselben Schrift, Größe und Farbe
typedef struct { fz_font *font; float size; uint32_t argb; fz_point from, to, dir; fz_rect box; char text[4096]; } piece;

static bool serifs(fz_font *f)          // das Merkmal im Dokument stimmt oft nicht, der Name meistens schon
{
	static const char *const with[] = { "Times", "Roman", "Georgia", "Garamond", "Minion", "Cambria", "Palatino", "Bookman", "Baskerville", "Caslon", "Charter", "CMR", "Didot",
		"Century", "NimbusRom", "Tinos", "Libertin", "Merriweather", "Playfair", "SourceSerif", "NotoSerif", "PTSerif", "Song", "Ming" };

	for (size_t i = 0; i < sizeof with / sizeof with[0]; i++)
		if (strstr(fz_font_name(ctx, f), with[i]))
			return true;
	return false;
}
static bool same(const fz_stext_char *a, const fz_stext_char *b)
{
	return a->font == b->font && fabsf(a->size - b->size) < .1f && a->argb == b->argb;
}
static bool piece_at(int number, fz_point at, piece *o)
{
	fz_rect r;
	fz_stext_page *t = words(number, &r);
	float best = 1e9f;

	memset(o, 0, sizeof *o);
	at.x += r.x0, at.y += r.y0;
	for (fz_stext_block *b = t->first_block; b; b = b->next)
		for (fz_stext_line *l = b->type == FZ_STEXT_BLOCK_TEXT ? b->u.t.first_line : NULL; l; l = l->next)
			for (fz_stext_char *c = l->first_char, *next; c; c = next) {
				fz_rect box = fz_empty_rect;
				fz_stext_char *last = c;
				size_t n = 0;
				float far;

				for (next = c; next && same(c, next); next = next->next) {
					box = fz_union_rect(box, fz_rect_from_quad(next->quad));
					last = next;
				}
				far = fz_max(fz_max(box.x0 - at.x, at.x - box.x1), fz_max(box.y0 - at.y, at.y - box.y1));
				if (far > 2 || far >= best)
					continue;
				best = far;
				if (o->font)
					fz_drop_font(ctx, o->font);
				o->font = fz_keep_font(ctx, c->font);
				o->size = c->size, o->argb = c->argb, o->from = c->origin, o->dir = l->dir, o->box = box;
				// das Ende liegt auf der Grundlinie unter der rechten Kante des letzten Zeichens
				float wide = (last->quad.lr.x - c->origin.x) * l->dir.x + (last->quad.lr.y - c->origin.y) * l->dir.y;
				o->to = fz_make_point(c->origin.x + l->dir.x * wide, c->origin.y + l->dir.y * wide);
				for (fz_stext_char *k = c; k != next && n < sizeof o->text - 8; k = k->next)
					n += (size_t)fz_runetochar(o->text + n, k->c);
				o->text[n] = 0;
			}
	fz_drop_stext_page(ctx, t);
	return o->font != NULL;
}
void line_at(char *line)                // "line x0 y0 x1 y1 GRUNDLINIE GRÖSSE FARBE STIL TEXT" oder "none"
{
	int number = (int)num(&line);
	fz_point at = { num(&line), num(&line) };
	static piece p;

	needs_pdf();
	if (!piece_at(number, at, &p)) {
		printf("none\n");
		return;
	}
	fz_rect r = bounds(number);
	printf("line %.2f %.2f %.2f %.2f %.2f %.2f %06x %s%s%s%s- ", p.box.x0 - r.x0, p.box.y0 - r.y0, p.box.x1 - r.x0, p.box.y1 - r.y0, p.from.y - r.y0, p.size, p.argb & 0xffffff,
	    fz_font_is_bold(ctx, p.font) ? "b" : "", fz_font_is_italic(ctx, p.font) ? "i" : "", fz_font_is_monospaced(ctx, p.font) ? "m" : "", serifs(p.font) ? "s" : "");
	say(p.text);
	putchar('\n');
	fz_drop_font(ctx, p.font);
}

// ---- Zeichen der Schrift, die im Dokument steckt ----

// Eingebettete Schriften enthalten oft nur die benutzten Zeichen, und wie sie heißen, steht nur im Text der Seite: also mitlesen
typedef struct { fz_device super; fz_font *font; int ucs[1024], gid[1024], n; } listener;

static void hear(fz_context *c, fz_device *dev, const fz_text *text, fz_matrix m, fz_colorspace *cs, const float *color, float alpha, fz_color_params cp)
{
	listener *l = (listener *)dev;

	for (const fz_text_span *s = text->head; s; s = s->next)
		if (s->font == l->font || !strcmp(fz_font_name(c, s->font), fz_font_name(c, l->font)))
			for (int i = 0; i < s->len && l->n < 1024; i++) {
				int k = 0;

				if (s->items[i].ucs <= 0 || s->items[i].gid < 0)
					continue;
				while (k < l->n && l->ucs[k] != s->items[i].ucs)
					k++;
				if (k == l->n)
					l->ucs[k] = s->items[i].ucs, l->gid[k] = s->items[i].gid, l->n++;
			}
}
static void hear_stroke(fz_context *c, fz_device *dev, const fz_text *text, const fz_stroke_state *st, fz_matrix m, fz_colorspace *cs, const float *color, float alpha, fz_color_params cp)
{
	hear(c, dev, text, m, cs, color, alpha, cp);
}
// Nummern der Zeichen in dieser Schrift; false, wenn eines fehlt
static bool glyphs(const listener *l, fz_font *f, const int *u, int n, int *gid)
{
	bool all = true;

	for (int i = 0; i < n; i++) {
		int k = 0;

		while (l && k < l->n && l->ucs[k] != u[i])
			k++;
		gid[i] = l && k < l->n ? l->gid[k] : fz_encode_character(ctx, f, u[i]);
		all &= gid[i] || u[i] == ' ';
	}
	return all;
}
static bool embeddable(fz_font *f)      // als CID-Schrift gehen TrueType und CFF, nicht Type 1 und Type 3
{
	unsigned char *d;

	if (f->t3procs || !f->buffer || fz_buffer_storage(ctx, f->buffer, &d) < 4)
		return false;
	return !(d[0] == '%' || d[0] == 0x80);
}
static void append(pdf_page *p, fz_buffer *b)   // hinter den Inhalt der Seite, dessen Zustand vorher abgeschlossen wird
{
	pdf_obj *old = pdf_dict_get(ctx, p->obj, PDF_NAME(Contents)), *all = pdf_new_array(ctx, pdf, 4);
	fz_buffer *q = fz_new_buffer_from_copied_data(ctx, (const unsigned char *)"q\n", 2);

	pdf_array_push_drop(ctx, all, pdf_add_stream(ctx, pdf, q, NULL, 0));
	fz_drop_buffer(ctx, q);
	if (pdf_is_array(ctx, old))
		for (int i = 0; i < pdf_array_len(ctx, old); i++)
			pdf_array_push(ctx, all, pdf_array_get(ctx, old, i));
	else if (old)
		pdf_array_push(ctx, all, old);
	pdf_array_push_drop(ctx, all, pdf_add_stream(ctx, pdf, b, NULL, 0));
	pdf_dict_put_drop(ctx, p->obj, PDF_NAME(Contents), all);
}
static void write_text(pdf_page *p, piece *o, const listener *l, const char *s)
{
	static const char *const base[] = { "Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique", "Times-Roman", "Times-Bold", "Times-Italic", "Times-BoldItalic",
		"Courier", "Courier-Bold", "Courier-Oblique", "Courier-BoldOblique" };
	bool bold = fz_font_is_bold(ctx, o->font), italic = fz_font_is_italic(ctx, o->font), mono = fz_font_is_monospaced(ctx, o->font), serif = serifs(o->font);
	fz_font *f = NULL, *own = NULL;
	int u[2048], gid[2048], n = 0;
	fz_buffer *b = NULL;
	char name[32];

	while (*s && n < 2048)
		s += fz_chartorune(&u[n], s), n++;
	fz_var(own);
	fz_var(b);
	fz_try(ctx) {
		if (embeddable(o->font) && glyphs(l, o->font, u, n, gid))
			f = o->font;                    // dieselbe Schrift wie vorher
		else {
			f = own = fz_new_base14_font(ctx, base[(mono ? 8 : serif ? 4 : 0) + (italic ? 2 : 0) + (bold ? 1 : 0)]);
			for (int i = 0, all = glyphs(NULL, f, u, n, gid); i < n && !all; i++)
				if (!gid[i] && u[i] != ' ') {           // Chinesisch und anderes, was die Grundschriften nicht haben
					fz_font *other = fz_load_fallback_font(ctx, ucdn_get_script((uint32_t)u[i]), 0, serif, bold, italic);

					if (!other)
						fz_throw(ctx, FZ_ERROR_ARGUMENT, "no font for this text");
					fz_drop_font(ctx, own);
					f = own = fz_keep_font(ctx, other);
					all = 1;
				}
		}
		if (own)
			glyphs(NULL, f, u, n, gid);
		pdf_obj *res = pdf_dict_get_inheritable(ctx, p->obj, PDF_NAME(Resources)), *fonts, *made = pdf_add_cid_font(ctx, pdf, f);
		fz_rect media;
		fz_matrix page, m;

		if (!res)
			pdf_dict_put_drop(ctx, p->obj, PDF_NAME(Resources), res = pdf_new_dict(ctx, pdf, 2));
		if (!(fonts = pdf_dict_get(ctx, res, PDF_NAME(Font))))
			pdf_dict_put_drop(ctx, res, PDF_NAME(Font), fonts = pdf_new_dict(ctx, pdf, 2));
		snprintf(name, sizeof name, "ClE%d", pdf_to_num(ctx, made));
		pdf_dict_puts_drop(ctx, fonts, name, made);
		pdf_page_transform(ctx, p, &media, &page);
		m = fz_make_matrix(o->dir.x, o->dir.y, o->dir.y, -o->dir.x, o->from.x, o->from.y);
		m = fz_concat(m, fz_invert_matrix(page));
		b = fz_new_buffer(ctx, 256 + (size_t)n * 4);
		fz_append_printf(ctx, b, "\nQ\nq\nBT\n/%s %g Tf\n%g %g %g rg\n%g %g %g %g %g %g Tm\n<", name, o->size, (o->argb >> 16 & 255) / 255., (o->argb >> 8 & 255) / 255., (o->argb & 255) / 255.,
		    m.a, m.b, m.c, m.d, m.e, m.f);
		for (int i = 0; i < n; i++)
			fz_append_printf(ctx, b, "%04x", gid[i]);
		fz_append_printf(ctx, b, "> Tj\nET\nQ\n");
		append(p, b);
	}
	fz_always(ctx) {
		fz_drop_font(ctx, own);
		fz_drop_buffer(ctx, b);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
}

// was in diesen Vierecken liegt, aus der Seite entfernen; black: ein schwarzer Balken bleibt, Bilder und Linien darunter verschwinden mit
static void take_out(pdf_page *p, const fz_quad *q, int n, bool black)
{
	pdf_redact_options o = { .black_boxes = black, .image_method = black ? PDF_REDACT_IMAGE_PIXELS : PDF_REDACT_IMAGE_NONE,
		.line_art = black ? PDF_REDACT_LINE_ART_REMOVE_IF_COVERED : PDF_REDACT_LINE_ART_NONE, .text = PDF_REDACT_TEXT_REMOVE };
	pdf_annot *a = pdf_create_annot(ctx, p, PDF_ANNOT_REDACT);

	for (int i = 0; i < n; i++)
		pdf_add_annot_quad_point(ctx, a, q[i]);
	pdf_update_annot(ctx, a);
	pdf_drop_annot(ctx, a);
	pdf_redact_page(ctx, pdf, p, &o);
}
void retype(char *line)                 // SEITE x y TEXT
{
	int number = (int)num(&line);
	fz_point at = { num(&line), num(&line) };
	const char *s = plain(field(&line));
	static piece o;
	listener *l = NULL;
	pdf_page *p = NULL;

	if (!piece_at(number, at, &o))
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "no text there");
	fz_var(l);
	fz_var(p);
	fz_try(ctx) {
		p = pdf_load_page(ctx, pdf, number);
		l = fz_new_derived_device(ctx, listener);
		l->super.fill_text = hear;
		l->super.stroke_text = hear_stroke;
		l->font = o.font;
		fz_run_page_contents(ctx, &p->super, &l->super, fz_identity, NULL);
		fz_close_device(ctx, &l->super);

		// ein schmaler Streifen mitten durch die Zeichen: so bleiben die Zeilen darüber und darunter unberührt
		float wide = hypotf(o.to.x - o.from.x, o.to.y - o.from.y), in = fz_min(.4f, wide / 8);
		fz_point up = { o.dir.y * o.size, -o.dir.x * o.size }, a = { o.from.x + o.dir.x * in, o.from.y + o.dir.y * in }, b = { o.to.x - o.dir.x * in, o.to.y - o.dir.y * in };
		fz_quad q = { { a.x + up.x * .3f, a.y + up.y * .3f }, { b.x + up.x * .3f, b.y + up.y * .3f }, { a.x + up.x * .1f, a.y + up.y * .1f }, { b.x + up.x * .1f, b.y + up.y * .1f } };

		take_out(p, &q, 1, false);
		if (*s)
			write_text(p, &o, l, s);
	}
	fz_always(ctx) {
		if (l)
			fz_drop_device(ctx, &l->super);
		fz_drop_font(ctx, o.font);
		if (p)
			fz_drop_page(ctx, &p->super);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
}
void redact(char *line)                 // SEITE x0,y0,x1,y1;…
{
	int number = (int)num(&line), n = 0;
	char *shape = field(&line);
	pdf_page *p = pdf_load_page(ctx, pdf, number);
	fz_quad q[512];

	fz_try(ctx) {
		fz_rect r = fz_bound_page(ctx, &p->super);

		for (char *one; n < 512 && (one = strsep(&shape, ";"));)
			if (*one)
				q[n++] = fz_quad_from_rect(fz_translate_rect(rect(one), r.x0, r.y0));
		if (n) {
			take_out(p, q, n, true);
			blackened = true;
		}
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
}
void crop(char *line)                   // SEITE x0,y0,x1,y1 oder "all" für die ganze Seite
{
	int number = (int)num(&line);
	const char *shape = field(&line);
	pdf_page *p = pdf_load_page(ctx, pdf, number);

	fz_try(ctx) {
		fz_rect r = fz_bound_page(ctx, &p->super);

		if (!strcmp(shape, "all"))
			pdf_dict_del(ctx, p->obj, PDF_NAME(CropBox));
		else {
			fz_rect to = fz_intersect_rect(fz_translate_rect(rect(shape), r.x0, r.y0), r);

			if (to.x1 - to.x0 < 8 || to.y1 - to.y0 < 8)
				fz_throw(ctx, FZ_ERROR_ARGUMENT, "too small");
			pdf_set_page_box(ctx, p, FZ_CROP_BOX, to);
		}
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
}
void extract(char *line)                // I,J,… DATEI
{
	char *list = field(&line);
	const char *path = plain(field(&line));
	pdf_document *to = pdf_create_document(ctx);
	pdf_graft_map *map = NULL;
	pdf_write_options o = pdf_default_write_options;

	fz_var(map);
	fz_try(ctx) {
		map = pdf_new_graft_map(ctx, to);
		for (char *s; (s = strsep(&list, ","));)
			if (*s)
				pdf_graft_mapped_page(ctx, map, -1, pdf, atoi(s));
		o.do_garbage = 1;
		o.do_compress = o.do_compress_images = o.do_compress_fonts = 1;
		pdf_save_document(ctx, to, path, &o);
	}
	fz_always(ctx) {
		pdf_drop_graft_map(ctx, map);
		pdf_drop_document(ctx, to);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
}
