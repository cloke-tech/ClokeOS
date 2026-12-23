// cloke-unzstd - entpackt Zstandard (RFC 8878) von der Standardeingabe zur Standardausgabe
//
// NVIDIAs Installationsdatei enthält ein mit Zstandard gepacktes Archiv, und PureDarwin 26.5 bringt kein Programm dafür mit. Hier steht
// deshalb nur das Entpacken: Rahmen hintereinander, übersprungene Rahmen, alle Blockarten, Prüfsumme. Keine Wörterbücher, Fenster bis
// 1 GB. Jede Tabelle und jede Kopie prüft ihre Grenzen; eine kaputte Datei endet mit einer Meldung und Rückgabewert 1.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BLOCK_MAX (128 * 1024)
#define PAD       16                 // Polster um die Eingabe, damit 8 Bytes am Stück gelesen werden können
#define WINDOW_MAX (1024ull * 1024 * 1024)

static _Noreturn void
fail(const char *why)
{
	fprintf(stderr, "cloke-unzstd: %s\n", why);
	exit(1);
}

#define CHECK(c, why) do { if (!(c)) fail(why); } while (0)

static inline uint64_t
le(const uint8_t *p, int n)
{
	uint64_t v = 0;

	for (int i = 0; i < n; i++)
		v |= (uint64_t)p[i] << (8 * i);
	return v;
}

static inline uint64_t
load64(const uint8_t *p)
{
	uint64_t v;

	memcpy(&v, p, 8);   // x86_64 und arm64 lesen beide little-endian
	return v;
}

static inline int
high_bit(uint32_t v)
{
	return 31 - __builtin_clz(v);
}

// ---- Prüfsumme XXH64 ----

#define P1 0x9E3779B185EBCA87ull
#define P2 0xC2B2AE3D27D4EB4Full
#define P3 0x165667B19E3779F9ull
#define P4 0x85EBCA77C2B2AE63ull
#define P5 0x27D4EB2F165667C5ull
#define ROTL(v, n) (((v) << (n)) | ((v) >> (64 - (n))))

struct xxh {
	uint64_t v[4], total;
	uint8_t rest[32];
	size_t fill;
};

static inline uint64_t
xxh_round(uint64_t acc, uint64_t in)
{
	acc += in * P2;
	return ROTL(acc, 31) * P1;
}

static void
xxh_start(struct xxh *x)
{
	*x = (struct xxh){ .v = { P1 + P2, P2, 0, 0 - P1 } };
}

static void
xxh_add(struct xxh *x, const uint8_t *p, size_t n)
{
	x->total += n;
	if (x->fill) {
		size_t take = 32 - x->fill < n ? 32 - x->fill : n;

		memcpy(x->rest + x->fill, p, take);
		x->fill += take, p += take, n -= take;
		if (x->fill < 32)
			return;
		for (int i = 0; i < 4; i++)
			x->v[i] = xxh_round(x->v[i], load64(x->rest + 8 * i));
		x->fill = 0;
	}
	for (; n >= 32; p += 32, n -= 32) {
		for (int i = 0; i < 4; i++)
			x->v[i] = xxh_round(x->v[i], load64(p + 8 * i));
	}
	memcpy(x->rest, p, n);
	x->fill = n;
}

static uint64_t
xxh_end(const struct xxh *x)
{
	const uint8_t *p = x->rest;
	size_t n = x->fill;
	uint64_t h;

	if (x->total >= 32) {
		h = ROTL(x->v[0], 1) + ROTL(x->v[1], 7) + ROTL(x->v[2], 12) + ROTL(x->v[3], 18);
		for (int i = 0; i < 4; i++)
			h = (h ^ xxh_round(0, x->v[i])) * P1 + P4;
	} else {
		h = P5;
	}
	h += x->total;
	for (; n >= 8; p += 8, n -= 8)
		h = ROTL(h ^ xxh_round(0, load64(p)), 27) * P1 + P4;
	if (n >= 4)
		h = ROTL(h ^ (le(p, 4) * P1), 23) * P2 + P3, p += 4, n -= 4;
	for (; n > 0; p++, n--)
		h = ROTL(h ^ (*p * P5), 11) * P1;
	h ^= h >> 33, h *= P2, h ^= h >> 29, h *= P3;
	return h ^ (h >> 32);
}

