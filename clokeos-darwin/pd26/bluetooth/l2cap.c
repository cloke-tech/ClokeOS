// l2cap.c - Kanäle über einer klassischen Verbindung: Signalisierung, Einrichten, Zerlegen und Zusammensetzen
//
// Nur der einfache Modus (Basic); alle Dienste hier kommen damit aus. Gesendet wird, solange der Controller Puffer frei hat; Steuerdaten
// gehen vor Ton. Staut sich der Ton, wird er verworfen statt aufgehoben: ein kurzer Aussetzer ist besser als wachsender Verzug.

#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include "pdbt.h"
#include "classic.h"

enum { C_WAIT = 1, C_CFG, C_OPEN, C_CLOSING };
#define OUR_MTU 1691
#define MAX_PDU 4096
#define MAX_MEDIA 12

struct txpkt {
	struct txpkt *next;
	int len, off;
	uint8_t b[];
};

int acl_len = 0, acl_free = 0;

static const struct l2proto *const servers[] = { &sdp_server, &avdtp, &avctp };

// ---- Senden ----

static int
queue(struct dev *d, uint16_t cid, const void *p, int n, bool media)
{
	struct txpkt *t = malloc(sizeof(*t) + 4 + (size_t)n), **q = media ? &d->med : &d->ctl;

	if (t == NULL)
		return -ENOMEM;
	t->next = NULL;
	t->off = 0;
	t->len = n + 4;
	t->b[0] = LOBYTE(n);
	t->b[1] = HIBYTE(n);
	t->b[2] = LOBYTE(cid);
	t->b[3] = HIBYTE(cid);
	memcpy(t->b + 4, p, (size_t)n);
	while (*q != NULL)
		q = &(*q)->next;
	*q = t;
	if (media)
		d->nmed++;
	l2_pump();
	return 0;
}

static struct txpkt *
next_packet(struct dev *d)
{
	struct txpkt *t = d->cur;

	if (t != NULL)
		return t;
	if ((t = d->ctl) != NULL)
		d->ctl = t->next;
	else if ((t = d->med) != NULL) {
		d->med = t->next;
		d->nmed--;
	}
	return d->cur = t;
}

void
l2_pump(void)
{
	static int turn;
	uint8_t b[4 + 1100];

	for (int idle = 0; acl_free > 0 && acl_len > 0 && idle < MAXDEV; turn = (turn + 1) % MAXDEV) {
		struct dev *d = &devs[turn];
		struct txpkt *t = d->used && d->st >= L_LINK && d->st != L_CLOSING ? next_packet(d) : NULL;
		if (t == NULL) {
			idle++;
			continue;
		}
		idle = 0;
		int n = t->len - t->off, max = acl_len > 1100 ? 1100 : acl_len;
		if (n > max)
			n = max;
		uint16_t h = (uint16_t)(d->handle | (t->off == 0 ? 2 : 1) << 12);
		b[0] = LOBYTE(h);
		b[1] = HIBYTE(h);
		b[2] = LOBYTE(n);
		b[3] = HIBYTE(n);
		memcpy(b + 4, t->b + t->off, (size_t)n);
		snoop(PDBT_H4_ACL, false, b, 4 + (size_t)n);
		int r = hci_raw_send(PDBT_H4_ACL, b, 4 + (size_t)n);
		if (r == 0) {
			acl_free--;
			d->inflight++;
		} else
			pdbt_log("classic: ACL data not sent (%s)\n", strerror(-r));
		t->off += n;
		if (t->off >= t->len || r != 0) {
			d->cur = NULL;
			free(t);
		}
	}
}

void
l2_flush_media(struct dev *d)
{
	for (struct txpkt *t; (t = d->med) != NULL; free(t))
		d->med = t->next;
	d->nmed = 0;
}

int
l2_send(struct chan *c, const void *p, int n, bool media)
{
	if (c == NULL || c->st != C_OPEN || n > c->mtu)
		return -EINVAL;
	if (media && c->d->nmed >= MAX_MEDIA) {
		l2_flush_media(c->d);
		return -ENOBUFS;
	}
	return queue(c->d, c->dcid, p, n, media);
}

static void
sig(struct dev *d, uint8_t code, uint8_t id, const void *p, int n)
{
	uint8_t b[64] = { code, id, LOBYTE(n), HIBYTE(n) };

	if (n <= 60) {
		memcpy(b + 4, p, (size_t)n);
		queue(d, 1, b, n + 4, false);
	}
}

// ---- Kanäle ----

static struct chan *
by_scid(struct dev *d, uint16_t cid)
{
	struct chan *c = d->chans;

	while (c != NULL && c->scid != cid)
		c = c->next;
	return c;
}

static struct chan *
new_chan(struct dev *d, const struct l2proto *pr)
{
	struct chan *c = calloc(1, sizeof(*c));

	if (c == NULL)
		return NULL;
	c->d = d;
	c->pr = pr;
	c->mtu = 672;
	do {
		c->scid = d->nextcid++;
		if (d->nextcid < 0x40 || d->nextcid > 0x7fff)
			d->nextcid = 0x40;
	} while (by_scid(d, c->scid) != NULL);
	c->next = d->chans;
	d->chans = c;
	return c;
}

