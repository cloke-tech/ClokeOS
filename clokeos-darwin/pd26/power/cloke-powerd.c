// cloke-powerd: Energie-Dienst von ClokeOS (ersetzt PDs pdpowerd, der nur die Ein/Aus-Taste kennt und dann ausschaltet)
//
// Drei Zustände: an, dunkel (Bildschirm aus, alles läuft weiter) und Schlaf (Bildschirm aus, Programme eingefroren, WLAN aus,
// Prozessor in seiner sparsamsten Stufe). In den Schlaf führen Zuklappen, die Ein/Aus-Taste, das Menü und Untätigkeit; heraus
// das Aufklappen, die Ein/Aus-Taste oder eine Taste. Ist ein Passwort verlangt, ist gesperrt, bevor das Bild wiederkommt.
//
// Der Dienst fragt nichts reihum ab: er schläft in select() bis zu einem Ereignis oder bis zum nächsten fälligen Zeitpunkt.
//
// Eingaben:    Kernel-Ereignisse org.puredarwin.acpi (Taste, Deckel: pd26/kernel/pdacpi-power.patch), Meldungen
//              org.clokeos.sleep (jetzt schlafen), org.clokeos.wake (Eingabe bei dunklem Bild), org.clokeos.power (Einstellungen neu)
// Ausgaben:    /var/run/clokeos-dark und org.clokeos.shield an den Compositor, org.clokeos.lock an die Anmeldung,
//              notify-Zustand org.clokeos.powerstate: 0 an, 1 dunkel, 2 Schlaf
// Einstellung: /Library/Preferences/org.clokeos.power.conf, Zeilen NAME=Zahl (Vorgaben siehe conf unten)
//
// Aufruf ohne Angaben als Dienst; "cloke-powerd status" zeigt, was gilt, "get" und "set" sind für die Einstellungen, "sleep" und "lock" lösen aus, "lid 0|1|-1" täuscht den
// Deckel zur Probe vor, "idle <Sekunden>" misst, wie tief der Prozessor schläft

#include "clokeawake.h"
#include "clokepanel.h"

#include <dirent.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/kern_event.h>
#include <sys/reboot.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>

#define CONF       "/Library/Preferences/org.clokeos.power.conf"
#define DARK_FILE  "/var/run/clokeos-dark"
#define LOCK_FILE  "/var/run/clokeos-lock"
#define SESSION    "/var/run/org.puredarwin.loginwindow.session"
#define STATE_DIR  "/var/db/clokeos-power"
#define TRY_FILE   STATE_DIR "/cstate-try"      // diese Stufe wird gerade erprobt
#define GOOD_FILE  STATE_DIR "/cstate-good"     // bis zu dieser Stufe lief der Rechner

uint32_t notify_post(const char *name);
uint32_t notify_register_file_descriptor(const char *name, int *notify_fd, int flags, int *out_token);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_get_state(int token, uint64_t *state);
uint32_t notify_set_state(int token, uint64_t state);
extern int pid_suspend(int pid);
extern int pid_resume(int pid);
extern void *reboot2(uint64_t flags);
extern char **environ;

enum { ON, DARK, ASLEEP };
enum { LID_NOTHING, LID_DARK, LID_SLEEP };
enum { BUTTON_NOTHING, BUTTON_SLEEP, BUTTON_OFF };

static struct {
    int displayBattery, displayPower;       // Sekunden ohne Eingabe bis dunkel, 0 = nie
    int sleepBattery, sleepPower;           // Sekunden bis Schlaf, 0 = nie
    int lid, button;
    int password, passwordDelay;            // Passwort nach dem Aufwachen, ab so vielen Sekunden Dunkelheit
    int cstate;                             // 0 = tiefe Prozessorstufen aus
    int lowPower;                           // Stromsparmodus: 0 nie, 1 immer, 2 mit Akku, 3 am Netzteil
} conf;

// die Zeiten stehen als Minuten in der Datei, mit angehängtem s als Sekunden (zum Prüfen)
static struct { const char *name; int *value; int preset; bool time; int low, high; } options[] = {
    { "DISPLAY_BATTERY", &conf.displayBattery, 180, true, 0, 1440 }, { "DISPLAY_POWER", &conf.displayPower, 600, true, 0, 1440 },
    { "SLEEP_BATTERY", &conf.sleepBattery, 600, true, 0, 1440 },     { "SLEEP_POWER", &conf.sleepPower, 0, true, 0, 1440 },
    { "LID", &conf.lid, LID_SLEEP, false, 0, 2 },                    { "BUTTON", &conf.button, -1, false, -1, 2 },
    { "PASSWORD", &conf.password, 1, false, 0, 1 },                  { "PASSWORD_DELAY", &conf.passwordDelay, 5, false, 0, 86400 },
    { "CSTATE", &conf.cstate, 1, false, 0, 1 },                      { "LOWPOWER", &conf.lowPower, 0, false, 0, 3 },
};
#define COUNT(a) (sizeof(a) / sizeof((a)[0]))

