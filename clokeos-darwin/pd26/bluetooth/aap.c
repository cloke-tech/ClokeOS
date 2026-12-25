// aap.c - was AirPods über ihren eigenen Kanal erzählen: Akku, Geräuschkontrolle, Trageerkennung, Kopfbewegung
//
// Das Protokoll ist von Apple nicht dokumentiert. Die Kenntnis der Nachrichten stammt aus der Beschreibung des Projekts librepods
// (https://github.com/librepods-org/librepods, docs/); dieser Code ist eigenständig geschrieben. Eine Apple-Kennung täuschen wir nicht
// vor: Was hier steht, geht ohne.

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "pdbt.h"
#include "classic.h"

uint32_t notify_post(const char *name);

enum { M_OFF = 1, M_ANC = 2, M_CLEAR = 4, M_ADAPT = 8 };

static const struct model {
	uint16_t pid;
	const char *name;
	uint8_t modes;
	bool head, max;
} models[] = {
	{ 0x2002, "AirPods", 0, false, false },
	{ 0x200f, "AirPods (2nd generation)", 0, false, false },
	{ 0x2013, "AirPods (3rd generation)", 0, true, false },
	{ 0x2019, "AirPods 4", 0, true, false },
	{ 0x201b, "AirPods 4 (ANC)", M_OFF | M_ANC | M_CLEAR | M_ADAPT, true, false },
	{ 0x200e, "AirPods Pro", M_OFF | M_ANC | M_CLEAR, true, false },
	{ 0x2014, "AirPods Pro 2", M_OFF | M_ANC | M_CLEAR | M_ADAPT, true, false },
	{ 0x2024, "AirPods Pro 2 (USB-C)", M_OFF | M_ANC | M_CLEAR | M_ADAPT, true, false },
	{ 0x2027, "AirPods Pro 3", M_OFF | M_ANC | M_CLEAR | M_ADAPT, true, false },
	{ 0x200a, "AirPods Max", M_OFF | M_ANC | M_CLEAR, true, true },
	{ 0x201f, "AirPods Max (USB-C)", M_OFF | M_ANC | M_CLEAR, true, true },
};

static const struct model *
model(const struct dev *d)
{
	for (size_t i = 0; d->vid == 0x004c && i < sizeof(models) / sizeof(models[0]); i++)
		if (models[i].pid == d->pid)
			return &models[i];
	return NULL;
}

const char *
aap_model(const struct dev *d)
{
	const struct model *m = model(d);

	return m != NULL ? m->name : dev_is_airpods(d) ? "AirPods" : "";
}

int
aap_modes(const struct dev *d)
{
	const struct model *m = model(d);

	// ein Modell, das es bei uns noch nicht gibt, aber einen Modus meldet, kann sie wohl auch
	return m != NULL ? m->modes : d->p.mode > 0 ? M_OFF | M_ANC | M_CLEAR : 0;
}

bool
aap_tracks_head(const struct dev *d)
{
	const struct model *m = model(d);

	return m != NULL && m->head;
}

static void
send(struct dev *d, const uint8_t *p, int n)
{
	l2_send(d->p.ch, p, n, false);
}

static void
control(struct dev *d, uint8_t what, uint8_t value)
{
	const uint8_t b[11] = { 4, 0, 4, 0, 0x09, 0, what, value };

	send(d, b, 11);
}

void
aap_forget(struct dev *d)
{
	struct aap *a = &d->p;

	memset(a, 0, sizeof(*a));
	for (int i = 0; i < 4; i++)
		a->level[i] = -1;
	a->mode = a->adaptive = a->conv = a->ear[0] = a->ear[1] = a->ear_on = a->allow_off = -1;
}

// ---- Nachrichten der AirPods ----

static void
battery(struct dev *d, const uint8_t *p, int n)
{
	// Anzahl, dann je Teil: welches, 01, Stand, Zustand, 01
	for (int i = 0; n >= 1 && i < p[0] && 1 + 5 * (i + 1) <= n; i++) {
		const uint8_t *e = p + 1 + 5 * i;
		int k = e[0] == 0x04 ? 0 : e[0] == 0x02 ? 1 : e[0] == 0x08 ? 2 : e[0] == 0x01 ? 3 : -1;
		if (k < 0 || e[2] > 100)
			continue;
		d->p.level[k] = e[3] == 0x04 ? -1 : e[2];      // 4: nicht verbunden
		d->p.charging[k] = e[3] == 0x01;
	}
}