// ---- Bitstrom, der von hinten gelesen wird ----

struct bits {
	const uint8_t *start;
	int64_t left;       // noch ungelesene Bits, wird bei Überlauf negativ
};

static void
bits_open(struct bits *b, const uint8_t *p, size_t n)
{
	CHECK(n > 0 && p[n - 1] != 0, "a bit stream has no end mark");
	b->start = p;
	b->left = (int64_t)n * 8 - 8 + high_bit(p[n - 1]);
}

// die nächsten n Bits (höchstens 56), am Ende des Stroms mit Nullen aufgefüllt
static inline uint64_t
bits_peek(const struct bits *b, int n)
{
	int64_t low = b->left - n;

	if (n == 0 || b->left <= 0)
		return 0;
	if (low < 0)
		return (load64(b->start) & ((1ull << b->left) - 1)) << -low;
	return (load64(b->start + (low >> 3)) >> (low & 7)) & ((1ull << n) - 1);
}

static inline uint64_t
bits_read(struct bits *b, int n)
{
	uint64_t v = bits_peek(b, n);

	b->left -= n;
	return v;
}

// ---- FSE ----

struct fse_entry {
	uint8_t symbol, bits;
	uint16_t base;
};

struct fse {
	struct fse_entry *t;
	int log;            // -1: noch keine Tabelle
};

static void
fse_build(struct fse *f, const int16_t *norm, int symbols, int log)
{
	uint16_t next[256] = { 0 };
	int size = 1 << log, high = size, step = (size >> 1) + (size >> 3) + 3, pos = 0;

	for (int s = 0; s < symbols; s++) {
		if (norm[s] == -1) {
			f->t[--high].symbol = (uint8_t)s;
			next[s] = 1;
		}
	}
	for (int s = 0; s < symbols; s++) {
		if (norm[s] <= 0)
			continue;
		next[s] = (uint16_t)norm[s];
		for (int i = 0; i < norm[s]; i++) {
			f->t[pos].symbol = (uint8_t)s;
			do {
				pos = (pos + step) & (size - 1);
			} while (pos >= high);
		}
	}
	CHECK(pos == 0, "an FSE table does not add up");
	for (int i = 0; i < size; i++) {
		uint32_t n = next[f->t[i].symbol]++;

		f->t[i].bits = (uint8_t)(log - high_bit(n));
		f->t[i].base = (uint16_t)((n << f->t[i].bits) - (uint32_t)size);
	}
	f->log = log;
}

// die Beschreibung einer Tabelle, vorwärts gelesen; gibt die verbrauchten Bytes zurück
static size_t
fse_read(struct fse *f, const uint8_t *p, size_t n, int max_log, int max_symbols)
{
	int16_t norm[256];
	uint64_t at = 4;
	int log, remaining, symbols = 0;

	CHECK(n > 0, "an FSE table is missing");
	log = (p[0] & 15) + 5;
	CHECK(log <= max_log, "an FSE table is too precise");
	remaining = 1 << log;
#define FORWARD(count) (uint32_t)((load64(p + (at >> 3)) >> (at & 7)) & ((1u << (count)) - 1))
	while (remaining > 0) {
		int want = high_bit((uint32_t)remaining + 1) + 1, value;
		uint32_t v, low, limit;

		CHECK(symbols < max_symbols && at <= n * 8, "an FSE table runs on");
		v = FORWARD(want);
		low = v & ((1u << (want - 1)) - 1);
		limit = (1u << want) - 1 - ((uint32_t)remaining + 1);
		if (low < limit) {
			at += (uint64_t)want - 1;
			v = low;
		} else {
			at += (uint64_t)want;
			if (v >= 1u << (want - 1))
				v -= limit;
		}
		value = (int)v - 1;
		remaining -= value < 0 ? -value : value;
		norm[symbols++] = (int16_t)value;
		if (value == 0) {
			uint32_t zeros;

			do {
				CHECK(at <= n * 8, "an FSE table runs on");
				zeros = FORWARD(2);
				at += 2;
				CHECK(symbols + (int)zeros <= max_symbols, "an FSE table has too many symbols");
				for (uint32_t i = 0; i < zeros; i++)
					norm[symbols++] = 0;
			} while (zeros == 3);
		}
	}
#undef FORWARD
	CHECK(remaining == 0 && (at + 7) / 8 <= n, "an FSE table does not add up");
	fse_build(f, norm, symbols, log);
	return (size_t)((at + 7) / 8);
}

