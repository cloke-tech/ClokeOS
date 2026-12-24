// vfork-Kind mit eigenem Stapel, das vor execve alles ab Kennung 3 schließt (Swifts Subprocess, glibcs posix_spawn): die Dateien des
// Elternprozesses müssen offen bleiben, das Kind darf keine erben. Als PIE übersetzen (arm64 lädt nichts
// unter 4 GiB): auf dem Mac clang --target=<arch>-linux-musl -static-pie mit Alpines musl-dev, im x86_64-Gast geht auch tcc.
#define _GNU_SOURCE
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static int out;
static int child(void *mode)
{
	dup2(out, 1);
	if (*(char *)mode == 'i') { fcntl(out, F_SETFD, 0); close(out); }   // erst vererben, dann doch schließen
	if (syscall(436, 3, ~0U, 0)) _exit(9);
	char *a[] = {"sh", "-c", "n=0; for f in 3 4 5 6 7 8 9; do (: >&$f) 2>/dev/null && n=$((n+1)); done; echo $n", NULL}, *e[] = {"PATH=/bin", NULL};
	execve("/bin/sh", a, e);
	_exit(8);
}

int main(void)
{
	char *modes[] = {"r", "i"};
	int bad = 0;
	for (int m = 0; m < 2; m++) {
		int p[2], st, f = open("/etc/passwd", O_RDONLY), g = open("/etc/passwd", O_RDONLY | O_CLOEXEC), ep = epoll_create1(0);
		pipe2(p, O_CLOEXEC);
		out = p[1];
		char *stack = malloc(65536), b[16] = "";
		pid_t pid = clone(child, stack + 65536, CLONE_VM | CLONE_VFORK | SIGCHLD, modes[m]);
		if (pid < 0) { perror("clone"); return 1; }
		waitpid(pid, &st, 0);
		int open_ok = fcntl(f, F_GETFD) == 0 && fcntl(g, F_GETFD) == FD_CLOEXEC && fcntl(ep, F_GETFD) >= 0 && fcntl(p[0], F_GETFD) >= 0 && fcntl(p[1], F_GETFD) >= 0;
		close(p[1]);
		read(p[0], b, 15);
		int ok = WIFEXITED(st) && WEXITSTATUS(st) == 0 && open_ok && !strcmp(b, "0\n");
		printf("%s vfork + close_range (%s): Status %x, Elternprozess %s, vom Kind geerbt: %s", ok ? "ok    " : "FEHLER", modes[m], st, open_ok ? "behält alles" : "verlor Dateien", *b ? b : "?\n");
		bad += !ok;
		close(p[0]); close(f); close(g); close(ep);
	}
	return bad;
}
