// Übersetzung der Linux-Systemaufrufe in Darwin-Aufrufe und Pfade in den Linux-Baum (/TUX).
#include "tux.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <sys/xattr.h>
#include <sys/socket.h>
#include "nr.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pwd.h>
#include <stdbool.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/random.h>
#include <sys/uio.h>
#include <sys/resource.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/times.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define AT_FDCWD_L (-100)

// ---------------------------------------------------------------------------------------------
// Fehlernummern
int tux_errno(int e)
{
	switch (e) {
	case EDEADLK: return 35;
	case EAGAIN: return 11;
	case EINPROGRESS: return 115;
	case EALREADY: return 114;
	case ENOTSOCK: return 88;
	case EDESTADDRREQ: return 89;
	case EMSGSIZE: return 90;
	case EPROTOTYPE: return 91;
	case ENOPROTOOPT: return 92;
	case EPROTONOSUPPORT: return 93;
	case ESOCKTNOSUPPORT: return 94;
	case ENOTSUP: return 95;
	case EOPNOTSUPP: return 95;   // Darwin 102, Linux gleich ENOTSUP
	case EPFNOSUPPORT: return 96;
	case EAFNOSUPPORT: return 97;
	case EADDRINUSE: return 98;
	case EADDRNOTAVAIL: return 99;
	case ENETDOWN: return 100;
	case ENETUNREACH: return 101;
	case ENETRESET: return 102;
	case ECONNABORTED: return 103;
	case ECONNRESET: return 104;
	case ENOBUFS: return 105;
	case EISCONN: return 106;
	case ENOTCONN: return 107;
	case ESHUTDOWN: return 108;
	case ETIMEDOUT: return 110;
	case ECONNREFUSED: return 111;
	case ELOOP: return 40;
	case ENAMETOOLONG: return 36;
	case EHOSTDOWN: return 112;
	case EHOSTUNREACH: return 113;
	case ENOTEMPTY: return 39;
	case EUSERS: return 87;
	case EDQUOT: return 122;
	case ESTALE: return 116;
	case ENOLCK: return 37;
	case ENOSYS: return 38;
	case EFTYPE: return 22;
	case EOVERFLOW: return 75;
	case ECANCELED: return 125;
	case EIDRM: return 43;
	case ENOMSG: return 42;
	case EILSEQ: return 84;
	case ENOATTR: return 61;
	case EBADMSG: return 74;
	case EMULTIHOP: return 72;
	case ENODATA: return 61;
	case ENOLINK: return 67;
	case ENOSR: return 63;
	case ENOSTR: return 60;
	case EPROTO: return 71;
	case ETIME: return 62;
	case EOWNERDEAD: return 130;
	case ENOTRECOVERABLE: return 131;
	default: return e;   // 1 bis 34 (außer 11 und 35) sind gleich
	}
}

const char *tux_errstr(int e)
{
	switch (e) {
	case 2: return "No such file or directory";
	case 8: return "Exec format error";
	case 13: return "Permission denied";
	case 20: return "Not a directory";
	case 21: return "Is a directory";
	case 40: return "Too many levels of symbolic links";
	default: { static char b[32]; snprintf(b, sizeof b, "Fehler %d", e); return b; }
	}
}

#define ERR() (-(long)tux_errno(errno))
#define E(x) ({ long _r = (long)(x); _r == -1 ? ERR() : _r; })

// ---------------------------------------------------------------------------------------------
// Pfade: /TUX ist die Wurzel; /dev, /tmp, /Users, /Volumes, /Applications und /var/run/user (über /run/user, siehe tux_resolve) sind die des Macs
static const char *const through[] = {"/dev", "/tmp", "/Users", "/Volumes", "/Applications", "/private/tmp", "/var/run/user", NULL};

static int is_through(const char *g)
{
	for (int i = 0; through[i]; i++)
		if (!strcmp(g, through[i])) return 1;
	return 0;
}

static void guest_to_host(const char *g, char *host)
{
	// Pseudo-Terminals: Linux /dev/pts/N, Darwin /dev/ttysNNN (dazu TIOCGPTN/TIOCSPTLCK in do_ioctl)
	if (!strncmp(g, "/dev/pts/", 9) && g[9] >= '0' && g[9] <= '9') {
		snprintf(host, PATH_MAX, "/dev/ttys%03d", atoi(g + 9));
		return;
	}
	for (int i = 0; through[i]; i++) {
		size_t n = strlen(through[i]);
		if (!strncmp(g, through[i], n) && (g[n] == 0 || g[n] == '/')) {
			strlcpy(host, g, PATH_MAX);
			return;
		}
	}
	if (!strcmp(g, "/etc/resolv.conf")) {
		// Alpines Minirootfs hat keine; solange der Linux-Baum keine eigene hat, gilt die des Macs (vom DHCP geführt)
		snprintf(host, PATH_MAX, "%s/etc/resolv.conf", !strcmp(tux_root, "/") ? "" : tux_root);
		if (access(host, F_OK) != 0) strlcpy(host, "/etc/resolv.conf", PATH_MAX);
		return;
	}
	if (!g[0] || !strcmp(g, "/")) strlcpy(host, tux_root, PATH_MAX);
	else snprintf(host, PATH_MAX, "%s%s", !strcmp(tux_root, "/") ? "" : tux_root, g);
}

void tux_host_to_guest(const char *h, char *g);
static void host_to_guest(const char *h, char *g)
{
	size_t n = strlen(tux_root);
	if (!strncmp(h, "/dev/ttys", 9) && h[9] >= '0' && h[9] <= '9') snprintf(g, PATH_MAX, "/dev/pts/%d", atoi(h + 9));
	else if (!strncmp(h, tux_root, n) && (h[n] == '/' || h[n] == 0)) strlcpy(g, h[n] ? h + n : "/", PATH_MAX);
	else if (!tux_input_guest(h, g)) strlcpy(g, h, PATH_MAX);
}

static void pop_comp(char *cur)
{
	char *s = strrchr(cur, '/');
	if (s) *s = 0;
}

void tux_host_to_guest(const char *h, char *g) { host_to_guest(h, g); }
void tux_guest_to_host(const char *g, char *h) { guest_to_host(g, h); }

#include "nfc.h"

static const char *utf8_get(const char *s, uint32_t *c)
{
	const unsigned char *u = (const unsigned char *)s;
	int n = u[0] < 0x80 ? 1 : (u[0] & 0xe0) == 0xc0 ? 2 : (u[0] & 0xf0) == 0xe0 ? 3 : (u[0] & 0xf8) == 0xf0 ? 4 : 0;
	if (!n) return NULL;
	*c = n == 1 ? u[0] : u[0] & (0x7f >> n);
	for (int i = 1; i < n; i++) { if ((u[i] & 0xc0) != 0x80) return NULL; *c = *c << 6 | (u[i] & 0x3f); }
	return s + n;
}

static char *utf8_put(char *o, uint32_t c)
{
	if (c < 0x80) *o++ = (char)c;
	else if (c < 0x800) { *o++ = (char)(0xc0 | c >> 6); *o++ = (char)(0x80 | (c & 0x3f)); }
	else if (c < 0x10000) { *o++ = (char)(0xe0 | c >> 12); *o++ = (char)(0x80 | (c >> 6 & 0x3f)); *o++ = (char)(0x80 | (c & 0x3f)); }
	else { *o++ = (char)(0xf0 | c >> 18); *o++ = (char)(0x80 | (c >> 12 & 0x3f)); *o++ = (char)(0x80 | (c >> 6 & 0x3f)); *o++ = (char)(0x80 | (c & 0x3f)); }
	return o;
}

// "a" + Trema zu "ä"; das Ergebnis ist nie länger. Liefert, ob sich etwas geändert hat
static bool compose(const char *s, char *out)
{
	uint32_t prev = 0, c;
	bool changed = false;
	char *o = out;
	while (*s) {
		if (!(s = utf8_get(s, &c))) return false;
		size_t lo = 0, hi = sizeof nfc_pairs / sizeof *nfc_pairs;
		while (prev && c >= 0x300 && lo < hi) {
			size_t m = (lo + hi) / 2;
			uint64_t want = (uint64_t)prev << 32 | c, have = (uint64_t)nfc_pairs[m][0] << 32 | nfc_pairs[m][1];
			if (have == want) { prev = nfc_pairs[m][2]; changed = true; goto next; }
			if (have < want) lo = m + 1; else hi = m;
		}
		if (prev) o = utf8_put(o, prev);
		prev = c;
next:;
	}
	if (prev) o = utf8_put(o, prev);
	*o = 0;
	return changed;
}

// Mac-Programme reichen Dateinamen zerlegt weiter (NSURL, Zwischenablage), das ext4 des Systems unterscheidet beide
// Formen. Gibt es einen Namen nur zusammengesetzt, gilt der. Was es gar nicht gibt, bleibt, wie das Programm es schreibt.
static void fix_composition(char *host)
{
	char *p = host;
	struct stat st;
	while (*p && !(*p & 0x80)) p++;
	if (!*p || !lstat(host, &st) || errno != ENOENT) return;
	char built[PATH_MAX], comp[PATH_MAX], other[PATH_MAX];
	size_t n = 0;
	for (p = host; *p;) {
		size_t sl = strspn(p, "/"), cl = strcspn(p + sl, "/");
		memcpy(built + n, p, sl);
		n += sl;
		memcpy(comp, p + sl, cl);
		comp[cl] = 0;
		p += sl + cl;
		memcpy(built + n, comp, cl + 1);
		if (compose(comp, other) && lstat(built, &st)) {
			strlcpy(built + n, other, sizeof built - n);
			if (lstat(built, &st)) memcpy(built + n, comp, cl + 1);
		}
		n += strlen(built + n);
	}
	strlcpy(host, built, PATH_MAX);
}

int tux_resolve(int dirfd, const char *path, int follow, char *host, char *guest)
{
	static __thread char w1[2 * PATH_MAX], w2[2 * PATH_MAX];
	char cur[PATH_MAX];
	if (!path[0]) return -tux_errno(ENOENT);
	size_t plen = strlen(path);
	int want_dir = path[plen - 1] == '/';
	cur[0] = 0;
	if (path[0] != '/') {
		char base[PATH_MAX];
		if (dirfd == AT_FDCWD_L) strlcpy(base, tux_cwd, sizeof base);
		else {
			char hp[PATH_MAX];
			if (fcntl(dirfd, F_GETPATH, hp) < 0) return -tux_errno(EBADF);
			host_to_guest(hp, base);
		}
		if (strcmp(base, "/")) strlcpy(cur, base, sizeof cur);
	}
	if (plen >= sizeof w1) return -tux_errno(ENAMETOOLONG);
	char *work = w1, *other = w2;
	strlcpy(work, path, sizeof w1);
	char *p = work;
	int links = 0;
	for (;;) {
		while (*p == '/') p++;
		if (!*p) break;
		char *comp = p;
		while (*p && *p != '/') p++;
		size_t cl = p - comp;
		char save = *p;
		*p = 0;
		if (!strcmp(comp, ".")) { *p = save; continue; }
		if (!strcmp(comp, "..")) { pop_comp(cur); *p = save; continue; }
		if (strlen(cur) + cl + 2 >= sizeof cur) return -tux_errno(ENAMETOOLONG);
		strlcat(cur, "/", sizeof cur);
		strlcat(cur, comp, sizeof cur);
		*p = save;
		int proc_hit = 0;
		if (!strcmp(cur, "/proc")) {   // /proc wird beim Auflösen erzeugt und dann wie ein Mac-Pfad behandelt
			char pr[PATH_MAX];
			tux_proc_prepare(p, pr);
			strlcpy(cur, pr, sizeof cur);
			proc_hit = 1;
		}
		if (!strcmp(cur, "/run/user")) {
			// Laufzeitordner der Sitzung (XDG_RUNTIME_DIR mit dem Wayland-Socket) liegt auf dem Mac in /var/run/user;
			// /var/run des Linux-Baums zeigt auf /run, darum kommen beide Wege hier an
			strlcpy(cur, "/var/run/user", sizeof cur);
			proc_hit = 1;
		}
		if (tux_input_dir(cur, cur)) proc_hit = 1;   // /sys, /run/udev
		if (proc_hit || is_through(cur)) {
			// ab hier gilt der Mac: den Rest nur noch bereinigen, Verknüpfungen löst Darwin auf
			char rest[PATH_MAX];
			strlcpy(rest, p, sizeof rest);
			char *q = rest;
			while (*q) {
				while (*q == '/') q++;
				if (!*q) break;
				char *c = q;
				while (*q && *q != '/') q++;
				char sv = *q;
				*q = 0;
				if (!strcmp(c, "..")) pop_comp(cur);
				else if (strcmp(c, ".")) { strlcat(cur, "/", sizeof cur); strlcat(cur, c, sizeof cur); }
				*q = sv;
			}
			if (!strncmp(cur, "/dev/input", 10) && (cur[10] == 0 || cur[10] == '/')) {   // Gamepads (input.c)
				char t[PATH_MAX], tail[PATH_MAX];
				strlcpy(tail, cur + 10, sizeof tail);
				if (tux_input_dir("/dev/input", t)) { strlcat(t, tail, sizeof t); strlcpy(cur, t, sizeof cur); }
			}
			if (!strncmp(cur, "/dev/shm", 8) && (cur[8] == 0 || cur[8] == '/')) {
				// POSIX-Shared-Memory (shm_open, Firefox ohne memfd): Darwin hat kein /dev/shm, ein Ordner in /private/tmp tut es
				char t[PATH_MAX];
				mkdir("/private/tmp/.tux-shm", 01777);
				snprintf(t, sizeof t, "/private/tmp/.tux-shm%s", cur + 8);
				strlcpy(cur, t, sizeof cur);
			}
			goto done;
		}
		int last = 1;
		for (char *t = p; *t; t++) if (*t != '/') { last = 0; break; }
		if (!last || follow) {
			char hp[PATH_MAX], tgt[PATH_MAX];
			guest_to_host(cur, hp);
			ssize_t n = readlink(hp, tgt, sizeof tgt - 1);
			if (n >= 0) {
				if (++links > 40) return -tux_errno(ELOOP);
				tgt[n] = 0;
				pop_comp(cur);
				if (tgt[0] == '/') cur[0] = 0;
				// neuer Rest = Ziel + noch nicht gelesener Teil
				if (strlen(tgt) + strlen(p) + 2 >= sizeof w1) return -tux_errno(ENAMETOOLONG);
				snprintf(other, sizeof w1, "%s%s%s", tgt, "/", p);
				char *tmp = work; work = other; other = tmp;
				p = work;
			}
		}
	}
done:
	if (!cur[0]) strlcpy(cur, "/", sizeof cur);
	if (guest) strlcpy(guest, cur, PATH_MAX);
	guest_to_host(cur, host);
	fix_composition(host);
	if (want_dir && strcmp(cur, "/")) strlcat(host, "/", PATH_MAX);
	return 0;
}

