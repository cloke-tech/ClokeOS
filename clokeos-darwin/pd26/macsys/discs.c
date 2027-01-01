// Eingelegte Discs: führt die Liste für Fundus und Player und startet den Player, wenn etwas zum Abspielen hineinkommt
// (Einstellungen, "CDs & DVDs"). Läuft in jeder Sitzung, siehe session/pd-user-session.
//   ~/Library/Caches/org.clokeos.discs/list    je Zeile: disk2 <Tab> cd|dvd|bluray|hddvd|data <Tab> Name <Tab> Volume
//   notify "org.clokeos.discs"                 die Liste ist neu
// Was beim Anmelden schon im Laufwerk liegt, startet nicht von selbst, auch nicht, was nach dem Ruhezustand nur wieder auftaucht.
#include <DiskArbitration/DiskArbitration.h>
#include <crt_externs.h>
#include <ctype.h>
#include <dispatch/dispatch.h>
#include <limits.h>
#include <notify.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define SETTINGS CFSTR("org.clokeos.discs")
#define ASLEEP 2                // org.clokeos.powerstate, siehe power/cloke-powerd.c

typedef struct { int id; bool fresh, known; long long size; char bsd[32], kind[16], name[256], volume[PATH_MAX]; } disc;

static disc discs[8], last;     // last: die zuletzt herausgekommene
static int count, ids;
static double ready, woke = -1e9;
static char folder[PATH_MAX];

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static disc *find(const char *bsd)      // auch zu disk2s1
{
    for (int i = 0; i < count; i++) {
        size_t n = strlen(discs[i].bsd);
        if (!strncmp(bsd, discs[i].bsd, n) && !isdigit(bsd[n])) return &discs[i];
    }
    return NULL;
}

static void save(void)
{
    char path[PATH_MAX], temp[PATH_MAX];
    FILE *f;
    snprintf(path, sizeof(path), "%s/list", folder);
    snprintf(temp, sizeof(temp), "%s/.list", folder);
    if (!(f = fopen(temp, "w"))) return;
    for (int i = 0; i < count; i++)
        if (discs[i].known) fprintf(f, "%s\t%s\t%s\t%s\n", discs[i].bsd, discs[i].kind, discs[i].name, discs[i].volume);
    if (fclose(f) == 0 && rename(temp, path) == 0) notify_post("org.clokeos.discs");
}

static bool allowed(const char *kind)
{
    CFStringRef key = !strcmp(kind, "cd") ? CFSTR("PlayMusicCD") : !strcmp(kind, "dvd") ? CFSTR("PlayDVD") : !strcmp(kind, "bluray") ? CFSTR("PlayBluRay") : CFSTR("PlayHDDVD");
    Boolean there = false, on;
    CFPreferencesAppSynchronize(SETTINGS);
    on = CFPreferencesGetAppBooleanValue(key, SETTINGS, &there);
    return !there || on;
}

static void play(const disc *d)
{
    char device[64];
    char *argv[] = { "/usr/bin/open", "-a", "Player", device, NULL };
    pid_t pid;
    snprintf(device, sizeof(device), "/dev/r%s", d->bsd);
    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, *_NSGetEnviron()) != 0) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ int s; waitpid(pid, &s, 0); });
}

static void looked(int id, char *line)
{
    disc *d = NULL;
    char *tab = strchr(line, '\t');
    for (int i = 0; i < count; i++)
        if (discs[i].id == id) d = &discs[i];
    if (!d) return;                     // schon wieder draußen
    if (tab) *tab = 0;
    snprintf(d->kind, sizeof(d->kind), "%s", line[0] ? line : "data");
    if (tab && tab[1]) snprintf(d->name, sizeof(d->name), "%s", tab + 1);
    d->known = true;
    save();
    if (now() - woke < 30 && d->size == last.size && !strcmp(d->name, last.name)) d->fresh = false;
    if (d->fresh && strcmp(d->kind, "data") && allowed(d->kind) && access("/var/run/clokeos-lock", F_OK) != 0) play(d);
    d->fresh = false;
}

