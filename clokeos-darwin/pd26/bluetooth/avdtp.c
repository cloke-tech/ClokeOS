// avdtp.c - Ton zum Kopfhörer (A2DP): Einrichten, Starten, Anhalten und der Strom der SBC-Rahmen
//
// Die Einrichtung geht in beide Richtungen. Haben wir die Verbindung aufgebaut, fragen wir ab und richten ein; hat sich der Kopfhörer
// gemeldet, lassen wir ihm den Vortritt und antworten. Ohne Zuhörer steht der Strom still, das schont den Akku der Kopfhörer.

#include <string.h>

#include "pdbt.h"
#include "classic.h"

enum { A_IDLE, A_DISCOVER, A_CAPS, A_SETUP, A_SET, A_OPENING, A_MEDIA, A_READY, A_STARTING, A_STREAM, A_STOPPING };
enum { DISCOVER = 1, GETCAP, SETCONF, GETCONF, RECONF, OPEN, START, CLOSE, SUSPEND, ABORT, SECURITY, GETALL, DELAY };
#define SEID 1
// was unser Encoder kann: 44,1 und 48 kHz, Joint Stereo, 16 Blöcke, 8 Bänder, Lautheit, Bitpool 2 bis 53
static const uint8_t ours[4] = { 0x31, 0x15, 2, 53 };

static struct { uint8_t b[1700]; int len, frames; } packets[MAXDEV];

static void
command(struct dev *d, uint8_t id, const uint8_t *p, int n)
{
	struct a2dp *a = &d->a;
	uint8_t b[64] = { (uint8_t)((a->tid = (a->tid + 1) & 15) << 4), id };

	memcpy(b + 2, p, (size_t)n);
	a->want = id;
	l2_send(a->sig, b, n + 2, false);
}

static void
stuck(struct dev *d)
{
	struct a2dp *a = &d->a;

	// der Kopfhörer hat auf eine Frage nicht geantwortet: noch einmal von vorn
	if (a->sig != NULL && a->want != 0 && a->st != A_STREAM && a->st != A_READY) {
		pdbt_log("a2dp: no answer to signal %u\n", a->want);
		a->want = 0;
		a->st = A_IDLE;
		l2_close(a->sig);
	}
}

static void
ask_seid(struct dev *d, uint8_t id)
{
	uint8_t s = (uint8_t)(d->a.remote << 2);

	command(d, id, &s, 1);
}

static void
ready(struct dev *d)
{
	struct a2dp *a = &d->a;
	int max = a->cfg[3] < 53 ? a->cfg[3] : 53;

	a->st = A_READY;
	a->rate = a->cfg[0] & 0x10 ? 48000 : 44100;
	sbc_init(&a->enc, a->rate, max);
	a->seq = 0;
	a->ts = 0;
	a->fill = 0;
	packets[d - devs].len = packets[d - devs].frames = 0;
	pdbt_log("a2dp: SBC %d Hz, bitpool %d, %d bytes per frame, packets up to %d\n", a->rate, max, sbc_size(&a->enc), a->media->mtu);
	a->attached = true;
	audio_attach(d);
	api_changed();
	if (a->play)
		a2dp_play(d, true);
}

static bool
choose(struct a2dp *a, const uint8_t c[4])
{
	uint8_t rate = c[0] & 0x30, lo = c[2] < 2 ? 2 : c[2], hi = c[3] > 53 ? 53 : c[3];

	if (rate == 0 || !(c[0] & 0x01) || !(c[1] & 0x10) || !(c[1] & 0x04) || !(c[1] & 0x01) || hi < lo)
		return false;
	// 48 kHz ist der Takt des Mischers: kein Umrechnen, wenn der Kopfhörer es kann
	a->cfg[0] = (uint8_t)((rate & 0x10 ? 0x10 : 0x20) | 0x01);
	a->cfg[1] = 0x15;
	a->cfg[2] = lo;
	a->cfg[3] = hi;
	return true;
}

// eine fertige Einstellung der Gegenstelle: von jedem genau eines, und nur, was wir können
static bool
exact(const uint8_t c[4])
{
	return (c[0] == 0x11 || c[0] == 0x21) && c[1] == 0x15 && c[2] >= 2 && c[2] <= c[3] && c[3] <= 53;
}

static void
next_sep(struct dev *d)
{
	struct a2dp *a = &d->a;

	if (a->idx >= a->nseps) {
		pdbt_log("a2dp: the device takes no SBC sound\n");
		a->st = A_IDLE;
		a->want = 0;
		return;
	}
	a->remote = a->seps[a->idx++];
	a->st = A_CAPS;
	ask_seid(d, GETCAP);
}

// SBC in den Fähigkeiten suchen
static const uint8_t *
find_sbc(const uint8_t *p, int n)
{
	for (int i = 0; i + 2 <= n && i + 2 + p[i + 1] <= n; i += 2 + p[i + 1])
		if (p[i] == 0x07 && p[i + 1] >= 6 && p[i + 2] >> 4 == 0 && p[i + 3] == 0)
			return p + i + 4;
	return NULL;
}