#define PATH_(dirfd, p, follow) \
	char host[PATH_MAX]; \
	{ long _e = tux_resolve((int)(dirfd), (const char *)(p), (follow), host, NULL); if (_e < 0) return _e; }

// ---------------------------------------------------------------------------------------------
// Umrechnung von Strukturen und Flags
#ifdef TUX_ARM64
#define L_O_DIRECTORY 040000
#define L_O_NOFOLLOW 0100000
#else
#define L_O_DIRECTORY 0200000
#define L_O_NOFOLLOW 0400000
#endif

static int open_flags(long f)
{
	int d = (int)(f & 3);
	if (f & 0100) d |= O_CREAT;
	if (f & 0200) d |= O_EXCL;
	if (f & 0400) d |= O_NOCTTY;
	if (f & 01000) d |= O_TRUNC;
	if (f & 02000) d |= O_APPEND;
	if (f & 04000) d |= O_NONBLOCK;
	if (f & 04010000) d |= O_SYNC;
	if (f & L_O_DIRECTORY) d |= O_DIRECTORY;
	if (f & L_O_NOFOLLOW) d |= O_NOFOLLOW;
	if (f & 02000000) d |= O_CLOEXEC;
	return d;
}

struct lstat_t {   // struct stat von Linux
#ifdef TUX_ARM64
	uint64_t st_dev, st_ino;
	uint32_t st_mode, st_nlink, st_uid, st_gid;
	uint64_t st_rdev, pad1;
	int64_t st_size;
	int32_t st_blksize, pad2;
	int64_t st_blocks;
	int64_t st_atime_s, st_atime_ns, st_mtime_s, st_mtime_ns, st_ctime_s, st_ctime_ns;
	uint32_t unused[2];
#else
	uint64_t st_dev, st_ino, st_nlink;
	uint32_t st_mode, st_uid, st_gid, pad0;
	uint64_t st_rdev;
	int64_t st_size, st_blksize, st_blocks;
	int64_t st_atime_s, st_atime_ns, st_mtime_s, st_mtime_ns, st_ctime_s, st_ctime_ns;
	int64_t unused[3];
#endif
};

static void conv_stat(const struct stat *s, struct lstat_t *l)
{
	memset(l, 0, sizeof *l);
	l->st_dev = s->st_dev;
	l->st_ino = s->st_ino;
	l->st_mode = s->st_mode;
	l->st_nlink = s->st_nlink;
	l->st_uid = s->st_uid;
	l->st_gid = s->st_gid;
	unsigned ma = major(s->st_rdev), mi = minor(s->st_rdev);
	tux_gpu_rdev(s->st_mode, &ma, &mi);
	l->st_rdev = (ma & 0xfff) << 8 | (mi & 0xff) | (uint64_t)(mi & ~0xffu) << 12;   // Linux: 12 Bit Haupt-, 20 Bit Nebennummer
	l->st_size = s->st_size;
	l->st_blksize = s->st_blksize;
	l->st_blocks = s->st_blocks;
	l->st_atime_s = s->st_atimespec.tv_sec;
	l->st_atime_ns = s->st_atimespec.tv_nsec;
	l->st_mtime_s = s->st_mtimespec.tv_sec;
	l->st_mtime_ns = s->st_mtimespec.tv_nsec;
	l->st_ctime_s = s->st_ctimespec.tv_sec;
	l->st_ctime_ns = s->st_ctimespec.tv_nsec;
}

struct lstatx_t {  // struct statx
	uint32_t mask, blksize;
	uint64_t attributes;
	uint32_t nlink, uid, gid;
	uint16_t mode, pad;
	uint64_t ino, size, blocks, attributes_mask;
	struct { int64_t sec; uint32_t nsec; int32_t pad; } atime, btime, ctime, mtime;
	uint32_t rdev_major, rdev_minor, dev_major, dev_minor;
	uint64_t spare[14];
};

static void conv_statx(const struct stat *s, struct lstatx_t *x)
{
	memset(x, 0, sizeof *x);
	x->mask = 0x7ff;   // STATX_BASIC_STATS
	x->blksize = s->st_blksize;
	x->nlink = s->st_nlink;
	x->uid = s->st_uid;
	x->gid = s->st_gid;
	x->mode = s->st_mode;
	x->ino = s->st_ino;
	x->size = s->st_size;
	x->blocks = s->st_blocks;
	x->atime.sec = s->st_atimespec.tv_sec; x->atime.nsec = s->st_atimespec.tv_nsec;
	x->mtime.sec = s->st_mtimespec.tv_sec; x->mtime.nsec = s->st_mtimespec.tv_nsec;
	x->ctime.sec = s->st_ctimespec.tv_sec; x->ctime.nsec = s->st_ctimespec.tv_nsec;
	x->btime.sec = s->st_birthtimespec.tv_sec; x->btime.nsec = s->st_birthtimespec.tv_nsec;
	unsigned ma = major(s->st_rdev), mi = minor(s->st_rdev);
	tux_gpu_rdev(s->st_mode, &ma, &mi);
	x->rdev_major = ma; x->rdev_minor = mi;
	x->dev_major = major(s->st_dev); x->dev_minor = minor(s->st_dev);
}

static int clock_l2d(long c)
{
	switch (c) {
	case 0: return CLOCK_REALTIME;
	case 1: case 6: case 7: return CLOCK_MONOTONIC;   // auch COARSE und BOOTTIME
	case 4: return CLOCK_MONOTONIC_RAW;
	case 2: return CLOCK_PROCESS_CPUTIME_ID;
	case 3: return CLOCK_THREAD_CPUTIME_ID;
	case 5: return CLOCK_REALTIME;
	}
	// pthread_getcpuclockid/clock_getcpuclockid: ~Nummer << 3 | 4 (Thread) | Art; nur der eigene Thread und der eigene Prozess
	if ((int)c >= 0) return -1;
	int id = ~((int)c >> 3);
	if ((int)c & 4) return !id || id == tux_cur()->tid ? CLOCK_THREAD_CPUTIME_ID : -1;
	return !id || id == getpid() ? CLOCK_PROCESS_CPUTIME_ID : -1;
}

// ---------------------------------------------------------------------------------------------
// Terminal
struct ltermios { uint32_t iflag, oflag, cflag, lflag; uint8_t line; uint8_t cc[19]; };
struct bitmap { uint32_t l, d; };
static const struct bitmap imap[] = {{1, IGNBRK}, {2, BRKINT}, {4, IGNPAR}, {8, PARMRK}, {0x10, INPCK}, {0x20, ISTRIP},
    {0x40, INLCR}, {0x80, IGNCR}, {0x100, ICRNL}, {0x400, IXON}, {0x800, IXANY}, {0x1000, IXOFF}, {0x2000, IMAXBEL},
    {0x4000, IUTF8}, {0, 0}};
static const struct bitmap omap[] = {{1, OPOST}, {4, ONLCR}, {8, OCRNL}, {0x10, ONOCR}, {0x20, ONLRET}, {0, 0}};
static const struct bitmap lmap[] = {{1, ISIG}, {2, ICANON}, {8, ECHO}, {0x10, ECHOE}, {0x20, ECHOK}, {0x40, ECHONL},
    {0x80, NOFLSH}, {0x100, TOSTOP}, {0x200, ECHOCTL}, {0x400, ECHOPRT}, {0x800, ECHOKE}, {0x1000, FLUSHO},
    {0x4000, PENDIN}, {0x8000, IEXTEN}, {0, 0}};
static const struct bitmap cmap[] = {{0x40, CSTOPB}, {0x80, CREAD}, {0x100, PARENB}, {0x200, PARODD}, {0x400, HUPCL},
    {0x800, CLOCAL}, {0, 0}};
// Linux-Index im c_cc -> Darwin-Index
static const struct { int l, d; } ccmap[] = {{0, VINTR}, {1, VQUIT}, {2, VERASE}, {3, VKILL}, {4, VEOF}, {5, VTIME},
    {6, VMIN}, {8, VSTART}, {9, VSTOP}, {10, VSUSP}, {11, VEOL}, {12, VREPRINT}, {13, VDISCARD}, {14, VWERASE},
    {15, VLNEXT}, {16, VEOL2}, {-1, 0}};
static const struct { uint32_t l; speed_t d; } speeds[] = {{0, B0}, {1, B50}, {2, B75}, {3, B110}, {4, B134}, {5, B150},
    {6, B200}, {7, B300}, {8, B600}, {9, B1200}, {10, B1800}, {11, B2400}, {12, B4800}, {13, B9600}, {14, B19200},
    {15, B38400}, {0x1001, B57600}, {0x1002, B115200}, {0x1003, B230400}, {0, 0xffffffff}};

static uint32_t bits_d2l(const struct bitmap *m, tcflag_t d)
{
	uint32_t l = 0;
	for (; m->l; m++) if (d & m->d) l |= m->l;
	return l;
}
static tcflag_t bits_l2d(const struct bitmap *m, uint32_t l)
{
	tcflag_t d = 0;
	for (; m->l; m++) if (l & m->l) d |= m->d;
	return d;
}

static void termios_d2l(const struct termios *t, struct ltermios *l)
{
	memset(l, 0, sizeof *l);
	l->iflag = bits_d2l(imap, t->c_iflag);
	l->oflag = bits_d2l(omap, t->c_oflag);
	l->lflag = bits_d2l(lmap, t->c_lflag);
	l->cflag = bits_d2l(cmap, t->c_cflag);
	switch (t->c_cflag & CSIZE) {
	case CS5: break;
	case CS6: l->cflag |= 0x10; break;
	case CS7: l->cflag |= 0x20; break;
	default: l->cflag |= 0x30;
	}
	for (int i = 0; speeds[i].d != 0xffffffff; i++)
		if (speeds[i].d == t->c_ospeed) l->cflag |= speeds[i].l;
	for (int i = 0; ccmap[i].l >= 0; i++) l->cc[ccmap[i].l] = t->c_cc[ccmap[i].d];
}

static void termios_l2d(const struct ltermios *l, struct termios *t)
{
	t->c_iflag = bits_l2d(imap, l->iflag);
	t->c_oflag = bits_l2d(omap, l->oflag);
	t->c_lflag = bits_l2d(lmap, l->lflag);
	t->c_cflag = bits_l2d(cmap, l->cflag);
	switch (l->cflag & 0x30) {
	case 0: t->c_cflag |= CS5; break;
	case 0x10: t->c_cflag |= CS6; break;
	case 0x20: t->c_cflag |= CS7; break;
	default: t->c_cflag |= CS8;
	}
	speed_t sp = B38400;
	for (int i = 0; speeds[i].d != 0xffffffff; i++)
		if (speeds[i].l == (l->cflag & 0x100f)) sp = speeds[i].d;
	t->c_ispeed = t->c_ospeed = sp;
	for (int i = 0; ccmap[i].l >= 0; i++) t->c_cc[ccmap[i].d] = l->cc[ccmap[i].l];
}