// Die Disc ansehen: in einem eigenen Programm, das Laufwerk kann sich Zeit lassen und die Disc kaputt sein
static void look(const disc *d)
{
    int id = d->id;
    char *device;
    asprintf(&device, "/dev/r%s", d->bsd);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char *argv[] = { "/Library/ClokeOS/Media/cmedia", "disc", device, NULL }, *line = calloc(1, 512);
        posix_spawn_file_actions_t files;
        int ends[2], status, n = 0;
        ssize_t got;
        pid_t pid;
        if (pipe(ends) == 0) {
            posix_spawn_file_actions_init(&files);
            posix_spawn_file_actions_adddup2(&files, ends[1], 1);
            posix_spawn_file_actions_addclose(&files, ends[0]);
            posix_spawn_file_actions_addclose(&files, ends[1]);
            if (posix_spawn(&pid, argv[0], &files, NULL, argv, *_NSGetEnviron()) != 0) pid = 0;
            posix_spawn_file_actions_destroy(&files);
            close(ends[1]);
            while (pid && n < 511 && (got = read(ends[0], line + n, 511 - n)) > 0) n += (int)got;
            close(ends[0]);
            if (pid) waitpid(pid, &status, 0);
        }
        line[strcspn(line, "\n")] = 0;
        free(device);
        dispatch_async(dispatch_get_main_queue(), ^{ looked(id, line); free(line); });
    });
}

static void string(CFDictionaryRef about, CFStringRef key, char *out, size_t size)
{
    CFTypeRef v = CFDictionaryGetValue(about, key);
    out[0] = 0;
    if (v && CFGetTypeID(v) == CFStringGetTypeID()) CFStringGetCString(v, out, size, kCFStringEncodingUTF8);
    else if (v && CFGetTypeID(v) == CFURLGetTypeID()) CFURLGetFileSystemRepresentation(v, true, (UInt8 *)out, size);
    for (char *p = out; *p; p++) if (*p == '\t' || *p == '\n') *p = ' ';
}

static void volume(DADiskRef disk, CFArrayRef keys, void *context)      // ein- oder ausgehängt
{
    const char *bsd = DADiskGetBSDName(disk);
    disc *d = bsd ? find(bsd) : NULL;
    CFDictionaryRef about = d ? DADiskCopyDescription(disk) : NULL;
    if (!about) return;
    string(about, kDADiskDescriptionVolumePathKey, d->volume, sizeof(d->volume));
    if (!d->name[0]) string(about, kDADiskDescriptionVolumeNameKey, d->name, sizeof(d->name));
    CFRelease(about);
    if (d->known) save();
}

static void appeared(DADiskRef disk, void *context)
{
    CFDictionaryRef about = DADiskCopyDescription(disk);
    const char *bsd = DADiskGetBSDName(disk);
    CFTypeRef whole = about ? CFDictionaryGetValue(about, kDADiskDescriptionMediaWholeKey) : NULL, size;
    char kind[64] = "";
    if (about) string(about, kDADiskDescriptionMediaKindKey, kind, sizeof(kind));
    if (bsd && whole == kCFBooleanTrue && (!strcmp(kind, "IOCDMedia") || !strcmp(kind, "IODVDMedia") || !strcmp(kind, "IOBDMedia")) && !find(bsd) && count < 8) {
        disc *d = &discs[count++];
        memset(d, 0, sizeof(*d));
        d->id = ++ids;
        d->fresh = now() > ready;
        snprintf(d->bsd, sizeof(d->bsd), "%s", bsd);
        if ((size = CFDictionaryGetValue(about, kDADiskDescriptionMediaSizeKey))) CFNumberGetValue(size, kCFNumberLongLongType, &d->size);
        look(d);
    }
    if (about) CFRelease(about);
    volume(disk, NULL, NULL);
}

static void disappeared(DADiskRef disk, void *context)
{
    const char *bsd = DADiskGetBSDName(disk);
    disc *d = bsd ? find(bsd) : NULL;
    if (!d || strcmp(d->bsd, bsd)) return;
    last = *d;
    memmove(d, d + 1, (size_t)(discs + --count - d) * sizeof(*d));
    save();
}

int main(void)
{
    const char *home = getenv("HOME");
    struct passwd *me = getpwuid(getuid());
    DASessionRef session = DASessionCreate(NULL);
    __block uint64_t state = 0;
    int token;
    if (!home && me) home = me->pw_dir;
    if (!home || !session) return 0;
    snprintf(folder, sizeof(folder), "%s/Library/Caches", home);
    mkdir(folder, 0700);
    strlcat(folder, "/org.clokeos.discs", sizeof(folder));
    mkdir(folder, 0700);
    save();
    signal(SIGPIPE, SIG_IGN);
    notify_register_dispatch("org.clokeos.powerstate", &token, dispatch_get_main_queue(), ^(int t) {
        uint64_t was = state;
        if (notify_get_state(t, &state) == 0 && was == ASLEEP && state != ASLEEP) woke = now();
    });
    ready = now() + 3;                  // was jetzt gemeldet wird, lag schon drin
    DARegisterDiskAppearedCallback(session, NULL, appeared, NULL);
    DARegisterDiskDisappearedCallback(session, NULL, disappeared, NULL);
    DARegisterDiskDescriptionChangedCallback(session, NULL, kDADiskDescriptionWatchVolumePath, volume, NULL);
    DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    CFRunLoopRun();
    return 0;
}