// ---- Huffman ----

#define HUF_LOG 11

static struct {
	uint8_t symbol[1 << HUF_LOG], bits[1 << HUF_LOG];
	int log;            // 0: noch kein Baum
} huf;

static size_t
huf_read_tree(const uint8_t *p, size_t n)
{
	uint8_t weights[256];
	int count = 0, log, at = 0;
	uint32_t sum = 0, left;
	size_t used;

	CHECK(n > 0, "a Huffman tree is missing");
	if (p[0] >= 128) {
		count = p[0] - 127;
		used = 1 + (size_t)(count + 1) / 2;
		CHECK(used <= n, "a Huffman tree is cut off");
		for (int i = 0; i < count; i++)
			weights[i] = i & 1 ? p[1 + i / 2] & 15 : p[1 + i / 2] >> 4;
	} else {
		static struct fse_entry entries[64];
		struct fse f = { entries, -1 };
		struct bits b;
		uint32_t s1, s2;
		size_t head;

		used = 1 + (size_t)p[0];
		CHECK(used <= n && p[0] > 0, "a Huffman tree is cut off");
		head = fse_read(&f, p + 1, p[0], 6, 13);
		CHECK(head < p[0], "a Huffman tree is cut off");
		bits_open(&b, p + 1 + head, p[0] - head);
		s1 = (uint32_t)bits_read(&b, f.log);
		s2 = (uint32_t)bits_read(&b, f.log);
		CHECK(b.left >= 0, "a Huffman tree is cut off");
		// zwei Zustände abwechselnd; reicht der Strom für den nächsten Schritt nicht mehr, folgt nur noch der andere Zustand
		for (;;) {
			CHECK(count < 254, "a Huffman tree has too many symbols");
			weights[count++] = entries[s1].symbol;
			if (b.left < entries[s1].bits) {
				weights[count++] = entries[s2].symbol;
				break;
			}
			s1 = entries[s1].base + (uint32_t)bits_read(&b, entries[s1].bits);
			CHECK(count < 254, "a Huffman tree has too many symbols");
			weights[count++] = entries[s2].symbol;
			if (b.left < entries[s2].bits) {
				weights[count++] = entries[s1].symbol;
				break;
			}
			s2 = entries[s2].base + (uint32_t)bits_read(&b, entries[s2].bits);
		}
	}
	for (int i = 0; i < count; i++) {
		CHECK(weights[i] <= HUF_LOG + 1, "a Huffman weight is too large");
		sum += weights[i] ? 1u << (weights[i] - 1) : 0;
	}
	CHECK(sum > 0, "a Huffman tree is empty");
	log = high_bit(sum) + 1;
	left = (1u << log) - sum;
	CHECK(log <= HUF_LOG && (left & (left - 1)) == 0, "a Huffman tree does not add up");
	weights[count++] = (uint8_t)(high_bit(left) + 1);
	for (int w = 1; w <= log; w++) {
		for (int s = 0; s < count; s++) {
			if (weights[s] != w)
				continue;
			memset(huf.symbol + at, s, (size_t)1 << (w - 1));
			memset(huf.bits + at, log + 1 - w, (size_t)1 << (w - 1));
			at += 1 << (w - 1);
		}
	}
	CHECK(at == 1 << log, "a Huffman tree does not add up");
	huf.log = log;
	return used;
}

static void
huf_stream(uint8_t *out, size_t out_n, const uint8_t *p, size_t n)
{
	struct bits b;

	bits_open(&b, p, n);
	for (size_t i = 0; i < out_n; i++) {
		uint32_t v = (uint32_t)bits_peek(&b, huf.log);

		out[i] = huf.symbol[v];
		b.left -= huf.bits[v];
	}
	CHECK(b.left == 0, "a literal stream does not end where it should");
}

// ---- Blöcke ----

