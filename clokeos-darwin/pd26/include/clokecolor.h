// clokecolor.h: Farbe je Bildschirm
//
// Der Compositor schickt jedes fertige Bild durch eine letzte Farbstufe: eine Matrix im linearen Licht (Grundfarben und Weißpunkt
// des Bildschirms) und je Kanal eine Kurve (Tonwerte). Gemessen wird sie vom Kalibrierungsprogramm (pd26/Calibration), aufgehoben
// vom Compositor je Bildschirm unter /var/db/clokeos-color; sie gilt damit auch vor der Anmeldung. Ansprechen kann ihn, wer
// angemeldet ist, und root:
//
//   int s = ClokeColorOpen();
//   struct cloke_color_screen bild;
//   ClokeColorAsk(s, CLOKE_COLOR_GET, 0, NULL, &bild);
//   ClokeColorAsk(s, CLOKE_COLOR_TRY, 0, &neu, &bild);    // gilt, bis die Verbindung endet
//   ClokeColorAsk(s, CLOKE_COLOR_KEEP, 0, &neu, &bild);   // wird aufgehoben, eine leere Farbe (version 0) löscht
//   close(s);
//
// HDR-Filme: Ein Programm sagt dem Compositor, in welchem Rechteck seines Fensters einer läuft (ClokeColorGlow). Dort steht in der
// Deckkraft keine Deckkraft, sondern, was der Punkt ist: 255 ein gewöhnlicher in sRGB; 254 bis 1 einer in P3 mit Gamma 2,2, der 0 bis
// log2(room) Blenden heller leuchtet, als er gezeichnet ist. room kommt als Antwort: die Spitze des Bildschirms geteilt durch das Weiß
// der Fenster, 1 ohne HDR. Das Rechteck gilt ab dem nächsten Bild des Fensters und nur, solange die Verbindung steht.
#ifndef CLOKECOLOR_H
#define CLOKECOLOR_H

#include <errno.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#define CLOKE_COLOR_SOCKET "/var/run/clokeos-color"
#define CLOKE_COLOR_MAGIC  0x31434c43u
#define CLOKE_COLOR_VERSION 1

enum { CLOKE_COLOR_STAGE = 1, CLOKE_COLOR_HDR = 2 };                                // cloke_color.flags
enum { CLOKE_COLOR_GET, CLOKE_COLOR_TRY, CLOKE_COLOR_KEEP, CLOKE_COLOR_GLOW };
enum { CLOKE_CAN_STAGE = 1, CLOKE_CAN_HDR = 2, CLOKE_HDR_NOW = 4 };                 // cloke_color_screen.able

struct cloke_color {
    uint32_t version;           // CLOKE_COLOR_VERSION, 0 = keine
    uint32_t flags;             // CLOKE_COLOR_STAGE: Matrix und Kurven gelten, CLOKE_COLOR_HDR: Ausgabe als HDR10
    float matrix[9];            // zeilenweise: lineares sRGB → lineares Licht der drei Grundfarben des Bildschirms, 1 = volle Stärke
    uint16_t curve[3][256];     // je Kanal: gewünschtes Licht, als i/255 hoch 2,2 → Wert für den Bildschirm, 65535 = voll
    float white;                // HDR: so hell ist das Weiß der Fenster, cd/m²
    float peak, frame, black;   // cd/m²: hellste kleine Stelle, ganzes Bild in Weiß, dunkelste Stelle; 0 = unbekannt
    float spare[4];
    char note[128];             // für das Programm: wann und wie gemessen
};

struct cloke_glow {
    int32_t x, y, width, height;            // im Fenster, von oben links; ohne Breite: kein Film mehr
    int32_t window_width, window_height;    // daran und am Titel erkennt der Compositor das Fenster
    char title[128];
};

struct cloke_color_ask {
    uint32_t magic, what;
    int32_t display;
    uint32_t spare;
    union {
        struct cloke_color color;           // TRY, KEEP
        struct cloke_glow glow;             // GLOW
    };
};

struct cloke_color_screen {
    uint32_t magic;
    int32_t result;             // 0 gut, sonst errno
    int32_t display, count;
    uint32_t able;
    int32_t x, y, width, height;
    char key[64];               // daran erkennt der Compositor den Bildschirm wieder
    uint32_t edid_length;       // 0: der Treiber gibt keine Bildschirmdaten weiter
    uint8_t edid[512];
    struct cloke_color kept;    // das Aufgehobene, auf GLOW das, was gerade gilt
};