static void
drop(struct chan *c)
{
	struct chan **q = &c->d->chans;

	while (*q != NULL && *q != c)
		q = &(*q)->next;
	if (*q == c)
		*q = c->next;
	if (c->pr->closed != NULL)
		c->pr->closed(c);
	free(c);
}

static uint8_t
next_id(struct dev *d)
{
	if (++d->sigid == 0)
		d->sigid = 1;
	return d->sigid;
}

struct chan *
l2_connect(struct dev *d, const struct l2proto *pr)
{
	struct chan *c = d->st == L_UP ? new_chan(d, pr) : NULL;

	if (c == NULL)
		return NULL;
	uint8_t p[4] = { LOBYTE(pr->psm), HIBYTE(pr->psm), LOBYTE(c->scid), HIBYTE(c->scid) };
	c->st = C_WAIT;
	c->id = next_id(d);
	sig(d, 0x02, c->id, p, 4);
	return c;
}

void
l2_close(struct chan *c)
{
	if (c == NULL || c->st == C_CLOSING)
		return;
	uint8_t p[4] = { LOBYTE(c->dcid), HIBYTE(c->dcid), LOBYTE(c->scid), HIBYTE(c->scid) };
	if (c->st == C_WAIT) {
		c->st = C_CLOSING;             // die Antwort räumt ihn weg
		return;
	}
	c->st = C_CLOSING;
	sig(c->d, 0x06, next_id(c->d), p, 4);
}

void
l2_down(struct dev *d)
{
	while (d->chans != NULL)
		drop(d->chans);
	free(d->cur);
	d->cur = NULL;
	l2_flush_media(d);
	for (struct txpkt *t; (t = d->ctl) != NULL; free(t))
		d->ctl = t->next;
	free(d->rx);
	d->rx = NULL;
	d->rxlen = d->rxneed = 0;
}

static void
configure(struct chan *c)
{
	uint8_t p[8] = { LOBYTE(c->dcid), HIBYTE(c->dcid), 0, 0, 0x01, 0x02, LOBYTE(OUR_MTU), HIBYTE(OUR_MTU) };

	c->st = C_CFG;
	sig(c->d, 0x04, next_id(c->d), p, 8);
}

static void
respond(struct chan *c, uint16_t result, uint16_t status)
{
	uint8_t p[8] = { LOBYTE(c->scid), HIBYTE(c->scid), LOBYTE(c->dcid), HIBYTE(c->dcid), LOBYTE(result), 0, LOBYTE(status), 0 };

	sig(c->d, 0x03, c->id, p, 8);
}

static void
maybe_open(struct chan *c)
{
	if (c->st != C_CFG || !c->cfg_rx || !c->cfg_tx)
		return;
	c->st = C_OPEN;
	c->pr->open(c);
}

// die Verbindung ist jetzt verschlüsselt: Kanäle, die darauf gewartet haben, gehen weiter
void
l2_secured(struct dev *d)
{
	for (struct chan *c = d->chans; c != NULL; c = c->next)
		if (c->waiting) {
			c->waiting = false;
			respond(c, 0, 0);
			configure(c);
		}
}

