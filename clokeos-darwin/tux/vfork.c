// tux – vfork-Kinder: clone(CLONE_VM|CLONE_VFORK) ohne CLONE_THREAD, wie es musls posix_spawn, glib und Firefox benutzen.
//
// Unter Linux läuft das Kind im Speicher des Elternprozesses, bis es execve oder _exit aufruft; der Elternprozess wartet
// so lange. Ein echtes fork() (eigener Speicher) bricht das: Schreibvorgänge des Kindes (Fehlernummer, Zustand von
// Sperren) sieht der Elternprozess nie, Firefox hing oder stürzte ab. Darum läuft das Kind hier als Thread im selben
// Prozess. Was es an Dateideskriptoren ändert (dup2, close, Rechte), betrifft unter Linux nur seine eigene Tabelle:
// das wird als posix_spawn-Aktion gesammelt statt ausgeführt. execve startet dann tux über posix_spawn, _exit einen
// Prozess, der sofort mit dem Code endet (damit wait4 des Elternprozesses etwas findet).
#include "tux.h"
#include "nr.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <unistd.h>

extern char **environ;

#define MAXFD 1024
#define MAXACT 2048
struct tux_vfork {
	pthread_mutex_t m;
	pthread_cond_t c;
	int done;
	long pid;                         // Ergebnis für den Elternprozess (Prozessnummer oder -errno)
	struct { char op; int a, b; } act[MAXACT];   // 'c' close(a), 'd' dup2(a, b), 'i' a vererben; in dieser Reihenfolge
	int nact;
	sigset_t def;                     // Signale, die das Kind auf SIG_DFL gesetzt hat
	short flags;                      // POSIX_SPAWN_SETSID / SETPGROUP
	pid_t pgrp;
	int opened[MAXFD], nopened;       // vom Kind wirklich geöffnet (im gemeinsamen Prozess): danach im Elternprozess schließen
	int closed[MAXFD], nclosed;       // in der Sicht des Kindes geschlossen
	char cwd[PATH_MAX];
	void *altstack;                   // Signalstapel des Kind-Threads               // Arbeitsordner des Elternprozesses (chdir des Kindes wird danach zurückgenommen)
};

__thread struct tux_vfork *tux_pending_vf;

uint64_t tux_cur_tls(void)
{
#ifdef TUX_X86_64
	return tux_cur()->ldt_cur;
#else
	return tux_get_tp();
#endif
}

static int in(const int *a, int n, int fd)
{
	for (int i = 0; i < n; i++) if (a[i] == fd) return i;
	return -1;
}

static int is_kq(int fd)
{
	struct kevent k;
	struct timespec null = {0, 0};
	return kevent(fd, NULL, 0, &k, 0, &null) == 0;
}

static void act(struct tux_vfork *vf, char op, int a, int b)
{
	if (vf->nact == MAXACT) return;
	vf->act[vf->nact].op = op;
	vf->act[vf->nact].a = a;
	vf->act[vf->nact++].b = b;
}

// Ist fd aus Sicht des Kindes offen? Ein dup2 des Kindes steht nur als Aktion da, in der gemeinsamen Tabelle fehlt das Ziel
static int child_has(struct tux_vfork *vf, int fd)
{
	if (in(vf->closed, vf->nclosed, fd) >= 0) return 0;
	for (int k = 0; k < vf->nact; k++) if (vf->act[k].op == 'd' && vf->act[k].b == fd) return 1;
	return fcntl(fd, F_GETFD) >= 0;
}

static void child_close(struct tux_vfork *vf, int fd)
{
	act(vf, 'c', fd, 0);
	if (vf->nclosed < MAXFD) vf->closed[vf->nclosed++] = fd;
}

// Aktionen für posix_spawn. Ein close auf eine ungültige Kennung ließe den ganzen Aufruf mit EBADF scheitern. Darum fällt es weg,
// wenn der Kern sie ohnehin schließt (O_CLOEXEC), niemand sie erbt (kqueue, also epoll) oder ein anderer Thread des
// Elternprozesses sie inzwischen geschlossen hat (unter Linux hat das Kind eine eigene Tabelle).
static void build_actions(struct tux_vfork *vf, posix_spawn_file_actions_t *fa)
{
	posix_spawn_file_actions_init(fa);
	for (int i = 0; i < vf->nact; i++) {
		int a = vf->act[i].a, target = 0;
		for (int k = 0; k < i; k++) if (vf->act[k].op == 'd' && vf->act[k].b == a) target = 1;
		int kept = 0;   // vorher vererbt gemacht: O_CLOEXEC schließt es dann nicht mehr
		for (int k = 0; k < i; k++) if (vf->act[k].op == 'i' && vf->act[k].a == a) kept = 1;
		if (vf->act[i].op == 'd') { posix_spawn_file_actions_adddup2(fa, a, vf->act[i].b); continue; }
		int o = target ? 0 : fcntl(a, F_GETFD);
		if (o < 0) continue;
		if (vf->act[i].op == 'i') posix_spawn_file_actions_addinherit_np(fa, a);
		else if (target || ((kept || !(o & FD_CLOEXEC)) && !is_kq(a))) posix_spawn_file_actions_addclose(fa, a);
	}
}