static uint8_t in_store[BLOCK_MAX + 2 * PAD], *const in = in_store + PAD;
static uint8_t literals[BLOCK_MAX + PAD];

static uint8_t *window;             // die letzten Ausgaben, dahinter Platz für neue
static size_t window_size, window_room, window_fill, window_out;
static uint64_t produced;           // Bytes dieses Rahmens
static struct xxh sum;

static struct fse_entry ll_entries[512], of_entries[256], ml_entries[512];
static struct fse ll = { ll_entries, -1 }, of = { of_entries, -1 }, ml = { ml_entries, -1 };
static uint64_t rep[3];

static const int16_t ll_default[36] = { 4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1,
	-1, -1, -1, -1 };
static const int16_t ml_default[53] = { 1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1 };
static const int16_t of_default[29] = { 1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1 };
static const uint32_t ll_base[36] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128,
	256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536 };
static const uint8_t ll_bits[36] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13,
	14, 15, 16 };
static const uint32_t ml_base[53] = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29,
	30, 31, 32, 33, 34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051, 4099, 8195, 16387, 32771, 65539 };
static const uint8_t ml_bits[53] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1,
	1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };

static void
window_write(void)
{
	size_t n = window_fill - window_out;

	if (n == 0)
		return;
	xxh_add(&sum, window + window_out, n);
	CHECK(fwrite(window + window_out, 1, n, stdout) == n, "cannot write");
	window_out = window_fill;
}

// Platz für einen Block: die alten Ausgaben über das Fenster hinaus fallen weg
static void
window_prepare(void)
{
	if (window_fill + BLOCK_MAX <= window_room)
		return;
	window_write();
	memmove(window, window + window_fill - window_size, window_size);
	window_fill = window_out = window_size;
}

static size_t
read_table(struct fse *f, int mode, const uint8_t *p, size_t n, const int16_t *norm, int norm_n, int norm_log, int max_log, int symbols)
{
	switch (mode) {
	case 0:
		fse_build(f, norm, norm_n, norm_log);
		return 0;
	case 1:
		CHECK(n > 0 && p[0] < symbols, "a sequence code is out of range");
		f->t[0] = (struct fse_entry){ p[0], 0, 0 };
		f->log = 0;
		return 1;
	case 2:
		return fse_read(f, p, n, max_log, symbols);
	default:
		CHECK(f->log >= 0, "a table is repeated that never was");
		return 0;
	}
}

static size_t
read_literals(const uint8_t *p, size_t n, size_t *literal_n)
{
	int type, format, streams = 4;
	size_t head, size, packed, tree = 0;

	CHECK(n > 0, "a block is empty");
	type = p[0] & 3, format = p[0] >> 2 & 3;
	if (type < 2) {
		head = format == 1 ? 2 : format == 3 ? 3 : 1;
		CHECK(head <= n, "a block is cut off");
		size = (size_t)(le(p, (int)head) >> (head == 1 ? 3 : 4));
		CHECK(size <= BLOCK_MAX, "a block has too many literals");
		*literal_n = size;
		if (type == 1) {
			CHECK(head + 1 <= n, "a block is cut off");
			memset(literals, p[head], size);
			return head + 1;
		}
		CHECK(head + size <= n, "a block is cut off");
		memcpy(literals, p + head, size);
		return head + size;
	}
	head = format < 2 ? 3 : (size_t)format + 2;
	streams = format == 0 ? 1 : 4;
	CHECK(head <= n, "a block is cut off");
	int width = format < 2 ? 10 : format == 2 ? 14 : 18;
	uint64_t v = le(p, (int)head) >> 4;
	size = (size_t)(v & ((1u << width) - 1));
	packed = (size_t)(v >> width & ((1u << width) - 1));
	CHECK(size <= BLOCK_MAX && head + packed <= n, "a block is cut off");
	*literal_n = size;
	p += head;
	if (type == 2)
		tree = huf_read_tree(p, packed);
	CHECK(huf.log > 0, "a Huffman tree is repeated that never was");
	p += tree;
	size_t rest = packed - tree;
	if (streams == 1) {
		huf_stream(literals, size, p, rest);
	} else {
		size_t a, b, c, part = (size + 3) / 4;

		CHECK(rest >= 6 && size >= 6, "a block is cut off");
		a = (size_t)le(p, 2), b = (size_t)le(p + 2, 2), c = (size_t)le(p + 4, 2);
		CHECK(6 + a + b + c < rest && part * 3 <= size, "a block is cut off");
		p += 6, rest -= 6;
		huf_stream(literals, part, p, a);
		huf_stream(literals + part, part, p + a, b);
		huf_stream(literals + 2 * part, part, p + a + b, c);
		huf_stream(literals + 3 * part, size - 3 * part, p + a + b + c, rest - a - b - c);
	}
	return head + packed;
}