static long do_ioctl(int fd, unsigned long req, void *arg)
{
	req = (uint32_t)req;   // Linux nimmt unsigned int; musl reicht int vorzeichenerweitert durch (TIOCGPTN, xterm ohne Pseudo-Terminal)
	if ((req >> 8 & 0xff) == 'E') return tux_input_ioctl(fd, (uint32_t)req, arg);   // EVIOC*
	long gr;
	if (tux_gpu_ioctl(fd, (uint32_t)req, arg, &gr)) return gr;
	switch (req) {
	case 0x5401: case 0x5402: case 0x5403: case 0x5404: {   // TCGETS, TCSETS, TCSETSW, TCSETSF
		struct termios t;
		if (req == 0x5401) {
			if (tcgetattr(fd, &t) < 0) return ERR();
			termios_d2l(&t, arg);
			return 0;
		}
		if (tcgetattr(fd, &t) < 0) return ERR();
		termios_l2d(arg, &t);
		return E(tcsetattr(fd, req == 0x5402 ? TCSANOW : req == 0x5403 ? TCSADRAIN : TCSAFLUSH, &t));
	}
	case 0x5413: case 0x5414: {   // TIOCGWINSZ, TIOCSWINSZ
		unsigned long dr = req == 0x5413 ? TIOCGWINSZ : TIOCSWINSZ;
		if (ioctl(fd, dr, arg) == 0) return 0;
		// Darwin: am ptmx-Master erst, wenn das Gegenstück einmal offen war (Linux sofort). Dann über das Gegenstück.
		char nm[128];
		if (errno != ENOTTY || ioctl(fd, TIOCPTYGNAME, nm) < 0) return -tux_errno(ENOTTY);
		int s = open(nm, O_RDWR | O_NOCTTY | O_NONBLOCK);
		if (s < 0) return ERR();
		long r = E(ioctl(s, dr, arg));
		close(s);
		return r;
	}
	case 0x80045430: {   // TIOCGPTN: Nummer des Gegenstücks (musl: ptsname -> /dev/pts/N)
		char nm[128];
		if (ioctl(fd, TIOCPTYGNAME, nm) < 0) return ERR();
		const char *d = nm + strlen(nm);
		while (d > nm && d[-1] >= '0' && d[-1] <= '9') d--;
		*(int *)arg = atoi(d);
		return 0;
	}
	case 0x40045431:   // TIOCSPTLCK: 0 = entsperren (unlockpt); Darwin will vorher grantpt
		if (*(int *)arg == 0) { ioctl(fd, TIOCPTYGRANT); return E(ioctl(fd, TIOCPTYUNLK)); }
		return 0;
	case 0x5441: {   // TIOCGPTPEER: Gegenstück direkt öffnen
		char nm[128];
		if (ioctl(fd, TIOCPTYGNAME, nm) < 0) return ERR();
		ioctl(fd, TIOCPTYGRANT); ioctl(fd, TIOCPTYUNLK);
		return E(open(nm, O_RDWR | O_NOCTTY | ((long)arg & 04000 ? O_NONBLOCK : 0)));
	}
	case 0x540F: { pid_t p = tcgetpgrp(fd); if (p < 0) return ERR(); *(int *)arg = p; return 0; }
	case 0x5410: return E(tcsetpgrp(fd, *(int *)arg));
	case 0x540E: return E(ioctl(fd, TIOCSCTTY, 0));
	case 0x5422: return E(ioctl(fd, TIOCNOTTY, 0));
	case 0x5429: { return -tux_errno(ENOTTY);   /* tcgetsid fehlt in PureDarwins libSystem */ }
	case 0x541B: {
		int n = tux_ino_pending(fd);
		if (n >= 0) { *(int *)arg = n; return 0; }
		return E(ioctl(fd, FIONREAD, arg));
	}
	case 0x5421: return E(ioctl(fd, FIONBIO, arg));
	case 0x5450: return E(fcntl(fd, F_SETFD, 0));            // FIONCLEX
	case 0x5451: return E(fcntl(fd, F_SETFD, FD_CLOEXEC));   // FIOCLEX
	case 0x540B: {   // TCFLSH
		int q = (long)arg == 0 ? TCIFLUSH : (long)arg == 1 ? TCOFLUSH : TCIOFLUSH;
		return E(tcflush(fd, q));
	}
	case 0x5409: return E(tcsendbreak(fd, 0));
	default:
		if (tux_trace) fprintf(stderr, "tux: ioctl 0x%lx nicht übersetzt\n", req);
		return -tux_errno(ENOTTY);
	}
}

// ---------------------------------------------------------------------------------------------
// brk
static uint8_t *brk_base, *brk_cur, *brk_end;

void tux_sys_init(void)
{
	size_t sz = 128UL << 20;
	brk_base = tux_mmap(NULL, sz, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_NORESERVE);
	if (brk_base == MAP_FAILED) brk_base = NULL;
	brk_cur = brk_base;
	brk_end = brk_base + sz;
	if (!getenv("HOME")) setenv("HOME", "/", 0);
}

// ---------------------------------------------------------------------------------------------
// Prozesse
// Befehlszeile für tux selbst, die das Linux-Programm path startet (für execve und vfork-Kinder). 0 oder -errno.
// canon muss so lange leben wie nargv.
long tux_exec_argv(const char *path, char **argv, char **nargv, int max, char *canon)
{
	char host[PATH_MAX];
	long e = tux_resolve(AT_FDCWD_L, path, 1, host, canon);
	if (e < 0) return e;
	struct stat st;
	if (stat(host, &st) != 0) return ERR();
	if (S_ISDIR(st.st_mode)) return -tux_errno(EACCES);
	if (access(host, X_OK) != 0) return -tux_errno(EACCES);
	// tux mit denselben Einstellungen noch einmal starten; der Gast sieht argv unverändert
	int k = 0;
	nargv[k++] = tux_self;
	nargv[k++] = "-r";
	nargv[k++] = tux_root;
	nargv[k++] = "-C";
	nargv[k++] = tux_cwd;
	nargv[k++] = "-0";
	nargv[k++] = argv && argv[0] ? argv[0] : (char *)path;
	int vf = tux_cur()->vf != NULL, ds = vf ? tux_pdeath_vf : tux_pdeath_sig;
	if (ds) {
		static __thread char pd[32];
		snprintf(pd, sizeof pd, "%d:%d", ds, vf ? getpid() : getppid());
		nargv[k++] = "-P";
		nargv[k++] = pd;
	}
	nargv[k++] = "--";
	nargv[k++] = canon;
	if (argv) for (int i = 1; argv[i] && k < max - 2; i++) nargv[k++] = argv[i];
	nargv[k] = NULL;
	return 0;
}

static long do_execve(const char *path, char **argv, char **envp)
{
	char canon[PATH_MAX], *nargv[1040];
	long e = tux_exec_argv(path, argv, nargv, 1040, canon);
	if (e < 0) return e;
	execve(tux_self, nargv, envp);
	return ERR();
}

static int sig_status_d2l(int st)
{
	if (WIFSIGNALED(st)) return (st & ~0x7f) | tux_sig_d2l(WTERMSIG(st));
	if (WIFSTOPPED(st)) return (tux_sig_d2l(WSTOPSIG(st)) << 8) | 0x7f;
	return st;
}

// ---------------------------------------------------------------------------------------------
// Verzeichnisse
struct ldirent { uint64_t ino; int64_t off; uint16_t reclen; uint8_t type; char name[]; };

// Kleine Puffer (Python zählt so nach vfork seine offenen Dateien auf, mit 280 Byte): Passt nicht alles aus einem Block hinein,
// bleibt die Leseposition vor dem Block, und hier steht, wie viele Einträge daraus schon ausgegeben sind. An den Eintrag selbst
// springen geht nicht: d_seekoff ist auf PureDarwins ext4 immer 0. lseek und ein neues open vergessen den Stand (dir_forget).
static int dir_skip[1024];
static void dir_forget(long fd) { if (fd >= 0 && fd < 1024) dir_skip[fd] = 0; }

static long do_getdents64(int fd, void *buf, size_t cnt)
{
	static __thread char dbuf[16384];
	// Darwin (getdirentries64, Nummer 344) liefert Einträge mit 64-Bit-Inode. Ein Linux-Eintrag ist höchstens
	// ein Viertel größer als der von Darwin, also nur so viel anfordern, dass alles in den Puffer passt.
	bool tiny = cnt < 2048 && fd >= 0 && fd < 1024;
	if (!tiny && cnt < 600) return -tux_errno(EINVAL);
	int skip = tiny ? dir_skip[fd] : 0, seen = 0;
	off_t start = tiny ? lseek(fd, 0, SEEK_CUR) : 0;
	size_t ask = tiny ? 4096 : cnt * 3 / 4 - 16;
	if (ask > sizeof dbuf) ask = sizeof dbuf;
	long basep = 0;
	int n = (int)syscall(344, fd, dbuf, ask, &basep);
	if (n < 0) return ERR();
	uint8_t *out = buf;
	size_t used = 0, off = 0;
	while (off < (size_t)n) {
		struct dirent *d = (struct dirent *)(dbuf + off);
		size_t nl = d->d_namlen;
		size_t rl = (sizeof(struct ldirent) + nl + 1 + 7) & ~7UL;
		off += d->d_reclen;
		if (d->d_ino == 0) continue;
		if (tiny) {
			if (seen < skip) { seen++; continue; }
			if (used + rl > cnt) {
				if (lseek(fd, start, SEEK_SET) < 0) return ERR();
				dir_skip[fd] = seen;
				return used ? (long)used : -tux_errno(EINVAL);
			}
			seen++;
		}
		struct ldirent *l = (struct ldirent *)(out + used);
		l->ino = d->d_ino;
		l->off = d->d_seekoff;
		l->reclen = rl;
		l->type = d->d_type == DT_SOCK && tux_input_fdpath(fd) ? DT_CHR : d->d_type;
		memcpy(l->name, d->d_name, nl);
		memset(l->name + nl, 0, rl - sizeof(struct ldirent) - nl);
		used += rl;
	}
	if (tiny && skip) {
		dir_skip[fd] = 0;
		if (!used && n > 0) return do_getdents64(fd, buf, cnt);   // der Block war genau aufgebraucht: 0 hieße Ende
	}
	return (long)used;
}

// Der angemeldete Mac-Benutzer steht nicht in /etc/passwd des Linux-Baums; dbus-daemon, Shells und viele Programme geben
// dann auf (getpwuid findet nichts). Fehlt der eigene Eintrag, bekommt das Programm eine Kopie mit ihm; die Datei bleibt,
// wie sie ist. Wer sie zum Schreiben öffnet (adduser, als root), sieht immer das Original.
static long with_own_id(int fd, int flags, int group)
{
	struct stat st;
	if (fstat(fd, &st) || st.st_size > (1 << 20)) return fd;
	char *b = malloc((size_t)st.st_size + 2);
	if (!b) return fd;
	ssize_t n = pread(fd, b, (size_t)st.st_size, 0);
	if (n < 0) { free(b); return fd; }
	b[n] = 0;
	unsigned id = group ? getgid() : getuid();
	for (char *l = b; l && *l; l = strchr(l, '\n'), l = l ? l + 1 : NULL) {   // name:x:id:...
		char *c = strchr(l, ':'), *e = l + strcspn(l, "\n");
		if (c && c < e && (c = strchr(c + 1, ':')) && c < e && strtoul(c + 1, NULL, 10) == id) { free(b); return fd; }
	}
	char add[PATH_MAX + 256], tmp[] = "/tmp/.tux-id-XXXXXX";
	if (group) snprintf(add, sizeof add, "macgroup%u:x:%u:\n", id, id);
	else {
		struct passwd *pw = getpwuid(id);
		const char *home = getenv("HOME");
		snprintf(add, sizeof add, "%s:x:%u:%u:%s:%s:/bin/sh\n", pw ? pw->pw_name : "user", id, getgid(),
		    pw && pw->pw_gecos ? pw->pw_gecos : "", pw && pw->pw_dir ? pw->pw_dir : home ? home : "/tmp");
	}
	int t = mkstemp(tmp);
	if (t < 0) { free(b); return fd; }
	unlink(tmp);
	fchmod(t, 0644);
	if (n && b[n - 1] != '\n') b[n++] = '\n';
	bool ok = write(t, b, (size_t)n) == n && write(t, add, strlen(add)) == (ssize_t)strlen(add);
	free(b);
	if (!ok) { close(t); return fd; }
	lseek(t, 0, SEEK_SET);
	fcntl(t, F_SETFD, flags & O_CLOEXEC ? FD_CLOEXEC : 0);
	dup2(t, fd);   // gleiche Nummer, die open unter Linux lieferte
	fcntl(fd, F_SETFD, flags & O_CLOEXEC ? FD_CLOEXEC : 0);
	close(t);
	return fd;
}

// open: /dev/ptmx gleich entsperren. Darwin lehnt ioctls wie TIOCSWINSZ am Master vor grantpt/unlockpt ab (ENOTTY),
// Linux nicht (foot setzt die Fenstergröße vor unlockpt).
static long open_host(const char *host, int flags, mode_t mode)
{
	long in;
	if (tux_input_open(host, flags, &in)) return in;
	int fd = open(host, flags, mode);
	if (fd < 0) return ERR();
	if (!strcmp(host, "/dev/ptmx")) { ioctl(fd, TIOCPTYGRANT); ioctl(fd, TIOCPTYUNLK); }
	size_t rl = strlen(tux_root);
	if (getuid() && (flags & (O_ACCMODE | O_DIRECTORY)) == O_RDONLY && !strncmp(host, tux_root, rl)) {
		if (!strcmp(host + rl, "/etc/passwd")) return with_own_id(fd, flags, 0);
		if (!strcmp(host + rl, "/etc/group")) return with_own_id(fd, flags, 1);
	}
	return fd;
}

// ---------------------------------------------------------------------------------------------
// Hauptschalter
// Darwin löscht x18 bei jeder Rückkehr aus einer Ausnahme (Seitenfehler, Zeitgeber). Nach mprotect hat jede Seite beim ersten
// Zugriff einen Minor-Fault; Linux-Code (musl find_sym) hält x18 dann gerade. Deshalb Seiten vorab einmal lesen.
void tux_touch(void *addr, size_t len, int prot)
{
#ifdef TUX_ARM64
	if (!(prot & PROT_READ) || len > ((size_t)1 << 30)) return;
	for (size_t o = 0; o < len; o += tux_page) (void)*(volatile uint8_t *)((uint8_t *)addr + o);
#endif
}

// Geteilte Abbildung ohne Schreibrecht: muss spätere Änderungen anderer Abbildungen zeigen, eine Kopie täte das nicht. Mit Ausführrecht gilt das
// für Code, der erst entsteht: Codegeneratoren (orc in GStreamer, libffi) bilden eine noch leere Datei zweimal ab, einmal schreibbar, einmal
// ausführbar. Steht schon etwas darin, ist es fertiger Code und geht den Weg mit den umgeschriebenen Systemaufrufen.
static int shared_view(int fd, int64_t off, uint64_t len, int prot)
{
	char buf[4096];
	ssize_t n;
	if (!(prot & PROT_EXEC)) return 1;
	for (uint64_t o = 0; o < len && (n = pread(fd, buf, sizeof buf, off + (int64_t)o)) > 0; o += (uint64_t)n)
		for (ssize_t i = 0; i < n; i++) if (buf[i]) return 0;
	return 1;
}

