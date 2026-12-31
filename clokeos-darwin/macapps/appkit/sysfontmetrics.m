/* Zeichenbreiten wie bei CoreText (in Onyx2D gebaut, von CoreText und AppKit benutzt).
 *
 * 1. Alle Schriften: Breiten sind ungerundete Bruchteile (Breite in Schrifteinheiten × Größe); FreeType rundet sie sonst auf ganze Bildpunkte.
 * 2. Systemschrift: ClokeOS zeichnet statt San Francisco die freie Schrift Inter, aber mit Apples Breiten (sysfontmetrics.h, am Mac gemessen),
 *    damit Beschriftungen in dieselben Felder passen. Apples Regel, an 37 Größen nachgemessen: bis 17 pt gilt die Textform, ab 28 pt die
 *    Displayform, dazwischen eine Mischung mit Knicken bei 19 und 24 pt; dazu eine Laufweite, die nur von der Größe abhängt. Dazu Unterschneidung.
 *    Der Unterschied zur eigenen Breite von Inter wird beim Zeichnen je zur Hälfte links und rechts verteilt (ClkFaceShift).
 */
#import <Foundation/Foundation.h>
#include "clkcluster.h"
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_ADVANCES_H
#include FT_TRUETYPE_TABLES_H
#include <stdatomic.h>
#include <pthread.h>
#include "sysfontmetrics.h"

#define CAP_SCALE (0.7046 / 0.7275)
#define SHOWN __attribute__((visibility("default")))

typedef struct {
    int weight, mono;         /* Zeile der Tabelle; Ziffern gleicher Breite */
    unsigned glyphs;
    uint16_t *index;          /* Glyphe -> Tabellenplatz + 1 */
    uint16_t *natural;        /* Breite in Inter, Schrifteinheiten, je Tabellenplatz */
} SysFace;

static int16_t kern_table[2][2][95][95];

static void fill_kern(void) {
    static const struct { const ClkSysKern *k; size_t n; } sets[2][2] = {
        { { kSysKern00, sizeof kSysKern00 / sizeof *kSysKern00 }, { kSysKern01, sizeof kSysKern01 / sizeof *kSysKern01 } },
        { { kSysKern10, sizeof kSysKern10 / sizeof *kSysKern10 }, { kSysKern11, sizeof kSysKern11 / sizeof *kSysKern11 } } };
    for (int d = 0; d < 2; d++)
        for (int b = 0; b < 2; b++)
            for (size_t i = 0; i < sets[d][b].n; i++)
                for (const char *r = sets[d][b].k[i].right; *r; r++) kern_table[d][b][sets[d][b].k[i].left - 32][*r - 32] = sets[d][b].k[i].value;
}

static unsigned slot_char(int i) { return i < 95 ? 32 + i : i < 95 + 224 ? 160 + i - 95 : kSysExtra[i - 95 - 224]; }

/* Laufweite in 1/2048 em gegenüber 13 pt (bis 17) bzw. 28 pt (ab 28) und Anteil der Displayform; dazwischen linear */
static void size_rule(double size, double *track, double *display) {
    static const float t[][3] = { { 6, 94, 0 }, { 7, 79, 0 }, { 8, 64, 0 }, { 9, 50, 0 }, { 10, 36, 0 }, { 11, 24, 0 }, { 12, 12, 0 }, { 13, 0, 0 },
        { 14, -10, 0 }, { 15, -20, 0 }, { 16, -28, 0 }, { 17, -40, 0 }, { 18, -39.8, 1 / 22. }, { 19, -39.6, 1 / 11. }, { 20, -43.5, 13 / 55. },
        { 21, -38.3, 21 / 55. }, { 22, -33.1, 29 / 55. }, { 23, -23.9, 37 / 55. }, { 24, -14.7, 9 / 11. }, { 25, -11.5, 9.5 / 11 }, { 26, -7.4, 10 / 11. },
        { 27, -4.2, 10.5 / 11 }, { 28, 0, 1 }, { 30, -1, 1 }, { 32, -2, 1 }, { 34, -5, 1 }, { 36, -7, 1 }, { 40, -9, 1 }, { 80, -28, 1 } };
    int n = sizeof t / sizeof *t;
    if (size <= t[0][0]) { *track = t[0][1]; *display = 0; return; }
    for (int i = 1; i < n; i++)
        if (size <= t[i][0]) {
            double f = (size - t[i - 1][0]) / (t[i][0] - t[i - 1][0]);
            *track = t[i - 1][1] + f * (t[i][1] - t[i - 1][1]);
            *display = t[i - 1][2] + f * (t[i][2] - t[i - 1][2]);
            return;
        }
    *track = t[n - 1][1]; *display = 1;
}

