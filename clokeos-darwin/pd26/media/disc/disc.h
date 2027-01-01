// disc.h - ClokeOS: eine Disc als Quelle für clmedia: Audio-CD, DVD, Blu-ray (auch 4K) und HD DVD
//
// Eine Disc ist kein Film, sondern ein Programm: Sie entscheidet selbst, was als Nächstes läuft, wartet auf Tasten und springt zurück ins
// Menü. Je Art gibt es einen Navigator (disc_class). Alles, was ihn betrifft - lesen, Tasten, Sprünge, Spurwahl -, ruft clmedia
// nacheinander aus seinem einen Lesefaden auf, er braucht dafür keine Sperre. Nur overlay() kommt aus einem anderen Faden; wer dafür
// etwas sperrt, darf dabei keine Funktion von disc_host aufrufen.
//
// Zeitachse: Die Zeitstempel auf einer Disc beginnen bei jedem Clip und jeder Menüschleife von vorn. Der Navigator rechnet sie auf eine
// Achse um, die immer weiterläuft (Mikrosekunden seit dem Einlegen). Bild, Ton, Untertitel und Knöpfe liegen alle auf ihr, und weil er
// dem Bildschirm etwas voraus ist, sagt er mit place(), was ab wann gilt. So passt die Anzeige immer zu dem, was gerade zu sehen ist.
#ifndef CLOKE_DISC_H
#define CLOKE_DISC_H
#include <libavcodec/avcodec.h>
#include <stdbool.h>
#include <stdint.h>

enum { DISC_NONE, DISC_CD, DISC_DVD, DISC_BLURAY, DISC_HDDVD };
enum { DISC_VIDEO, DISC_AUDIO, DISC_TEXT, DISC_FLOWS };
enum { DISC_UP, DISC_DOWN, DISC_LEFT, DISC_RIGHT, DISC_ENTER, DISC_MENU, DISC_POPUP, DISC_BACK, DISC_NEXT, DISC_PREVIOUS,
       DISC_RED, DISC_GREEN, DISC_YELLOW, DISC_BLUE, DISC_DIGIT };     // DISC_DIGIT + 0…9

struct disc_place {             // was ab "at" gilt
	double at;              // Sekunden auf der Zeitachse
	int title, titles, chapter, chapters, angle, angles;    // ab 1, 0 = gibt es nicht
	double time, duration;  // im Titel
	bool menu, still;       // ein Menü ist zu sehen; ein Standbild wartet
	bool popup;             // die Disc bietet ein Menü über dem laufenden Film an
	void *own;              // gehört dem Navigator
};

struct disc_track { int id; char lang[4], name[92]; bool on; };
struct disc_title { int id, chapters; double duration; bool main; char name[128], artist[128]; };

struct disc_sheet {             // was über dem Bild liegt: BGRA mit eingerechneter Deckkraft
	int pw, ph;             // Fläche, auf die sich x, y, w, h beziehen; sie liegt genau über dem Bild
	int x, y, w, h, stride;
	const uint8_t *data;    // gilt bis zum nächsten Aufruf
	uint64_t id;            // ändert sich mit dem Inhalt, 0 = nichts zu sehen
};

struct disc_host {              // was clmedia dem Navigator bietet, nur aus dem Lesefaden aufrufen
	void *m;
	void (*stream)(void *m, int flow, const AVCodecParameters *par, double fps);   // ab dem nächsten Paket ein anderes Format
	void (*packet)(void *m, int flow, AVPacket *p);         // pts, dts in Mikrosekunden der Zeitachse; p gehört danach clmedia
	void (*place)(void *m, struct disc_place p);
	double (*now)(void *m);         // was gerade zu sehen ist
	double (*jump)(void *m);        // alles Vorausgelesene verwerfen; ab dieser Zeit geht es weiter
	struct disc_place (*shown)(void *m);                    // der Ort zu now(), time ist bis dahin weitergezählt
	void (*log)(void *m, const char *fmt, ...);
	void (*state)(void *m, double at, bool menu, bool popup);       // ab dann ein Menü oder keins, sonst bleibt der Ort, wie er ist
	void (*sound)(void *m, const int16_t *samples, int frames, int channels);       // ein Knopfton, sofort: 48 kHz, höchstens zwei Kanäle
};

enum { DISC_MORE, DISC_DRAIN, DISC_WAIT, DISC_END, DISC_FAIL };       // read(): weiter; erst alles zeigen; dann hold Sekunden warten