static void
signalling(struct dev *d, const uint8_t *p, int n)
{
	while (n >= 4) {
		uint8_t code = p[0], id = p[1];
		int len = LE16(p + 2);
		const uint8_t *v = p + 4;
		struct chan *c;
		if (len + 4 > n)
			return;
		switch (code) {
		case 0x02: {                   // die Gegenstelle öffnet einen Kanal
			if (len < 4)
				break;
			uint16_t psm = LE16(v), theirs = LE16(v + 2);
			const struct l2proto *pr = NULL;
			for (size_t i = 0; i < sizeof(servers) / sizeof(servers[0]); i++)
				if (servers[i]->psm == psm)
					pr = servers[i];
			int nch = 0;
			for (c = d->chans; c != NULL; c = c->next)
				nch++;
			c = pr != NULL && nch < 16 ? new_chan(d, pr) : NULL;
			if (c == NULL) {
				uint8_t r[8] = { 0, 0, v[2], v[3], pr == NULL ? 2 : 4, 0, 0, 0 };
				sig(d, 0x03, id, r, 8);
				break;
			}
			c->in = true;
			c->id = id;
			c->dcid = theirs;
			c->st = C_WAIT;
			if (!d->enc && !pr->plain) {
				c->waiting = true;
				respond(c, 1, 1);
				bt_authenticate(d);
			} else {
				respond(c, 0, 0);
				configure(c);
			}
			break;
		}
		case 0x03: {                   // Antwort auf unser Öffnen
			if (len < 8)
				break;
			uint16_t result = LE16(v + 4);
			for (c = d->chans; c != NULL && !(c->id == id && !c->in && (c->st == C_WAIT || c->st == C_CLOSING)); c = c->next)
				;
			if (c == NULL || result == 1)
				break;
			if (result != 0) {
				pdbt_log("l2cap: %s refused (%u)\n", c->pr->name, result);
				drop(c);
				break;
			}
			c->dcid = LE16(v);
			if (c->st == C_CLOSING) {
				c->st = C_CFG;
				l2_close(c);
			} else
				configure(c);
			break;
		}
		case 0x04: {                   // ihre Einstellungen
			if (len < 4 || (c = by_scid(d, LE16(v))) == NULL || c->st == C_CLOSING)
				break;
			uint8_t r[24] = { LOBYTE(c->dcid), HIBYTE(c->dcid), v[2] & 1, 0, 0, 0 };
			int rn = 6;
			bool ok = true;
			for (int i = 4; i + 2 <= len && i + 2 + v[i + 1] <= len; i += 2 + v[i + 1]) {
				uint8_t type = v[i] & 0x7f, ol = v[i + 1];
				const uint8_t *o = v + i + 2;
				if (type == 0x01 && ol == 2)
					c->mtu = LE16(o) < 48 ? 48 : LE16(o);
				else if (type == 0x04 && ol == 9 && o[0] != 0) {
					// Wiederholungsmodus: wir bieten den einfachen an
					static const uint8_t basic[11] = { 0x04, 0x09 };
					memcpy(r + 6, basic, 11);
					r[4] = 1;
					rn = 17;
					ok = false;
				} else if (type > 0x07 && !(v[i] & 0x80)) {
					r[4] = 3;
					r[6] = v[i];
					rn = 7;
					ok = false;
				}
			}
			sig(d, 0x05, id, r, rn);
			if (ok && !(v[2] & 1)) {
				c->cfg_rx = true;
				maybe_open(c);
			}
			break;
		}
		case 0x05:                     // Antwort auf unsere
			if (len < 6 || (c = by_scid(d, LE16(v))) == NULL || c->st != C_CFG)
				break;
			if (LE16(v + 4) == 0) {
				c->cfg_tx = true;
				maybe_open(c);
			} else if (LE16(v + 4) != 4) {
				pdbt_log("l2cap: %s: configuration refused (%u)\n", c->pr->name, LE16(v + 4));
				l2_close(c);
			}
			break;
		case 0x06: {                   // sie schließt
			if (len < 4 || (c = by_scid(d, LE16(v))) == NULL || c->dcid != LE16(v + 2))
				break;
			sig(d, 0x07, id, v, 4);
			drop(c);
			break;
		}
		case 0x07:
			if (len >= 4 && (c = by_scid(d, LE16(v + 2))) != NULL && c->st == C_CLOSING)
				drop(c);
			break;
		case 0x08:                     // Echo
			sig(d, 0x09, id, v, len > 60 ? 0 : len);
			break;
		case 0x0a: {                   // Auskunft: nur der einfache Modus, nur der Signalkanal
			uint8_t r[12] = { len >= 2 ? v[0] : 0, 0, 0, 0 };
			int rn = 4;
			if (r[0] == 2)
				rn = 8;
			else if (r[0] == 3) {
				r[4] = 0x02;
				rn = 12;
			} else
				r[2] = 1;
			sig(d, 0x0b, id, r, rn);
			break;
		}
		case 0x01: case 0x09: case 0x0b:
			break;
		default: {
			uint8_t r[2] = { 0, 0 };
			sig(d, 0x01, id, r, 2);
		}
		}
		p += 4 + len;
		n -= 4 + len;
	}
}

static void
pdu(struct dev *d, const uint8_t *p, int n)
{
	uint16_t cid = LE16(p + 2);
	struct chan *c;

	if (cid == 1)
		signalling(d, p + 4, n - 4);
	else if ((c = by_scid(d, cid)) != NULL && c->st == C_OPEN && (d->enc || c->pr->plain) && c->pr->data != NULL)
		c->pr->data(c, p + 4, n - 4);
}

void
l2_acl(struct dev *d, int pb, const uint8_t *p, int n)
{
	if (pb != 1) {                         // Anfang
		d->rxlen = 0;
		d->rxneed = n >= 2 ? LE16(p) + 4 : 4;
		if (d->rxneed <= n && n >= 4) {
			d->rxneed = 0;
			pdu(d, p, LE16(p) + 4);
			return;
		}
	} else if (d->rxneed == 0)
		return;
	if (d->rxneed > MAX_PDU || d->rxlen + n > MAX_PDU || (d->rx == NULL && (d->rx = malloc(MAX_PDU)) == NULL)) {
		d->rxneed = 0;
		return;
	}
	memcpy(d->rx + d->rxlen, p, (size_t)n);
	d->rxlen += n;
	if (d->rxlen >= 2)
		d->rxneed = LE16(d->rx) + 4;
	if (d->rxlen >= 4 && d->rxlen >= d->rxneed) {
		int all = d->rxneed;
		uint8_t *b = d->rx;
		d->rx = NULL;                      // der Empfänger darf die Verbindung abbauen
		d->rxneed = 0;
		pdu(d, b, all);
		free(b);
	}
}
