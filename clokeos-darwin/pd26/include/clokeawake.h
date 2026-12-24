// clokeawake.h: den Rechner wach halten, solange etwas läuft (Film, Installation, Aktualisierung)
//
// Je Grund eine Datei /var/run/clokeos-awake/<pid>-<nr>, erstes Zeichen "d" (auch der Bildschirm bleibt an) oder "s" (nur der
// Rechner schläft nicht ein), dahinter der Grund. cloke-powerd liest sie, bevor er abdunkelt oder schlafen geht; Dateien beendeter
// Prozesse räumt er weg. Zuklappen und der Menüpunkt "Schlafen" gelten trotzdem, wie auf dem Mac.
#pragma once
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

#define CLOKE_AWAKE_DIR "/var/run/clokeos-awake"

// path nimmt den Namen der Datei auf, für cloke_awake_release; 0 = hält wach
static inline int cloke_awake_hold(char *path, size_t size, char kind, const char *why)
{
    static unsigned number;
    int fd;

    snprintf(path, size, CLOKE_AWAKE_DIR "/%d-%u", (int)getpid(), ++number);
    fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0) {
        path[0] = '\0';
        return -1;
    }
    dprintf(fd, "%c %s\n", kind, why);
    close(fd);
    return 0;
}

static inline void cloke_awake_release(char *path)
{
    if (path[0])
        unlink(path);
    path[0] = '\0';
}
