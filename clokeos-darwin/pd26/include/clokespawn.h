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
 * Header-only, C oder Objective-C. */
#pragma once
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