static int      state = ON, stateToken = -1, inputToken = -1, wakeToken = -1;
static bool     battery, onBattery, lidClosed, media, panelOff;
static double   darkSince, awakeSince, bootGood;
static int      savedEPP = -1;

static void say(const char *format, ...)
{
    char text[400];
    va_list ap;

    va_start(ap, format);
    vsnprintf(text, sizeof(text), format, ap);
    va_end(ap);
    fprintf(stderr, "cloke-powerd: %s\n", text);
    syslog(LOG_NOTICE, "%s", text);
}

// dieselbe Uhr wie org.puredarwin.hid.lastinput
static double now(void)
{
    static mach_timebase_info_data_t base;

    if (base.denom == 0)
        mach_timebase_info(&base);
    return mach_absolute_time() * (double)base.numer / base.denom / 1e9;
}

static void nap(double seconds)
{
    struct timespec t = { (time_t)seconds, (long)((seconds - (time_t)seconds) * 1e9) };
    nanosleep(&t, NULL);
}

static int number(const char *name, int missing)
{
    int v = 0;
    size_t len = sizeof(v);
    return sysctlbyname(name, &v, &len, NULL, 0) == 0 ? v : missing;
}

static int setNumber(const char *name, int v)
{
    return sysctlbyname(name, NULL, NULL, &v, sizeof(v)) == 0 ? 0 : errno;
}

static void run(const char *program, ...)
{
    char *argv[8];
    int n = 0, status;
    pid_t pid;
    va_list ap;

    argv[n++] = (char *)program;
    va_start(ap, program);
    while (n < 7 && (argv[n] = va_arg(ap, char *)) != NULL)
        n++;
    va_end(ap);
    argv[n] = NULL;
    if (access(program, X_OK) != 0)
        return;
    if (posix_spawn(&pid, program, NULL, NULL, argv, environ) == 0)
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
            ;
}

static int readFile(const char *path, int missing)
{
    char text[32];
    int fd = open(path, O_RDONLY), v = missing;
    ssize_t n;

    if (fd < 0)
        return missing;
    if ((n = read(fd, text, sizeof(text) - 1)) > 0) {
        text[n] = '\0';
        v = atoi(text);
    }
    close(fd);
    return v;
}

static void writeFile(const char *path, int v)
{
    char neu[200], text[32];
    int fd, n = snprintf(text, sizeof(text), "%d\n", v);

    snprintf(neu, sizeof(neu), "%s.neu", path);
    unlink(neu);
    if ((fd = open(neu, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0644)) < 0)
        return;
    write(fd, text, n);
    fchmod(fd, 0644);
    fsync(fd);
    close(fd);
    rename(neu, path);
}

static void readConf(void)
{
    char line[128];
    FILE *f = fopen(CONF, "r");

    for (size_t i = 0; i < COUNT(options); i++)
        *options[i].value = options[i].preset;
    while (f != NULL && fgets(line, sizeof(line), f)) {
        char *is = strchr(line, '=');

        if (is == NULL)
            continue;
        *is = '\0';
        for (size_t i = 0; i < COUNT(options); i++)
            if (strcmp(line, options[i].name) == 0)
                *options[i].value = atoi(is + 1) * (options[i].time && strchr(is + 1, 's') == NULL ? 60 : 1);
    }
    if (f != NULL)
        fclose(f);
}

// "set NAME=Zahl …": nur bekannte Namen und sinnvolle Werte, alle übrigen Zeilen bleiben; dann liest der Dienst neu
static int setOptions(char **pairs)
{
    char line[128], neu[200];
    int chosen[COUNT(options)], fd;
    FILE *in, *out;

    for (size_t i = 0; i < COUNT(options); i++)
        chosen[i] = INT32_MIN;
    for (; *pairs != NULL; pairs++) {
        char *is = strchr(*pairs, '='), *end;
        long v = is ? strtol(is + 1, &end, 10) : 0;
        size_t i = 0;

        while (is != NULL && i < COUNT(options) && (strlen(options[i].name) != (size_t)(is - *pairs) || strncmp(options[i].name, *pairs, is - *pairs) != 0))
            i++;
        if (is == NULL || i == COUNT(options) || end == is + 1 || *end || v < options[i].low || v > options[i].high)
            return fprintf(stderr, "cloke-powerd: %s gibt es nicht\n", *pairs), 64;
        chosen[i] = (int)v;
    }
    snprintf(neu, sizeof(neu), "%s.neu", CONF);
    unlink(neu);
    if ((fd = open(neu, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0644)) < 0 || (out = fdopen(fd, "w")) == NULL)
        return fprintf(stderr, "cloke-powerd: %s: %s\n", neu, strerror(errno)), 1;
    if ((in = fopen(CONF, "r")) != NULL) {
        while (fgets(line, sizeof(line), in)) {
            size_t n = strcspn(line, "=\n"), i = 0;

            while (i < COUNT(options) && (chosen[i] == INT32_MIN || strlen(options[i].name) != n || strncmp(options[i].name, line, n) != 0))
                i++;
            if (i == COUNT(options))
                fputs(line, out);
        }
        fclose(in);
    }
    for (size_t i = 0; i < COUNT(options); i++)
        if (chosen[i] != INT32_MIN)
            fprintf(out, "%s=%d\n", options[i].name, chosen[i]);
    fchmod(fd, 0644);
    if (fflush(out) != 0 || fsync(fd) != 0 || rename(neu, CONF) != 0) {
        fprintf(stderr, "cloke-powerd: %s: %s\n", CONF, strerror(errno));
        unlink(neu);
        return 1;
    }
    fclose(out);
    return notify_post("org.clokeos.power") != 0;
}