/* Merkt an der FreeType-Schrift, dass sie als Systemschrift angefordert wurde. Tabellen je Schnitt nur einmal: Schriften entstehen ständig neu */
SHOWN void ClkFaceSetSystem(FT_Face face, const char *requested) {
    static SysFace known[9][2][2];
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    TT_OS2 *os2 = (TT_OS2 *) FT_Get_Sfnt_Table(face, FT_SFNT_OS2);
    int w = os2 ? (os2->usWeightClass + 50) / 100 - 1 : 3, mono = requested && strstr(requested, "Monodigit") != NULL;
    w = w < 0 ? 0 : w > 8 ? 8 : w;
    pthread_mutex_lock(&lock);
    SysFace *f = &known[w][mono][(face->style_flags & FT_STYLE_FLAG_ITALIC) != 0];
    if (f->index == NULL) {
        static int kerned;
        if (!kerned++) fill_kern();
        uint16_t *index = calloc(face->num_glyphs, sizeof *index);
        f->weight = w; f->mono = mono; f->glyphs = face->num_glyphs;
        f->natural = calloc(CLK_SYSN, sizeof *f->natural);
        for (int i = 0; i < CLK_SYSN - 1; i++) {
            FT_UInt g = FT_Get_Char_Index(face, slot_char(i));
            FT_Fixed a = 0;
            if (g == 0 || g >= f->glyphs || index[g]) continue;
            if (FT_Get_Advance(face, g, FT_LOAD_NO_SCALE, &a) == 0) f->natural[i] = a;
            index[g] = i + 1;
        }
        f->index = index;
    }
    pthread_mutex_unlock(&lock);
    face->generic.data = f;
}

static double natural(FT_Face face, unsigned glyph, double size) {
    FT_Fixed a = 0;
    if (face->units_per_EM == 0 || FT_Get_Advance(face, glyph, FT_LOAD_NO_SCALE, &a) != 0) return 0;
    return a * size / face->units_per_EM;
}

SHOWN double ClkFaceAdvance(FT_Face face, unsigned glyph, double size) {
    const SysFace *f = face->generic.data;
    double track, display;
    const ClkCluster *c = ClkClusterGet(face, glyph);
    if (c) return face->units_per_EM ? c->advance * size / face->units_per_EM : 0;
    if (f == NULL) return natural(face, glyph, size);
    size_rule(size, &track, &display);
    int i = glyph < f->glyphs ? f->index[glyph] - 1 : -1;
    if (i < 0) {
        double n = natural(face, glyph, size);
        return n > 0 ? n + track * size / 2048 : 0;
    }
    if (f->mono && i >= '0' - 32 && i <= '9' - 32) i = CLK_SYSN - 1;
    double a = kSysAdv[0][f->weight][i], b = kSysAdv[1][f->weight][i];
    return (a + (b - a) * display + track) * size / 2048;
}

/* Verschiebung nach rechts beim Zeichnen: halber Unterschied zwischen Apples Breite und der eigenen der Glyphe */
SHOWN double ClkFaceShift(FT_Face face, unsigned glyph, double size) {
    const SysFace *f = face->generic.data;
    if (f == NULL || glyph >= f->glyphs || f->index[glyph] == 0) return 0;
    return (ClkFaceAdvance(face, glyph, size) - f->natural[f->index[glyph] - 1] * CAP_SCALE * size / face->units_per_EM) / 2;
}

/* Inters Versalien sind 0,7275 em hoch, die von SF 0,7046 */
SHOWN double ClkFaceScale(FT_Face face) { return face->generic.data ? CAP_SCALE : 1; }

SHOWN double ClkFaceKern(FT_Face face, unsigned left, unsigned right, double size) {
    const SysFace *f = face->generic.data;
    if (f == NULL || left >= f->glyphs || right >= f->glyphs) return 0;
    int l = f->index[left] - 1, r = f->index[right] - 1;
    if (l < 0 || r < 0 || l >= 95 || r >= 95) return 0;
    if (f->mono && ((l >= '0' - 32 && l <= '9' - 32) || (r >= '0' - 32 && r <= '9' - 32))) return 0;
    double track, display;
    size_rule(size, &track, &display);
    int bold = f->weight > 4;
    double a = kern_table[0][bold][l][r], b = kern_table[1][bold][l][r];
    return (a + (b - a) * display) * size / 2048;
}
