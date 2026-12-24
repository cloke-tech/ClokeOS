// cgap.c - klassische Verbindungen: Suche, Koppeln, Schlüssel, Annehmen und Verschlüsseln
//
// Regeln: Gekoppelt wird nur, wenn jemand am Rechner es angestoßen hat. Von sich aus darf sich nur ein gekoppeltes Gerät melden.
// Bis auf die Dienstsuche (SDP) geht nichts über eine unverschlüsselte Verbindung. Der Rechner ruft von sich aus kein Gerät: Das
// würde die Kopfhörer einem Telefon wegnehmen, auf dem gerade Musik läuft. Kopfhörer melden sich selbst, wenn man sie herausnimmt.

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "pdbt.h"
#include "classic.h"

#define STORE PDBT_STATE_DIR "/classic"

dispatch_queue_t btq;
struct dev devs[MAXDEV];
bool bt_power = true, bt_ready, bt_scanning, bt_classic;
uint8_t bt_addr[6];
__typeof__(bt_ask) bt_ask;
bool bt_asleep;
static bool inquiring, le_turn, le_busy;
static struct dev *naming;

void
bt_after(int ms, void *ctx, void (*fn)(void *))
{
	dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), btq, ctx, fn);
}

// eine Frist für ein Gerät; verfällt, wenn sich seine Verbindung inzwischen geändert hat
struct later { struct dev *d; uint32_t gen; void (*fn)(struct dev *); };
static uint32_t gens[MAXDEV];

static void
run_later(void *arg)
{
	struct later *l = arg;

	if (gens[l->d - devs] == l->gen)
		l->fn(l->d);
	free(l);
}

void
dev_after(struct dev *d, int ms, void (*fn)(struct dev *))
{
	struct later *l = malloc(sizeof(*l));

	if (l == NULL)
		return;
	*l = (struct later){ d, gens[d - devs], fn };
	bt_after(ms, l, run_later);
}

const char *
addr_text(const uint8_t a[6], char b[18])
{
	snprintf(b, 18, "%02x:%02x:%02x:%02x:%02x:%02x", a[5], a[4], a[3], a[2], a[1], a[0]);
	return b;
}

bool
addr_parse(const char *s, uint8_t a[6])
{
	unsigned v[6];
	char end;

	if (s == NULL || strlen(s) != 17 || sscanf(s, "%2x:%2x:%2x:%2x:%2x:%2x%c", &v[5], &v[4], &v[3], &v[2], &v[1], &v[0], &end) != 6)
		return false;
	for (int i = 0; i < 6; i++)
		a[i] = (uint8_t)v[i];
	return true;
}

struct dev *
dev_find(const uint8_t *addr)
{
	for (int i = 0; i < MAXDEV; i++)
		if (devs[i].used && memcmp(devs[i].addr, addr, 6) == 0)
			return &devs[i];
	return NULL;
}

struct dev *
dev_by_handle(uint16_t h)
{
	for (int i = 0; i < MAXDEV; i++)
		if (devs[i].used && devs[i].st >= L_LINK && devs[i].handle == h)
			return &devs[i];
	return NULL;
}

static struct dev *
dev_add(const uint8_t *addr)
{
	struct dev *d = dev_find(addr);

	for (int pass = 0; pass < 2 && d == NULL; pass++)
		for (int i = 0; i < MAXDEV && d == NULL; i++)
			// zuerst ein freier Platz, dann einer, den die Suche nur gesehen hat
			if (pass == 0 ? !devs[i].used : !devs[i].bonded && devs[i].st == L_IDLE && naming != &devs[i]) {
				d = &devs[i];
				memset(d, 0, sizeof(*d));
				gens[i]++;
				d->used = true;
				memcpy(d->addr, addr, 6);
				d->autopause = true;
				d->v.volume = -1;
				d->psrm = 2;
				aap_forget(d);
			}
	return d;
}

bool
dev_is_audio(const struct dev *d)
{
	return d->sink || (d->cod >> 8 & 0x1f) == 4;
}

bool
dev_is_airpods(const struct dev *d)
{
	return d->vid == 0x004c && d->pid >= 0x2002 && d->pid < 0x2100;
}

