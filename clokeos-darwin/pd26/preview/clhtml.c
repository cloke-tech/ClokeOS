// clhtml.c - ClokeOS: siehe clhtml.h
#include "clhtml.h"
#include <ctype.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define MOST (32 << 20)

typedef struct { char *p; size_t n, room; bool bad; } text;

static void add(text *t, const char *s, size_t n)
{
	if (t->n + n + 1 > t->room) {
		size_t room = (t->n + n + 1) * 2;
		char *p = room < 256u << 20 ? realloc(t->p, room) : NULL;

		if (!p) {
			t->bad = true;
			return;
		}
		t->p = p;
		t->room = room;
	}
	memcpy(t->p + t->n, s, n);
	t->p[t->n += n] = 0;
}
static void put(text *t, const char *s) { add(t, s, strlen(s)); }
static void putf(text *t, const char *format, ...)
{
	char b[512];
	va_list a;

	va_start(a, format);
	vsnprintf(b, sizeof b, format, a);
	va_end(a);
	put(t, b);
}
static void letter(text *t, uint32_t c)
{
	char b[8];

	switch (c) {
	case '<': put(t, "&lt;"); return;
	case '>': put(t, "&gt;"); return;
	case '&': put(t, "&amp;"); return;
	}
	if (c < 0x80)
		b[0] = (char)c, b[1] = 0;
	else if (c < 0x800)
		b[0] = (char)(0xc0 | c >> 6), b[1] = (char)(0x80 | (c & 63)), b[2] = 0;
	else if (c < 0x10000)
		b[0] = (char)(0xe0 | c >> 12), b[1] = (char)(0x80 | (c >> 6 & 63)), b[2] = (char)(0x80 | (c & 63)), b[3] = 0;
	else
		b[0] = (char)(0xf0 | c >> 18), b[1] = (char)(0x80 | (c >> 12 & 63)), b[2] = (char)(0x80 | (c >> 6 & 63)), b[3] = (char)(0x80 | (c & 63)), b[4] = 0;
	put(t, b);
}

static uint32_t cp1252(unsigned c)
{
	static const uint16_t high[32] = { 0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d, 0x8f,
		0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d, 0x17e, 0x178 };

	return c >= 0x80 && c < 0xa0 ? high[c - 0x80] : c;
}

// ---- RTF ----

enum { TEXT, SKIP, COLORS, PICTURE };
typedef struct { bool b, i, u, s, hidden; int size, color, high, align, into, uc; } look;

typedef struct {
	text out, line, cells, hex;     // fertig; der Absatz; die Zeile der Tabelle; das Bild
	look now, open;                 // wie der Text jetzt aussehen soll, und was in "line" offen ist
	bool isOpen, cell, table, png, jpeg;
	int wide, tall, colors, color[256], rgb;
	uint32_t half;                  // erster Teil eines Zeichens aus zweien
} rtf;

