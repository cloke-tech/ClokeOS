// tux-input – Gamepads des Macs als Linux-Eingabegeräte für Programme unter tux (docs/pd26.md, "Gamepad notes").
// Läuft je Anmeldung einmal (tux-session). Der HID-Manager liefert die Geräte; jedes bekommt einen Socket, der die Ereignisse
// von /dev/input/event<N> liefert, und einen Zweig in sys/ und udev/, damit libudev (SDL, Firefox) es findet. Die Zuordnung der
// HID-Felder folgt Linux' hid-input.c, bei DualShock 4 und DualSense hid-playstation.c: SDL erkennt Geräte an diesem Aufbau.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDLib.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include "state.h"

enum { EV_SYN, EV_KEY, EV_REL, EV_ABS, EV_FF = 0x15 };
enum { SYN_REPORT = 0, SYN_DROPPED = 3, HAT0X = 0x10, FF_RUMBLE = 0x50, FF_GAIN = 0x60 };
#define MAXPAD 16
#define MAXCLI 32
#define MAXFF 16

typedef struct { uint32_t cookie; uint8_t kind; uint16_t code; int32_t min, max; } emap;   // kind: 1 Taste, 2 Achse, 3 Kreuz, 4 Kreuztaste
typedef struct {
	int fd, clock, lost;                    // lost: Ereignisse gingen verloren, SYN_DROPPED steht aus
	uint8_t rest[24]; int nrest;            // angefangenes Ereignis (kurzes write)
	uint8_t in[24]; int nin;
	uint32_t level[MAXFF]; int len[MAXFF];  // hochgeladene Vibrationen
	int playing; int64_t until;
} client;
typedef struct {
	int used, id, lfd;
	IOHIDDeviceRef dev;
	struct tux_input_caps *c;
	emap *m; int nm;
	client cl[MAXCLI];
	struct { uint16_t type, code; int32_t value; } q[128]; int nq;
	uint64_t ts;
	uint32_t motors;                        // zuletzt gesetzte Stärke
	int sony, usb;                          // 4, 5
} pad;

static pad pads[MAXPAD];
static pthread_mutex_t lk = PTHREAD_MUTEX_INITIALIZER;
static char base[80];
static int wake[2], udevd = -1, verbose;
static unsigned long seqnum;

#define LOG(...) do { if (verbose) { fprintf(stderr, "tux-input: " __VA_ARGS__); fputc('\n', stderr); } } while (0)
static void setb(uint8_t *b, int n) { b[n / 8] |= (uint8_t)(1 << n % 8); }
static bool getb(const uint8_t *b, int n) { return b[n / 8] >> n % 8 & 1; }
static int64_t now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000LL + t.tv_nsec / 1000000; }

// --- Dateien ---------------------------------------------------------------------------------
static char *path(const char *fmt, ...) __printflike(1, 2);
static char *path(const char *fmt, ...)
{
	static char b[4][512];
	static int i;
	char *p = b[i = (i + 1) & 3];
	int n = snprintf(p, 512, "%s/", base);
	va_list a;
	va_start(a, fmt);
	vsnprintf(p + n, 512 - n, fmt, a);
	va_end(a);
	return p;
}
static void mkdirs(const char *p)
{
	char b[512];
	strlcpy(b, p, sizeof b);
	for (char *s = b + strlen(base) + 1; (s = strchr(s, '/')); *s++ = '/') { *s = 0; mkdir(b, 0755); }
	mkdir(b, 0755);
}
static void put(const char *p, const char *fmt, ...) __printflike(2, 3);
static void put(const char *p, const char *fmt, ...)
{
	FILE *f = fopen(p, "w");
	if (!f) return;
	va_list a;
	va_start(a, fmt);
	vfprintf(f, fmt, a);
	va_end(a);
	fclose(f);
}
static void rmtree(const char *p)
{
	struct stat st;
	if (lstat(p, &st)) return;
	if (!S_ISDIR(st.st_mode)) { unlink(p); return; }
	DIR *d = opendir(p);
	if (d) {
		struct dirent *e;
		while ((e = readdir(d))) {
			if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
			char s[512];
			snprintf(s, sizeof s, "%s/%s", p, e->d_name);
			rmtree(s);
		}
		closedir(d);
	}
	rmdir(p);
}
// Bitfeld wie in /sys/class/input/*/capabilities: 64-Bit-Worte hexadezimal, das höchste zuerst
static const char *hexbits(const uint8_t *b, int n)
{
	static char o[4][256];
	static int i;
	char *p = o[i = (i + 1) & 3];
	int w = n / 8 - 1, l = 0;
	const uint64_t *u = (const void *)b;
	while (w > 0 && !u[w]) w--;
	for (; w >= 0; w--) l += snprintf(p + l, 256 - l, l ? " %llx" : "%llx", (unsigned long long)u[w]);
	return p;
}

