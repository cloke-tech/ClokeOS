// clquick.c - ClokeOS: siehe clquick.h
#include "clquick.h"
#include "clpipe.h"
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <stdint.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>

#define PROGRAM "/System/Library/CoreServices/QuickLook.app/Contents/MacOS/QuickLook"

struct cl_quick {
	int fd;
	bool closed;
	char *want;                     // Zeile, die noch hinüber muss
	pthread_mutex_t lock;
	void (*said)(void *, const char *);
	void *who;
};

static const char *program(void) { return getenv("CLOKE_QUICKLOOK_PROGRAM") ?: PROGRAM; }
bool cl_quick_there(void) { return access(program(), X_OK) == 0; }

bool cl_quick_place(char *path, size_t size, bool make)
{
	struct passwd *me = getpwuid(getuid());
	const char *home = getenv("HOME") ?: me ? me->pw_dir : NULL;
	char dir[512];
	struct stat st;

	if (!home || snprintf(dir, sizeof dir, "%s/Library/Caches/com.clokeos.quicklook", home) >= (int)sizeof dir)
		return false;
	if (make) {
		mkdir(dir, 0700);
		if (lstat(dir, &st) || !S_ISDIR(st.st_mode) || st.st_uid != getuid() || chmod(dir, 0700))
			return false;
	}
	return snprintf(path, size, "%s/s", dir) < (int)size;
}
char *cl_quick_escape(const char *t)
{
	char *o = malloc(strlen(t) * 2 + 1), *p = o;

	for (; o && *t; t++) {
		if (*t == '\n' || *t == '\t' || *t == '\\') {
			*p++ = '\\';
			*p++ = *t == '\n' ? 'n' : *t == '\t' ? 't' : '\\';
		} else
			*p++ = *t;
	}
	if (o)
		*p = 0;
	return o;
}
char *cl_quick_field(char **line)
{
	char *f = *line ? strsep(line, "\t") : NULL, *o = f;

	for (char *p = f; p && (*o = *p); o++, p++)
		if (*p == '\\' && p[1])
			p++, *o = *p == 'n' ? '\n' : *p == 't' ? '\t' : *p;
	return f;
}

static int reach(void)
{
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	int fd = cl_quick_place(a.sun_path, sizeof a.sun_path, false) ? socket(AF_UNIX, SOCK_STREAM, 0) : -1, on = 1;

	if (fd < 0)
		return -1;
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
	if (connect(fd, (struct sockaddr *)&a, sizeof a) == 0)
		return fd;
	close(fd);
	return -1;
}
static void *reap(void *pid)            // es läuft so lange weiter, wie jemand etwas ansieht; wer es gestartet hat, holt es am Ende ab
{
	while (waitpid((pid_t)(intptr_t)pid, NULL, 0) < 0 && errno == EINTR) ;
	return NULL;
}
static void begin(void)
{
	const char *const argv[] = { program(), NULL };
	posix_spawn_file_actions_t fa;
	posix_spawnattr_t at;
	char **env = cl_plain_env();
	pthread_t t;
	pid_t pid;

	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
	posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
	ClokeSpawnAttr(&at, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID);
	if (env && posix_spawn(&pid, argv[0], &fa, &at, (char *const *)argv, env) == 0 && pthread_create(&t, NULL, reap, (void *)(intptr_t)pid) == 0)
		pthread_detach(t);
	posix_spawnattr_destroy(&at);
	posix_spawn_file_actions_destroy(&fa);
	free(env);
}
static bool put(int fd, const char *s)
{
	for (size_t n = strlen(s); n;) {
		ssize_t k = write(fd, s, n);

		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			return false;
		s += k;
		n -= (size_t)k;
	}
	return true;
}
static void done(cl_quick *q)
{
	if (q->fd >= 0)
		close(q->fd);
	free(q->want);
	pthread_mutex_destroy(&q->lock);
	free(q);
}
static void *work(void *arg)
{
	cl_quick *q = arg;
	int fd = reach();
	char buffer[4096];
	size_t have = 0;

	if (fd < 0) {
		begin();
		for (int i = 0; i < 400 && fd < 0; i++) {       // höchstens 8 Sekunden
			usleep(20000);
			fd = reach();
		}
	}
	pthread_mutex_lock(&q->lock);
	q->fd = fd;
	if (fd >= 0 && q->want && !q->closed)
		put(fd, q->want);
	free(q->want);
	q->want = NULL;
	pthread_mutex_unlock(&q->lock);
	while (fd >= 0) {
		ssize_t n = read(fd, buffer + have, sizeof buffer - 1 - have);
		char *end;

		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		buffer[have += (size_t)n] = 0;
		while ((end = strchr(buffer, '\n'))) {
			*end = 0;
			pthread_mutex_lock(&q->lock);
			bool closed = q->closed;
			pthread_mutex_unlock(&q->lock);
			if (!closed)
				q->said(q->who, buffer);
			have -= (size_t)(end + 1 - buffer);
			memmove(buffer, end + 1, have + 1);
		}
		if (have == sizeof buffer - 1)
			break;
	}
	pthread_mutex_lock(&q->lock);
	bool closed = q->closed;
	pthread_mutex_unlock(&q->lock);
	if (!closed)
		q->said(q->who, "closed");
	pthread_mutex_lock(&q->lock);           // freigeben darf nur der Letzte: dieser Faden, oder cl_quick_close, wenn er schon fertig ist
	closed = q->closed;
	q->closed = true;
	pthread_mutex_unlock(&q->lock);
	if (closed)
		done(q);
	return NULL;
}
cl_quick *cl_quick_open(void (*said)(void *, const char *), void *who)
{
	cl_quick *q = calloc(1, sizeof *q);
	pthread_attr_t a;
	pthread_t t;

	if (!q)
		return NULL;
	q->fd = -1;
	q->said = said;
	q->who = who;
	pthread_mutex_init(&q->lock, NULL);
	pthread_attr_init(&a);
	pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
	if (pthread_create(&t, &a, work, q)) {
		done(q);
		q = NULL;
	}
	pthread_attr_destroy(&a);
	return q;
}
void cl_quick_show(cl_quick *q, const char *path, double x, double y, double w, double h, int number, int count)
{
	char *p = cl_quick_escape(path), *line = NULL;

	if (p && asprintf(&line, "show\t%s\t%.0f\t%.0f\t%.0f\t%.0f\t%d\t%d\n", p, x, y, w, h, number, count) < 0)
		line = NULL;
	free(p);
	pthread_mutex_lock(&q->lock);
	if (line && q->fd >= 0)
		put(q->fd, line);
	else if (line) {
		free(q->want);
		q->want = line;
		line = NULL;
	}
	pthread_mutex_unlock(&q->lock);
	free(line);
}
void cl_quick_close(cl_quick *q)
{
	pthread_mutex_lock(&q->lock);
	bool over = q->closed;                  // der Faden ist schon fertig

	q->closed = true;
	if (q->fd >= 0) {
		put(q->fd, "hide\n");
		shutdown(q->fd, SHUT_RDWR);     // weckt ihn aus read
	}
	pthread_mutex_unlock(&q->lock);
	if (over)
		done(q);
}