// Wie sparsam der Prozessor seine Takte wählt (HWP, 0 volle Leistung bis 255): nach Stromquelle und Stromsparmodus
static void preference(void)
{
    bool low = conf.lowPower == 1 || (conf.lowPower == 2 && onBattery) || (conf.lowPower == 3 && !onBattery);
    int want = low ? 240 : onBattery ? 192 : 128;

    if (number("machdep.power.epp", -2) != -2 && !media)
        setNumber("machdep.power.epp", want);
}

// Akku und Netzteil melden sich über IOKit; ein eigener Faden wartet darauf und weckt select() über die Leitung
static int     ring[2] = { -1, -1 };

static void sourceChanged(void *data, io_service_t s, uint32_t kind, void *arg)
{
    write(ring[1], "", 1);
}

static void sourceFound(void *port, io_iterator_t it)
{
    io_service_t s;

    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        io_object_t note;

        IOServiceAddInterestNotification((IONotificationPortRef)port, s, kIOGeneralInterest, sourceChanged, NULL, &note);
        IOObjectRelease(s);
        sourceChanged(NULL, 0, 0, NULL);
    }
}

static void *watchSources(void *unused)
{
    IONotificationPortRef port = IONotificationPortCreate(kIOMasterPortDefault);
    io_iterator_t it;

    if (port == NULL || IOServiceAddMatchingNotification(port, kIOMatchedNotification, IOServiceMatching("IOPMPowerSource"),
                                                        sourceFound, port, &it) != KERN_SUCCESS)
        return NULL;
    CFRunLoopAddSource(CFRunLoopGetCurrent(), IONotificationPortGetRunLoopSource(port), kCFRunLoopDefaultMode);
    sourceFound(port, it);
    CFRunLoopRun();
    return NULL;
}

// ein Akku und ob er gerade den Strom liefert: aus der IORegistry, wie PDACPIBattery ihn dort einträgt
static void readBattery(void)
{
    io_iterator_t it;
    io_service_t s;

    battery = onBattery = false;
    if (IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("IOPMPowerSource"), &it) != KERN_SUCCESS)
        return;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        CFTypeRef in = IORegistryEntryCreateCFProperty(s, CFSTR("BatteryInstalled"), NULL, 0);
        CFTypeRef ac = IORegistryEntryCreateCFProperty(s, CFSTR("ExternalConnected"), NULL, 0);

        if (in == NULL || in != kCFBooleanFalse)
            battery = true;
        if (battery && ac != NULL && ac == kCFBooleanFalse)
            onBattery = true;
        if (in != NULL) CFRelease(in);
        if (ac != NULL) CFRelease(ac);
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
}

static bool inSession(void)
{
    return access(SESSION, F_OK) == 0;
}

// Bildschirme mit eigenem Treiber lassen sich ganz ausschalten (PDDRMFramebuffer, Klient "pddm", Befehl 4); sonst bleibt das
// Bild schwarz. Schlägt das Einschalten fehl, noch einmal: ein dunkler Bildschirm wäre der schlimmste Fall
static void panel(bool on)
{
    io_iterator_t it;
    io_service_t s;
    int done = 0;

    if (!on && conf.lid < 0)
        return;
    if (IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("PDDRMFramebuffer"), &it) != KERN_SUCCESS)
        return;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        io_connect_t c;

        if (IOServiceOpen(s, mach_task_self(), 0x7064646d, &c) == KERN_SUCCESS) {
            uint64_t v = on;
            kern_return_t r = IOConnectCallScalarMethod(c, 4, &v, 1, NULL, NULL);

            for (int i = 0; on && r != KERN_SUCCESS && r != kIOReturnUnsupported && i < 5; i++) {
                nap(.2);
                r = IOConnectCallScalarMethod(c, 4, &v, 1, NULL, NULL);
            }
            if (r == KERN_SUCCESS)
                done++;
            else if (r != kIOReturnUnsupported)
                say("Bildschirm %s: Fehler 0x%x", on ? "an" : "aus", r);
            IOServiceClose(c);
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    // Bildschirme, die nur die Firmware schaltet, bietet der neue Kernel als PDDisplayPanel an
    if (done == 0 && (!on || panelOff) && ClokePanelPower(on))
        done++;
    panelOff = !on && done > 0;
}