static void
ears(struct dev *d, const uint8_t *p, int n)
{
	struct aap *a = &d->p;

	if (n < 2)
		return;
	int was = (a->ear[0] == 0) + (a->ear[1] == 0), now = (p[0] == 0) + (p[1] == 0);
	bool known = a->ear[0] >= 0;
	a->ear[0] = p[0];
	a->ear[1] = p[1];
	if (known && d->autopause) {
		if (now < was && d->a.play)
			media_key(0x46);
		else if (now > was && now == 2)
			media_key(0x44);
	}
}

static void
head(struct dev *d, const uint8_t *p, int n)
{
	struct aap *a = &d->p;
	int o[3];

	if (n < 55 || !a->tracking)
		return;
	for (int i = 0; i < 3; i++)
		o[i] = (int16_t)LE16(p + 43 + 2 * i);
	// die ersten Werte legen fest, wo vorn ist
	if (a->cal < 10) {
		for (int i = 0; i < 3; i++)
			a->calsum[i] += o[i];
		if (++a->cal == 10)
			for (int i = 0; i < 3; i++)
				a->neutral[i] = a->calsum[i] / 10;
		return;
	}
	int16_t v2 = (int16_t)(o[1] - a->neutral[1]), v3 = (int16_t)(o[2] - a->neutral[2]);
	a->pitch = ((float)v2 + v3) / 2.0f / 32000.0f * 180.0f;
	a->yaw = ((float)v2 - v3) / 2.0f / 32000.0f * 180.0f;
	// wer länger in eine andere Richtung schaut, für den wandert vorn langsam mit
	for (int i = 1; i < 3; i++)
		a->neutral[i] += (int16_t)(o[i] - a->neutral[i]) / 1024;
	a->posed = true;
	audio_pose(d);
}

static void
about(struct dev *d, const uint8_t *p, int n)
{
	// Zeichenketten mit Nullbyte: Name, Modell, Hersteller, Seriennummer, Firmware ...
	const char *s = (const char *)p;
	int field = 0;

	while (n > 0 && field < 5) {
		int len = (int)strnlen(s, (size_t)n);
		if (len == n)
			break;
		if (field == 0 && len > 0 && len < (int)sizeof(d->name)) {
			memcpy(d->name, s, (size_t)len + 1);
			pdbt_clean_name(d->name);
		} else if (field == 1)
			snprintf(d->p.model, sizeof(d->p.model), "%s", s);
		else if (field == 4)
			snprintf(d->p.fw, sizeof(d->p.fw), "%s", s);
		s += len + 1;
		n -= len + 1;
		field++;
	}
	pdbt_clean_name(d->p.model);
	pdbt_clean_name(d->p.fw);
}

static void
subscribe(struct dev *d)
{
	static const uint8_t features[14] = { 4, 0, 4, 0, 0x4d, 0, 0xd7 }, all[10] = { 4, 0, 4, 0, 0x0f, 0, 0xff, 0xff, 0xff, 0xff };

	if (d->p.ch == NULL || d->p.ready)
		return;
	d->p.ready = true;
	send(d, features, 14);
	send(d, all, 10);
	if (d->spatial == 2)
		aap_track(d, true);
	api_changed();
}

static void
received(struct chan *c, const uint8_t *p, int n)
{
	struct dev *d = c->d;
	struct aap *a = &d->p;

	if (c != a->ch || n < 4)
		return;
	if (p[0] == 0x01 && p[2] == 0x04) {        // Antwort auf den Gruß
		subscribe(d);
		return;
	}
	if (n < 6 || p[0] != 0x04 || p[2] != 0x04)
		return;
	if (!a->ready)
		subscribe(d);
	const uint8_t *q = p + 6;
	int len = n - 6;
	switch (LE16(p + 4)) {
	case 0x0004:
		battery(d, q, len);
		break;
	case 0x0006:
		ears(d, q, len);
		break;
	case 0x0009:
		if (len < 2)
			return;
		if (q[0] == 0x0d && q[1] >= 1 && q[1] <= 4)
			a->mode = q[1];
		else if (q[0] == 0x28)
			a->conv = q[1] == 1;
		else if (q[0] == 0x2e)
			a->adaptive = q[1];
		else if (q[0] == 0x0a)
			a->ear_on = q[1] == 1;
		else if (q[0] == 0x34)
			a->allow_off = q[1] == 1;
		else
			return;
		break;
	case 0x0017:
		head(d, p, n);
		return;                            // kommt viele Male in der Sekunde
	case 0x001d:
		// zwei Bytes Länge und eine Kennung stehen vor den Zeichenketten
		for (int i = 0; i < 6 && len > 0 && (q[0] < 0x20 || q[0] >= 0xf8 || i < 5); i++)
			q++, len--;
		about(d, q, len);
		break;
	case 0x004b:
		// Unterhaltung erkannt: 1 und 2 leiser, 3 und mehr wieder wie vorher
		if (len >= 4) {
			pdbt_log("aap: conversation level %u\n", q[3]);
			notify_post(q[3] <= 2 ? "org.clokeos.media.duck" : "org.clokeos.media.unduck");
		}
		return;
	default:
		return;
	}
	api_changed();
}

