// clmedia.h - ClokeOS: Filme und Musik öffnen, abspielen, Standbilder daraus. Darunter liegt FFmpeg (ffmpeg.sh), der Ton geht über den
// normalen Ausgang des Systems. Player, Vorschau und Musik benutzen dasselbe. Alles außer cl_still… darf nur ein Faden aufrufen.
#ifndef CLMEDIA_H
#define CLMEDIA_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct cl_media cl_media;
struct cl_info {
	double duration;                    // Sekunden, 0 = unbekannt
	int width, height;                  // so groß, wie das Bild gemeint ist (Seitenverhältnis der Bildpunkte eingerechnet)
	bool video, audio, cover;           // cover: ein eingebettetes Titelbild
	double fps;
	int rate, channels, track, year;
	char title[256], artist[256], album[256], container[64], vcodec[32], acodec[32];
	bool hdr;                           // PQ oder HLG; gezeigt wird es umgerechnet
	char hardware[16];                  // womit die Grafikkarte decodiert, leer = die CPU
};
struct cl_track { int id; char name[96]; bool on; };
enum { CL_AUDIO, CL_SUBTITLE };

cl_media *cl_open(const char *path, char *error, int size);     // NULL und ein Grund, wenn es keine Mediendatei ist
void cl_close(cl_media *m);
void cl_settle(double seconds);     // wartet höchstens so lange, bis geschlossene Discs ihr Laufwerk freigegeben haben
const struct cl_info *cl_info(cl_media *m);
bool cl_attach(cl_media *m, const char *subtitles);             // eine Untertiteldatei neben dem Film

void cl_play(cl_media *m);
void cl_pause(cl_media *m);
bool cl_playing(cl_media *m);
bool cl_ended(cl_media *m);
void cl_seek(cl_media *m, double seconds);
double cl_time(cl_media *m);                                    // was gerade zu hören ist
void cl_volume(cl_media *m, float volume);                      // 0 bis 1
int cl_tracks(cl_media *m, int kind, struct cl_track *out, int max);
void cl_select(cl_media *m, int kind, int id);                  // id -1: keine Untertitel
const char *cl_caption(cl_media *m);                            // der Untertitel von jetzt oder NULL; gilt bis zum nächsten Aufruf

// das Bild von jetzt, 32 Bit BGRA; true, wenn es ein neues ist. Die Bildpunkte gelten bis zum nächsten Aufruf.
void cl_size(cl_media *m, int width, int height);               // so groß wird es gezeichnet, dann muss niemand mehr skalieren
bool cl_picture(cl_media *m, const uint8_t **pixels, int *width, int *height, int *stride);
void cl_room(cl_media *m, float room);                          // so viel heller als das Weiß der Fenster wird der Bildschirm, 1 ohne HDR
bool cl_glows(cl_media *m);                                     // im Bild von jetzt steht in der Deckkraft, wie viel heller (clokecolor.h)

// ---- Discs ----
// Audio-CD, DVD, Blu-ray und HD DVD: ein Laufwerk (/dev/rdisk4), ein Abbild oder ein Ordner. cl_open merkt das selbst und kehrt gleich
// zurück; gelesen wird erst nach cl_play. Zeit und Dauer gelten für den Titel, Spuren wie bei Dateien. cl_size nennt nur den Kasten, in
// den das Bild passen soll: Seitenverhältnis und Größe können sich von einem Bild zum nächsten ändern (cl_info).
enum { CL_NO_DISC, CL_CD, CL_DVD, CL_BLURAY, CL_HDDVD };
enum { CL_UP, CL_DOWN, CL_LEFT, CL_RIGHT, CL_ENTER, CL_MENU, CL_POPUP, CL_BACK, CL_NEXT, CL_PREVIOUS, CL_RED, CL_GREEN, CL_YELLOW, CL_BLUE, CL_DIGIT };
struct cl_disc {
	int kind, title, titles, chapter, chapters, angle, angles;      // ab 1, 0 = gibt es nicht
	bool reading;                       // das Laufwerk liest noch, es gibt noch nichts zu sehen
	bool menu, still, popup, hot;       // ein Menü ist zu sehen, ein Standbild wartet, es gibt ein Menü über dem Film, die Maus ist auf einem Knopf
	char name[256], error[160];         // error: warum es nicht weitergeht; "encrypted:<Bibliothek>", wenn sie der Nutzer nachinstallieren muss
	char lacks[32];                     // was den Menüs der Disc fehlt, der Film läuft trotzdem: "java"
};
struct cl_title { int id, chapters; double duration; bool main; char name[128], artist[128]; };
bool cl_disc(cl_media *m, struct cl_disc *out);                 // false: keine Disc
void cl_key(cl_media *m, int key);                              // CL_DIGIT + 0…9 für die Zifferntasten
void cl_point(cl_media *m, double x, double y, bool click);     // die Maus, 0…1 im Bild
void cl_go(cl_media *m, int title, int chapter);                // title 0: der jetzige
void cl_angle(cl_media *m, int angle);
int cl_titles(cl_media *m, struct cl_title *out, int max);      // wird in den ersten Sekunden erst vollständig
int cl_chapters(cl_media *m, double *starts, int max);          // Anfänge im jetzigen Titel, Sekunden

// ein Standbild, höchstens max Punkte breit und hoch: Titelbild, Bild aus dem Film oder das Bild selbst. free() gibt es frei.
uint8_t *cl_still(const char *path, int max, int *width, int *height);
uint8_t *cl_still_data(const void *data, size_t size, int max, int *width, int *height);
#ifdef __cplusplus
}
#endif
#endif
