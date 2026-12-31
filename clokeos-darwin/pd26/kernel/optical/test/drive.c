// Ein optisches Laufwerk als Programm, zum Prüfen von ClokeOptical (Gegenstück: ClokeTestDrive.kext, /dev/clokedrive).
//   cc -o drive drive.c ; ./drive [steuerdatei]          Standard /tmp/drive.ctl
// Jede Zeile, die in der Steuerdatei steht, wird ausgeführt und die Datei danach gelöscht:
//   insert <abbild> [profil]   .cue: CD mit CD-Text; sonst Daten, Profil sedezimal (10 DVD, 40 Blu-ray, 50 HD DVD, 8 CD)
//   remove                     die Disc ist weg (Schublade offen)
//   button                     die Taste am Laufwerk bei gesperrter Schublade
//   spin <ms>                  so lange läuft eine eingelegte Disc an
//   bad <sektor> <anzahl>      nicht lesbare Sektoren; 0 0: wieder gut
//   slow <ms>                  jedes Lesen dauert so lange
//   plain 0|1                  1: das Laufwerk kennt GET EVENT STATUS NOTIFICATION nicht
//   say <0|1>                  Befehle mitschreiben
//   quit
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <libgen.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

struct question { uint32_t tag, length; uint8_t cdb[16], cdblen, in, pad[2]; };
struct answer { uint32_t tag, moved; uint8_t status, pad[3]; };
struct track { int number, audio, sector; uint32_t start; off_t offset; char title[64], performer[64]; };

static struct track tracks[100];
static int ntracks, image = -1, profile, is_cd, plain, say, tray, nospace;
static uint32_t blocks, badfrom, badcount;
static int slow, spin = 1500, event, attention = 0x2900;
static double ready;
static char title[64], performer[64];
static uint8_t sense[3], out[1 << 17], packs[8192];
static int npacks;

static double now(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }
static void p16(uint8_t *p, uint32_t v) { p[0] = v >> 8; p[1] = v; }
static void p24(uint8_t *p, uint32_t v) { p[0] = v >> 16; p16(p + 1, v); }
static void p32(uint8_t *p, uint32_t v) { p16(p, v >> 16); p16(p + 2, v); }
static uint32_t g16(const uint8_t *p) { return p[0] << 8 | p[1]; }
static uint32_t g32(const uint8_t *p) { return g16(p) << 16 | g16(p + 2); }
static void msf(uint8_t *p, uint32_t lba) { lba += 150; p[0] = lba / 4500; p[1] = lba / 75 % 60; p[2] = lba % 75; }

static void quoted(const char *line, char *to, size_t size) {
    const char *a = strchr(line, '"'), *b = a ? strchr(a + 1, '"') : NULL;
    if (b) snprintf(to, size, "%.*s", (int)(b - a - 1), a + 1);
}

// CD-Text: die Titel (80) und Namen (81) aller Stücke hintereinander in Häppchen zu zwölf Zeichen
static void text(int kind, int which) {
    char all[8192];
    int n = 0, starts[101], count = 0;
    for (int t = 0; t <= ntracks; t++) {
        const char *s = !t ? (which ? performer : title) : which ? tracks[t - 1].performer : tracks[t - 1].title;
        starts[count++] = n;
        // auf der Disc steht Latin-1
        for (; *s; s++) if ((*s & 0xc0) == 0xc0) { all[n++] = *s << 6 | (s[1] & 0x3f); s++; } else all[n++] = *s;
        all[n++] = 0;
    }
    for (int at = 0, seq = npacks; at < n; at += 12, seq++) {
        uint8_t *p = packs + 18 * npacks++;
        int t = count - 1;
        while (t && starts[t] > at) t--;
        memset(p, 0, 18);
        p[0] = kind;
        p[1] = t;
        p[2] = seq;
        p[3] = at - starts[t] > 15 ? 15 : at - starts[t];
        memcpy(p + 4, all + at, n - at < 12 ? n - at : 12);
        uint16_t crc = 0;
        for (int i = 0; i < 16; i++) {
            crc ^= p[i] << 8;
            for (int b = 0; b < 8; b++) crc = crc & 0x8000 ? crc << 1 ^ 0x1021 : crc << 1;
        }
        p16(p + 16, crc ^ 0xffff);
    }
}

