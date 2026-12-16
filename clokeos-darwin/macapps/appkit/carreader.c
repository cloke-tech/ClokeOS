/* Leser für Apples Asset-Kataloge (Assets.car, CoreUI) – nur das, was +[NSColor colorNamed:] und
 * +[NSImage imageNamed:] brauchen. Apple liest die Datei mit dem privaten CoreUI; ein öffentliches
 * Format gibt es nicht. Die Struktur unten ist an echten Katalogen nachgemessen (StuffIt Expander
 * 16.2, Xcode 12.2, CoreUI 688; Kompression 11 und 16 Bit an allen Katalogen von macOS 27) und auf
 * dem Mac gegen Apples AppKit geprüft (macapps/cartest.m, c11test.m, f16test.m).
 *
 * Datei = BOMStore (Big Endian):
 *   "BOMStore", Version, Blockzahl, Index (Offset, Länge), Vars (Offset, Länge)
 *   Index: Anzahl, dann je Block Adresse + Länge
 *   Vars: Anzahl, dann je Var Blocknummer, Namenslänge, Name (CARHEADER, RENDITIONS, FACETKEYS,
 *         KEYFORMAT, APPEARANCEKEYS, LOCALIZATIONKEYS …)
 *   Baum ("tree", Version, Wurzelblock, Blockgröße, Pfade): Knoten = isLeaf, Anzahl, vorwärts,
 *         rückwärts, je Eintrag Wert- und Schlüsselblock. Blätter sind über "vorwärts" verkettet.
 * Inhalt (Little Endian):
 *   KEYFORMAT       "kfmt", Version, Anzahl, Attribut-IDs der Schlüsselstellen
 *                   (1 Element, 2 Part, 4 Richtung, 7 Erscheinungsbild, 8/9 Dimension,
 *                   12 Skalierung, 13 Lokalisierung, 15 Idiom (0 universal, 2 iPad, 7 Mac
 *                   in Catalyst-Katalogen), 16 Subtyp, 17 Identifier, 24 Farbumfang …)
 *   FACETKEYS       Name -> Hotspot, Anzahl, (Attribut, Wert)… (Element, Part, Identifier)
 *   APPEARANCEKEYS  "NSAppearanceNameAqua" -> ID (uint16); Kataloge im iOS-Stil haben stattdessen
 *                   "UIAppearanceLight"/"UIAppearanceDark"
 *   LOCALIZATIONKEYS Sprache ("de", "en_GB", "zh-Hans" …) -> ID (uint16), Wert von Attribut 13;
 *                   nur in Katalogen mit lokalisierten Fassungen
 *   RENDITIONS      Schlüssel (uint16 je KEYFORMAT-Stelle) -> CSI-Rendition:
 *     "ISTC", Version, Flags, Breite, Höhe, Skalierung*100, Pixelformat ('ARGB', 'GA8 ', 'JPEG' …),
 *     Farbmodell, Zeit, Layout (uint16), 0, Name[128], TLV-Länge, 1, 0, Datenlänge (184 Byte),
 *     dann TLVs (Typ, Länge, Daten: 1007 Bytes je Zeile, 1010 interner Verweis), dann Daten:
 *       "RLOC"  Farbe: Version, Farbraum (unterstes Byte), Anzahl, double[Anzahl]
 *       "MLEC"  Pixel: Version, Kompression (0 roh, 1 RLE, 2 gzip, 3 lzvn, 4 lzfse, 11 Deepmap2),
 *               Länge oder Blockzahl, danach entweder die Daten oder "KCBC"-Blöcke (0, 0, Zeilen,
 *               Länge, Daten)
 *       "DWAR"  fertige Bilddatei (PNG, JPEG): Version, Länge, Daten
 *   Layouts: 10–50 Bild, 1003 interner Verweis, 1004 gepacktes Bild, 1009 Farbe,
 *            1010 Bildgrößen-Liste.
 *   Interner Verweis (TLV 1010): "KLNI", 0, x, y (von unten), Breite, Höhe, Layout (uint16),
 *   Schlüssellänge (uint32), (Attribut, Wert)… – zeigt in einen Atlas ("ZZZZPackedAsset-…"), in
 *   dem Xcode kleine Bilder einer Skalierung zusammenpackt.
 *
 * Kompression 11 ist vImages "Deepmap2" (vImageDeepmap2Decode in Accelerate, von CoreUI über
 * CUIUncompressDeepmap2ImageData aufgerufen; nachgebaut nach Apples Maschinencode und gegen
 * vImage geprüft). Daten bzw. jeder KCBC-Block: Art (uint32, < 2), Pixelformat (uint32: 2 GA88,
 * 4 RGBA8888, 18/20 Halbfloat), Länge (uint64), dann der Strom:
 *   "dmp2", Modus, Chroma-Verschiebung, Genauigkeit p (immer 10), Pixelformat (je 1 Byte),
 *   Kachelbreite, -höhe (uint16)
 *   [Modus 4: Anzahl (uint16), Art (uint16, 3 oder 4), Palette (je 4 Byte)]
 *   Modus 1: Pixel ungepackt. Sonst je Kachel (zeilenweise, Länge uint32) ein Block, unter
 *   4096 Byte Ausgabe rohes lzvn, sonst lzfse:
 *     3 verlustfrei  die Pixel
 *     4 Palette      Art 4: Index je Pixel; Art 3: Alpha-Ebene, dann Indexebene
 *     2 Standard     Alpha-Ebene, Prädiktor je Zeile (0 keiner, 1 links/oben wie Paeth, 2 links,
 *                    3 oben, 4 Mittel), obere und untere Bytes der Restwerte Y, Co, Cg (Grau:
 *                    nur Y) als int16 mit Vorzeichen in Bit 0; Farbe zurück mit YCoCg-R, Co/Cg
 *                    bei gesetzter Verschiebung * 2; auf 16 Byte aufgefüllt. Bei 16F sind die
 *                    Werte Halbfloat: Farbe int16 * 2^(1 - p), Alpha a / 255
 * Bytes je Zeile (TLV 1007) gelten dort nicht.
 *
 * Pixel 'ARGB' sind BGRA mit vormultipliertem Alpha, 'GA8 ' Grau + Alpha. 'RGBW' und 'GA16' haben
 * 16-Bit-Kanäle: RGBA bzw. Grau + Alpha als Halbfloat, vormultipliert, in erweitertem sRGB bzw.
 * erweitertem Grau (P3-Farben liegen außerhalb von 0..1). Der Leser gibt sie als 8 Bit aus, genau
 * so, wie CoreGraphics sie in einen 8-Bit-sRGB-Kontext zeichnet (half_row_to_srgb8).
 * Kompression 2 ("zip") ist ein gzip-Strom (1f 8b 08 …), entpackt mit zlib wie in CoreUI
 * (gunzip unten). Dafür linkt AppKit PureDarwins libz.1.dylib, die Onyx2D ohnehin lädt; Host-Tests
 * brauchen -lz. Kompression 1 ist eine zeilenweise Lauflängenkodierung (rle_decode unten).
 * Nicht unterstützt: Kompression 10 (Deepmap 1), HEIF, ASTC, Farben, die auf Systemfarben
 * verweisen. Diese Fälle liefern "nicht gefunden".
 * Vektorbilder (PDF/SVG) kommen als Datei (encoded) und nur, wenn keine Rasterfassung daneben
 * liegt. Fassungen für rechts nach links (Richtung 4) treten hinter die für links nach rechts.
 *
 * Auswahl wie AppKit auf dem Mac (macOS 27, Maschinencode von AppKit und CoreUI, an 170 Katalogen
 * gegen Apple geprüft mit macapps/sizetest.m):
 * - Nur Idiom 0 (universal) und Subtyp 0. AppKits _NSEnumerateCUIImages ruft
 *   -[CUICatalog imageWithName:scaleFactor:displayGamut:layoutDirection:appearanceName:locale:],
 *   das CoreUI mit Idiom 0, Subtyp 0 und Größenklasse 0 weitergibt; Farben fragen mit den
 *   Gerätewerten aus __getDeviceTraits, auf dem Mac ebenfalls 0. Fassungen nur für iPad (2) oder
 *   das Mac-Idiom von Catalyst (7) liefert Apple nicht, auch keine Farben.
 * - Bilder nur in Skalierung 1 und 2: AppKit fragt nur diese ab und nimmt eine Fassung nur bei
 *   genau passender Skalierung. Ein Name nur mit @3x ergibt bei Apple nil.
 * - Lokalisierte Fassungen (Attribut 13): CoreUI legt beim Öffnen des Katalogs eine bevorzugte
 *   Lokalisierung fest (-[CUICatalog _setPreferredLocalization:] mit nil: +[NSLocale
 *   mostPreferredLanguageOf:<LOCALIZATIONKEYS> withPreferredLanguages:<-[NSBundle
 *   preferredLocalizations] des Hauptprogramms> …]); AppKit gibt kein eigenes Locale mit
 *   (-[NSImage locale] ist nil). Die Sprachwahl macht akcompat.m und meldet sie mit
 *   cloke_car_set_localization. Bei jeder Suche gilt dann wie in -[CUICatalog
 *   _resolvedRenditionKeyFromThemeRef:…locale:…]: Hat der Name Fassungen dieser Lokalisierung
 *   (für Idiom 0, Subtyp 0 und das gefragte oder kein Erscheinungsbild), zählen nur diese,
 *   sonst nur die Basisfassungen (Attribut 13 = 0). Andere Sprachen nie; innerhalb eines
 *   Suchlaufs fällt CoreUI bei Skalierung, Erscheinungsbild usw. zurück, nie bei der Sprache. */
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#include "carreader.h"

