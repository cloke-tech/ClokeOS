// clsession.c - ClokeOS: ein geöffnetes Dokument für die Vorschau (Lizenz: AGPL-3.0-or-later wie MuPDF)
//
// Befehle zeilenweise auf der Eingabe, die Felder mit Tab getrennt; in Texten stehen \n, \t und \\ für Zeilenende, Tab und Schrägstrich.
// Koordinaten sind Punkte auf der Seite, wie man sie sieht, von links oben. Jeder Befehl bekommt genau eine Antwort.
//
//   (Anfang) / password PW / sizes     "locked" oder "kind pdf|other", "pages N", N Zeilen "size B H", "ready"
//   page I B H X Y b h [clear]         Seite in der Größe B x H, davon der Ausschnitt: "image b h" und die Bildpunkte (BGRA) oder "none"
//   select I x0 y0 x1 y1 0|1|2         Text von Punkt zu Punkt (Zeichen, Wörter, Zeilen): "quads N", N Zeilen "x0 y0 x1 y1", "text TEXT"
//   search TEXT                        "hits N", N Zeilen "SEITE x0 y0 x1 y1"
//   links I                            "links N", N Zeilen "x0 y0 x1 y1 page|uri ZIEL"
//   outline                            "outline N", N Zeilen "EBENE SEITE Y TITEL"
//   objects I                          "objects N", N Zeilen "NUMMER ART x0 y0 x1 y1 FARBE BREITE MERKMALE TEXT"
//   info / text I                      "info N", N Zeilen "NAME WERT" / "text TEXT"
// Nur in PDF, Antwort "ok …" oder "error GRUND":
//   add I ART FARBE BREITE DECKKRAFT GEOMETRIE TEXT      highlight underline strikeout squiggly (Rechtecke x0,y0,x1,y1;…) ink (Striche
//                                      x,y x,y …;…) rect oval line arrow text note image (Text = Datei): "ok NUMMER"
//   change I NUMMER rect|color|fill|width|opacity|text|size WERT        delete I NUMMER        field I NUMMER WERT
//   rotate I,J,… GRAD     remove I,J,…     move I,J,… VOR     insert VOR DATEI     blank VOR B H        "ok SEITEN"
//   undo / redo / state                "ok SEITEN" / "state KANN_ZURÜCK KANN_VOR GEÄNDERT"
//   line I x y                         Text dort: "line x0 y0 x1 y1 GRUNDLINIE GRÖSSE FARBE STIL TEXT" oder "none"
//   retype I x y TEXT                  diesen Text neu schreiben, möglichst in seiner Schrift; leer: entfernen
//   redact I x0,y0,x1,y1;…             schwärzen, was darunter liegt, ist weg       crop I x0,y0,x1,y1|all     beschneiden
//   extract I,J,… DATEI                diese Seiten als eigenes Dokument
//   save DATEI [keep|none|lock KENNWORT]   auch über das Original, das bleibt bis zum Schluss heil
//   convert DATEI                      jedes Dokument als PDF sichern
#include "clpdf.h"
#include <errno.h>
#include <math.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define LISTS 12        // so viele Seiten bleiben gelesen im Speicher

static fz_document *doc;
pdf_document *pdf;
static char *file;
static bool sheet;      // eine Schrift: eine Seite mit dem Alphabet
static int saved;       // Schritt im Verlauf, der auf der Platte steht
static struct { fz_display_list *list; int page; unsigned used; } lists[LISTS];
static unsigned clock_;

// ---- Zeilen ----

char *field(char **line)
{
	char *s = *line, *tab = s ? strchr(s, '\t') : NULL;

	if (tab)
		*tab++ = 0;
	*line = tab;
	return s ? s : (char *)"";
}
float num(char **line) { return strtof(field(line), NULL); }
char *plain(char *s)
{
	char *d = s;

	if (!*s)                        // ein fehlendes Feld liegt im festen Speicher
		return s;
	for (char *p = s; *p; p++)
		*d++ = *p != '\\' || !p[1] ? *p : *++p == 'n' ? '\n' : *p == 't' ? '\t' : *p;
	*d = 0;
	return s;
}
void say(const char *s)
{
	for (; s && *s; s++)
		switch (*s) {
		case '\n': fputs("\\n", stdout); break;
		case '\t': fputs("\\t", stdout); break;
		case '\r': break;
		case '\\': fputs("\\\\", stdout); break;
		default: putchar(*s);
		}
}
static unsigned color(const char *s, float c[3])
{
	unsigned v = (unsigned)strtoul(*s == '#' ? s + 1 : s, NULL, 16);

	for (int i = 0; i < 3; i++)
		c[i] = (v >> (16 - 8 * i) & 255) / 255.f;
	return v;
}
fz_rect rect(const char *s)
{
	fz_rect r = fz_empty_rect;

	if (sscanf(s, "%f,%f,%f,%f", &r.x0, &r.y0, &r.x1, &r.y1) != 4)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "bad rectangle");
	return r;
}

// ---- Seiten ----