static inline int ClokeColorOpen(void)
{
    struct sockaddr_un a = { .sun_family = AF_UNIX };
    struct timeval t = { 3, 0 };
    int s = socket(AF_UNIX, SOCK_STREAM, 0), one = 1;

    if (s < 0)
        return -1;
    strlcpy(a.sun_path, CLOKE_COLOR_SOCKET, sizeof(a.sun_path));
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof(t));
    if (connect(s, (struct sockaddr *)&a, sizeof(a)) != 0) {
        close(s);
        return -1;
    }
    return s;
}

static inline bool ClokeColorMove(int s, void *data, size_t size, bool out)
{
    for (size_t done = 0; done < size;) {
        ssize_t n = out ? write(s, (char *)data + done, size - done) : read(s, (char *)data + done, size - done);

        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return false;
        done += (size_t)n;
    }
    return true;
}

static inline bool ClokeColorAsk(int s, int what, int display, const struct cloke_color *color, struct cloke_color_screen *screen)
{
    struct cloke_color_ask ask;

    memset(&ask, 0, sizeof(ask));
    ask.magic = CLOKE_COLOR_MAGIC;
    ask.what = (uint32_t)what;
    ask.display = display;
    if (color)
        ask.color = *color;
    if (s < 0 || !ClokeColorMove(s, &ask, sizeof(ask), true) || !ClokeColorMove(s, screen, sizeof(*screen), false))
        return false;
    screen->key[sizeof(screen->key) - 1] = 0;
    screen->kept.note[sizeof(screen->kept.note) - 1] = 0;
    return screen->magic == CLOKE_COLOR_MAGIC && screen->result == 0 && screen->edid_length <= sizeof(screen->edid);
}

// so hell ist in HDR das Weiß der Fenster, und so viel heller wird der Bildschirm
static inline float ClokeColorWhite(const struct cloke_color *c)
{
    return c->white >= 40 && c->white <= 1000 ? c->white : 203;
}

static inline float ClokeColorRoom(const struct cloke_color *c)
{
    float room = (c->peak >= 100 && c->peak <= 10000 ? c->peak : 800) / ClokeColorWhite(c);

    return room < 1.1f ? 1 : room > 32 ? 32 : room;
}

// was der Bildschirm in seinen Daten über HDR sagt (CTA-861.3), in cd/m²; 0: nicht angegeben, false: er versteht kein HDR10
static inline bool ClokeColorHDR(const uint8_t *edid, size_t length, float *peak, float *frame, float *black)
{
    *peak = *frame = *black = 0;
    for (size_t at = 128; at + 128 <= length; at += 128) {
        const uint8_t *b = edid + at;

        for (int i = 4; b[0] == 2 && i < b[2] && i < 127; i += 1 + (b[i] & 31)) {
            int n = b[i] & 31;

            if (b[i] >> 5 != 7 || n < 3 || i + n > 126 || b[i + 1] != 6)
                continue;
            if (!(b[i + 2] & 4))
                return false;
            if (n >= 4 && b[i + 4])
                *peak = 50 * exp2f(b[i + 4] / 32.f);
            if (n >= 5 && b[i + 5])
                *frame = 50 * exp2f(b[i + 5] / 32.f);
            if (n >= 6 && b[i + 6])
                *black = *peak * (b[i + 6] / 255.f) * (b[i + 6] / 255.f) / 100;
            return true;
        }
    }
    return false;
}

// *s ist zu Beginn -1 und bleibt für die nächste Frage offen. 0: das Fenster ist dem Compositor noch nicht bekannt, sonst room
static inline float ClokeColorGlow(int *s, const struct cloke_glow *glow)
{
    struct cloke_color_ask ask;
    struct cloke_color_screen screen;

    if (*s < 0 && (*s = ClokeColorOpen()) < 0)
        return 1;
    memset(&ask, 0, sizeof(ask));
    ask.magic = CLOKE_COLOR_MAGIC;
    ask.what = CLOKE_COLOR_GLOW;
    ask.glow = *glow;
    if (!ClokeColorMove(*s, &ask, sizeof(ask), true) || !ClokeColorMove(*s, &screen, sizeof(screen), false) || screen.magic != CLOKE_COLOR_MAGIC) {
        close(*s);
        *s = -1;
        return 1;
    }
    return screen.result == ENOENT ? 0 : screen.result == 0 && (screen.able & CLOKE_HDR_NOW) ? ClokeColorRoom(&screen.kept) : 1;
}

#endif
