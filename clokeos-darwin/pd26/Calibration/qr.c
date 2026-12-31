// qr.c: siehe qr.h, nach ISO/IEC 18004
#include "qr.h"

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

static const struct { uint8_t check, blocks, data; } sizes[7] = { { 0 }, { 10, 1, 16 }, { 16, 1, 28 }, { 26, 1, 44 }, { 18, 2, 32 }, { 24, 2, 43 }, { 16, 4, 27 } };

static uint8_t gf(uint8_t a, uint8_t b)                      // Produkt in GF(256) mit 0x11d
{
    int r = 0;

    for (int i = 7; i >= 0; i--)
        r = (r << 1 ^ (r >> 7) * 0x11d) ^ (b >> i & 1) * a;
    return (uint8_t)r;
}

static void check(const uint8_t *data, int n, uint8_t *out, int k)      // Reed-Solomon
{
    uint8_t g[32] = { 0 }, root = 1;

    g[k - 1] = 1;
    for (int i = 0; i < k; i++) {
        for (int j = 0; j < k; j++)
            g[j] = gf(g[j], root) ^ (j + 1 < k ? g[j + 1] : 0);
        root = gf(root, 2);
    }
    memset(out, 0, (size_t)k);
    for (int i = 0; i < n; i++) {
        uint8_t f = data[i] ^ out[0];

        memmove(out, out + 1, (size_t)k - 1);
        out[k - 1] = 0;
        for (int j = 0; j < k; j++)
            out[j] ^= gf(g[j], f);
    }
}

struct grid { int n; uint8_t *m; bool taken[QR_MOST * QR_MOST]; };

static void set(struct grid *g, int x, int y, bool dark)
{
    if (x < 0 || y < 0 || x >= g->n || y >= g->n)
        return;
    g->m[y * QR_MOST + x] = dark;
    g->taken[y * QR_MOST + x] = true;
}

static void format(struct grid *g, int mask)                 // Stufe M hat die Kennung 0
{
    int v = mask, r = mask, bits;

    for (int i = 0; i < 10; i++)
        r = r << 1 ^ (r >> 9) * 0x537;
    bits = (v << 10 | r) ^ 0x5412;
    for (int i = 0; i < 15; i++) {
        bool on = bits >> i & 1;

        if (i < 6)
            set(g, 8, i, on);
        else if (i < 8)
            set(g, 8, i + 1, on);
        else if (i == 8)
            set(g, 7, 8, on);
        else
            set(g, 14 - i, 8, on);
        if (i < 8)
            set(g, g->n - 1 - i, 8, on);
        else
            set(g, 8, g->n - 15 + i, on);
    }
    set(g, 8, g->n - 8, true);
}

static bool flips(int mask, int x, int y)
{
    switch (mask) {
    case 0: return (x + y) % 2 == 0;
    case 1: return y % 2 == 0;
    case 2: return x % 3 == 0;
    case 3: return (x + y) % 3 == 0;
    case 4: return (x / 3 + y / 2) % 2 == 0;
    case 5: return x * y % 2 + x * y % 3 == 0;
    case 6: return (x * y % 2 + x * y % 3) % 2 == 0;
    default: return ((x + y) % 2 + x * y % 3) % 2 == 0;
    }
}

static void mask_data(struct grid *g, int mask)
{
    for (int y = 0; y < g->n; y++)
        for (int x = 0; x < g->n; x++)
            if (!g->taken[y * QR_MOST + x])
                g->m[y * QR_MOST + x] ^= flips(mask, x, y);
}

static int penalty(const struct grid *g)
{
    int n = g->n, sum = 0, dark = 0;

    for (int way = 0; way < 2; way++)
        for (int y = 0; y < n; y++) {
            int run = 0, last = -1, bits = 0;

            for (int x = 0; x < n; x++) {
                int v = way ? g->m[x * QR_MOST + y] : g->m[y * QR_MOST + x];

                run = v == last ? run + 1 : 1;
                last = v;
                sum += run == 5 ? 3 : run > 5 ? 1 : 0;
                bits = (bits << 1 | v) & 0x7ff;
                if (x >= 10 && (bits == 0x05d || bits == 0x5d0))
                    sum += 40;
                dark += way == 0 && v;
            }
        }
    for (int y = 0; y + 1 < n; y++)
        for (int x = 0; x + 1 < n; x++) {
            const uint8_t *p = g->m + y * QR_MOST + x;

            sum += p[0] == p[1] && p[0] == p[QR_MOST] && p[0] == p[QR_MOST + 1] ? 3 : 0;
        }
    return sum + abs(dark * 20 - n * n * 10) / (n * n) * 10;
}

