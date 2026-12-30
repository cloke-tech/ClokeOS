// clthumb.c - ClokeOS: siehe clthumb.h
//
// Ein Faden sieht im Zwischenspeicher nach, je Rechenprozess wartet einer auf dessen Antworten. Die Prozesse lesen Zeilen
// "PUNKTE<Tab>DATEI" und antworten "image B H" mit den Bildpunkten oder "none"; hängt eine Datei, beenden sie sich nach 20 Sekunden selbst,
// und der nächste Auftrag startet einen neuen. Ohne Arbeit enden sie nach zehn Sekunden.
#include "clthumb.h"
#include "../include/clokespawn.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

#define VERSION 1                   // hochzählen, wenn die Bilder anders aussehen sollen: dann entstehen alle neu
#define WAITING 600                 // so viele Aufträge warten höchstens, die ältesten fallen weg
#define KEEP 5000                   // so viele Bilder bleiben auf der Platte

extern char **environ;

// ---- Dateiarten ----

static bool listed(const char *ext, const char *list)
{
	size_t n = strlen(ext);

	for (const char *p = list; n && (p = strcasestr(p, ext)); p += n)
		if ((p == list || p[-1] == ' ') && (p[n] == ' ' || !p[n]))
			return true;
	return false;
}

cl_show cl_show_kind(const char *path)
{
	const char *name = strrchr(path, '/'), *dot = strrchr(name ? name : path, '.');

	if (!dot || !dot[1])
		return CL_SHOW_NONE;
	dot++;
	if (listed(dot, "png jpg jpeg jpe jfif gif tif tiff bmp webp heic heif avif tga psd jp2 j2k jpf jpx ico exr hdr pcx ppm pgm pbm pnm pam qoi dds sgi xbm xpm dpx dng"))
		return CL_SHOW_PICTURE;
	if (listed(dot, "mp4 mov m4v mkv avi webm mpg mpeg mpe m2v vob ts m2ts mts wmv asf flv f4v 3gp 3g2 ogv ogm rm rmvb divx dv mxf ivf obu h264 h265 hevc vc1 y4m"))
		return CL_SHOW_MOVIE;
	if (listed(dot, "mp3 m4a m4b aac flac ogg oga opus wma wav aif aiff aifc caf alac ape wv mka ac3 dts mpc tta"))
		return CL_SHOW_AUDIO;
	if (listed(dot, "svg svgz"))
		return CL_SHOW_VECTOR;
	if (listed(dot, "pdf ai epub mobi fb2 cbz xps oxps docx xlsx pptx hwpx html htm xhtml md markdown rtf csv tsv"))
		return CL_SHOW_PAGES;
	if (listed(dot, "ttf otf ttc otc woff pfb"))
		return CL_SHOW_FONT;
	if (listed(dot, "pages numbers key odt ods odp odg logicx band"))
		return CL_SHOW_BUNDLE;
	if (listed(dot, "stl obj ply 3mf glb gltf dae amf off"))
		return CL_SHOW_MODEL;
	return CL_SHOW_NONE;
}

// ---- Aufträge ----

typedef struct job {
	struct job *next;
	int64_t mtime, size;
	char path[];
} job;

typedef struct {
	const char *program, *command;
	pthread_t thread;
	pthread_cond_t wake;
	job *first;                     // das Neueste vorn
	int count;
	bool started;
	pid_t pid;
	int to;
	FILE *from;
} worker;

enum { LOOKUP, MEDIA, PAPER, SOLID, WORKERS };

static worker workers[WORKERS] = {
	[MEDIA] = { "/Library/ClokeOS/Media/cmedia", "thumbs" },
	[PAPER] = { "/Library/ClokeOS/Preview/clokeos-pdf", "thumbs" },
	[SOLID] = { "/Library/ClokeOS/Preview/clokeos-model", "thumbs" },
};
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static cl_thumb_done finished;

static void *serve(void *arg);

static void push(int which, job *j)
{
	worker *w = &workers[which];
	job **p = &w->first;
	int n = 0;

	pthread_mutex_lock(&lock);
	for (job *old; (old = *p);) {   // wer schon wartet, rückt nur vor
		if ((old->mtime == j->mtime && !strcmp(old->path, j->path)) || ++n >= WAITING) {
			*p = old->next;
			free(old);
			continue;
		}
		p = &old->next;
	}
	j->next = w->first;
	w->first = j;
	if (!w->started) {
		pthread_attr_t at;

		w->started = true;
		pthread_cond_init(&w->wake, NULL);
		pthread_attr_init(&at);
		pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
		if (pthread_create(&w->thread, &at, serve, w))
			w->started = false;
		pthread_attr_destroy(&at);
	}
	pthread_cond_signal(&w->wake);
	pthread_mutex_unlock(&lock);
}