static void forget(int *a, int *n, int fd)
{
	int i = in(a, *n, fd);
	if (i >= 0) a[i] = a[--*n];
}

long tux_vfork_clone(tux_regs *r, unsigned long fl, uint64_t stack, uint64_t ptid)
{
	struct tux_vfork *vf = calloc(1, sizeof *vf);
	pthread_mutex_init(&vf->m, NULL);
	pthread_cond_init(&vf->c, NULL);
	sigemptyset(&vf->def);
	strlcpy(vf->cwd, tux_cwd, sizeof vf->cwd);
	// Kind als Thread mit dem Thread-Zeiger des Elternprozesses (ohne CLONE_SETTLS gilt unter Linux derselbe)
	tux_pending_vf = vf;
	long tid = tux_thread_spawn(r, 0x80000, stack, 0, 0, tux_cur_tls());
	tux_pending_vf = NULL;
	if (tid < 0) {
		free(vf);
		return tid;
	}
	pthread_mutex_lock(&vf->m);
	while (!vf->done) pthread_cond_wait(&vf->c, &vf->m);
	pthread_mutex_unlock(&vf->m);
	long pid = vf->pid;
	if (tux_trace) fprintf(stderr, "tux[%d]: vfork-Elternteil weiter, pid %ld\n", getpid(), pid);
	for (int i = 0; i < vf->nopened; i++) close(vf->opened[i]);
	strlcpy(tux_cwd, vf->cwd, sizeof tux_cwd);
	free(vf->altstack);
	free(vf);
	if (pid > 0 && (fl & 0x100000) && ptid) *(int *)ptid = (int)pid;   // CLONE_PARENT_SETTID
	return pid;
}

// Der Stapel des Kindes ist bei musl nur ein Puffer von ~5 KiB im Rahmen des Elternthreads. tux' Handler liefe dort
// hinaus und zerstörte den wartenden Elternthread: darum läuft SIGTRAP in diesem Thread auf einem eigenen Stapel.
#define ALTSZ (512 << 10)
void tux_vfork_altstack(tux_thr *t)
{
	t->vf->altstack = malloc(ALTSZ);
	stack_t ss = {.ss_sp = t->vf->altstack, .ss_size = ALTSZ, .ss_flags = 0};
	sigaltstack(&ss, NULL);
}

// Ende des Kind-Threads (thread_finish in thr.c, schon auf dem Stapel des pthreads): Elternprozess weiterlaufen lassen
void tux_vfork_end(tux_thr *t)
{
	struct tux_vfork *vf = t->vf;
	t->vf = NULL;
	stack_t ss = {.ss_flags = SS_DISABLE};
	sigaltstack(&ss, NULL);   // läuft schon auf dem pthread-Stapel
	pthread_mutex_lock(&vf->m);
	vf->done = 1;
	pthread_cond_signal(&vf->c);
	pthread_mutex_unlock(&vf->m);
}

static void child_done(struct tux_vfork *vf, long pid) __attribute__((noreturn));
static void child_done(struct tux_vfork *vf, long pid)
{
	vf->pid = pid;
	tux_thread_exit(0);   // nicht der letzte Thread: endet nur dieser, thread_finish ruft tux_vfork_end
}

static long spawn_exec(struct tux_vfork *vf, const char *path, char **argv, char **envp)
{
	char canon[PATH_MAX], *nargv[1040];
	long e = tux_exec_argv(path, argv, nargv, 1040, canon);
	if (e < 0) return e;
	posix_spawnattr_t at;
	posix_spawnattr_init(&at);
	sigset_t mask;
	pthread_sigmask(SIG_BLOCK, NULL, &mask);
	sigdelset(&mask, SIGTRAP);
	sigdelset(&mask, SIGILL);
	posix_spawnattr_setsigmask(&at, &mask);
	posix_spawnattr_setsigdefault(&at, &vf->def);
	short fl = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | vf->flags;
	if (vf->flags & POSIX_SPAWN_SETPGROUP) posix_spawnattr_setpgroup(&at, vf->pgrp);
	posix_spawnattr_setflags(&at, fl);
	pid_t pid;
	if (tux_trace) fprintf(stderr, "tux[%d]: vfork-Kind startet %s\n", getpid(), canon);
	int err = 0;
	for (int k = 0; k < 50; k++) {   // schließt ein anderer Thread zwischen Prüfung und Aufruf etwas: noch einmal
		posix_spawn_file_actions_t fa;
		build_actions(vf, &fa);
		err = posix_spawn(&pid, tux_self, &fa, &at, nargv, envp ? envp : environ);
		posix_spawn_file_actions_destroy(&fa);
		if (err != EBADF) break;
		if (tux_trace) fprintf(stderr, "tux[%d]: posix_spawn EBADF, Versuch %d\n", getpid(), k + 1);
	}
	posix_spawnattr_destroy(&at);
	if (tux_trace) fprintf(stderr, "tux[%d]: vfork-Kind posix_spawn -> %d (pid %d)\n", getpid(), err, err ? -1 : pid);
	if (err) return -tux_errno(err);
	child_done(vf, pid);
}

