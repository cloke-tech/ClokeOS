/* Zusammengesetzte Glyphen. Cocotrons Textsystem rechnet mit einer Glyphe je 16-Bit-Zeichen; Hindi, Thai und Emoji brauchen für eine Zeichengruppe
 * mehrere Glyphen mit eigenen Positionen oder umgekehrt eine Glyphe für mehrere Zeichen. HarfBuzz (aus dem Basis-Image) formt den Text, jede Gruppe
 * wird eine virtuelle Glyphe ab 0xC000: ihre Teile zeichnet O2Context_builtin_FT.m.sed, ihre Breite kennt sysfontmetrics.m. Sie steht am ersten
 * Zeichen der Gruppe, die übrigen bekommen eine leere Glyphe ohne Breite. Schriften mit 0xC000 und mehr eigenen Glyphen (CJK) sind ausgenommen. */
#include "clkcluster.h"
#if !CLK_HARFBUZZ   /* Bau ohne PD-26.5-Image: alles bleibt bei einer Glyphe je Zeichen */
SHOWN const ClkCluster *ClkClusterGet(FT_Face face, unsigned glyph) { return NULL; }
SHOWN void ClkShapeText(FT_Face face, const unsigned short *text, int len, int from, int n, unsigned long *out) {}
SHOWN unsigned char *ClkColorImage(int color, double em, int *width, int *height, int *left, int *top) { return NULL; }
#else
#include <harfbuzz/hb.h>
#include <harfbuzz/hb-ot.h>
#include FT_ADVANCES_H
#include FT_TRUETYPE_TABLES_H
#include <math.h>
#include <png.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define MAX(a, b) ((a) > (b) ? (a) : (b))
enum { FIRST = 0xC000, MOST = 0x3F00, HASH = 0x8000 };
static ClkCluster *table[MOST];
static unsigned short hash[HASH];   /* Nummer + 1 */
static int count;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

SHOWN const ClkCluster *ClkClusterGet(FT_Face face, unsigned glyph) {
    if (glyph < FIRST || glyph >= FIRST + MOST || face == NULL || face->num_glyphs >= FIRST) return NULL;
    return table[glyph - FIRST];   /* Einträge bleiben für immer und werden erst fertig eingehängt */
}

/* 0: Tabelle voll */
static unsigned cluster(const ClkCluster *c) {
    size_t size = sizeof *c + c->n * sizeof c->part[0];
    unsigned h = 2166136261u;
    for (size_t i = 0; i < size; i++) h = (h ^ ((const unsigned char *) c)[i]) * 16777619u;
    for (h %= HASH; hash[h]; h = (h + 1) % HASH)
        if (table[hash[h] - 1]->n == c->n && memcmp(table[hash[h] - 1], c, size) == 0) return FIRST + hash[h] - 1;
    if (count == MOST) return 0;
    ClkCluster *k = malloc(size);
    if (k == NULL) return 0;
    memcpy(k, c, size);
    table[count] = k;
    hash[h] = ++count;
    return FIRST + count - 1;
}

/* HarfBuzz-Schrift zu einer FreeType-Schrift. FT_Faces entstehen ständig neu, darum einmal je Schriftschnitt, mit eigener Kopie der Datei */
static hb_font_t *hb_font_of(FT_Face face) {
    static struct known { struct known *next; char *family, *style; long glyphs, index; hb_font_t *font; } *all;
    const char *family = face->family_name ? face->family_name : "", *style = face->style_name ? face->style_name : "";
    for (struct known *k = all; k; k = k->next)
        if (k->glyphs == face->num_glyphs && k->index == face->face_index && !strcmp(k->family, family) && !strcmp(k->style, style)) return k->font;
    struct known *k = calloc(1, sizeof *k);
    FT_ULong size = 0;
    void *data = NULL;
    k->family = strdup(family); k->style = strdup(style); k->glyphs = face->num_glyphs; k->index = face->face_index;
    if (FT_Load_Sfnt_Table(face, 0, 0, NULL, &size) == 0 && (data = malloc(size)) && FT_Load_Sfnt_Table(face, 0, 0, data, &size) == 0) {
        hb_blob_t *blob = hb_blob_create(data, size, HB_MEMORY_MODE_READONLY, data, free);
        hb_face_t *f = hb_face_create(blob, face->face_index & 0xffff);
        k->font = hb_font_create(f);   /* Maße in Schrifteinheiten */
        if (face->face_index >> 16) hb_font_set_var_named_instance(k->font, (face->face_index >> 16) - 1);
        hb_face_destroy(f);
        hb_blob_destroy(blob);
    } else free(data);
    k->next = all;
    return (all = k)->font;
}