#ifdef TUX_P4K
#define sys_mmap tux_p4k_mmap
long tux_host_mmap(uint64_t addr, uint64_t len, int prot, int flags, int fd, int64_t off)
#else
static long sys_mmap(uint64_t addr, uint64_t len, int prot, int flags, int fd, int64_t off)
#endif
{
	if (!len) return -tux_errno(EINVAL);
	len = (len + tux_page - 1) & ~(tux_page - 1);
	int hf = 0;
	if (flags & 0x10) hf |= MAP_FIXED;
	hf |= (flags & 1) ? MAP_SHARED : MAP_PRIVATE;
	if (flags & 0x4000) hf |= MAP_NORESERVE;
	void *want = (void *)addr;
	if (flags & 0x100000) { hf &= ~MAP_FIXED; }   // MAP_FIXED_NOREPLACE
	if (flags & 0x20) {
#ifdef TUX_ARM64
		// Darwin arm64 verweigert Lesen+Schreiben+Ausführen (EACCES) ohne MAP_JIT; JIT-Compiler (SpiderMonkey) brauchen es
		if ((prot & (PROT_WRITE | PROT_EXEC)) == (PROT_WRITE | PROT_EXEC)) {
			// MAP_JIT verträgt weder MAP_FIXED noch MAP_SHARED: Adresse nur als Wunsch, bei Abweichung scheitern (Firefox probiert weiter)
			int fixed = (hf & MAP_FIXED) != 0;
			hf = (hf & ~(MAP_SHARED | MAP_FIXED)) | MAP_PRIVATE | 0x800;
			if (fixed && addr) munmap(want, len);   // MAP_FIXED ersetzt, was dort liegt (z. B. eine PROT_NONE-Reservierung)
			void *jp = tux_mmap(want, len, prot, hf | MAP_ANON);
			if (jp == MAP_FAILED) return ERR();
			(void)fixed;   // Abweichung vom Wunsch ist erlaubt: Aufrufer (SpiderMonkey) prüft und probiert weiter
			return (long)jp;
		}
#endif
		void *p = tux_mmap(want, len, prot, hf | MAP_ANON);
		if (p == MAP_FAILED && tux_trace) fprintf(stderr, "tux: mmap anon want=%p len=%llx prot=%d hf=%x -> %s\n", want, (unsigned long long)len, prot, hf | MAP_ANON, strerror(errno));
		if (p == MAP_FAILED) return ERR();
		if ((flags & 0x100000) && addr && p != want) { munmap(p, len); return -tux_errno(EEXIST); }
		return (long)p;
	}
	if ((flags & 1) && (prot & PROT_WRITE)) {
		// geteilte beschreibbare Abbildung: Darwin macht sie selbst
		if (off & (tux_page - 1)) return -tux_errno(EINVAL);
		void *p = mmap(want, len, prot, hf, fd, off);
		return p == MAP_FAILED ? ERR() : (long)p;
	}
	if ((flags & 1) && !(off & (tux_page - 1)) && shared_view(fd, off, len, prot)) {
		void *p = mmap(want, len, prot, hf, fd, off);
		if (p != MAP_FAILED) {
			struct stat st;   // hinter dem Dateiende gäbe es beim Vorablesen SIGBUS
			if (fstat(fd, &st) == 0 && st.st_size > off) tux_touch(p, (uint64_t)(st.st_size - off) < len ? (size_t)(st.st_size - off) : len, prot);
			return (long)p;
		}
	}
	// Dateiabbildung: Seiten sind hier größer als bei Linux, der Versatz passt oft nicht; deshalb
	// anonymen Speicher anlegen, die Datei hineinlesen und (bei Code) die Systemaufruf-Befehle umschreiben
	void *p = tux_mmap(want, len, PROT_READ | PROT_WRITE, (hf & ~MAP_SHARED) | MAP_PRIVATE | MAP_ANON);
	if (p == MAP_FAILED) return ERR();
	if ((flags & 0x100000) && addr && p != want) { munmap(p, len); return -tux_errno(EEXIST); }
	size_t got = 0;
	while (got < len) {
		ssize_t n = pread(fd, (char *)p + got, len - got, off + got);
		if (n < 0) { int e = errno; munmap(p, len); errno = e; return ERR(); }
		if (n == 0) break;
		got += n;
	}
	if (prot & PROT_EXEC) tux_patch_file(fd, (uint64_t)off, p, got);
	if (mprotect(p, len, prot) != 0) { int e = errno; munmap(p, len); errno = e; return ERR(); }
	tux_touch(p, len, prot);
	return (long)p;
}

#if defined(TUX_LOW) && !defined(TUX_P4K)
// MADV_DONTNEED: Linux liefert danach Nullen, und ART verlässt sich darauf (Halden und Markierungslisten). Darwins madvise
// verspricht das nicht, darum neuer Speicher an derselben Stelle. Code und Lücken bleiben, wie sie sind.
static long tux_dontneed(uint64_t a, uint64_t len)
{
	if (a & (tux_page - 1)) return -tux_errno(EINVAL);
	uint64_t end = (a + len + tux_page - 1) & ~(tux_page - 1);
	while (a < end) {
		mach_vm_address_t r = a;
		mach_vm_size_t sz = 0;
		vm_region_basic_info_data_64_t in;
		mach_msg_type_number_t c = VM_REGION_BASIC_INFO_COUNT_64;
		mach_port_t o = MACH_PORT_NULL;
		if (mach_vm_region(mach_task_self(), &r, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&in, &c, &o) != KERN_SUCCESS || r >= end) break;
		uint64_t from = r > a ? r : a, to = r + sz < end ? r + sz : end;
		if (!in.shared && !(in.protection & VM_PROT_EXECUTE) && in.protection != VM_PROT_NONE
		    && mmap((void *)from, to - from, in.protection & 7, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) == MAP_FAILED) return ERR();
		a = to;
	}
	return 0;
}
#endif

static long sys_mprotect(uint64_t addr, uint64_t len, int prot)
{
#ifdef TUX_P4K
	return tux_p4k_mprotect(addr, len, prot);
#endif
	if (addr & (tux_page - 1)) return -tux_errno(EINVAL);
	len = (len + tux_page - 1) & ~(tux_page - 1);
	if (prot & PROT_EXEC) {
		// Code, der erst jetzt ausführbar wird, umschreiben
		mprotect((void *)addr, len, PROT_READ | PROT_WRITE);
		tux_patch_range((void *)addr, len);
	}
	long r = E(mprotect((void *)addr, len, prot));
	if (r == 0) tux_touch((void *)addr, len, prot);
	return r;
}

// Bereichssperren (F_GETLK/F_SETLK/F_SETLKW und die F_OFD_-Fassungen). SQLite im WAL-Modus verlässt sich auf die Antwort von F_GETLK.
// Dateisysteme ohne Sperren: wie früher so tun, als gäbe es keine fremden.
static long file_lock(int fd, long cmd, void *arg)
{
	struct lflock { int16_t type, whence; int64_t start, len; int32_t pid; } *l = arg;
	static const int dcmd[] = {F_GETLK, F_SETLK, F_SETLKW}, dofd[] = {92, 90, 91};   // F_OFD_GETLK, F_OFD_SETLK, F_OFD_SETLKW
	static const short l2d[] = {F_RDLCK, F_WRLCK, F_UNLCK};
	if (!l) return -tux_errno(EFAULT);
	if (l->type < 0 || l->type > 2) return -tux_errno(EINVAL);
	int get = cmd == 5 || cmd == 36;
	struct flock d = {.l_start = l->start, .l_len = l->len, .l_type = l2d[l->type], .l_whence = l->whence};
	if (fcntl(fd, cmd >= 36 ? dofd[cmd - 36] : dcmd[cmd - 5], &d) < 0) {
		if (errno != ENOTSUP && errno != EOPNOTSUPP && errno != ENOTTY && errno != ENOSYS) return ERR();
		if (get) l->type = 2;
		return 0;
	}
	if (get) {
		if (d.l_type == F_UNLCK) l->type = 2;
		else *l = (struct lflock){d.l_type == F_RDLCK ? 0 : 1, d.l_whence, d.l_start, d.l_len, d.l_pid};
	}
	return 0;
}

static long fcntl_l2d(int fd, long cmd, long arg)
{
	switch (cmd) {
	case 0: { long n = E(fcntl(fd, F_DUPFD, (int)arg)); if (n >= 0) tux_fdx_dup(fd, (int)n); return n; }
	case 1: return E(fcntl(fd, F_GETFD));
	case 2: return E(fcntl(fd, F_SETFD, (int)arg));
	case 1030: { long n = E(fcntl(fd, F_DUPFD_CLOEXEC, (int)arg)); if (n >= 0) tux_fdx_dup(fd, (int)n); return n; }
	case 3: {
		long f = fcntl(fd, F_GETFL);
		if (f < 0) return ERR();
		long l = f & 3;
		if (f & O_NONBLOCK) l |= 04000;
		if (f & O_APPEND) l |= 02000;
		return l;
	}
	case 4: {
		int d = 0;
		if (arg & 04000) d |= O_NONBLOCK;
		if (arg & 02000) d |= O_APPEND;
		return E(fcntl(fd, F_SETFL, d));
	}
	case 5: case 6: case 7: case 36: case 37: case 38: return file_lock(fd, cmd, (void *)arg);
	case 1031: case 1032: return 65536;  // F_SETPIPE_SZ, F_GETPIPE_SZ
	case 1033: case 1034: {
		// F_ADD_SEALS/F_GET_SEALS: Siegel einer memfd stehen als erweitertes Attribut an der Datei, damit auch ein
		// Prozess sie sieht, der das fd über einen Socket bekommt (Firefox prüft F_SEAL_WRITE, bevor es
		// schreibgeschütztes Shared Memory einblendet). Erzwungen werden sie nicht.
		uint32_t seals = 0;
		ssize_t n = fgetxattr(fd, "org.clokeos.tux.seals", &seals, sizeof seals, 0, 0);
		if (n != sizeof seals) {
			// keine memfd von tux (z. B. POSIX-shm-Datei oder Datei aus einem anderen tux-Lauf): reguläre Dateien gelten als
			// versiegelt, sonst lehnt Firefox die Übergabe ("Shared memory PlatformHandle is not safe to map") ab
			struct stat sb;
			if (fstat(fd, &sb) == 0 && S_ISREG(sb.st_mode)) return cmd == 1034 ? 0xf : 0;
			return -tux_errno(EINVAL);
		}
		if (cmd == 1034) return seals;
		if (seals & 1) return -tux_errno(EPERM);              // F_SEAL_SEAL
		seals |= (uint32_t)arg;
		if (fsetxattr(fd, "org.clokeos.tux.seals", &seals, sizeof seals, 0, 0) != 0) return ERR();
		return 0;
	}
	default: return -tux_errno(EINVAL);
	}
}

static void tv_from_l(const int64_t *l, struct timeval *d) { d->tv_sec = l[0]; d->tv_usec = l[1]; }
static void tv_to_l(const struct timeval *d, int64_t *l) { l[0] = d->tv_sec; l[1] = d->tv_usec; }

static long syscall_inner(tux_regs *r);
// Welche Datei liegt wo (nur für Absturzmeldungen): mmap mit Datei merkt sich Adresse, Länge, Dateiabstand und Pfad
static struct { uint64_t a, n, off; char *path; } maps[2048];
static int nmaps;
static pthread_mutex_t maps_m = PTHREAD_MUTEX_INITIALIZER;
static void map_note(uint64_t a, uint64_t n, uint64_t off, int fd)
{
	char hp[PATH_MAX];
	if (fcntl(fd, F_GETPATH, hp) < 0) return;
	pthread_mutex_lock(&maps_m);
	int i = 0;
	for (; i < nmaps; i++) if (maps[i].a == a) break;   // gleiche Adresse neu belegt: ersetzen
	if (i == nmaps && nmaps < 2048) nmaps++;
	if (i < nmaps) {
		free(maps[i].path);
		maps[i].a = a; maps[i].n = n; maps[i].off = off; maps[i].path = strdup(hp);
	}
	pthread_mutex_unlock(&maps_m);
}
// Datei zu einer Adresse; *off = Abstand in der Datei. NULL, wenn unbekannt.
const char *tux_map_find(uint64_t a, uint64_t *off)
{
	for (int i = 0; i < nmaps; i++)
		if (a >= maps[i].a && a < maps[i].a + maps[i].n) { *off = a - maps[i].a + maps[i].off; return maps[i].path; }
	return NULL;
}

// poll: Bits wie unter Linux. Darwin meldet bei lesbaren Pipes auch POLLPRI; Linux nur bei dringenden Daten (TCP).
// Firefox hielt das für eine Störung, baute seine Weck-Pipe neu und drehte sich im Kreis. Außerdem liegen
// POLLWRNORM/POLLWRBAND/POLLRDHUP bei Linux auf anderen Bits.
static long tux_poll(struct pollfd *f, nfds_t n, int ms)
{
	short lev[256];
	nfds_t m = n < 256 ? n : 256;
	for (nfds_t i = 0; i < m; i++) {
		short e = f[i].events, d = e & (POLLIN | POLLPRI | POLLOUT | POLLRDNORM | POLLRDBAND);
		if (e & 0x100) d |= POLLWRNORM;
		if (e & 0x200) d |= POLLWRBAND;
		lev[i] = e;
		f[i].events = d;
	}
	long r = poll(f, n, ms);
	int e = errno;
	long cnt = 0;
	for (nfds_t i = 0; i < m; i++) {
		short d = f[i].revents, l = d & (POLLIN | POLLOUT | POLLERR | POLLHUP | POLLNVAL | POLLRDNORM | POLLRDBAND);
		f[i].events = lev[i];
		if (d & POLLPRI) {
			struct stat st;
			if (fstat(f[i].fd, &st) == 0 && S_ISSOCK(st.st_mode) && sockatmark(f[i].fd) == 1) l |= POLLPRI;
		}
		if ((d & POLLOUT) && (lev[i] & 0x100)) l |= 0x100;
		if ((d & POLLWRBAND) && (lev[i] & 0x200)) l |= 0x200;
		if ((d & POLLHUP) && (lev[i] & 0x2000)) l |= 0x2000;   // POLLRDHUP
		if (!(lev[i] & POLLOUT)) l &= ~POLLOUT;
		f[i].revents = l;
		if (l) cnt++;
		if (tux_trace > 1 && l) fprintf(stderr, "tux[%d]:   poll fd %d events %x revents %x\n", getpid(), f[i].fd, lev[i], l);
	}
	if (r < 0) { errno = e; return ERR(); }
	return n <= 256 ? cnt : r;
}