void forget(int page)        // -1 = alle
{
	for (int i = 0; i < LISTS; i++)
		if (lists[i].list && (page < 0 || lists[i].page == page)) {
			fz_drop_display_list(ctx, lists[i].list);
			lists[i].list = NULL;
		}
}
static fz_display_list *read_page(int number)
{
	int old = 0;

	for (int i = 0; i < LISTS; i++) {
		if (lists[i].list && lists[i].page == number) {
			lists[i].used = ++clock_;
			return lists[i].list;
		}
		if (!lists[i].list || (lists[old].list && lists[i].used < lists[old].used))
			old = i;
	}
	fz_display_list *l = fz_new_display_list_from_page_number(ctx, doc, number);
	fz_drop_display_list(ctx, lists[old].list);
	lists[old].list = l;
	lists[old].page = number;
	lists[old].used = ++clock_;
	return l;
}
fz_rect bounds(int number)
{
	fz_page *p = fz_load_page(ctx, doc, number);
	fz_rect r = fz_empty_rect;

	fz_try(ctx)
		r = fz_bound_page(ctx, p);
	fz_always(ctx)
		fz_drop_page(ctx, p);
	fz_catch(ctx)
		fz_rethrow(ctx);
	return r;
}
static void sizes(void)
{
	int n = sheet ? 1 : fz_count_pages(ctx, doc);

	printf("kind %s\npages %d\n", pdf ? "pdf" : "other", n);
	for (int i = 0; i < n; i++) {
		fz_rect r = { 0, 0, 595, 842 };

		if (sheet)
			r.x1 = 720, r.y1 = 460;
		else {
			fz_try(ctx)
				r = bounds(i);
			fz_catch(ctx)
				fz_ignore_error(ctx);
		}
		printf("size %.2f %.2f\n", fz_max(1, r.x1 - r.x0), fz_max(1, r.y1 - r.y0));
	}
	printf("ready\n");
}
static bool enter(const char *password)
{
	bool ok = false;

	fz_try(ctx) {
		if ((sheet = is_font(file)))
			fz_drop_font(ctx, fz_new_font_from_file(ctx, NULL, file, 0, 1));
		else {
			doc = open_file(file, password);
			pdf = pdf_specifics(ctx, doc);
		}
		if (pdf) {
			pdf_enable_journal(ctx, pdf);
			saved = 0;
		}
		sizes();
		ok = true;
	}
	fz_catch(ctx) {
		bool locked = !strcmp(fz_caught_message(ctx), "password");

		fz_ignore_error(ctx);
		fz_drop_document(ctx, doc);
		doc = NULL;
		pdf = NULL;
		printf("%s\n", locked ? "locked" : "failed");
		ok = locked;
	}
	return ok;
}

static void page(char *line)
{
	int number = (int)num(&line), W = (int)num(&line), H = (int)num(&line), X = (int)num(&line), Y = (int)num(&line);
	int w = (int)num(&line), h = (int)num(&line);
	bool clear = *field(&line) != 0;        // ohne weißes Papier
	fz_pixmap *pix = NULL;
	fz_device *dev = NULL;

	if (w < 1 || h < 1 || w > 60000 || h > 60000 || (int64_t)w * h > 400 << 20 || W < 1 || H < 1)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "bad size");
	fz_var(pix);
	fz_var(dev);
	fz_try(ctx) {
		fz_irect box = { X, Y, X + w, Y + h };

		if (sheet) {
			pix = draw_font(file, W, H, true, fz_device_bgr(ctx));
			int pw = pix ? fz_pixmap_width(ctx, pix) : 0, ph = pix ? fz_pixmap_height(ctx, pix) : 0;

			printf("image %d %d\n", w, h);
			for (int y = Y; y < Y + h; y++)
				for (int x = X; x < X + w; x++)
					fwrite(x >= 0 && y >= 0 && x < pw && y < ph ? fz_pixmap_samples(ctx, pix) + (ptrdiff_t)y * fz_pixmap_stride(ctx, pix) + x * 4 : (const unsigned char *)"\377\377\377\377", 1, 4, stdout);
			fz_drop_pixmap(ctx, pix);
			pix = NULL;
			fz_throw(ctx, FZ_ERROR_ABORT, "drawn");
		}
		fz_display_list *l = read_page(number);
		fz_rect r = fz_bound_display_list(ctx, l);
		fz_matrix m = fz_concat(fz_translate(-r.x0, -r.y0), fz_scale(W / fz_max(1, r.x1 - r.x0), H / fz_max(1, r.y1 - r.y0)));

		pix = fz_new_pixmap_with_bbox(ctx, fz_device_bgr(ctx), box, NULL, 1);
		if (clear)
			fz_clear_pixmap(ctx, pix);
		else
			fz_clear_pixmap_with_value(ctx, pix, 255);
		dev = fz_new_draw_device(ctx, fz_identity, pix);
		fz_try(ctx)
			fz_run_display_list(ctx, l, dev, m, fz_rect_from_irect(box), NULL);
		fz_catch(ctx)
			fz_ignore_error(ctx);           // was schon da ist, bleibt stehen
		fz_close_device(ctx, dev);
		printf("image %d %d\n", w, h);
		for (int y = 0; y < h; y++)
			fwrite(fz_pixmap_samples(ctx, pix) + (ptrdiff_t)y * fz_pixmap_stride(ctx, pix), 4, (size_t)w, stdout);
	}
	fz_always(ctx) {
		fz_drop_device(ctx, dev);
		fz_drop_pixmap(ctx, pix);
	}
	fz_catch(ctx) {
		if (!sheet)
			fz_rethrow(ctx);
		fz_ignore_error(ctx);
	}
}

// ---- Text ----