// --- udev ------------------------------------------------------------------------------------
static void props(pad *p, char *o, size_t cap, char sep)
{
	struct tux_input_caps *c = p->c;
	snprintf(o, cap, "ID_INPUT=1%cID_INPUT_JOYSTICK=1%cID_BUS=%s%cID_VENDOR_ID=%04x%cID_MODEL_ID=%04x%cID_MODEL=%s%c", sep, sep,
	    c->bus == 5 ? "bluetooth" : "usb", sep, c->vendor, sep, c->product, sep, c->name, sep);
	for (char *s = strstr(o, "ID_MODEL="); s && *s && *s != sep; s++) if (*s == ' ') *s = '_';
}
// Meldung im Format von libudev an alle wartenden Programme
static void announce(pad *p, const char *action)
{
	char pr[512];
	props(p, pr, sizeof pr, '\n');
	for (int ev = 0; ev < 2; ev++) {   // erst input<N>, dann input<N>/event<N>
		char b[1500];
		uint32_t h[8] = {htonl(0xfeedcafe), 40, 40};
		memcpy(b, "libudev", 8);
		int n = 40 + snprintf(b + 40, sizeof b - 40, "ACTION=%s\nDEVPATH=/devices/virtual/input/input%d", action, p->id);
		if (ev) n += snprintf(b + n, sizeof b - n, "/event%d\nDEVNAME=/dev/input/event%d\nMAJOR=13\nMINOR=%d", p->id, p->id, TUX_INPUT_MINOR + p->id);
		n += snprintf(b + n, sizeof b - n, "\nSUBSYSTEM=input\nSEQNUM=%lu\nUSEC_INITIALIZED=1\n%s", ++seqnum, pr);
		for (int i = 40; i < n; i++) if (b[i] == '\n') b[i] = 0;
		h[3] = (uint32_t)(n - 40);
		memcpy(b + 8, h, 32);
		DIR *d = opendir(path("mon"));
		struct dirent *e;
		while (d && (e = readdir(d))) {
			if (e->d_name[0] == '.') continue;
			struct sockaddr_un a = {.sun_family = AF_UNIX};
			strlcpy(a.sun_path, path("mon/%s", e->d_name), sizeof a.sun_path);
			if (sendto(udevd, b, (size_t)n, 0, (void *)&a, sizeof a) < 0 && (errno == ECONNREFUSED || errno == ENOTSOCK)) unlink(a.sun_path);
		}
		if (d) closedir(d);
	}
}
static void publish(pad *p)
{
	struct tux_input_caps *c = p->c;
	char d[512], e[512], pr[512];
	int n = p->id;
	strlcpy(d, path("sys/devices/virtual/input/input%d", n), sizeof d);
	snprintf(e, sizeof e, "%s/event%d", d, n);
	mkdirs(e);
	char s[600];
#define F(name, ...) do { snprintf(s, sizeof s, "%s/" name, d); put(s, __VA_ARGS__); } while (0)
	snprintf(s, sizeof s, "%s/id", d); mkdir(s, 0755);
	snprintf(s, sizeof s, "%s/capabilities", d); mkdir(s, 0755);
	F("name", "%s\n", c->name); F("phys", "%s\n", c->phys); F("uniq", "%s\n", c->uniq); F("properties", "0\n");
	F("id/bustype", "%04x\n", c->bus); F("id/vendor", "%04x\n", c->vendor); F("id/product", "%04x\n", c->product); F("id/version", "%04x\n", c->version);
	F("capabilities/ev", "%s\n", hexbits(c->ev, 8)); F("capabilities/key", "%s\n", hexbits(c->key, 96));
	F("capabilities/abs", "%s\n", hexbits(c->abs, 8)); F("capabilities/ff", "%s\n", hexbits(c->ff, 16));
	F("capabilities/rel", "0\n"); F("capabilities/msc", "0\n"); F("capabilities/led", "0\n"); F("capabilities/snd", "0\n"); F("capabilities/sw", "0\n");
	F("uevent", "PRODUCT=%x/%x/%x/%x\nNAME=\"%s\"\nEV=%s\nKEY=%s\nABS=%s\n", c->bus, c->vendor, c->product, c->version, c->name,
	    hexbits(c->ev, 8), hexbits(c->key, 96), hexbits(c->abs, 8));
#undef F
	snprintf(s, sizeof s, "%s/subsystem", d); symlink("../../../../class/input", s);
	snprintf(s, sizeof s, "%s/dev", e); put(s, "13:%d\n", TUX_INPUT_MINOR + n);
	snprintf(s, sizeof s, "%s/uevent", e); put(s, "MAJOR=13\nMINOR=%d\nDEVNAME=input/event%d\n", TUX_INPUT_MINOR + n, n);
	snprintf(s, sizeof s, "%s/subsystem", e); symlink("../../../../../class/input", s);
	snprintf(s, sizeof s, "%s/device", e); symlink("..", s);
	snprintf(s, sizeof s, "../../devices/virtual/input/input%d", n); symlink(s, path("sys/class/input/input%d", n));
	snprintf(s, sizeof s, "../../devices/virtual/input/input%d/event%d", n, n);
	symlink(s, path("sys/class/input/event%d", n)); symlink(s, path("sys/dev/char/13:%d", TUX_INPUT_MINOR + n));
	props(p, pr, sizeof pr, '\n');
	char db[700] = "I:1\n";
	for (char *l = strtok(pr, "\n"); l; l = strtok(NULL, "\n")) { strlcat(db, "E:", sizeof db); strlcat(db, l, sizeof db); strlcat(db, "\n", sizeof db); }
	put(path("udev/data/c13:%d", TUX_INPUT_MINOR + n), "%s", db);
	put(path("udev/data/+input:input%d", n), "%s", db);
}
static void unpublish(int n)
{
	unlink(path("dev/event%d", n));
	unlink(path("caps/event%d", n));
	unlink(path("sys/class/input/event%d", n)); unlink(path("sys/class/input/input%d", n));
	unlink(path("sys/dev/char/13:%d", TUX_INPUT_MINOR + n));
	unlink(path("udev/data/c13:%d", TUX_INPUT_MINOR + n)); unlink(path("udev/data/+input:input%d", n));
	rmtree(path("sys/devices/virtual/input/input%d", n));
}