// Dienste des Systems, die von selbst immer wieder aufwachen und im Schlaf nichts zu tun haben: Uhrzeit und Rechnernamen aus dem
// Netz (es ist aus), das Sichern der Kernmeldungen
static bool restless(const char *name)
{
    static const char *names[] = { "ntpd", "mdnsd", "pd-dmesg-save" };

    for (size_t i = 0; i < sizeof(names) / sizeof(*names); i++)
        if (strcmp(name, names[i]) == 0)
            return true;
    return false;
}

// alles, was Personen gehört, und die unruhigen Dienste anhalten oder weiterlaufen lassen. pid_suspend statt SIGSTOP: Eltern und
// Terminals merken nichts, und wer sich selbst angehalten hat, bleibt es
static int people(int (*act)(int))
{
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL }, n = 0;
    struct kinfo_proc *all = NULL;
    size_t len = 0;

    if (sysctl(mib, 3, NULL, &len, NULL, 0) != 0 || (all = malloc(len += 64 * sizeof(*all))) == NULL)
        return 0;
    if (sysctl(mib, 3, all, &len, NULL, 0) == 0)
        for (size_t i = 0; i < len / sizeof(*all); i++) {
            const struct extern_proc *p = &all[i].kp_proc;

            if ((all[i].kp_eproc.e_ucred.cr_uid >= 500 || restless(p->p_comm)) && p->p_pid > 1 && p->p_stat != SZOMB &&
                act(p->p_pid) == 0)
                n++;
        }
    free(all);
    return n;
}

static void announce(int s)
{
    state = s;
    if (stateToken < 0 && notify_register_check("org.clokeos.powerstate", &stateToken) != 0)
        stateToken = -1;
    if (stateToken >= 0)
        notify_set_state(stateToken, s);
    notify_post("org.clokeos.powerstate");
}

static bool lock(void)
{
    if (!conf.password || !inSession() || access(LOCK_FILE, F_OK) == 0)
        return true;
    notify_post("org.clokeos.lock");
    for (int i = 0; i < 40 && access(LOCK_FILE, F_OK) != 0; i++)
        nap(.05);
    return access(LOCK_FILE, F_OK) == 0;
}