/* Farbige Emoji: ClokeOSEmoji.ttf (macapps/emoji) enthält zu jedem Emoji ein PNG. Maße, Umbruch und Auswahl kommen weiter aus Noto Emoji; fehlt
 * die Datei oder ein Bild, erscheint dessen einfarbige Glyphe. Die Schrift liegt außerhalb der Schriftordner, weil das FreeType des Basis-Image kein
 * PNG liest: andere Programme fänden sonst leere Zeichen. */
static hb_font_t *color_font(void) {
    static hb_font_t *font;
    static int tried;
    if (!tried) {
        tried = 1;
        const char *path = getenv("CLOKEOS_EMOJI");
        hb_blob_t *blob = hb_blob_create_from_file_or_fail(path ? path : "/Library/ClokeOS/Emoji/ClokeOSEmoji.ttf");
        if (blob) {
            hb_face_t *f = hb_face_create(blob, 0);
            if (hb_ot_color_has_png(f)) font = hb_font_create(f);
            hb_face_destroy(f);
            hb_blob_destroy(blob);
        }
    }
    return font;
}
/* Glyphe des Farbbilds für genau diese Zeichengruppe, sonst 0 */
static int color_of(const unsigned short *text, int len, int at, int end) {
    int emoji = 0;
    for (int i = at; i < end; i++) {
        if (text[i] == 0xfe0e) return 0;   /* ausdrücklich als Text gewünscht */
        if ((text[i] & 0xfc00) == 0xd800 || text[i] == 0xfe0f || text[i] == 0x20e3) emoji = 1;
    }
    hb_font_t *font = emoji ? color_font() : NULL;
    if (font == NULL) return 0;
    hb_buffer_t *b = hb_buffer_create();
    hb_buffer_add_utf16(b, text + at, end - at, 0, end - at);
    hb_buffer_guess_segment_properties(b);
    hb_buffer_set_direction(b, HB_DIRECTION_LTR);
    hb_buffer_set_flags(b, HB_BUFFER_FLAG_REMOVE_DEFAULT_IGNORABLES);
    hb_shape(font, b, NULL, 0);
    unsigned g;
    hb_glyph_info_t *info = hb_buffer_get_glyph_infos(b, &g);
    int glyph = g == 1 ? (int) info[0].codepoint : 0;
    hb_buffer_destroy(b);
    return glyph;
}