void cl_thumb_setup(cl_thumb_done done) { finished = done; }

void cl_thumb_want(const char *path, int64_t mtime, int64_t size)
{
	size_t n = strlen(path) + 1;
	job *j = finished && !strchr(path, '\n') ? malloc(sizeof(*j) + n) : NULL;

	if (!j)
		return;
	j->mtime = mtime;
	j->size = size;
	memcpy(j->path, path, n);
	push(LOOKUP, j);
}

// ---- Zwischenspeicher ----
// Kopf, dann zlib: je Farbe der Unterschied zum linken Nachbarn; deckende Bilder ohne Deckkraft

struct head { char magic[4]; uint16_t w, h; uint32_t channels; };

static const char *folder(void)
{
	static char dir[PATH_MAX];

	if (!dir[0]) {
		const char *home = getenv("HOME");
		struct passwd *pw = home && *home ? NULL : getpwuid(getuid());

		snprintf(dir, sizeof dir, "%s/Library/Caches", home && *home ? home : pw ? pw->pw_dir : "/tmp");
		mkdir(dir, 0700);
		strlcat(dir, "/com.clokeos.previews", sizeof dir);
		mkdir(dir, 0700);           // nur für den Benutzer: die Bilder zeigen, was in seinen Dateien steht
	}
	return dir;
}

static void place(const job *j, char *to, size_t room)
{
	uint64_t a = 14695981039346656037ull, b = 0x9e3779b97f4a7c15ull;
	char tail[64];

	snprintf(tail, sizeof tail, "|%lld|%lld|%d", (long long)j->mtime, (long long)j->size, VERSION);
	for (int part = 0; part < 2; part++)
		for (const unsigned char *s = (const unsigned char *)(part ? tail : j->path); *s; s++) {
			a = (a ^ *s) * 1099511628211ull;
			b = (b ^ *s) * 0x100000001b3ull + (b >> 29);
		}
	snprintf(to, room, "%s/%016llx%016llx", folder(), (unsigned long long)a, (unsigned long long)b);
}

// 1 = da (Bild oder NULL für "gibt keins"), 0 = noch nicht gerechnet
static int load(const char *file, uint8_t **pixels, int *w, int *h)
{
	struct stat st;
	struct head k;
	int fd = open(file, O_RDONLY | O_CLOEXEC), ok = 0;
	uint8_t *z = NULL, *raw = NULL, *px = NULL;

	*pixels = NULL;
	if (fd < 0)
		return 0;
	if (fstat(fd, &st) == 0 && st.st_size == 0)
		ok = 1;
	else if (st.st_size > (off_t)sizeof k && st.st_size < 4 << 20 && read(fd, &k, sizeof k) == sizeof k && !memcmp(k.magic, "CLV1", 4)
	         && k.w && k.h && k.w <= 1024 && k.h <= 1024 && (k.channels == 3 || k.channels == 4)) {
		size_t packed = (size_t)st.st_size - sizeof k;
		uLongf n = (uLongf)k.w * k.h * k.channels;

		z = malloc(packed);
		raw = malloc(n);
		px = malloc((size_t)k.w * k.h * 4);
		if (z && raw && px && read(fd, z, packed) == (ssize_t)packed && uncompress(raw, &n, z, packed) == Z_OK && n == (uLongf)k.w * k.h * k.channels) {
			const uint8_t *s = raw;
			uint8_t *d = px;

			for (int y = 0; y < k.h; y++) {
				uint8_t left[4] = { 0, 0, 0, 0 };

				for (int x = 0; x < k.w; x++, d += 4) {
					for (uint32_t c = 0; c < k.channels; c++)
						d[c] = left[c] = (uint8_t)(left[c] + *s++);
					if (k.channels == 3)
						d[3] = 255;
				}
			}
			*pixels = px;
			*w = k.w;
			*h = k.h;
			px = NULL;
			ok = 1;
		}
	}
	if (ok && time(NULL) - st.st_mtime > 86400)
		futimes(fd, NULL);          // benutzt: bleibt beim Aufräumen länger
	close(fd);
	free(z);
	free(raw);
	free(px);
	return ok;
}