enum {
    ATTR_ELEMENT = 1, ATTR_PART = 2, ATTR_DIRECTION = 4, ATTR_APPEARANCE = 7, ATTR_DIM1 = 8, ATTR_DIM2 = 9, ATTR_SCALE = 12,
    ATTR_LOCALIZATION = 13, ATTR_IDIOM = 15, ATTR_SUBTYPE = 16, ATTR_IDENTIFIER = 17, ATTR_GAMUT = 24, NATTR = 64
};
enum { LAYOUT_INTERNAL_LINK = 1003, LAYOUT_PACKED = 1004, LAYOUT_COLOR = 1009 };
enum { CSI_SIZE = 184, MAXKEY = 32 };

struct cloke_car {
    const uint8_t *data;
    size_t size;
    uint32_t nblocks, index;
    uint32_t renditions, facets, appearances, localizations;   /* Blocknummern der Bäume, 0 = fehlt */
    int nkey;
    uint16_t keyfmt[MAXKEY];
    uint16_t localization;   /* bevorzugte Lokalisierung (Attribut 13), 0 = nur Basisfassungen */
};

static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint16_t be16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static uint16_t le16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static double ledouble(const uint8_t *p) {
    uint64_t v = (uint64_t)le32(p) | (uint64_t)le32(p + 4) << 32;
    double d;
    memcpy(&d, &v, sizeof d);
    return d;
}

/* Block i als Zeiger + Länge, NULL wenn er nicht in der Datei liegt. */
static const uint8_t *block(const cloke_car *car, uint32_t i, uint32_t *len) {
    if (i >= car->nblocks)
        return NULL;
    const uint8_t *e = car->data + car->index + 4 + 8 * (size_t)i;
    uint32_t addr = be32(e), l = be32(e + 4);
    if (addr > car->size || l > car->size - addr)
        return NULL;
    *len = l;
    return car->data + addr;
}

/* Alle Blätter eines Baums der Reihe nach. fn gibt != 0 zurück, um abzubrechen. */
typedef int (*leaf_fn)(const uint8_t *key, uint32_t klen, const uint8_t *val, uint32_t vlen, void *ctx);

static void tree_each(const cloke_car *car, uint32_t tree, leaf_fn fn, void *ctx) {
    uint32_t len;
    const uint8_t *t = block(car, tree, &len);
    if (t == NULL || len < 20 || memcmp(t, "tree", 4) != 0)
        return;
    uint32_t node = be32(t + 8);
    /* zum ersten Blatt hinab */
    for (int depth = 0;; depth++) {
        const uint8_t *n = block(car, node, &len);
        if (n == NULL || len < 12 || depth > 32)
            return;
        if (be16(n))
            break;
        if (be16(n + 2) == 0 || len < 20)
            return;
        node = be32(n + 12);
    }
    /* Blätter über "vorwärts" */
    for (uint32_t guard = 0; node != 0 && guard < car->nblocks; guard++) {
        const uint8_t *n = block(car, node, &len);
        if (n == NULL || len < 12 || !be16(n))
            return;
        uint16_t count = be16(n + 2);
        if (12 + 8 * (size_t)count > len)
            return;
        for (uint16_t i = 0; i < count; i++) {
            uint32_t vlen, klen;
            const uint8_t *v = block(car, be32(n + 12 + 8 * i), &vlen);
            const uint8_t *k = block(car, be32(n + 16 + 8 * i), &klen);
            if (v && k && fn(k, klen, v, vlen, ctx))
                return;
        }
        node = be32(n + 4);
    }
}

cloke_car *cloke_car_open(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0)
        return NULL;
    struct stat st;
    void *map = MAP_FAILED;
    if (fstat(fd, &st) == 0 && st.st_size >= 32)
        map = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED)
        return NULL;
    cloke_car *car = calloc(1, sizeof *car);
    if (car == NULL) {
        munmap(map, (size_t)st.st_size);
        return NULL;
    }
    car->data = map;
    car->size = (size_t)st.st_size;
    const uint8_t *d = car->data;
    uint32_t index = be32(d + 16), vars = be32(d + 24);
    if (memcmp(d, "BOMStore", 8) != 0 || index > car->size - 4 || vars > car->size - 4)
        goto fail;
    car->index = index;
    car->nblocks = be32(d + index);
    if (car->nblocks > (car->size - index - 4) / 8)
        goto fail;
    uint32_t nvars = be32(d + vars);
    const uint8_t *p = d + vars + 4, *e = d + car->size;
    for (uint32_t i = 0; i < nvars && e - p >= 5; i++) {
        uint32_t blk = be32(p);
        uint8_t nl = p[4];
        if (e - p - 5 < nl)
            break;
        const char *name = (const char *)p + 5;
#define IS(s) (nl == sizeof(s) - 1 && memcmp(name, s, nl) == 0)
        if (IS("RENDITIONS"))
            car->renditions = blk;
        else if (IS("FACETKEYS"))
            car->facets = blk;
        else if (IS("APPEARANCEKEYS"))
            car->appearances = blk;
        else if (IS("LOCALIZATIONKEYS"))
            car->localizations = blk;
        else if (IS("KEYFORMAT")) {
            uint32_t len;
            const uint8_t *k = block(car, blk, &len);
            if (k && len >= 12 && memcmp(k, "tmfk", 4) == 0) {
                uint32_t n = le32(k + 8);
                if (n > MAXKEY || 12 + 4 * (size_t)n > len)
                    goto fail;
                car->nkey = (int)n;
                for (uint32_t j = 0; j < n; j++)
                    car->keyfmt[j] = (uint16_t)le32(k + 12 + 4 * j);
            }
        }
#undef IS
        p += 5 + nl;
    }
    if (car->renditions == 0 || car->facets == 0 || car->nkey == 0)
        goto fail;
    return car;
