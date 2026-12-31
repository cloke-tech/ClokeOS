// clpipe.h - ClokeOS: einen Rechenprozess starten und über zwei Leitungen mit ihm sprechen (Vorschaubilder, geöffnete Dokumente)
#ifndef CLPIPE_H
#define CLPIPE_H
#include "../include/clokespawn.h"
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

typedef struct { pid_t pid; int to; FILE *from; } cl_pipe;

// eigene Umgebung: Mac-Programme laufen mit den Mac-Frameworks, die Rechenprozesse nicht
static inline char **cl_plain_env(void)
{
	int n = 0, k = 0;

	while (environ[n])
		n++;
	char **env = calloc((size_t)n + 1, sizeof *env);
	for (int i = 0; env && i < n; i++)
		if (strncmp(environ[i], "DYLD_", 5))
			env[k++] = environ[i];
	return env;
}
static inline bool cl_pipe_open(cl_pipe *p, const char *const argv[])
{
	int in[2], out[2], r = -1;
	posix_spawn_file_actions_t fa;
	posix_spawnattr_t at;
	char **env = cl_plain_env();

	if (!env || pipe(in)) {
		free(env);
		return false;
	}
	if (pipe(out)) {
		close(in[0]);
		close(in[1]);
		free(env);
		return false;
	}
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, in[0], 0);
	posix_spawn_file_actions_adddup2(&fa, out[1], 1);
	posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
	ClokeSpawnAttr(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);
	r = posix_spawn(&p->pid, argv[0], &fa, &at, (char *const *)argv, env);
	posix_spawnattr_destroy(&at);
	posix_spawn_file_actions_destroy(&fa);
	free(env);
	close(in[0]);
	close(out[1]);
	if (r) {
		close(in[1]);
		close(out[0]);
		p->pid = 0;
		return false;
	}
	fcntl(in[1], F_SETFD, FD_CLOEXEC);
	fcntl(out[0], F_SETFD, FD_CLOEXEC);
	fcntl(in[1], F_SETNOSIGPIPE, 1);        // ein gestorbener Rechenprozess darf den Aufrufer nicht mitnehmen
	p->to = in[1];
	p->from = fdopen(out[0], "r");
	return p->from != NULL;
}
static inline void cl_pipe_close(cl_pipe *p)
{
	int st;

	if (!p->pid)
		return;
	close(p->to);
	if (p->from)
		fclose(p->from);
	p->from = NULL;
	kill(p->pid, SIGTERM);
	while (waitpid(p->pid, &st, 0) < 0 && errno == EINTR)
		;
	p->pid = 0;
}
#endif