// --- Grafikkarten ----------------------------------------------------------------------------
// libdrm und Mesa finden zu /dev/dri/* über /sys/dev/char/226:<n> das PCI-Gerät und damit den Treiber. PureDarwins Kern nennt alles in
// kern.pd_dri.devices, je Zeile "Nummer pci:DDDD:BB:DD.F Hersteller Gerät Unterhersteller Untergerät Revision"; ab 128 sind es renderD<n>
static void gpus(void)
{
	size_t n = 0;
	if (sysctlbyname("kern.pd_dri.devices", NULL, &n, NULL, 0) || !n) return;
	char *t = calloc(1, n + 1);
	if (!t || sysctlbyname("kern.pd_dri.devices", t, &n, NULL, 0)) { free(t); return; }
	for (char *next = NULL, *l = strtok_r(t, "\n", &next); l; l = strtok_r(NULL, "\n", &next)) {
		unsigned m, dom, bus, dev, fn, v, d, sv, sd, rev;
		if (sscanf(l, "%u pci:%x:%x:%x.%x %x %x %x %x %x", &m, &dom, &bus, &dev, &fn, &v, &d, &sv, &sd, &rev) != 10) continue;
		char slot[32], pd[128], node[32], g[256], s[512];
		snprintf(slot, sizeof slot, "%04x:%02x:%02x.%x", dom, bus, dev, fn);
		snprintf(pd, sizeof pd, "sys/devices/pci%04x:%02x/%s", dom, bus, slot);
		snprintf(node, sizeof node, m < 128 ? "card%u" : "renderD%u", m);
		snprintf(g, sizeof g, "%s/drm/%s", pd, node);
		mkdirs(path("%s", g)); mkdirs(path("sys/bus/pci/devices")); mkdirs(path("sys/class/drm"));
		put(path("%s/vendor", pd), "0x%04x\n", v); put(path("%s/device", pd), "0x%04x\n", d);
		put(path("%s/subsystem_vendor", pd), "0x%04x\n", sv); put(path("%s/subsystem_device", pd), "0x%04x\n", sd);
		put(path("%s/revision", pd), "0x%02x\n", rev); put(path("%s/class", pd), "0x030000\n");
		put(path("%s/uevent", pd), "PCI_CLASS=30000\nPCI_ID=%04X:%04X\nPCI_SUBSYS_ID=%04X:%04X\nPCI_SLOT_NAME=%s\n", v, d, sv, sd, slot);
		uint8_t cfg[64] = {(uint8_t)v, (uint8_t)(v >> 8), (uint8_t)d, (uint8_t)(d >> 8), [8] = (uint8_t)rev, [11] = 3,
			[44] = (uint8_t)sv, (uint8_t)(sv >> 8), (uint8_t)sd, (uint8_t)(sd >> 8)};
		FILE *f = fopen(path("%s/config", pd), "w");   // der Kopf des PCI-Konfigurationsbereichs
		if (f) { fwrite(cfg, 1, sizeof cfg, f); fclose(f); }
		symlink("../../../bus/pci", path("%s/subsystem", pd));
		snprintf(s, sizeof s, "../../../%s", pd + 4); symlink(s, path("sys/bus/pci/devices/%s", slot));
		put(path("%s/dev", g), "226:%u\n", m);
		put(path("%s/uevent", g), "MAJOR=226\nMINOR=%u\nDEVNAME=dri/%s\nDEVTYPE=drm_minor\n", m, node);
		symlink("../..", path("%s/device", g)); symlink("../../../../../class/drm", path("%s/subsystem", g));
		snprintf(s, sizeof s, "../../%s", g + 4);
		symlink(s, path("sys/class/drm/%s", node)); symlink(s, path("sys/dev/char/226:%u", m));
		put(path("udev/data/c226:%u", m), "I:1\nE:ID_PATH=pci-%s\nE:ID_FOR_SEAT=drm-pci-%s\nG:seat\nG:uaccess\n", slot, slot);
		LOG("Grafikkarte %s: %s %04x:%04x", node, slot, v, d);
	}
	free(t);
}