fail:
    cloke_car_close(car);
    return NULL;
}

void cloke_car_close(cloke_car *car) {
    if (car == NULL)
        return;
    munmap((void *)car->data, car->size);
    free(car);
}

/* --- Namen und Erscheinungsbilder ------------------------------------------------------------- */

struct strfind {
    const char *name;
    size_t len;
    const uint8_t *val;
    uint32_t vlen;
};

static int strfind_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    struct strfind *f = ctx;
    if (klen != f->len || memcmp(k, f->name, klen) != 0)
        return 0;
    f->val = v;
    f->vlen = vlen;
    return 1;
}

static const uint8_t *find_string(const cloke_car *car, uint32_t tree, const char *name, uint32_t *vlen) {
    struct strfind f = {name, strlen(name), NULL, 0};
    if (tree)
        tree_each(car, tree, strfind_leaf, &f);
    *vlen = f.vlen;
    return f.val;
}

int cloke_car_appearance(const cloke_car *car, const char *name) {
    uint32_t len;
    const uint8_t *v = find_string(car, car->appearances, name, &len);
    /* Kataloge im iOS-Stil (Karten, Home, Wetter …) kennen nur UIAppearanceLight/-Dark */
    const char *ui = strcmp(name, "NSAppearanceNameAqua") == 0       ? "UIAppearanceLight"
                     : strcmp(name, "NSAppearanceNameDarkAqua") == 0 ? "UIAppearanceDark"
                                                                    : NULL;
    if (v == NULL && ui)
        v = find_string(car, car->appearances, ui, &len);
    return v && len >= 2 ? le16(v) : -1;
}

/* auch für LOCALIZATIONKEYS: Name -> ID (uint16) */
struct each_appearance {
    void (*fn)(const char *, int, void *);
    void *ctx;
};

static int each_appearance_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    struct each_appearance *e = ctx;
    char buf[256];
    if (klen >= sizeof buf || vlen < 2)
        return 0;
    memcpy(buf, k, klen);
    buf[klen] = 0;
    e->fn(buf, le16(v), e->ctx);
    return 0;
}

void cloke_car_each_appearance(const cloke_car *car, void (*fn)(const char *name, int id, void *ctx), void *ctx) {
    struct each_appearance e = {fn, ctx};
    if (car->appearances)
        tree_each(car, car->appearances, each_appearance_leaf, &e);
}

void cloke_car_each_localization(const cloke_car *car, void (*fn)(const char *name, int id, void *ctx), void *ctx) {
    struct each_appearance e = {fn, ctx};
    if (car->localizations)
        tree_each(car, car->localizations, each_appearance_leaf, &e);
}

int cloke_car_set_localization(cloke_car *car, const char *name) {
    uint32_t len;
    const uint8_t *v = name ? find_string(car, car->localizations, name, &len) : NULL;
    car->localization = v && len >= 2 ? le16(v) : 0;
    return car->localization ? car->localization : name ? -1 : 0;
}

struct each_name {
    void (*fn)(const char *, void *);
    void *ctx;
};

static int each_name_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    (void)v, (void)vlen;
    struct each_name *e = ctx;
    char buf[256];
    if (klen >= sizeof buf)
        return 0;
    memcpy(buf, k, klen);
    buf[klen] = 0;
    e->fn(buf, e->ctx);
    return 0;
}

void cloke_car_each_name(const cloke_car *car, void (*fn)(const char *name, void *ctx), void *ctx) {
    struct each_name e = {fn, ctx};
    tree_each(car, car->facets, each_name_leaf, &e);
}

/* --- Renditionen ------------------------------------------------------------------------------ */

typedef struct {
    uint16_t attr[NATTR];
} attrs;

static void key_attrs(const cloke_car *car, const uint8_t *k, uint32_t klen, attrs *a) {
    memset(a, 0, sizeof *a);
    for (int i = 0; i < car->nkey && 2 * (uint32_t)i + 2 <= klen; i++)
        if (car->keyfmt[i] < NATTR)
            a->attr[car->keyfmt[i]] = le16(k + 2 * i);
}

typedef struct {
    const uint8_t *csi;
    uint32_t len;
    int width, height, scale, layout;
    uint32_t format;               /* Pixelformat als Zahl, 'ARGB' = 0x41524742 */
    const uint8_t *tlv, *data;     /* TLV-Bereich, Daten */
    uint32_t tlvlen, datalen;
} csi;

static int parse_csi(const uint8_t *v, uint32_t vlen, csi *c) {
    if (vlen < CSI_SIZE || memcmp(v, "ISTC", 4) != 0)
        return -1;
    c->csi = v;
    c->len = vlen;
    c->width = (int)le32(v + 12);
    c->height = (int)le32(v + 16);
    c->scale = (int)(le32(v + 20) / 100);
    c->format = le32(v + 24);
    c->layout = le16(v + 36);
    c->tlvlen = le32(v + 168);
    c->datalen = le32(v + 180);
    if (c->tlvlen > vlen - CSI_SIZE || c->datalen > vlen - CSI_SIZE - c->tlvlen)
        return -1;
    c->tlv = v + CSI_SIZE;
    c->data = c->tlv + c->tlvlen;
    if (c->scale < 1)
        c->scale = 1;
    return 0;
}

static const uint8_t *find_tlv(const csi *c, uint32_t type, uint32_t *len) {
    const uint8_t *p = c->tlv, *e = c->tlv + c->tlvlen;
    while (e - p >= 8) {
        uint32_t t = le32(p), l = le32(p + 4);
        if (l > (uint32_t)(e - p - 8))
            break;
        if (t == type) {
            *len = l;
            return p + 8;
        }
        p += 8 + l;
    }
    return NULL;
}

/* Suche nach dem passenden Namen: Facet-Attribute müssen stimmen, Idiom und Subtyp 0 sein, die
 * Lokalisierung die für diesen Namen geltende (Kopf, „Auswahl wie AppKit“); unter den Treffern
 * zählt die Wertung (Erscheinungsbild, links nach rechts, sRGB). */
typedef struct {
    const cloke_car *car;
    attrs facet;                  /* gesetzte Attribute des Namens */
    uint8_t facet_set[NATTR];
    int appearance;
    int localization;             /* Wert von Attribut 13, den die Treffer haben müssen */
    int want_color;
    /* Farbe: beste Rendition */
    int best_score;
    csi best;
    /* Bilder: beste je (Dim1, Dim2, Skalierung) */
    int nimg, maximg;
    struct imgcand {
        uint16_t dim1, dim2, appearance;
        int scale, score;
        csi c;
    } *img;
} search;

static int facet_match(const search *s, const attrs *a) {
    for (int i = 0; i < NATTR; i++)
        if (s->facet_set[i] && a->attr[i] != s->facet.attr[i])
            return 0;
    return 1;
}

/* Wertung ohne Lokalisierung; -1 = für AppKit auf dem Mac nicht wählbar */
static int score_attrs(const search *s, const attrs *a) {
    int sc = 100;
    if (a->attr[ATTR_IDIOM] != 0 || a->attr[ATTR_SUBTYPE] != 0)
        return -1;   /* iPad, Catalyst-Mac …: AppKit fragt CoreUI mit Idiom 0, Subtyp 0 */
    uint16_t ap = a->attr[ATTR_APPEARANCE];
    if (ap != 0) {
        if (s->appearance < 0 || ap != s->appearance)
            return -1;   /* anderes Erscheinungsbild */
        sc += 50;
    }
    if (a->attr[ATTR_DIRECTION] == 4)
        sc -= 20;   /* Fassung für rechts nach links (5 = links nach rechts) */
    if (a->attr[ATTR_GAMUT] != 0)
        sc -= 10;
    return sc;
}

