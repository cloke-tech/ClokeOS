// api.c - Zustand und Befehle für Einstellungen, Kontrollzentrum und Menüleiste, über einen Unix-Socket
//
// Wer sich verbindet, bekommt sofort eine Zeile JSON mit allem und bei jeder Änderung eine neue; niemand muss nachfragen. Befehle sind
// Textzeilen: "power on", "scan on", "pair ID", "connect ID", "disconnect ID", "forget ID", "answer yes", "set ID mode 2",
// "rename ID Neuer Name". Zugelassen sind root und angemeldete Benutzer (uid ab 500), nicht die Dienste dazwischen.
//
// Nach dem Start und nach jedem Neustart des Dienstes kommt die Nachricht org.clokeos.bluetooth: dann lohnt sich ein (neuer) Anruf.

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include "pdbt.h"
#include "classic.h"

uint32_t notify_post(const char *name);
int notify_register_check(const char *name, int *token);
int notify_register_dispatch(const char *name, int *token, dispatch_queue_t q, void (^handler)(int));
uint32_t notify_get_state(int token, uint64_t *state);

#define MAX_CLIENTS 12
static struct client { int fd; dispatch_source_t in; bool scan; int n; char b[512]; } clients[MAX_CLIENTS];
static bool dirty, controller;

// Tastaturen und Mäuse: ihre Verbindungen führt NimBLE (gap.c), hier steht nur, was die Oberfläche davon wissen muss
#define MAXLE 24
static struct le { char id[32], name[64], error[80]; bool used, paired, up, seen, pairing; int rssi; } les[MAXLE];
static uint32_t le_code;
static bool le_ask;

// ---- Zustand als JSON ----

struct text { char *b; size_t n, cap; };

static void
put(struct text *t, const char *fmt, ...)
{
	va_list ap;

	for (;;) {
		va_start(ap, fmt);
		int k = vsnprintf(t->b != NULL ? t->b + t->n : NULL, t->cap - t->n, fmt, ap);
		va_end(ap);
		if (k < 0)
			return;
		if (t->b != NULL && t->n + (size_t)k < t->cap) {
			t->n += (size_t)k;
			return;
		}
		size_t cap = (t->cap + (size_t)k + 1024) * 2;
		char *b = realloc(t->b, cap);
		if (b == NULL)
			return;
		t->b = b;
		t->cap = cap;
	}
}

static void
quote(struct text *t, const char *s)
{
	put(t, "\"");
	for (; *s != 0; s++)
		if (*s == '"' || *s == '\\')
			put(t, "\\%c", *s);
		else if ((unsigned char)*s >= 0x20)
			put(t, "%c", *s);
	put(t, "\"");
}

static const char *
flag(bool b)
{
	return b ? "true" : "false";
}

static const char *
kind(const struct dev *d)
{
	int major = d->cod >> 8 & 0x1f, minor = d->cod >> 2 & 0x3f;

	if (dev_is_airpods(d))
		return d->pid == 0x200a || d->pid == 0x201f ? "airpodsmax" : "airpods";
	if (dev_is_audio(d))
		return minor == 5 || minor == 7 ? "speaker" : minor == 8 ? "car" : minor == 1 || minor == 2 ? "headset" : "headphones";
	return major == 1 ? "computer" : major == 2 ? "phone" : "other";
}

