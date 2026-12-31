// clexif.c - ClokeOS: siehe clexif.h. Jeder Zugriff wird gegen die Größe des Blocks geprüft, die Dateien kommen von überall
#include "clexif.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

// ---- Zahlen im Block ----

static bool little(const cl_exif *e) { return e->size > 1 && e->data[0] == 'I'; }
static uint32_t get(const cl_exif *e, size_t at, int bytes)
{
	uint32_t v = 0;

	if (at > e->size || e->size - at < (size_t)bytes)
		return 0;
	for (int i = 0; i < bytes; i++)
		v |= (uint32_t)e->data[at + i] << 8 * (little(e) ? i : bytes - 1 - i);
	return v;
}
static void put(cl_exif *e, size_t at, int bytes, uint32_t v)
{
	if (at > e->size || e->size - at < (size_t)bytes)
		return;
	for (int i = 0; i < bytes; i++)
		e->data[at + i] = (uint8_t)(v >> 8 * (little(e) ? i : bytes - 1 - i));
}
static bool block(const uint8_t *d, size_t n) { return n > 8 && (!memcmp(d, "II*\0", 4) || !memcmp(d, "MM\0*", 4)); }

typedef struct { size_t at, value; int type; uint32_t count; } entry;
static const int sizes[] = { 0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4 };

static bool find_in(const cl_exif *e, uint32_t ifd, int tag, entry *o)
{
	int n = (int)get(e, ifd, 2);

	if (ifd < 8 || ifd >= e->size)
		return false;
	for (int i = 0; i < n; i++) {
		size_t at = (size_t)ifd + 2 + 12 * (size_t)i, all;

		if (at + 12 > e->size)
			return false;
		if ((int)get(e, at, 2) != tag)
			continue;
		o->at = at;
		o->type = (int)get(e, at + 2, 2);
		o->count = get(e, at + 4, 4);
		if (o->type < 1 || o->type > 13)
			return false;
		all = (size_t)o->count * (size_t)sizes[o->type];
		o->value = all <= 4 ? at + 8 : get(e, at + 8, 4);
		return o->value <= e->size && e->size - o->value >= all;
	}
	return false;
}
static bool find(const cl_exif *e, int tag, entry *o)
{
	uint32_t root = get(e, 4, 4);
	entry sub;

	if (tag >= 0x10000)
		return find_in(e, root, 0x8825, &sub) && find_in(e, get(e, sub.value, 4), tag - 0x10000, o);
	return find_in(e, root, tag, o) || (find_in(e, root, 0x8769, &sub) && find_in(e, get(e, sub.value, 4), tag, o));
}
bool cl_exif_text(const cl_exif *e, int tag, char *to, size_t room)
{
	entry o;
	size_t n = 0;

	if (!find(e, tag, &o) || (o.type != 2 && o.type != 7 && o.type != 13) || !room)
		return false;
	for (uint32_t i = 0; i < o.count && n + 1 < room && e->data[o.value + i]; i++)
		to[n++] = e->data[o.value + i] < 32 ? ' ' : (char)e->data[o.value + i];
	while (n && to[n - 1] == ' ')
		n--;
	to[n] = 0;
	return n > 0;
}
bool cl_exif_number(const cl_exif *e, int tag, int index, double *v)
{
	entry o;
	size_t at;

	if (!find(e, tag, &o) || index < 0 || (uint32_t)index >= o.count)
		return false;
	at = o.value + (size_t)index * (size_t)sizes[o.type];
	switch (o.type) {
	case 1: *v = get(e, at, 1); return true;
	case 3: *v = get(e, at, 2); return true;
	case 4: case 13: *v = get(e, at, 4); return true;
	case 9: *v = (int32_t)get(e, at, 4); return true;
	case 5: case 10: {
		uint32_t a = get(e, at, 4), b = get(e, at + 4, 4);

		if (!b)
			return false;
		*v = o.type == 5 ? (double)a / b : (double)(int32_t)a / (int32_t)b;
		return true;
	}
	default: return false;
	}
}
bool cl_exif_place(const cl_exif *e, double *lat, double *lon)
{
	double *to[2] = { lat, lon };

	for (int i = 0; i < 2; i++) {
		double d = 0, m = 0, s = 0;
		char side[4] = "";

		if (!cl_exif_number(e, 0x10002 + 2 * i, 0, &d))
			return false;
		cl_exif_number(e, 0x10002 + 2 * i, 1, &m);
		cl_exif_number(e, 0x10002 + 2 * i, 2, &s);
		cl_exif_text(e, 0x10001 + 2 * i, side, sizeof side);
		*to[i] = (d + m / 60 + s / 3600) * (side[0] == 'S' || side[0] == 'W' ? -1 : 1);
	}
	return *lat != 0 || *lon != 0;
}
int cl_exif_orientation(const cl_exif *e)
{
	double v;

	return e->data && cl_exif_number(e, 0x112, 0, &v) && v >= 1 && v <= 8 ? (int)v : 1;
}
void cl_exif_refit(cl_exif *e, int w, int h)
{
	uint32_t root = get(e, 4, 4), next;
	static const int size[2] = { 0xa002, 0xa003 };
	entry o, n;

	if (find_in(e, root, 0x112, &o) && o.type == 3)
		put(e, o.value, 2, 1);
	for (int i = 0; i < 2; i++)
		if (find(e, size[i], &o))
			put(e, o.value, sizes[o.type] == 2 ? 2 : 4, (uint32_t)(i ? h : w));
	// das Vorschaubildchen steht im zweiten Verzeichnis
	size_t link = (size_t)root + 2 + 12 * (size_t)get(e, root, 2);
	next = get(e, link, 4);
	if (next && find_in(e, next, 0x201, &o) && find_in(e, next, 0x202, &n)) {
		size_t at = get(e, o.value, 4), len = get(e, n.value, n.type == 3 ? 2 : 4);

		if (at >= 8 && at < e->size) {
			if (len >= e->size - at) {
				len = e->size - at;
				e->size = at;           // steht am Ende: ganz weg
			} else
				memset(e->data + at, 0, len);
		}
	}
	if (next)
		put(e, link, 4, 0);
}

