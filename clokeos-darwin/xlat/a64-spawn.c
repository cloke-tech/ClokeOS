// Regressionstest für a64run: ein arm64-Programm startet ein arm64-Programm (sich selbst) mit posix_spawn und fork/execv.
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
int main(int argc, char **argv) {
	if (argc > 1) { struct utsname u; uname(&u); printf("kind %s %s\n", argv[1], u.machine); fflush(stdout); return 7; }
	int bad = 0;
	for (int i = 0; i < 2; i++) {
		int p[2], st = 0; pid_t pid = -1; char buf[100] = {0}, *av[] = {argv[0], i ? "exec" : "spawn", 0}; pipe(p);
		if (i) { pid = fork(); if (!pid) { dup2(p[1], 1); close(p[0]); close(p[1]); execv(argv[0], av); _exit(127); } }
		else {
			posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
			posix_spawn_file_actions_adddup2(&fa, p[1], 1); posix_spawn_file_actions_addclose(&fa, p[0]); posix_spawn_file_actions_addclose(&fa, p[1]);
			if (posix_spawn(&pid, argv[0], &fa, 0, av, environ)) { printf("posix_spawn scheitert\n"); bad++; }
		}
		close(p[1]); size_t n = 0; ssize_t r; while (n < 99 && (r = read(p[0], buf + n, 99 - n)) > 0) n += r;
		close(p[0]); waitpid(pid, &st, 0);
		if (!WIFEXITED(st) || WEXITSTATUS(st) != 7 || strcmp(buf, i ? "kind exec arm64\n" : "kind spawn arm64\n")) { printf("FEHLER %s: Status %x, Ausgabe %s\n", av[1], st, buf); bad++; }
	}
	printf("a64-spawn: %s\n", bad ? "FEHLER" : "ok");
	return bad;
}