// --- Zuordnung der HID-Felder (hid-input.c, hid-playstation.c) ----------------------------------
static int free_code(const uint8_t *bits, int code, int max) { while (code < max && getb(bits, code)) code++; return code; }

static void add_element(pad *p, IOHIDElementRef el, int app)
{
	IOHIDElementType t = IOHIDElementGetType(el);
	if (t != kIOHIDElementTypeInput_Misc && t != kIOHIDElementTypeInput_Button && t != kIOHIDElementTypeInput_Axis) return;
	uint32_t page = IOHIDElementGetUsagePage(el), u = IOHIDElementGetUsage(el);
	struct tux_input_caps *c = p->c;
	emap m = {.cookie = IOHIDElementGetCookie(el), .min = (int32_t)IOHIDElementGetLogicalMin(el), .max = (int32_t)IOHIDElementGetLogicalMax(el)};
	int code = -1;
	if (page == 9 && u >= 1 && u <= 80) {
		static const uint16_t ps[] = {0x134, 0x130, 0x131, 0x133, 0x136, 0x137, 0x138, 0x139, 0x13a, 0x13b, 0x13d, 0x13e, 0x13c};
		m.kind = 1;
		if (p->sony) { if (u > 13) return; code = ps[u - 1]; }   // 14: Druck auf das Touchpad, unter Linux ein eigenes Gerät
		else code = u <= 16 ? (app == 4 ? 0x120 : 0x130) + (int)u - 1 : 0x2c0 + (int)u - 17;
	} else if (page == 1 && u >= 0x30 && u <= 0x38) {
		if (IOHIDElementIsRelative(el)) return;
		static const uint8_t ps[] = {0, 1, 3, 2, 5, 4};   // Z/Rz ist der rechte Stick, Rx/Ry sind die Schultertasten
		m.kind = 2;
		code = p->sony && u <= 0x35 ? ps[u - 0x30] : (int)(u & 15);
	} else if (page == 1 && u == 0x39) { m.kind = 3; code = HAT0X; while (code < HAT0X + 8 && getb(c->abs, code)) code += 2; }
	else if (page == 1 && u >= 0x90 && u <= 0x93) { m.kind = 4; code = (int)u; }
	else if (page == 1 && u == 0x3d) { m.kind = 1; code = 0x13b; }
	else if (page == 1 && u == 0x3e) { m.kind = 1; code = 0x13a; }
	else if (page == 1 && u == 0x85) { m.kind = 1; code = 139; }
	else if (page == 2) {
		m.kind = 2;
		code = u == 0xba ? 7 : u == 0xbb ? 6 : u == 0xc4 ? 9 : u == 0xc5 ? 10 : u == 0xc8 ? 8 : -1;
	} else if (page == 12) { m.kind = 1; code = u == 0x223 ? 172 : u == 0x224 ? 158 : u == 0xb2 ? 167 : -1; }
	if (code < 0) return;
	if (m.kind == 1) { code = free_code(c->key, code, 0x2ff); setb(c->key, code); setb(c->ev, EV_KEY); }
	else if (m.kind == 2) {
		code = free_code(c->abs, code, 0x3f);
		setb(c->abs, code);
		struct tux_input_abs *a = &c->ai[code];
		a->min = m.min; a->max = m.max;
		if (!p->sony) { a->fuzz = (m.max - m.min) >> 8; a->flat = (m.max - m.min) >> 4; }
		// bis zum ersten Bericht: Sticks in der Mitte, Schultertasten und Pedale los
		bool trig = p->sony ? code == 2 || code == 5 : code >= 6;
		a->value = trig ? m.min : (int32_t)(((int64_t)m.min + m.max + 1) / 2);
	} else {
		int x = m.kind == 3 ? code : HAT0X;
		for (int i = 0; i < 2; i++) { setb(c->abs, x + i); c->ai[x + i].min = -1; c->ai[x + i].max = 1; }
	}
	if (m.kind >= 2) setb(c->ev, EV_ABS);
	m.code = (uint16_t)code;
	p->m = realloc(p->m, sizeof *p->m * (size_t)(p->nm + 1));
	p->m[p->nm++] = m;
}