// ---- wo der Block in den Dateien steckt ----

static bool take(cl_exif *e, const uint8_t *d, size_t n)
{
	if (n > 6 && !memcmp(d, "Exif\0\0", 6))
		d += 6, n -= 6;
	if (!block(d, n) || n > 64 << 20)
		return false;
	e->data = malloc(n);
	if (!e->data)
		return false;
	memcpy(e->data, d, n);
	e->size = n;
	return true;
}
static uint64_t be(const uint8_t *p, int bytes)
{
	uint64_t v = 0;

	while (bytes--)
		v = v << 8 | *p++;
	return v;
}
// eine Kiste (Box) mit diesem Namen in [d, d + n); ohne ihren Kopf
static const uint8_t *box(const uint8_t *d, size_t n, const char *name, size_t *size)
{
	while (n >= 8) {
		uint64_t s = be(d, 4), head = 8;

		if (s == 1) {
			if (n < 16)
				return NULL;
			s = be(d + 8, 8);
			head = 16;
		} else if (s == 0)
			s = n;
		if (s < head || s > n)
			return NULL;
		if (!memcmp(d + 4, name, 4)) {
			*size = (size_t)(s - head);
			return d + head;
		}
		d += s;
		n -= (size_t)s;
	}
	return NULL;
}
static bool heif(cl_exif *e, const uint8_t *d, size_t n)
{
	size_t m, k, l, in;
	const uint8_t *meta = box(d, n, "meta", &m), *info, *loc, *idat, *p, *end;
	uint32_t id = 0, items;

	if (!meta || m < 4 || !(info = box(meta + 4, m - 4, "iinf", &k)) || !(loc = box(meta + 4, m - 4, "iloc", &l)) || k < 8 || l < 8)
		return false;
	idat = box(meta + 4, m - 4, "idat", &in);
	p = info + (info[0] ? 8 : 6);
	end = info + k;
	while (p < end && !id) {                // welcher Eintrag sind die Aufnahmedaten?
		size_t s = 0;
		const uint8_t *one = end - p >= 8 ? box(p, (size_t)(end - p), "infe", &s) : NULL;

		if (!one || s < 12)
			return false;
		if (one[0] == 2 && !memcmp(one + 8, "Exif", 4))
			id = (uint32_t)be(one + 4, 2);
		else if (one[0] >= 3 && s >= 14 && !memcmp(one + 10, "Exif", 4))
			id = (uint32_t)be(one + 4, 4);
		p = one + s;
	}
	int v = loc[0], os = loc[4] >> 4, ls = loc[4] & 15, bs = loc[5] >> 4, is = v ? loc[5] & 15 : 0;
	if (!id || v > 2)
		return false;
	p = loc + 6;
	end = loc + l;
	if (end - p < 4)
		return false;
	items = (uint32_t)be(p, v < 2 ? 2 : 4);
	p += v < 2 ? 2 : 4;
	while (items--) {
		int way = 0;
		uint64_t base, off = 0, len = 0;

		if (end - p < 16 + bs)
			break;
		uint32_t it = (uint32_t)be(p, v < 2 ? 2 : 4);
		p += v < 2 ? 2 : 4;
		if (v) {
			way = p[1] & 15;
			p += 2;
		}
		p += 2;
		base = be(p, bs);
		p += bs;
		int parts = (int)be(p, 2);
		p += 2;
		for (int i = 0; i < parts; i++) {
			if (end - p < is + os + ls)
				return false;
			p += is;
			if (!i)
				off = be(p, os), len = be(p + os, ls);
			p += os + ls;
		}
		if (it != id)
			continue;
		const uint8_t *from = way == 1 ? idat : d;
		size_t room = way == 1 ? (idat ? in : 0) : n;
		off += base;
		if (way > 1 || !from || off > room || len > room - off || len < 12)
			return false;
		from += off;
		uint64_t skip = be(from, 4);
		return skip <= len - 4 && take(e, from + 4 + skip, (size_t)(len - 4 - skip));
	}
	return false;
}
bool cl_exif_read(const char *path, cl_exif *e)
{
	int f = open(path, O_RDONLY | O_CLOEXEC);
	struct stat st;
	bool ok = false;

	*e = (cl_exif){ 0 };
	if (f < 0)
		return false;
	if (fstat(f, &st) || !S_ISREG(st.st_mode) || st.st_size < 32) {
		close(f);
		return false;
	}
	size_t n = (size_t)st.st_size, at;
	const uint8_t *d = mmap(NULL, n, PROT_READ, MAP_PRIVATE, f, 0);
	close(f);
	if (d == MAP_FAILED)
		return false;
	if (d[0] == 0xff && d[1] == 0xd8) {
		for (at = 2; at + 4 <= n && d[at] == 0xff && d[at + 1] != 0xda;) {
			size_t len = (size_t)be(d + at + 2, 2);

			if (d[at + 1] == 0xff) {
				at++;
				continue;
			}
			if (len < 2 || at + 2 + len > n)
				break;
			if (d[at + 1] == 0xe1 && len > 8 && !memcmp(d + at + 4, "Exif\0\0", 6) && (ok = take(e, d + at + 4, len - 2)))
				break;
			at += 2 + len;
		}
	} else if (!memcmp(d, "\x89PNG\r\n\x1a\n", 8)) {
		for (at = 8; at + 12 <= n;) {
			size_t len = (size_t)be(d + at, 4);

			if (len > n - at - 12)
				break;
			if (!memcmp(d + at + 4, "eXIf", 4) && (ok = take(e, d + at + 8, len)))
				break;
			at += 12 + len;
		}
	} else if (!memcmp(d, "RIFF", 4) && !memcmp(d + 8, "WEBP", 4)) {
		for (at = 12; at + 8 <= n;) {
			size_t len = d[at + 4] | (size_t)d[at + 5] << 8 | (size_t)d[at + 6] << 16 | (size_t)d[at + 7] << 24;

			if (len > n - at - 8)
				break;
			if (!memcmp(d + at, "EXIF", 4) && (ok = take(e, d + at + 8, len)))
				break;
			at += 8 + len + (len & 1);
		}
	} else if (!memcmp(d + 4, "ftyp", 4))
		ok = heif(e, d, n);
	else
		ok = take(e, d, n);             // TIFF und viele Rohbilder sind selbst so ein Block
	munmap((void *)(uintptr_t)d, n);
	return ok;
}