// ---- Gedächtnis: gekoppelte Geräte mit ihren Schlüsseln, nur für root lesbar ----

void
bt_save(void)
{
	char s[18];
	int fd = open(STORE ".new", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
	FILE *f = fd >= 0 ? fdopen(fd, "w") : NULL;

	if (f == NULL) {
		if (fd >= 0)
			close(fd);
		pdbt_log("classic: cannot write %s: %s\n", STORE, strerror(errno));
		return;
	}
	fprintf(f, "clokeos-bluetooth 1\npower %d\n", bt_power);
	api_save_names(f);
	for (int i = 0; i < MAXDEV; i++) {
		struct dev *d = &devs[i];
		if (!d->used || !d->bonded)
			continue;
		fprintf(f, "dev %s %u ", addr_text(d->addr, s), d->key_type);
		for (int k = 0; k < 16; k++)
			fprintf(f, "%02x", d->key[k]);
		fprintf(f, " %x %x %x %u %d %d %d %d %d %s\n", d->cod, d->vid, d->pid, d->last, d->sink, d->remote_ctl, d->spatial, d->autopause,
		    d->v.volume, d->name);
	}
	bool ok = fflush(f) == 0 && fsync(fileno(f)) == 0;
	if (fclose(f) != 0 || !ok || rename(STORE ".new", STORE) != 0)
		pdbt_log("classic: %s was not saved: %s\n", STORE, strerror(errno));
}

static void
load(void)
{
	char line[512], addr[18], key[33];
	FILE *f;

	mkdir(PDBT_STATE_DIR, 0700);
	if ((f = fopen(STORE, "r")) == NULL)
		return;
	while (fgets(line, sizeof(line), f) != NULL) {
		unsigned type, cod, vid, pid, last;
		int sink, ctl, spatial, pause, vol, at = 0, on;
		uint8_t a[6];
		if (sscanf(line, "power %d", &on) == 1)
			bt_power = on != 0;
		if (strncmp(line, "le ", 3) == 0)
			api_load_name(line);
		if (sscanf(line, "dev %17s %u %32[0-9a-f] %x %x %x %u %d %d %d %d %d %n", addr, &type, key, &cod, &vid, &pid, &last, &sink, &ctl,
		    &spatial, &pause, &vol, &at) < 12 || at == 0 || strlen(key) != 32 || !addr_parse(addr, a))
			continue;
		struct dev *d = dev_add(a);
		if (d == NULL)
			break;
		for (int k = 0; k < 16; k++) {
			unsigned b;
			sscanf(key + 2 * k, "%2x", &b);
			d->key[k] = (uint8_t)b;
		}
		d->key_type = (uint8_t)type;
		d->cod = cod;
		d->vid = (uint16_t)vid;
		d->pid = (uint16_t)pid;
		d->last = last;
		d->sink = sink != 0;
		d->remote_ctl = ctl != 0;
		d->spatial = spatial < 0 || spatial > 2 ? 0 : spatial;
		d->autopause = pause != 0;
		d->v.volume = vol < -1 || vol > 127 ? -1 : vol;
		line[strcspn(line, "\n")] = 0;
		snprintf(d->name, sizeof(d->name), "%s", line + at);
		pdbt_clean_name(d->name);
		d->bonded = d->named = true;
	}
	fclose(f);
}

// ---- Start ----

static bool
any_bond(void)
{
	for (int i = 0; i < MAXDEV; i++)
		if (devs[i].used && devs[i].bonded)
			return true;
	return false;
}

// ob gekoppelte Geräte uns rufen dürfen: das kostet nur den Controller etwas Strom, keinen Prozessor
static void
page_scan(void)
{
	uint8_t on = bt_power && !bt_asleep && any_bond() ? 2 : 0;

	mux_cmd(0x0c1a, &on, 1, NULL, NULL);
}

static void
got_address(void *ctx, int status, const uint8_t *r, int len)
{
	(void)ctx;
	if (status == 0 && len >= 7)
		memcpy(bt_addr, r + 1, 6);
}

static void
got_buffers(void *ctx, int status, const uint8_t *r, int len)
{
	(void)ctx;
	if (status == 0 && len >= 8) {
		acl_len = LE16(r + 1);
		acl_free = LE16(r + 4) - (mux_shared ? 2 : 0);
	}
	if (acl_len < 27 || acl_free < 1) {
		pdbt_log("classic: no buffers for BR/EDR (%d x %d)\n", acl_free, acl_len);
		bt_classic = false;
	}
	pdbt_log("classic: %d buffers of %d bytes%s\n", acl_free, acl_len, mux_shared ? ", shared with LE" : "");
}

static void
all_set(void *ctx, int status, const uint8_t *r, int len)
{
	(void)ctx, (void)r, (void)len;
	if (status < 0)
		return;
	bt_ready = true;
	pdbt_log("classic: ready\n");
	page_scan();
	if (bt_scanning) {
		bt_scanning = false;
		bt_scan(true);
	}
	api_changed();
}

static void
got_features(void *ctx, int status, const uint8_t *r, int len)
{
	uint8_t name[248] = "ClokeOS";
	static const uint8_t cod[3] = { 0x0c, 0x01, 0x20 };        // Laptop mit Ton
	static const uint8_t one = 1, two = 2, le[2] = { 1, 0 }, page[2] = { 0x00, 0x20 }, policy[2] = { 0x05, 0x00 };

	(void)ctx;
	bt_classic = status == 0 && len >= 9 && !(r[5] & 0x20) && (r[7] & 0x08);
	if (!bt_classic) {
		pdbt_log("classic: this controller has no BR/EDR with simple pairing, LE only\n");
		all_set(NULL, 0, NULL, 0);
		return;
	}
	gethostname((char *)name, sizeof(name) - 1);
	mux_cmd(0x1009, NULL, 0, got_address, NULL);
	mux_cmd(0x1005, NULL, 0, got_buffers, NULL);
	mux_cmd(0x0c13, name, sizeof(name), NULL, NULL);
	mux_cmd(0x0c24, cod, 3, NULL, NULL);
	mux_cmd(0x0c56, &one, 1, NULL, NULL);                      // Simple Pairing
	mux_cmd(0x0c45, &two, 1, NULL, NULL);                      // Suche mit Namen und Empfangsstärke
	mux_cmd(0x0c6d, le, 2, NULL, NULL);
	mux_cmd(0x0c7a, &one, 1, NULL, NULL);                      // Secure Connections; was es nicht kann, lehnt es ab
	mux_cmd(0x0c18, page, 2, NULL, NULL);
	mux_cmd(0x080f, policy, 2, all_set, NULL);
}

static void
up(void *arg)
{
	(void)arg;
	mux_cmd(0x1003, NULL, 0, got_features, NULL);
}

void
mux_synced(void)
{
	dispatch_async_f(btq, NULL, up);
}

void
classic_start(void)
{
	btq = dispatch_queue_create("org.clokeos.bluetooth", DISPATCH_QUEUE_SERIAL);
	load();
}

static void link_down(struct dev *d, int reason);

void
classic_reset(void)
{
	bt_ready = inquiring = false;
	naming = NULL;
	bt_ask.kind = 0;
	for (int i = 0; i < MAXDEV; i++)
		if (devs[i].used && devs[i].st != L_IDLE)
			link_down(&devs[i], 0x16);
	api_changed();
}

// ---- Suche ----

static void next_name(void);

static void
inquiry_started(void *ctx, int status, const uint8_t *r, int len)
{
	(void)ctx, (void)r, (void)len;
	if (status != 0)
		inquiring = false;
}

static bool
paging(void)
{
	for (int i = 0; i < MAXDEV; i++)
		if (devs[i].used && (devs[i].st == L_PAGING || devs[i].st == L_LINK || devs[i].st == L_CRYPT))
			return true;
	return false;
}

static void
inquire(void)
{
	static const uint8_t p[5] = { 0x33, 0x8b, 0x9e, 0x04, 0x00 };   // allgemeine Suche, 5 Sekunden

	if (!bt_scanning || inquiring || naming != NULL || !bt_ready || paging())
		return;
	// nicht jeder Controller kann beides zugleich: LE und klassisch wechseln sich ab
	if (le_turn || !bt_classic) {
		le_turn = false;
		if (!le_busy) {
			le_busy = true;
			api_le_scan();
		}
		return;
	}
	if (le_busy)
		return;
	le_turn = inquiring = true;
	mux_cmd(0x0401, p, sizeof(p), inquiry_started, NULL);
}

static void
scan_on(void *arg)
{
	(void)arg;
	inquire();
}

void
bt_scan_next(void)
{
	le_busy = false;
	bt_after(300, NULL, scan_on);
}

static void
stop_inquiry(void)
{
	if (inquiring)
		mux_cmd(0x0402, NULL, 0, NULL, NULL);
	inquiring = false;
	if (naming != NULL)
		mux_cmd(0x041a, naming->addr, 6, NULL, NULL);
}

void
bt_scan(bool on)
{
	if (on == bt_scanning)
		return;
	bt_scanning = on;
	if (on) {
		for (int i = 0; i < MAXDEV; i++)
			devs[i].seen = false;
		inquire();
	} else
		stop_inquiry();
	api_changed();
}

static void
name_asked(void *ctx, int status, const uint8_t *r, int len)
{
	(void)ctx, (void)r, (void)len;
	if (status != 0 && naming != NULL) {
		naming->naming = true;
		naming = NULL;
		next_name();
	}
}

// Namen, die nicht in der Antwort standen, einzeln nachfragen; danach weitersuchen
static void
next_name(void)
{
	if (naming != NULL || inquiring || !bt_ready || paging())
		return;
	for (int i = 0; i < MAXDEV && bt_scanning; i++) {
		struct dev *d = &devs[i];
		if (!d->used || !d->seen || d->named || d->naming)
			continue;
		uint8_t p[10] = { 0 };
		memcpy(p, d->addr, 6);
		p[6] = d->psrm;
		p[8] = LOBYTE(d->clkoff);
		p[9] = HIBYTE(d->clkoff | 0x8000);
		naming = d;
		d->naming = true;
		mux_cmd(0x0419, p, sizeof(p), name_asked, NULL);
		return;
	}
	inquire();
}

static void
set_name(struct dev *d, const uint8_t *s, int max)
{
	int n = 0;

	while (n < max && n < (int)sizeof(d->name) - 1 && s[n] != 0)
		n++;
	if (n == 0)
		return;
	memcpy(d->name, s, (size_t)n);
	d->name[n] = 0;
	pdbt_clean_name(d->name);
	d->named = true;
}

static void
found(const uint8_t *addr, uint8_t psrm, const uint8_t *cod, uint16_t clk, int rssi, const uint8_t *eir, int n)
{
	struct dev *d = dev_add(addr);

	if (d == NULL)
		return;
	d->psrm = psrm;
	d->clkoff = clk;
	d->cod = (uint32_t)(cod[0] | cod[1] << 8 | cod[2] << 16);
	d->rssi = (int8_t)rssi;
	d->seen = true;
	for (int i = 0; i + 1 < n && eir[i] != 0; i += eir[i] + 1) {
		int len = eir[i] - 1;
		if (i + 1 + eir[i] > n || len < 1)
			break;
		const uint8_t *v = eir + i + 2;
		switch (eir[i + 1]) {
		case 0x09:
			set_name(d, v, len);
			break;
		case 0x08:                 // gekürzter Name: nur, solange es keinen besseren gibt
			if (!d->named) {
				set_name(d, v, len);
				d->named = false;
			}
			break;
		case 0x02: case 0x03:
			for (int k = 0; k + 1 < len; k += 2)
				if (LE16(v + k) == 0x110b)
					d->sink = true;
			break;
		case 0x10:                 // Geräteausweis
			if (len >= 8 && LE16(v) == 1) {
				d->vid = LE16(v + 2);
				d->pid = LE16(v + 4);
			}
			break;
		}
	}
	api_changed();
}

// ---- Verbinden ----

static void
fail(struct dev *d, const char *text)
{
	char s[18];

	snprintf(d->error, sizeof(d->error), "%s", text);
	pdbt_log("classic: %s: %s\n", addr_text(d->addr, s), text);
	api_changed();
}

static void
page_answer(void *ctx, int status, const uint8_t *r, int len)
{
	struct dev *d = ctx;

	(void)r, (void)len;
	if (status == 0 || d->st != L_PAGING)
		return;
	d->st = L_IDLE;
	d->pairing = false;
	fail(d, "unreachable");
	next_name();
}

static void
page(struct dev *d)
{
	uint8_t p[13] = { 0 };

	memcpy(p, d->addr, 6);
	p[6] = 0x18;                       // alle Paketarten, die ACL hat
	p[7] = 0xcc;
	p[8] = d->psrm;
	if (d->seen) {
		p[10] = LOBYTE(d->clkoff);
		p[11] = HIBYTE(d->clkoff | 0x8000);
	}
	p[12] = 1;
	d->st = L_PAGING;
	d->in = false;
	mux_cmd(0x0405, p, sizeof(p), page_answer, d);
	api_changed();
}

int
bt_connect(struct dev *d, bool pair)
{
	if (!bt_ready || !bt_classic || !bt_power)
		return -ENODEV;
	if (d->st != L_IDLE)
		return 0;
	if (!pair && !d->bonded)
		return -EPERM;
	d->error[0] = 0;
	d->pairing = pair;
	d->retries = 0;
	stop_inquiry();
	naming = NULL;
	page(d);
	return 0;
}

void
bt_disconnect(struct dev *d)
{
	uint8_t p[3] = { LOBYTE(d->handle), HIBYTE(d->handle), 0x13 };

	d->retries = 9;                    // gewollt: nicht wieder rufen
	if (d->st == L_PAGING)
		mux_cmd(0x0408, d->addr, 6, NULL, NULL);
	else if (d->st >= L_LINK && d->st != L_CLOSING) {
		d->st = L_CLOSING;
		mux_cmd(0x0406, p, 3, NULL, NULL);
	}
	api_changed();
}

void
bt_forget(struct dev *d)
{
	bt_disconnect(d);
	d->bonded = d->pairing = d->seen = false;
	memset(d->key, 0, sizeof(d->key));
	bt_save();
	page_scan();
	api_changed();
}

void
bt_authenticate(struct dev *d)
{
	uint8_t p[2] = { LOBYTE(d->handle), HIBYTE(d->handle) };

	if (d->st != L_LINK || d->authing || d->enc)
		return;
	d->authing = true;
	mux_cmd(0x0411, p, 2, NULL, NULL);
}

static void
browsed(struct dev *d)
{
	if (d->st != L_UP)
		return;
	if (d->sink)
		a2dp_start(d);
	if (dev_is_airpods(d))
		aap_start(d);
	if (d->remote_ctl)
		avrcp_start(d);
	bt_save();
	api_changed();
}

static void
services(struct dev *d)
{
	if (d->st != L_UP)
		return;
	if (d->vid != 0 && (d->sink || d->remote_ctl))
		browsed(d);                // von früher bekannt
	else
		sdp_browse(d, browsed);
}

static void
secured(struct dev *d)
{
	char s[18];

	d->st = L_UP;
	d->enc = true;
	d->pairing = false;
	d->last = (uint32_t)time(NULL);
	d->error[0] = 0;
	pdbt_log("classic: %s \"%s\" connected and encrypted\n", addr_text(d->addr, s), d->name);
	bt_save();
	page_scan();
	l2_secured(d);
	if (!d->named) {
		uint8_t p[10] = { 0 };
		memcpy(p, d->addr, 6);
		p[6] = d->psrm;
		mux_cmd(0x0419, p, sizeof(p), NULL, NULL);
	}
	// ein Gerät, das sich selbst gemeldet hat, richtet oft auch selbst ein: einen Augenblick Vorrang
	dev_after(d, d->in ? 900 : 50, services);
	next_name();
	api_changed();
}

static void
key_size(void *ctx, int status, const uint8_t *r, int len)
{
	struct dev *d = ctx;

	if (d->st != L_CRYPT)
		return;
	// kurze Schlüssel lassen sich durchprobieren (KNOB); ein Controller ohne diesen Befehl sagt 0x01
	if (status == 0x01 || (status == 0 && len >= 4 && r[3] >= 7))
		secured(d);
	else {
		fail(d, "weak encryption refused");
		bt_disconnect(d);
	}
}

static void
peer_was_silent(struct dev *d)
{
	bt_authenticate(d);
}

static void
page_again(struct dev *d)
{
	if (d->st == L_IDLE && d->bonded && bt_ready && bt_power && !bt_asleep)
		page(d);
}

static void
link_down(struct dev *d, int reason)
{
	char s[18];
	enum link_state was = d->st;
	bool pairing = d->pairing;

	gens[d - devs]++;
	l2_down(d);
	a2dp_down(d);
	aap_forget(d);
	d->v.ch = NULL;
	d->v.absvol = d->v.volreg = d->v.playreg = false;
	d->st = L_IDLE;
	d->enc = d->authing = d->pairing = d->in = d->sniff = false;
	acl_free += d->inflight;
	d->inflight = 0;
	if (bt_ask.d == d)
		bt_ask.kind = 0;
	pdbt_log("classic: %s disconnected (0x%02x)\n", addr_text(d->addr, s), reason);
	if (pairing && d->error[0] == 0)
		fail(d, "pairing failed");
	// Verbindung abgerissen (nicht beendet): dreimal nachrufen, falls man nur kurz außer Reichweite war
	if (reason == 0x08 && was == L_UP && d->retries < 3) {
		static const int wait[3] = { 1000, 8000, 25000 };
		dev_after(d, wait[d->retries++], page_again);
	}
	l2_pump();
	next_name();
	api_changed();
}

void
bt_answer(bool yes)
{
	struct dev *d = bt_ask.d;

	if (bt_ask.kind == 1)
		mux_cmd(yes ? 0x042c : 0x042d, d->addr, 6, NULL, NULL);
	else if (bt_ask.kind == 2 && !yes)
		bt_disconnect(d);
	if (bt_ask.kind == 1 || !yes)
		bt_ask.kind = 0;
	api_changed();
}

void
bt_set_power(bool on)
{
	if (on == bt_power)
		return;
	bt_power = on;
	if (!on) {
		bt_scan(false);
		for (int i = 0; i < MAXDEV; i++)
			if (devs[i].used && devs[i].st != L_IDLE)
				bt_disconnect(&devs[i]);
	}
	page_scan();
	bt_save();
	api_changed();
}

// Deckel zu: Verbindungen beenden wie der Mac, damit die Kopfhörer am Telefon frei sind, und nichts mehr hören. Beim Aufwachen
// melden sich gekoppelte Geräte wieder selbst
void
bt_sleep(bool on)
{
	if (on == bt_asleep)
		return;
	bt_asleep = on;
	if (on) {
		bt_scan(false);
		for (int i = 0; i < MAXDEV; i++)
			if (devs[i].used && devs[i].st != L_IDLE)
				bt_disconnect(&devs[i]);
	}
	if (bt_ready)
		page_scan();
	api_changed();
}

// ---- Ereignisse ----

static void
event(const uint8_t *e, int n)
{
	const uint8_t *p = e + 2;
	struct dev *d;

	n -= 2;
	switch (e[0]) {
	case 0x01:                         // Suche zu Ende
		inquiring = false;
		next_name();
		return;
	case 0x02: case 0x22:              // Treffer, mit Empfangsstärke
		for (int i = 0; n >= 1 && i < p[0] && 1 + 14 * (i + 1) <= n; i++) {
			const uint8_t *r = p + 1 + 14 * i;
			if (e[0] == 0x02)
				found(r, r[6], r + 9, LE16(r + 12), 0, NULL, 0);
			else
				found(r, r[6], r + 8, LE16(r + 11), (int8_t)r[13], NULL, 0);
		}
		return;
	case 0x2f:                         // Treffer mit Beschreibung
		if (n >= 15)
			found(p + 1, p[7], p + 9, LE16(p + 12), (int8_t)p[14], p + 15, n - 15);
		return;
	case 0x07:                         // Name
		if (n < 7 || (d = dev_find(p + 1)) == NULL)
			return;
		if (p[0] == 0)
			set_name(d, p + 7, n - 7);
		if (naming == d)
			naming = NULL;
		next_name();
		api_changed();
		return;
	case 0x04: {                       // jemand ruft uns
		uint8_t r[7];
		if (n < 10)
			return;
		memcpy(r, p, 6);
		d = dev_find(p);
		if (p[9] != 1) {               // Sprachkanal: trägt der USB-Treiber nicht
			r[6] = 0x0d;
			mux_cmd(p[9] == 2 ? 0x042a : 0x040a, r, 7, NULL, NULL);
			return;
		}
		if (d == NULL || !d->bonded || !bt_power || bt_asleep) {
			r[6] = 0x0f;
			mux_cmd(0x040a, r, 7, NULL, NULL);
			return;
		}
		stop_inquiry();
		d->st = L_PAGING;
		d->in = true;
		d->error[0] = 0;
		r[6] = 0;                      // wir übernehmen den Takt
		mux_cmd(0x0409, r, 7, NULL, NULL);
		api_changed();
		return;
	}
	case 0x03: {                       // Verbindung steht oder kam nicht zustande
		if (n < 11 || p[9] != 1 || (d = dev_find(p + 3)) == NULL)
			return;
		if (p[0] != 0) {
			bool mine = d->st == L_PAGING;
			d->st = L_IDLE;
			if (mine && d->retries == 0)
				fail(d, p[0] == 0x02 ? "" : "unreachable");
			else if (mine && d->retries < 3) {
				static const int wait[4] = { 0, 8000, 25000, 0 };
				dev_after(d, wait[d->retries++], page_again);
			}
			d->pairing = false;
			next_name();
			api_changed();
			return;
		}
		gens[d - devs]++;
		d->handle = LE16(p + 1) & 0x0fff;
		d->st = L_LINK;
		d->enc = d->authing = false;
		d->nextcid = 0x40;
		uint8_t pol[4] = { p[1], p[2], 0x05, 0x00 }, sup[4] = { p[1], p[2], 0x40, 0x1f };   // Sniff erlaubt; Abriss nach 5 s
		mux_cmd(0x080d, pol, 4, NULL, NULL);
		mux_cmd(0x0c37, sup, 4, NULL, NULL);
		if (d->in)
			dev_after(d, 700, peer_was_silent);
		else
			bt_authenticate(d);
		api_changed();
		return;
	}
	case 0x05:
		if (n >= 4 && p[0] == 0 && (d = dev_by_handle(LE16(p + 1) & 0x0fff)) != NULL)
			link_down(d, p[3]);
		return;
	case 0x06: {                       // Anmeldung fertig
		if (n < 3 || (d = dev_by_handle(LE16(p + 1) & 0x0fff)) == NULL)
			return;
		d->authing = false;
		if (d->enc || d->st != L_LINK)
			return;
		if (p[0] == 0) {
			uint8_t c[3] = { p[1], p[2], 1 };
			mux_cmd(0x0413, c, 3, NULL, NULL);
		} else if (p[0] == 0x23 || p[0] == 0x2a)
			dev_after(d, 300, peer_was_silent);   // beide zugleich: noch einmal
		else {
			fail(d, !d->pairing && (p[0] == 0x05 || p[0] == 0x06) ? "pair again" : "pairing failed");
			bt_disconnect(d);
		}
		return;
	}
	case 0x08:                         // Verschlüsselung
		if (n < 4 || (d = dev_by_handle(LE16(p + 1) & 0x0fff)) == NULL)
			return;
		if (p[0] == 0 && p[3] != 0 && d->st == L_LINK) {
			uint8_t h[2] = { p[1], p[2] };
			d->st = L_CRYPT;
			mux_cmd(0x1408, h, 2, key_size, d);
		} else if (p[0] != 0 || p[3] == 0) {
			d->enc = false;
			fail(d, "encryption lost");
			bt_disconnect(d);
		}
		return;
	case 0x13:                         // Puffer wieder frei
		for (int i = 0; n >= 1 && i < p[0] && 1 + 4 * (i + 1) <= n; i++) {
			int c = LE16(p + 3 + 4 * i);
			if ((d = dev_by_handle(LE16(p + 1 + 4 * i) & 0x0fff)) == NULL)
				continue;
			if (c > d->inflight)
				c = d->inflight;
			d->inflight -= c;
			acl_free += c;
		}
		l2_pump();
		return;
	case 0x14:
		if (n >= 6 && p[0] == 0 && (d = dev_by_handle(LE16(p + 1) & 0x0fff)) != NULL)
			d->sniff = p[3] == 2;
		return;
	case 0x16:                         // PIN: nur alte Kopfhörer, die alle dieselbe haben
		if (n >= 6 && (d = dev_find(p)) != NULL && d->pairing && dev_is_audio(d)) {
			uint8_t r[23] = { 0 };
			memcpy(r, p, 6);
			r[6] = 4;
			memcpy(r + 7, "0000", 4);
			mux_cmd(0x040d, r, 23, NULL, NULL);
		} else if (n >= 6)
			mux_cmd(0x040e, p, 6, NULL, NULL);
		return;
	case 0x17: {                       // Schlüssel gefragt
		uint8_t r[22];
		if (n < 6)
			return;
		d = dev_find(p);
		if (d == NULL || !d->bonded || d->pairing) {
			mux_cmd(0x040c, p, 6, NULL, NULL);
			return;
		}
		memcpy(r, p, 6);
		memcpy(r + 6, d->key, 16);
		mux_cmd(0x040b, r, 22, NULL, NULL);
		memset(r, 0, sizeof(r));
		return;
	}
	case 0x18:                         // neuer Schlüssel; Prüfschlüssel (3) sind öffentlich bekannt
		if (n < 23 || (d = dev_find(p)) == NULL || p[22] == 3 || !(d->pairing || (d->bonded && p[22] == 6)))
			return;
		memcpy(d->key, p + 6, 16);
		if (p[22] != 6)
			d->key_type = p[22];
		d->bonded = true;
		bt_save();
		return;
	case 0x31: {                       // wie wir koppeln können: Anzeige und Ja/Nein
		uint8_t r[9];
		if (n < 6)
			return;
		memcpy(r, p, 6);
		d = dev_find(p);
		if (d != NULL && d->pairing) {
			r[6] = 0x01;
			r[7] = 0x00;
			r[8] = 0x04;
			mux_cmd(0x042b, r, 9, NULL, NULL);
		} else {
			r[6] = 0x18;               // Koppeln hat hier niemand angestoßen
			mux_cmd(0x0434, r, 7, NULL, NULL);
		}
		return;
	}
	case 0x32:
		if (n >= 9 && (d = dev_find(p)) != NULL)
			d->iocap = p[6];
		return;
	case 0x33:                         // Zahl vergleichen; Geräte ohne Anzeige und Tasten haben nichts zu vergleichen
		if (n < 10 || (d = dev_find(p)) == NULL || !d->pairing) {
			if (n >= 6)
				mux_cmd(0x042d, p, 6, NULL, NULL);
			return;
		}
		if (d->iocap == 3)
			mux_cmd(0x042c, p, 6, NULL, NULL);
		else {
			bt_ask.d = d;
			bt_ask.kind = 1;
			bt_ask.code = (uint32_t)(p[6] | p[7] << 8 | p[8] << 16) | (uint32_t)p[9] << 24;
			api_changed();
		}
		return;
	case 0x34:
		if (n >= 6)
			mux_cmd(0x042f, p, 6, NULL, NULL);
		return;
	case 0x3b:                         // Zahl, die man am Gerät eintippt
		if (n >= 10 && (d = dev_find(p)) != NULL && d->pairing) {
			bt_ask.d = d;
			bt_ask.kind = 2;
			bt_ask.code = (uint32_t)(p[6] | p[7] << 8 | p[8] << 16) | (uint32_t)p[9] << 24;
			api_changed();
		}
		return;
	case 0x36:
		if (n >= 7 && (d = dev_find(p + 1)) != NULL) {
			if (bt_ask.d == d)
				bt_ask.kind = 0;
			if (p[0] != 0)
				fail(d, "pairing failed");
			api_changed();
		}
		return;
	}
}

void
classic_packet(uint8_t *b, int n)
{
	if (b[0] == PDBT_H4_EVT && n >= 3 && b[2] + 3 <= n)
		event(b + 1, b[2] + 2);
	else if (b[0] == PDBT_H4_ACL && n >= 5) {
		struct dev *d = dev_by_handle(LE16(b + 1) & 0x0fff);
		int len = LE16(b + 3);
		if (d != NULL && len + 5 <= n)
			l2_acl(d, b[2] >> 4 & 3, b + 5, len);
	}
}
