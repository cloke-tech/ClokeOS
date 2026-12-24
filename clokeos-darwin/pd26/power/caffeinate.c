// caffeinate: den Rechner wach halten, Aufruf wie unter macOS
//   caffeinate [-dimsu] [-t Sekunden] [-w pid] [befehl [argumente …]]
//   -d  der Bildschirm bleibt an    -i, -s, -m  der Rechner schläft nicht von selbst ein (ohne Angabe -i)
//   -u  als hätte jemand eine Taste gedrückt: der Bildschirm geht an, ohne -t für 5 Sekunden
#include "clokeawake.h"

#include <errno.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/wait.h>
#include <time.h>

uint32_t notify_register_check(const char *name, int *token);
uint32_t notify_set_state(int token, uint64_t state);
uint32_t notify_post(const char *name);

static char hold[128];
static volatile pid_t child;

static void ended(int sig)
{
    if (hold[0])
        unlink(hold);
    if (child > 0)
        kill(child, sig);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void active(void)
{
    struct timespec t;
    int token;

    clock_gettime(CLOCK_UPTIME_RAW, &t);
    if (notify_register_check("org.puredarwin.hid.lastinput", &token) == 0)
        notify_set_state(token, (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec);
    if (notify_register_check("org.clokeos.wake", &token) == 0)
        notify_set_state(token, 2);     // wie eine Mausbewegung: weckt den Bildschirm, nicht den schlafenden Rechner
    notify_post("org.clokeos.wake");
}

int main(int argc, char **argv)
{
    bool display = false, user = false;
    double seconds = 0;
    pid_t wait = 0;
    int c, status = 0;

    while ((c = getopt(argc, argv, "+dimsut:w:")) != -1) {
        switch (c) {
        case 'd': display = true; break;
        case 'i': case 'm': case 's': break;
        case 'u': user = display = true; break;
        case 't': seconds = atof(optarg); break;
        case 'w': wait = (pid_t)atoi(optarg); break;
        default:
            fprintf(stderr, "usage: caffeinate [-disu] [-t timeout] [-w pid] [command arguments...]\n");
            return 64;
        }
    }
    argv += optind;
    if (user) {
        active();
        if (seconds <= 0 && wait == 0 && argv[0] == NULL)
            seconds = 5;
    }
    signal(SIGINT, ended);
    signal(SIGTERM, ended);
    signal(SIGHUP, ended);
    if (cloke_awake_hold(hold, sizeof(hold), display ? 'd' : 's', argv[0] ? argv[0] : "caffeinate") != 0)
        fprintf(stderr, "caffeinate: %s: %s\n", CLOKE_AWAKE_DIR, strerror(errno));

    if (argv[0] != NULL) {
        child = fork();
        if (child == 0) {
            signal(SIGINT, SIG_DFL);
            signal(SIGTERM, SIG_DFL);
            signal(SIGHUP, SIG_DFL);
            execvp(argv[0], argv);
            fprintf(stderr, "caffeinate: %s: %s\n", argv[0], strerror(errno));
            _exit(errno == ENOENT ? 127 : 126);
        }
        while (waitpid(child, &status, 0) < 0 && errno == EINTR)
            ;
        child = 0;
        status = WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
    } else {
        struct timespec limit = { (time_t)seconds, (long)((seconds - (time_t)seconds) * 1e9) };
        struct kevent ev;
        int q = kqueue();

        // ohne -t und -w bis zum Abbruch
        if (wait > 0) {
            EV_SET(&ev, wait, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
            if (kevent(q, &ev, 1, NULL, 0, NULL) != 0)
                wait = -1;      // schon beendet
        }
        if (wait >= 0)
            kevent(q, NULL, 0, &ev, 1, seconds > 0 ? &limit : NULL);
    }
    cloke_awake_release(hold);
    return status;
}