// --- Ereignisse ------------------------------------------------------------------------------
static bool cl_write(client *k, const void *b, size_t n)
{
	if (k->nrest) {
		ssize_t r = write(k->fd, k->rest, (size_t)k->nrest);
		if (r <= 0) return false;
		memmove(k->rest, k->rest + r, (size_t)(k->nrest -= (int)r));
		if (k->nrest) return false;
	}
	ssize_t r = write(k->fd, b, n);
	if (r < 0) return false;
	size_t part = (size_t)r % 24;
	if (part) { k->nrest = 24 - (int)part; memcpy(k->rest, (const uint8_t *)b + r, (size_t)k->nrest); }
	return (size_t)r == n;
}
static void flush(pad *p)   // ein Bericht des Geräts = ein Bündel mit SYN_REPORT
{
	if (!p->nq) return;
	struct timespec rt, mt;
	clock_gettime(CLOCK_REALTIME, &rt);
	clock_gettime(CLOCK_MONOTONIC, &mt);
	for (int i = 0; i < MAXCLI; i++) {
		client *k = &p->cl[i];
		if (k->fd < 0) continue;
		struct tux_input_event e[131];
		int n = 0;
		struct timespec *t = k->clock ? &mt : &rt;
#define E(ty, co, va) e[n++] = (struct tux_input_event){t->tv_sec, t->tv_nsec / 1000, ty, co, va}
		if (k->lost) { E(EV_SYN, SYN_DROPPED, 0); E(EV_SYN, SYN_REPORT, 0); }
		for (int j = 0; j < p->nq; j++) E(p->q[j].type, p->q[j].code, p->q[j].value);
		E(EV_SYN, SYN_REPORT, 0);
#undef E
		k->lost = !cl_write(k, e, sizeof *e * (size_t)n);
	}
	p->nq = 0;
}
static void emit(pad *p, uint16_t type, uint16_t code, int32_t v)
{
	struct tux_input_caps *c = p->c;
	if (type == EV_KEY) {
		if (getb(c->state, code) == !!v) return;
		c->state[code / 8] ^= (uint8_t)(1 << code % 8);
	} else {
		if (c->ai[code].value == v) return;
		c->ai[code].value = v;
	}
	if (p->nq == 128) flush(p);
	p->q[p->nq].type = type; p->q[p->nq].code = code; p->q[p->nq++].value = v;
}
static void on_value(void *ctx, IOReturn r, void *sender, IOHIDValueRef val)
{
	(void)r; (void)sender;
	pad *p = ctx;
	uint32_t ck = IOHIDElementGetCookie(IOHIDValueGetElement(val));
	uint64_t ts = IOHIDValueGetTimeStamp(val);
	if (IOHIDValueGetLength(val) > 8) return;
	int32_t v = (int32_t)IOHIDValueGetIntegerValue(val);
	pthread_mutex_lock(&lk);
	if (p->used) {
		if (ts != p->ts) flush(p);
		p->ts = ts;
		for (int i = 0; i < p->nm; i++) {
			emap *m = &p->m[i];
			if (m->cookie != ck) continue;
			if (m->kind == 1) emit(p, EV_KEY, m->code, v != 0);
			else if (m->kind == 2) emit(p, EV_ABS, m->code, v);
			else if (m->kind == 3) {
				static const int8_t hx[] = {0, 1, 1, 1, 0, -1, -1, -1}, hy[] = {-1, -1, 0, 1, 1, 1, 0, -1};
				int k = v - m->min;
				if (m->max - m->min == 3) k *= 2;   // Kreuz mit nur vier Richtungen
				bool in = v >= m->min && v <= m->max && k < 8;
				emit(p, EV_ABS, m->code, in ? hx[k] : 0);
				emit(p, EV_ABS, m->code + 1, in ? hy[k] : 0);
			} else {   // 0x90 oben, 0x91 unten, 0x92 rechts, 0x93 links
				int ax = m->code >= 0x92 ? HAT0X : HAT0X + 1, dir = m->code == 0x90 || m->code == 0x93 ? -1 : 1;
				if (v) emit(p, EV_ABS, (uint16_t)ax, dir);
				else if (p->c->ai[ax].value == dir) emit(p, EV_ABS, (uint16_t)ax, 0);
			}
		}
	}
	pthread_mutex_unlock(&lk);
}
static void before_sleep(CFRunLoopObserverRef o, CFRunLoopActivity a, void *ctx)
{
	(void)o; (void)a; (void)ctx;
	pthread_mutex_lock(&lk);
	for (int i = 0; i < MAXPAD; i++) if (pads[i].used) flush(&pads[i]);
	pthread_mutex_unlock(&lk);
}