static void
opened(struct chan *c)
{
	static const uint8_t hello[16] = { 0, 0, 4, 0, 1, 0, 2 };

	c->d->p.ch = c;
	send(c->d, hello, 16);
	dev_after(c->d, 800, subscribe);           // manche Firmware antwortet auf den Gruß nicht
}

static void
closed(struct chan *c)
{
	if (c == c->d->p.ch) {
		aap_forget(c->d);
		api_changed();
	}
}

const struct l2proto aap_proto = { 0x1001, "AirPods controls", false, opened, received, closed };

void
aap_start(struct dev *d)
{
	if (d->p.ch == NULL)
		d->p.ch = l2_connect(d, &aap_proto);
}

// ---- Einstellungen ----

int
aap_set(struct dev *d, const char *key, int value)
{
	if (d->p.ch == NULL || !d->p.ready)
		return -ENOTCONN;
	if (strcmp(key, "mode") == 0 && value >= 1 && value <= 4 && (aap_modes(d) >> (value - 1) & 1)) {
		if (value == 1)
			control(d, 0x34, 1);               // neuere Firmware lässt "Aus" nur zu, wenn es erlaubt ist
		control(d, 0x0d, (uint8_t)value);
	} else if (strcmp(key, "conversation") == 0)
		control(d, 0x28, value ? 1 : 2);
	else if (strcmp(key, "adaptive") == 0 && value >= 0 && value <= 100)
		control(d, 0x2e, (uint8_t)value);
	else if (strcmp(key, "ear") == 0)
		control(d, 0x0a, value ? 1 : 2);
	else
		return -EINVAL;
	return 0;                                  // angezeigt wird, was die AirPods zurückmelden
}

int
aap_rename(struct dev *d, const char *name)
{
	uint8_t b[9 + 64] = { 4, 0, 4, 0, 0x1a, 0, 1 };
	size_t n = strlen(name);

	if (d->p.ch == NULL || !d->p.ready)
		return -ENOTCONN;
	if (n < 1 || n > 32)
		return -EINVAL;
	b[7] = (uint8_t)n;
	memcpy(b + 9, name, n);
	send(d, b, 9 + (int)n);
	snprintf(d->name, sizeof(d->name), "%s", name);
	bt_save();
	return 0;
}

void
aap_track(struct dev *d, bool on)
{
	static const uint8_t start[28] = { 4, 0, 4, 0, 0x17, 0, 0, 0, 0x10, 0, 0x10, 0, 0x08, 0xa1, 0x02, 0x42, 0x0b, 0x08, 0x0e, 0x10, 0x02, 0x1a, 0x05,
	    0x01, 0x40, 0x9c, 0, 0 };
	static const uint8_t stop[29] = { 4, 0, 4, 0, 0x17, 0, 0, 0, 0x10, 0, 0x11, 0, 0x08, 0x7e, 0x10, 0x02, 0x42, 0x0b, 0x08, 0x4e, 0x10, 0x02, 0x1a,
	    0x05, 0x01, 0, 0, 0, 0 };
	struct aap *a = &d->p;

	if (a->ch == NULL || !a->ready || a->tracking == on || !aap_tracks_head(d))
		return;
	a->tracking = on;
	a->cal = 0;
	a->posed = false;
	memset(a->calsum, 0, sizeof(a->calsum));
	a->yaw = a->pitch = 0;
	send(d, on ? start : stop, on ? (int)sizeof(start) : (int)sizeof(stop));
	audio_pose(d);
}