static int score(const search *s, const attrs *a) {
    if (a->attr[ATTR_LOCALIZATION] != s->localization)
        return -1;   /* nur die geltende Lokalisierung bzw. nur die Basis (Kopf) */
    return score_attrs(s, a);
}

/* Erster Suchlauf von CoreUI mit der bevorzugten Lokalisierung: hat der Name dafür eine wählbare
 * Fassung, gilt sie für die ganze Suche (s->localization), sonst die Basis. */
static int localization_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    (void)v, (void)vlen;
    search *s = ctx;
    attrs a;
    key_attrs(s->car, k, klen, &a);
    if (a.attr[ATTR_LOCALIZATION] != s->car->localization || !facet_match(s, &a) || score_attrs(s, &a) < 0)
        return 0;
    s->localization = s->car->localization;
    return 1;
}

static int search_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    search *s = ctx;
    attrs a;
    key_attrs(s->car, k, klen, &a);
    if (!facet_match(s, &a))
        return 0;
    int sc = score(s, &a);
    csi c;
    if (sc < 0 || parse_csi(v, vlen, &c))
        return 0;
    if (s->want_color) {
        if (c.layout == LAYOUT_COLOR && sc > s->best_score) {
            s->best_score = sc;
            s->best = c;
        }
        return 0;
    }
    if (c.layout >= 1000 && c.layout != LAYOUT_INTERNAL_LINK)
        return 0;   /* Farben, Daten, Größenlisten */
    if (c.scale > 2)
        return 0;   /* @3x: AppKit fragt nur Skalierung 1 und 2 ab */
    if (c.format == 0x50444620 || c.format == 0x53564720)
        sc -= 20;   /* 'PDF ', 'SVG ': die Rasterfassungen daneben gehen vor */
    for (int i = 0; i < s->nimg; i++) {
        struct imgcand *ic = &s->img[i];
        if (ic->dim1 == a.attr[ATTR_DIM1] && ic->dim2 == a.attr[ATTR_DIM2] && ic->scale == c.scale) {
            if (sc > ic->score) {
                ic->score = sc;
                ic->appearance = a.attr[ATTR_APPEARANCE];
                ic->c = c;
            }
            return 0;
        }
    }
    if (s->nimg < s->maximg)
        s->img[s->nimg++] = (struct imgcand){a.attr[ATTR_DIM1], a.attr[ATTR_DIM2], a.attr[ATTR_APPEARANCE], c.scale, sc, c};
    return 0;
}

static int search_init(const cloke_car *car, const char *name, int appearance, search *s) {
    memset(s, 0, sizeof *s);
    s->car = car;
    s->appearance = appearance;
    s->best_score = -1;
    uint32_t len;
    const uint8_t *f = find_string(car, car->facets, name, &len);
    if (f == NULL || len < 6)
        return -1;
    uint16_t n = le16(f + 4);
    if (6 + 4 * (size_t)n > len)
        return -1;
    for (uint16_t i = 0; i < n; i++) {
        uint16_t id = le16(f + 6 + 4 * i), val = le16(f + 8 + 4 * i);
        if (id < NATTR) {
            s->facet.attr[id] = val;
            s->facet_set[id] = 1;
        }
    }
    if (car->localization)
        tree_each(car, car->renditions, localization_leaf, s);
    return 0;
}

int cloke_car_find_color(const cloke_car *car, const char *name, int appearance, cloke_car_color *out) {
    search s;
    if (search_init(car, name, appearance, &s))
        return -1;
    s.want_color = 1;
    tree_each(car, car->renditions, search_leaf, &s);
    if (s.best_score < 0)
        return -1;
    const uint8_t *d = s.best.data;
    if (s.best.datalen < 16 || memcmp(d, "RLOC", 4) != 0)
        return -1;
    uint32_t space = le32(d + 8) & 0xff, n = le32(d + 12);
    if (n < 1 || n > 4 || 16 + 8 * (size_t)n > s.best.datalen)
        return -1;
    memset(out, 0, sizeof *out);
    out->comp[3] = 1;
    for (uint32_t i = 0; i < n; i++)
        out->comp[i] = ledouble(d + 16 + 8 * i);
    /* Farbräume nach CoreUI (an Katalogen gemessen): 0/1 sRGB, 2 und Zweikomponentig Grau,
     * 3 Display P3, 4/5 erweitertes sRGB. */
    if (n <= 2) {
        out->space = CLOKE_CAR_GRAY;
        out->comp[3] = n == 2 ? out->comp[1] : 1;
        out->comp[1] = out->comp[2] = out->comp[0];
    } else
        out->space = space == 3 ? CLOKE_CAR_P3 : CLOKE_CAR_SRGB;
    return 0;
}

/* --- Pixel ------------------------------------------------------------------------------------ */

/* Kompression 2. CoreUI liest die Daten als BOMFile im gzip-Modus (-[_CSIRenditionBlockData
 * expandCSIBitmapData:fromSlice:makeReadOnly:]): Beginnen sie mit 1f 8b 08, entpackt zlib sie mit
 * inflateInit2(…, 47), also gzip- oder zlib-Kopf; sonst gelten sie als roh. CoreUI liest nur so
 * viel, wie das Bild braucht, was der Strom darüber hinaus enthält, zählt nicht. Ein Fehler im
 * Strom, auch eine falsche Prüfsumme am Ende, ergibt -1, ein zu kurzer Strom weniger als cap. */
static size_t gunzip(uint8_t *dst, size_t cap, const uint8_t *src, size_t n) {
    if (n < 3 || src[0] != 0x1f || src[1] != 0x8b || src[2] != 8) {
        size_t raw = n < cap ? n : cap;
        memcpy(dst, src, raw);
        return raw;
    }
    if (cap > UINT_MAX || n > UINT_MAX)
        return (size_t)-1;
    z_stream z;
    memset(&z, 0, sizeof z);
    if (inflateInit2(&z, 47) != Z_OK)
        return (size_t)-1;
    z.next_in = (Bytef *)(uintptr_t)src;
    z.avail_in = (uInt)n;
    z.next_out = dst;
    z.avail_out = (uInt)cap;
    int r = inflate(&z, Z_FINISH);   /* Z_BUF_ERROR: Ausgabe voll oder Eingabe zu Ende */
    size_t out = cap - z.avail_out;
    inflateEnd(&z);
    return r == Z_STREAM_END || r == Z_BUF_ERROR ? out : (size_t)-1;
}

static size_t decompress(uint32_t method, uint8_t *dst, size_t cap, const uint8_t *src, size_t n) {
    switch (method) {
    case 0:
        if (n > cap)
            return (size_t)-1;
        memcpy(dst, src, n);
        return n;
    case 2:
        return gunzip(dst, cap, src, n);
    case 3:   /* lzvn, roh oder in bvx-Rahmen */
        if (n >= 4 && memcmp(src, "bvx", 3) == 0)
            return cloke_lzfse_decode(dst, cap, src, n);
        return cloke_lzvn_decode(dst, cap, src, n);
    case 4:
        return cloke_lzfse_decode(dst, cap, src, n);
    default:
        return (size_t)-1;
    }
}

/* Kompression 1: Lauflängen je Zeile (CoreUI pk_decompressData mit decompressRLE8/16/32; nur in der
 * Form ohne KCBC-Blöcke). Daten: Art (uint32), Breite, Höhe (unbenutzt), dann je Zeile der Abstand
 * ihres Stroms vom Datenanfang (uint32). Art < 3: Einheiten zu 1 Byte, 3: 2 Byte, sonst 4 Byte;
 * Art 5 und 6 zählen 2 bzw. 4 Einheiten je Pixel. Strom: Kopf (uint32, Anzahl in den unteren 24
 * Bit); oberes Byte 0x80: ein Wert (eine Einheit) Anzahl-mal, sonst folgen Anzahl Einheiten. Eine
 * Zeile endet, sobald sie voll ist; ein Lauf darüber hinaus wird abgeschnitten. CoreUI prüft keine
 * Grenzen, der Leser lehnt Ströme ab, die über die Daten hinaus lesen. */