static void
device(struct text *t, struct dev *d)
{
	static const char *const states[] = { "idle", "connecting", "connecting", "connecting", "connected", "disconnecting" };
	static const char *const parts[] = { "left", "right", "case", "single" };
	const struct aap *p = &d->p;
	char s[18];

	put(t, "{\"id\":\"%s\",\"le\":false,\"kind\":\"%s\",\"name\":", addr_text(d->addr, s), kind(d));
	quote(t, d->name[0] != 0 ? d->name : s);
	put(t, ",\"paired\":%s,\"connected\":%s,\"state\":\"%s\",\"pairing\":%s,\"near\":%s,\"audio\":%s,\"playing\":%s", flag(d->bonded),
	    flag(d->st == L_UP), states[d->st], flag(d->pairing), flag(d->seen), flag(d->a.attached), flag(d->a.play));
	if (d->error[0] != 0) {
		put(t, ",\"error\":");
		quote(t, d->error);
	}
	if (d->a.attached)
		put(t, ",\"codec\":\"SBC\",\"rate\":%d", d->a.rate);
	put(t, ",\"spatial\":%d,\"tracks\":%s,\"autopause\":%s", d->spatial, flag(aap_tracks_head(d)), flag(d->autopause));
	if (dev_is_airpods(d)) {
		put(t, ",\"model\":");
		quote(t, aap_model(d));
		put(t, ",\"modes\":%d", aap_modes(d));
	}
	if (p->ready) {
		if (p->model[0] != 0) {
			put(t, ",\"number\":");
			quote(t, p->model);
		}
		if (p->fw[0] != 0) {
			put(t, ",\"firmware\":");
			quote(t, p->fw);
		}
		put(t, ",\"battery\":{");
		for (int i = 0, n = 0; i < 4; i++)
			if (p->level[i] >= 0)
				put(t, "%s\"%s\":%d", n++ > 0 ? "," : "", parts[i], p->level[i]);
		put(t, "},\"charging\":[");
		for (int i = 0, n = 0; i < 4; i++)
			if (p->level[i] >= 0 && p->charging[i])
				put(t, "%s\"%s\"", n++ > 0 ? "," : "", parts[i]);
		put(t, "],\"mode\":%d,\"adaptive\":%d,\"conversation\":%d,\"earDetection\":%d,\"ears\":[%d,%d]", p->mode, p->adaptive, p->conv, p->ear_on,
		    p->ear[0], p->ear[1]);
	}
	put(t, "}");
}

static void
state(struct text *t)
{
	char s[18], host[64] = "ClokeOS";
	int n = 0;

	gethostname(host, sizeof(host) - 1);
	put(t, "{\"controller\":%s,\"ready\":%s,\"classic\":%s,\"power\":%s,\"scanning\":%s,\"address\":\"%s\",\"name\":", flag(controller), flag(bt_ready),
	    flag(bt_classic), flag(bt_power), flag(bt_scanning), addr_text(bt_addr, s));
	quote(t, host);
	if (bt_firmware_missing[0] != 0)
		put(t, ",\"missing\":\"%s\"", bt_firmware_missing);
	if (bt_ask.kind != 0)
		put(t, ",\"ask\":{\"id\":\"%s\",\"kind\":\"%s\",\"code\":\"%06u\"}", addr_text(bt_ask.d->addr, s), bt_ask.kind == 1 ? "compare" : "type",
		    bt_ask.code);
	else if (le_ask)
		for (int i = 0; i < MAXLE; i++)
			if (les[i].used && les[i].pairing)
				put(t, ",\"ask\":{\"id\":\"%s\",\"kind\":\"type\",\"code\":\"%06u\"}", les[i].id, le_code);
	put(t, ",\"devices\":[");
	for (int i = 0; i < MAXDEV; i++) {
		struct dev *d = &devs[i];
		// was wir nicht bedienen können (Telefone, Rechner), steht nicht zur Auswahl
		if (!d->used || !(d->bonded || d->pairing || (d->seen && dev_is_audio(d) && d->name[0] != 0)))
			continue;
		if (n++ > 0)
			put(t, ",");
		device(t, d);
	}
	for (int i = 0; i < MAXLE; i++) {
		struct le *l = &les[i];
		if (!l->used || !(l->paired || l->pairing || l->seen))
			continue;
		put(t, "%s{\"id\":\"%s\",\"le\":true,\"kind\":\"input\",\"name\":", n++ > 0 ? "," : "", l->id);
		quote(t, l->name[0] != 0 ? l->name : l->id);
		put(t, ",\"paired\":%s,\"connected\":%s,\"state\":\"%s\",\"pairing\":%s,\"near\":%s", flag(l->paired), flag(l->up),
		    l->up ? "connected" : l->pairing ? "connecting" : "idle", flag(l->pairing), flag(l->seen));
		if (l->error[0] != 0) {
			put(t, ",\"error\":");
			quote(t, l->error);
		}
		put(t, "}");
	}
	put(t, "]}\n");
}

// ---- Verbindungen ----

static void scans(void);

static void
drop(struct client *c)
{
	dispatch_source_cancel(c->in);
	dispatch_release(c->in);           // schließt danach auch den Socket
	memset(c, 0, sizeof(*c));
	c->fd = -1;
	scans();
}

static void
tell(struct client *c, const struct text *t)
{
	// wer nicht liest, fliegt raus: Der Dienst wartet auf niemanden
	if (t->b != NULL && send(c->fd, t->b, t->n, MSG_DONTWAIT) != (ssize_t)t->n)
		drop(c);
}