// Touchpads am I2C-Bus fragt der Kernel laufend ab. Im Schlaf und bei geschlossenem Deckel sollen sie selbst schlafen: Das spart
// Strom, und der Deckel drückt dann keine Bewegungen durch. Eine Tastatur am selben Bus bleibt wach, sie soll wecken können
static void touchpads(void)
{
    static int was = 0;
    int off = state == ASLEEP || lidClosed;
    io_iterator_t it;
    io_service_t s;

    if (off == was || IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("PDI2CHIDDevice"), &it) != KERN_SUCCESS)
        return;
    while ((s = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        CFTypeRef pairs = IORegistryEntryCreateCFProperty(s, CFSTR("DeviceUsagePairs"), NULL, 0);
        bool keys = false;

        for (CFIndex i = 0; pairs && CFGetTypeID(pairs) == CFArrayGetTypeID() && i < CFArrayGetCount(pairs); i++) {
            CFDictionaryRef d = CFArrayGetValueAtIndex(pairs, i);
            CFNumberRef page = CFGetTypeID(d) == CFDictionaryGetTypeID() ? CFDictionaryGetValue(d, CFSTR("DeviceUsagePage")) : NULL;
            CFNumberRef use = page ? CFDictionaryGetValue(d, CFSTR("DeviceUsage")) : NULL;
            int a = 0, b = 0;

            if (use && CFNumberGetValue(page, kCFNumberIntType, &a) && CFNumberGetValue(use, kCFNumberIntType, &b))
                keys |= a == 1 && (b == 6 || b == 7);
        }
        if (pairs) CFRelease(pairs);
        if (!keys && IORegistryEntrySetCFProperty(s, CFSTR("PDSuspended"), off ? kCFBooleanTrue : kCFBooleanFalse) != KERN_SUCCESS)
            say("ein Touchpad lässt sich nicht %s", off ? "schlafen legen" : "wecken");
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    was = off;
}

static void goDark(void)
{
    if (state != ON)
        return;
    writeFile(DARK_FILE, 1);
    notify_post("org.clokeos.shield");
    darkSince = now();
    announce(DARK);
    nap(.15);                   // das schwarze Bild soll noch hinaus
    panel(false);
    say("Bildschirm aus%s", panelOff ? "" : " (schwarz)");
}

static void goLight(void)
{
    if (panelOff)
        panel(true);
    unlink(DARK_FILE);
    notify_post("org.clokeos.shield");
    awakeSince = now();
    announce(ON);
    say("Bildschirm an nach %.0f s", awakeSince - darkSince);
}

static void goSleep(const char *why)
{
    int n;

    if (state == ASLEEP || media)
        return;
    say("Schlaf: %s", why);
    if (!lock())
        say("die Anmeldung sperrt nicht");
    if (state == ON)
        goDark();
    savedEPP = number("machdep.power.epp", -1);
    if (savedEPP >= 0)
        setNumber("machdep.power.epp", 255);
    announce(ASLEEP);           // cloke-netwatch hört auf, nach einem Netz zu suchen
    touchpads();
    run("/usr/sbin/wifiutil", "off", NULL);
    n = people(pid_suspend);
    setNumber("kern.pd_asleep", 1);     // die Treiber lassen ihre Reserveabfragen ruhen
    sync();
    say("%d Programme angehalten", n);
}

static void wake(const char *why)
{
    if (state == ASLEEP) {
        int n;

        setNumber("kern.pd_asleep", 0);
        n = people(pid_resume);
        if (savedEPP >= 0)
            preference();                       // die Stromquelle kann inzwischen eine andere sein
        say("Aufwachen: %s, %d Programme laufen weiter", why, n);
        goLight();
        touchpads();
        run("/usr/sbin/wifiutil", "on", NULL);     // das Netz sucht cloke-netwatch
    } else if (state == DARK) {
        goLight();
    }
}

static void powerButton(void)
{
    static double asked = -60;
    int what = conf.button >= 0 ? conf.button : battery ? BUTTON_SLEEP : BUTTON_OFF;

    if (state != ON) {
        wake("Ein/Aus-Taste");
    } else if (what == BUTTON_OFF && !media && inSession() && now() - asked > 8) {
        // die Menüleiste fragt nach und lässt sichern; ein zweiter Druck schaltet gleich aus
        asked = now();
        say("Ein/Aus-Taste: Rückfrage in der Sitzung");
        notify_post("org.clokeos.end.shutdown");
    } else if (media || what == BUTTON_OFF) {
        say("Ein/Aus-Taste: der Rechner schaltet aus");
        sync();
        reboot2(RB_HALT);
    } else if (what == BUTTON_SLEEP && now() - awakeSince > 1) {
        goSleep("Ein/Aus-Taste");
    }
}

static void lidMoved(bool open)
{
    lidClosed = !open;
    say("Deckel %s", open ? "auf" : "zu");
    if (open)
        wake("Deckel auf");
    else if (conf.lid == LID_SLEEP)
        goSleep("Deckel zu");
    else if (conf.lid == LID_DARK)
        goDark();
    touchpads();
}

// Tiefe Prozessorstufen: erst wenn ein Start sie zwei Minuten lang ausgehalten hat, gelten sie als gut. Bleibt der Rechner dabei
// stehen, findet der nächste Start die Probe unbeendet vor und nimmt die halbe Tiefe
static void processorStart(void)
{
    char names[128] = "";
    size_t len = sizeof(names);
    int have = 0, level, tried = readFile(TRY_FILE, -1);

    if (!conf.cstate || media || sysctlbyname("machdep.power.cstates", names, &len, NULL, 0) != 0 || names[0] == '\0')
        return;
    for (char *c = names; *c; c++)
        have += c == names || c[-1] == ' ';
    mkdir(STATE_DIR, 0755);
    level = readFile(GOOD_FILE, have);
    if (level > have)
        level = have;
    if (tried >= 0) {
        level = tried / 2;
        say("der letzte Start endete mit Prozessorstufe %d, jetzt %d", tried, level);
    }
    if (level <= 0) {
        writeFile(GOOD_FILE, 0);
        unlink(TRY_FILE);
        return;
    }
    if (readFile(GOOD_FILE, -1) != level) {
        writeFile(TRY_FILE, level);
        sync();
        bootGood = now() + 120;
    }
    setNumber("machdep.power.cstate", level);
    preference();
    say("Prozessorstufen %s, bis %d", names, level);
}

static void processorGood(void)
{
    writeFile(GOOD_FILE, number("machdep.power.cstate", 0));
    unlink(TRY_FILE);
    sync();
    bootGood = 0;
    say("Prozessorstufen laufen gut");
}

static double lastInput(void)
{
    uint64_t v = 0;

    if (inputToken < 0 && notify_register_check("org.puredarwin.hid.lastinput", &inputToken) != 0)
        inputToken = -1;
    return inputToken >= 0 && notify_get_state(inputToken, &v) == 0 ? v / 1e9 : 0;
}

// spielt gerade etwas Ton? Dann geht das Bild nicht von selbst aus (Filme, Musik). PDs CoreAudio nennt es am Ausgabegerät;
// dlopen, damit der Dienst auch ohne Ton startet
#include <dlfcn.h>
struct address { uint32_t selector, scope, element; };

static bool audioRuns(void)
{
    static OSStatus (*get)(uint32_t, const struct address *, uint32_t, const void *, uint32_t *, void *);
    static bool tried;
    struct address output = { 'dOut', 'glob', 0 }, running = { 'gone', 'glob', 0 };
    uint32_t device = 0, on = 0, size = sizeof(device);

    if (!tried) {
        void *h = dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY);

        tried = true;
        if (h != NULL)
            *(void **)&get = dlsym(h, "AudioObjectGetPropertyData");
    }
    if (get == NULL || get(1, &output, 0, NULL, &size, &device) != 0 || device == 0)
        return false;
    size = sizeof(on);
    return get(device, &running, 0, NULL, &size, &on) == 0 && on != 0;
}