static inline void
copy_match(uint8_t *to, size_t offset, size_t n)
{
	const uint8_t *from = to - offset;

	if (offset >= n) {
		memcpy(to, from, n);
	} else if (offset >= 8) {
		for (; n >= 8; n -= 8, to += 8, from += 8)
			memcpy(to, from, 8);
		while (n--)
			*to++ = *from++;
	} else {
		while (n--)
			*to++ = *from++;
	}
}

static void
compressed_block(const uint8_t *p, size_t n)
{
	size_t literal_n, literal_at = 0, used = read_literals(p, n, &literal_n), start = window_fill;
	uint32_t count, sl, so, sm;
	struct bits b;

	p += used, n -= used;
	CHECK(n > 0, "a block has no sequences section");
	count = p[0], used = 1;
	if (count >= 128) {
		CHECK(n >= (count == 255 ? 3u : 2u), "a block is cut off");
		if (count == 255)
			count = p[1] + (uint32_t)(p[2] << 8) + 0x7F00, used = 3;
		else
			count = ((count - 128) << 8) + p[1], used = 2;
	}
	p += used, n -= used;
	if (count > 0) {
		int modes;

		CHECK(n > 0 && (p[0] & 3) == 0, "a block has an unknown table mode");
		modes = *p++, n--;
		used = read_table(&ll, modes >> 6 & 3, p, n, ll_default, 36, 6, 9, 36), p += used, n -= used;
		used = read_table(&of, modes >> 4 & 3, p, n, of_default, 29, 5, 8, 32), p += used, n -= used;
		used = read_table(&ml, modes >> 2 & 3, p, n, ml_default, 53, 6, 9, 53), p += used, n -= used;
		bits_open(&b, p, n);
		sl = (uint32_t)bits_read(&b, ll.log);
		so = (uint32_t)bits_read(&b, of.log);
		sm = (uint32_t)bits_read(&b, ml.log);
		for (uint32_t i = 0; i < count; i++) {
			int oc = of.t[so].symbol, lc = ll.t[sl].symbol, mc = ml.t[sm].symbol;
			uint64_t value = (1ull << oc) + bits_read(&b, oc), offset;
			size_t match = ml_base[mc] + (size_t)bits_read(&b, ml_bits[mc]);
			size_t lits = ll_base[lc] + (size_t)bits_read(&b, ll_bits[lc]);

			if (value > 3) {
				offset = value - 3;
				rep[2] = rep[1], rep[1] = rep[0], rep[0] = offset;
			} else {
				int which = (int)value - 1 + (lits == 0);

				offset = which == 3 ? rep[0] - 1 : rep[which];
				if (which > 0) {
					if (which > 1)
						rep[2] = rep[1];
					rep[1] = rep[0], rep[0] = offset;
				}
			}
			if (i + 1 < count) {
				sl = ll.t[sl].base + (uint32_t)bits_read(&b, ll.t[sl].bits);
				sm = ml.t[sm].base + (uint32_t)bits_read(&b, ml.t[sm].bits);
				so = of.t[so].base + (uint32_t)bits_read(&b, of.t[so].bits);
			}
			CHECK(b.left >= 0, "a block's sequences are cut off");
			CHECK(lits <= literal_n - literal_at && window_fill - start + lits + match <= BLOCK_MAX, "a block grows too large");
			memcpy(window + window_fill, literals + literal_at, lits);
			literal_at += lits, window_fill += lits;
			CHECK(offset > 0 && offset <= window_size && offset <= produced + (window_fill - start), "a match reaches too far back");
			copy_match(window + window_fill, (size_t)offset, match);
			window_fill += match;
		}
		CHECK(b.left == 0, "a block's sequences do not end where they should");
	} else {
		CHECK(n == 0, "a block has bytes left over");
	}
	CHECK(window_fill - start + (literal_n - literal_at) <= BLOCK_MAX, "a block grows too large");
	memcpy(window + window_fill, literals + literal_at, literal_n - literal_at);
	window_fill += literal_n - literal_at;
	produced += window_fill - start;
}

