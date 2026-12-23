// tux – Eingabegeräte: /dev/input/event<N>, /sys und /run/udev kommen von tux-input (tux/input/), dem Dienst, der die Gamepads des
// Macs beobachtet. Ein geöffnetes Gerät ist ein Unix-Socket zum Dienst, aus dem fertige input_event kommen; poll, epoll, dup und fork
// gehen damit von selbst. EVIOC* beantwortet tux aus der Datei caps/event<N>. Welches Gerät hinter einem Deskriptor steckt, verrät
// getpeername, also auch nach execve. udev-Meldungen (Netlink) sind Datagramme des Dienstes an einen Socket unter mon/.
#include "tux.h"
#include "input/state.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define L_O_NONBLOCK 04000
#define L_CLOEXEC 02000000
#define MARK "/tux-input/"

static long err(void) { return -tux_errno(errno); }
static const char *base(void)
{
	static char b[64];
	if (!b[0]) snprintf(b, sizeof b, "/var/run/user/%u/tux-input", getuid());
	return b;
}
static const struct { const char *guest, *dir; } map[] = {{"/dev/input", "dev"}, {"/sys", "sys"}, {"/run/udev", "udev"}};

// Linux-Ordner -> Ordner des Dienstes; ohne laufenden Dienst bleibt es beim leeren Ordner im Linux-Baum
int tux_input_dir(const char *guest, char *host)
{
	if (guest[1] != 's' && guest[1] != 'd' && guest[1] != 'r') return 0;
	for (int i = 0; i < 3; i++) {
		if (strcmp(guest, map[i].guest)) continue;
		char p[PATH_MAX];
		snprintf(p, sizeof p, "%s/%s", base(), map[i].dir);
		if (access(p, F_OK)) return 0;
		strlcpy(host, p, PATH_MAX);
		return 1;
	}
	return 0;
}
int tux_input_guest(const char *h, char *g)
{
	const char *m = strstr(h, MARK);
	if (!m) return 0;
	m += sizeof MARK - 1;
	for (int i = 0; i < 3; i++) {
		size_t n = strlen(map[i].dir);
		if (strncmp(m, map[i].dir, n) || (m[n] && m[n] != '/')) continue;
		snprintf(g, PATH_MAX, "%s%s", map[i].guest, m + n);
		return 1;
	}
	return 0;
}

// Nummer des Geräts zu einem Pfad .../tux-input/dev/event<N>, sonst -1
static int path_dev(const char *p)
{
	const char *m = strstr(p, MARK "dev/event");
	if (!m) return -1;
	m += sizeof MARK - 1 + 9;
	return *m >= '0' && *m <= '9' ? atoi(m) : -1;
}
static int fd_dev(int fd)
{
	struct sockaddr_un a;
	socklen_t l = sizeof a;
	memset(&a, 0, sizeof a);
	if (getpeername(fd, (void *)&a, &l) || a.sun_family != AF_UNIX) return -1;
	a.sun_path[sizeof a.sun_path - 1] = 0;
	return path_dev(a.sun_path);
}

// Ist der offene Ordner /dev/input?
int tux_input_fdpath(int dirfd)
{
	char p[PATH_MAX], g[PATH_MAX];
	return !fcntl(dirfd, F_GETPATH, p) && tux_input_guest(p, g) && !strcmp(g, "/dev/input");
}

int tux_input_open(const char *host, int flags, long *ret)
{
	if (path_dev(host) < 0) return 0;
	struct sockaddr_un a = {.sun_family = AF_UNIX};
	strlcpy(a.sun_path, host, sizeof a.sun_path);
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (fd < 0) { *ret = err(); return 1; }
	int sz = 24 * 4096;
	setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &sz, sizeof sz);
	if (connect(fd, (void *)&a, sizeof a)) {
		int e = errno;
		close(fd);
		*ret = -tux_errno(e == ECONNREFUSED ? ENODEV : e);
		return 1;
	}
	if (flags & O_NONBLOCK) fcntl(fd, F_SETFL, O_NONBLOCK);
	if (flags & O_CLOEXEC) fcntl(fd, F_SETFD, FD_CLOEXEC);
	tux_fdx_mark_input(fd);
	*ret = fd;
	return 1;
}

