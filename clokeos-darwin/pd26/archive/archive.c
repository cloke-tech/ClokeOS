/*
 * clokeos-archive: packt Archive aus und legt sie an, für open (../macsys/open.m) und Fundus ("Komprimieren").
 *
 *   clokeos-archive expand <datei> [ordner]          auspacken, Standard: neben die Datei
 *   clokeos-archive compress <name> <datei>...       <name>.zip neben die erste Datei legen
 *   clokeos-archive list <datei>                     Namen im Archiv
 *   mit -p vor dem Befehl kommt ein Kennwort als erste Zeile der Standardeingabe
 *
 * Ausgabe zeilenweise: PROGRESS <0-1000> | DONE <pfad> | PASSWORD needed | PASSWORD wrong | ERROR <grund> <einzelheit>
 * Gründe: unsupported (kein Archiv oder unbekannte Art), damaged, encrypted (Verschlüsselung, die hier nicht geht), space,
 *         write, read, stopped
 *
 * Formate liefert libarchive (libs.sh): zip, 7z, rar, tar und cpio (auch gz, bz2, xz, lzma, zst, lz, Z), iso, cab, lha, ar/deb,
 * rpm und einzelne gepackte Dateien (foto.jpg.gz). Geteilte Archive (.7z.001, .part1.rar) werden zusammen gelesen.
 *
 * Wie beim Archivierungsprogramm des Mac: ein einzelner Eintrag liegt danach selbst neben dem Archiv, mehrere in einem Ordner mit
 * dessen Namen; nichts wird überschrieben ("Foto 2"). Entpackt wird in einen versteckten Ordner daneben, der erst am Ende seinen
 * Namen bekommt: Abbruch und Fehler hinterlassen nichts. Pfade nach draußen (/etc/…, ../…, über Links) haben keine Wirkung, Geräte
 * und setuid-Bits kommen nicht mit, ebenso Apples Beiwerk (__MACOSX, ._name). SIGTERM bricht ab.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <archive.h>
#include <archive_entry.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <langinfo.h>
#include <limits.h>
#include <locale.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

static volatile sig_atomic_t stopped;
static char *work;                      // was bei einem Fehler wieder weg muss: Ordner oder halbe Datei
static char password[1024];

// libarchive fragt hiermit nach dem Zeichensatz für Namen. Der ist auf ClokeOS immer UTF-8, gleich welche Sprache gilt
char *nl_langinfo(nl_item item)
{
    return (char *)(item == CODESET ? "UTF-8" : "");
}

static void say(const char *fmt, ...)
{
    va_list ap;

    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    putchar('\n');
    fflush(stdout);
}

static void removeTree(const char *path)
{
    char *paths[] = { (char *)path, NULL };
    FTS *fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    FTSENT *e;

    while (fts != NULL && (e = fts_read(fts)) != NULL) {
        if (e->fts_info == FTS_D)
            chmod(e->fts_accpath, 0700);
        else if (e->fts_info == FTS_DP)
            rmdir(e->fts_accpath);
        else
            unlink(e->fts_accpath);
    }
    if (fts != NULL)
        fts_close(fts);
}

static _Noreturn void quit(int code)
{
    if (work != NULL) {
        chdir("/");
        removeTree(work);
    }
    exit(code);
}

static _Noreturn void fail(const char *reason, const char *detail)
{
    if (errno == ENOSPC || errno == EDQUOT)
        reason = "space";
    say("ERROR %s %s", stopped ? "stopped" : reason, detail != NULL ? detail : "");
    quit(1);
}

// libarchives Meldung in einen unserer Gründe übersetzen
static _Noreturn void failReading(struct archive *a)
{
    const char *text = archive_error_string(a);

    if (text == NULL)
        text = "";
    if (stopped)
        fail("stopped", NULL);
    if (strcasestr(text, "passphrase") != NULL && strcasestr(text, "incorrect") == NULL && password[0] == 0) {
        say("PASSWORD needed");
        quit(3);
    }
    if (strcasestr(text, "passphrase") != NULL || (password[0] != 0 && strcasestr(text, "crc") != NULL)) {
        say("PASSWORD wrong");
        quit(3);
    }
    errno = 0;
    if (strcasestr(text, "crypt") != NULL)
        fail("encrypted", text);
    fail(strcasestr(text, "unrecognized") != NULL || strcasestr(text, "unsupported") != NULL ? "unsupported" : "damaged", text);
}

static void onStop(int sig)
{
    (void)sig;
    stopped = 1;
}

static void progress(double part)
{
    static int last = -1;
    static struct timeval when;
    struct timeval now;
    int value = part < 0 ? 0 : part > 1 ? 1000 : (int)(part * 1000);

    gettimeofday(&now, NULL);
    if (value == last || (now.tv_sec - when.tv_sec) * 1000 + (now.tv_usec - when.tv_usec) / 1000 < 100)
        return;
    last = value;
    when = now;
    say("PROGRESS %d", value);
}

// ---- Namen

static bool isUTF8(const char *s)
{
    for (const uint8_t *p = (const uint8_t *)s; *p != 0; p++) {
        int more = *p < 0x80 ? 0 : *p >= 0xc2 && *p < 0xe0 ? 1 : *p >= 0xe0 && *p < 0xf0 ? 2 : *p >= 0xf0 && *p < 0xf5 ? 3 : -1;

        if (more < 0)
            return false;
        for (; more > 0; more--)
            if ((*++p & 0xc0) != 0x80)
                return false;
    }
    return true;
}

// Zeichen 128 bis 255 der DOS-Zeichentabelle 437: Windows schreibt Namen ohne UTF-8-Kennzeichen so in ZIPs
static const uint16_t dos[128] = {
    0xc7, 0xfc, 0xe9, 0xe2, 0xe4, 0xe0, 0xe5, 0xe7, 0xea, 0xeb, 0xe8, 0xef, 0xee, 0xec, 0xc4, 0xc5,
    0xc9, 0xe6, 0xc6, 0xf4, 0xf6, 0xf2, 0xfb, 0xf9, 0xff, 0xd6, 0xdc, 0xa2, 0xa3, 0xa5, 0x20a7, 0x192,
    0xe1, 0xed, 0xf3, 0xfa, 0xf1, 0xd1, 0xaa, 0xba, 0xbf, 0x2310, 0xac, 0xbd, 0xbc, 0xa1, 0xab, 0xbb,
    0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556, 0x2555, 0x2563, 0x2551, 0x2557, 0x255d, 0x255c, 0x255b, 0x2510,
    0x2514, 0x2534, 0x252c, 0x251c, 0x2500, 0x253c, 0x255e, 0x255f, 0x255a, 0x2554, 0x2569, 0x2566, 0x2560, 0x2550, 0x256c, 0x2567,
    0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553, 0x256b, 0x256a, 0x2518, 0x250c, 0x2588, 0x2584, 0x258c, 0x2590, 0x2580,
    0x3b1, 0xdf, 0x393, 0x3c0, 0x3a3, 0x3c3, 0xb5, 0x3c4, 0x3a6, 0x398, 0x3a9, 0x3b4, 0x221e, 0x3c6, 0x3b5, 0x2229,
    0x2261, 0xb1, 0x2265, 0x2264, 0x2320, 0x2321, 0xf7, 0x2248, 0xb0, 0x2219, 0xb7, 0x221a, 0x207f, 0xb2, 0x25a0, 0xa0,
};

// Umlaute als ein Zeichen (NFC), wie man sie tippt: das Dateisystem vergleicht Namen Byte für Byte
static char *composed(char *s)
{
    bool plain = true;
    char *out = NULL;

    for (const char *p = s; *p != 0; p++)
        plain &= (*p & 0x80) == 0;
    if (plain)
        return s;
    CFMutableStringRef m = CFStringCreateMutable(NULL, 0);
    if (m != NULL) {
        CFStringAppendCString(m, s, kCFStringEncodingUTF8);
        CFStringNormalize(m, kCFStringNormalizationFormC);
        CFIndex room = CFStringGetMaximumSizeForEncoding(CFStringGetLength(m), kCFStringEncodingUTF8) + 1;
        out = malloc((size_t)room);
        if (out != NULL && (!CFStringGetCString(m, out, room, kCFStringEncodingUTF8) || out[0] == 0)) {
            free(out);
            out = NULL;
        }
        CFRelease(m);
    }
    if (out == NULL)
        return s;
    free(s);
    return out;
}

// Name oder Ziel eines Verweises, wie er im Archiv steht, als UTF-8 (NFC)
static char *readable(const char *raw)
{
    size_t n = strlen(raw);
    char *utf8 = malloc(n * 3 + 1), *w = utf8;

    if (utf8 == NULL)
        return NULL;
    if (isUTF8(raw)) {
        memcpy(utf8, raw, n + 1);
    } else {
        for (const uint8_t *p = (const uint8_t *)raw; *p != 0; p++) {
            uint16_t c = *p < 0x80 ? *p : dos[*p - 0x80];

            if (c < 0x80) {
                *w++ = (char)c;
            } else if (c < 0x800) {
                *w++ = (char)(0xc0 | c >> 6);
                *w++ = (char)(0x80 | (c & 0x3f));
            } else {
                *w++ = (char)(0xe0 | c >> 12);
                *w++ = (char)(0x80 | (c >> 6 & 0x3f));
                *w++ = (char)(0x80 | (c & 0x3f));
            }
        }
        *w = 0;
    }
    return composed(utf8);
}

// Ein Name aus dem Archiv als harmloser Pfad unterhalb des Zielordners, NULL wenn der Eintrag nicht mitkommt
static char *cleanName(const char *raw)
{
    char *utf8 = readable(raw);
    char *clean, *at, *part, *rest;

    if (utf8 == NULL)
        return NULL;
    clean = malloc(strlen(utf8) + 1);
    if (clean == NULL) {
        free(utf8);
        return NULL;
    }
    // manche Programme schreiben Windows-Trenner in ZIPs
    if (strchr(utf8, '/') == NULL)
        for (char *p = utf8; *p != 0; p++)
            if (*p == '\\')
                *p = '/';
    at = clean;
    rest = utf8;
    while ((part = strsep(&rest, "/")) != NULL) {
        if (*part == 0 || strcmp(part, ".") == 0)
            continue;
        if (strcmp(part, "..") == 0 || strlen(part) > NAME_MAX || (at == clean && strcmp(part, "__MACOSX") == 0) ||
            strncmp(part, "._", 2) == 0) {
            at = clean;
            break;
        }
        if (at != clean)
            *at++ = '/';
        at = stpcpy(at, part);
    }
    free(utf8);
    if (at == clean) {
        free(clean);
        return NULL;
    }
    *at = 0;
    return clean;
}

static bool hasSuffix(const char *s, const char *suffix)
{
    size_t n = strlen(s), m = strlen(suffix);

    return n > m && strcasecmp(s + n - m, suffix) == 0;
}

// Der Name ohne die Endungen, die das Packen angehängt hat: Fotos.tar.gz -> Fotos, Sicherung.7z.001 -> Sicherung
static void baseName(const char *file, char *out, size_t size)
{
    static const char *ends[] = { ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lzma", ".tar.lz", ".tar.z", ".cpio.gz", ".pkg.tar.zst",
        ".pkg.tar.xz", ".7z.001", ".zip.001", ".rar.001", ".part1.rar", ".part01.rar", ".part001.rar" };
    const char *slash = strrchr(file, '/');
    char *dot;

    strlcpy(out, slash != NULL ? slash + 1 : file, size);
    for (size_t i = 0; i < sizeof(ends) / sizeof(*ends); i++)
        if (hasSuffix(out, ends[i])) {
            out[strlen(out) - strlen(ends[i])] = 0;
            return;
        }
    dot = strrchr(out, '.');
    if (dot != NULL && dot != out)
        *dot = 0;
}

// Den freien Namen in dir nehmen und from dorthin umbenennen: "Foto.jpg", "Foto 2.jpg", … Ordner und Programme zählen vor der Endung
static char *place(const char *from, const char *dir, const char *name)
{
    const char *dot = strrchr(name, '.');
    int stem = dot != NULL && dot != name && strlen(dot) < 12 && strchr(dot, ' ') == NULL ? (int)(dot - name) : (int)strlen(name);
    char *path = NULL;

    for (int i = 1; i < 10000; i++) {
        struct stat st;

        if (i == 1)
            asprintf(&path, "%s/%s", dir, name);
        else
            asprintf(&path, "%s/%.*s %d%s", dir, stem, name, i, name + stem);
        if (path == NULL)
            break;
        if (lstat(path, &st) != 0 && errno == ENOENT && rename(from, path) == 0)
            return path;
        if (lstat(path, &st) != 0) {
            // umbenennen ging nicht: nicht 10000-mal versuchen
            free(path);
            return NULL;
        }
        free(path);
        path = NULL;
    }
    return NULL;
}

// ---- Auspacken

// alle Teile eines geteilten Archivs in ihrer Reihenfolge, sonst nur die Datei selbst
static const char **volumes(const char *file)
{
    size_t n = strlen(file), digits, end;
    const char **list = calloc(1002, sizeof(*list));
    int count = 0;

    if (list == NULL)
        fail("read", "memory");
    list[count++] = file;
    // name.7z.001 oder name.part1.rar: die Ziffern zählen hoch
    end = hasSuffix(file, ".rar") ? n - 4 : n;
    for (digits = 0; digits < end && file[end - digits - 1] >= '0' && file[end - digits - 1] <= '9'; digits++)
        ;
    if (digits == 0 || digits > 4 || atoi(file + end - digits) != 1 ||
        !(end == n ? digits == 3 && file[end - digits - 1] == '.' : end - digits >= 5 && strncasecmp(file + end - digits - 5, ".part", 5) == 0))
        return list;
    while (count < 1000) {
        char *next = NULL;

        asprintf(&next, "%.*s%0*d%s", (int)(end - digits), file, (int)digits, count + 1, file + end);
        if (next == NULL || access(next, R_OK) != 0) {
            free(next);
            break;
        }
        list[count++] = next;
    }
    return list;
}

static struct archive *openArchive(const char *file)
{
    struct archive *a = archive_read_new();

    if (a == NULL)
        fail("read", "memory");
    // ohne die Filter, die fremde Programme starten, und ohne mtree, das beliebigen Text für ein Archiv hält
    archive_read_support_filter_gzip(a);
    archive_read_support_filter_bzip2(a);
    archive_read_support_filter_xz(a);
    archive_read_support_filter_lzma(a);
    archive_read_support_filter_lzip(a);
    archive_read_support_filter_compress(a);
    archive_read_support_filter_zstd(a);
    archive_read_support_filter_rpm(a);
    archive_read_support_format_zip(a);
    archive_read_support_format_7zip(a);
    archive_read_support_format_rar(a);
    archive_read_support_format_rar5(a);
    archive_read_support_format_tar(a);
    archive_read_support_format_cpio(a);
    archive_read_support_format_iso9660(a);
    archive_read_support_format_cab(a);
    archive_read_support_format_lha(a);
    archive_read_support_format_ar(a);
    archive_read_support_format_raw(a);
    if (password[0] != 0)
        archive_read_add_passphrase(a, password);
    if (archive_read_open_filenames(a, volumes(file), 256 * 1024) != ARCHIVE_OK)
        failReading(a);
    return a;
}

// nächster Eintrag; name ist frei zu geben und NULL, wenn der Eintrag nicht mitkommt. false am Ende
static bool nextEntry(struct archive *a, struct archive_entry **e, char **name, const char *file)
{
    static bool raw, first = true;
    const char *path;
    int r;

    *name = NULL;
    while ((r = archive_read_next_header(a, e)) == ARCHIVE_RETRY && !stopped)
        ;
    if (r == ARCHIVE_EOF)
        return false;
    // Verknüpfungen in AES-ZIPs kann libarchive nicht entschlüsseln; der Rest des Archivs ist trotzdem gut
    if (r == ARCHIVE_FAILED && !stopped && archive_error_string(a) != NULL && strstr(archive_error_string(a), "link entry") != NULL)
        return true;
    if (r < ARCHIVE_WARN || stopped)
        failReading(a);
    if (first) {
        first = false;
        raw = archive_format(a) == ARCHIVE_FORMAT_RAW;
        // "raw" nimmt jede Datei; ohne Kompression darüber ist es kein Archiv
        if (raw && archive_filter_count(a) <= 1) {
            errno = 0;
            fail("unsupported", "not an archive");
        }
    }
    if (raw) {
        char base[PATH_MAX];

        baseName(file, base, sizeof(base));
        *name = strdup(base);
        return true;
    }
    path = archive_entry_pathname(*e);
    if (path == NULL)
        path = archive_entry_pathname_utf8(*e);
    if (path != NULL)
        *name = cleanName(path);
    return true;
}

static void expand(const char *file, const char *dir)
{
    char real[PATH_MAX], base[PATH_MAX], where[PATH_MAX], target[PATH_MAX];
    struct archive *a, *disk;
    struct archive_entry *e;
    struct stat st;
    char *name, *only = NULL, *done;
    double total;
    int count = 0;
    DIR *d;
    struct dirent *de;

    if (realpath(file, real) == NULL || stat(real, &st) != 0)
        fail("read", strerror(errno));
    total = st.st_size > 0 ? (double)st.st_size : 1;
    baseName(file, base, sizeof(base));     // der Name, den man sieht, auch bei einem Link
    if (dir != NULL) {
        strlcpy(where, dir, sizeof(where));
    } else {
        const char *slash = strrchr(file, '/');

        snprintf(where, sizeof(where), "%.*s", slash == NULL ? 1 : slash == file ? 1 : (int)(slash - file), slash == NULL ? "." : file);
    }
    if (realpath(where, target) == NULL || access(target, W_OK) != 0) {
        // von einem schreibgeschützten Ort (CD, Image) in die Downloads
        const char *home = getenv("HOME");

        snprintf(target, sizeof(target), "%s/Downloads", home != NULL ? home : "");
        if (dir != NULL || access(target, W_OK) != 0)
            fail("write", strerror(errno));
    }
    a = openArchive(real);
    asprintf(&work, "%s/.%.200s.XXXXXX", target, base);
    if (work == NULL || mkdtemp(work) == NULL) {
        work = NULL;
        fail("write", strerror(errno));
    }
    if (chdir(work) != 0)
        fail("write", strerror(errno));
    disk = archive_write_disk_new();
    archive_write_disk_set_options(disk, ARCHIVE_EXTRACT_TIME | ARCHIVE_EXTRACT_PERM | ARCHIVE_EXTRACT_SECURE_SYMLINKS |
        ARCHIVE_EXTRACT_SECURE_NODOTDOT | ARCHIVE_EXTRACT_SECURE_NOABSOLUTEPATHS);
    while (nextEntry(a, &e, &name, file)) {
        const char *link = archive_entry_hardlink(e);
        mode_t type = archive_entry_filetype(e);
        int r;

        if (name == NULL || (link == NULL && type != AE_IFREG && type != AE_IFDIR && type != AE_IFLNK && type != 0)) {
            free(name);
            continue;
        }
        if (link != NULL) {
            char *to = cleanName(link);

            if (to == NULL) {
                free(name);
                continue;
            }
            archive_entry_copy_hardlink(e, to);
            free(to);
        } else if (type == AE_IFLNK && archive_entry_symlink(e) != NULL) {
            char *to = readable(archive_entry_symlink(e));     // sonst fände er "Grüße" nicht: die Namen sind NFC, macOS schreibt Ziele als NFD

            if (to != NULL)
                archive_entry_copy_symlink(e, to);
            free(to);
        } else if (type == 0) {
            archive_entry_set_filetype(e, AE_IFREG);
        }
        archive_entry_copy_pathname(e, name);
        free(name);
        // ohne setuid, und man darf alles, was man auspackt, auch ändern und löschen
        archive_entry_set_perm(e, (archive_entry_perm(e) & 0755) | (type == AE_IFDIR ? 0700 : 0600));
        if (archive_entry_perm(e) == 0600 && archive_format(a) == ARCHIVE_FORMAT_RAW)
            archive_entry_set_perm(e, 0644);
        errno = 0;
        r = archive_write_header(disk, e);
        if (r < ARCHIVE_WARN)
            fail("write", archive_error_string(disk));
        if (r >= ARCHIVE_WARN && type != AE_IFDIR && type != AE_IFLNK) {
            const void *data;
            size_t size;
            la_int64_t offset;

            while ((r = archive_read_data_block(a, &data, &size, &offset)) == ARCHIVE_OK && !stopped) {
                errno = 0;
                if (archive_write_data_block(disk, data, size, offset) < ARCHIVE_OK)
                    fail("write", archive_error_string(disk));
                progress((double)archive_filter_bytes(a, -1) / total);
            }
            if ((r != ARCHIVE_EOF && r < ARCHIVE_WARN) || stopped)
                failReading(a);
        }
        errno = 0;
        if (archive_write_finish_entry(disk) < ARCHIVE_WARN)
            fail("write", archive_error_string(disk));
        count++;
        progress((double)archive_filter_bytes(a, -1) / total);
    }
    errno = 0;
    if (archive_write_close(disk) < ARCHIVE_WARN)
        fail("write", archive_error_string(disk));
    archive_write_free(disk);
    archive_read_free(a);
    errno = 0;
    if (count == 0)
        fail("damaged", "nothing inside");
    // ein einzelner Eintrag kommt selbst neben das Archiv
    count = 0;
    d = opendir(".");
    while (d != NULL && (de = readdir(d)) != NULL)
        if (strcmp(de->d_name, ".") != 0 && strcmp(de->d_name, "..") != 0 && ++count == 1)
            only = strdup(de->d_name);
    if (d != NULL)
        closedir(d);
    chdir(target);
    if (count == 1 && only != NULL) {
        char *from = NULL;

        asprintf(&from, "%s/%s", work, only);
        done = from != NULL ? place(from, target, only) : NULL;
        if (done != NULL)
            rmdir(work);
    } else {
        chmod(work, 0755);
        done = place(work, target, base);
    }
    if (done == NULL)
        fail("write", strerror(errno));
    work = NULL;
    say("PROGRESS 1000");
    say("DONE %s", done);
}

static void list(const char *file)
{
    char real[PATH_MAX];
    struct archive *a;
    struct archive_entry *e;
    char *name;

    if (realpath(file, real) == NULL)
        fail("read", strerror(errno));
    a = openArchive(real);
    while (nextEntry(a, &e, &name, file)) {
        if (name != NULL)
            printf("%s%s\n", name, archive_entry_filetype(e) == AE_IFDIR ? "/" : "");
        free(name);
    }
}

// ---- Packen

static void compress(const char *title, int n, char **files)
{
    char parent[PATH_MAX], name[NAME_MAX + 8];
    char **paths = calloc((size_t)n + 1, sizeof(char *));
    static char buffer[256 * 1024];
    struct archive *a = archive_write_new();
    double total = 1, done = 0;
    char *slash, *result;
    size_t skip = 0;

    if (paths == NULL || a == NULL)
        fail("read", "memory");
    for (int i = 0; i < n; i++) {
        size_t len = strlen(files[i]);

        while (len > 1 && files[i][len - 1] == '/')
            files[i][--len] = 0;
        paths[i] = files[i];
        if (files[i][0] != '/' && realpath(files[i], NULL) != NULL)
            paths[i] = realpath(files[i], NULL);
    }
    strlcpy(parent, paths[0], sizeof(parent));
    slash = strrchr(parent, '/');
    if (slash == NULL || slash[1] == 0)
        fail("read", "path");
    *slash = 0;
    snprintf(name, sizeof(name), "%.250s.zip", title);
    if (parent[0] == 0)
        strlcpy(parent, "/", sizeof(parent));

    for (int pass = 0; pass < 2; pass++) {
        FTS *fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
        FTSENT *f;

        if (fts == NULL)
            fail("read", strerror(errno));
        if (pass == 1) {
            asprintf(&work, "%s/.%.200s.XXXXXX", parent, title);
            int fd = work != NULL ? mkstemp(work) : -1;

            if (fd < 0) {
                work = NULL;
                fail("write", strerror(errno));
            }
            fchmod(fd, 0644);
            archive_write_set_format_zip(a);
            archive_write_set_options(a, "zip:hdrcharset=UTF-8");
            archive_write_set_bytes_in_last_block(a, 1);
            if (archive_write_open_fd(a, fd) != ARCHIVE_OK)
                fail("write", archive_error_string(a));
        }
        while ((f = fts_read(fts)) != NULL && !stopped) {
            struct archive_entry *e;
            char target[PATH_MAX];
            ssize_t got;
            int fd = -1;

            if (f->fts_info == FTS_DP)
                continue;
            if (f->fts_info == FTS_ERR || f->fts_info == FTS_DNR || f->fts_info == FTS_NS) {
                errno = f->fts_errno;
                fail("read", f->fts_path);
            }
            if (!S_ISREG(f->fts_statp->st_mode) && !S_ISDIR(f->fts_statp->st_mode) && !S_ISLNK(f->fts_statp->st_mode))
                continue;
            if (pass == 0) {
                total += S_ISREG(f->fts_statp->st_mode) ? (double)f->fts_statp->st_size : 0;
                continue;
            }
            e = archive_entry_new();
            archive_entry_copy_stat(e, f->fts_statp);
            // im Archiv zählen die Namen ab der gewählten Datei, auch wenn die Auswahl aus verschiedenen Ordnern kommt (Suche)
            if (f->fts_level == 0)
                skip = f->fts_pathlen - f->fts_namelen;
            archive_entry_copy_pathname(e, f->fts_path + skip);
            if (S_ISLNK(f->fts_statp->st_mode)) {
                got = readlink(f->fts_accpath, target, sizeof(target) - 1);
                target[got > 0 ? got : 0] = 0;
                archive_entry_copy_symlink(e, target);
                archive_entry_set_size(e, 0);
            } else if (S_ISREG(f->fts_statp->st_mode) && (fd = open(f->fts_accpath, O_RDONLY | O_CLOEXEC)) < 0) {
                fail("read", f->fts_path);
            }
            errno = 0;
            if (archive_write_header(a, e) < ARCHIVE_WARN)
                fail("write", archive_error_string(a));
            while (fd >= 0 && !stopped && (got = read(fd, buffer, sizeof(buffer))) > 0) {
                errno = 0;
                if (archive_write_data(a, buffer, (size_t)got) < 0)
                    fail("write", archive_error_string(a));
                done += (double)got;
                progress(done / total);
            }
            if (fd >= 0)
                close(fd);
            archive_entry_free(e);
        }
        fts_close(fts);
        if (stopped)
            fail("stopped", NULL);
    }
    errno = 0;
    if (archive_write_close(a) != ARCHIVE_OK)
        fail("write", archive_error_string(a));
    archive_write_free(a);
    result = place(work, parent, name);
    if (result == NULL)
        fail("write", strerror(errno));
    work = NULL;
    say("PROGRESS 1000");
    say("DONE %s", result);
}

int main(int argc, char **argv)
{
    struct sigaction stop = { .sa_handler = onStop };
    sigset_t none;

    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);     // wer von einem Dispatch-Thread aus startet, vererbt gesperrte Signale
    setlocale(LC_CTYPE, "UTF-8");
    sigaction(SIGTERM, &stop, NULL);
    sigaction(SIGINT, &stop, NULL);
    sigaction(SIGHUP, &stop, NULL);
    if (argc > 1 && strcmp(argv[1], "-p") == 0) {
        if (fgets(password, sizeof(password), stdin) != NULL)
            password[strcspn(password, "\n")] = 0;
        argv++;
        argc--;
    }
    if ((argc == 3 || argc == 4) && strcmp(argv[1], "expand") == 0)
        expand(argv[2], argc == 4 ? argv[3] : NULL);
    else if (argc > 3 && strcmp(argv[1], "compress") == 0)
        compress(argv[2], argc - 3, argv + 3);
    else if (argc == 3 && strcmp(argv[1], "list") == 0)
        list(argv[2]);
    else {
        fprintf(stderr, "usage: clokeos-archive [-p] expand <file> [folder] | compress <name> <file>... | list <file>\n");
        return 2;
    }
    return 0;
}