// --- Vibration ---------------------------------------------------------------------------------
static void motors(pad *p)   // Summe aller laufenden Effekte
{
	uint32_t s = 0, w = 0;
	for (int i = 0; i < MAXCLI; i++) {
		client *k = &p->cl[i];
		if (k->fd < 0 || k->playing < 0) continue;
		s += k->level[k->playing] >> 16; w += k->level[k->playing] & 0xffff;
	}
	if (s > 0xffff) s = 0xffff;
	if (w > 0xffff) w = 0xffff;
	uint32_t m = (s >> 8) << 8 | w >> 8;
	if (m == p->motors || !p->sony || !p->usb) return;
	p->motors = m;
	uint8_t r[48] = {0};
	CFIndex n;
	if (p->sony == 4) { r[0] = 5; r[1] = 1; r[4] = (uint8_t)m; r[5] = (uint8_t)(m >> 8); n = 32; }
	else { r[0] = 2; r[1] = 3; r[3] = (uint8_t)m; r[4] = (uint8_t)(m >> 8); n = 48; }
	IOReturn e = IOHIDDeviceSetReport(p->dev, kIOHIDReportTypeOutput, r[0], r, n);
	LOG("Vibration %04x -> 0x%x", m, e);
}
static void from_client(pad *p, client *k, const struct tux_input_event *e)
{
	if (e->type == TUX_EV_CLOCK) k->clock = e->value != 0;
	else if (e->code < MAXFF && e->type == TUX_EV_UPLOAD) { k->level[e->code] = (uint32_t)e->value; k->len[e->code] = (int)e->sec; if (k->playing == e->code) motors(p); }
	else if (e->code < MAXFF && e->type == TUX_EV_ERASE) { if (k->playing == e->code) k->playing = -1; k->level[e->code] = 0; motors(p); }
	else if (e->code < MAXFF && e->type == EV_FF) {
		if (e->value > 0) { k->playing = e->code; k->until = k->len[e->code] ? now_ms() + (int64_t)k->len[e->code] * e->value : INT64_MAX; }
		else if (k->playing == e->code) k->playing = -1;
		motors(p);
	}
}
static void cl_close(pad *p, client *k) { close(k->fd); k->fd = -1; k->playing = -1; motors(p); }

// Verbindungen der Programme: Anmeldung, Vibrationsbefehle, Ende
static void *server(void *arg)
{
	(void)arg;
	for (;;) {
		struct pollfd f[1 + MAXPAD * (1 + MAXCLI)];
		struct { pad *p; client *k; } w[1 + MAXPAD * (1 + MAXCLI)];
		int n = 0;
		int64_t next = INT64_MAX;
		f[n++] = (struct pollfd){wake[0], POLLIN, 0};
		pthread_mutex_lock(&lk);
		for (int i = 0; i < MAXPAD; i++) {
			pad *p = &pads[i];
			if (!p->used) continue;
			w[n].p = p; w[n].k = NULL; f[n++] = (struct pollfd){p->lfd, POLLIN, 0};
			for (int j = 0; j < MAXCLI; j++) {
				if (p->cl[j].fd < 0) continue;
				if (p->cl[j].playing >= 0 && p->cl[j].until < next) next = p->cl[j].until;
				w[n].p = p; w[n].k = &p->cl[j]; f[n++] = (struct pollfd){p->cl[j].fd, POLLIN, 0};
			}
		}
		pthread_mutex_unlock(&lk);
		int64_t wait = next == INT64_MAX ? -1 : next - now_ms();
		int r = poll(f, (nfds_t)n, wait < 0 ? (next == INT64_MAX ? -1 : 0) : (int)(wait > 60000 ? 60000 : wait));
		if (r < 0 && errno != EINTR) { perror("poll"); sleep(1); }
		pthread_mutex_lock(&lk);
		if (r > 0 && f[0].revents) { char b[64]; (void)!read(wake[0], b, sizeof b); pthread_mutex_unlock(&lk); continue; }   // Geräteliste geändert
		for (int i = 1; r > 0 && i < n; i++) {
			if (!f[i].revents || !w[i].p->used) continue;
			pad *p = w[i].p;
			client *k = w[i].k;
			if (!k) {
				int c = accept(p->lfd, NULL, NULL);
				if (c < 0) continue;
				for (k = p->cl; k < p->cl + MAXCLI && k->fd >= 0; k++);
				if (k == p->cl + MAXCLI) { close(c); continue; }
				memset(k, 0, sizeof *k);
				k->fd = c;
				k->playing = -1;
				int sz = 24 * 4096, on = 1;
				setsockopt(c, SOL_SOCKET, SO_SNDBUF, &sz, sizeof sz);
				setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
				fcntl(c, F_SETFL, O_NONBLOCK);
				fcntl(c, F_SETFD, FD_CLOEXEC);
				continue;
			}
			ssize_t g = read(k->fd, k->in + k->nin, 24 - (size_t)k->nin);
			if (g == 0 || (g < 0 && errno != EAGAIN && errno != EINTR)) { cl_close(p, k); continue; }
			if (g > 0 && (k->nin += (int)g) == 24) { struct tux_input_event e; memcpy(&e, k->in, 24); k->nin = 0; from_client(p, k, &e); }
		}
		int64_t t = now_ms();
		for (int i = 0; i < MAXPAD; i++) {
			if (!pads[i].used) continue;
			for (int j = 0; j < MAXCLI; j++) {
				client *k = &pads[i].cl[j];
				if (k->fd >= 0 && k->playing >= 0 && k->until <= t) { k->playing = -1; motors(&pads[i]); }
			}
		}
		pthread_mutex_unlock(&lk);
	}
	return NULL;
}