static void
answered(struct dev *d, uint8_t id, bool ok, const uint8_t *p, int n)
{
	struct a2dp *a = &d->a;

	if (id != a->want)
		return;
	a->want = 0;
	if (!ok) {
		pdbt_log("a2dp: signal %u refused (%s%02x)\n", id, n > 0 ? "" : "no reason ", n > 0 ? p[n - 1] : 0);
		if (id == GETCAP || id == SETCONF)
			next_sep(d);
		else if (id == START && a->st == A_STARTING)
			a->st = A_READY;
		else if (id == SUSPEND && a->st == A_STOPPING)
			a->st = A_READY;
		return;
	}
	switch (id) {
	case DISCOVER:
		a->nseps = a->idx = 0;
		for (int i = 0; i + 2 <= n && a->nseps < 16; i += 2)
			if ((p[i + 1] & 0x08) && p[i + 1] >> 4 == 0 && !(p[i] & 2))   // Tonempfänger, frei
				a->seps[a->nseps++] = p[i] >> 2;
		next_sep(d);
		break;
	case GETCAP: {
		const uint8_t *c = find_sbc(p, n);
		if (c == NULL || !choose(a, c)) {
			next_sep(d);
			break;
		}
		uint8_t b[12] = { (uint8_t)(a->remote << 2), SEID << 2, 0x01, 0, 0x07, 6, 0, 0, a->cfg[0], a->cfg[1], a->cfg[2], a->cfg[3] };
		a->st = A_SETUP;
		command(d, SETCONF, b, 12);
		break;
	}
	case SETCONF:
		a->st = A_OPENING;
		ask_seid(d, OPEN);
		break;
	case OPEN:
		a->st = A_MEDIA;
		a->media = l2_connect(d, &avdtp);
		break;
	case START:
		a->st = A_STREAM;
		a->sent = a->dropped = 0;
		avrcp_playing(d, true);
		api_changed();
		if (!a->play)
			a2dp_play(d, false);
		break;
	case SUSPEND:
		a->st = A_READY;
		avrcp_playing(d, false);
		api_changed();
		if (a->play)
			a2dp_play(d, true);
		break;
	}
}

// eine Frage der Gegenstelle
static void
asked(struct dev *d, uint8_t tid, uint8_t id, const uint8_t *p, int n)
{
	struct a2dp *a = &d->a;
	uint8_t r[32] = { (uint8_t)(tid << 4 | 2), id };
	int len = 2;

	switch (id) {
	case DISCOVER:
		r[len++] = (uint8_t)(SEID << 2 | (a->st >= A_SETUP ? 2 : 0));
		r[len++] = 0x00;                   // Ton, Quelle
		break;
	case GETCAP: case GETALL: {
		const uint8_t caps[12] = { 0x01, 0, 0x07, 6, 0, 0, ours[0], ours[1], ours[2], ours[3], 0x08, 0 };
		len += id == GETALL ? 12 : 10;
		memcpy(r + 2, caps, (size_t)len - 2);
		break;
	}
	case SETCONF: {
		const uint8_t *c = n >= 2 ? find_sbc(p + 2, n - 2) : NULL;
		if (a->st >= A_SETUP || c == NULL || !exact(c)) {
			r[0] = (uint8_t)(tid << 4 | 3);
			r[len++] = 0x07;
			r[len++] = a->st >= A_SETUP ? 0x31 : 0x29;
			break;
		}
		memcpy(a->cfg, c, 4);
		a->remote = p[1] >> 2;
		a->acp = true;
		a->want = 0;
		a->st = A_SET;
		break;
	}
	case GETCONF: {
		const uint8_t conf[10] = { 0x01, 0, 0x07, 6, 0, 0, a->cfg[0], a->cfg[1], a->cfg[2], a->cfg[3] };
		memcpy(r + 2, conf, 10);
		len = 12;
		break;
	}
	case OPEN:
		if (a->st == A_SET)
			a->st = A_MEDIA;
		break;
	case START:
		// der Kopfhörer möchte hören: der Strom läuft, sobald hier jemand etwas abspielt
		if (a->st == A_READY || a->st == A_STARTING) {
			a->st = A_STREAM;
			avrcp_playing(d, true);
		} else if (a->st != A_STREAM) {
			r[0] = (uint8_t)(tid << 4 | 3);
			r[len++] = SEID << 2;
			r[len++] = 0x31;
		}
		break;
	case SUSPEND:
		if (a->st == A_STREAM || a->st == A_STOPPING)
			a->st = A_READY;
		l2_flush_media(d);
		avrcp_playing(d, false);
		break;
	case CLOSE: case ABORT:
		a->st = A_IDLE;
		a->want = 0;
		break;
	case DELAY:
		if (n >= 3)
			a->delay = BE16(p + 1);
		break;
	case SECURITY: case RECONF:
	default:
		r[0] = (uint8_t)(tid << 4 | (id == RECONF || id == SECURITY ? 3 : 1));
		if (id == RECONF)
			r[len++] = 0x07;
		if (id == RECONF || id == SECURITY)
			r[len++] = 0x19;
	}
	l2_send(a->sig, r, len, false);
	if (id == START || id == SUSPEND)
		api_changed();
}