static void store(const char *file, const uint8_t *px, int w, int h)
{
	char part[PATH_MAX];
	struct head k = { { 'C', 'L', 'V', '1' }, (uint16_t)w, (uint16_t)h, 3 };
	uint8_t *raw = NULL, *z = NULL;
	uLongf n = 0;
	int fd;

	if (px) {
		size_t dots = (size_t)w * h;
		uint8_t *d;

		for (size_t i = 0; i < dots && k.channels == 3; i++)
			if (px[i * 4 + 3] != 255)
				k.channels = 4;
		n = compressBound(dots * k.channels);
		if (!(d = raw = malloc(dots * k.channels)) || !(z = malloc(n)))
			goto out;
		for (int y = 0; y < h; y++) {
			const uint8_t *s = px + (size_t)y * w * 4;

			for (int x = 0; x < w; x++, s += 4)
				for (uint32_t c = 0; c < k.channels; c++)
					*d++ = (uint8_t)(s[c] - (x ? s[(int)c - 4] : 0));
		}
		if (compress2(z, &n, raw, dots * k.channels, 1) != Z_OK)
			goto out;
	}
	snprintf(part, sizeof part, "%s.%d", file, getpid());   // fertig umbenennen: mehrere Fundus-Fenster sind mehrere Prozesse
	if ((fd = open(part, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600)) >= 0) {
		bool ok = !px || (write(fd, &k, sizeof k) == sizeof k && write(fd, z, n) == (ssize_t)n);

		if (close(fd) || !ok || rename(part, file))
			unlink(part);
	}
out:
	free(raw);
	free(z);
}

struct old { time_t used; char name[40]; };
static int by_age(const void *a, const void *b)
{
	time_t x = ((const struct old *)a)->used, y = ((const struct old *)b)->used;

	return x < y ? -1 : x > y;
}
static void tidy(void)
{
	DIR *d = opendir(folder());
	struct old *v = NULL;
	int n = 0, room = 0;

	if (!d)
		return;
	for (struct dirent *e; (e = readdir(d));) {
		struct stat st;

		if (e->d_name[0] == '.' || strlen(e->d_name) >= sizeof v->name || fstatat(dirfd(d), e->d_name, &st, 0))
			continue;
		if (n == room) {
			struct old *more = realloc(v, (size_t)(room = room ? room * 2 : 1024) * sizeof *v);

			if (!more)
				break;
			v = more;
		}
		v[n].used = st.st_mtime;
		strlcpy(v[n++].name, e->d_name, sizeof v->name);
	}
	if (n > KEEP) {
		qsort(v, (size_t)n, sizeof *v, by_age);
		for (int i = 0; i < n - KEEP * 3 / 4; i++)
			unlinkat(dirfd(d), v[i].name, 0);
	}
	free(v);
	closedir(d);
}

// ---- Rechenprozesse ----

// eigene Umgebung: Mac-Programme laufen mit den Mac-Frameworks, die Rechenprozesse nicht
static char **plain(void)
{
	int n = 0, k = 0;

	while (environ[n])
		n++;
	char **e = calloc((size_t)n + 1, sizeof *e);
	for (int i = 0; e && i < n; i++)
		if (strncmp(environ[i], "DYLD_", 5))
			e[k++] = environ[i];
	return e;
}

static bool run(worker *w)
{
	int in[2], out[2];
	posix_spawn_file_actions_t fa;
	posix_spawnattr_t at;
	const char *argv[] = { w->program, w->command, NULL };
	char **env = plain();
	int r = -1;

	if (w->pid)
		return true;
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
	r = posix_spawn(&w->pid, w->program, &fa, &at, (char *const *)argv, env);
	posix_spawnattr_destroy(&at);
	posix_spawn_file_actions_destroy(&fa);
	free(env);
	close(in[0]);
	close(out[1]);
	if (r) {
		close(in[1]);
		close(out[0]);
		w->pid = 0;
		return false;
	}
	fcntl(in[1], F_SETFD, FD_CLOEXEC);
	fcntl(out[0], F_SETFD, FD_CLOEXEC);
	fcntl(in[1], F_SETNOSIGPIPE, 1);        // ein gestorbener Rechenprozess darf Fundus nicht mitnehmen
	w->to = in[1];
	w->from = fdopen(out[0], "r");
	return w->from != NULL;
}