static int insert(const char *path, int as) {
    struct stat st;
    char line[1024], bin[1024] = "";
    if (image >= 0) close(image);
    image = -1;
    ntracks = npacks = is_cd = 0;
    title[0] = performer[0] = 0;
    size_t n = strlen(path);
    if (n > 4 && !strcasecmp(path + n - 4, ".cue")) {
        FILE *f = fopen(path, "r");
        if (!f) return -1;
        while (fgets(line, sizeof line, f)) {
            char *w = line, name[512];
            int a, b, c;
            while (isspace(*w)) w++;
            struct track *t = ntracks ? tracks + ntracks - 1 : NULL;
            if (!strncmp(w, "FILE", 4)) {
                char folder[1024];
                quoted(w, name, sizeof name);
                snprintf(folder, sizeof folder, "%s", path);
                snprintf(bin, sizeof bin, "%s/%s", dirname(folder), name);
            } else if (!strncmp(w, "TRACK", 5)) {
                t = tracks + ntracks++;
                memset(t, 0, sizeof *t);
                t->number = atoi(w + 5);
                t->audio = strstr(w, "AUDIO") != NULL;
                t->sector = strstr(w, "2048") ? 2048 : 2352;
            } else if (!strncmp(w, "TITLE", 5)) quoted(w, t ? t->title : title, 64);
            else if (!strncmp(w, "PERFORMER", 9)) quoted(w, t ? t->performer : performer, 64);
            else if (t && sscanf(w, "INDEX 01 %d:%d:%d", &a, &b, &c) == 3) {
                t->start = (a * 60 + b) * 75 + c;
                t->offset = (off_t)t->start * t->sector;
            }
        }
        fclose(f);
        image = open(bin, O_RDONLY);
        if (image < 0 || fstat(image, &st)) return -1;
        blocks = st.st_size / 2352;
        is_cd = 1;
        profile = 8;
        text(0x80, 0);
        text(0x81, 1);
    } else {
        image = open(path, O_RDONLY);
        if (image < 0 || fstat(image, &st)) return -1;
        blocks = st.st_size / 2048;
        profile = as ? as : 0x10;
        is_cd = profile < 0x10;
        ntracks = 1;
        memset(tracks, 0, sizeof *tracks);
        tracks[0].number = 1;
        tracks[0].sector = 2048;
    }
    tray = 0;
    event = 2;
    attention = 0x2800;
    ready = now() + spin / 1000.;
    printf("eingelegt: %s, Profil %x, %u Sektoren, %d Stück(e)\n", path, profile, blocks, ntracks);
    return 0;
}

static void take_out(void) {
    if (image >= 0) close(image);
    image = -1;
    tray = 1;
    event = 3;
    printf("Disc ist draußen\n");
}

static int no(int key, int code, int detail) { sense[0] = key; sense[1] = code; sense[2] = detail; return -1; }

static int medium(void) {
    if (attention) { int a = attention; attention = 0; return no(6, a >> 8, a & 255); }
    if (image < 0) return no(2, 0x3a, tray ? 2 : 1);
    if (now() < ready) return no(2, 4, 1);
    return 0;
}

static int descriptor(uint8_t *d, int control, int point, uint32_t lba, int raw) {
    memset(d, 0, 11);
    d[0] = 1;
    d[1] = 0x10 | control;
    d[3] = point;
    if (raw >= 0) d[8] = raw;
    else msf(d + 8, lba);
    return 11;
}

static int toc(const uint8_t *c) {
    int format = c[2] & 15, use = c[1] & 2, n = 4, first = c[6];
    if (!format) format = c[9] >> 6;
    if (!is_cd && format > 1) return no(5, 0x24, 0);
    memset(out, 0, 4096);
    out[2] = out[3] = 1;
    if (format == 0) {
        out[3] = ntracks;
        for (int t = 0; t <= ntracks; t++) {
            int number = t < ntracks ? tracks[t].number : 0xaa;
            if (number < first) continue;
            uint32_t lba = t < ntracks ? tracks[t].start : blocks;
            out[n + 1] = 0x10 | (tracks[t < ntracks ? t : ntracks - 1].audio ? 0 : 4);
            out[n + 2] = number;
            if (use) msf(out + n + 5, lba);
            else p32(out + n + 4, lba);
            n += 8;
        }
    } else if (format == 1) {
        out[n + 1] = 0x10 | (tracks[0].audio ? 0 : 4);
        out[n + 2] = 1;
        n += 8;
    } else if (format == 2) {
        int control = tracks[0].audio ? 0 : 4;
        n += descriptor(out + n, control, 0xa0, 0, 1);
        n += descriptor(out + n, control, 0xa1, 0, ntracks);
        n += descriptor(out + n, control, 0xa2, blocks, -1);
        for (int t = 0; t < ntracks; t++) n += descriptor(out + n, tracks[t].audio ? 0 : 4, tracks[t].number, tracks[t].start, -1);
    } else if (format == 5 && npacks) {
        memcpy(out + 4, packs, npacks * 18);
        out[2] = out[3] = 0;
        n = 4 + npacks * 18;
    } else return no(5, 0x24, 0);
    p16(out, n - 2);
    return n;
}