// wird Bluetooth gerade gebraucht: Geräte gekoppelt, verbunden oder gesucht?
static bool
needed(void)
{
	bool any = bt_scanning;

	for (int i = 0; i < MAXDEV; i++)
		any |= devs[i].used && (devs[i].bonded || devs[i].pairing || devs[i].st != L_IDLE);
	for (int i = 0; i < MAXLE; i++)
		any |= les[i].used && (les[i].paired || les[i].pairing || les[i].up);
	return any && bt_ready && bt_power && !bt_asleep;
}

static struct text last;                   // was alle zuletzt bekommen haben

static void
push(void *arg)
{
	struct text t = { 0 };
	bool any = false;

	(void)arg;
	dirty = false;
	realtek_antenna(needed());
	for (int i = 0; i < MAX_CLIENTS; i++)
		any |= clients[i].fd >= 0;
	if (!any)
		return;
	state(&t);
	// Suche und Empfangsstärke melden sich ständig: Nur wenn sich für die Programme etwas ändert, zeichnen sie neu
	if (t.b != NULL && last.b != NULL && strcmp(t.b, last.b) == 0) {
		free(t.b);
		return;
	}
	free(last.b);
	last = t;
	for (int i = 0; i < MAX_CLIENTS; i++)
		if (clients[i].fd >= 0)
			tell(&clients[i], &t);
}

void
api_changed(void)
{
	if (dirty)
		return;
	dirty = true;
	bt_after(60, NULL, push);              // mehrere Änderungen auf einmal
}

// gesucht wird, solange jemand die Liste offen hat
static void
scans(void)
{
	bool want = false;

	for (int i = 0; i < MAX_CLIENTS; i++)
		want |= clients[i].fd >= 0 && clients[i].scan;
	if (want && !bt_scanning)
		for (int i = 0; i < MAXLE; i++)
			les[i].seen = false;
	bt_scan(want && bt_power);
}

// ---- LE: Aufträge an NimBLEs Thread ----

struct le_job { int what; ble_addr_t a; };

static void
le_run(void *arg)
{
	struct le_job *j = arg;

	if (j->what == 'p') {
		if (gap_pair(&j->a, -1, API_CLIENT) != 0)
			api_le_pair(&j->a, -1, "busy", true);
	} else if (j->what == 'f') {
		gap_remove(&j->a, API_CLIENT);
		gap_report();
	} else if (j->what == 's' && gap_scan(5, API_CLIENT) != 0)
		api_le_scan_done();
	free(j);
}

static bool
le_post(int what, const char *id)
{
	struct le_job *j = calloc(1, sizeof(*j));

	if (j == NULL || (id != NULL && pdbt_addr_parse(id, &j->a) != 0)) {
		free(j);
		return false;
	}
	j->what = what;
	pdbt_post(le_run, j);
	return true;
}

void
api_le_scan(void)
{
	le_post('s', NULL);
}

static struct le *
le_find(const char *id, bool add)
{
	struct le *free_ = NULL;

	for (int i = 0; i < MAXLE; i++) {
		if (les[i].used && strcmp(les[i].id, id) == 0)
			return &les[i];
		if (free_ == NULL && (!les[i].used || !(les[i].paired || les[i].seen || les[i].pairing)))
			free_ = &les[i];
	}
	if (!add || free_ == NULL)
		return NULL;
	memset(free_, 0, sizeof(*free_));
	free_->used = true;
	snprintf(free_->id, sizeof(free_->id), "%s", id);
	return free_;
}

// Meldungen aus gap.c kommen von NimBLEs Thread; hier geht es auf btq weiter
struct le_news { int what; char id[32], name[64], error[80]; int rssi, code; bool done, up; };

static void
le_told(void *arg)
{
	struct le_news *w = arg;
	struct le *l;

	switch (w->what) {
	case 's':
		if ((l = le_find(w->id, true)) != NULL) {
			l->seen = true;
			l->rssi = w->rssi;
			if (w->name[0] != 0)
				snprintf(l->name, sizeof(l->name), "%s", w->name);
		}
		break;
	case 'd':
		bt_scan_next();
		break;
	case 'p':
		if ((l = le_find(w->id, true)) != NULL) {
			le_ask = w->code >= 0;
			le_code = (uint32_t)(w->code >= 0 ? w->code : 0);
			if (w->done)
				l->pairing = false;
			if (w->done && w->error[0] == 0)
				l->seen = false;           // steht jetzt unter den gekoppelten, vielleicht mit anderer Adresse
			snprintf(l->error, sizeof(l->error), "%s", w->error);
		}
		break;
	case 'c':                          // Liste der gekoppelten fängt an
		for (int i = 0; i < MAXLE; i++)
			les[i].paired = les[i].up = false;
		break;
	case 'b':
		if ((l = le_find(w->id, true)) != NULL) {
			l->paired = true;
			l->up = w->up;
			if (w->name[0] != 0 && strcmp(l->name, w->name) != 0) {
				snprintf(l->name, sizeof(l->name), "%s", w->name);
				bt_save();
			}
			if (l->up)
				l->error[0] = 0;
		}
		break;
	}
	free(w);
	api_changed();
}