static void end(worker *w)
{
	int st;

	if (!w->pid)
		return;
	close(w->to);
	if (w->from)
		fclose(w->from);
	w->from = NULL;
	kill(w->pid, SIGTERM);
	while (waitpid(w->pid, &st, 0) < 0 && errno == EINTR)
		;
	w->pid = 0;
}

// 1 = Antwort (Bild oder keins), 0 = der Prozess ist daran gestorben, -1 = es gibt ihn nicht
static int ask(worker *w, const char *path, uint8_t **px, int *width, int *height)
{
	char line[PATH_MAX + 32];
	int n = snprintf(line, sizeof line, "%d\t%s\n", CL_THUMB_SIDE, path);

	*px = NULL;
	if (n >= (int)sizeof line)
		return 1;
	if (!run(w))
		return -1;
	if (write(w->to, line, (size_t)n) == n && fgets(line, 64, w->from)) {
		if (!strcmp(line, "none\n"))
			return 1;
		if (sscanf(line, "image %d %d", width, height) == 2 && *width > 0 && *height > 0 && *width <= CL_THUMB_SIDE && *height <= CL_THUMB_SIDE) {
			size_t size = (size_t)*width * *height * 4;

			if ((*px = malloc(size)) && fread(*px, 1, size, w->from) == size)
				return 1;
			free(*px);
			*px = NULL;
		}
	}
	end(w);
	return 0;
}

// SVG zeichnet librsvg (/usr/bin/rsvg-convert) in ein PNG, das cmedia dann liest
static bool drawn(const char *path, char *png, size_t room)
{
	const char *tmp = getenv("TMPDIR");
	char side[16];
	pid_t pid;
	int st = 1;
	posix_spawnattr_t at;
	posix_spawn_file_actions_t fa;
	char **env = plain();

	snprintf(png, room, "%s/clthumb-%d.png", tmp && *tmp ? tmp : "/tmp", getpid());
	snprintf(side, sizeof side, "%d", CL_THUMB_SIDE);
	const char *argv[] = { "/usr/bin/rsvg-convert", "-a", "-w", side, "-h", side, "-o", png, path, NULL };

	if (!env)
		return false;
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
	posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
	ClokeSpawnAttr(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);
	int r = posix_spawn(&pid, argv[0], &fa, &at, (char *const *)argv, env);
	posix_spawnattr_destroy(&at);
	posix_spawn_file_actions_destroy(&fa);
	free(env);
	if (r)
		return false;
	for (int waited = 0; waitpid(pid, &st, WNOHANG) == 0; waited += 10) {
		if (waited >= 10000)
			kill(pid, SIGKILL);
		usleep(10000);
	}
	return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

static void *serve(void *arg)
{
	worker *w = arg;
	int which = (int)(w - workers);

	pthread_setname_np("Vorschaubilder");
	if (which == LOOKUP)
		tidy();
	for (;;) {
		char file[PATH_MAX], png[PATH_MAX];
		uint8_t *px = NULL;
		int width = 0, height = 0, r = 1;
		job *j;

		pthread_mutex_lock(&lock);
		while (!w->first) {
			struct timespec ten = { 10, 0 };

			if (!w->pid)
				pthread_cond_wait(&w->wake, &lock);
			else if (pthread_cond_timedwait_relative_np(&w->wake, &lock, &ten) == ETIMEDOUT && !w->first) {
				pthread_mutex_unlock(&lock);
				end(w);
				pthread_mutex_lock(&lock);
			}
		}
		j = w->first;
		w->first = j->next;
		pthread_mutex_unlock(&lock);
		place(j, file, sizeof file);
		if (which == LOOKUP) {
			cl_show kind = cl_show_kind(j->path);

			if (!load(file, &px, &width, &height) && kind != CL_SHOW_NONE) {
				push(kind <= CL_SHOW_VECTOR ? MEDIA : kind == CL_SHOW_MODEL ? SOLID : PAPER, j);
				continue;
			}
		} else {
			const char *path = j->path;

			if (!load(file, &px, &width, &height)) {        // sonst hat es ein anderes Fenster inzwischen gerechnet
				if (cl_show_kind(path) == CL_SHOW_VECTOR)
					path = drawn(path, png, sizeof png) ? png : NULL;
				r = path ? ask(w, path, &px, &width, &height) : 1;
				if (path == png)
					unlink(png);
				if (r >= 0)
					store(file, px, width, height);
			}
		}
		finished(j->path, j->mtime, px, width, height);
		free(j);
	}
	return NULL;
}