static int rle_decode(uint8_t *dst, size_t bpr, int w, int h, int bpp, const uint8_t *p, size_t n) {
    if (n < 12 || (n - 12) / 4 < (size_t)h)
        return -1;
    int32_t type = (int32_t)le32(p);   /* CoreUI vergleicht mit Vorzeichen: negativ wie < 3 */
    size_t u = type < 3 ? 1 : type == 3 ? 2 : 4, m = type == 5 ? 2 : type == 6 ? 4 : 1;
    if (u * m != (size_t)bpp)
        return -1;
    size_t units = (size_t)w * m;
    for (int y = 0; y < h; y++) {
        uint8_t *d = dst + (size_t)y * bpr;
        size_t o = le32(p + 12 + 4 * (size_t)y), pos = 0;
        while (pos < units) {
            if (o > n || n - o < 4)
                return -1;
            uint32_t hdr = le32(p + o);
            size_t cnt = hdr & 0xffffff, take = cnt < units - pos ? cnt : units - pos;
            if (hdr >> 24 == 0x80) {
                if (n - o - 4 < u)
                    return -1;
                for (size_t i = 0; i < take; i++)
                    memcpy(d + (pos + i) * u, p + o + 4, u);
                o += 4 + u;
            } else {
                if ((n - o - 4) / u < take)
                    return -1;
                memcpy(d + pos * u, p + o + 4, take * u);
                o += 4 + cnt * u;
            }
            pos += take;
        }
    }
    return 0;
}

/* --- Kompression 11: Deepmap2 ----------------------------------------------------------------- */

/* vImage packt unter 4096 Byte mit rohem lzvn, sonst mit lzfse. 0 = genau size Bytes. */
static int dm2_unpack(uint8_t *dst, size_t size, const uint8_t *src, size_t n) {
    size_t r = size < 4096 ? cloke_lzvn_decode(dst, size, src, n) : cloke_lzfse_decode(dst, size, src, n);
    return r == size ? 0 : -1;
}

/* float -> Halbfloat (IEEE 754 binary16), zur nächsten geraden Zahl gerundet wie fcvt auf arm64 */
static uint16_t half_from_float(float f) {
    uint32_t x;
    memcpy(&x, &f, sizeof x);
    uint32_t sign = x >> 16 & 0x8000, ax = x & 0x7fffffff, h, rem, half;
    if (ax > 0x7f800000)
        return (uint16_t)(sign | 0x7e00 | (ax >> 13 & 0x3ff));   /* NaN */
    if (ax >= 0x47800000)
        return (uint16_t)(sign | 0x7c00);   /* ab 65536 unendlich */
    if (ax >= 0x38800000) {   /* normal: Exponent umrechnen, 13 Bits runden */
        h = (ax - 0x38000000) >> 13;
        rem = ax & 0x1fff;
        half = 0x1000;
    } else {   /* subnormal: Vielfache von 2^-24 */
        int shift = 126 - (int)(ax >> 23);
        uint32_t m = (ax & 0x7fffff) | (ax >> 23 ? 0x800000 : 0);
        if (shift > 24)
            return (uint16_t)sign;
        h = m >> shift;
        rem = m & ((1u << shift) - 1);
        half = 1u << (shift - 1);
    }
    if (rem > half || (rem == half && (h & 1)))
        h++;   /* Übertrag in den Exponenten ist richtig, bis 0x7c00 = unendlich */
    return (uint16_t)(sign | h);
}

static void put16(uint8_t *d, uint16_t v) {
    d[0] = (uint8_t)v;
    d[1] = (uint8_t)(v >> 8);
}

typedef struct {
    int mode;            /* 1 roh, 2 Standard, 3 verlustfrei, 4 Palette */
    int shift;           /* Chroma um 1 Bit verschoben gespeichert */
    int fmt;             /* vImage-Pixelformat: 2 GA88, 4 RGBA8888, 18 GA16F, 20 RGBA16F */
    int bpp;             /* Bytes je Pixel: 2, 4 (Byte-Reihenfolge wie CoreUI: BGRA), 4, 8 */
    float scale;         /* 16F: Wert eines Restwerts, 2^(1 - Kopfbyte 6) */
    int tw, th;          /* Kachelgröße */
    int npal, paltype;   /* Palette: Einträge, 4 mit Alpha, 3 Alpha aus eigener Ebene */
    uint8_t pal[256][4];
} dm2hdr;

/* Werte einer Zeile des Standardmodus: je Pixel 3 int16 (Y, Co, Cg bzw. Y, 0, 0) */
typedef uint16_t dm2px;
#define S16(v) ((int)(int16_t)(v))

/* Standardmodus: Alpha-Ebene, ein Prädiktor-Byte je Zeile, dann obere und untere Bytes der
 * Restwerte (je Zeile 3 bzw. 1 Wert je Pixel). Restwert v: Bit 0 Vorzeichen, Rest Betrag. Nach
 * der Prädiktion (vImage DeepmapUnpredict*) YCoCg-R zurück, Division durch 2 zur Null hin. */
static int dm2_default(const dm2hdr *h, uint8_t *dst, size_t bpr, int w, int ht, const uint8_t *src, size_t n,
                       dm2px *prev, dm2px *out, dm2px *res) {
    size_t px = (size_t)w * (size_t)ht, comp = h->fmt == 4 || h->fmt == 20 ? 3 : 1, sw = (size_t)w, nv = 3 * sw;
    size_t size = ((size_t)ht + px + 2 * comp * px + 15) & ~(size_t)15;
    uint8_t *buf = malloc(size);
    if (buf == NULL || dm2_unpack(buf, size, src, n)) {
        free(buf);
        return -1;
    }
    const uint8_t *alpha = buf, *pred = buf + px, *hi = pred + (size_t)ht, *lo = hi + comp * px;
    memset(out, 0, nv * sizeof *out);
    memset(res, 0, nv * sizeof *res);
    for (int y = 0; y < ht; y++, alpha += sw, hi += comp * sw, lo += comp * sw) {
        memcpy(prev, out, nv * sizeof *out);   /* Zeile 0: Nullen */
        for (size_t x = 0; x < sw; x++)
            for (size_t k = 0; k < comp; k++) {
                unsigned v = lo[comp * x + k] | (unsigned)hi[comp * x + k] << 8;
                res[3 * x + k] = (dm2px)(v & 1 ? -(int)(v >> 1) : (int)(v >> 1));
            }
        switch (pred[y]) {
        case 0:   /* keiner */
            memcpy(out, res, nv * sizeof *out);
            break;
        case 1:   /* "Paeth" nur mit links und oben, entschieden an Y, gilt für alle drei Werte */
            for (int k = 0; k < 3; k++)
                out[k] = (dm2px)(res[k] + prev[k]);
            for (size_t i = 3; i < nv; i += 3) {
                int a = S16(out[i - 3]), b = S16(prev[i]), c = S16(prev[i - 3]);
                const dm2px *s = abs(b - c) > abs(a - c) ? prev + i : out + (i - 3);
                for (size_t k = 0; k < 3; k++)
                    out[i + k] = (dm2px)(res[i + k] + s[k]);
            }
            break;
        case 2:   /* links */
            for (size_t i = 0; i < nv; i++)
                out[i] = (dm2px)(res[i] + (i >= 3 ? out[i - 3] : 0));
            break;
        case 3:   /* oben */
            for (size_t i = 0; i < nv; i++)
                out[i] = (dm2px)(res[i] + prev[i]);
            break;
        case 4: { /* Mittel aus links und oben; vImage summiert ab 8 Pixeln Breite in 16 Bit (Vektor),
                     nur die letzten zwei Pixel in 32 Bit */
            size_t wrap = w > 7 ? nv - 6 : 3;
            for (size_t i = 0; i < nv; i++) {
                if (i < 3) {
                    out[i] = (dm2px)(res[i] + prev[i]);
                    continue;
                }
                int s = S16(out[i - 3]) + S16(prev[i]) + 1;
                out[i] = (dm2px)(res[i] + (i < wrap ? S16(s) : s) / 2);
            }
            break;
        }
        default:  /* vImage lässt die Zeile dann wie die vorige */
            break;
        }
        uint8_t *d = dst + (size_t)y * bpr;
        for (size_t x = 0; x < sw; x++, d += h->bpp) {
            const dm2px *v = out + 3 * x;
            if (comp == 1) {
                if (h->fmt == 2) {
                    d[0] = (uint8_t)v[0];
                    d[1] = alpha[x];
                } else {
                    put16(d, half_from_float((float)S16(v[0]) * h->scale));
                    put16(d + 2, half_from_float(alpha[x] * (1 / 255.0f)));
                }
                continue;
            }
            int co = S16(v[1] << h->shift), cg = S16(v[2] << h->shift);
            int t = S16(v[0]) - cg / 2, b = S16(t - co / 2);
            if (h->fmt == 4) {
                d[0] = (uint8_t)(b + co);
                d[1] = (uint8_t)(t + cg);
                d[2] = (uint8_t)b;
                d[3] = alpha[x];
                continue;
            }
            /* RGBA16F (vImage DeepmapConvertRowA8_YCC16StoRGBA16F): Werte in 16 Bit, mal scale, als
             * Halbfloat; Alpha a / 255 */
            put16(d, half_from_float((float)S16(b + co) * h->scale));
            put16(d + 2, half_from_float((float)S16(t + cg) * h->scale));
            put16(d + 4, half_from_float((float)b * h->scale));
            put16(d + 6, half_from_float(alpha[x] * (1 / 255.0f)));
        }
    }
    free(buf);
    return 0;
}