int qr_make(const char *text, uint8_t modules[QR_MOST * QR_MOST])
{
    struct grid g = { .m = modules };
    uint8_t data[4][64], extra[4][32], stream[200];
    size_t length = strlen(text);
    int version = 1, room, count = 0, best = 0, least = 1 << 30, bit = 0;

    while (version <= 6 && length + 2 > (size_t)sizes[version].blocks * sizes[version].data)
        version++;
    if (version > 6)
        return 0;
    room = sizes[version].blocks * sizes[version].data;

    // Kennung 0100, Länge, Bytes, Ende, dann abwechselnd 0xec und 0x11
    memset(stream, 0, sizeof(stream));
    stream[0] = (uint8_t)(0x40 | length >> 4);
    stream[1] = (uint8_t)(length << 4);
    for (size_t i = 0; i < length; i++) {
        stream[i + 1] |= (uint8_t)text[i] >> 4;
        stream[i + 2] = (uint8_t)((uint8_t)text[i] << 4);
    }
    for (int i = (int)length + 2, k = 0; i < room; i++, k++)
        stream[i] = k & 1 ? 0x11 : 0xec;
    for (int b = 0; b < sizes[version].blocks; b++) {
        memcpy(data[b], stream + b * sizes[version].data, sizes[version].data);
        check(data[b], sizes[version].data, extra[b], sizes[version].check);
    }
    for (int i = 0; i < sizes[version].data; i++)
        for (int b = 0; b < sizes[version].blocks; b++)
            stream[count++] = data[b][i];
    for (int i = 0; i < sizes[version].check; i++)
        for (int b = 0; b < sizes[version].blocks; b++)
            stream[count++] = extra[b][i];

    g.n = 17 + 4 * version;
    memset(modules, 0, QR_MOST * QR_MOST);
    memset(g.taken, 0, sizeof(g.taken));
    for (int i = 0; i < g.n; i++) {
        set(&g, i, 6, i % 2 == 0);
        set(&g, 6, i, i % 2 == 0);
    }
    for (int k = 0; k < 3; k++) {
        int cx = k == 1 ? g.n - 4 : 3, cy = k == 2 ? g.n - 4 : 3;

        for (int y = -4; y <= 4; y++)
            for (int x = -4; x <= 4; x++) {
                int ring = abs(x) > abs(y) ? abs(x) : abs(y);
                set(&g, cx + x, cy + y, ring != 2 && ring != 4);
            }
    }
    for (int y = -2; version > 1 && y <= 2; y++)
        for (int x = -2; x <= 2; x++)
            set(&g, g.n - 7 + x, g.n - 7 + y, (abs(x) > abs(y) ? abs(x) : abs(y)) != 1);
    format(&g, 0);

    for (int right = g.n - 1; right > 0; right -= 2) {       // im Zickzack von rechts unten
        if (right == 6)
            right = 5;
        for (int i = 0; i < g.n; i++)
            for (int j = 0; j < 2; j++) {
                int x = right - j, y = ((right + 1) & 2) == 0 ? g.n - 1 - i : i;

                if (g.taken[y * QR_MOST + x])
                    continue;
                modules[y * QR_MOST + x] = bit < count * 8 ? stream[bit / 8] >> (7 - bit % 8) & 1 : 0;
                bit++;
            }
    }
    for (int m = 0; m < 8; m++) {
        int p;

        mask_data(&g, m);
        format(&g, m);
        p = penalty(&g);
        if (p < least) {
            least = p;
            best = m;
        }
        mask_data(&g, m);
    }
    mask_data(&g, best);
    format(&g, best);
    return g.n;
}