static void
need(void *p, size_t n)
{
	CHECK(fread(p, 1, n, stdin) == n, "the file ends too early");
}

static void
frame(void)
{
	uint8_t head[16];
	uint64_t size = 0, content = 0;
	int flags, fcs, dict;

	need(head, 1);
	flags = head[0];
	CHECK((flags & 8) == 0, "an unknown kind of frame");
	fcs = flags >> 6 ? 1 << (flags >> 6) : flags & 32 ? 1 : 0;
	dict = (flags & 3) == 3 ? 4 : flags & 3;
	if (!(flags & 32)) {
		need(head, 1);
		size = 1ull << (10 + (head[0] >> 3));
		size += size / 8 * (head[0] & 7);
	}
	need(head, (size_t)(dict + fcs));
	CHECK(le(head, dict) == 0, "needs a dictionary");
	content = le(head + dict, fcs) + (fcs == 2 ? 256 : 0);
	if (flags & 32)
		size = content;
	CHECK(size <= WINDOW_MAX, "needs a window over 1 GB");
	if (size < 1024)
		size = 1024;

	// neben dem Fenster Platz für viele Blöcke, damit selten umkopiert wird
	size_t room = (size_t)size + ((size_t)size / 2 > 4u << 20 ? (size_t)size / 2 : 4u << 20) + BLOCK_MAX;
	if (room > window_room) {
		free(window);
		window = malloc(room);
		CHECK(window != NULL, "not enough memory");
		window_room = room;
	}
	window_size = (size_t)size, window_fill = window_out = 0, produced = 0;
	rep[0] = 1, rep[1] = 4, rep[2] = 8;
	ll.log = of.log = ml.log = -1, huf.log = 0;
	xxh_start(&sum);

	for (bool last = false; !last;) {
		size_t n;

		need(head, 3);
		n = (size_t)le(head, 3);
		last = n & 1;
		int type = n >> 1 & 3;
		n >>= 3;
		CHECK(type != 3 && n <= BLOCK_MAX, "an unknown kind of block");
		window_prepare();
		if (type == 0) {
			need(window + window_fill, n);
			window_fill += n, produced += n;
		} else if (type == 1) {
			need(head, 1);
			memset(window + window_fill, head[0], n);
			window_fill += n, produced += n;
		} else {
			need(in, n);
			memset(in + n, 0, PAD);
			compressed_block(in, n);
		}
	}
	window_write();
	CHECK(fcs == 0 || produced == content, "the content has the wrong length");
	if (flags & 4) {
		need(head, 4);
		CHECK((uint32_t)le(head, 4) == (uint32_t)xxh_end(&sum), "the checksum does not match");
	}
}

int
main(void)
{
	static char out_buffer[1 << 16];
	uint8_t magic[4];
	size_t n;
	bool any = false;

	setvbuf(stdout, out_buffer, _IOFBF, sizeof(out_buffer));
	while ((n = fread(magic, 1, 4, stdin)) == 4) {
		uint32_t m = (uint32_t)le(magic, 4);

		if ((m & 0xfffffff0u) == 0x184D2A50u) {
			uint8_t skip[4096];

			need(magic, 4);
			for (uint64_t left = le(magic, 4); left > 0;) {
				size_t take = left < sizeof(skip) ? (size_t)left : sizeof(skip);

				need(skip, take);
				left -= take;
			}
			continue;
		}
		CHECK(m == 0xFD2FB528u, any ? "bytes follow the last frame" : "this is not Zstandard");
		frame();
		any = true;
	}
	CHECK(n == 0 && any, any ? "bytes follow the last frame" : "this is not Zstandard");
	CHECK(fflush(stdout) == 0, "cannot write");
	return 0;
}