static void shut(rtf *r)
{
	if (r->isOpen)
		put(&r->line, "</span>");
	r->isOpen = false;
}
static void style(rtf *r)
{
	const look *a = &r->now, *b = &r->open;

	if (r->isOpen && a->b == b->b && a->i == b->i && a->u == b->u && a->s == b->s && a->size == b->size && a->color == b->color && a->high == b->high)
		return;
	shut(r);
	put(&r->line, "<span style=\"");
	if (a->b)
		put(&r->line, "font-weight:bold;");
	if (a->i)
		put(&r->line, "font-style:italic;");
	if (a->u || a->s)
		putf(&r->line, "text-decoration:%s;", a->u ? "underline" : "line-through");
	if (a->high)
		putf(&r->line, "vertical-align:%s;", a->high > 0 ? "super" : "sub");
	putf(&r->line, "font-size:%.1fpt;", (a->size > 0 && a->size < 600 ? a->size : 24) / 2.0 * (a->high ? .7 : 1));
	if (a->color > 0 && a->color < r->colors && r->color[a->color] > 0)
		putf(&r->line, "color:#%06x;", r->color[a->color]);
	put(&r->line, "\">");
	r->open = *a;
	r->isOpen = true;
}
static void say(rtf *r, uint32_t c)
{
	if (r->now.hidden || r->now.into != TEXT)
		return;
	if (c >= 0xd800 && c < 0xdc00) {
		r->half = c;
		return;
	}
	if (c >= 0xdc00 && c < 0xe000) {
		if (!r->half)
			return;
		c = 0x10000 + ((r->half - 0xd800) << 10) + (c - 0xdc00);
	}
	r->half = 0;
	style(r);
	letter(&r->line, c);
}
static void paragraph(rtf *r)
{
	static const char *const how[] = { "left", "center", "right", "justify" };

	shut(r);
	if (r->cell) {
		put(&r->line, "<br/>");
		return;
	}
	if (r->table)
		put(&r->out, "</table>");
	r->table = false;
	putf(&r->out, "<p style=\"text-align:%s\">", how[r->now.align & 3]);
	put(&r->out, r->line.n ? r->line.p : "&#160;");
	put(&r->out, "</p>\n");
	r->line.n = 0;
}
static void cellEnd(rtf *r)
{
	shut(r);
	put(&r->cells, "<td>");
	if (r->line.n)
		put(&r->cells, r->line.p);
	put(&r->cells, "</td>");
	r->line.n = 0;
}
static void rowEnd(rtf *r)
{
	if (!r->cells.n)
		return;
	if (!r->table)
		put(&r->out, "<table>");
	r->table = true;
	put(&r->out, "<tr>");
	put(&r->out, r->cells.p);
	put(&r->out, "</tr>\n");
	r->cells.n = 0;
	r->cell = false;
}
static void picture(rtf *r)
{
	static const char set[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	size_t n = r->hex.n / 2;

	if (n && (r->png || r->jpeg)) {
		shut(r);
		putf(&r->line, "<img style=\"width:%.0fpt\" src=\"data:image/%s;base64,", r->wide > 0 ? r->wide / 20.0 : 200, r->png ? "png" : "jpeg");
		for (size_t i = 0; i < n; i += 3) {
			unsigned v[3] = { 0, 0, 0 };
			char b[4];

			for (size_t k = 0; k < 3 && i + k < n; k++) {
				char two[3] = { r->hex.p[(i + k) * 2], r->hex.p[(i + k) * 2 + 1], 0 };

				v[k] = (unsigned)strtoul(two, NULL, 16);
			}
			b[0] = set[v[0] >> 2];
			b[1] = set[(v[0] & 3) << 4 | v[1] >> 4];
			b[2] = i + 1 < n ? set[(v[1] & 15) << 2 | v[2] >> 6] : '=';
			b[3] = i + 2 < n ? set[v[2] & 63] : '=';
			add(&r->line, b, 4);
		}
		put(&r->line, "\"/>");
	}
	r->hex.n = 0;
	r->png = r->jpeg = false;
	r->wide = 0;
}

static void word(rtf *r, const char *w, bool has, int v)
{
	static const char *const skipped[] = { "fonttbl", "stylesheet", "info", "header", "headerl", "headerr", "footer", "footerl", "footerr", "listtable",
		"listoverridetable", "generator", "themedata", "colorschememapping", "datastore", "latentstyles", "rsidtbl", "xmlnstbl", "fldinst", "nonshppict", "object",
		"filetbl", "revtbl", "mmathPr", "bkmkstart", "bkmkend", "expandedcolortbl", "footnote", NULL };
	look *k = &r->now;
	bool on = !has || v;

	for (int i = 0; skipped[i]; i++)
		if (!strcmp(w, skipped[i])) {
			k->into = SKIP;
			return;
		}
	if (!strcmp(w, "colortbl")) { k->into = COLORS; r->colors = 0; r->rgb = -1; }
	else if (!strcmp(w, "pict")) { if (k->into == TEXT) k->into = PICTURE; }
	else if (k->into == COLORS) {
		if (r->rgb < 0 && (!strcmp(w, "red") || !strcmp(w, "green") || !strcmp(w, "blue"))) r->rgb = 0;
		if (!strcmp(w, "red")) r->rgb |= (v & 255) << 16;
		else if (!strcmp(w, "green")) r->rgb |= (v & 255) << 8;
		else if (!strcmp(w, "blue")) r->rgb |= v & 255;
	} else if (k->into == PICTURE) {
		if (!strcmp(w, "pngblip")) r->png = true;
		else if (!strcmp(w, "jpegblip")) r->jpeg = true;
		else if (!strcmp(w, "picwgoal")) r->wide = v;
	} else if (k->into == SKIP) return;
	else if (!strcmp(w, "b")) k->b = on;
	else if (!strcmp(w, "i")) k->i = on;
	else if (!strcmp(w, "ul")) k->u = on;
	else if (!strcmp(w, "ulnone")) k->u = false;
	else if (!strcmp(w, "strike")) k->s = on;
	else if (!strcmp(w, "v")) k->hidden = on;
	else if (!strcmp(w, "fs")) k->size = v;
	else if (!strcmp(w, "cf")) k->color = v;
	else if (!strcmp(w, "super")) k->high = on;
	else if (!strcmp(w, "sub")) k->high = on ? -1 : 0;
	else if (!strcmp(w, "nosupersub")) k->high = 0;
	else if (!strcmp(w, "plain")) { look old = *k; *k = (look){ .size = 24, .align = old.align, .into = old.into, .uc = old.uc }; }
	else if (!strcmp(w, "pard")) { k->align = 0; r->cell = false; }
	else if (!strcmp(w, "ql")) k->align = 0;
	else if (!strcmp(w, "qc")) k->align = 1;
	else if (!strcmp(w, "qr")) k->align = 2;
	else if (!strcmp(w, "qj")) k->align = 3;
	else if (!strcmp(w, "uc")) k->uc = v;
	else if (!strcmp(w, "intbl")) r->cell = true;
	else if (!strcmp(w, "cell")) cellEnd(r);
	else if (!strcmp(w, "row")) rowEnd(r);
	else if (!strcmp(w, "par") || !strcmp(w, "sect") || !strcmp(w, "page")) paragraph(r);
	else if (!strcmp(w, "line")) { if (k->into == TEXT) put(&r->line, "<br/>"); }
	else if (!strcmp(w, "tab")) { for (int i = 0; i < 4; i++) say(r, 0xa0); }
	else if (!strcmp(w, "emdash")) say(r, 0x2014);
	else if (!strcmp(w, "endash")) say(r, 0x2013);
	else if (!strcmp(w, "bullet")) say(r, 0x2022);
	else if (!strcmp(w, "lquote")) say(r, 0x2018);
	else if (!strcmp(w, "rquote")) say(r, 0x2019);
	else if (!strcmp(w, "ldblquote")) say(r, 0x201c);
	else if (!strcmp(w, "rdblquote")) say(r, 0x201d);
}

static char *fromRTF(const char *s, size_t n, size_t *length)
{
	rtf r = { .now = { .size = 24, .uc = 1 } };
	look stack[256];
	int deep = 0, skip = 0;

	put(&r.out, "<html><body>");
	for (size_t i = 0; i < n;) {
		unsigned char c = (unsigned char)s[i++];

		if (c == '{') {
			if (deep < 256)
				stack[deep] = r.now;
			deep++;
		} else if (c == '}') {
			if (r.now.into == PICTURE && (deep < 1 || deep > 256 || stack[deep - 1].into != PICTURE))
				picture(&r);
			if (deep > 0 && --deep < 256)
				r.now = stack[deep];
			skip = 0;
		} else if (c == '\\' && i < n) {
			c = (unsigned char)s[i++];
			if (isalpha(c)) {
				char w[32];
				int k = 0, v = 0;
				bool has = false, minus = false;

				for (i--; i < n && isalpha((unsigned char)s[i]); i++)
					if (k < 31)
						w[k++] = s[i];
				w[k] = 0;
				if (i < n && s[i] == '-' && i + 1 < n && isdigit((unsigned char)s[i + 1]))
					minus = true, i++;
				for (; i < n && isdigit((unsigned char)s[i]); i++, has = true)
					if (v < 100000000)
						v = v * 10 + s[i] - '0';
				if (minus)
					v = -v;
				if (i < n && s[i] == ' ')
					i++;
				if (!strcmp(w, "u") && has) {
					say(&r, (uint32_t)(v < 0 ? v + 65536 : v));
					skip = r.now.uc;
				} else if (!strcmp(w, "bin") && v > 0)
					i = v < (int64_t)(n - i) ? i + (size_t)v : n;
				else
					word(&r, w, has, v);
			} else if (c == '\'' && i + 1 < n) {
				char two[3] = { s[i], s[i + 1], 0 };

				i += 2;
				if (skip > 0)
					skip--;
				else
					say(&r, cp1252((unsigned)strtoul(two, NULL, 16)));
			} else if (c == '*')
				r.now.into = SKIP;
			else if (c == '~')
				say(&r, 0xa0);
			else if (c == '_')
				say(&r, 0x2011);
			else if (c == '\n' || c == '\r')
				paragraph(&r);
			else if (c == '\\' || c == '{' || c == '}')
				say(&r, c);
		} else if (c == '\n' || c == '\r')
			;
		else if (r.now.into == COLORS) {
			if (c == ';' && r.colors < 256) {
				r.color[r.colors++] = r.rgb;
				r.rgb = -1;
			}
		} else if (r.now.into == PICTURE) {
			char h = (char)c;

			if (isxdigit(c))
				add(&r.hex, &h, 1);
		} else if (skip > 0)
			skip--;
		else
			say(&r, c < 0x80 ? c : cp1252(c));
	}
	r.cell = false;
	if (r.line.n)
		paragraph(&r);
	if (r.table)
		put(&r.out, "</table>");
	put(&r.out, "</body></html>");
	free(r.line.p);
	free(r.cells.p);
	free(r.hex.p);
	if (r.out.bad || r.line.bad) {
		free(r.out.p);
		return NULL;
	}
	*length = r.out.n;
	return r.out.p;
}

// ---- Tabellen ----

static char *fromTable(const char *s, size_t n, char mark, size_t *length)
{
	text t = { 0 };
	int rows = 0;
	size_t i = 0;

	if (n > 2 && !memcmp(s, "\xef\xbb\xbf", 3))
		i = 3;
	if (!mark) {            // Komma, Semikolon oder Tabulator: was in der ersten Zeile am häufigsten steht
		int seen[3] = { 0, 0, 0 };

		for (size_t k = i; k < n && s[k] != '\n'; k++)
			seen[0] += s[k] == ',', seen[1] += s[k] == ';', seen[2] += s[k] == '\t';
		mark = seen[1] > seen[0] && seen[1] >= seen[2] ? ';' : seen[2] > seen[0] ? '\t' : ',';
	}
	put(&t, "<html><head><style>body{font-family:sans-serif;font-size:8pt}table{border-collapse:collapse}td,th{border:0.5pt solid #bbb;padding:2pt 4pt}"
	        "th{background-color:#eee;text-align:left}</style></head><body><table>");
	while (i < n && rows++ < 3000) {
		const char *cell = rows == 1 ? "th" : "td";
		int columns = 0;

		put(&t, "<tr>");
		for (bool more = true; more && columns++ < 60;) {
			putf(&t, "<%s>", cell);
			bool quoted = i < n && s[i] == '"';
			if (quoted)
				i++;
			more = false;
			while (i < n) {
				char c = s[i++];

				if (quoted && c == '"') {
					if (i < n && s[i] == '"')
						i++;
					else {
						quoted = false;
						continue;
					}
				}
				if (!quoted && c == mark) {
					more = true;
					break;
				}
				if (!quoted && c == '\n')
					break;
				if (c == '\r')
					continue;
				if (c == '<' || c == '>' || c == '&')
					letter(&t, (unsigned char)c);
				else
					add(&t, &c, 1);
			}
			putf(&t, "</%s>", cell);
		}
		put(&t, "</tr>\n");
	}
	put(&t, "</table></body></html>");
	if (t.bad) {
		free(t.p);
		return NULL;
	}
	*length = t.n;
	return t.p;
}

bool cl_html_kind(const char *path)
{
	const char *dot = strrchr(path, '.');

	return dot && (!strcasecmp(dot, ".rtf") || !strcasecmp(dot, ".csv") || !strcasecmp(dot, ".tsv"));
}

char *cl_html_from(const char *path, size_t *length)
{
	FILE *f = fopen(path, "rb");
	char *s = malloc(MOST + 1), *out = NULL;
	size_t n = f && s ? fread(s, 1, MOST, f) : 0;
	const char *dot = strrchr(path, '.');

	if (f)
		fclose(f);
	if (n) {
		s[n] = 0;
		out = !strcasecmp(dot, ".rtf") ? !memcmp(s, "{\\rtf", 5) ? fromRTF(s, n, length) : NULL : fromTable(s, n, strcasecmp(dot, ".tsv") ? 0 : '\t', length);
	}
	free(s);
	return out;
}