fz_stext_page *words(int number, fz_rect *r)
{
	fz_stext_options o = { .flags = FZ_STEXT_PRESERVE_WHITESPACE | FZ_STEXT_DEHYPHENATE };

	*r = bounds(number);
	return fz_new_stext_page_from_page_number(ctx, doc, number, &o);
}
static void quads(const fz_quad *q, int n, fz_rect r)
{
	for (int i = 0; i < n; i++) {
		fz_rect b = fz_rect_from_quad(q[i]);

		printf("%.2f %.2f %.2f %.2f\n", b.x0 - r.x0, b.y0 - r.y0, b.x1 - r.x0, b.y1 - r.y0);
	}
}
static void selected(char *line)
{
	int number = (int)num(&line), n;
	fz_point a = { num(&line), num(&line) }, b;
	fz_rect r;
	fz_stext_page *t;
	char *s = NULL;
	static fz_quad q[2000];

	b.x = num(&line);
	b.y = num(&line);
	int mode = (int)num(&line);
	t = words(number, &r);
	fz_var(s);
	fz_try(ctx) {
		a.x += r.x0, a.y += r.y0, b.x += r.x0, b.y += r.y0;
		if (mode)
			fz_snap_selection(ctx, t, &a, &b, mode == 1 ? FZ_SELECT_WORDS : FZ_SELECT_LINES);
		n = fz_highlight_selection(ctx, t, a, b, q, 2000);
		s = fz_copy_selection(ctx, t, a, b, 0);
		printf("quads %d\n", n);
		quads(q, n, r);
		printf("text\t");
		say(s);
		putchar('\n');
	}
	fz_always(ctx) {
		fz_free(ctx, s);
		fz_drop_stext_page(ctx, t);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
}
static void search(char *line)
{
	static fz_quad q[500];
	static int mark[500];
	struct { int page; fz_rect r; } *v = NULL;
	int count = 0, room = 0, pages = fz_count_pages(ctx, doc);
	char *what = plain(field(&line));

	for (int i = 0; *what && i < pages && count < 5000; i++) {
		int n = 0;
		fz_rect r = fz_empty_rect;

		fz_try(ctx) {
			r = bounds(i);
			n = fz_search_page_number(ctx, doc, i, what, mark, q, 500);
		}
		fz_catch(ctx)
			fz_ignore_error(ctx);
		for (int k = 0; k < n; k++) {
			if (count == room) {
				void *more = realloc(v, (size_t)(room = room * 2 + 64) * sizeof *v);

				if (!more)
					break;
				v = more;
			}
			v[count].page = i;
			v[count++].r = fz_translate_rect(fz_rect_from_quad(q[k]), -r.x0, -r.y0);
		}
	}
	printf("hits %d\n", count);
	for (int i = 0; i < count; i++)
		printf("%d %.2f %.2f %.2f %.2f\n", v[i].page, v[i].r.x0, v[i].r.y0, v[i].r.x1, v[i].r.y1);
	free(v);
}
static void links(char *line)
{
	int number = (int)num(&line), n = 0;
	fz_page *p = fz_load_page(ctx, doc, number);
	fz_link *l = NULL;

	fz_var(l);
	fz_try(ctx) {
		fz_rect r = fz_bound_page(ctx, p);

		l = fz_load_links(ctx, p);
		for (fz_link *k = l; k; k = k->next)
			n++;
		printf("links %d\n", n);
		for (fz_link *k = l; k; k = k->next) {
			bool out = fz_is_external_link(ctx, k->uri);

			printf("%.2f\t%.2f\t%.2f\t%.2f\t%s\t", k->rect.x0 - r.x0, k->rect.y0 - r.y0, k->rect.x1 - r.x0, k->rect.y1 - r.y0, out ? "uri" : "page");
			if (out)
				say(k->uri);
			else
				printf("%d", fz_page_number_from_location(ctx, doc, fz_resolve_link(ctx, doc, k->uri, NULL, NULL)));
			putchar('\n');
		}
	}
	fz_always(ctx) {
		fz_drop_link(ctx, l);
		fz_drop_page(ctx, p);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
}
static int headings(fz_outline *o, int level, bool print)
{
	int n = 0;

	for (; o && n < 20000; o = o->next) {
		n++;
		if (print) {
			printf("%d\t%d\t%g\t", level, fz_page_number_from_location(ctx, doc, o->page), isfinite(o->y) && o->y > 0 ? o->y : 0);
			say(o->title ? o->title : "");
			putchar('\n');
		}
		if (level < 12)
			n += headings(o->down, level + 1, print);
	}
	return n;
}
static void outline(void)
{
	fz_outline *o = fz_load_outline(ctx, doc);

	fz_try(ctx) {
		printf("outline %d\n", headings(o, 0, false));
		headings(o, 0, true);
	}
	fz_always(ctx)
		fz_drop_outline(ctx, o);
	fz_catch(ctx)
		fz_rethrow(ctx);
}
static void info(void)
{
	static const char *const keys[][2] = { { "format", FZ_META_FORMAT }, { "encryption", FZ_META_ENCRYPTION }, { "title", FZ_META_INFO_TITLE }, { "author", FZ_META_INFO_AUTHOR },
		{ "subject", FZ_META_INFO_SUBJECT }, { "keywords", FZ_META_INFO_KEYWORDS }, { "creator", FZ_META_INFO_CREATOR }, { "producer", FZ_META_INFO_PRODUCER },
		{ "created", FZ_META_INFO_CREATIONDATE }, { "modified", FZ_META_INFO_MODIFICATIONDATE } };
	char v[sizeof keys / sizeof keys[0]][1000];
	int n = 0;

	for (size_t i = 0; i < sizeof keys / sizeof keys[0]; i++) {
		v[i][0] = 0;
		fz_try(ctx)
			fz_lookup_metadata(ctx, doc, keys[i][1], v[i], sizeof v[i]);
		fz_catch(ctx)
			fz_ignore_error(ctx);
		n += v[i][0] != 0;
	}
	printf("info %d\n", n);
	for (size_t i = 0; i < sizeof keys / sizeof keys[0]; i++)
		if (v[i][0]) {
			printf("%s\t", keys[i][0]);
			say(v[i]);
			putchar('\n');
		}
}
static void text_of(char *line)
{
	fz_rect r;
	fz_stext_page *t = words((int)num(&line), &r);
	fz_buffer *b = NULL;

	fz_var(b);
	fz_try(ctx) {
		b = fz_new_buffer_from_stext_page(ctx, t);
		printf("text\t");
		say(fz_string_from_buffer(ctx, b));
		putchar('\n');
	}
	fz_always(ctx) {
		fz_drop_buffer(ctx, b);
		fz_drop_stext_page(ctx, t);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
}

// ---- Anmerkungen und Formulare ----

static const struct { const char *name; enum pdf_annot_type type; } kinds[] = {
	{ "highlight", PDF_ANNOT_HIGHLIGHT }, { "underline", PDF_ANNOT_UNDERLINE }, { "strikeout", PDF_ANNOT_STRIKE_OUT }, { "squiggly", PDF_ANNOT_SQUIGGLY },
	{ "ink", PDF_ANNOT_INK }, { "rect", PDF_ANNOT_SQUARE }, { "oval", PDF_ANNOT_CIRCLE }, { "line", PDF_ANNOT_LINE }, { "arrow", PDF_ANNOT_LINE },
	{ "text", PDF_ANNOT_FREE_TEXT }, { "note", PDF_ANNOT_TEXT }, { "image", PDF_ANNOT_STAMP },
};
#define KINDS (int)(sizeof kinds / sizeof kinds[0])

void needs_pdf(void)
{
	if (!pdf)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "not a PDF");
}
static pdf_annot *find(pdf_page *p, int id)
{
	for (int part = 0; part < 2; part++)
		for (pdf_annot *a = part ? pdf_first_widget(ctx, p) : pdf_first_annot(ctx, p); a; a = part ? pdf_next_widget(ctx, a) : pdf_next_annot(ctx, a))
			if (pdf_to_num(ctx, pdf_annot_obj(ctx, a)) == id)
				return a;
	fz_throw(ctx, FZ_ERROR_ARGUMENT, "no such object");
}
static void one(pdf_annot *a, bool widget, fz_rect r)
{
	fz_rect b = pdf_bound_annot(ctx, a);
	const char *kind = NULL, *value = "";
	unsigned c = 0;
	float width = 0, v[4] = { 0, 0, 0, 0 };
	int n = 0, flags = 0;

	if (widget) {
		static const char *const names[] = { "field-other", "field-button", "field-check", "field-choice", "field-choice", "field-radio", "field-sign", "field-text" };
		int t = pdf_widget_type(ctx, a);

		kind = t >= 0 && t < 8 ? names[t] : "field-other";
		value = pdf_annot_field_value(ctx, a);
		flags = (pdf_widget_is_readonly(ctx, a) ? 1 : 0) | (t == PDF_WIDGET_TYPE_TEXT && pdf_annot_field_flags(ctx, a) & PDF_TX_FIELD_IS_MULTILINE ? 2 : 0);
		if (t == PDF_WIDGET_TYPE_CHECKBOX || t == PDF_WIDGET_TYPE_RADIOBUTTON)
			value = strcmp(pdf_dict_get_name(ctx, pdf_annot_obj(ctx, a), PDF_NAME(AS)), "Off") ? pdf_dict_get_name(ctx, pdf_annot_obj(ctx, a), PDF_NAME(AS)) : "";
	} else {
		enum pdf_annot_type t = pdf_annot_type(ctx, a);

		for (int i = 0; i < KINDS && !kind; i++)
			if (kinds[i].type == t)
				kind = kinds[i].name;
		if (t == PDF_ANNOT_LINE && pdf_annot_line_end_style(ctx, a) != PDF_ANNOT_LE_NONE)
			kind = "arrow";
		if (!kind)
			kind = t == PDF_ANNOT_POPUP || t == PDF_ANNOT_LINK ? "hidden" : "other";
		value = pdf_annot_contents(ctx, a);
		if (t == PDF_ANNOT_FREE_TEXT) {
			const char *font;

			pdf_annot_default_appearance(ctx, a, &font, &width, &n, v);
		} else {
			pdf_annot_color(ctx, a, &n, v);
			if (pdf_annot_has_border(ctx, a))
				width = pdf_annot_border_width(ctx, a);
		}
	}
	if (n == 1)
		v[1] = v[2] = v[0];
	for (int i = 0; i < 3; i++)
		c = c << 8 | (unsigned)(fz_clamp(v[i], 0, 1) * 255 + .5f);
	printf("%d\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%06x\t%.2f\t%d\t", pdf_to_num(ctx, pdf_annot_obj(ctx, a)), kind, b.x0 - r.x0, b.y0 - r.y0, b.x1 - r.x0, b.y1 - r.y0, c, width, flags);
	say(value);
	if (widget && pdf_widget_type(ctx, a) >= PDF_WIDGET_TYPE_COMBOBOX && pdf_widget_type(ctx, a) <= PDF_WIDGET_TYPE_LISTBOX) {
		const char *options[200];
		int count = pdf_choice_widget_options(ctx, a, 0, NULL);

		if (count > 0 && count <= 200) {
			pdf_choice_widget_options(ctx, a, 0, options);
			for (int i = 0; i < count; i++) {
				putchar('\t');
				say(options[i]);
			}
		}
	}
	putchar('\n');
}
static void objects(char *line)
{
	int number = (int)num(&line), n = 0;
	pdf_page *p;

	if (!pdf) {
		printf("objects 0\n");
		return;
	}
	p = pdf_load_page(ctx, pdf, number);
	fz_try(ctx) {
		fz_rect r = fz_bound_page(ctx, &p->super);

		for (pdf_annot *a = pdf_first_annot(ctx, p); a; a = pdf_next_annot(ctx, a))
			n++;
		for (pdf_annot *a = pdf_first_widget(ctx, p); a; a = pdf_next_widget(ctx, a))
			n++;
		printf("objects %d\n", n);
		for (pdf_annot *a = pdf_first_annot(ctx, p); a; a = pdf_next_annot(ctx, a))
			one(a, false, r);
		for (pdf_annot *a = pdf_first_widget(ctx, p); a; a = pdf_next_widget(ctx, a))
			one(a, true, r);
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
}

static void ink(pdf_annot *a, char *s, fz_rect r)
{
	for (char *stroke; (stroke = strsep(&s, ";"));) {
		bool begun = false;
		float x, y;
		int used;

		for (; sscanf(stroke, " %f,%f%n", &x, &y, &used) == 2; stroke += used) {
			if (!begun)
				pdf_add_annot_ink_list_stroke(ctx, a);
			begun = true;
			pdf_add_annot_ink_list_stroke_vertex(ctx, a, fz_make_point(x + r.x0, y + r.y0));
		}
	}
}
// ein Textfeld ist immer groß genug für seinen Text: breiter bis zum Rand der Seite (nur mit wide), danach mehr Zeilen
static void roomy(pdf_annot *a, fz_rect page, bool wide)
{
	const char *text = pdf_annot_contents(ctx, a), *name;
	float size, c[4], widest = 0, w = 0, word = 0, limit;
	int n, rows = 1;
	fz_rect at = pdf_annot_rect(ctx, a);
	fz_font *f = fz_new_base14_font(ctx, "Helvetica");

	pdf_annot_default_appearance(ctx, a, &name, &size, &n, c);
	for (int pass = 0; pass < 2; pass++) {
		limit = at.x1 - at.x0;
		w = word = 0;
		for (const char *p = text; *p;) {
			fz_font *g = NULL;
			int rune, glyph;
			float step;

			p += fz_chartorune(&rune, p);
			if (rune == '\r')
				continue;
			if (rune == '\n') {
				rows += pass;
				w = word = 0;
				continue;
			}
			glyph = fz_encode_character_with_fallback(ctx, f, rune, 0, 0, &g);
			step = fz_advance_glyph(ctx, g ? g : f, glyph, 0) * size;
			w += step;
			word = rune == ' ' ? 0 : word + step;
			widest = fz_max(widest, w);
			if (pass && w > limit && rune != ' ')
				rows++, w = word < limit ? word : step;
		}
		if (!pass && wide)
			at.x1 = fz_min(fz_max(at.x1, at.x0 + widest + size * .2f), fz_max(page.x1 - 6, at.x0 + size));
	}
	at.y1 = fz_max(at.y1, at.y0 + (rows * 1.2f + .15f) * size);
	pdf_set_annot_rect(ctx, a, at);
	fz_drop_font(ctx, f);
}
static int add(char *line)
{
	int number = (int)num(&line), k = 0, id = 0;
	const char *name = field(&line);
	float c[3], width, opacity;
	char *shape, *words_;
	pdf_page *p;
	fz_image *image = NULL;

	color(field(&line), c);
	width = num(&line);
	opacity = num(&line);
	shape = field(&line);
	words_ = plain(field(&line));
	while (k < KINDS && strcmp(kinds[k].name, name))
		k++;
	if (k == KINDS)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "unknown kind");
	p = pdf_load_page(ctx, pdf, number);
	fz_var(image);
	fz_try(ctx) {
		fz_rect r = fz_bound_page(ctx, &p->super);
		enum pdf_annot_type t = kinds[k].type;
		pdf_annot *a = pdf_create_annot(ctx, p, t);

		if (t == PDF_ANNOT_HIGHLIGHT || t == PDF_ANNOT_UNDERLINE || t == PDF_ANNOT_STRIKE_OUT || t == PDF_ANNOT_SQUIGGLY) {
			for (char *one; (one = strsep(&shape, ";"));)
				if (*one)
					pdf_add_annot_quad_point(ctx, a, fz_quad_from_rect(fz_translate_rect(rect(one), r.x0, r.y0)));
		} else if (t == PDF_ANNOT_INK)
			ink(a, shape, r);
		else if (t == PDF_ANNOT_LINE) {
			fz_rect l = fz_translate_rect(rect(shape), r.x0, r.y0);

			pdf_set_annot_line(ctx, a, fz_make_point(l.x0, l.y0), fz_make_point(l.x1, l.y1));
			if (!strcmp(name, "arrow")) {
				pdf_set_annot_line_end_style(ctx, a, PDF_ANNOT_LE_CLOSED_ARROW);
				pdf_set_annot_interior_color(ctx, a, 3, c);
			}
		} else
			pdf_set_annot_rect(ctx, a, fz_translate_rect(rect(shape), r.x0, r.y0));
		if (t == PDF_ANNOT_FREE_TEXT) {
			pdf_set_annot_default_appearance(ctx, a, "Helv", width > 0 ? width : 14, 3, c);
			pdf_set_annot_border_width(ctx, a, 0);
		} else if (t == PDF_ANNOT_STAMP) {
			image = fz_new_image_from_file(ctx, words_);
			pdf_set_annot_stamp_image(ctx, a, image);
			pdf_set_annot_rect(ctx, a, fz_translate_rect(rect(shape), r.x0, r.y0));
		} else {
			pdf_set_annot_color(ctx, a, 3, c);
			if (pdf_annot_has_border(ctx, a) && width > 0)
				pdf_set_annot_border_width(ctx, a, width);
		}
		if (*words_ && t != PDF_ANNOT_STAMP)
			pdf_set_annot_contents(ctx, a, words_);
		if (t == PDF_ANNOT_FREE_TEXT)
			roomy(a, r, true);
		if (opacity > 0 && opacity < 1)
			pdf_set_annot_opacity(ctx, a, opacity);
		pdf_update_annot(ctx, a);
		id = pdf_to_num(ctx, pdf_annot_obj(ctx, a));
		pdf_update_page(ctx, p);
	}
	fz_always(ctx) {
		fz_drop_image(ctx, image);
		fz_drop_page(ctx, &p->super);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
	return id;
}
// verschieben und vergrößern: Striche, Linien und markierter Text haben eigene Punkte, die mitwandern
static void reshape(pdf_annot *a, fz_rect to)
{
	fz_rect from = pdf_bound_annot(ctx, a);
	fz_matrix m = fz_concat(fz_translate(-from.x0, -from.y0), fz_concat(fz_scale((to.x1 - to.x0) / fz_max(1, from.x1 - from.x0), (to.y1 - to.y0) / fz_max(1, from.y1 - from.y0)),
	                        fz_translate(to.x0, to.y0)));

	if (pdf_annot_has_ink_list(ctx, a)) {
		int strokes = pdf_annot_ink_list_count(ctx, a), all = 0, *count = fz_malloc_array(ctx, strokes + 1, int);
		fz_point *v = NULL;

		fz_var(v);
		fz_try(ctx) {
			for (int i = 0; i < strokes; i++)
				all += count[i] = pdf_annot_ink_list_stroke_count(ctx, a, i);
			v = fz_malloc_array(ctx, all + 1, fz_point);
			for (int i = 0, n = 0; i < strokes; i++)
				for (int k = 0; k < count[i]; k++)
					v[n++] = fz_transform_point(pdf_annot_ink_list_stroke_vertex(ctx, a, i, k), m);
			pdf_set_annot_ink_list(ctx, a, strokes, count, v);
		}
		fz_always(ctx) {
			fz_free(ctx, count);
			fz_free(ctx, v);
		}
		fz_catch(ctx)
			fz_rethrow(ctx);
	} else if (pdf_annot_has_line(ctx, a)) {
		fz_point p, q;

		pdf_annot_line(ctx, a, &p, &q);
		pdf_set_annot_line(ctx, a, fz_transform_point(p, m), fz_transform_point(q, m));
	} else if (pdf_annot_has_rect(ctx, a))
		pdf_set_annot_rect(ctx, a, to);
}
static void change(char *line)
{
	int number = (int)num(&line), id = (int)num(&line);
	const char *key = field(&line);
	char *value = plain(field(&line));
	pdf_page *p = pdf_load_page(ctx, pdf, number);

	fz_try(ctx) {
		pdf_annot *a = find(p, id);
		fz_rect r = fz_bound_page(ctx, &p->super);
		float c[4], size;
		const char *font;
		int n;

		if (!strcmp(key, "rect"))
			reshape(a, fz_translate_rect(rect(value), r.x0, r.y0));
		else if (!strcmp(key, "text"))
			pdf_set_annot_contents(ctx, a, value);
		else if (!strcmp(key, "width"))
			pdf_set_annot_border_width(ctx, a, strtof(value, NULL));
		else if (!strcmp(key, "opacity"))
			pdf_set_annot_opacity(ctx, a, strtof(value, NULL));
		else if (!strcmp(key, "fill")) {
			color(value, c);
			pdf_set_annot_interior_color(ctx, a, *value ? 3 : 0, c);
		} else if (pdf_annot_has_default_appearance(ctx, a)) {
			pdf_annot_default_appearance(ctx, a, &font, &size, &n, c);
			if (!strcmp(key, "size"))
				size = strtof(value, NULL);
			else
				color(value, c), n = 3;
			pdf_set_annot_default_appearance(ctx, a, font, size, n, c);
		} else if (!strcmp(key, "color")) {
			color(value, c);
			pdf_set_annot_color(ctx, a, 3, c);
			if (pdf_annot_has_line(ctx, a) && pdf_annot_line_end_style(ctx, a) != PDF_ANNOT_LE_NONE)
				pdf_set_annot_interior_color(ctx, a, 3, c);
		}
		if (pdf_annot_type(ctx, a) == PDF_ANNOT_FREE_TEXT && (!strcmp(key, "rect") || !strcmp(key, "text") || !strcmp(key, "size")))
			roomy(a, r, *key != 'r');
		pdf_update_annot(ctx, a);
		pdf_update_page(ctx, p);
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
}
static void drop(char *line)
{
	int number = (int)num(&line), id = (int)num(&line);
	pdf_page *p = pdf_load_page(ctx, pdf, number);

	fz_try(ctx) {
		pdf_delete_annot(ctx, p, find(p, id));
		pdf_update_page(ctx, p);
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(number);
}
static void fill(char *line)
{
	int number = (int)num(&line), id = (int)num(&line);
	char *value = plain(field(&line));
	pdf_page *p = pdf_load_page(ctx, pdf, number);

	fz_try(ctx) {
		pdf_annot *a = find(p, id);
		int t = pdf_widget_type(ctx, a);

		if (pdf_widget_is_readonly(ctx, a))
			fz_throw(ctx, FZ_ERROR_ARGUMENT, "read-only field");
		if (t == PDF_WIDGET_TYPE_CHECKBOX || t == PDF_WIDGET_TYPE_RADIOBUTTON)
			pdf_toggle_widget(ctx, a);
		else if (t == PDF_WIDGET_TYPE_COMBOBOX || t == PDF_WIDGET_TYPE_LISTBOX)
			pdf_set_choice_field_value(ctx, a, value);
		else if (t == PDF_WIDGET_TYPE_TEXT)
			pdf_set_text_field_value(ctx, a, value);
		pdf_update_page(ctx, p);
	}
	fz_always(ctx)
		fz_drop_page(ctx, &p->super);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(-1);         // ein Feld kann auf mehreren Seiten stehen
}

// ---- Seiten umbauen ----

static int numbers(char *list, int *to, int most)       // "3,4,7", nur vorhandene Seiten, jede einmal, aufsteigend
{
	int all = pdf_count_pages(ctx, pdf), n = 0;

	for (char *one; (one = strsep(&list, ",")) && n < most;) {
		int v = atoi(one), k = n;

		if (!*one || v < 0 || v >= all)
			continue;
		while (k > 0 && to[k - 1] > v)
			k--;
		if (k > 0 && to[k - 1] == v)
			continue;
		memmove(to + k + 1, to + k, (size_t)(n - k) * sizeof *to);
		to[k] = v;
		n++;
	}
	return n;
}
static void rotate(char *line)
{
	int v[4096], n = numbers(field(&line), v, 4095), by = (int)num(&line);

	for (int i = 0; i < n; i++) {
		pdf_obj *o = pdf_lookup_page_obj(ctx, pdf, v[i]);

		pdf_dict_put_int(ctx, o, PDF_NAME(Rotate), ((pdf_dict_get_inheritable_int(ctx, o, PDF_NAME(Rotate)) + by) % 360 + 360) % 360);
	}
	forget(-1);
}
static void removed(char *line)
{
	int v[4096], n = 0, all = pdf_count_pages(ctx, pdf);
	char *list = field(&line);

	for (char *s; n < 4096 && (s = strsep(&list, ","));)
		if (*s && atoi(s) >= 0 && atoi(s) < all)
			v[n++] = atoi(s);
	if (n >= all)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "a document needs a page");
	for (int i = 1; i < n; i++)         // von hinten, dann stimmen die Nummern
		for (int k = i; k > 0 && v[k] > v[k - 1]; k--) {
			int x = v[k];

			v[k] = v[k - 1];
			v[k - 1] = x;
		}
	for (int i = 0; i < n; i++)
		if (!i || v[i] != v[i - 1])
			pdf_delete_page(ctx, pdf, v[i]);
	forget(-1);
}
static void moved(char *line)           // I,J,… VOR: diese Seiten zusammen vor die Seite, die jetzt VOR heißt
{
	int v[4096], n = numbers(field(&line), v, 4095), to = (int)num(&line), all = pdf_count_pages(ctx, pdf), before = 0;
	pdf_obj *o[4096];

	to = to < 0 ? 0 : to > all ? all : to;
	for (int i = 0; i < n; i++) {
		o[i] = pdf_keep_obj(ctx, pdf_lookup_page_obj(ctx, pdf, v[i]));
		before += v[i] < to;
	}
	fz_try(ctx) {
		for (int i = n - 1; i >= 0; i--) {
			pdf_flatten_inheritable_page_items(ctx, o[i]);
			pdf_delete_page(ctx, pdf, v[i]);
		}
		for (int i = 0; i < n; i++)
			pdf_insert_page(ctx, pdf, to - before + i, o[i]);
	}
	fz_always(ctx)
		for (int i = 0; i < n; i++)
			pdf_drop_obj(ctx, o[i]);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(-1);
}
static void to_pdf(fz_document *from, const char *path)
{
	fz_document_writer *w = fz_new_document_writer(ctx, path, "pdf", "compress");

	fz_try(ctx) {
		int n = fz_count_pages(ctx, from);

		for (int i = 0; i < n; i++) {
			fz_page *p = fz_load_page(ctx, from, i);

			fz_try(ctx) {
				fz_run_page(ctx, p, fz_begin_page(ctx, w, fz_bound_page(ctx, p)), fz_identity, NULL);
				fz_end_page(ctx, w);
			}
			fz_always(ctx)
				fz_drop_page(ctx, p);
			fz_catch(ctx)
				fz_rethrow(ctx);
		}
		fz_close_document_writer(ctx, w);
	}
	fz_always(ctx)
		fz_drop_document_writer(ctx, w);
	fz_catch(ctx)
		fz_rethrow(ctx);
}
static void insert(char *line)
{
	int at = (int)num(&line);
	const char *path = plain(field(&line));
	char part[1024] = "";
	fz_document *d = open_file(path, NULL), *made = NULL;
	pdf_graft_map *map = NULL;

	fz_var(made);
	fz_var(map);
	fz_try(ctx) {
		pdf_document *from = pdf_specifics(ctx, d);

		if (!from) {            // Bilder und andere Dokumente erst zu PDF machen
			const char *tmp = getenv("TMPDIR");

			snprintf(part, sizeof part, "%s/clokeos-pdf-%d.pdf", tmp && *tmp ? tmp : "/tmp", getpid());
			to_pdf(d, part);
			made = fz_open_document(ctx, part);
			from = pdf_specifics(ctx, made);
		}
		int n = pdf_count_pages(ctx, from), all = pdf_count_pages(ctx, pdf);

		map = pdf_new_graft_map(ctx, pdf);
		for (int i = 0; i < n; i++)
			pdf_graft_mapped_page(ctx, map, (at < 0 || at > all ? all : at) + i, from, i);
	}
	fz_always(ctx) {
		pdf_drop_graft_map(ctx, map);
		fz_drop_document(ctx, made);
		fz_drop_document(ctx, d);
		if (part[0])
			unlink(part);
	}
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(-1);
}
static void blank(char *line)
{
	int at = (int)num(&line), all = pdf_count_pages(ctx, pdf);
	fz_rect box = { 0, 0, num(&line), 0 };
	pdf_obj *o;

	box.y1 = num(&line);
	o = pdf_add_page(ctx, pdf, box, 0, NULL, NULL);
	fz_try(ctx)
		pdf_insert_page(ctx, pdf, at < 0 || at > all ? all : at, o);
	fz_always(ctx)
		pdf_drop_obj(ctx, o);
	fz_catch(ctx)
		fz_rethrow(ctx);
	forget(-1);
}

// ---- sichern ----

static void copy(const char *from, const char *to)
{
	fz_buffer *b = fz_read_file(ctx, from);

	fz_try(ctx)
		fz_save_buffer(ctx, b, to);
	fz_always(ctx)
		fz_drop_buffer(ctx, b);
	fz_catch(ctx)
		fz_rethrow(ctx);
}
static void save(char *line, bool convert)
{
	const char *path = plain(field(&line)), *way = field(&line), *key = plain(field(&line));
	char part[4096];
	struct stat st;
	int steps;

	if (snprintf(part, sizeof part, "%s.%d.part", path, getpid()) >= (int)sizeof part)
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "the name is too long");
	fz_try(ctx) {
		if (convert && !pdf)
			to_pdf(doc, part);
		else {
			pdf_write_options o = pdf_default_write_options;

			o.do_encrypt = !strcmp(way, "none") ? PDF_ENCRYPT_NONE : PDF_ENCRYPT_KEEP;
			if (!strcmp(way, "lock") && *key) {
				o.do_encrypt = PDF_ENCRYPT_AES_256;
				o.permissions = ~0;
				fz_strlcpy(o.upwd_utf8, key, sizeof o.upwd_utf8);
				fz_strlcpy(o.opwd_utf8, key, sizeof o.opwd_utf8);
			}
			// geschwärzt: das Alte darf nicht in der Datei stehen bleiben, auch wenn eine Unterschrift dadurch ungültig wird
			if (o.do_encrypt == PDF_ENCRYPT_KEEP && !blackened && pdf_count_signatures(ctx, pdf) > 0 && pdf_can_be_saved_incrementally(ctx, pdf)) {
				copy(file, part);       // Unterschriften gelten nur, wenn das Vorhandene bleibt und Neues angehängt wird
				o.do_incremental = 1;
			} else {
				o.do_garbage = 1;
				o.do_compress = o.do_compress_images = o.do_compress_fonts = 1;
				o.do_use_objstms = 1;
			}
			pdf_save_document(ctx, pdf, part, &o);
		}
		if (stat(path, &st) == 0)
			chmod(part, st.st_mode & 0777);
		if (rename(part, path))
			fz_throw(ctx, FZ_ERROR_SYSTEM, "%s", strerror(errno));
		if (pdf)
			saved = pdf_undoredo_state(ctx, pdf, &steps);
	}
	fz_catch(ctx) {
		unlink(part);
		fz_rethrow(ctx);
	}
}

// ---- Verteiler ----

static bool edit(const char *what, char *line)
{
	static const struct { const char *name; void (*go)(char *); } v[] = { { "change", change }, { "delete", drop }, { "field", fill }, { "rotate", rotate }, { "remove", removed },
		{ "move", moved }, { "insert", insert }, { "blank", blank }, { "retype", retype }, { "redact", redact }, { "crop", crop }, { "add", NULL } };
	size_t i = 0;
	int id = -1;

	while (i < sizeof v / sizeof v[0] && strcmp(v[i].name, what))
		i++;
	if (i == sizeof v / sizeof v[0])
		return false;
	needs_pdf();
	pdf_begin_operation(ctx, pdf, what);
	fz_try(ctx) {
		if (v[i].go)
			v[i].go(line);
		else
			id = add(line);
		pdf_end_operation(ctx, pdf);
	}
	fz_catch(ctx) {
		pdf_abandon_operation(ctx, pdf);
		forget(-1);
		fz_rethrow(ctx);
	}
	printf("ok %d\n", v[i].go ? pdf_count_pages(ctx, pdf) : id);
	return true;
}
static void command(char *line)
{
	const char *what = field(&line);
	int steps;

	if (!strcmp(what, "page")) page(line);
	else if (!strcmp(what, "select")) selected(line);
	else if (!strcmp(what, "search")) search(line);
	else if (!strcmp(what, "links")) links(line);
	else if (!strcmp(what, "outline")) outline();
	else if (!strcmp(what, "objects")) objects(line);
	else if (!strcmp(what, "info")) info();
	else if (!strcmp(what, "text")) text_of(line);
	else if (!strcmp(what, "sizes")) sizes();
	else if (!strcmp(what, "line")) line_at(line);
	else if (!strcmp(what, "extract")) { needs_pdf(); extract(line); printf("ok\n"); }
	else if (!strcmp(what, "convert")) { save(line, true); printf("ok\n"); }
	else if (!strcmp(what, "save")) { needs_pdf(); save(line, false); printf("ok\n"); }
	else if (!strcmp(what, "undo") || !strcmp(what, "redo")) {
		bool back = *what == 'u';

		needs_pdf();
		if (back ? pdf_can_undo(ctx, pdf) : pdf_can_redo(ctx, pdf))
			back ? pdf_undo(ctx, pdf) : pdf_redo(ctx, pdf);
		forget(-1);
		printf("ok %d\n", pdf_count_pages(ctx, pdf));
	} else if (!strcmp(what, "state"))
		printf("state %d %d %d\n", pdf && pdf_can_undo(ctx, pdf), pdf && pdf_can_redo(ctx, pdf), pdf && pdf_undoredo_state(ctx, pdf, &steps) != saved);
	else if (!edit(what, line))
		fz_throw(ctx, FZ_ERROR_ARGUMENT, "unknown command");
}

int session(const char *path)
{
	char *line = NULL;
	size_t room = 0;
	ssize_t n;

	file = strdup(path);
	if (!enter(NULL)) {
		fflush(stdout);
		return 1;
	}
	while (fflush(stdout) == 0 && (n = getline(&line, &room, stdin)) > 0) {
		if (line[n - 1] == '\n')
			line[n - 1] = 0;
		if (!strncmp(line, "password\t", 9)) {
			if (!doc && !sheet)
				enter(plain(line + 9));
			continue;
		}
		if (!strcmp(line, "quit"))
			break;
		if (!doc && !(sheet && !strncmp(line, "page\t", 5)) && strcmp(line, "sizes")) {
			printf("error locked\n");
			continue;
		}
		fz_try(ctx)
			command(line);
		fz_catch(ctx) {
			printf("error ");
			say(fz_caught_message(ctx));
			putchar('\n');
			fz_ignore_error(ctx);
		}
	}
	return 0;
}
