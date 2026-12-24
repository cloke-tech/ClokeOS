// sdp.c - Dienstverzeichnis: Wir fragen, was das Gerät ist und kann, und sagen auf Anfrage, dass wir Ton liefern und Tasten verstehen
#include <stdlib.h>
#include <string.h>

#include "pdbt.h"
#include "classic.h"

// ---- Datenelemente ----

// Kopf eines Elements: Länge des Kopfs und des Inhalts, oder false
static bool
element(const uint8_t *p, int n, int *head, int *len)
{
	static const int fixed[5] = { 1, 2, 4, 8, 16 };

	if (n < 1)
		return false;
	int s = p[0] & 7;
	if (s < 5) {
		*head = 1;
		*len = p[0] >> 3 == 0 ? 0 : fixed[s];
	} else if (s == 5 && n >= 2)
		*head = 2, *len = p[1];
	else if (s == 6 && n >= 3)
		*head = 3, *len = BE16(p + 1);
	else if (s == 7 && n >= 5 && p[1] == 0 && p[2] == 0)
		*head = 5, *len = BE16(p + 3);
	else
		return false;
	return *head + *len <= n;
}

// ein Attribut im ersten Eintrag der Antwort
static const uint8_t *
attribute(const uint8_t *p, int n, uint16_t id, int *vlen)
{
	int h, l;

	if (!element(p, n, &h, &l) || p[0] >> 3 != 6)          // Liste der Einträge
		return NULL;
	p += h, n = l;
	if (!element(p, n, &h, &l) || p[0] >> 3 != 6)          // erster Eintrag
		return NULL;
	p += h, n = l;
	while (n > 3 && p[0] == 0x09) {
		uint16_t at = BE16(p + 1);
		p += 3, n -= 3;
		if (!element(p, n, &h, &l))
			return NULL;
		if (at == id) {
			*vlen = h + l;
			return p;
		}
		p += h + l, n -= h + l;
	}
	return NULL;
}

static int
number(const uint8_t *p, int n, uint16_t id)
{
	int len;
	const uint8_t *v = attribute(p, n, id, &len);

	return v != NULL && v[0] == 0x09 && len >= 3 ? BE16(v + 1) : v != NULL && v[0] == 0x08 && len >= 2 ? v[1] : -1;
}

// ---- Fragen ----

static const uint16_t asks[] = { 0x1200, 0x110b, 0x110e };       // Geräteausweis, Tonempfänger, Fernbedienung
static struct query { struct dev *d; struct chan *c; void (*done)(struct dev *); int step, len; uint16_t tid; uint8_t b[4096]; } *queries[MAXDEV];

static void
ask(struct query *q, const uint8_t *cont, int clen)
{
	uint16_t u = asks[q->step];
	uint8_t p[40] = { 0x06, HIBYTE(q->tid), LOBYTE(q->tid), 0, 0, 0x35, 0x03, 0x19, HIBYTE(u), LOBYTE(u), 0x04, 0x00, 0x35, 0x05, 0x0a, 0, 0,
	    0xff, 0xff };
	int n = 19;

	p[n++] = (uint8_t)clen;
	if (clen > 0)
		memcpy(p + n, cont, (size_t)clen);
	n += clen;
	p[4] = (uint8_t)(n - 5);
	l2_send(q->c, p, n, false);
}

static void
learned(struct query *q)
{
	struct dev *d = q->d;

	if (q->len < 4)
		return;
	switch (asks[q->step]) {
	case 0x1200:
		if (number(q->b, q->len, 0x0205) == 1 && number(q->b, q->len, 0x0201) > 0) {
			d->vid = (uint16_t)number(q->b, q->len, 0x0201);
			d->pid = (uint16_t)number(q->b, q->len, 0x0202);
		}
		break;
	case 0x110b:
		d->sink = true;
		break;
	case 0x110e:
		d->remote_ctl = true;
		break;
	}
}

static void
client_open(struct chan *c)
{
	struct query *q = queries[c->d - devs];

	if (q != NULL && q->c == c)
		ask(q, NULL, 0);
}

static void
client_data(struct chan *c, const uint8_t *p, int n)
{
	struct query *q = queries[c->d - devs];

	if (q == NULL || q->c != c || n < 5 || BE16(p + 1) != q->tid)
		return;
	if (p[0] == 0x07 && n >= 8) {
		int part = BE16(p + 5);
		if (7 + part + 1 > n)
			return;
		if (q->len + part <= (int)sizeof(q->b)) {
			memcpy(q->b + q->len, p + 7, (size_t)part);
			q->len += part;
		}
		int cl = p[7 + part];
		if (cl > 0 && cl <= 16 && 8 + part + cl <= n && part > 0) {
			q->tid++;
			ask(q, p + 8 + part, cl);
			return;
		}
		learned(q);
	}
	q->tid++;
	q->len = 0;
	if (++q->step < (int)(sizeof(asks) / sizeof(asks[0])))
		ask(q, NULL, 0);
	else
		l2_close(c);
}

