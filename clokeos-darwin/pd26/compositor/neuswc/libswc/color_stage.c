/* ClokeOS: Farbe je Bildschirm.
 *
 * Was die Fenster zeigen, ist sRGB. Was ein Bildschirm daraus macht, hängt von seinen Grundfarben, seinem Weiß und seinen
 * Tonkurven ab. Ist er ausgemessen, rechnet diese Stufe das Bild zuletzt für ihn um: Matrix im linearen Licht, dann je Kanal eine
 * Kurve, mit feinem Raster gegen Streifen in Verläufen. Die Grafikkarte rechnet im Schattierer (neuwld/gl.c), ohne sie rechnet
 * hier der Prozessor. Bildschirmfotos liegen vor dieser Stufe und bleiben sRGB.
 *
 * Aufgehoben wird je Bildschirm (Schlüssel aus dessen EDID) eine Datei in COLOR_DIR. Die Programme sprechen über COLOR_SOCKET,
 * die Sprache steht in include/clokecolor.h; angenommen wird nur, wer angemeldet ist, und root. Ein Versuch (TRY) gilt, solange
 * dessen Verbindung steht, damit ein abgestürztes Programm nie eine schiefe Farbe hinterlässt.
 */

#include "color_stage.h"
#include "compositor.h"
#include "fb.h"
#include "internal.h"
#include "pointer.h"
#include "screen.h"
#include "seat.h"
#include "util.h"

#include "clokecolor.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <wayland-server.h>
#include <wld/wld.h>

#define COLOR_DIR "/var/db/clokeos-color"
#define DISPLAYS 8
#define TALKERS 24
#define LEVELS 65536

static struct shown {
	bool known;
	char key[64];
	uint8_t edid[512];
	size_t edid_length;
	struct cloke_color kept, tried;    // version 0: keine
	int trier;                         // wessen Versuch gerade gilt
	bool hdr;                          // der Bildschirm bekommt gerade HDR10
	bool refused;                      // der Treiber wollte kein HDR, bis jemand es neu verlangt
	bool on;                           // die Stufe wirkt
	struct wld_color_stage stage;
	uint16_t curve[3][256];
	// für den Prozessor: ohne Matrix direkt, sonst über das lineare Licht; 65280 = voll
	uint16_t direct[3][256];
	uint16_t *out;
} shown[DISPLAYS];

static struct talker {
	int fd;
	struct wl_event_source *source;
	size_t got;
	struct cloke_color_ask ask;
} talkers[TALKERS];

static uint16_t light[256];                // Bildpunktwert → Licht
static uint32_t serial;

static float
pq(float nits)
{
	float g = powf(fmaxf(nits, 0) / 10000, .1593017578f);

	return powf((.8359375f + 18.8515625f * g) / (1 + 18.6875f * g), 78.84375f);
}

