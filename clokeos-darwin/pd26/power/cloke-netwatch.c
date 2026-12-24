// cloke-netwatch: kümmert sich um das Netz, sobald sich etwas ändert, statt alle paar Sekunden nachzusehen
//
// PureDarwin startet dafür alle 10 s ein Skript (pd-net-hotplug: Adapter einschalten, Adresse holen) und alle 30 s
// "wifiutil autojoin". Beides hält einen Rechner wach, der nichts tut. Hier meldet der Kernel, wenn ein Adapter kommt oder eine
// Verbindung steht oder abreißt; nur solange ein WLAN-Gerät ohne Verbindung ist, wird weiter alle 30 s ein bekanntes Netz gesucht.
// Im Schlaf (cloke-powerd, org.clokeos.powerstate = 2) ruht der Dienst, beim Aufwachen sieht er gleich nach.

#include "pdwifi.h"

#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/kern_event.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <net/if.h>
#include <time.h>
#include <unistd.h>

#ifndef KEV_DL_SUBCLASS
#define KEV_DL_SUBCLASS 2
#endif
enum { IF_ATTACHED = 9, IF_DETACHED = 11, LINK_OFF = 12, LINK_ON = 13 };   // KEV_DL_* aus net/net_kev.h
enum { WIFI_RUNNING = 4 };                                                // APPLE80211_S_RUN

#define SAFETY 600      // so oft (s) wird auch ohne Meldung nachgesehen

uint32_t notify_register_file_descriptor(const char *name, int *notify_fd, int flags, int *out_token);
uint32_t notify_get_state(int token, uint64_t *state);
extern char **environ;

static double now(void)
{
    struct timespec t;

    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static pid_t start(const char *program, const char *arg)
{
    char *argv[] = { (char *)program, (char *)arg, NULL };
    posix_spawnattr_t a;
    pid_t pid = 0;

    posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_t f;
    posix_spawn_file_actions_init(&f);
    posix_spawn_file_actions_addopen(&f, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&f, 2, 1);
    posix_spawn_file_actions_adddup2(&f, 2, 2);
    if (posix_spawn(&pid, program, &f, &a, argv, environ) != 0)
        pid = 0;
    posix_spawn_file_actions_destroy(&f);
    posix_spawnattr_destroy(&a);
    return pid;
}

int main(void)
{
    int events = socket(PF_SYSTEM, SOCK_RAW, SYSPROTO_EVENT), notes = -1, token = -1, tries = 0;
    struct kev_request filter = { KEV_VENDOR_APPLE, KEV_NETWORK_CLASS, KEV_DL_SUBCLASS };
    double next = now();        // der erste Durchgang gleich beim Start
    pid_t joining = 0;
    bool asleep = false;

    if (events >= 0 && ioctl(events, SIOCSKEVFILT, &filter) != 0) {
        close(events);
        events = -1;
    }
    notify_register_file_descriptor("org.clokeos.powerstate", &notes, 0, &token);
    fprintf(stderr, "cloke-netwatch: %s\n", events >= 0 ? "wartet auf Meldungen des Kernels" : "der Kernel meldet nichts, sieht alle 10 s nach");

    for (;;) {
        double wait = asleep ? 0 : next - now();
        struct timeval tv = { 0, 20000 };
        fd_set r;

        FD_ZERO(&r);
        if (events >= 0)
            FD_SET(events, &r);
        if (notes >= 0)
            FD_SET(notes, &r);
        if (wait > .02) {
            tv.tv_sec = (time_t)wait;
            tv.tv_usec = (suseconds_t)((wait - (time_t)wait) * 1e6);
        }
        if (select((events > notes ? events : notes) + 1, &r, NULL, NULL, asleep ? NULL : &tv) > 0) {
            if (notes >= 0 && FD_ISSET(notes, &r)) {
                uint32_t t;
                uint64_t s = 0;

                read(notes, &t, sizeof(t));
                notify_get_state(token, &s);
                if (asleep && s != 2) {     // aufgewacht: das WLAN kommt gerade erst wieder
                    tries = 0;
                    next = now() + 1;
                }
                asleep = s == 2;
            }
            if (events >= 0 && FD_ISSET(events, &r)) {
                char buf[1024];
                ssize_t n = read(events, buf, sizeof(buf));
                const struct kern_event_msg *m = (const struct kern_event_msg *)buf;

                if (n >= (ssize_t)KEV_MSG_HEADER_SIZE &&
                    (m->event_code == IF_ATTACHED || m->event_code == IF_DETACHED || m->event_code == LINK_OFF || m->event_code == LINK_ON)) {
                    // mehrere Meldungen kurz nacheinander ergeben einen Durchgang
                    if (next > now() + .7)
                        next = now() + .7;
                    tries = 0;
                }
            }
            continue;
        }
        if (asleep || now() < next)
            continue;

        pid_t pass = start("/usr/libexec/pd-net-hotplug", NULL);
        while (pass > 0 && waitpid(pass, NULL, 0) < 0 && errno == EINTR)
            ;
        next = now() + (events >= 0 ? SAFETY : 10);
        if (joining > 0 && waitpid(joining, NULL, WNOHANG) != 0)
            joining = 0;
        if (pdwifi_interface() != NULL && pdwifi_power() == 1 && pdwifi_state() != WIFI_RUNNING) {
            if (joining == 0)
                joining = start("/usr/sbin/wifiutil", "autojoin");
            // gleich nach dem Start oder Aufwachen öfter, danach wie bei PureDarwin alle 30 s
            next = now() + (tries++ < 5 ? 5 : 30);
        }
    }
}