// Linux liefert nur ganze Ereignisse und nach dem Abziehen ENODEV statt Dateiende
long tux_input_read(int fd, void *buf, size_t n)
{
	if (n < 24) return -tux_errno(EINVAL);
	ssize_t r = read(fd, buf, n - n % 24);
	if (r < 0) return errno == ECONNRESET ? -tux_errno(ENODEV) : err();
	if (r == 0) return -tux_errno(ENODEV);
	while (r % 24) {
		ssize_t m = read(fd, (uint8_t *)buf + r, 24 - (size_t)(r % 24));
		if (m > 0) { r += m; continue; }
		if (m == 0) return -tux_errno(ENODEV);
		if (errno != EAGAIN && errno != EINTR) return err();
		struct pollfd p = {fd, POLLIN, 0};
		poll(&p, 1, 100);
	}
	return r;
}

// Gerätedateien sind Sockets; nach außen Zeichengeräte 13:64 aufwärts
void tux_input_stat(const char *host, int fd, struct stat *s)
{
	if (!S_ISSOCK(s->st_mode)) return;
	int d = host ? path_dev(host) : fd_dev(fd);
	if (d < 0) return;
	s->st_mode = S_IFCHR | 0660;
	s->st_rdev = makedev(13, TUX_INPUT_MINOR + d);
}

static long give(void *to, size_t cap, const void *from, size_t n)
{
	if (n > cap) n = cap;
	memcpy(to, from, n);
	return (long)n;
}
static long tell(int fd, uint16_t type, uint16_t code, int32_t v, int64_t sec)
{
	struct tux_input_event e = {sec, 0, type, code, v};
	return write(fd, &e, sizeof e) == sizeof e ? 0 : -tux_errno(ENODEV);
}