// ---- JPEG drehen, ohne es neu zu packen ----

bool cl_exif_turned(const char *from, const char *to, int orientation)
{
	static const uint8_t fresh[] = { 0xff, 0xe1, 0, 34, 'E', 'x', 'i', 'f', 0, 0, 'I', 'I', '*', 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0 };
	FILE *in = fopen(from, "rb"), *out = NULL;
	uint8_t *d = NULL;
	size_t n = 0, at, tag = 0;
	bool has = false, ok = false;

	if (!in)
		return false;
	if (!fseeko(in, 0, SEEK_END) && (n = (size_t)ftello(in)) > 4 && n < (size_t)1 << 30 && !fseeko(in, 0, SEEK_SET) && (d = malloc(n)) && fread(d, 1, n, in) != n)
		n = 0;
	fclose(in);
	if (!d || n < 4 || d[0] != 0xff || d[1] != 0xd8) {
		free(d);
		return false;
	}
	for (at = 2; at + 4 <= n && d[at] == 0xff && d[at + 1] != 0xda && !has;) {
		size_t len = (size_t)be(d + at + 2, 2);

		if (d[at + 1] == 0xff) {
			at++;
			continue;
		}
		if (len < 2 || at + 2 + len > n)
			break;
		if (d[at + 1] == 0xe1 && len > 8 && !memcmp(d + at + 4, "Exif\0\0", 6)) {
			cl_exif e = { d + at + 10, len - 8 };
			entry o;

			has = true;
			if (block(e.data, e.size) && find_in(&e, get(&e, 4, 4), 0x112, &o) && o.type == 3) {
				put(&e, o.value, 2, (uint32_t)orientation);
				tag = 1;
			}
		}
		at += 2 + len;
	}
	if ((!has || tag) && (out = fopen(to, "wb"))) {
		// ein JFIF-Kopf muss vorn bleiben, die Aufnahmedaten kommen dahinter
		size_t head = !has && n > 6 && d[2] == 0xff && d[3] == 0xe0 ? 4 + (size_t)be(d + 4, 2) : 2;

		ok = head < n && fwrite(d, 1, head, out) == head;
		if (ok && !has) {
			uint8_t f[sizeof fresh];

			memcpy(f, fresh, sizeof f);
			f[28] = (uint8_t)orientation;
			ok = fwrite(f, 1, sizeof f, out) == sizeof f;
		}
		ok = ok && fwrite(d + head, 1, n - head, out) == n - head;
		ok = !fclose(out) && ok;
		if (!ok)
			unlink(to);
	}
	free(d);
	return ok;
}
