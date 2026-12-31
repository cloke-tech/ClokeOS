/* Attribute für posix_spawn, mit denen ClokeOS-Programme andere starten.
 *
 * Threads aus libdispatch haben fast alle Signale gesperrt, und ein Programm, das von dort aus gestartet wird, erbt die Sperre:
 * kill und "Abbrechen" bleiben dann ohne Wirkung. Der Start mit leerer Maske macht es unabhängig davon, wer es startet.
 *
 *   posix_spawnattr_t at;
 *   ClokeSpawnAttr(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);      // oder 0
 *   posix_spawn(&pid, …, &at, …);
 *   posix_spawnattr_destroy(&at);
 *
 * Mit POSIX_SPAWN_CLOEXEC_DEFAULT bekommt das Programm nur, was die Dateiaktionen nennen. Ohne 0, 1 und 2 erhielte seine Leitung
 * zum Compositor eine dieser Nummern, und die erste Zeile von NSLog ginge hinein: der Compositor trennt es dann. Wer nichts umleitet:
 *
 *   posix_spawn_file_actions_t fa;
 *   ClokeSpawnFiles(&fa);
 *   posix_spawn(&pid, …, &fa, &at, …);
 *   posix_spawn_file_actions_destroy(&fa);
 *
 * Header-only, C oder Objective-C. */
#pragma once
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>

static inline void ClokeSpawnAttr(posix_spawnattr_t *at, int flags)
{
    sigset_t none;

    sigemptyset(&none);
    posix_spawnattr_init(at);
    posix_spawnattr_setsigmask(at, &none);
    posix_spawnattr_setflags(at, (short)(flags | POSIX_SPAWN_SETSIGMASK));
}

// Eingabe leer, Ausgabe und Fehlerausgabe wie beim Aufrufer
static inline void ClokeSpawnFiles(posix_spawn_file_actions_t *fa)
{
    posix_spawn_file_actions_init(fa);
    posix_spawn_file_actions_addopen(fa, 0, "/dev/null", O_RDONLY, 0);
    for (int i = 1; i < 3; i++) {
        if (fcntl(i, F_GETFD) < 0)
            posix_spawn_file_actions_addopen(fa, i, "/dev/null", O_WRONLY, 0);
        else
            posix_spawn_file_actions_adddup2(fa, i, i);
    }
}