// die geltende Farbe eines Bildschirms in das umrechnen, was Grafikkarte und Prozessor brauchen
static void
work_out(struct shown *d)
{
	const struct cloke_color *c = d->tried.version ? &d->tried : &d->kept;
	bool stage = c->version && (c->flags & CLOKE_COLOR_STAGE);
	int slot = (int)(d - shown);

	// 709 → 2020, damit die Farben der Fenster in HDR nicht aufleuchten, und P3 → 2020 für die Filme
	static const float narrow[9] = { .6274f, .3293f, .0433f, .0691f, .9195f, .0114f, .0164f, .0880f, .8956f };
	static const float wide[9] = { .75383f, .19860f, .04757f, .04575f, .94178f, .01248f, -.00121f, .01760f, .98361f };

	d->on = stage || d->hdr;
	free(d->out);
	d->out = NULL;
	if (!d->on)
		return;
	memset(&d->stage, 0, sizeof(d->stage));
	d->stage.serial = ++serial;
	d->stage.slot = slot;
	d->stage.pq = d->hdr;
	d->stage.deep = d->hdr && !fb_hdr_test();
	d->stage.white = ClokeColorWhite(c);
	d->stage.room = log2f(ClokeColorRoom(c));
	for (int i = 0; i < 9; i++) {
		d->stage.matrix[i] = stage && !d->hdr ? c->matrix[i] : i % 4 == 0;
		if (d->hdr) {
			// der Weißpunkt gilt auch in HDR, die Grundfarben gibt dort die Norm vor
			float k = stage ? c->matrix[i / 3 * 3] + c->matrix[i / 3 * 3 + 1] + c->matrix[i / 3 * 3 + 2] : 1;

			d->stage.matrix[i] = narrow[i] * k;
			d->stage.wide[i] = wide[i] * k;
		}
		if (fabsf(d->stage.matrix[i] - (i % 4 == 0)) > .0005f)
			d->stage.mixing = true;
	}
	for (int k = 0; k < 3; k++)
		for (int i = 0; i < 256; i++) {
			d->curve[k][i] = stage && !d->hdr ? c->curve[k][i] : i * 257;
			d->direct[k][i] = (uint16_t)((d->curve[k][i] * 65280u + 32767) / 65535);
		}
	d->stage.curve = d->curve;
	if (!d->stage.mixing || !(d->out = malloc(3 * LEVELS * sizeof(*d->out))))
		return;
	for (int i = 0; i < LEVELS; i++) {
		float l = (float)i / (LEVELS - 1), t = powf(l, 1 / 2.2f) * 255;
		int at = t >= 255 ? 254 : (int)t;
		uint16_t code = (uint16_t)lrintf(pq(l * d->stage.white) * 65472);

		for (int k = 0; k < 3; k++)
			d->out[k * LEVELS + i] = d->hdr ? code : (uint16_t)lrintf((d->curve[k][at] + (d->curve[k][at + 1] - d->curve[k][at]) * (t - at)) * 65280 / 65535);
	}
}

// Bildpunkt nach der Farbstufe, je Kanal 65280 = voll (HDR, dort nur für den Zeiger: 65472)
static inline void
through(const struct shown *d, uint32_t pixel, uint32_t to[3])
{
	uint32_t c[3] = { pixel >> 16 & 255, pixel >> 8 & 255, pixel & 255 };

	if (!d->out) {
		for (int k = 0; k < 3; k++)
			to[k] = d->direct[k][c[k]];
		return;
	}
	float l[3] = { light[c[0]], light[c[1]], light[c[2]] };
	for (int k = 0; k < 3; k++) {
		const float *m = d->stage.matrix + k * 3;
		float v = m[0] * l[0] + m[1] * l[1] + m[2] * l[2] + .5f;

		to[k] = d->out[k * LEVELS + (v <= 0 ? 0 : v >= LEVELS - 1 ? LEVELS - 1 : (int)v)];
	}
}

void
color_row(int display, uint32_t *pixels, int count, int x, int y)
{
	static const uint8_t grid[4][4] = { { 8, 136, 40, 168 }, { 200, 72, 232, 104 }, { 56, 184, 24, 152 }, { 248, 120, 216, 88 } };
	const struct shown *d;
	uint32_t last = 0, v[3];

	// HDR rechnet nur die Grafikkarte (fb_hdr_able)
	if (display < 0 || display >= DISPLAYS || !(d = &shown[display])->on || d->hdr)
		return;
	through(d, last, v);
	for (int i = 0; i < count; i++) {
		uint32_t p = pixels[i] & 0xffffff, g = grid[y & 3][(x + i) & 3];

		if (p != last)
			through(d, last = p, v);
		pixels[i] = 0xff000000u | (v[0] + g) >> 8 << 16 | (v[1] + g) >> 8 << 8 | (v[2] + g) >> 8;
	}
}

void
color_cursor(int display, uint32_t *pixels, size_t count)
{
	const struct shown *d = &shown[display];

	if (!d->on)
		return;
	for (size_t i = 0; i < count; i++) {
		uint32_t a = pixels[i] >> 24, p = 0, v[3];

		if (a == 0)
			continue;
		for (int s = 0; s < 24; s += 8) {
			uint32_t c = ((pixels[i] >> s & 255) * 255 + a / 2) / a;
			p |= (c > 255 ? 255 : c) << s;
		}
		through(d, p, v);
		pixels[i] = a << 24;
		for (int k = 0; k < 3; k++)
			pixels[i] |= (v[k] / 256 * a + 127) / 255 << (16 - 8 * k);
	}
}