static void
client_closed(struct chan *c)
{
	struct dev *d = c->d;
	struct query *q = queries[d - devs];

	if (q == NULL || q->c != c)
		return;
	queries[d - devs] = NULL;
	void (*done)(struct dev *) = q->done;
	free(q);
	if (d->st == L_UP)
		done(d);
}

const struct l2proto sdp_client = { 0x0001, "service search", true, client_open, client_data, client_closed };

void
sdp_browse(struct dev *d, void (*done)(struct dev *))
{
	struct query **q = &queries[d - devs];

	if (*q != NULL || (*q = calloc(1, sizeof(**q))) == NULL)
		return;
	(*q)->d = d;
	(*q)->done = done;
	(*q)->tid = 1;
	(*q)->c = l2_connect(d, &sdp_client);
	if ((*q)->c == NULL) {
		free(*q);
		*q = NULL;
	}
}

// ---- Auskunft geben ----

#define U16(v) 0x09, (v) >> 8, (v) & 0xff
#define UUID(v) 0x19, (v) >> 8, (v) & 0xff
// jeder Eintrag: Attribute mit Nummer, aufsteigend
static const uint8_t source[] = {      // A2DP-Quelle
	U16(0x0000), 0x0a, 0, 1, 0, 1,
	U16(0x0001), 0x35, 3, UUID(0x110a),
	U16(0x0004), 0x35, 16, 0x35, 6, UUID(0x0100), U16(0x0019), 0x35, 6, UUID(0x0019), U16(0x0103),
	U16(0x0005), 0x35, 3, UUID(0x1002),
	U16(0x0009), 0x35, 8, 0x35, 6, UUID(0x110d), U16(0x0103),
	U16(0x0311), U16(0x0001),
};
static const uint8_t target[] = {      // AVRCP: wir verstehen Tasten
	U16(0x0000), 0x0a, 0, 1, 0, 2,
	U16(0x0001), 0x35, 3, UUID(0x110c),
	U16(0x0004), 0x35, 16, 0x35, 6, UUID(0x0100), U16(0x0017), 0x35, 6, UUID(0x0017), U16(0x0104),
	U16(0x0005), 0x35, 3, UUID(0x1002),
	U16(0x0009), 0x35, 8, 0x35, 6, UUID(0x110e), U16(0x0105),
	U16(0x0311), U16(0x0001),
};
static const uint8_t controller[] = {  // AVRCP: wir stellen die Lautstärke
	U16(0x0000), 0x0a, 0, 1, 0, 3,
	U16(0x0001), 0x35, 6, UUID(0x110e), UUID(0x110f),
	U16(0x0004), 0x35, 16, 0x35, 6, UUID(0x0100), U16(0x0017), 0x35, 6, UUID(0x0017), U16(0x0104),
	U16(0x0005), 0x35, 3, UUID(0x1002),
	U16(0x0009), 0x35, 8, 0x35, 6, UUID(0x110e), U16(0x0105),
	U16(0x0311), U16(0x0002),
};
static const struct record { const uint8_t *b; int n; uint16_t uuids[6]; } records[] = {
	{ source, sizeof(source), { 0x110a, 0x0100, 0x0019, 0x110d, 0x1002 } },
	{ target, sizeof(target), { 0x110c, 0x0100, 0x0017, 0x110e, 0x1002 } },
	{ controller, sizeof(controller), { 0x110e, 0x110f, 0x0100, 0x0017, 0x1002 } },
};

static bool
has(const struct record *r, uint32_t u)
{
	for (int i = 0; i < 6; i++)
		if (r->uuids[i] != 0 && r->uuids[i] == u)
			return true;
	return false;
}

// passt der Eintrag zu allen gesuchten Kennungen?
static bool
matches(const struct record *r, const uint8_t *p, int n)
{
	static const uint8_t base[12] = { 0, 0, 0x10, 0, 0x80, 0, 0, 0x80, 0x5f, 0x9b, 0x34, 0xfb };
	int h, l, any = 0;

	while (n > 0 && element(p, n, &h, &l)) {
		uint32_t u = 0xffffffff;
		if (p[0] == 0x19)
			u = BE16(p + 1);
		else if (p[0] == 0x1a || (p[0] == 0x1c && memcmp(p + 5, base, 12) == 0))
			u = (uint32_t)BE16(p + 1) << 16 | BE16(p + 3);
		if (!has(r, u))
			return false;
		any++;
		p += h + l, n -= h + l;
	}
	return any > 0;
}