// Lebt der Prozess noch, der die Datei angelegt hat? Ein Zombie zählt nicht, und eine später vergebene gleiche Nummer auch nicht
static bool alive(pid_t pid, time_t since)
{
    struct kinfo_proc p;
    size_t size = sizeof(p);

    if (sysctl((int[]){ CTL_KERN, KERN_PROC, KERN_PROC_PID, pid }, 4, &p, &size, NULL, 0) != 0)
        return true;    // nicht lesbar: lieber einmal zu lange wach
    return size == sizeof(p) && p.kp_proc.p_stat != SZOMB && p.kp_proc.p_starttime.tv_sec <= since + 2;
}

// Hält jemand den Rechner wach (clokeawake.h: caffeinate, Installationen, Filme aus Linux-Programmen)? 's' fragt nach allem,
// 'd' nur nach dem, was auch den Bildschirm braucht. show nennt alle, für "status"
static bool held(char kind, int show)
{
    DIR *dir = opendir(CLOKE_AWAKE_DIR);
    struct dirent *e;
    bool yes = false;

    if (dir == NULL)
        return false;
    while ((e = readdir(dir)) != NULL) {
        pid_t pid = atoi(e->d_name);
        char text[128];
        struct stat st;
        ssize_t n;
        int fd;

        if (pid <= 0)
            continue;
        if (fstatat(dirfd(dir), e->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0)
            continue;
        if (!alive(pid, st.st_mtime)) {
            unlinkat(dirfd(dir), e->d_name, 0);
            continue;
        }
        if ((fd = openat(dirfd(dir), e->d_name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)) < 0)
            continue;
        n = read(fd, text, sizeof(text) - 1);
        close(fd);
        if (n < 1)
            continue;
        text[n] = '\0';
        text[strcspn(text, "\n")] = '\0';
        if (show == 2)
            printf("%c\t%d\t%s\n", text[0], pid, n > 2 ? text + 2 : "");
        else if (show)
            printf("Wach gehalten%s von %d: %s\n", text[0] == 'd' ? " (auch der Bildschirm)" : "", pid, n > 2 ? text + 2 : "");
        yes |= text[0] == 'd' || (kind == 's' && text[0] == 's');
    }
    closedir(dir);
    return yes;
}

// was als Nächstes fällig ist: erledigen, was es schon ist, und die Wartezeit bis zum Rest nennen (Sekunden, 0 = keine)
static double due(void)
{
    double t = now(), next = 0, idle, input = lastInput();
    int dark = onBattery ? conf.displayBattery : conf.displayPower, sleepy = onBattery ? conf.sleepBattery : conf.sleepPower;

#define SOONER(x) do { double w = (x); if (w < .05) w = .05; if (next == 0 || w < next) next = w; } while (0)
    if (bootGood > 0) {
        if (t >= bootGood)
            processorGood();
        else
            SOONER(bootGood - t);
    }
    if (media)
        return next;
    if (input < awakeSince)
        input = awakeSince;
    idle = t - input;
    if (state == ON && dark > 0) {
        if (idle < dark) {
            SOONER(dark - idle);
        } else if (audioRuns() || held('d', false)) {
            SOONER(30);
        } else {
            goDark();
        }
    }
    if (state == DARK) {
        double was = now() - darkSince;

        if (conf.password && inSession() && access(LOCK_FILE, F_OK) != 0) {
            if (was >= conf.passwordDelay)
                lock();
            else
                SOONER(conf.passwordDelay - was);
        }
        if (sleepy > 0) {
            if (idle >= sleepy && !audioRuns() && !held('s', false))
                goSleep("lange keine Eingabe");
            else
                SOONER(idle >= sleepy ? 30 : sleepy - idle);
        }
    }
    return next;
}

// für die Einstellungen: was gilt, in den Einheiten der Datei
static void values(void)
{
    readConf();
    readBattery();
    printf("HAS_BATTERY=%d\nON_BATTERY=%d\nHAS_LID=%d\nHAS_EPP=%d\n", battery, onBattery, number("machdep.power.lid", -1) >= 0,
           number("machdep.power.epp", -1) >= 0);
    for (size_t i = 0; i < COUNT(options); i++)
        printf("%s=%d\n", options[i].name, options[i].time ? *options[i].value / 60 : *options[i].value);
}

static void status(void)
{
    char text[400] = "";
    size_t len = sizeof(text);
    uint64_t s = 0;
    int token;

    readConf();
    readBattery();
    if (notify_register_check("org.clokeos.powerstate", &token) == 0)
        notify_get_state(token, &s);
    printf("Zustand: %s\nStrom: %s\n", s == 2 ? "Schlaf" : s == 1 ? "dunkel" : "an",
           !battery ? "kein Akku" : onBattery ? "Akku" : "Netzteil");
    printf("Deckel: %d (0 zu, 1 auf, -1 keiner)\n", number("machdep.power.lid", -1));
    if (sysctlbyname("machdep.power.cstates", text, &len, NULL, 0) == 0)
        printf("Prozessorstufen: %s, erlaubt bis %d, epp %d\n", text[0] ? text : "nur HLT", number("machdep.power.cstate", 0),
               number("machdep.power.epp", -1));
    len = sizeof(text);
    if (sysctlbyname("machdep.power.residency", text, &len, NULL, 0) == 0)
        printf("Zähler: %s\n", text);
    if (audioRuns())
        printf("Wach gehalten von laufendem Ton\n");
    held('s', true);
    for (size_t i = 0; i < COUNT(options); i++)
        printf("%s=%d%s\n", options[i].name, *options[i].value, options[i].time && *options[i].value ? "s" : "");
}

// die Zähler vorher und nachher: welchen Anteil der Zeit das Paket in welcher Stufe war
static int measure(int seconds)
{
    char a[400], b[400], *sa, *sb;
    size_t la = sizeof(a), lb = sizeof(b);
    double tsc = 0;

    if (sysctlbyname("machdep.power.residency", a, &la, NULL, 0) != 0)
        return printf("dieser Kernel zählt nichts\n"), 1;
    sleep(seconds);
    sysctlbyname("machdep.power.residency", b, &lb, NULL, 0);
    for (char *x = strtok_r(a, " ", &sa), *y = strtok_r(b, " ", &sb); x && y; x = strtok_r(NULL, " ", &sa), y = strtok_r(NULL, " ", &sb)) {
        char *vx = strtok_r(NULL, " ", &sa), *vy = strtok_r(NULL, " ", &sb);
        double d;

        if (vx == NULL || vy == NULL)
            break;
        d = strtoull(vy, NULL, 10) - (double)strtoull(vx, NULL, 10);
        if (strcmp(x, "tsc") == 0)
            tsc = d;
        else
            printf("%s %.1f %%\n", x, tsc > 0 ? 100 * d / tsc : 0);
    }
    return 0;
}

int main(int argc, char **argv)
{
    int events = socket(PF_SYSTEM, SOCK_RAW, SYSPROTO_EVENT), notes = -1, sleepToken, confToken;
    struct kev_vendor_code vendor = {};
    bool filtered = false;
    double retry = 0;

    if (argc > 1 && strcmp(argv[1], "status") == 0)
        return status(), 0;
    if (argc > 1 && strcmp(argv[1], "get") == 0)
        return values(), 0;
    if (argc > 1 && strcmp(argv[1], "awake") == 0) {
        if (audioRuns())
            printf("d\t0\tAudio playback\n");
        held('s', 2);
        return 0;
    }
    if (argc > 2 && strcmp(argv[1], "set") == 0)
        return setOptions(argv + 2);
    if (argc > 1 && strcmp(argv[1], "sleep") == 0)
        return notify_post("org.clokeos.sleep") != 0;
    if (argc > 1 && strcmp(argv[1], "lock") == 0)
        return notify_post("org.clokeos.lock") != 0;
    if (argc > 2 && strcmp(argv[1], "lid") == 0)
        return setNumber("machdep.power.lid", atoi(argv[2]));
    if (argc > 2 && strcmp(argv[1], "idle") == 0)
        return measure(atoi(argv[2]));
    if (argc > 1 || geteuid() != 0)
        return fprintf(stderr, "cloke-powerd [status | get | awake | set NAME=Zahl … | sleep | lock | lid 0|1|-1 | idle <Sekunden>], als Dienst nur für root\n"), 64;

    openlog("cloke-powerd", LOG_PID, LOG_DAEMON);
    signal(SIGPIPE, SIG_IGN);
    media = access("/.pd-install-media", F_OK) == 0;
    readConf();
    readBattery();
    // nach einem Absturz des Dienstes: nichts bleibt angehalten oder dunkel
    people(pid_resume);
    setNumber("kern.pd_asleep", 0);
    if (access(DARK_FILE, F_OK) == 0) {
        panel(true);
        unlink(DARK_FILE);
        notify_post("org.clokeos.shield");
    }
    awakeSince = now();
    announce(ON);
    mkdir(CLOKE_AWAKE_DIR, 01777);
    chmod(CLOKE_AWAKE_DIR, 01777);
    processorStart();

    notify_register_file_descriptor("org.clokeos.wake", &notes, 0, &wakeToken);
    notify_register_file_descriptor("org.clokeos.sleep", &notes, 1 /* NOTIFY_REUSE */, &sleepToken);
    notify_register_file_descriptor("org.clokeos.power", &notes, 1, &confToken);
    strlcpy(vendor.vendor_string, "org.puredarwin.acpi", sizeof(vendor.vendor_string));

    if (pipe(ring) == 0) {
        pthread_t thread;

        fcntl(ring[0], F_SETFD, FD_CLOEXEC);
        fcntl(ring[1], F_SETFD, FD_CLOEXEC);
        pthread_create(&thread, NULL, watchSources, NULL);
    }

    for (;;) {
        double wait = due();
        struct timeval tv;
        fd_set r;
        int last = events > notes ? events : notes;

        // den Hersteller kennt der Kernel erst, wenn ACPI läuft, ein paar Sekunden nach dem Start
        if (!filtered && events >= 0) {
            struct kev_request filter = { 0, 1, 1 };

            if (ioctl(events, SIOCGKEVVENDOR, &vendor) == 0) {
                filter.vendor_code = vendor.vendor_code;
                filtered = ioctl(events, SIOCSKEVFILT, &filter) == 0;
                say("hört auf Taste und Deckel%s", battery ? ", Akku vorhanden" : "");
            } else if (retry < 120) {
                retry++;
                if (wait == 0 || wait > 1)
                    wait = 1;
            }
        }
        FD_ZERO(&r);
        if (filtered)
            FD_SET(events, &r);
        if (notes >= 0)
            FD_SET(notes, &r);
        if (ring[0] >= 0)
            FD_SET(ring[0], &r);
        if (ring[0] > last)
            last = ring[0];
        tv.tv_sec = (time_t)wait;
        tv.tv_usec = (suseconds_t)((wait - (time_t)wait) * 1e6);
        if (select(last + 1, &r, NULL, NULL, wait > 0 ? &tv : NULL) <= 0) {
            readBattery();
            continue;
        }
        if (ring[0] >= 0 && FD_ISSET(ring[0], &r)) {
            bool was = onBattery;
            char drain[64];

            read(ring[0], drain, sizeof(drain));
            readBattery();
            if (was != onBattery) {
                say(onBattery ? "Strom vom Akku" : "Strom vom Netzteil");
                if (state == ON)
                    awakeSince = now();     // die Zeiten der anderen Stromquelle beginnen neu
                if (state != ASLEEP)
                    preference();
            }
        }
        if (filtered && FD_ISSET(events, &r)) {
            uint8_t buf[1024];
            ssize_t n = read(events, buf, sizeof(buf));
            struct kern_event_msg *ev = (struct kern_event_msg *)buf;

            readBattery();
            // ein Ereignis ohne Daten ist kürzer als die Struktur
            if (n >= (ssize_t)KEV_MSG_HEADER_SIZE && ev->vendor_code == vendor.vendor_code) {
                if (ev->event_code == 1)
                    powerButton();
                else if (ev->event_code == 2 && n >= (ssize_t)(KEV_MSG_HEADER_SIZE + sizeof(uint32_t)))
                    lidMoved(ev->event_data[0] != 0);
            }
        }
        if (notes >= 0 && FD_ISSET(notes, &r)) {
            uint32_t token = 0;
            uint64_t kind = 1;

            if (read(notes, &token, sizeof(token)) != sizeof(token))
                continue;
            token = ntohl(token);
            if (token == (uint32_t)wakeToken) {
                notify_get_state(wakeToken, &kind);
                // mit zugeklapptem Deckel weckt nichts, im Schlaf nur eine Taste, sonst jede Eingabe
                if (!(lidClosed && conf.lid != LID_NOTHING) && (state == DARK || kind == 1))
                    wake("Eingabe");
            } else if (token == (uint32_t)sleepToken) {
                goSleep("verlangt");
            } else if (token == (uint32_t)confToken) {
                readConf();
                readBattery();
                if (!conf.cstate)
                    setNumber("machdep.power.cstate", 0);
                if (state != ASLEEP)
                    preference();
            }
        }
    }
}