const struct wld_color_stage *
color_stage(int display)
{
	return display >= 0 && display < DISPLAYS && shown[display].on ? &shown[display].stage : NULL;
}

// Weiß muss hell und von Schwarz zu unterscheiden bleiben, sonst sähe niemand mehr, wo es sich rückgängig machen lässt
static bool
sound(const struct cloke_color *c)
{
	struct shown probe;
	uint32_t w[3], b[3];
	bool good;

	if (c->version != CLOKE_COLOR_VERSION || (c->flags & ~(CLOKE_COLOR_STAGE | CLOKE_COLOR_HDR)) || memchr(c->note, 0, sizeof(c->note)) == NULL)
		return false;
	for (int i = 0; i < 9; i++)
		if (!isfinite(c->matrix[i]) || fabsf(c->matrix[i]) > 8)
			return false;
	if (!isfinite(c->white) || !isfinite(c->peak) || !isfinite(c->frame) || !isfinite(c->black))
		return false;
	if (!(c->flags & CLOKE_COLOR_STAGE))
		return true;
	memset(&probe, 0, sizeof(probe));
	probe.kept = *c;
	work_out(&probe);
	through(&probe, 0xffffff, w);
	through(&probe, 0, b);
	free(probe.out);
	good = 2 * w[0] + 7 * w[1] + w[2] > 10 * 24000;
	for (int k = 0; k < 3; k++)
		good = good && b[k] < 24000 && w[k] > b[k];
	return good;
}

