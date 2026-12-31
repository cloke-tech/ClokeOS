// clexif.h - ClokeOS: Aufnahmedaten (EXIF) aus JPEG, PNG, WebP, TIFF, HEIC und AVIF lesen und in eine neue JPEG-Datei mitnehmen
#ifndef CLEXIF_H
#define CLEXIF_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { uint8_t *data; size_t size; } cl_exif;         // der TIFF-Block ohne "Exif\0\0"

bool cl_exif_read(const char *path, cl_exif *e);                // danach free(e->data)
int cl_exif_orientation(const cl_exif *e);                      // 1 bis 8, 1 auch, wenn nichts dasteht
// Texte und Zahlen: tag wie in der Norm, GPS-Angaben mit 0x10000 davor; false: steht nicht drin
bool cl_exif_text(const cl_exif *e, int tag, char *to, size_t room);
bool cl_exif_number(const cl_exif *e, int tag, int index, double *v);
bool cl_exif_place(const cl_exif *e, double *lat, double *lon);
// Für das geänderte Bild: aufrecht, neue Größe, und das alte Vorschaubildchen verschwindet (es zeigte ja noch das ganze Bild)
void cl_exif_refit(cl_exif *e, int w, int h);
// Eine JPEG-Datei ohne Verlust drehen: Kopie mit anderer Lage. false: geht hier nicht
bool cl_exif_turned(const char *from, const char *to, int orientation);
#endif