static void
opened(struct chan *c)
{
	struct dev *d = c->d;
	struct a2dp *a = &d->a;

	if (a->sig == NULL || a->sig == c) {
		a->sig = c;
		if (!c->in) {
			a->st = A_DISCOVER;
			command(d, DISCOVER, NULL, 0);
			dev_after(d, 6000, stuck);
		}
	} else if (a->st == A_MEDIA) {
		a->media = c;
		ready(d);
	} else
		l2_close(c);
}

static void
received(struct chan *c, const uint8_t *p, int n)
{
	struct dev *d = c->d;

	if (c != d->a.sig || n < 2)
		return;
	if (p[0] >> 2 & 3) {                   // zerlegte Nachrichten braucht hier niemand
		pdbt_log("a2dp: fragmented signal ignored\n");
		return;
	}
	uint8_t tid = p[0] >> 4, kind = p[0] & 3, id = p[1] & 0x3f;
	if (kind == 0)
		asked(d, tid, id, p + 2, n - 2);
	else if (tid == d->a.tid)
		answered(d, id, kind == 2, p + 2, n - 2);
}

static void
closed(struct chan *c)
{
	struct dev *d = c->d;
	struct a2dp *a = &d->a;

	if (c == a->media)
		a->media = NULL;
	else if (c == a->sig)
		a->sig = NULL;
	else
		return;
	a->st = A_IDLE;
	a->want = 0;
	if (a->attached) {
		a->attached = false;
		audio_detach(d);
		api_changed();
	}
}

const struct l2proto avdtp = { 0x0019, "sound", false, opened, received, closed };

void
a2dp_start(struct dev *d)
{
	struct a2dp *a = &d->a;

	if (a->sig == NULL)
		a->sig = l2_connect(d, &avdtp);
	else if (a->st == A_IDLE) {
		// der Kopfhörer hat den Kanal geöffnet und wartet auf uns
		a->st = A_DISCOVER;
		command(d, DISCOVER, NULL, 0);
		dev_after(d, 6000, stuck);
	}
}

static void
suspend(struct dev *d)
{
	struct a2dp *a = &d->a;

	if (a->play || a->st != A_STREAM)
		return;
	a->st = A_STOPPING;
	l2_flush_media(d);
	ask_seid(d, SUSPEND);
}

void
a2dp_play(struct dev *d, bool on)
{
	struct a2dp *a = &d->a;

	a->play = on;
	if (on && a->st == A_READY) {
		if (d->sniff) {
			uint8_t h[2] = { LOBYTE(d->handle), HIBYTE(d->handle) };
			mux_cmd(0x0804, h, 2, NULL, NULL);
		}
		a->st = A_STARTING;
		a->fill = 0;
		packets[d - devs].len = packets[d - devs].frames = 0;
		ask_seid(d, START);
	} else if (!on && a->st == A_STREAM)
		dev_after(d, 1500, suspend);       // zwischen zwei Liedern läuft der Strom weiter
}

void
a2dp_pcm(struct dev *d, const float *s, int frames)
{
	struct a2dp *a = &d->a;
	__typeof__(&packets[0]) k = &packets[d - devs];

	if (a->st != A_STREAM || a->media == NULL)
		return;
	int size = sbc_size(&a->enc), max = (a->media->mtu < (int)sizeof(k->b) ? a->media->mtu : (int)sizeof(k->b)) - 13;
	int per = max / size > 8 ? 8 : max / size;

	while (frames > 0) {
		int n = SBC_SAMPLES - a->fill;
		if (n > frames)
			n = frames;
		memcpy(a->pcm + 2 * a->fill, s, (size_t)n * 2 * sizeof(float));
		s += 2 * n;
		frames -= n;
		if ((a->fill += n) < SBC_SAMPLES)
			return;
		a->fill = 0;
		k->len += sbc_encode(&a->enc, a->pcm, k->b + 13 + k->len);
		if (++k->frames < per)
			continue;
		uint8_t *h = k->b;
		h[0] = 0x80;                       // RTP
		h[1] = 0x60;
		h[2] = HIBYTE(a->seq);
		h[3] = LOBYTE(a->seq);
		for (int i = 0; i < 4; i++)
			h[4 + i] = (uint8_t)(a->ts >> (24 - 8 * i));
		h[8] = h[9] = h[10] = 0;
		h[11] = 1;
		h[12] = (uint8_t)k->frames;
		a->seq++;
		a->ts += (uint32_t)(k->frames * SBC_SAMPLES);
		if (l2_send(a->media, k->b, 13 + k->len, true) == 0)
			a->sent++;
		else if (a->dropped++ % 50 == 0)
			pdbt_log("a2dp: the radio does not keep up, sound dropped (%llu packets sent)\n", (unsigned long long)a->sent);
		k->len = k->frames = 0;
	}
}

void
a2dp_down(struct dev *d)
{
	if (d->a.attached)
		audio_detach(d);
	memset(&d->a, 0, sizeof(d->a));
}