// TUX_DUMP=<Sekunden>: meldet regelmäßig je Thread den Namen (PR_SET_NAME) und den Aufruf, in dem er gerade steckt.
// Damit lässt sich sehen, worauf ein hängendes Programm wartet (z.B. Firefox' Threads "Renderer", "RenderBackend").
#define DUMP_MAX 256
static struct dumpslot { long tid, nr; uint64_t a[3]; time_t since; unsigned long calls; char name[16]; } dumps[DUMP_MAX];
static __thread struct dumpslot *dslot;
static __thread pid_t dslot_pid;
static int dump_secs = -1;
static pid_t dump_pid;

static void *dump_thread(void *arg)
{
	(void)arg;
	for (;;) {
		sleep((unsigned)dump_secs);
		time_t now = time(NULL);
		for (int i = 0; i < DUMP_MAX; i++) {
			struct dumpslot *d = &dumps[i];
			if (!d->tid) continue;
			fprintf(stderr, "tux-dump[%d.%ld] %-15s %s %ld(%llx, %llx, %llx) seit %lds, %lu Aufrufe\n", getpid(), d->tid, d->name,
			    d->nr >= 0 ? "in" : "außerhalb", d->nr >= 0 ? d->nr : -1 - d->nr, (unsigned long long)d->a[0],
			    (unsigned long long)d->a[1], (unsigned long long)d->a[2], (long)(now - d->since), d->calls);
		}
	}
	return NULL;
}

static struct dumpslot *dump_enter(tux_regs *r)
{
	if (dump_secs < 0) { const char *e = getenv("TUX_DUMP"); dump_secs = e ? atoi(e) : 0; }
	if (!dump_secs) return NULL;
	pid_t pid = getpid();
	if (dump_pid != pid) {   // erster Aufruf, auch nach fork: der Melde-Thread fehlt im Kind
		dump_pid = pid;
		memset(dumps, 0, sizeof(dumps));
		sigset_t all, old;
		sigfillset(&all);
		pthread_sigmask(SIG_SETMASK, &all, &old);
		pthread_t t;
		if (!pthread_create(&t, NULL, dump_thread, NULL)) pthread_detach(t);
		pthread_sigmask(SIG_SETMASK, &old, NULL);
	}
	if (dslot_pid != pid) {
		dslot = NULL;
		dslot_pid = pid;
		for (int i = 0; i < DUMP_MAX && !dslot; i++)
			if (__sync_bool_compare_and_swap(&dumps[i].tid, 0, (long)tux_cur()->tid)) dslot = &dumps[i];
	}
	if (dslot) {
		dslot->nr = (long)r->nr;
		memcpy(dslot->a, r->a, sizeof(dslot->a));
		dslot->since = time(NULL);
		dslot->calls++;
	}
	return dslot;
}

long tux_syscall(tux_regs *r)
{
	long v;
	if (tux_cur()->vf && tux_vfork_syscall(r, &v)) {
		if (tux_trace > 1 || (tux_trace_nr_on && r->nr < 512 && tux_trace_nr[r->nr]))
			fprintf(stderr, "tux[%d]: vfork-Kind %ld(%llx, %llx, %llx) -> %ld\n", getpid(), (long)r->nr,
			    (unsigned long long)r->a[0], (unsigned long long)r->a[1], (unsigned long long)r->a[2], v);
		return v;
	}
	struct dumpslot *d = dump_enter(r);
	v = syscall_inner(r);
	if (d) { d->nr = -1 - d->nr; d->since = time(NULL); }
	if (tux_cur()->vf) tux_vfork_after(r, v);
	if (tux_trace > 1) fprintf(stderr, "tux[%d.%ld]:   -> %ld\n", getpid(), (long)tux_cur()->tid, v);
	else if (tux_trace_nr_on && r->nr < 512 && tux_trace_nr[r->nr])   // TUX_TRACE_NR: nur ausgewählte Aufrufe, eine Zeile
		fprintf(stderr, "tux[%d.%ld]: syscall %ld(%llx, %llx, %llx, %llx, %llx, %llx) -> %ld\n", getpid(), (long)tux_cur()->tid, (long)r->nr,
		    (unsigned long long)r->a[0], (unsigned long long)r->a[1], (unsigned long long)r->a[2], (unsigned long long)r->a[3],
		    (unsigned long long)r->a[4], (unsigned long long)r->a[5], v);
	if (tux_trace_nr_on && r->nr == N_execve && v < 0 && r->a[0]) fprintf(stderr, "tux[%d]:   execve \"%.200s\" schlug fehl\n", getpid(), (const char *)r->a[0]);
	return v;
}

// preadv/pwritev fehlen in der libSystem von PureDarwin: je Vektorelement pread/pwrite, bei kurzem Ergebnis oder Fehler Schluss
static long tux_pvec(int fd, struct iovec *iov, int n, off_t off, int wr)
{
	long tot = 0;
	for (int i = 0; i < n; i++) {
		if (!iov[i].iov_len) continue;
		ssize_t k = wr ? pwrite(fd, iov[i].iov_base, iov[i].iov_len, off + tot) : pread(fd, iov[i].iov_base, iov[i].iov_len, off + tot);
		if (k < 0) return tot ? tot : -tux_errno(errno);
		tot += k;
		if ((size_t)k < iov[i].iov_len) break;
	}
	return tot;
}