// --- Geräte ------------------------------------------------------------------------------------
static int num(IOHIDDeviceRef d, CFStringRef k)
{
	int v = 0;
	CFTypeRef r = IOHIDDeviceGetProperty(d, k);
	if (r && CFGetTypeID(r) == CFNumberGetTypeID()) CFNumberGetValue(r, kCFNumberIntType, &v);
	return v;
}
static void str(IOHIDDeviceRef d, CFStringRef k, char *o, size_t n)
{
	CFTypeRef r = IOHIDDeviceGetProperty(d, k);
	o[0] = 0;
	if (r && CFGetTypeID(r) == CFStringGetTypeID()) CFStringGetCString(r, o, (CFIndex)n, kCFStringEncodingUTF8);
	for (char *s = o; *s; s++) if (*s == '\n' || *s == '"') *s = ' ';
	for (size_t l = strlen(o); l && o[l - 1] == ' ';) o[--l] = 0;
}

static void added(void *ctx, IOReturn r, void *sender, IOHIDDeviceRef dev)
{
	(void)ctx; (void)r; (void)sender;
	pthread_mutex_lock(&lk);
	pad *p = NULL;
	for (int i = 0; i < MAXPAD; i++) if (pads[i].used && pads[i].dev == dev) goto out;
	for (int i = 0; i < MAXPAD && !p; i++) if (!pads[i].used) { p = &pads[i]; memset(p, 0, sizeof *p); p->id = i; }
	if (!p) goto out;
	for (int i = 0; i < MAXCLI; i++) { p->cl[i].fd = -1; p->cl[i].playing = -1; }
	int fd = open(path("caps/event%d", p->id), O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (fd < 0 || ftruncate(fd, sizeof *p->c)) { if (fd >= 0) close(fd); goto out; }
	p->c = mmap(NULL, sizeof *p->c, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	close(fd);
	if (p->c == MAP_FAILED) goto out;
	struct tux_input_caps *c = p->c;
	char man[64], prod[64], tr[32];
	str(dev, CFSTR(kIOHIDManufacturerKey), man, sizeof man);
	str(dev, CFSTR(kIOHIDProductKey), prod, sizeof prod);
	str(dev, CFSTR(kIOHIDTransportKey), tr, sizeof tr);
	str(dev, CFSTR(kIOHIDSerialNumberKey), c->uniq, sizeof c->uniq);
	bool bt = !strncmp(tr, "Bluetooth", 9);
	c->bus = bt ? 5 : 3;
	c->vendor = (uint16_t)num(dev, CFSTR(kIOHIDVendorIDKey));
	c->product = (uint16_t)num(dev, CFSTR(kIOHIDProductIDKey));
	c->version = 0x0111;   // Linux nimmt die HID-Fassung des Geräts; 1.11 ist die übliche
	if (!prod[0]) snprintf(prod, sizeof prod, "HID %04x:%04x", c->vendor, c->product);
	if (bt || !man[0] || !strncmp(prod, man, strlen(man))) strlcpy(c->name, prod, sizeof c->name);
	else snprintf(c->name, sizeof c->name, "%s %s", man, prod);
	snprintf(c->phys, sizeof c->phys, "%s-%x/input0", bt ? "bt" : "usb", num(dev, CFSTR(kIOHIDLocationIDKey)));
	if (c->vendor == 0x054c) {
		p->sony = c->product == 0x05c4 || c->product == 0x09cc || c->product == 0x0ba0 ? 4 : c->product == 0x0ce6 || c->product == 0x0df2 ? 5 : 0;
		if (p->sony) c->version |= 0x8000;   // Kennzeichen von hid-playstation
	}
	p->usb = !bt;
	p->dev = dev;
	CFArrayRef els = IOHIDDeviceCopyMatchingElements(dev, NULL, 0);
	int app = num(dev, CFSTR(kIOHIDPrimaryUsageKey));
	setb(c->ev, EV_SYN);
	for (CFIndex i = 0; els && i < CFArrayGetCount(els); i++) add_element(p, (IOHIDElementRef)CFArrayGetValueAtIndex(els, i), app);
	if (els) CFRelease(els);
	if (p->sony && p->usb) { setb(c->ev, EV_FF); setb(c->ff, FF_RUMBLE); setb(c->ff, FF_GAIN); }
	if (!p->nm) { LOG("%s: keine Tasten oder Achsen", c->name); munmap(p->c, sizeof *p->c); unpublish(p->id); goto out; }
	c->magic = TUX_INPUT_MAGIC;
	struct sockaddr_un a = {.sun_family = AF_UNIX};
	strlcpy(a.sun_path, path("dev/event%d", p->id), sizeof a.sun_path);
	unlink(a.sun_path);
	p->lfd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (p->lfd < 0 || bind(p->lfd, (void *)&a, sizeof a) || listen(p->lfd, 16)) { perror("tux-input: Socket"); munmap(p->c, sizeof *p->c); unpublish(p->id); goto out; }
	fcntl(p->lfd, F_SETFD, FD_CLOEXEC);
	CFRetain(dev);
	p->used = 1;
	publish(p);
	announce(p, "add");
	IOHIDDeviceRegisterInputValueCallback(dev, on_value, p);
	fprintf(stderr, "tux-input: event%d = %s (%04x:%04x, %d Felder)\n", p->id, c->name, c->vendor, c->product, p->nm);
	(void)!write(wake[1], "x", 1);
out:
	pthread_mutex_unlock(&lk);
}
static void removed(void *ctx, IOReturn r, void *sender, IOHIDDeviceRef dev)
{
	(void)ctx; (void)r; (void)sender;
	pthread_mutex_lock(&lk);
	for (int i = 0; i < MAXPAD; i++) {
		pad *p = &pads[i];
		if (!p->used || p->dev != dev) continue;
		fprintf(stderr, "tux-input: event%d entfernt\n", p->id);
		p->used = 0;
		for (int j = 0; j < MAXCLI; j++) if (p->cl[j].fd >= 0) { close(p->cl[j].fd); p->cl[j].fd = -1; }
		close(p->lfd);
		announce(p, "remove");
		unpublish(p->id);
		munmap(p->c, sizeof *p->c);
		free(p->m);
		p->m = NULL;
		CFRelease(dev);
		(void)!write(wake[1], "x", 1);
	}
	pthread_mutex_unlock(&lk);
}

int main(int argc, char **argv)
{
	verbose = argc > 1 && !strcmp(argv[1], "-v");
	setvbuf(stderr, NULL, _IOLBF, 0);
	signal(SIGPIPE, SIG_IGN);
	umask(022);
	snprintf(base, sizeof base, "/var/run/user/%u/tux-input", getuid());
	mkdir(base, 0700);
	int l = open(path("lock"), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (l < 0) { fprintf(stderr, "tux-input: %s: %s\n", base, strerror(errno)); return 1; }
	if (flock(l, LOCK_EX | LOCK_NB)) return 0;   // läuft schon
	char pid[16];
	ftruncate(l, 0);
	(void)!write(l, pid, (size_t)snprintf(pid, sizeof pid, "%d\n", getpid()));
	static const char *const old[] = {"dev", "caps", "sys", "udev", "udevd"};
	for (int i = 0; i < 5; i++) rmtree(path("%s", old[i]));   // mon/ bleibt: schon laufende Programme warten dort
	static const char *const dirs[] = {"dev", "caps", "mon", "sys/class/input", "sys/bus", "sys/dev/char", "sys/dev/block", "sys/devices/virtual/input", "udev/data"};
	for (size_t i = 0; i < sizeof dirs / sizeof *dirs; i++) mkdirs(path("%s", dirs[i]));
	gpus();
	put(path("udev/control"), "%s", "");   // libudev horcht nur, wenn es das gibt
	udevd = socket(AF_UNIX, SOCK_DGRAM, 0);
	struct sockaddr_un a = {.sun_family = AF_UNIX};
	strlcpy(a.sun_path, path("udevd"), sizeof a.sun_path);
	if (udevd < 0 || bind(udevd, (void *)&a, sizeof a)) { perror("tux-input: udevd"); return 1; }
	fcntl(udevd, F_SETFL, O_NONBLOCK);
	if (pipe(wake)) return 1;
	fcntl(wake[1], F_SETFL, O_NONBLOCK);

	IOHIDManagerRef mgr = IOHIDManagerCreate(NULL, kIOHIDOptionsTypeNone);
	if (!mgr) { fprintf(stderr, "tux-input: kein HID-Manager\n"); return 1; }
	CFMutableArrayRef want = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
	static const int usages[] = {kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad, kHIDUsage_GD_MultiAxisController};
	for (int i = 0; i < 3; i++) {
		int pg = kHIDPage_GenericDesktop;
		CFMutableDictionaryRef m = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		CFDictionarySetValue(m, CFSTR(kIOHIDDeviceUsagePageKey), CFNumberCreate(NULL, kCFNumberIntType, &pg));
		CFDictionarySetValue(m, CFSTR(kIOHIDDeviceUsageKey), CFNumberCreate(NULL, kCFNumberIntType, &usages[i]));
		CFArrayAppendValue(want, m);
	}
	IOHIDManagerSetDeviceMatchingMultiple(mgr, want);
	IOHIDManagerRegisterDeviceMatchingCallback(mgr, added, NULL);
	IOHIDManagerRegisterDeviceRemovalCallback(mgr, removed, NULL);
	IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
	IOReturn e = IOHIDManagerOpen(mgr, kIOHIDOptionsTypeNone);
	if (e) fprintf(stderr, "tux-input: IOHIDManagerOpen 0x%x\n", e);
	CFRunLoopObserverRef o = CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, 0, before_sleep, NULL);
	CFRunLoopAddObserver(CFRunLoopGetCurrent(), o, kCFRunLoopDefaultMode);
	pthread_t t;
	pthread_create(&t, NULL, server, NULL);
	LOG("bereit in %s", base);
	CFRunLoopRun();
	return 0;
}
