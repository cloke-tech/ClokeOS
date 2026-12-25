// avrcp.c - Tasten am Kopfhörer und seine Lautstärke
//
// Beide Rollen auf einem Kanal: Der Kopfhörer schickt Tasten (abspielen, anhalten, weiter, zurück), wir stellen seine Lautstärke. Meldet er
// seine Lautstärke (absolute volume), regelt er selbst; sonst rechnet coreaudiod sie ein.

#include <stdio.h>
#include <string.h>

#include "pdbt.h"
#include "classic.h"

uint32_t notify_post(const char *name);

#define PID 0x110e

static void
send(struct dev *d, uint8_t tid, bool reply, const uint8_t *av, int n)
{
	uint8_t b[512] = { (uint8_t)(tid << 4 | (reply ? 2 : 0)), PID >> 8, PID & 0xff };

	if (n + 3 > (int)sizeof(b))
		return;
	memcpy(b + 3, av, (size_t)n);
	l2_send(d->v.ch, b, n + 3, false);
}

// Nachricht mit der Kennung der Bluetooth SIG
static void
vendor(struct dev *d, uint8_t tid, bool reply, uint8_t type, uint8_t pdu, const uint8_t *p, int n)
{
	uint8_t b[256] = { type, 0x48, 0x00, 0x00, 0x19, 0x58, pdu, 0, HIBYTE(n), LOBYTE(n) };

	if (n > 240)
		return;
	memcpy(b + 10, p, (size_t)n);
	send(d, tid, reply, b, 10 + n);
}

static uint8_t
next_tid(struct dev *d)
{
	return d->v.tid = (d->v.tid + 1) & 15;
}

static void
watch_volume(struct dev *d)
{
	static const uint8_t p[5] = { 0x0d };

	vendor(d, next_tid(d), false, 0x3, 0x31, p, 5);
}

void
media_key(int key)
{
	static const struct { int key; const char *name; } names[] = {
		{ 0x44, "play" }, { 0x46, "pause" }, { 0x45, "stop" }, { 0x4b, "next" }, { 0x4c, "previous" },
	};
	char s[64];

	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++)
		if (names[i].key == key) {
			snprintf(s, sizeof(s), "org.clokeos.media.%s", names[i].name);
			notify_post(s);
			pdbt_log("avrcp: key %s\n", names[i].name);
		}
}

static void
volume_told(struct dev *d, int v)
{
	struct avrcp *c = &d->v;
	bool first = !c->absvol;

	c->absvol = true;
	if (first && c->volume >= 0 && c->volume != v)
		avrcp_volume(d, (float)c->volume / 127.0f);   // zuletzt eingestellt
	else {
		c->volume = v;
		audio_volume(d, (float)v / 127.0f);
		audio_own_volume(d, true);
	}
	api_changed();
}

static void
command(struct dev *d, uint8_t tid, const uint8_t *p, int n)
{
	uint8_t r[64];

	if (n < 3)
		return;
	if (p[2] == 0x7c && n >= 5) {              // Taste
		memcpy(r, p, 5);
		r[0] = 0x9;
		send(d, tid, true, r, 5);
		if (!(p[3] & 0x80))
			media_key(p[3] & 0x7f);
		return;
	}
	if (p[2] == 0x30 || p[2] == 0x31) {        // was sind wir
		const uint8_t unit[8] = { 0xc, 0xff, 0x30, 0x07, 0x48, 0x00, 0x19, 0x58 };
		const uint8_t sub[8] = { 0xc, 0xff, 0x31, 0x07, 0x48, 0xff, 0xff, 0xff };
		send(d, tid, true, p[2] == 0x30 ? unit : sub, 8);
		return;
	}
	if (p[2] != 0x00 || n < 10) {
		int k = n > 32 ? 32 : n;
		memcpy(r, p, (size_t)k);
		r[0] = 0x8;
		send(d, tid, true, r, k);
		return;
	}
	uint8_t pdu = p[6];
	const uint8_t *q = p + 10;
	int len = BE16(p + 8);
	if (len + 10 > n)
		return;
	if (pdu == 0x10 && len >= 1 && q[0] == 0x03) {        // welche Ereignisse wir melden
		static const uint8_t ev[3] = { 0x03, 1, 0x01 };
		vendor(d, tid, true, 0xc, pdu, ev, 3);
	} else if (pdu == 0x10 && len >= 1 && q[0] == 0x02) {
		static const uint8_t id[5] = { 0x02, 1, 0x00, 0x19, 0x58 };
		vendor(d, tid, true, 0xc, pdu, id, 5);
	} else if (pdu == 0x31 && len >= 1 && q[0] == 0x01) { // Bescheid geben, wenn sich das Abspielen ändert
		uint8_t ev[2] = { 0x01, d->a.play ? 1 : 2 };
		d->v.playreg = true;
		d->v.playreg_tid = tid;
		vendor(d, tid, true, 0xf, pdu, ev, 2);
	} else if (pdu == 0x30) {
		uint8_t s[9] = { 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, d->a.play ? 1 : 2 };
		vendor(d, tid, true, 0xc, pdu, s, 9);
	} else if (pdu == 0x20) {
		static const uint8_t none[1] = { 0 };
		vendor(d, tid, true, 0xc, pdu, none, 1);
	} else {
		static const uint8_t bad[1] = { 0x00 };
		vendor(d, tid, true, 0xa, pdu, bad, 1);
	}
}