struct disc_class {
	int kind;
	void *(*open)(const char *path, const struct disc_host *h, char *error, int size);
	void (*close)(void *d);
	// DISC_WAIT: hold < 0 heißt, bis eine Taste kommt. Beim Aufruf steht in hold 1, wenn das letzte Warten zu Ende ging, sonst 0
	int (*read)(void *d, double *hold);
	double (*idle)(void *d);                // genug vorausgelesen: etwas im Hintergrund erledigen; in so vielen Sekunden wieder, < 0: nichts mehr
	bool (*key)(void *d, int key);
	bool (*point)(void *d, double x, double y, bool click);  // 0…1 im Bild; true, wenn dort ein Knopf ist
	bool (*seek)(void *d, double time);     // im Titel; false: geht hier nicht
	void (*play)(void *d, int title, int chapter);          // 0 = der jetzige Titel, -1 = die Disc von vorn
	void (*select)(void *d, int flow, int id);
	void (*angle)(void *d, int angle);
	int (*tracks)(void *d, int flow, struct disc_track *out, int max);
	int (*titles)(void *d, struct disc_title *out, int max);
	int (*chapters)(void *d, int title, double *starts, int max);
	bool (*overlay)(void *d, double at, struct disc_sheet *out);     // jeder Faden
	const char *(*name)(void *d);
};

// welche Art Disc es ist: ein Laufwerk (/dev/rdisk4), ein Abbild (iso, cue) oder ein Ordner. path hat PATH_MAX Platz und zeigt danach auf
// die Wurzel, auch wenn eine Datei darin genannt war; name: wie sie heißt
int disc_kind(char *path, char *name, int size);
const struct disc_class *disc_class(int kind);
extern const struct disc_class disc_cd, disc_dvd, disc_bluray;
int disc_cd_has(const char *path, char *name, int size);                       // Tontitel auf der Disc im Laufwerk

// aus "THE_BIG_FILM_D1" wird "The Big Film D1"
void disc_pretty(const char *volume, char *out, int size);
// aus "de", "deu" oder "ger" wird "de" und "deu"; unbekannte bleiben, wie sie sind
const char *disc_lang2(const char *lang);
const char *disc_lang3(const char *lang);
void disc_user_lang(char lang2[3], char country[3]);

// ---- ganze Bilder und Tonblöcke aus dem Datenstrom (flow.c) ----

typedef struct disc_flow {
	enum AVCodecID codec;
	AVCodecParserContext *parser;
	AVCodecContext *hull;           // nur für den Parser
	AVCodecParameters *par;         // so wurde es clmedia gesagt, NULL = noch nicht
	int64_t pts, dts;               // des Stücks, das gerade hineinläuft
	uint8_t *whole;                 // PES, die über mehrere Pakete gehen
	int size, room;
	double fps;                     // wenn es die Disc besser weiß als der Datenstrom, ebenso sar
	bool open;
	int rate, channels;
	AVRational sar;                 // Seitenverhältnis der Bildpunkte
} disc_flow;

typedef struct {
	const struct disc_host *h;
	disc_flow flow[DISC_FLOWS];
	double offset;                  // Zeitachse minus Zeitstempel, Sekunden
	double skip, until;             // Zeitstempel davor und danach gehören nicht zum Clip (Sekunden, bei until 0 = egal)
	int64_t last;                   // letzter Zeitstempel, für den Überlauf nach 26 Stunden
} disc_feed;

void feed_init(disc_feed *f, const struct disc_host *h);
void feed_free(disc_feed *f);
void feed_reset(disc_feed *f, int flow);                                // flow < 0: alle; angefangene Bilder verwerfen
void feed_codec(disc_feed *f, int flow, enum AVCodecID codec);          // was in den nächsten Stücken steckt
// ein Stück Datenstrom; pts und dts in 1/90000 Sekunde oder AV_NOPTS_VALUE. Ganze Bilder gehen von hier an clmedia
void feed_data(disc_feed *f, int flow, const uint8_t *data, int size, int64_t pts, int64_t dts);
void feed_flush(disc_feed *f);                                          // das letzte Bild ist fertig, auch wenn nichts mehr kommt

// Programmstrom (DVD, HD DVD): 2048 Bytes; ruft pes() für jedes Stück auf. id: Strom, bei 0xbd mit Unterstrom << 8, bei 0xfd ebenso
void ps_block(const uint8_t *b, int size, void (*pes)(void *arg, int id, const uint8_t *data, int size, int64_t pts, int64_t dts), void *arg);
#endif