SHOWN unsigned char *ClkColorImage(int color, double em, int *width, int *height, int *left, int *top) {
    enum { KEPT = 128 };
    static struct { int color, w, h; double em; unsigned char *bits; } kept[KEPT];   /* fertig verkleinerte Bilder, reihum ersetzt */
    static int next;
    enum { PPEM = 109, ABOVE = 101 };   /* Maße der Bilder in Noto Color Emoji */
    unsigned char *out = NULL;
    if (!(em >= 1 && em <= 2000)) return NULL;
    pthread_mutex_lock(&lock);
    int k = 0;
    while (k < KEPT && !(kept[k].bits && kept[k].color == color && kept[k].em == em)) k++;
    hb_blob_t *blob = k == KEPT && color_font() ? hb_ot_color_glyph_reference_png(color_font(), color) : NULL;
    unsigned size = 0;
    const char *data = blob ? hb_blob_get_data(blob, &size) : NULL;
    png_image png = { .version = PNG_IMAGE_VERSION };
    if (size && png_image_begin_read_from_memory(&png, data, size)) {
        png.format = PNG_FORMAT_BGRA;
        unsigned char *in = malloc(PNG_IMAGE_SIZE(png));
        int sw = png.width, sh = png.height, w = MAX(1, (int) lround(sw * em / PPEM)), h = MAX(1, (int) lround(sh * em / PPEM));
        unsigned char *bits = malloc((size_t) w * h * 4);
        if (in && bits && png_image_finish_read(&png, NULL, in, 0, NULL)) {
            double fx = (double) sw / w, fy = (double) sh / h, rx = MAX(1, fx), ry = MAX(1, fy);
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++) {   /* Dreiecksfilter, beim Vergrößern bilinear */
                    double cx = (x + .5) * fx - .5, cy = (y + .5) * fy - .5, c[4] = { 0 }, all = 0;
                    for (int j = (int) ceil(cy - ry); j <= cy + ry; j++)
                        for (int i = (int) ceil(cx - rx); i <= cx + rx; i++) {
                            double v = (1 - fabs(i - cx) / rx) * (1 - fabs(j - cy) / ry);
                            if (v <= 0) continue;
                            all += v;
                            if (i < 0 || j < 0 || i >= sw || j >= sh) continue;
                            const unsigned char *p = in + ((size_t) j * sw + i) * 4;
                            for (int q = 0; q < 3; q++) c[q] += v * p[q] * p[3] / 255;
                            c[3] += v * p[3];
                        }
                    for (int q = 0; q < 4; q++) bits[((size_t) y * w + x) * 4 + q] = (unsigned char) (c[q] / all + .5);
                }
            k = next;
            next = (next + 1) % KEPT;
            free(kept[k].bits);
            kept[k].color = color; kept[k].em = em; kept[k].w = w; kept[k].h = h; kept[k].bits = bits;
        } else free(bits);
        free(in);
        png_image_free(&png);
    }
    if (blob) hb_blob_destroy(blob);
    if (k < KEPT && (out = malloc((size_t) kept[k].w * kept[k].h * 4))) {
        memcpy(out, kept[k].bits, (size_t) kept[k].w * kept[k].h * 4);
        *width = kept[k].w; *height = kept[k].h; *left = 0; *top = (int) lround(ABOVE * em / PPEM);
    }
    pthread_mutex_unlock(&lock);
    return out;
}

/* Formt text (len Zeichen, eine Schriftart) und schreibt die Glyphen der Zeichen from bis from + n nach out. Was der Schrift fehlt, bleibt unverändert. */
SHOWN void ClkShapeText(FT_Face face, const unsigned short *text, int len, int from, int n, unsigned long *out) {
    if (face == NULL || face->num_glyphs >= FIRST || !FT_IS_SFNT(face)) return;
    pthread_mutex_lock(&lock);
    hb_font_t *font = hb_font_of(face);
    hb_buffer_t *b = font ? hb_buffer_create() : NULL;
    if (b) {
        hb_buffer_add_utf16(b, text, len, 0, len);
        hb_buffer_guess_segment_properties(b);
        hb_buffer_set_direction(b, HB_DIRECTION_LTR);
        hb_shape(font, b, NULL, 0);
        unsigned g;
        hb_glyph_info_t *info = hb_buffer_get_glyph_infos(b, &g);
        hb_glyph_position_t *pos = hb_buffer_get_glyph_positions(b, NULL);
        ClkCluster empty = { 0 };
        for (unsigned i = 0, j; i < g; i = j) {
            int at = info[i].cluster, end, missing = 0, pen = 0;
            struct { ClkCluster c; ClkPart room[16]; } u;
            memset(&u, 0, sizeof u);
            for (j = i; j < g && info[j].cluster == at; j++) {
                if (info[j].codepoint == 0) missing = 1;
                if (u.c.n < 16) {
                    u.c.part[u.c.n].glyph = info[j].codepoint;
                    u.c.part[u.c.n].x = pen + pos[j].x_offset;
                    u.c.part[u.c.n++].y = pos[j].y_offset;
                }
                pen += pos[j].x_advance;
            }
            end = j < g ? (int) info[j].cluster : len;
            u.c.advance = pen;
            u.c.color = color_of(text, len, at, end);
            if (missing && u.c.color == 0) continue;
            FT_Fixed own = -1;
            FT_Get_Advance(face, u.c.part[0].glyph, FT_LOAD_NO_SCALE, &own);
            unsigned id = u.c.color == 0 && u.c.n == 1 && u.c.part[0].x == 0 && u.c.part[0].y == 0 && own == pen ? u.c.part[0].glyph : cluster(&u.c), pad = cluster(&empty);
            if (id == 0 || pad == 0) continue;
            for (int k = at; k < end; k++)
                if (k >= from && k < from + n) out[k - from] = k == at ? id : pad;
        }
        hb_buffer_destroy(b);
    }
    pthread_mutex_unlock(&lock);
}
#endif