/* Verlustfrei: die Pixel selbst; Palette: Index je Pixel (Art 3: vorher eine Alpha-Ebene). */
static int dm2_plain(const dm2hdr *h, uint8_t *dst, size_t bpr, int w, int ht, const uint8_t *src, size_t n) {
    size_t px = (size_t)w * (size_t)ht, row = (size_t)w * (size_t)h->bpp;
    size_t size = h->mode == 3 ? px * (size_t)h->bpp : h->paltype == 3 ? 2 * px : px;
    if (h->mode == 4 && h->paltype != 3 && h->paltype != 4)
        return -1;
    uint8_t *buf = malloc(size ? size : 1);
    int ok = buf && dm2_unpack(buf, size, src, n) == 0;
    for (int y = 0; ok && y < ht; y++) {
        uint8_t *d = dst + (size_t)y * bpr;
        if (h->mode == 3) {
            memcpy(d, buf + (size_t)y * row, row);
            continue;
        }
        for (size_t x = 0, j = (size_t)y * (size_t)w; x < (size_t)w; x++, j++, d += 4) {
            unsigned idx = h->paltype == 3 ? buf[px + j] : buf[j];
            if (h->paltype == 4 && idx >= (unsigned)h->npal) {
                ok = 0;
                break;
            }
            memcpy(d, h->pal[idx], 4);   /* über npal hinaus Nullen, wie in vImage */
            if (h->paltype == 3)
                d[3] = buf[j];
        }
    }
    free(buf);
    return ok ? 0 : -1;
}

/* Deepmap2-Strom (vImageDeepmap2Decode): "dmp2", Modus, Chroma-Verschiebung, Genauigkeit (10),
 * Pixelformat (2 GA88, 4 RGBA8888, 18 GA16F, 20 RGBA16F), Kachelbreite und -höhe (uint16); bei Palette
 * noch Anzahl (uint16), Art (uint16) und je Eintrag 4 Byte. Danach die Kacheln zeilenweise, je Kachel
 * Länge (uint32) und Daten; Modus 1 sind ungepackte Pixel ohne Kacheln. Zeile 0 jeder Kachel sieht
 * Nullen als vorige Zeile (vImage: was von der Kachel davor im Puffer steht; in allen Katalogen ohne
 * Unterschied). Bei 16F schreibt vImage Halbfloat, dst hat dann 4 bzw. 8 Byte je Pixel. */
static int dm2_decode(uint8_t *dst, size_t bpr, int w, int ht, int fmt, const uint8_t *p, size_t n) {
    int bpp = fmt == 2 ? 2 : fmt == 4 || fmt == 18 ? 4 : fmt == 20 ? 8 : 0;
    if (bpp == 0 || n < 12 || memcmp(p, "dmp2", 4) != 0 || p[7] != fmt || p[4] < 1 || p[4] > 4)
        return -1;
    dm2hdr *h = calloc(1, sizeof *h);
    if (h == NULL)
        return -1;
    h->mode = p[4];
    h->shift = p[5] != 0;
    h->fmt = fmt;
    h->bpp = bpp;
    h->scale = ldexpf(1.0f, 1 - p[6]);
    h->tw = le16(p + 8);
    h->th = le16(p + 10);
    size_t hl = 12;
    if (h->mode == 4 && n > 12) {
        uint32_t v = n >= 16 ? le32(p + 12) : 0;
        h->npal = (int)(v & 0xffff);
        h->paltype = (int)(v >> 16);
        /* vImage schreibt Paletteneinträge immer mit 4 Byte, bei 16F wäre das Unsinn */
        if (fmt != 4 || n < 16 || h->npal > 256 || (h->paltype != 3 && h->paltype != 4) ||
            (n - 16) / 4 < (size_t)h->npal)
            goto fail;
        memcpy(h->pal, p + 16, 4 * (size_t)h->npal);
        hl = 16 + 4 * (size_t)h->npal;
    }
    p += hl;
    n -= hl;
    if (h->mode == 1) {
        size_t row = (size_t)w * (size_t)bpp;
        if (n != row * (size_t)ht)
            goto fail;
        for (int y = 0; y < ht; y++)
            memcpy(dst + (size_t)y * bpr, p + (size_t)y * row, row);
        free(h);
        return 0;
    }
    if (h->tw == 0 || h->th == 0)
        goto fail;
    /* Zeilenpuffer des Standardmodus, so breit wie eine Kachel */
    size_t tw = (size_t)(w < h->tw ? w : h->tw);
    dm2px *rows = h->mode == 2 ? malloc(3 * 3 * tw * sizeof *rows) : NULL;
    if (h->mode == 2 && rows == NULL)
        goto fail;
    int ok = 1;
    for (int y = 0; ok && y < ht; y += h->th)
        for (int x = 0; ok && x < w; x += h->tw) {
            uint32_t len;
            if (n < 4 || (len = le32(p)) > n - 4) {
                ok = 0;
                break;
            }
            int cw = w - x < h->tw ? w - x : h->tw, ch = ht - y < h->th ? ht - y : h->th;
            uint8_t *d = dst + (size_t)y * bpr + (size_t)x * (size_t)bpp;
            size_t ln = w <= h->tw && ht <= h->th ? n - 4 : len;   /* eine Kachel: vImage gibt den Rest mit */
            ok = (h->mode == 2 ? dm2_default(h, d, bpr, cw, ch, p + 4, ln, rows, rows + 3 * tw, rows + 6 * tw)
                               : dm2_plain(h, d, bpr, cw, ch, p + 4, ln)) == 0;
            p += 4 + (size_t)len;
            n -= 4 + (size_t)len;
        }
    free(rows);
    free(h);
    return ok ? 0 : -1;
fail:
    free(h);
    return -1;
}