static int hurt(uint32_t lba, uint32_t n) {
    if (slow) usleep(slow * 1000);
    if (badcount && lba < badfrom + badcount && lba + n > badfrom) { usleep(300000); return no(3, 0x11, 5); }
    return lba >= blocks || n > blocks - lba ? no(5, 0x21, 0) : 0;
}

// READ CD: Nutzdaten, für Audio der ganze Sektor
static int read_cd(const uint8_t *c) {
    uint32_t lba = g32(c + 2), n = c[6] << 16 | g16(c + 7);
    int kind = c[1] >> 2 & 7, size = 0;
    if (!is_cd) return no(5, 0x64, 0);
    if (hurt(lba, n)) return -1;
    struct track *t = tracks + ntracks - 1;
    while (t > tracks && t->start > lba) t--;
    if ((kind == 1) != t->audio && kind) return no(5, 0x64, 0);
    if (c[9] & 0x10) size = t->audio ? 2352 : 2048;
    if (t->audio && !(c[9] & 0x10)) return no(5, 0x24, 0);
    int more = (c[9] >> 1 & 3 ? 294 : 0) + ((c[10] & 7) == 1 ? 96 : (c[10] & 7) == 2 ? 16 : 0);
    if (n * (size + more) > sizeof out) return no(5, 0x24, 0);
    for (uint32_t i = 0; i < n; i++) {
        memset(out + i * (size + more), 0, size + more);
        if (pread(image, out + i * (size + more), size, (off_t)(lba + i) * t->sector + (t->sector == 2352 && !t->audio ? 16 : 0)) != size)
            return no(3, 0x11, 0);
    }
    return n * (size + more);
}

static int structure(const uint8_t *c) {
    memset(out, 0, 4100);
    int bd = c[1] & 15;
    if (is_cd || bd != (profile >= 0x40 && profile < 0x50)) return no(5, 0x30, 2);
    if (c[7] == 0 && !bd) {
        p16(out, 2050);
        out[4] = 0x01;
        out[5] = 0x02;
        out[6] = 0x01;
        p24(out + 9, 0x30000);
        p24(out + 13, 0x30000 + blocks - 1);
        return 2052;
    }
    if (c[7] == 0) { p16(out, 4098); memcpy(out + 4, "DI\1", 3); memcpy(out + 12, "BDO", 3); return 4100; }
    if (c[7] == 1 && !bd) { p16(out, 6); return 8; }          // ohne Kopierschutz, überall abspielbar
    return no(5, 0x24, 0);
}

// Antwortlänge, oder -1 mit dem Grund in sense
static int carry_out(const struct question *q, const uint8_t *in) {
    const uint8_t *c = q->cdb;
    int n;
    memset(out, 0, 64);
    switch (c[0]) {
    case 0x03: n = 18; out[0] = 0x70; out[2] = sense[0]; out[7] = 10; out[12] = sense[1]; out[13] = sense[2]; memset(sense, 0, 3); return n;
    case 0x12:
        out[0] = 5; out[1] = 0x80; out[2] = 5; out[3] = 2; out[4] = 31;
        memcpy(out + 8, "CLOKE   TEST DRIVE      1.0 ", 28);
        return 36;
    case 0x46: {
        static const int all[] = { 0x40, 0x41, 0x43, 0x50, 0x10, 0x11, 0x1b, 0x08, 0x09, 0x0a };
        int count = sizeof all / sizeof *all;
        if (attention) return medium();
        p16(out + 6, image >= 0 && now() >= ready ? profile : 0);
        out[10] = 3;
        out[11] = count * 4;
        for (int i = 0; i < count; i++) { p16(out + 12 + 4 * i, all[i]); out[14 + 4 * i] = all[i] == profile; }
        n = 12 + 4 * count;
        p32(out, n - 4);
        return n;
    }
    case 0x4a:
        if (plain) return no(5, 0x20, 0);
        p16(out, 6); out[2] = 4; out[3] = 0x10; out[4] = event; out[5] = tray | (image >= 0) << 1;
        event = 0;
        return 8;
    case 0x1b:
        if ((c[4] & 3) == 2) take_out();
        else if ((c[4] & 3) == 3) tray = 0;
        return 0;
    case 0x1e: return 0;
    case 0x5a:
        p16(out, 6 + 22); out[8] = 0x2a; out[9] = 20; p16(out + 8 + 8, 8467); p16(out + 8 + 14, 8467);
        return 30;
    case 0xa4:
        if ((c[10] & 0x3f) == 8) { p16(out, 6); out[4] = 0x25; out[5] = 0xfd; out[6] = 1; return 8; }
        return no(5, 0x6f, 1);
    }
    if (medium()) return -1;
    switch (c[0]) {
    case 0x00: return 0;
    case 0x25: p32(out, blocks - 1); p32(out + 4, 2048); return 8;
    case 0x28: {
        uint32_t lba = g32(c + 2), k = g16(c + 7);
        if (tracks[0].audio) return no(5, 0x64, 0);
        if (k * 2048 > sizeof out) return no(5, 0x24, 0);
        if (hurt(lba, k)) return -1;
        return pread(image, out, k * 2048, (off_t)lba * 2048) == k * 2048 ? (int)k * 2048 : no(3, 0x11, 0);
    }
    case 0x43: return toc(c);
    case 0x51: memset(out, 0, 34); p16(out, 32); out[2] = 0x0e; out[3] = 1; out[4] = 1; out[5] = 1; out[6] = ntracks; return 34;
    case 0x52: memset(out, 0, 36); p16(out, 34); out[2] = 1; out[3] = 1; p32(out + 24, blocks); return 36;
    case 0x42:
        memset(out, 0, 24); p16(out + 2, 20); out[4] = c[3];
        if (c[3] == 2) { out[8] = 0x80; memcpy(out + 9, "4006381333931", 13); return 24; }
        if (c[3] == 3 && c[6] && c[6] <= ntracks) { out[8] = 0x80; snprintf((char *)out + 9, 13, "DECLK26%05d", c[6]); return 24; }
        return no(5, 0x24, 0);
    case 0xad: return structure(c);
    case 0xbb: printf("Geschwindigkeit %u KB/s\n", g16(c + 2)); return 0;
    case 0xbe: return read_cd(c);
    }
    return no(5, 0x20, 0);
}