// die gewünschten Attribute eines Eintrags anhängen
static int
pick(const struct record *r, const uint8_t *want, int wn, uint8_t *out, int cap)
{
	int n = 3;                             // Kopf der Liste, 0x36 und zwei Bytes Länge

	for (int i = 0, h, l; i + 3 < r->n; i += 3 + h + l) {
		uint16_t id = BE16(r->b + i + 1);
		if (!element(r->b + i + 3, r->n - i - 3, &h, &l))
			break;
		bool take = false;
		for (int k = 0; k < wn && !take;) {
			if (want[k] == 0x09 && k + 3 <= wn) {
				take = BE16(want + k + 1) == id;
				k += 3;
			} else if (want[k] == 0x0a && k + 5 <= wn) {
				take = id >= BE16(want + k + 1) && id <= BE16(want + k + 3);
				k += 5;
			} else
				break;
		}
		if (take && n + 3 + h + l <= cap) {
			memcpy(out + n, r->b + i, (size_t)(3 + h + l));
			n += 3 + h + l;
		}
	}
	out[0] = 0x36;
	out[1] = HIBYTE(n - 3);
	out[2] = LOBYTE(n - 3);
	return n;
}

static void
server_data(struct chan *c, const uint8_t *p, int n)
{
	uint8_t all[1024], r[1024];
	int h, l, len = 0, at = 5, max, off = 0;

	if (n < 5 || BE16(p + 3) + 5 > n)
		return;
	uint8_t what = p[0];
	const uint8_t *pat = NULL;
	int pn = 0;
	if (what == 0x02 || what == 0x06) {
		if (!element(p + at, n - at, &h, &l) || p[at] >> 3 != 6)
			goto bad;
		pat = p + at + h;
		pn = l;
		at += h + l;
	} else if (what == 0x04)
		at += 4;
	else
		goto bad;
	if (at + 2 > n)
		goto bad;
	max = BE16(p + at);
	at += 2;
	if (what == 0x02) {                    // nur die Nummern der Einträge
		int count = 0;
		for (int i = 0; i < 3 && count < max; i++)
			if (matches(&records[i], pat, pn)) {
				const uint8_t id[4] = { 0, 1, 0, (uint8_t)(i + 1) };
				memcpy(r + 9 + 4 * count++, id, 4);
			}
		r[5] = r[7] = 0;
		r[6] = r[8] = (uint8_t)count;
		len = 9 + 4 * count;
		r[len++] = 0;
	} else {
		if (!element(p + at, n - at, &h, &l) || p[at] >> 3 != 6)
			goto bad;
		const uint8_t *want = p + at + h;
		int wn = l, total = what == 0x06 ? 3 : 0;
		at += h + l;
		if (at < n && p[at] == 2 && at + 3 <= n)
			off = BE16(p + at + 1);
		if (what == 0x04) {
			int i = (p[5] << 24 | p[6] << 16 | p[7] << 8 | p[8]) - 0x10001;
			if (i < 0 || i > 2)
				goto bad;
			total = pick(&records[i], want, wn, all, sizeof(all));
		} else {
			for (int i = 0; i < 3; i++)
				if (matches(&records[i], pat, pn))
					total += pick(&records[i], want, wn, all + total, (int)sizeof(all) - total);
			all[0] = 0x36;
			all[1] = HIBYTE(total - 3);
			all[2] = LOBYTE(total - 3);
		}
		int part = total - off;
		if (off > total)
			goto bad;
		if (part > max)
			part = max;
		if (part > c->mtu - 12)
			part = c->mtu - 12;
		if (part > (int)sizeof(r) - 12)
			part = (int)sizeof(r) - 12;
		r[5] = HIBYTE(part);
		r[6] = LOBYTE(part);
		memcpy(r + 7, all + off, (size_t)part);
		len = 7 + part;
		if (off + part < total) {
			r[len++] = 2;
			r[len++] = HIBYTE(off + part);
			r[len++] = LOBYTE(off + part);
		} else
			r[len++] = 0;
	}
	r[0] = what + 1;
	goto send;
bad:
	r[0] = 0x01;
	r[5] = 0;
	r[6] = 0x03;
	len = 7;
send:
	r[1] = p[1];
	r[2] = p[2];
	r[3] = HIBYTE(len - 5);
	r[4] = LOBYTE(len - 5);
	l2_send(c, r, len, false);
}

static void
nothing(struct chan *c)
{
	(void)c;
}

const struct l2proto sdp_server = { 0x0001, "service directory", true, nothing, server_data, nothing };