/* Rahmen um den Deepmap2-Strom im MLEC- bzw. KCBC-Block (CoreUI): Art (< 2), Pixelformat (uint32),
 * Länge (uint64), dann der Strom. rows Zeilen ab dst. */
static int dm2_block(uint8_t *dst, size_t bpr, int w, int rows, int fmt, const uint8_t *p, size_t n) {
    if (n < 16 || le32(p) >= 2 || le32(p + 4) != (uint32_t)fmt || le32(p + 12) != 0 || le32(p + 8) > n - 16)
        return -1;
    return dm2_decode(dst, bpr, w, rows, fmt, p + 16, le32(p + 8));
}

/* --- 16-Bit-Kanäle: Halbfloat in erweitertem sRGB -> 8-Bit-sRGB ---------------------------------- */

/* So wie CoreGraphics CoreUIs Bild in einen 8-Bit-sRGB-Kontext zeichnet. CoreGraphics nimmt dafür
 * vImageConvert_AnyToAny (gemessen mit sample(1)), Stufe für Stufe nachgebaut und vollständig
 * gegen vImage geprüft:
 *   Halbfloat -> 16Q12 (mal 4096, zur geraden Zahl gerundet, auf int16 gesättigt, NaN 0),
 *   Alpha herausrechnen in 16Q12 (Alpha auf 0..4096 begrenzt, Farbe mal 4096/Alpha aus der
 *     Tabelle _Unpremultiply_16Q12_table: Ganzzahlteil und Bruchteil in 1/32768, sqrdmulh;
 *     ohne Sättigung, große Werte laufen in int16 über; bei Grau vorher Farbe = min(Farbe, Alpha),
 *     vImageUnpremultiplyData_Chunky16Q12AlphaLast),
 *   16Q12 -> 8 Bit ((auf 0..4096 begrenzt) * 255 + 2048) >> 12,
 *   Alpha wieder hinein (c * a + 127) / 255.
 * Die parametrische Farbkurve dazwischen ändert für erweitertes sRGB -> sRGB nichts. */
static int q12_from_half(uint16_t h) {
    int e = h >> 10 & 0x1f, m = h & 0x3ff, neg = h >> 15, v;
    if (e == 0x1f)
        return m ? 0 : neg ? -32768 : 32767;
    if (e < 2)
        return 0;   /* unter 2^-13: mal 4096 unter 0,5 */
    m |= 0x400;   /* Wert = m * 2^(e - 25), mal 4096 = m * 2^(e - 13) */
    if (e >= 13)
        v = e >= 19 ? 0x10000 : m << (e - 13);
    else {
        int sh = 13 - e, rem = m & ((1 << sh) - 1), half = 1 << (sh - 1);
        v = m >> sh;
        if (rem > half || (rem == half && (v & 1)))
            v++;
    }
    return neg ? (v > 32768 ? -32768 : -v) : v > 32767 ? 32767 : v;
}

static int q12_unpremultiply(int c, int a) {   /* a schon auf 0..4096 begrenzt */
    if (a == 0)
        return 0;
    int q = 4096 / a, f = (int)(((long)(4096 % a) * 65536 + a) / (2 * a));
    return S16(c * q + ((2 * c * f + 32768) >> 16));
}

static int q12_to8(int v) {
    return ((v < 0 ? 0 : v > 4096 ? 4096 : v) * 255 + 2048) >> 12;
}

/* Erweitertes Grau ist kein sRGB: CoreGraphics rechnet es über linear (sRGB-Kurve, Tabelle in 16Q12,
 * gerundet), Matrix Grau -> RGB (1, 1, 1), sRGB-Kurve zurück (16Q12, gerundet). Die Rundung in linear
 * verschiebt die dunklen Stufen. t[v] = 8-Bit-Wert für v = 0..4096, darunter 0, darüber 255. */
static void gray_table(uint8_t t[4097]) {
    for (int v = 0; v <= 4096; v++) {
        double x = v / 4096.0, l = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4);
        double y = floor(l * 4096 + 0.5) / 4096, s = y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1 / 2.4) - 0.055;
        t[v] = (uint8_t)q12_to8((int)floor(s * 4096 + 0.5));
    }
}

/* Eine Zeile RGBA- bzw. Grau+Alpha-Halbfloat (vormultipliert) als RGBA8 (vormultipliert); gray: Tabelle
 * aus gray_table für Grau+Alpha. */
static void half_row_to_srgb8(uint8_t *o, const uint8_t *s, int w, const uint8_t *gray) {
    for (int x = 0; x < w; x++, o += 4, s += gray ? 4 : 8) {
        int n = gray ? 1 : 3, a = q12_from_half(le16(s + 2 * n));
        a = a < 0 ? 0 : a > 4096 ? 4096 : a;
        int a8 = q12_to8(a);
        for (int k = 0; k < n; k++) {
            int c = q12_from_half(le16(s + 2 * k));
            int v = q12_unpremultiply(gray && c > a ? a : c, a);
            int c8 = gray ? v < 0 ? 0 : v > 4096 ? 255 : gray[v] : q12_to8(v);
            o[k] = (uint8_t)((c8 * a8 + 127) / 255);
        }
        if (gray)
            o[1] = o[2] = o[0];
        o[3] = (uint8_t)a8;
    }
}

/* Pixel einer Bild-Rendition, wie CoreUI sie entpackt, alle mit vormultipliertem Alpha:
 * 'ARGB' BGRA, 'GA8 ' Grau + Alpha, 'RGBW' RGBA und 'GA16' Grau + Alpha als Halbfloat (CoreUI:
 * erweitertes sRGB bzw. erweitertes Grau). *bpp Bytes je Pixel, *bpr Bytes je Zeile. */
static uint8_t *decode_raw(const csi *c, int *bppout, size_t *bprout) {
    int bpp, fmt;   /* fmt: Pixelformat von vImage für Deepmap2 */
    switch (c->format) {
    case 0x41524742:   /* 'ARGB' */
        bpp = fmt = 4;
        break;
    case 0x47413820:   /* 'GA8 ' */
        bpp = fmt = 2;
        break;
    case 0x52474257:   /* 'RGBW' */
        bpp = 8;
        fmt = 20;
        break;
    case 0x47413136:   /* 'GA16' */
        bpp = 4;
        fmt = 18;
        break;
    default:
        return NULL;
    }
    if (c->width <= 0 || c->height <= 0 || c->width > 16384 || c->height > 16384)
        return NULL;
    const uint8_t *d = c->data;
    uint32_t dl = c->datalen;
    if (dl < 16 || memcmp(d, "MLEC", 4) != 0)
        return NULL;
    uint32_t method = le32(d + 8), count = le32(d + 12);
    /* Deepmap2 kennt keine Zeilenfüllung; TLV 1007 ist dort oft kleiner als die Zeile */
    uint32_t tl;
    const uint8_t *t = method == 11 ? NULL : find_tlv(c, 1007, &tl);
    size_t bpr = t && tl >= 4 ? le32(t) : (size_t)c->width * (size_t)bpp;
    if (bpr < (size_t)c->width * (size_t)bpp)
        return NULL;
    size_t size = bpr * (size_t)c->height;
    uint8_t *raw = malloc(size);
    if (raw == NULL)
        return NULL;
    const uint8_t *p = d + 16, *e = d + dl;
    if (e - p >= 4 && memcmp(p, "KCBC", 4) == 0) {
        size_t row = 0;
        for (uint32_t i = 0; i < count; i++) {
            if (e - p < 20 || memcmp(p, "KCBC", 4) != 0)
                goto fail;
            uint32_t rows = le32(p + 12), len = le32(p + 16);
            p += 20;
            if (len > (size_t)(e - p) || rows > (size_t)c->height - row)
                goto fail;
            size_t want = rows * bpr;
            if (method == 11 ? dm2_block(raw + row * bpr, bpr, c->width, (int)rows, fmt, p, len) != 0
                             : decompress(method, raw + row * bpr, want, p, len) != want)
                goto fail;
            row += rows;
            p += len;
        }
        if (row != (size_t)c->height)
            goto fail;
    } else {
        size_t len = count <= (size_t)(e - p) ? count : (size_t)(e - p);
        int bad = method == 11 ? dm2_block(raw, bpr, c->width, c->height, fmt, p, len) != 0
                : method == 1  ? rle_decode(raw, bpr, c->width, c->height, bpp, p, len) != 0
                               : decompress(method, raw, size, p, len) != size;
        if (bad)
            goto fail;
    }
    *bppout = bpp;
    *bprout = bpr;
    return raw;
fail:
    free(raw);
    return NULL;
}

