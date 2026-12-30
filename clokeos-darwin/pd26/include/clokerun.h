/* Programm laufen lassen und dessen Ausgabe lesen, ohne NSTask: -[NSTask waitUntilExit] kehrt auf PureDarwin 26.5
 * arm64 nie zurück (das Dock öffnete deshalb nichts, siehe clokemacapp.h). Hier posix_spawn, Pipe und waitpid.
 *
 *   int rc = ClokeRunTool(@"/usr/bin/cloke", @[ @"list" ], YES, &out);   // YES: auch stderr in die Ausgabe
 *   int rc = ClokeRunToolReading(tool, args, NO, ^(const char *bytes, size_t length) { … });   // Ausgabe, sobald sie kommt
 *
 * Liefert den Rückgabewert des Programms, 127 wenn es nicht startet, -1 wenn waitpid scheitert.
 * Header-only, ARC oder MRC. */
#pragma once
#import <Foundation/Foundation.h>
#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/wait.h>
#include <unistd.h>
#include "clokespawn.h"

static inline int ClokeRunToolReading(NSString *tool, NSArray<NSString *> *args, BOOL withStderr, void (^piece)(const char *bytes, size_t length))
{
    int fd[2];
    if (pipe(fd) != 0) return -1;
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    // Nur 0, 1 und 2 gehen an das Programm. Sonst erbte ein zweites, gleichzeitig gestartetes das Schreibende dieser Röhre, und das
    // Lesen unten endete erst mit ihm (App Store: „Laden…“, bis das Auffrischen der Kataloge fertig war)
    ClokeSpawnAttr(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_adddup2(&fa, fd[1], 1);
    if (withStderr) posix_spawn_file_actions_adddup2(&fa, fd[1], 2);
    else posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addclose(&fa, fd[0]);
    posix_spawn_file_actions_addclose(&fa, fd[1]);
    const char *argv[64];
    int n = 0;
    argv[n++] = tool.UTF8String;
    for (NSString *a in args) if (n < 62) argv[n++] = a.UTF8String;
    argv[n] = NULL;
    pid_t pid;
    int err = posix_spawn(&pid, tool.UTF8String, &fa, &at, (char *const *)argv, *_NSGetEnviron());
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    close(fd[1]);
    if (err != 0) { close(fd[0]); return 127; }
    char buf[4096];
    ssize_t r;
    while ((r = read(fd[0], buf, sizeof buf)) > 0 || (r < 0 && errno == EINTR))
        if (r > 0) piece(buf, (size_t)r);
    close(fd[0]);
    int st = 0;
    pid_t w;
    while ((w = waitpid(pid, &st, 0)) < 0 && errno == EINTR) {}
    return w == pid && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

static inline int ClokeRunTool(NSString *tool, NSArray<NSString *> *args, BOOL withStderr, NSData **output)
{
    NSMutableData *d = [NSMutableData data];
    int rc = ClokeRunToolReading(tool, args, withStderr, ^(const char *bytes, size_t length) { [d appendBytes:bytes length:length]; });
    if (output) *output = rc == 127 && d.length == 0 ? nil : d;
    return rc;
}