static struct le_news *
news(int what, const ble_addr_t *a)
{
	struct le_news *w = calloc(1, sizeof(*w));

	if (w != NULL) {
		w->what = what;
		w->code = -1;
		if (a != NULL)
			pdbt_addr_str(a, w->id);
	}
	return w;
}

void
api_le_seen(const ble_addr_t *a, const char *name, int rssi)
{
	struct le_news *w = news('s', a);

	if (w == NULL)
		return;
	snprintf(w->name, sizeof(w->name), "%s", name);
	w->rssi = rssi;
	dispatch_async_f(btq, w, le_told);
}

void
api_le_scan_done(void)
{
	struct le_news *w = news('d', NULL);

	if (w != NULL)
		dispatch_async_f(btq, w, le_told);
}

void
api_le_pair(const ble_addr_t *a, long passkey, const char *error, bool done)
{
	struct le_news *w = news('p', a);

	if (w == NULL)
		return;
	w->code = (int)passkey;
	w->done = done;
	snprintf(w->error, sizeof(w->error), "%s", error != NULL ? error : "");
	dispatch_async_f(btq, w, le_told);
}

void
api_le_bond(const ble_addr_t *a, const char *name, bool up)
{
	struct le_news *w = news(a != NULL ? 'b' : 'c', a);

	if (w == NULL)
		return;
	w->up = up;
	snprintf(w->name, sizeof(w->name), "%s", name != NULL ? name : "");
	dispatch_async_f(btq, w, le_told);
}

// die Namen gekoppelter Tastaturen: ein Gerät nennt ihn nur, solange es verbunden ist
void
api_save_names(FILE *f)
{
	for (int i = 0; i < MAXLE; i++)
		if (les[i].used && les[i].paired && les[i].name[0] != 0)
			fprintf(f, "le %s %s\n", les[i].id, les[i].name);
}

void
api_load_name(const char *line)
{
	char id[32];
	int at = 0;
	struct le *l;

	if (sscanf(line, "le %31s %n", id, &at) == 1 && at > 0 && (l = le_find(id, true)) != NULL) {
		snprintf(l->name, sizeof(l->name), "%.*s", (int)strcspn(line + at, "\n"), line + at);
		pdbt_clean_name(l->name);
		l->paired = true;              // bis gap_report es genau sagt
	}
}

// ---- Befehle ----

static void
command(struct client *c, char *line)
{
	char *rest = line, *cmd = strsep(&rest, " "), *id = NULL;
	struct dev *d = NULL;
	struct le *l = NULL;
	uint8_t a[6];

	if (strcmp(cmd, "power") == 0 && rest != NULL) {
		bt_set_power(strcmp(rest, "on") == 0);
		scans();
		return;
	}
	if (strcmp(cmd, "scan") == 0 && rest != NULL) {
		c->scan = strcmp(rest, "on") == 0;
		scans();
		return;
	}
	if (strcmp(cmd, "answer") == 0 && rest != NULL) {
		bt_answer(strcmp(rest, "yes") == 0);
		return;
	}
	if (rest == NULL)
		return;
	id = strsep(&rest, " ");
	if (addr_parse(id, a))
		d = dev_find(a);
	else
		l = le_find(id, false);
	if (d != NULL && strcmp(cmd, "pair") == 0)
		bt_connect(d, true);
	else if (d != NULL && strcmp(cmd, "connect") == 0)
		bt_connect(d, false);
	else if (d != NULL && strcmp(cmd, "disconnect") == 0)
		bt_disconnect(d);
	else if (d != NULL && strcmp(cmd, "forget") == 0)
		bt_forget(d);
	else if (l != NULL && strcmp(cmd, "pair") == 0) {
		l->error[0] = 0;
		l->pairing = le_post('p', id);
	} else if (l != NULL && strcmp(cmd, "forget") == 0) {
		le_post('f', id);
		l->seen = false;
	} else if (d != NULL && strcmp(cmd, "rename") == 0 && rest != NULL) {
		pdbt_clean_name(rest);
		aap_rename(d, rest);
	} else if (d != NULL && strcmp(cmd, "set") == 0 && rest != NULL) {
		char *key = strsep(&rest, " ");
		int v = rest != NULL ? atoi(rest) : 0;
		if (strcmp(key, "spatial") == 0 && v >= 0 && v <= 2) {
			d->spatial = v;
			aap_track(d, v == 2);
			audio_spatial(d);
			bt_save();
		} else if (strcmp(key, "autopause") == 0) {
			d->autopause = v != 0;
			bt_save();
		} else
			aap_set(d, key, v);
	}
	api_changed();
}