static int control(const char *path) {
    char line[1200], a[1024], b[1024], word[32];
    int going = 1;
    FILE *f = fopen(path, "r");
    if (!f) return 1;
    unlink(path);
    while (fgets(line, sizeof line, f)) {
        a[0] = b[0] = word[0] = 0;
        // Namen mit Leerzeichen in Anführungszeichen
        char *q = strchr(line, '"');
        if (q) { sscanf(line, "%31s", word); quoted(line, a, sizeof a); q = strchr(q + 1, '"'); if (q) sscanf(q + 1, "%1023s", b); }
        else sscanf(line, "%31s %1023s %1023s", word, a, b);
        if (!strcmp(word, "insert")) { if (insert(a, (int)strtol(b, NULL, 16))) printf("geht nicht: %s\n", a); }
        else if (!strcmp(word, "remove")) take_out();
        else if (!strcmp(word, "button")) event = 1;
        else if (!strcmp(word, "spin")) spin = atoi(a);
        else if (!strcmp(word, "bad")) { badfrom = atoi(a); badcount = atoi(b); }
        else if (!strcmp(word, "slow")) slow = atoi(a);
        else if (!strcmp(word, "plain")) plain = atoi(a);
        else if (!strcmp(word, "say")) say = atoi(a);
        else if (!strcmp(word, "quit")) going = 0;
        else if (word[0]) printf("unbekannt: %s", line);
    }
    fclose(f);
    fflush(stdout);
    return going;
}

int main(int argc, char **argv) {
    static uint8_t in[1 << 18], reply[(1 << 17) + 64];
    const char *ctl = argc > 1 ? argv[1] : "/tmp/drive.ctl";
    int fd = open("/dev/clokedrive", O_RDWR);
    if (fd < 0) { perror("/dev/clokedrive"); return 1; }
    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("Laufwerk angeschlossen\n");
    while (control(ctl)) {
        struct question q;
        struct answer a = { 0 };
        ssize_t n = read(fd, in, sizeof in);
        if (n < (ssize_t)sizeof q) { if (n < 0 && errno == EINTR) continue; perror("read"); break; }
        memcpy(&q, in, sizeof q);
        int r = carry_out(&q, in + sizeof q);
        if (say) printf("%02x %02x %08x %02x%02x%02x%02x -> %d%s", q.cdb[0], q.cdb[1], g32(q.cdb + 2), q.cdb[6], q.cdb[7], q.cdb[8], q.cdb[9], r, r < 0 ? "" : "\n");
        if (say && r < 0) printf(" (%x/%02x/%02x)\n", sense[0], sense[1], sense[2]);
        a.tag = q.tag;
        a.status = r < 0 ? 2 : 0;
        a.moved = r < 0 ? 0 : (uint32_t)r < q.length ? (uint32_t)r : q.length;
        if (!q.in && r >= 0) a.moved = q.length;
        memcpy(reply, &a, sizeof a);
        if (q.in) memcpy(reply + sizeof a, out, a.moved);
        if (write(fd, reply, sizeof a + (q.in ? a.moved : 0)) < 0) perror("write");
    }
    printf("Laufwerk abgezogen\n");
    return 0;
}