static void
response(struct dev *d, const uint8_t *p, int n)
{
	if (n < 10 || p[2] != 0x00)
		return;
	uint8_t type = p[0] & 15, pdu = p[6];
	const uint8_t *q = p + 10;
	int len = BE16(p + 8);
	if (len + 10 > n)
		return;
	if (pdu == 0x31) {
		if ((type == 0xf || type == 0xd) && len >= 2 && q[0] == 0x0d)
			volume_told(d, q[1] & 0x7f);
		if (type == 0xd)                   // die Meldung gilt einmal
			watch_volume(d);
	} else if (pdu == 0x50 && type == 0x9 && len >= 1) {
		d->v.volume = q[0] & 0x7f;
		audio_own_volume(d, true);
	} else if (pdu == 0x50 && (type == 0x8 || type == 0xa) && d->v.absvol) {
		pdbt_log("avrcp: the headphones do not take a volume\n");
		d->v.absvol = false;                       // dann rechnet sie der Rechner ein
		audio_own_volume(d, false);
	}
}

static void
opened(struct chan *c)
{
	struct dev *d = c->d;

	if (d->v.ch != NULL && d->v.ch != c) {
		l2_close(c);
		return;
	}
	d->v.ch = c;
	watch_volume(d);
}

static void
received(struct chan *c, const uint8_t *p, int n)
{
	if (c != c->d->v.ch || n < 6 || (p[0] >> 2 & 3) != 0)
		return;
	if (BE16(p + 1) != PID) {
		uint8_t r[3] = { (uint8_t)((p[0] & 0xf0) | 3), p[1], p[2] };
		l2_send(c, r, 3, false);
		return;
	}
	if (p[0] & 2)
		response(c->d, p + 3, n - 3);
	else
		command(c->d, p[0] >> 4, p + 3, n - 3);
}

static void
closed(struct chan *c)
{
	if (c == c->d->v.ch) {
		c->d->v.ch = NULL;
		c->d->v.absvol = c->d->v.playreg = false;
	}
}

const struct l2proto avctp = { 0x0017, "remote control", false, opened, received, closed };

void
avrcp_start(struct dev *d)
{
	if (d->v.ch == NULL)
		d->v.ch = l2_connect(d, &avctp);
}

void
avrcp_volume(struct dev *d, float v)
{
	uint8_t p = (uint8_t)(v <= 0 ? 0 : v >= 1 ? 127 : (int)(v * 127.0f + 0.5f));

	d->v.volume = p;
	if (d->v.absvol)
		vendor(d, next_tid(d), false, 0x0, 0x50, &p, 1);
}

void
avrcp_playing(struct dev *d, bool playing)
{
	uint8_t ev[2] = { 0x01, playing ? 1 : 2 };

	if (!d->v.playreg)
		return;
	d->v.playreg = false;
	vendor(d, d->v.playreg_tid, true, 0xd, 0x31, ev, 2);
}
