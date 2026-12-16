/* Leser für Apples Asset-Kataloge (Assets.car) in reinem C, für Darlings AppKit auf ClokeOS
 * (appkit/akcompat.m: +[NSColor colorNamed:], +[NSImage imageNamed:]) und den Host-Test
 * macapps/cartest.m. Format und Grenzen: appkit/carreader.c. */
#ifndef CLOKE_CARREADER_H
#define CLOKE_CARREADER_H
#include <stddef.h>
#include <stdint.h>

/* Nur innerhalb von AppKit sichtbar, kein Export neben Apples Symbolen. */
#pragma GCC visibility push(hidden)

/* lzfse-Strom (bvx…-Blöcke) bzw. rohes lzvn entpacken. Gibt die Länge zurück, (size_t)-1 bei
 * Fehlern oder wenn cap nicht reicht. appkit/lzfsedec.c */
size_t cloke_lzfse_decode(uint8_t *dst, size_t cap, const uint8_t *src, size_t n);
size_t cloke_lzvn_decode(uint8_t *dst, size_t cap, const uint8_t *src, size_t n);

typedef struct cloke_car cloke_car;

cloke_car *cloke_car_open(const char *path);
void cloke_car_close(cloke_car *car);

/* ID eines Erscheinungsbilds ("NSAppearanceNameAqua" …) aus APPEARANCEKEYS, -1 wenn unbekannt. */
int cloke_car_appearance(const cloke_car *car, const char *name);

/* Alle Erscheinungsbilder des Katalogs (APPEARANCEKEYS) mit ID, in Dateireihenfolge (nach Namen). */
void cloke_car_each_appearance(const cloke_car *car, void (*fn)(const char *name, int id, void *ctx), void *ctx);

/* Alle Lokalisierungen des Katalogs (LOCALIZATIONKEYS: "de", "en_GB", "zh-Hans" …) mit ID, in
 * Dateireihenfolge. Kataloge ohne lokalisierte Fassungen haben keine. */
void cloke_car_each_localization(const cloke_car *car, void (*fn)(const char *name, int id, void *ctx), void *ctx);

/* Bevorzugte Lokalisierung des Katalogs, wie CoreUI sie beim Öffnen festlegt (die Sprachwahl selbst
 * macht der Aufrufer, akcompat.m). Danach liefern Farb- und Bildsuche für Namen mit Fassungen in
 * dieser Lokalisierung nur diese, für alle anderen Namen die Basisfassungen. NULL oder ein
 * unbekannter Name: nur Basisfassungen (Grundzustand). Gibt die ID zurück, 0 für NULL, -1 wenn
 * unbekannt. */
int cloke_car_set_localization(cloke_car *car, const char *name);

/* Alle Namen des Katalogs (FACETKEYS). */
void cloke_car_each_name(const cloke_car *car, void (*fn)(const char *name, void *ctx), void *ctx);

enum { CLOKE_CAR_SRGB = 0, CLOKE_CAR_GRAY = 1, CLOKE_CAR_P3 = 2 };

typedef struct {
    int space;        /* CLOKE_CAR_SRGB, _GRAY (comp[0] Weiß, comp[1] Alpha), _P3 */
    double comp[4];   /* r, g, b, a */
} cloke_car_color;

/* Benannte Farbe. appearance: ID aus cloke_car_appearance oder -1. Bevorzugt die Fassung für
 * dieses Erscheinungsbild, sonst die neutrale; nur Idiom universal wie bei AppKit auf dem Mac
 * (iPad- und Catalyst-Fassungen zählen nicht), Lokalisierung wie bei cloke_car_set_localization.
 * 0 = gefunden. */
int cloke_car_find_color(const cloke_car *car, const char *name, int appearance, cloke_car_color *out);

typedef struct {
    int width, height;     /* Pixel */
    int scale;             /* 1, 2, 3 */
    uint8_t *rgba;         /* RGBA, Alpha vormultipliert, width * 4 Bytes je Zeile, oben zuerst */
    uint8_t *encoded;      /* stattdessen PNG/JPEG-Datei (RAWD-Rendition) */
    size_t encoded_len;
    int appearance;        /* Erscheinungsbild-ID der Rendition, 0 = ohne (System) */
    int dim1, dim2;        /* Größenindex in einem Symbolsatz (Xcode "Icon Set"), sonst 0 */
} cloke_car_image;

/* Alle Fassungen (Größen, Skalierungen) eines benannten Bilds, höchstens max. Wie AppKit auf dem
 * Mac nur Skalierung 1 und 2 und nur Idiom universal; ein Name nur mit @3x- oder iPad-Fassungen
 * ergibt 0. Lokalisierte Fassungen nach cloke_car_set_localization, sonst nur die Basis. Gibt die
 * Anzahl zurück; freigeben mit cloke_car_free_images. */
int cloke_car_find_images(const cloke_car *car, const char *name, int appearance, cloke_car_image *out, int max);
void cloke_car_free_images(cloke_car_image *img, int n);

/* Wie cloke_car_find_images, aber nur Größe, Skalierung, Erscheinungsbild und Dimensionen, ohne
 * Pixel (rgba und encoded bleiben NULL; bei Dateien gilt die Größe aus der Rendition, oft 0). */
int cloke_car_find_image_infos(const cloke_car *car, const char *name, int appearance, cloke_car_image *out, int max);

#pragma GCC visibility pop
#endif