static void
readable(void *arg)
{
	struct client *c = arg;
	ssize_t r = recv(c->fd, c->b + c->n, sizeof(c->b) - 1 - (size_t)c->n, MSG_DONTWAIT);

	if (r < 0 && (errno == EAGAIN || errno == EINTR))
		return;
	if (r <= 0) {
		drop(c);
		return;
	}
	c->n += (int)r;
	for (char *e; (e = memchr(c->b, '\n', (size_t)c->n)) != NULL;) {
		char line[sizeof(c->b)];
		int len = (int)(e - c->b);
		memcpy(line, c->b, (size_t)len);
		line[len] = 0;
		c->n -= len + 1;
		memmove(c->b, e + 1, (size_t)c->n);
		command(c, line);
		if (c->fd < 0)
			return;
	}
	if (c->n >= (int)sizeof(c->b) - 1)
		drop(c);                           // so lang ist keine Zeile
}

static void
hang_up(void *arg)
{
	close((int)(intptr_t)arg);
}

static void
incoming(void *arg)
{
	int fd = accept((int)(intptr_t)arg, NULL, NULL), i, one = 1, size = 128 << 10;
	uid_t uid = 1;
	gid_t gid;

	if (fd < 0)
		return;
	for (i = 0; i < MAX_CLIENTS && clients[i].fd >= 0; i++)
		;
	if (i == MAX_CLIENTS || getpeereid(fd, &uid, &gid) != 0 || (uid != 0 && uid < 500 && uid != geteuid())) {
		close(fd);
		return;
	}
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
	setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof(size));
	struct client *c = &clients[i];
	memset(c, 0, sizeof(*c));
	c->fd = fd;
	c->in = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, btq);
	dispatch_set_context(c->in, c);
	dispatch_source_set_event_handler_f(c->in, readable);
	dispatch_source_set_cancel_handler(c->in, ^{ hang_up((void *)(intptr_t)fd); });
	dispatch_resume(c->in);
	struct text t = { 0 };
	state(&t);
	tell(c, &t);
	free(last.b);                      // der Neue kennt vielleicht schon mehr als die anderen: die nächste Meldung geht an alle
	last = (struct text){ 0 };
	free(t.b);
}

void
api_controller(bool there)
{
	dispatch_async(btq, ^{
		controller = there;
		api_changed();
	});
}

void
api_start(const char *path)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	int token;

	for (int i = 0; i < MAX_CLIENTS; i++)
		clients[i].fd = -1;
	// cloke-powerd sagt, wann der Rechner schläft: 0 wach, sonst nicht
	notify_register_dispatch("org.clokeos.powerstate", &token, btq, ^(int t) {
		uint64_t s = 0;
		if (notify_get_state(t, &s) == 0)
			bt_sleep(s >= PD_ASLEEP);
	});
	if (strlen(path) >= sizeof(un.sun_path))
		return;
	strlcpy(un.sun_path, path, sizeof(un.sun_path));
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);
	unlink(path);
	if (fd < 0 || bind(fd, (struct sockaddr *)&un, sizeof(un)) != 0 || chmod(path, 0666) != 0 || listen(fd, 8) != 0) {
		pdbt_log("api: %s: %s\n", path, strerror(errno));
		if (fd >= 0)
			close(fd);
		return;
	}
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	fcntl(fd, F_SETFL, O_NONBLOCK);
	dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, btq);
	dispatch_set_context(s, (void *)(intptr_t)fd);
	dispatch_source_set_event_handler_f(s, incoming);
	dispatch_resume(s);
	notify_post("org.clokeos.bluetooth");
}