static void
file_name(const struct shown *d, char *path, size_t size)
{
	int n = snprintf(path, size, COLOR_DIR "/%s", d->key);

	for (char *p = path + sizeof(COLOR_DIR); n > 0 && *p; p++)
		if (!((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9') || *p == '-' || *p == '@'))
			*p = '_';
}

static void
fetch_kept(struct shown *d)
{
	struct cloke_color c;
	char path[160];
	int fd;

	memset(&d->kept, 0, sizeof(d->kept));
	file_name(d, path, sizeof(path));
	fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0)
		return;
	if (read(fd, &c, sizeof(c)) == sizeof(c) && sound(&c)) {
		d->kept = c;
		fprintf(stderr, "neuswc: Farbe für %s: %s\n", d->key, c.note);
	}
	close(fd);
}

static int
keep(struct shown *d, const struct cloke_color *c)
{
	char path[160], fresh[170];
	int fd, error = 0;

	file_name(d, path, sizeof(path));
	if (!c->version)
		return unlink(path) == 0 || errno == ENOENT ? 0 : errno;
	mkdir(COLOR_DIR, 0755);
	snprintf(fresh, sizeof(fresh), "%s.neu", path);
	unlink(fresh);
	fd = open(fresh, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
	if (fd < 0)
		return errno;
	if (write(fd, c, sizeof(*c)) != sizeof(*c) || fsync(fd) != 0)
		error = errno ? errno : EIO;
	if (close(fd) != 0 && !error)
		error = errno;
	if (!error && rename(fresh, path) != 0)
		error = errno;
	if (error)
		unlink(fresh);
	return error;
}

// nach jeder Änderung: HDR ein- oder ausschalten, neu rechnen, alles neu zeichnen
static void
settle(struct shown *d)
{
	const struct cloke_color *c = d->tried.version ? &d->tried : &d->kept;
	int display = (int)(d - shown);
	bool want = c->version && (c->flags & CLOKE_COLOR_HDR) && !d->refused && fb_hdr_able(display);

	if (want != d->hdr) {
		d->hdr = fb_set_hdr(display, want, c->peak, c->frame, c->black) && want;
		d->refused = want && !d->hdr;
		fprintf(stderr, "neuswc: Bildschirm %d: HDR %s\n", display, d->hdr ? "ein" : d->refused ? "abgelehnt" : "aus");
	}
	work_out(d);
	if (display == 0 && swc.seat && swc.seat->pointer)
		pointer_refresh_cursor(swc.seat->pointer);
	compositor_damage_all();
}

static void
look(int display)
{
	struct shown *d = &shown[display];
	uint8_t edid[sizeof(d->edid)];
	size_t length = 0;
	char key[sizeof(d->key)] = "";

	if (!framebuffer_identity(display, key, sizeof(key), edid, sizeof(edid), &length)) {
		d->known = false;
		d->on = false;
		return;
	}
	if (d->known && !strcmp(key, d->key))
		return;
	d->known = true;
	d->refused = false;
	strlcpy(d->key, key, sizeof(d->key));
	memcpy(d->edid, edid, length);
	d->edid_length = length;
	memset(&d->tried, 0, sizeof(d->tried));
	fetch_kept(d);
	settle(d);
}

void
color_displays_changed(void)
{
	for (int i = 0; i < DISPLAYS; i++)
		look(i);
}

// Die Bildspeicher sind neu (Anzeige neu verbunden, andere Auflösung, erstes Bild): HDR ist aus und muss wieder eingeschaltet
// werden. Gerufen mitten in einem Bild, deshalb erst danach
static void
look_again(void *data)
{
	(void)data;
	if (shown[0].known)
		settle(&shown[0]);
}

void
color_pictures_changed(void)
{
	const struct shown *d = &shown[0];
	const struct cloke_color *c = d->tried.version ? &d->tried : &d->kept;

	if (d->hdr || (d->known && (c->flags & CLOKE_COLOR_HDR) && !d->refused))
		wl_event_loop_add_idle(swc.event_loop, &look_again, NULL);
	shown[0].hdr = shown[0].stage.pq = false;
}

static void
hang_up(struct talker *t)
{
	compositor_end_glow((int)(t - talkers));
	wl_event_source_remove(t->source);
	close(t->fd);
	t->fd = -1;
	for (int i = 0; i < DISPLAYS; i++)
		if (shown[i].tried.version && shown[i].trier == (int)(t - talkers)) {
			memset(&shown[i].tried, 0, sizeof(shown[i].tried));
			settle(&shown[i]);
		}
}

// ein Programm sagt, wo in einem seiner Fenster ein HDR-Film läuft: auf welchem Bildschirm das ist, -1 das Fenster gibt es nicht
static int
show_glow(struct talker *t)
{
	struct cloke_glow *g = &t->ask.glow;
	struct swc_rectangle r = { g->x, g->y, (uint32_t)g->width, (uint32_t)g->height };
	pid_t pid = 0;

	g->title[sizeof(g->title) - 1] = 0;
	if (abs(g->x) > INT16_MAX || abs(g->y) > INT16_MAX || r.width > INT16_MAX || r.height > INT16_MAX || !r.height ||
	    getsockopt(t->fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &(socklen_t){ sizeof(pid) }) != 0 || pid <= 0)
		return -1;
	return compositor_set_glow((int)(t - talkers), pid, g->title, (uint32_t)g->window_width, (uint32_t)g->window_height, &r);
}

static void
answer(struct talker *t, struct cloke_color_screen *s)
{
	const struct cloke_color_ask *a = &t->ask;
	struct shown *d;
	struct screen *screen;

	memset(s, 0, sizeof(*s));
	s->magic = CLOKE_COLOR_MAGIC;
	s->display = a->display;
	s->result = EINVAL;
	for (int i = 0; i < DISPLAYS; i++)
		s->count += shown[i].known;
	if (a->magic == CLOKE_COLOR_MAGIC && a->what == CLOKE_COLOR_GLOW) {
		s->display = show_glow(t);
		s->result = s->display < 0 ? ENOENT : 0;
		if (s->display >= 0 && s->display < DISPLAYS && shown[s->display].hdr) {
			d = &shown[s->display];
			s->able = CLOKE_HDR_NOW;
			s->kept = d->tried.version ? d->tried : d->kept;
		}
		return;
	}
	if (a->magic != CLOKE_COLOR_MAGIC || a->display < 0 || a->display >= DISPLAYS || !shown[a->display].known)
		return;
	d = &shown[a->display];
	if (a->what == CLOKE_COLOR_TRY || a->what == CLOKE_COLOR_KEEP) {
		bool none = a->color.version == 0;

		if (!none && !sound(&a->color))
			return;
		if (a->what == CLOKE_COLOR_TRY) {
			d->tried = a->color;
			d->trier = (int)(t - talkers);
		} else {
			int error = keep(d, &a->color);

			if (error) {
				s->result = error;
				return;
			}
			d->kept = a->color;
			memset(&d->tried, 0, sizeof(d->tried));
		}
		d->refused = false;
		settle(d);
	} else if (a->what != CLOKE_COLOR_GET) {
		return;
	}
	s->result = 0;
	s->able = CLOKE_CAN_STAGE | (fb_hdr_able(a->display) ? CLOKE_CAN_HDR : 0) | (d->hdr ? CLOKE_HDR_NOW : 0);
	wl_list_for_each (screen, &swc.screens, link)
		if (screen->id == a->display) {
			s->x = screen->base.geometry.x;
			s->y = screen->base.geometry.y;
			s->width = (int32_t)screen->base.geometry.width;
			s->height = (int32_t)screen->base.geometry.height;
		}
	strlcpy(s->key, d->key, sizeof(s->key));
	s->edid_length = (uint32_t)d->edid_length;
	memcpy(s->edid, d->edid, d->edid_length);
	s->kept = d->kept;
}

static int
handle_talker(int fd, uint32_t mask, void *data)
{
	struct talker *t = data;
	struct cloke_color_screen s;
	ssize_t n;

	(void)mask;
	n = read(fd, (char *)&t->ask + t->got, sizeof(t->ask) - t->got);
	if (n < 0 && (errno == EAGAIN || errno == EINTR))
		return 0;
	if (n <= 0) {
		hang_up(t);
		return 0;
	}
	t->got += (size_t)n;
	if (t->got < sizeof(t->ask))
		return 0;
	t->got = 0;
	answer(t, &s);
	if (write(fd, &s, sizeof(s)) != sizeof(s))
		hang_up(t);
	return 0;
}

// angemeldet ist, wem der Wayland-Anschluss der Sitzung gehört
static bool
welcome(int fd)
{
	const char *dir = getenv("XDG_RUNTIME_DIR");
	char path[256];
	struct stat st;
	uid_t uid;
	gid_t gid;

	if (getpeereid(fd, &uid, &gid) != 0)
		return false;
	if (uid == 0)
		return true;
	snprintf(path, sizeof(path), "%s/wayland-0", dir ? dir : "/var/run/user/0");
	return stat(path, &st) == 0 && st.st_uid == uid;
}

static int
handle_caller(int fd, uint32_t mask, void *data)
{
	int s = accept(fd, NULL, NULL), one = 1;

	(void)mask;
	(void)data;
	if (s < 0)
		return 0;
	fcntl(s, F_SETFD, FD_CLOEXEC);
	fcntl(s, F_SETFL, O_NONBLOCK);
	setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
	for (int i = welcome(s) ? 0 : TALKERS; i < TALKERS; i++) {
		struct talker *t = &talkers[i];

		if (t->fd >= 0)
			continue;
		memset(t, 0, sizeof(*t));
		t->fd = s;
		t->source = wl_event_loop_add_fd(swc.event_loop, s, WL_EVENT_READABLE, &handle_talker, t);
		if (t->source)
			return 0;
		t->fd = -1;
		break;
	}
	close(s);
	return 0;
}

void
color_initialize(void)
{
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	int s;

	for (int i = 0; i < 256; i++)
		light[i] = (uint16_t)lrintf(powf(i / 255.f, 2.2f) * 65535);
	for (int i = 0; i < TALKERS; i++)
		talkers[i].fd = -1;
	color_displays_changed();
	s = socket(AF_UNIX, SOCK_STREAM, 0);
	if (s < 0)
		return;
	fcntl(s, F_SETFD, FD_CLOEXEC);
	fcntl(s, F_SETFL, O_NONBLOCK);
	unlink(CLOKE_COLOR_SOCKET);
	strlcpy(a.sun_path, CLOKE_COLOR_SOCKET, sizeof(a.sun_path));
	if (bind(s, (struct sockaddr *)&a, sizeof(a)) != 0 || chmod(CLOKE_COLOR_SOCKET, 0666) != 0 || listen(s, 4) != 0 ||
	    !wl_event_loop_add_fd(swc.event_loop, s, WL_EVENT_READABLE, &handle_caller, NULL)) {
		fprintf(stderr, "neuswc: kein Anschluss für die Farben: %s\n", strerror(errno));
		close(s);
	}
}