/* Pixel einer Bild-Rendition als RGBA (vormultipliert, dicht gepackt). NULL bei Fehlern. */
static uint8_t *decode_pixels(const csi *c) {
    int bpp;
    size_t bpr;
    uint8_t *raw = decode_raw(c, &bpp, &bpr);
    uint8_t *out = raw ? malloc((size_t)c->width * (size_t)c->height * 4) : NULL;
    if (out == NULL) {
        free(raw);
        return NULL;
    }
    int wide = c->format == 0x52474257 || c->format == 0x47413136;
    uint8_t gray[4097];
    if (c->format == 0x47413136)
        gray_table(gray);
    for (int y = 0; y < c->height; y++) {
        const uint8_t *s = raw + (size_t)y * bpr;
        uint8_t *o = out + (size_t)y * (size_t)c->width * 4;
        if (wide) {
            half_row_to_srgb8(o, s, c->width, bpp == 4 ? gray : NULL);
            continue;
        }
        for (int x = 0; x < c->width; x++, o += 4)
            if (bpp == 4) {
                o[0] = s[4 * x + 2];
                o[1] = s[4 * x + 1];
                o[2] = s[4 * x + 0];
                o[3] = s[4 * x + 3];
            } else {
                o[0] = o[1] = o[2] = s[2 * x];
                o[3] = s[2 * x + 1];
            }
    }
    free(raw);
    return out;
}

/* Rendition mit genau diesen Attributen (Verweisziel), alle anderen 0. */
typedef struct {
    const cloke_car *car;
    attrs want;
    csi found;
    int ok;
} exact;

static int exact_leaf(const uint8_t *k, uint32_t klen, const uint8_t *v, uint32_t vlen, void *ctx) {
    exact *x = ctx;
    attrs a;
    key_attrs(x->car, k, klen, &a);
    if (memcmp(&a, &x->want, sizeof a) != 0 || parse_csi(v, vlen, &x->found))
        return 0;
    x->ok = 1;
    return 1;
}

static int image_from(const cloke_car *car, const csi *c, cloke_car_image *img) {
    memset(img, 0, sizeof *img);
    img->scale = c->scale;
    if (c->layout == LAYOUT_INTERNAL_LINK) {
        uint32_t tl;
        const uint8_t *t = find_tlv(c, 1010, &tl);
        if (t == NULL || tl < 30 || memcmp(t, "KLNI", 4) != 0)
            return -1;
        uint32_t x = le32(t + 8), y = le32(t + 12), w = le32(t + 16), h = le32(t + 20), kl = le32(t + 26);
        if (kl > tl - 30)
            return -1;
        exact ex = {.car = car};
        for (uint32_t i = 0; i + 4 <= kl; i += 4) {
            uint16_t id = le16(t + 30 + i), val = le16(t + 32 + i);
            if (id < NATTR)
                ex.want.attr[id] = val;
        }
        tree_each(car, car->renditions, exact_leaf, &ex);
        if (!ex.ok || ex.found.layout == LAYOUT_INTERNAL_LINK)
            return -1;
        if (w == 0 || h == 0 || x > (uint32_t)ex.found.width || w > (uint32_t)ex.found.width - x ||
            y > (uint32_t)ex.found.height || h > (uint32_t)ex.found.height - y)
            return -1;
        uint8_t *atlas = decode_pixels(&ex.found);
        if (atlas == NULL)
            return -1;
        /* y zählt von unten (CoreGraphics), die Zeilen liegen oben zuerst */
        size_t top = (size_t)ex.found.height - y - h;
        img->width = (int)w;
        img->height = (int)h;
        img->rgba = malloc((size_t)w * h * 4);
        if (img->rgba)
            for (uint32_t r = 0; r < h; r++)
                memcpy(img->rgba + (size_t)r * w * 4, atlas + ((top + r) * (size_t)ex.found.width + x) * 4,
                       (size_t)w * 4);
        free(atlas);
        return img->rgba ? 0 : -1;
    }
    if (c->datalen >= 12 && memcmp(c->data, "DWAR", 4) == 0) {
        uint32_t len = le32(c->data + 8);
        if (len > c->datalen - 12)
            return -1;
        img->width = c->width;
        img->height = c->height;
        img->encoded = malloc(len ? len : 1);
        if (img->encoded == NULL)
            return -1;
        memcpy(img->encoded, c->data + 12, len);
        img->encoded_len = len;
        return 0;
    }
    img->width = c->width;
    img->height = c->height;
    img->rgba = decode_pixels(c);
    return img->rgba ? 0 : -1;
}

/* Kenndaten ohne Pixel; Breite und Höhe eines Atlasausschnitts aus dem Verweis */
static int info_from(const csi *c, cloke_car_image *img) {
    memset(img, 0, sizeof *img);
    img->scale = c->scale;
    img->width = c->width;
    img->height = c->height;
    if (c->layout == LAYOUT_INTERNAL_LINK) {
        uint32_t tl;
        const uint8_t *t = find_tlv(c, 1010, &tl);
        if (t == NULL || tl < 30 || memcmp(t, "KLNI", 4) != 0)
            return -1;
        img->width = (int)le32(t + 16);
        img->height = (int)le32(t + 20);
    }
    return 0;
}

static int find_images(const cloke_car *car, const char *name, int appearance, cloke_car_image *out, int max, int pixels) {
    search s;
    if (max <= 0 || search_init(car, name, appearance, &s))
        return 0;
    s.maximg = max;
    s.img = calloc((size_t)max, sizeof *s.img);
    if (s.img == NULL)
        return 0;
    tree_each(car, car->renditions, search_leaf, &s);
    int n = 0;
    for (int i = 0; i < s.nimg; i++)
        if ((pixels ? image_from(car, &s.img[i].c, &out[n]) : info_from(&s.img[i].c, &out[n])) == 0) {
            out[n].appearance = s.img[i].appearance;
            out[n].dim1 = s.img[i].dim1;
            out[n].dim2 = s.img[i].dim2;
            n++;
        }
    free(s.img);
    return n;
}

int cloke_car_find_images(const cloke_car *car, const char *name, int appearance, cloke_car_image *out, int max) {
    return find_images(car, name, appearance, out, max, 1);
}

int cloke_car_find_image_infos(const cloke_car *car, const char *name, int appearance, cloke_car_image *out, int max) {
    return find_images(car, name, appearance, out, max, 0);
}

void cloke_car_free_images(cloke_car_image *img, int n) {
    for (int i = 0; i < n; i++) {
        free(img[i].rgba);
        free(img[i].encoded);
        img[i].rgba = img[i].encoded = NULL;
    }
}