// Aufrufe des Kindes, die nur seine eigene Sicht ändern. 1 = erledigt (*ret gesetzt), 0 = normal ausführen.
int tux_vfork_syscall(tux_regs *r, long *ret)
{
	struct tux_vfork *vf = tux_cur()->vf;
	uint64_t *a = r->a;
	long nr = (long)r->nr;
	if (nr == N_execve) { *ret = spawn_exec(vf, (const char *)a[0], (char **)a[1], (char **)a[2]); return 1; }
	if (nr == N_exit || nr == N_exit_group) {
		// Prozess, der sofort mit dem Code endet; fork aus diesem Thread, das Kind kehrt nie in den Gast zurück
		pid_t p = fork();
		if (p == 0) _exit((int)a[0]);
		child_done(vf, p < 0 ? -tux_errno(errno) : p);
	}
	if (nr == N_close) {
		// auch selbst geöffnete fds nur in der Sicht schließen: ein dup2 davon steht womöglich noch als Aktion aus
		int fd = (int)a[0];
		if (!child_has(vf, fd)) { *ret = -tux_errno(EBADF); return 1; }
		child_close(vf, fd);
		*ret = 0;
		return 1;
	}
	if (nr == N_close_range && !(a[2] & 4)) {
		// Swifts Subprocess schließt vor execve alles ab fd 3: ausgeführt träfe das den Elternprozess (gemeinsame Tabelle)
		if (a[0] > a[1]) { *ret = -tux_errno(EINVAL); return 1; }
		for (unsigned long f = a[0]; f <= a[1] && f < MAXFD; f++) {
			if (!child_has(vf, (int)f)) continue;
			child_close(vf, (int)f);
		}
		*ret = 0;
		return 1;
	}
	if (nr == N_dup2 || nr == N_dup3) {
		int from = (int)a[0], to = (int)a[1];
		if (!child_has(vf, from)) { *ret = -tux_errno(EBADF); return 1; }
		if (from == to) {
			if (nr == N_dup3) { *ret = -tux_errno(EINVAL); return 1; }
			act(vf, 'i', from, 0);   // dup2(fd, fd) hebt O_CLOEXEC auf
		} else if (!(nr == N_dup3 && (a[2] & 02000000))) {                 // dup3 mit O_CLOEXEC wirkt nach execve nicht
			act(vf, 'd', from, to);
			forget(vf->closed, &vf->nclosed, to);
		}
		*ret = to;
		return 1;
	}
	if (nr == N_fcntl && a[1] == 2) {   // F_SETFD: FD_CLOEXEC löschen = vererben
		int fd = (int)a[0];
		if (in(vf->opened, vf->nopened, fd) >= 0) return 0;
		if (!(a[2] & 1)) act(vf, 'i', fd, 0);
		*ret = 0;
		return 1;
	}
	if (nr == N_rt_sigaction) {
		// Handler gelten unter Linux ohne CLONE_SIGHAND nur im Kind; SIG_DFL wird zu posix_spawnattr_setsigdefault
		long ls = (long)a[0];
		if (a[2]) tux_sigaction(ls, NULL, (void *)a[2], a[3]);
		const uint64_t *act = (const uint64_t *)a[1];
		int ds = tux_sig_l2d((int)ls);
		if (act && ds > 0 && ds != SIGTRAP && ds != SIGILL && ds != SIGKILL && ds != SIGSTOP) {
			if (act[0] == 0) sigaddset(&vf->def, ds);
			else sigdelset(&vf->def, ds);
		}
		*ret = 0;
		return 1;
	}
	if (nr == N_prctl && a[0] == 1) { tux_pdeath_vf = (int)a[1]; *ret = 0; return 1; }   // PR_SET_PDEATHSIG
	if (nr == N_setsid) { vf->flags |= POSIX_SPAWN_SETSID; *ret = getpid(); return 1; }
	if (nr == N_setpgid && (a[0] == 0 || (pid_t)a[0] == getpid())) {
		vf->flags |= POSIX_SPAWN_SETPGROUP;
		vf->pgrp = (pid_t)a[1];
		*ret = 0;
		return 1;
	}
	return 0;
}

// Nach einem normal ausgeführten Aufruf des Kindes: neu geöffnete fds merken (danach im Elternprozess schließen)
void tux_vfork_after(tux_regs *r, long v)
{
	struct tux_vfork *vf = tux_cur()->vf;
	long nr = (long)r->nr;
	if (v < 0 || !vf) return;
	if (nr == N_open || nr == N_openat || nr == N_dup || (nr == N_fcntl && (r->a[1] == 0 || r->a[1] == 1030))) {
		if (vf->nopened < MAXFD) vf->opened[vf->nopened++] = (int)v;
		forget(vf->closed, &vf->nclosed, (int)v);
	}
}