static long syscall_inner(tux_regs *r)
{
	uint64_t a0 = r->a[0], a1 = r->a[1], a2 = r->a[2], a3 = r->a[3], a4 = r->a[4], a5 = r->a[5];
	long nr = (long)r->nr;
	if (tux_trace > 1) fprintf(stderr, "tux[%d.%ld]: syscall %ld(%llx, %llx, %llx)\n", getpid(), (long)tux_cur()->tid, nr, (unsigned long long)a0,
	    (unsigned long long)a1, (unsigned long long)a2);
	switch (nr) {
	case N_read: { long x; if (tux_fdx_read((int)a0, (void *)a1, a2, &x)) return x; return E(read((int)a0, (void *)a1, a2)); }
	case N_write: { long x; if (tux_fdx_write((int)a0, (void *)a1, a2, &x)) return x; return E(write((int)a0, (void *)a1, a2)); }
	case N_readv: return E(readv((int)a0, (void *)a1, (int)a2));
	case N_writev: return E(writev((int)a0, (void *)a1, (int)a2));
	case N_pread64: return E(pread((int)a0, (void *)a1, a2, a3));
	case N_pwrite64: return E(pwrite((int)a0, (void *)a1, a2, a3));
	case N_preadv: case N_preadv2: return tux_pvec((int)a0, (struct iovec *)a1, (int)a2, (off_t)a3, 0);   // Flags von preadv2 (RWF_*) sind nur Hinweise
	case N_pwritev: case N_pwritev2: return tux_pvec((int)a0, (struct iovec *)a1, (int)a2, (off_t)a3, 1);
	case N_lseek: dir_forget(a0); return E(lseek((int)a0, a1, (int)a2));
	case N_close: tux_fdx_close((int)a0); return E(close((int)a0));
	case N_dup: { long n = E(dup((int)a0)); if (n >= 0) tux_fdx_dup((int)a0, (int)n); return n; }
#ifdef TUX_X86_64
	case N_dup2: { if (a0 != a1) tux_fdx_close((int)a1); long n = E(dup2((int)a0, (int)a1)); if (n >= 0 && a0 != a1) tux_fdx_dup((int)a0, (int)a1); return n; }
#endif
	case N_dup3: {
		if (a0 == a1) return -tux_errno(EINVAL);
		tux_fdx_close((int)a1);
		long n = E(dup2((int)a0, (int)a1));
		if (n >= 0) tux_fdx_dup((int)a0, (int)a1);
		if (n >= 0 && (a2 & 02000000)) fcntl((int)a1, F_SETFD, FD_CLOEXEC);
		return n;
	}
	case N_fcntl: return fcntl_l2d((int)a0, a1, a2);
	case N_ioctl: return do_ioctl((int)a0, a1, (void *)a2);
	case N_flock: return E(flock((int)a0, (int)a1));
	case N_fsync: case N_fdatasync: return E(fsync((int)a0));
	case N_sync: sync(); return 0;
	case N_ftruncate: return E(ftruncate((int)a0, a1));
	case N_fchmod: return E(fchmod((int)a0, a1));
	case N_fchown: return E(fchown((int)a0, a1, a2));
	case N_fchdir: {
		char hp[PATH_MAX];
		if (fcntl((int)a0, F_GETPATH, hp) < 0) return -tux_errno(EBADF);
		host_to_guest(hp, tux_cwd);
		return 0;
	}
	case N_chdir: {
		char g[PATH_MAX];
		PATH_(AT_FDCWD_L, a0, 1);
		struct stat st;
		if (stat(host, &st) != 0) return ERR();
		if (!S_ISDIR(st.st_mode)) return -tux_errno(ENOTDIR);
		tux_resolve(AT_FDCWD_L, (const char *)a0, 1, host, g);
		strlcpy(tux_cwd, g, sizeof tux_cwd);
		return 0;
	}
	case N_getcwd: {
		size_t n = strlen(tux_cwd) + 1;
		if (n > a1) return -tux_errno(ERANGE);
		memcpy((void *)a0, tux_cwd, n);
		return n;
	}
#ifdef TUX_X86_64
	case N_open: { PATH_(AT_FDCWD_L, a0, !(a1 & L_O_NOFOLLOW)); long f = open_host(host, open_flags(a1), (mode_t)a2); dir_forget(f); return f; }
	case N_creat: { PATH_(AT_FDCWD_L, a0, 1); return E(open(host, O_WRONLY | O_CREAT | O_TRUNC, (mode_t)a1)); }
	case N_access: { PATH_(AT_FDCWD_L, a0, 1); return E(access(host, (int)a1)); }
	case N_stat: { PATH_(AT_FDCWD_L, a0, 1); struct stat s; if (stat(host, &s)) return ERR(); tux_input_stat(host, -1, &s); conv_stat(&s, (void *)a1); return 0; }
	case N_lstat: { PATH_(AT_FDCWD_L, a0, 0); struct stat s; if (lstat(host, &s)) return ERR(); tux_input_stat(host, -1, &s); conv_stat(&s, (void *)a1); return 0; }
	case N_mkdir: { PATH_(AT_FDCWD_L, a0, 0); return E(mkdir(host, (mode_t)a1)); }
	case N_rmdir: { PATH_(AT_FDCWD_L, a0, 0); return E(rmdir(host)); }
	case N_unlink: { PATH_(AT_FDCWD_L, a0, 0); return E(unlink(host)); }
	case N_chmod: { PATH_(AT_FDCWD_L, a0, 1); return E(chmod(host, (mode_t)a1)); }
	case N_chown: { PATH_(AT_FDCWD_L, a0, 1); return E(chown(host, a1, a2)); }
	case N_lchown: { PATH_(AT_FDCWD_L, a0, 0); return E(lchown(host, a1, a2)); }
	case N_rename: {
		PATH_(AT_FDCWD_L, a0, 0);
		char h2[PATH_MAX];
		long e = tux_resolve(AT_FDCWD_L, (const char *)a1, 0, h2, NULL);
		if (e < 0) return e;
		return E(rename(host, h2));
	}
	case N_link: {
		PATH_(AT_FDCWD_L, a0, 0);
		char h2[PATH_MAX];
		long e = tux_resolve(AT_FDCWD_L, (const char *)a1, 0, h2, NULL);
		if (e < 0) return e;
		return E(link(host, h2));
	}
	case N_symlink: { PATH_(AT_FDCWD_L, a1, 0); return E(symlink((const char *)a0, host)); }
	case N_readlink: goto readlink_common;
	case N_pipe: {
		int fds[2];
		if (pipe(fds)) return ERR();
		((int *)a0)[0] = fds[0];
		((int *)a0)[1] = fds[1];
		return 0;
	}
	case N_poll: {
		return tux_poll((struct pollfd *)a0, (nfds_t)a1, (int)a2);
	}
	case N_select: goto select_common;
	case N_getdents: return -tux_errno(ENOSYS);
	case N_fork: case N_vfork: {
		tux_gs_before_fork();
		pid_t p = fork();
		if (p == 0) tux_threads_after_fork();
		return p < 0 ? ERR() : p;
	}
	case N_pause: { sigset_t s; sigemptyset(&s); sigsuspend(&s); return -tux_errno(EINTR); }
	case N_alarm: return alarm((unsigned)a0);
	case N_getpgrp: return getpgrp();
	case N_time: { time_t t = time(NULL); if (a0) *(int64_t *)a0 = t; return t; }
	case N_utimes: return -tux_errno(ENOSYS);
	case N_arch_prctl: return tux_arch_prctl(r, a0, a1);
#endif
	case N_openat: { PATH_(a0, a1, !(a2 & L_O_NOFOLLOW)); long f = open_host(host, open_flags(a2), (mode_t)a3); dir_forget(f); return f; }
	case N_faccessat: case N_faccessat2: { PATH_(a0, a1, !(a3 & 0x100)); return E(access(host, (int)a2)); }
	case N_mkdirat: { PATH_(a0, a1, 0); return E(mkdir(host, (mode_t)a2)); }
	case N_mknodat: {
		PATH_(a0, a1, 0);
		if ((a2 & S_IFMT) == S_IFIFO) return E(mkfifo(host, a2 & 07777));
		return E(mknod(host, a2, a3));
	}
	case N_unlinkat: { PATH_(a0, a1, 0); return E((a2 & 0x200) ? rmdir(host) : unlink(host)); }
	case N_symlinkat: { PATH_(a1, a2, 0); return E(symlink((const char *)a0, host)); }
	case N_linkat: {
		PATH_(a0, a1, 0);
		char h2[PATH_MAX];
		long e = tux_resolve((int)a2, (const char *)a3, 0, h2, NULL);
		if (e < 0) return e;
		return E(link(host, h2));
	}
	case N_renameat: case N_renameat2: {
		PATH_(a0, a1, 0);
		char h2[PATH_MAX];
		long e = tux_resolve((int)a2, (const char *)a3, 0, h2, NULL);
		if (e < 0) return e;
		if (nr == N_renameat2 && a4) {
			if (a4 & 1) { struct stat s; if (lstat(h2, &s) == 0) return -tux_errno(EEXIST); }   // RENAME_NOREPLACE
			else return -tux_errno(EINVAL);
		}
		return E(rename(host, h2));
	}
	case N_fchmodat: { PATH_(a0, a1, !(a3 & 0x100)); return E(chmod(host, (mode_t)a2)); }
	case N_fchownat: { PATH_(a0, a1, !(a4 & 0x100)); return E(lchown(host, a2, a3)); }
	case N_newfstatat: {
		struct stat s;
		int rc;
		if ((a3 & 0x1000) && !*(const char *)a1) { rc = fstat((int)a0, &s); if (!rc) tux_input_stat(NULL, (int)a0, &s); }
		else { PATH_(a0, a1, !(a3 & 0x100)); rc = (a3 & 0x100) ? lstat(host, &s) : stat(host, &s); if (!rc) tux_input_stat(host, -1, &s); }
		if (rc) return ERR();
		conv_stat(&s, (void *)a2);
		return 0;
	}
	case N_statx: {
		struct stat s;
		if ((a2 & 0x1000) && !*(const char *)a1) { if (fstat((int)a0, &s)) return ERR(); tux_input_stat(NULL, (int)a0, &s); }
		else { PATH_(a0, a1, !(a2 & 0x100)); if ((a2 & 0x100) ? lstat(host, &s) : stat(host, &s)) return ERR(); tux_input_stat(host, -1, &s); }
		conv_statx(&s, (void *)a4);
		return 0;
	}
	case N_fstat: { struct stat s; if (fstat((int)a0, &s)) return ERR(); tux_input_stat(NULL, (int)a0, &s); conv_stat(&s, (void *)a1); return 0; }
	case N_readlinkat:
	readlink_common: {
		long dirfd = nr == N_readlinkat ? (long)a0 : AT_FDCWD_L;
		const char *path = (const char *)(nr == N_readlinkat ? a1 : a0);
		char *buf = (char *)(nr == N_readlinkat ? a2 : a1);
		size_t sz = nr == N_readlinkat ? a3 : a2;
		const char *special = !strcmp(path, "/proc/self/exe") ? tux_exe : !strcmp(path, "/proc/self/cwd") ? tux_cwd :
		    !strcmp(path, "/proc/self/root") ? "/" : NULL;
		if (special) {
			size_t n = strlen(special);
			if (n > sz) n = sz;
			memcpy(buf, special, n);
			return n;
		}
		// /proc/self/fd/N (und /proc/<pid>/fd/N): Pfad der Datei hinter dem Deskriptor, z. B. für ttyname
		int fdn;
		if ((sscanf(path, "/proc/self/fd/%d", &fdn) == 1) || (sscanf(path, "/proc/%*d/fd/%d", &fdn) == 1)) {
			char hp[PATH_MAX], gp[PATH_MAX];
			if (fcntl(fdn, F_GETPATH, hp) < 0) {
				// Pipe, Socket usw. haben keinen Pfad; Linux zeigt dort pipe:[Nummer] und socket:[Nummer]
				struct stat fst;
				if (fstat(fdn, &fst) < 0) return -tux_errno(ENOENT);
				snprintf(gp, sizeof gp, "%s:[%llu]", S_ISSOCK(fst.st_mode) ? "socket" : S_ISFIFO(fst.st_mode) ? "pipe" : "anon_inode",
				    (unsigned long long)fst.st_ino);
			} else host_to_guest(hp, gp);
			size_t n = strlen(gp);
			if (n > sz) n = sz;
			memcpy(buf, gp, n);
			return n;
		}
		PATH_(dirfd, path, 0);
		return E(readlink(host, buf, sz));
	}
	case N_truncate: { PATH_(AT_FDCWD_L, a0, 1); return E(truncate(host, a1)); }
	case N_statfs: case N_fstatfs: {
		struct statfs s;
		int rc;
		if (nr == N_statfs) { PATH_(AT_FDCWD_L, a0, 1); rc = statfs(host, &s); } else rc = fstatfs((int)a0, &s);
		if (rc) return ERR();
		struct { int64_t type, bsize, blocks, bfree, bavail, files, ffree; int32_t fsid[2]; int64_t namelen, frsize, flags, spare[4]; } *l = (void *)a1;
		memset(l, 0, sizeof *l);
		l->type = 0xEF53;
		l->bsize = s.f_bsize;
		l->blocks = s.f_blocks;
		l->bfree = s.f_bfree;
		l->bavail = s.f_bavail;
		l->files = s.f_files;
		l->ffree = s.f_ffree;
		l->namelen = 255;
		l->frsize = s.f_bsize;
		return 0;
	}
	case N_utimensat: {
		struct timespec ts[2];
		struct timespec *tp = NULL;
		if (a2) {
			memcpy(ts, (void *)a2, sizeof ts);
			for (int i = 0; i < 2; i++) {
				if (ts[i].tv_nsec == ((1 << 30) - 1)) ts[i].tv_nsec = UTIME_NOW;
				else if (ts[i].tv_nsec == ((1 << 30) - 2)) ts[i].tv_nsec = UTIME_OMIT;
			}
			tp = ts;
		}
		if (!a1) return E(futimens((int)a0, tp));
		PATH_(a0, a1, !(a3 & 0x100));
		return E(utimensat(AT_FDCWD, host, tp, (a3 & 0x100) ? AT_SYMLINK_NOFOLLOW : 0));
	}
	case N_getdents64: return do_getdents64((int)a0, (void *)a1, a2);
	case N_pipe2: {
		int fds[2];
		if (pipe(fds)) return ERR();
		if (a1 & 02000000) { fcntl(fds[0], F_SETFD, FD_CLOEXEC); fcntl(fds[1], F_SETFD, FD_CLOEXEC); }
		if (a1 & 04000) { fcntl(fds[0], F_SETFL, O_NONBLOCK); fcntl(fds[1], F_SETFL, O_NONBLOCK); }
		((int *)a0)[0] = fds[0];
		((int *)a0)[1] = fds[1];
		return 0;
	}
	case N_close_range: {
		if (a0 > a1) return -tux_errno(EINVAL);
		for (unsigned long f = a0; f <= a1 && f < 1024; f++) {
			// CLOSE_RANGE_CLOEXEC: nur vormerken. glib und glycin (GTKs Bildlader) geben danach noch Nummern an ihr Kind weiter
			if (a2 & 4) {
				int o = fcntl((int)f, F_GETFD);
				if (o >= 0) fcntl((int)f, F_SETFD, o | FD_CLOEXEC);
			} else { tux_fdx_close((int)f); close((int)f); }
		}
		return 0;
	}
	case N_ppoll: {
		int ms = -1;
		if (a2) { const struct timespec *t = (void *)a2; ms = t->tv_sec * 1000 + (t->tv_nsec + 999999) / 1000000; }
		return tux_poll((struct pollfd *)a0, (nfds_t)a1, ms);
	}
	case N_pselect6:
	select_common: {
		struct timeval tv, *tvp = NULL;
		if (nr == N_pselect6 && a4) {
			const struct timespec *t = (void *)a4;
			tv.tv_sec = t->tv_sec;
			tv.tv_usec = (t->tv_nsec + 999) / 1000;
			tvp = &tv;
		} else if (nr != N_pselect6 && a4) {
			tv_from_l((int64_t *)a4, &tv);
			tvp = &tv;
		}
		return E(select((int)a0, (void *)a1, (void *)a2, (void *)a3, tvp));
	}
	case N_sendfile: {
		// mit Zeiger auf die Leseposition (a2): ab dort lesen, ihn weiterrücken und die Position der Datei selbst lassen.
		// Swifts Foundation kopiert Dateien so und wartet, bis er am Ende steht
		char b[16384];
		int64_t *pos = (int64_t *)a2;
		size_t tot = 0, want = a3;
		while (tot < want) {
			size_t k = want - tot < sizeof b ? want - tot : sizeof b;
			ssize_t n = pos ? pread((int)a1, b, k, *pos) : read((int)a1, b, k);
			if (n < 0) return tot ? (long)tot : ERR();
			if (!n) break;
			ssize_t w = write((int)a0, b, n);
			if (w < 0) {   // nichts geschrieben: das Gelesene zurückgeben, sonst fehlt es beim nächsten Versuch (EAGAIN an Sockets)
				int e = errno;
				if (!pos) lseek((int)a1, -n, SEEK_CUR);
				errno = e;
				return tot ? (long)tot : ERR();
			}
			if (pos) *pos += w;
			tot += w;
			if (w < n) {   // Ziel nimmt gerade nicht mehr an: den Rest noch nicht als gelesen zählen
				if (!pos) lseek((int)a1, w - n, SEEK_CUR);
				break;
			}
		}
		return tot;
	}
	// Speicher
	case N_mmap: {
		long v = sys_mmap(a0, a1, (int)a2, (int)a3, (int)a4, a5);
		if (v > 0 && !(a3 & 0x20) && (int)a4 >= 0) map_note((uint64_t)v, a1, a5, (int)a4);   // nicht MAP_ANONYMOUS
		return v;
	}
	case N_munmap:
		// ein Thread, der seinen eigenen Stapel freigibt (musl: __unmapself), würde sich den Boden wegziehen
		if ((uintptr_t)*r->sp >= a0 && (uintptr_t)*r->sp < a0 + a1) {
			tux_cur()->defer_addr = a0;   // thread_finish gibt ihn frei, sobald der pthread auf eigenem Stapel läuft
			tux_cur()->defer_len = (a1 + TUX_GPAGE - 1) & ~(TUX_GPAGE - 1);
			return 0;
		}
#ifdef TUX_P4K
		return tux_p4k_munmap(a0, a1);
#endif
		return E(munmap((void *)a0, (a1 + tux_page - 1) & ~(tux_page - 1)));
	case N_mprotect: return sys_mprotect(a0, a1, (int)a2);
	case N_mremap: {
#ifdef TUX_P4K
		if (!(a3 & 1) && tux_stack_lo && a0 < tux_stack_lo && a0 + 64 * tux_page >= tux_stack_lo) return -tux_errno(EFAULT);
		return tux_p4k_mremap(a0, a1, a2, (int)a3, a4);
#endif
		size_t os = (a1 + tux_page - 1) & ~(tux_page - 1), ns = (a2 + tux_page - 1) & ~(tux_page - 1);
		if (ns <= os) { if (ns < os) munmap((char *)a0 + ns, os - ns); return a0; }
		// Unbelegte alte Adresse: Linux meldet EFAULT. Firefox sucht so das Ende seines Stapels (Seite für Seite nach
		// unten, bis EFAULT kommt); mit ENOMEM lief das endlos weiter.
		if (msync((void *)(a0 & ~(tux_page - 1)), os ? os : tux_page, MS_ASYNC) != 0 && errno == ENOMEM) return -tux_errno(EFAULT);
		// musl pthread_getattr_np sucht das untere Ende des Hauptstapels so; unter Linux liegt dort eine Lücke,
		// unter tux womöglich das Programm selbst
		if (!(a3 & 1) && tux_stack_lo && a0 < tux_stack_lo && a0 + 64 * tux_page >= tux_stack_lo) return -tux_errno(EFAULT);
		if (!(a3 & 1)) {
			// ohne MREMAP_MAYMOVE: nur an Ort und Stelle wachsen, wenn dahinter frei ist
			void *want = (char *)a0 + os, *q = mmap(want, ns - os, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
			if (q == want) return a0;
			if (q != MAP_FAILED) munmap(q, ns - os);
			return -tux_errno(ENOMEM);
		}
		void *p = tux_mmap(NULL, ns, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE);
		if (p == MAP_FAILED) return ERR();
		memcpy(p, (void *)a0, os);
		munmap((void *)a0, os);
		return (long)p;
	}
#ifdef TUX_P4K
	case N_msync:   // ART sucht damit freien Platz unter 4 GiB
		if (!tux_p4k_mapped(a0, a1)) return -tux_errno(ENOMEM);
		msync((void *)(a0 & ~(tux_page - 1)), (a1 + (a0 & (tux_page - 1)) + tux_page - 1) & ~(tux_page - 1), a2 ? (int)a2 : MS_ASYNC);
		return 0;
	case N_madvise: return a2 == 4 ? tux_p4k_dontneed(a0, a1) : 0;   // MADV_DONTNEED
#else
	case N_msync: return E(msync((void *)a0, a1, (int)a2));
#ifdef TUX_LOW
	case N_madvise: return a2 == 4 ? tux_dontneed(a0, a1) : 0;   // MADV_DONTNEED
#else
	case N_madvise: return 0;
#endif
#endif
	case N_mincore: {   // Darwin: gleiche Bedeutung von Bit 0 (Seite im Speicher), unbelegt -> ENOMEM wie Linux
		// __PAGEZERO ist unter Darwin ein Mapping ohne Rechte: mincore meldet dort Erfolg, Linux ENOMEM. Mesas EGL prüft so,
		// ob das erste Feld von wl_egl_window ein Zeiger ist (Version 3 -> Seite 0), und griff sonst ins Leere.
#if defined(TUX_ARM64) && !defined(TUX_LOW)
		if (a0 < 0x100000000UL) return -tux_errno(ENOMEM);
#else
		if (a0 < 0x1000UL) return -tux_errno(ENOMEM);
#endif
#ifdef TUX_P4K
		if (!tux_p4k_mapped(a0, a1)) return -tux_errno(ENOMEM);
		memset((void *)a2, 1, (a1 + TUX_GPAGE - 1) / TUX_GPAGE);
		return 0;
#endif
		if (mincore((void *)a0, a1, (char *)a2) != 0) return ERR();
		for (size_t i = 0, n = (a1 + tux_page - 1) / tux_page; i < n; i++) ((unsigned char *)a2)[i] &= 1;
		return 0;
	}
	case N_brk: {
		if (!brk_base) return (long)brk_cur;
		uint8_t *want = (uint8_t *)a0;
		if (!want || want < brk_base || want > brk_end) return (long)brk_cur;
		if (want < brk_cur) memset(want, 0, brk_cur - want);
		brk_cur = want;
		return (long)brk_cur;
	}
	// Prozesse und Identität
	case N_getpid: return getpid();
	case N_getppid: return getppid();
	case N_gettid: return tux_cur()->tid;
	case N_getuid: return getuid();
	case N_getresuid: { uid_t u = getuid(), e = geteuid(); if (a0) *(uint32_t *)a0 = u; if (a1) *(uint32_t *)a1 = e; if (a2) *(uint32_t *)a2 = e; return 0; }
	case N_getresgid: { gid_t g = getgid(), e = getegid(); if (a0) *(uint32_t *)a0 = g; if (a1) *(uint32_t *)a1 = e; if (a2) *(uint32_t *)a2 = e; return 0; }
	case N_setresuid: return (int32_t)a1 != -1 && (uid_t)a1 != geteuid() ? E(seteuid((uid_t)a1)) : 0;
	case N_setresgid: return (int32_t)a1 != -1 && (gid_t)a1 != getegid() ? E(setegid((gid_t)a1)) : 0;
	case N_fadvise64: return 0;   // nur ein Hinweis
	case N_capget: case N_capset: {
		// Fähigkeiten (capabilities): tux gibt keine her. Das Programm sieht einen Prozess ohne Sonderrechte, auch als
		// root; bwrap und glycin wählen dann den Weg über Benutzer-Namensräume (und melden, dass es den nicht gibt).
		uint32_t *h = (uint32_t *)a0, *d = (uint32_t *)a1;
		if (!h) return -tux_errno(EFAULT);
		int n = h[0] == 0x19980330 ? 1 : (h[0] == 0x20071026 || h[0] == 0x20080522) ? 2 : 0;
		if (!n) { h[0] = 0x20080522; return d ? -tux_errno(EINVAL) : 0; }
		if (!d) return 0;
		if (nr == N_capget) { memset(d, 0, n * 12); return 0; }
		for (int i = 0; i < n * 3; i++) if (d[i]) return -tux_errno(EPERM);
		return 0;
	}
	case N_membarrier: return tux_membarrier(a0, a1);
	case N_sched_get_priority_max: return a0 == 0 || a0 == 3 || a0 == 5 ? 0 : 99;   // SCHED_OTHER/BATCH/IDLE: 0, FIFO/RR: 99
	case N_sched_get_priority_min: return a0 == 0 || a0 == 3 || a0 == 5 ? 0 : 1;
	case N_geteuid: return geteuid();
	case N_getgid: return getgid();
	case N_getegid: return getegid();
	case N_setuid: return E(setuid(a0));
	case N_setgid: return E(setgid(a0));
	case N_setreuid: return E(setreuid(a0, a1));
	case N_setregid: return E(setregid(a0, a1));
	case N_setpgid: return E(setpgid(a0, a1));
	case N_getpgid: return E(getpgid(a0));
	case N_getsid: return E(getsid(a0));
	case N_setsid: return E(setsid());
	case N_getgroups: {
		gid_t g[NGROUPS_MAX];
		int n = getgroups(NGROUPS_MAX, g);
		if (n < 0) return ERR();
		if (a0 == 0) return n;
		if ((long)a0 < n) return -tux_errno(EINVAL);
		memcpy((void *)a1, g, n * sizeof(gid_t));
		return n;
	}
	case N_setgroups: return 0;
	case N_umask: return umask(a0);
	case N_set_tid_address: tux_cur()->clear_tid = a0; return tux_cur()->tid;
	case N_set_robust_list: return 0;
	case N_rseq: return -tux_errno(ENOSYS);
	case N_sched_getscheduler: case N_sched_setscheduler: case N_sched_setparam: return 0;   // immer SCHED_OTHER
	case N_sched_getparam: if (!a1) return -tux_errno(EINVAL); *(int *)a1 = 0; return 0;
	case N_sched_yield: sched_yield(); return 0;
	case N_sched_getaffinity: {
		if (a1 < 8) return -tux_errno(EINVAL);
		memset((void *)a2, 0, a1);
		*(uint8_t *)a2 = 1;
		return 8;
	}
	case N_sched_setaffinity: return 0;
	case N_getpriority: { errno = 0; int p = getpriority((int)a0, a1); return errno ? ERR() : 20 - p; }
	case N_setpriority: return E(setpriority((int)a0, a1, (int)a2));
	case N_prctl: {
		switch (a0) {
		case 15:                                            // PR_SET_NAME
			if (dslot) strlcpy(dslot->name, (const char *)a1, sizeof(dslot->name));
			return 0;
		case 16: memcpy((void *)a1, "tux\0\0\0\0\0", 8); return 0;   // PR_GET_NAME
		case 1: return tux_pdeath_set((int)a1);            // PR_SET_PDEATHSIG
		case 2: *(int *)a1 = tux_pdeath_sig; return 0;     // PR_GET_PDEATHSIG
		case 36: case 38: return 0;                        // CHILD_SUBREAPER, NO_NEW_PRIVS
		default: return -tux_errno(EINVAL);
		}
	}
	case N_clone: {
		unsigned long fl = a0;
		if (fl & 0x10000) {   // CLONE_THREAD
#ifdef TUX_X86_64
			return tux_thread_spawn(r, fl, a1, a2, a3, a4);   // clone(flags, stack, ptid, ctid, tls)
#else
			return tux_thread_spawn(r, fl, a1, a2, a4, a3);   // clone(flags, stack, ptid, tls, ctid)
#endif
		}
		uint64_t ptid = a2;
#ifdef TUX_X86_64
		uint64_t ctid = a3;
#else
		uint64_t ctid = a4;
#endif
		// CLONE_VM|CLONE_VFORK ohne CLONE_THREAD mit eigenem Stapel (musl posix_spawn, glib, Firefox): Kind teilt den Speicher,
		// vfork.c. Ohne eigenen Stapel liefe das Kind auf dem Stapel, auf dem der Handler des Elternprozesses wartet: fork.
		if ((fl & 0x4100) == 0x4100 && a1) return tux_vfork_clone(r, fl, a1, ptid);
		tux_gs_before_fork();
		pid_t p = fork();
		if (p < 0) return ERR();
		if (p == 0) {
			tux_threads_after_fork();
			if (a1) *r->sp = a1;
			if ((fl & 0x1000000) && ctid) *(int *)ctid = (int)getpid();   // CLONE_CHILD_SETTID: glibc merkt sich so die Nummer des Kindes
			return 0;
		}
		// CLONE_PARENT_SETTID. Ohne das Kennzeichen steht in ptid Müll: musls vfork auf arm64 setzt nur die ersten beiden Register
		if ((fl & 0x100000) && ptid) *(int *)ptid = p;
		return p;
	}
	case N_clone3: return -tux_errno(ENOSYS);
	case N_execve: {
		char **argv = (char **)a1, **envp = (char **)a2;
		return do_execve((const char *)a0, argv, envp);
	}
	case N_waitid: {
		// Linux: idtype P_ALL/P_PID/P_PGID wie Darwin (P_PIDFD nicht); Optionen und siginfo anders angeordnet
		if (a0 > 2) return -tux_errno(EINVAL);
		int opt = 0;
		if (a3 & 1) opt |= WNOHANG;
		if (a3 & 2) opt |= WSTOPPED;
		if (a3 & 4) opt |= WEXITED;
		if (a3 & 8) opt |= WCONTINUED;
		if (a3 & 0x1000000) opt |= WNOWAIT;
		siginfo_t si;
		memset(&si, 0, sizeof si);
		if (waitid((idtype_t)a0, (id_t)a1, &si, opt) != 0) return ERR();
		if (a2) {
			int32_t *l = (int32_t *)a2;
			memset(l, 0, 128);
			if (si.si_pid) {
				l[0] = 17;   // SIGCHLD
				l[2] = si.si_code;
				l[4] = si.si_pid;
				l[5] = (int32_t)si.si_uid;
				l[6] = (si.si_code == CLD_EXITED) ? si.si_status : tux_sig_d2l(si.si_status);
			}
		}
		if (a4) memset((void *)a4, 0, 144);
		return 0;
	}
	case N_wait4: {
		int st = 0;
		int opt = 0;
		if (a2 & 1) opt |= WNOHANG;
		if (a2 & 2) opt |= WUNTRACED;
		if (a2 & 8) opt |= WCONTINUED;
		struct rusage ru;
		pid_t p = wait4((pid_t)a0, &st, opt, &ru);
		if (p < 0) return ERR();
		if (a1) *(int *)a1 = sig_status_d2l(st);
		if (a3) memset((void *)a3, 0, 144);
		return p;
	}
	case N_exit: tux_thread_exit((int)a0);
	case N_exit_group: _exit((int)a0);
	case N_kill: {
		int s = (int)a1;
		if (tux_trace) fprintf(stderr, "tux[%d]: kill(%ld, %d)\n", getpid(), (long)a0, s);
		if (s) { s = tux_sig_l2d(s); if (s < 0) return -tux_errno(EINVAL); }
		return E(kill((pid_t)a0, s));
	}
	case N_tkill: case N_tgkill: {
		long pid = nr == N_tkill ? 0 : (long)a0, tid = nr == N_tkill ? (long)a0 : (long)a1, sg = nr == N_tkill ? (long)a1 : (long)a2;
		if (tux_trace) fprintf(stderr, "tux[%d]: tgkill(%ld, %ld, %ld)\n", getpid(), pid, tid, sg);
		return tux_tgkill(pid, tid, sg);
	}
	case N_rt_sigaction: return tux_sigaction(a0, (void *)a1, (void *)a2, a3);
	case N_rt_sigprocmask: return tux_sigprocmask(a0, (const uint64_t *)a1, (uint64_t *)a2, a3);
	case N_rt_sigtimedwait: return tux_sigtimedwait((const uint64_t *)a0, (void *)a1, (const struct timespec *)a2, a3);
	case N_rt_sigpending: {
		sigset_t s;
		if (sigpending(&s)) return ERR();
		uint64_t l = 0;
		for (int i = 1; i < 32; i++) if (sigismember(&s, i)) { int ls = tux_sig_d2l(i); if (ls > 0) l |= 1ULL << (ls - 1); }
		*(uint64_t *)a0 = l;
		return 0;
	}
	case N_rt_sigsuspend: {
		sigset_t s;
		tux_guest_to_host_sigset(*(uint64_t *)a0, &s);
		sigsuspend(&s);
		return -tux_errno(EINTR);
	}
	case N_sigaltstack: {   // ART gibt beim Ende eines Threads den Stapel frei, den der Aufruf als bisherigen meldet
		struct lstack { uint64_t sp; int32_t flags; uint64_t size; } *n = (void *)a0, *o = (void *)a1, old;
		tux_thr *t = tux_cur();
		old = (struct lstack){t->as_on ? t->as_sp : 0, t->as_on ? 0 : 2 /* SS_DISABLE */, t->as_on ? t->as_size : 0};
		if (n) {
			if (n->flags & 2) t->as_on = 0;
			else if (n->flags & ~(int)0x80000001) return -tux_errno(EINVAL);
			else if (n->size < 2048) return -tux_errno(ENOMEM);
			else { t->as_sp = n->sp; t->as_size = n->size; t->as_on = 1; }
		}
		if (o) *o = old;
		return 0;
	}
	case N_rt_sigreturn: return 0;
	// Zeit
	case N_clock_gettime: {
		int c = clock_l2d(a0);
		if (c < 0) return -tux_errno(EINVAL);
		return E(clock_gettime((clockid_t)c, (struct timespec *)a1));
	}
	case N_clock_getres: {
		int c = clock_l2d(a0);
		if (c < 0) return -tux_errno(EINVAL);
		if (!a1) return 0;
		{ struct timespec *t = (void *)a1; t->tv_sec = 0; t->tv_nsec = 1000; return 0; }   /* PureDarwins libSystem hat kein clock_getres */
	}
	case N_gettimeofday: {
		struct timeval tv;
		if (gettimeofday(&tv, NULL)) return ERR();
		if (a0) tv_to_l(&tv, (int64_t *)a0);
		if (a1) memset((void *)a1, 0, 8);
		return 0;
	}
	case N_nanosleep: {
		struct timespec rem;
		int rc = nanosleep((struct timespec *)a0, &rem);
		if (rc && errno == EINTR && a1) *(struct timespec *)a1 = rem;
		return E(rc);
	}
	case N_clock_nanosleep: {
		int c = clock_l2d(a0);
		struct timespec t = *(struct timespec *)a2, rem;
		if (a1 & 1) {   // TIMER_ABSTIME
			struct timespec now;
			clock_gettime(c < 0 ? CLOCK_REALTIME : c, &now);
			t.tv_sec -= now.tv_sec;
			t.tv_nsec -= now.tv_nsec;
			if (t.tv_nsec < 0) { t.tv_nsec += 1000000000; t.tv_sec--; }
			if (t.tv_sec < 0) return 0;
		}
		int rc = nanosleep(&t, &rem);
		if (rc && errno == EINTR) { if (a3 && !(a1 & 1)) *(struct timespec *)a3 = rem; return -tux_errno(EINTR); }
		return E(rc);
	}
	case N_setitimer: case N_getitimer: {
		struct itimerval nv, ov;
		if (nr == N_getitimer) {
			return -tux_errno(ENOSYS);   /* getitimer fehlt in PureDarwins libSystem */
			int64_t *o = (int64_t *)a1;
			tv_to_l(&ov.it_interval, o);
			tv_to_l(&ov.it_value, o + 2);
			return 0;
		}
		if (a1) {
			int64_t *n = (int64_t *)a1;
			tv_from_l(n, &nv.it_interval);
			tv_from_l(n + 2, &nv.it_value);
		} else memset(&nv, 0, sizeof nv);
		if (setitimer((int)a0, &nv, &ov)) return ERR();
		if (a2) { int64_t *o = (int64_t *)a2; tv_to_l(&ov.it_interval, o); tv_to_l(&ov.it_value, o + 2); }
		return 0;
	}
	case N_times: {
		struct tms t;
		clock_t c = times(&t);
		if (c == (clock_t)-1) return ERR();
		if (a0) { int64_t *o = (int64_t *)a0; o[0] = t.tms_utime; o[1] = t.tms_stime; o[2] = t.tms_cutime; o[3] = t.tms_cstime; }
		return c;
	}
	case N_getrusage: {
		struct rusage ru;
		if (getrusage((int)a0 == -1 ? RUSAGE_CHILDREN : RUSAGE_SELF, &ru)) return ERR();
		int64_t *o = (int64_t *)a1;
		memset(o, 0, 144);
		tv_to_l(&ru.ru_utime, o);
		tv_to_l(&ru.ru_stime, o + 2);
		o[4] = ru.ru_maxrss / 1024;
		return 0;
	}
	// Rest
	case N_uname: {
		struct { char s[65], n[65], r[65], v[65], m[65], d[65]; } *u = (void *)a0;
		memset(u, 0, sizeof *u);
		strcpy(u->s, "Linux");
		gethostname(u->n, 64);
		strcpy(u->r, "6.1.0-tux");
		strcpy(u->v, "#1 ClokeOS tux");
		strcpy(u->m, TUX_NAME);
		strcpy(u->d, "(none)");
		return 0;
	}
	case N_sysinfo: {
		int64_t *o = (int64_t *)a0;
		memset(o, 0, 112);
		uint64_t mem = 0;
		size_t l = sizeof mem;
		sysctlbyname("hw.memsize", &mem, &l, NULL, 0);
		struct timeval bt;
		l = sizeof bt;
		int mib[2] = {CTL_KERN, KERN_BOOTTIME};
		if (sysctl(mib, 2, &bt, &l, NULL, 0) == 0) o[0] = time(NULL) - bt.tv_sec;
		o[2] = mem / 2; o[3] = mem / 2;
		((uint32_t *)o)[26] = 1;
		o[13] = 1;   // mem_unit liegt später; grob genug
		return 0;
	}
	case N_getrandom: {
		uint8_t *b = (uint8_t *)a0;
		size_t n = a1, done = 0;
		while (done < n) {
			size_t c = n - done > 256 ? 256 : n - done;
			if (getentropy(b + done, c)) return ERR();
			done += c;
		}
		return n;
	}
	case N_getrlimit: case N_prlimit64: case N_setrlimit: {
		long res = nr == N_prlimit64 ? (long)a1 : (long)a0;
		uint64_t *newp = (uint64_t *)(nr == N_prlimit64 ? a2 : nr == N_setrlimit ? a1 : 0);
		uint64_t *oldp = (uint64_t *)(nr == N_prlimit64 ? a3 : nr == N_getrlimit ? a1 : 0);
		static const int map[] = {RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK, RLIMIT_CORE, RLIMIT_RSS,
		    RLIMIT_NPROC, RLIMIT_NOFILE, RLIMIT_MEMLOCK, RLIMIT_AS};
		if (res < 0 || res >= (long)(sizeof map / sizeof *map)) {
			if (oldp) { oldp[0] = oldp[1] = ~0ULL; }
			return 0;
		}
		struct rlimit rl;
		if (getrlimit(map[res], &rl)) return ERR();
		if (oldp) {
			oldp[0] = rl.rlim_cur == RLIM_INFINITY ? ~0ULL : rl.rlim_cur;
			oldp[1] = rl.rlim_max == RLIM_INFINITY ? ~0ULL : rl.rlim_max;
		}
		if (newp) {
			rl.rlim_cur = newp[0] == ~0ULL ? RLIM_INFINITY : newp[0];
			rl.rlim_max = newp[1] == ~0ULL ? RLIM_INFINITY : newp[1];
			if (setrlimit(map[res], &rl)) return ERR();
		}
		return 0;
	}
	case N_futex: {
		struct timespec ts, *tp = NULL;
		int cmd = (int)a1 & 0x7f;
		// bei WAIT/WAIT_BITSET ist a3 die Zeitangabe, sonst eine Zahl (val2, Höchstzahl beim Umhängen)
		if (a3 && (cmd == 0 || cmd == 9)) {
			ts.tv_sec = ((int64_t *)a3)[0];
			ts.tv_nsec = ((int64_t *)a3)[1];
			tp = &ts;
		}
		return tux_futex((uint32_t *)a0, (int)a1, (uint32_t)a2, (cmd == 0 || cmd == 9) ? tp : (const struct timespec *)a3,
		    (uint32_t *)a4, (uint32_t)a5);
	}
	case N_fallocate: {
		// nur Modus 0 (Datei mindestens so groß machen); Firefox legt so sein Shared Memory an
		if (a1 != 0) return -tux_errno(EOPNOTSUPP);
		struct stat st;
		if (fstat((int)a0, &st) != 0) return ERR();
		if ((off_t)(a2 + a3) > st.st_size && ftruncate((int)a0, (off_t)(a2 + a3)) != 0) return ERR();
		return 0;
	}
	case N_socket: return tux_socket(a0, a1, a2);
	case N_socketpair: return tux_socketpair(a0, a1, a2, (int *)a3);
	case N_bind: return tux_bind((int)a0, (void *)a1, (uint32_t)a2);
	case N_listen: return tux_listen((int)a0, (int)a1);
	case N_accept: return tux_accept((int)a0, (void *)a1, (uint32_t *)a2, 0);
	case N_accept4: return tux_accept((int)a0, (void *)a1, (uint32_t *)a2, a3);
	case N_connect: return tux_connect((int)a0, (void *)a1, (uint32_t)a2);
	case N_getsockname: return tux_getsockname((int)a0, (void *)a1, (uint32_t *)a2);
	case N_getpeername: return tux_getpeername((int)a0, (void *)a1, (uint32_t *)a2);
	case N_sendto: return tux_sendto((int)a0, (void *)a1, a2, a3, (void *)a4, (uint32_t)a5);
	case N_recvfrom: return tux_recvfrom((int)a0, (void *)a1, a2, a3, (void *)a4, (uint32_t *)a5);
	case N_setsockopt: return tux_setsockopt((int)a0, a1, a2, (void *)a3, (uint32_t)a4);
	case N_getsockopt: return tux_getsockopt((int)a0, a1, a2, (void *)a3, (uint32_t *)a4);
	case N_shutdown: return tux_shutdown((int)a0, (int)a1);
	case N_sendmsg: return tux_sendmsg((int)a0, (void *)a1, a2);
	case N_recvmsg: return tux_recvmsg((int)a0, (void *)a1, a2);
	case N_sendmmsg: return tux_sendmmsg((int)a0, (void *)a1, (unsigned)a2, a3);
	case N_recvmmsg: return tux_recvmmsg((int)a0, (void *)a1, (unsigned)a2, a3);
	case N_inotify_init1: return tux_inotify_init(a0);
#ifdef TUX_X86_64
	case N_inotify_init: return tux_inotify_init(0);
#endif
	case N_inotify_add_watch: return tux_inotify_add((int)a0, (const char *)a1, (uint32_t)a2);
	case N_inotify_rm_watch: return tux_inotify_rm((int)a0, (int)a1);
	case N_memfd_create: return tux_memfd_create((const char *)a0, (unsigned)a1);
	case N_eventfd2: return tux_eventfd((unsigned)a0, a1);
#ifdef TUX_X86_64
	case N_eventfd: return tux_eventfd((unsigned)a0, 0);
	case N_epoll_create: return tux_epoll_create(0);
	case N_epoll_wait: return tux_epoll_wait((int)a0, (void *)a1, (int)a2, (int)a3, NULL);
	case N_signalfd: return tux_signalfd((int)a0, *(uint64_t *)a1, 0);
#endif
	case N_epoll_create1: return tux_epoll_create(a0);
	case N_epoll_ctl: return tux_epoll_ctl((int)a0, (int)a1, (int)a2, (void *)a3);
	case N_epoll_pwait: return tux_epoll_wait((int)a0, (void *)a1, (int)a2, (int)a3, (const uint64_t *)a4);
	case N_epoll_pwait2: {
		long ms = -1;
		if (a3) { const int64_t *t = (const int64_t *)a3; ms = t[0] * 1000 + (t[1] + 999999) / 1000000; }
		return tux_epoll_wait((int)a0, (void *)a1, (int)a2, ms, (const uint64_t *)a4);
	}
	case N_timerfd_create: return tux_timerfd_create(a0, a1);
	case N_timerfd_settime: return tux_timerfd_settime((int)a0, a1, (const int64_t *)a2, (int64_t *)a3);
	case N_timerfd_gettime: return tux_timerfd_gettime((int)a0, (int64_t *)a1);
	case N_signalfd4: return tux_signalfd((int)a0, *(uint64_t *)a1, a3);
	default:
		if (tux_trace) fprintf(stderr, "tux: Systemaufruf %ld nicht übersetzt (a0=%llx)\n", nr, (unsigned long long)a0);
		return -tux_errno(ENOSYS);
	}
}

#ifdef TUX_X86_64
#include <architecture/i386/table.h>
#include <i386/user_ldt.h>
// FS-Zeiger (TLS): Darwin kann ihn nicht direkt setzen (kein wrfsbase), aber ein LDT-Eintrag mit der Adresse als Basis
// (nur 32 Bit, deshalb liegt Linux-Speicher unter 4 GiB) und das Segmentregister FS tun dasselbe.
static void ldt_set(uint64_t addr, int *out)
{
	union ldt_entry e;
	uint8_t *d = (uint8_t *)&e;
	memset(&e, 0, sizeof e);
	d[0] = 0xff; d[1] = 0xff; d[2] = addr & 0xff; d[3] = (addr >> 8) & 0xff; d[4] = (addr >> 16) & 0xff;
	d[5] = 0xf2; d[6] = 0xcf; d[7] = (addr >> 24) & 0xff;
	int idx = tux_cur()->ldt_idx;
	*out = i386_set_ldt(idx < 0 ? LDT_AUTO_ALLOC : idx, &e, 1);
}
// Jeder Thread hat seinen eigenen Eintrag. Er wird vor dem Start angelegt: im Signal-Handler neu angelegt, scheitert die
// Rückkehr (Allgemeine Schutzverletzung beim Zurückspringen).
void tux_ldt_init(void)
{
	int n;
	ldt_set(0x10000000UL, &n);
	if (n >= 0) tux_cur()->ldt_idx = n;
}
void tux_tls_new(uint64_t tls)
{
	int n;
	ldt_set(tls ? tls : 0x10000000UL, &n);
	if (n < 0) return;
	tux_cur()->ldt_idx = n;
	tux_cur()->ldt_cur = tls;
	unsigned short sel = (n << 3) | 7;
	__asm__ volatile("mov %0, %%fs" :: "r"(sel));
}
void tux_tls_free(void)
{
	int idx = tux_cur()->ldt_idx;
	if (idx >= 0) i386_set_ldt(idx, NULL, 1);
}
long tux_arch_prctl(tux_regs *r, long code, uint64_t addr)
{
	if (code == 0x1003) { *(uint64_t *)addr = tux_cur()->ldt_cur; return 0; }
	if (code == 0x1001 || code == 0x1004) {   // GS: gs.c
		return tux_arch_gs(code, addr);
	}
	if (code != 0x1002) return -tux_errno(EINVAL);
	if (addr >> 32) { if (tux_trace) fprintf(stderr, "tux: TLS-Adresse %llx über 4 GiB\n", (unsigned long long)addr); return -tux_errno(ENOMEM); }
	int n;
	ldt_set(addr, &n);
	if (n < 0) return ERR();
	tux_cur()->ldt_idx = n;
	tux_cur()->ldt_cur = addr;
	unsigned short sel = (n << 3) | 7;
	ucontext_t *uc = r->uc;
	uc->uc_mcontext->__ss.__fs = sel;
	__asm__ volatile("mov %0, %%fs" :: "r"(sel));
	return 0;
}
#else
void tux_ldt_init(void) {}
void tux_tls_new(uint64_t tls) { if (tls) tux_set_tp(tls); }
void tux_tls_free(void) {}
long tux_arch_prctl(tux_regs *r, long code, uint64_t addr) { return -tux_errno(EINVAL); }
#endif