long tux_input_ioctl(int fd, uint32_t req, void *arg)
{
	int d = fd_dev(fd);
	if (d < 0) return -tux_errno(ENOTTY);
	uint32_t nr = req & 0xff, size = req >> 16 & 0x3fff;
	static uint16_t eff[4096];   // vergebene Kennungen für Vibrationen je Deskriptor
	switch (nr) {
	case 0x01: *(int *)arg = 0x010001; return 0;   // EVIOCGVERSION
	case 0x90: case 0x92: case 0x93: return 0;     // EVIOCGRAB, Masken
	case 0xa0: return tell(fd, TUX_EV_CLOCK, 0, *(int *)arg != 0, 0);   // EVIOCSCLOCKID: 0 Echtzeit, 1 und 7 monoton
	case 0x80: {   // EVIOCSFF: Art, Kennung, Richtung, Auslöser (2), Dauer, Verzögerung, dann ab Byte 16 die Stärken
		if (size < 20) return -tux_errno(EINVAL);
		uint16_t *f = arg;
		int id = (int16_t)f[1];
		if (f[0] != 0x50) return -tux_errno(EINVAL);   // nur FF_RUMBLE
		if (fd >= 4096) return -tux_errno(EINVAL);
		if (id < 0) for (id = 0; id < 16 && (eff[fd] >> id & 1); id++);
		if (id >= 16) return -tux_errno(ENOSPC);
		eff[fd] |= (uint16_t)(1 << id);
		f[1] = (uint16_t)id;
		return tell(fd, TUX_EV_UPLOAD, (uint16_t)id, (int32_t)((uint32_t)f[8] << 16 | f[9]), f[5]);
	}
	case 0x81:   // EVIOCRMFF, Kennung steht im Zeiger
		if ((long)arg < 0 || (long)arg > 15 || fd >= 4096) return -tux_errno(EINVAL);
		eff[fd] &= (uint16_t)~(1 << (long)arg);
		return tell(fd, TUX_EV_ERASE, (uint16_t)(long)arg, 0, 0);
	}
	char p[PATH_MAX];
	struct tux_input_caps c;
	snprintf(p, sizeof p, "%s/caps/event%d", base(), d);
	int f = open(p, O_RDONLY | O_CLOEXEC);
	ssize_t r = f < 0 ? -1 : read(f, &c, sizeof c);
	if (f >= 0) close(f);
	if (r != sizeof c || c.magic != TUX_INPUT_MAGIC) return -tux_errno(ENODEV);
	static const uint8_t none[96];
	switch (nr) {
	case 0x02: return memcpy(arg, &c.bus, 8), 0;                      // EVIOCGID
	case 0x06: return give(arg, size, c.name, strlen(c.name) + 1);
	case 0x07: return give(arg, size, c.phys, strlen(c.phys) + 1);
	case 0x08: return c.uniq[0] ? give(arg, size, c.uniq, strlen(c.uniq) + 1) : -tux_errno(ENOENT);
	case 0x09: return give(arg, size, none, 8);                       // EVIOCGPROP
	case 0x18: return give(arg, size, c.state, 96);                   // EVIOCGKEY
	case 0x19: case 0x1a: case 0x1b: return give(arg, size, none, 8);   // LED, SND, SW
	case 0x84: *(int *)arg = c.ff[0x50 / 8] ? 16 : 0; return 0;       // EVIOCGEFFECTS
	}
	if (nr >= 0x20 && nr < 0x40) {   // EVIOCGBIT
		switch (nr - 0x20) {
		case 0: return give(arg, size, c.ev, 8);
		case 1: return give(arg, size, c.key, 96);
		case 3: return give(arg, size, c.abs, 8);
		case 0x15: return give(arg, size, c.ff, 16);
		default: return give(arg, size, none, 8);
		}
	}
	if (nr >= 0x40 && nr < 0x80) {   // EVIOCGABS
		if (!(c.abs[(nr - 0x40) / 8] >> (nr & 7) & 1)) return -tux_errno(EINVAL);
		give(arg, size, &c.ai[nr - 0x40], sizeof c.ai[0]);
		return 0;
	}
	if (tux_trace) fprintf(stderr, "tux: EVIOC 0x%x nicht übersetzt\n", req);
	return -tux_errno(EINVAL);
}

// --- udev-Meldungen ------------------------------------------------------------------------------
static uint8_t mon[4096];
int tux_uevent_is(int fd) { return fd >= 0 && fd < 4096 && mon[fd]; }
void tux_uevent_close(int fd)
{
	if (!tux_uevent_is(fd)) return;
	mon[fd] = 0;   // die Datei räumt der Dienst weg, sobald niemand mehr zuhört (ein Kind könnte den Socket noch haben)
}
long tux_uevent_socket(long type)
{
	int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
	if (fd < 0) return err();
	if (fd >= 4096) { close(fd); return -tux_errno(EMFILE); }
	int sz = 128 << 10;
	setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &sz, sizeof sz);
	if (type & L_O_NONBLOCK) fcntl(fd, F_SETFL, O_NONBLOCK);
	if (type & L_CLOEXEC) fcntl(fd, F_SETFD, FD_CLOEXEC);
	mon[fd] = 1;
	return fd;
}
long tux_uevent_bind(int fd)
{
	struct sockaddr_un a = {.sun_family = AF_UNIX};
	snprintf(a.sun_path, sizeof a.sun_path, "%s/mon/%d-%d", base(), getpid(), fd);
	unlink(a.sun_path);
	bind(fd, (void *)&a, sizeof a);   // ohne Dienst gibt es nichts zu melden, unter Linux gelingt bind trotzdem
	return 0;
}
// Ist der Absender der Dienst? Dann gilt die Nachricht als von udevd (Netlink, Gruppe 2, Benutzer root)
int tux_uevent_from(const void *sa, unsigned l)
{
	const struct sockaddr_un *a = sa;
	return l > 2 && a->sun_family == AF_UNIX && strnstr(a->sun_path, MARK "udevd", sizeof a->sun_path) != NULL;
}
