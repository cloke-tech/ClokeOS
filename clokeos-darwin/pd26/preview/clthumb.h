// clthumb.h - ClokeOS: kleine Vorschaubilder von Dateien für Fundus und seine Öffnen-Dialoge, im Hintergrund erzeugt.
//
// Reines C ohne Cocoa, damit es in PureDarwins und im Mac-AppKit gleich läuft. Die Bilder rechnen eigene Prozesse (cmedia, clokeos-pdf,
// clokeos-model, rsvg-convert): eine kaputte Datei trifft nur sie. Fertige liegen in ~/Library/Caches/com.clokeos.previews.
#ifndef CLTHUMB_H
#define CLTHUMB_H
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define CL_THUMB_SIDE 256           // so breit oder hoch ist ein Vorschaubild höchstens

// Womit eine Datei gezeigt wird, nach der Endung. PICTURE bis AUDIO rechnet cmedia, PAGES und BUNDLE clokeos-pdf
typedef enum { CL_SHOW_NONE, CL_SHOW_PICTURE, CL_SHOW_MOVIE, CL_SHOW_AUDIO, CL_SHOW_VECTOR, CL_SHOW_PAGES, CL_SHOW_FONT, CL_SHOW_BUNDLE, CL_SHOW_MODEL } cl_show;
cl_show cl_show_kind(const char *path);

// fertig: Bildpunkte RGBA (Farben mit der Deckkraft malgenommen), dicht gepackt, free() gehört dem Empfänger; NULL: von dieser Datei
// gibt es kein Bild. Kommt aus einem Hintergrundfaden.
typedef void (*cl_thumb_done)(const char *path, int64_t mtime, uint8_t *pixels, int width, int height);
void cl_thumb_setup(cl_thumb_done done);
// Bild bestellen. Das zuletzt Bestellte kommt zuerst dran, wer noch einmal fragt, rückt vor
void cl_thumb_want(const char *path, int64_t mtime, int64_t size);

#ifdef __cplusplus
}
#endif
#endif
