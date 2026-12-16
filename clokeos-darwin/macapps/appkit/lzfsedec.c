/* Entpacker für lzfse und lzvn, wie sie Apples Asset-Kataloge (Assets.car) benutzen.
 *
 * PureDarwin hat weder libcompression noch liblzfse. Das Format ist offen dokumentiert durch Apples
 * Referenz github.com/lzfse/lzfse (BSD-3); dies ist eine eigene, kleine Umsetzung nur zum Entpacken,
 * geprüft gegen libcompression auf dem Mac (macapps/cartest.m).
 *
 * Ein lzfse-Strom besteht aus Blöcken mit 4-Byte-Kennung:
 *   "bvx-"  unkomprimiert: n_raw, Daten
 *   "bvxn"  lzvn: n_raw, n_payload, Daten (kleine Eingaben unter 4 KB)
 *   "bvx2"  lzfse mit gepackten Häufigkeitstabellen (alles, was Apples Kodierer schreibt)
 *   "bvx$"  Ende
 * "bvx1" (Tabellen ungepackt) schreibt kein Kodierer; der Block wird als Fehler gemeldet.
 *
 * lzfse-Block: Literale (4 verschränkte FSE-Ströme) und L/M/D-Tripel (Literallänge, Treffer-
 * länge, Abstand; ein FSE-Strom), beide Ströme werden vom Ende her rückwärts gelesen. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "carreader.h"

#define L_SYMBOLS 20
#define M_SYMBOLS 20
#define D_SYMBOLS 64
#define LIT_SYMBOLS 256
#define L_STATES 64
#define M_STATES 64
#define D_STATES 256
#define LIT_STATES 1024
#define MATCHES_PER_BLOCK 10000
#define LITERALS_PER_BLOCK (4 * MATCHES_PER_BLOCK)

static const uint8_t l_extra[L_SYMBOLS] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 5, 8};
static const int32_t l_base[L_SYMBOLS] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 20, 28, 60};
static const uint8_t m_extra[M_SYMBOLS] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 5, 8, 11};
static const int32_t m_base[M_SYMBOLS] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 24, 56, 312};

static const uint8_t d_extra[D_SYMBOLS] = {
    0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6, 7, 7, 7, 7,
    8, 8, 8, 8, 9, 9, 9, 9, 10, 10, 10, 10, 11, 11, 11, 11, 12, 12, 12, 12, 13, 13, 13, 13, 14, 14, 14, 14, 15, 15, 15, 15};
static const int32_t d_base[D_SYMBOLS] = {
    0, 1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 24,
    28, 36, 44, 52, 60, 76, 92, 108, 124, 156, 188, 220,
    252, 316, 380, 444, 508, 636, 764, 892, 1020, 1276, 1532, 1788,
    2044, 2556, 3068, 3580, 4092, 5116, 6140, 7164, 8188, 10236, 12284, 14332,
    16380, 20476, 24572, 28668, 32764, 40956, 49148, 57340, 65532, 81916, 98300, 114684,
    131068, 163836, 196604, 229372};

static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t rd64(const uint8_t *p) { return (uint64_t)rd32(p) | (uint64_t)rd32(p + 4) << 32; }

/* --- Bitstrom, rückwärts gelesen ----------------------------------------------------------------
 * Die neuesten Bits liegen oben in accum. Nachladen hängt ganze Bytes unten an, bis 56..63 Bits
 * da sind; das Lesen nimmt von oben. Wann nachgeladen wird, ändert die Bitfolge nicht. */
typedef struct {
    uint64_t accum;
    int nbits, err;
    const uint8_t *p, *start;
} bitin;

/* Der Strom liegt in [start, end). Die ersten 7 oder 8 Bytes dürfen davor in floor hineinreichen
 * (Blockkopf): Apples Kodierer schreibt bei winzigen Strömen (wenige Literale) weniger als 8 Bytes,
 * und die Bits davor werden nie gelesen. */
static int bitin_init(bitin *s, int n, const uint8_t *end, const uint8_t *start, const uint8_t *floor) {
    s->err = 0;
    s->start = start;
    if (n < -7 || n > 0 || end < start)
        return -1;
    int nbytes = n ? 8 : 7;
    if (end - floor < nbytes)
        return -1;
    s->p = end - nbytes;
    s->accum = 0;
    for (int i = nbytes - 1; i >= 0; i--)
        s->accum = s->accum << 8 | s->p[i];
    s->nbits = n + 8 * nbytes;
    return (s->accum >> s->nbits) != 0 ? -1 : 0;
}

static void bitin_fill(bitin *s) {
    int nbytes = (63 - s->nbits) >> 3;
    if (nbytes > s->p - s->start)
        nbytes = (int)(s->p - s->start);   /* Stromanfang erreicht: was da ist */
    if (nbytes <= 0)
        return;
    s->p -= nbytes;
    uint64_t in = 0;
    for (int i = nbytes - 1; i >= 0; i--)
        in = in << 8 | s->p[i];
    s->accum = s->accum << (nbytes * 8) | in;
    s->nbits += nbytes * 8;
}

static inline uint32_t bitin_pull(bitin *s, int n) {
    if (n > s->nbits) {
        s->err = 1;
        return 0;
    }
    s->nbits -= n;
    uint64_t r = s->accum >> s->nbits;
    s->accum &= s->nbits ? (~0ull >> (64 - s->nbits)) : 0;
    return (uint32_t)r;
}

/* --- FSE-Tabellen -------------------------------------------------------------------------------
 * Jedes Symbol mit Häufigkeit f belegt f Zustände. Zustand j liest k oder k-1 Bits und springt
 * nach delta + Bits; k so, dass nstates <= f << k < 2 * nstates. */
typedef struct {
    uint8_t k, sym;
    uint16_t delta;
} litdec;

typedef struct {
    uint8_t total_bits, value_bits;
    uint16_t delta;
    int32_t vbase;
} valdec;

static int clz32(uint32_t v) { return __builtin_clz(v); }

static int fse_lit_table(const uint16_t *freq, litdec *t) {
    int nclz = clz32(LIT_STATES), sum = 0;
    for (int i = 0; i < LIT_SYMBOLS; i++) {
        int f = freq[i];
        if (f == 0)
            continue;
        sum += f;
        if (sum > LIT_STATES)
            return -1;
        int k = clz32((uint32_t)f) - nclz, j0 = ((2 * LIT_STATES) >> k) - f;
        for (int j = 0; j < f; j++, t++) {
            t->sym = (uint8_t)i;
            if (j < j0) {
                t->k = (uint8_t)k;
                t->delta = (uint16_t)(((f + j) << k) - LIT_STATES);
            } else {
                t->k = (uint8_t)(k - 1);
                t->delta = (uint16_t)((j - j0) << (k - 1));
            }
        }
    }
    return 0;
}

static int fse_val_table(int nstates, int nsym, const uint16_t *freq, const uint8_t *vbits, const int32_t *vbase,
                         valdec *t) {
    int nclz = clz32((uint32_t)nstates), sum = 0;
    for (int i = 0; i < nsym; i++) {
        int f = freq[i];
        if (f == 0)
            continue;
        sum += f;
        if (sum > nstates)
            return -1;
        int k = clz32((uint32_t)f) - nclz, j0 = ((2 * nstates) >> k) - f;
        for (int j = 0; j < f; j++, t++) {
            t->value_bits = vbits[i];
            t->vbase = vbase[i];
            if (j < j0) {
                t->total_bits = (uint8_t)(k + vbits[i]);
                t->delta = (uint16_t)(((f + j) << k) - nstates);
            } else {
                t->total_bits = (uint8_t)(k - 1 + vbits[i]);
                t->delta = (uint16_t)((j - j0) << (k - 1));
            }
        }
    }
    return 0;
}

static inline uint8_t fse_lit(uint16_t *state, const litdec *t, bitin *in) {
    litdec e = t[*state];
    *state = (uint16_t)(e.delta + bitin_pull(in, e.k));
    return e.sym;
}

static inline int32_t fse_val(uint16_t *state, const valdec *t, bitin *in) {
    valdec e = t[*state];
    uint32_t b = bitin_pull(in, e.total_bits);
    *state = (uint16_t)(e.delta + (b >> e.value_bits));
    return e.vbase + (int32_t)(b & ((1u << e.value_bits) - 1));
}

/* Häufigkeiten im v2-Kopf: Codes variabler Länge, niedrigste Bits zuerst. */
static int freq_value(uint32_t bits, int *nbits) {
    static const int8_t nbits_tab[32] = {2, 3, 2, 5, 2, 3, 2, 8, 2, 3, 2, 5, 2, 3, 2, 14,
                                         2, 3, 2, 5, 2, 3, 2, 8, 2, 3, 2, 5, 2, 3, 2, 14};
    static const int8_t value_tab[32] = {0, 2, 1, 4, 0, 3, 1, -1, 0, 2, 1, 5, 0, 3, 1, -1,
                                         0, 2, 1, 6, 0, 3, 1, -1, 0, 2, 1, 7, 0, 3, 1, -1};
    uint32_t b = bits & 31;
    *nbits = nbits_tab[b];
    if (*nbits == 8)
        return 8 + (int)((bits >> 4) & 0xf);
    if (*nbits == 14)
        return 24 + (int)((bits >> 4) & 0x3ff);
    return value_tab[b];
}

static uint32_t field(uint64_t v, int off, int n) { return (uint32_t)((v >> off) & ((1ull << n) - 1)); }

typedef struct {
    uint8_t literals[LITERALS_PER_BLOCK + 64];
    litdec lit_t[LIT_STATES];
    valdec l_t[L_STATES], m_t[M_STATES], d_t[D_STATES];
} lzfse_work;

/* Ein bvx2-Block ab p (Kennung eingeschlossen). Schreibt nach out + *pos, gibt die Blocklänge im
 * Eingabepuffer zurück oder 0 bei Fehlern. */
static size_t lzfse_block(lzfse_work *w, const uint8_t *p, const uint8_t *e, uint8_t *out, size_t *pos, size_t cap) {
    if (e - p < 32)
        return 0;
    uint32_t n_raw = rd32(p + 4);
    uint64_t v0 = rd64(p + 8), v1 = rd64(p + 16), v2 = rd64(p + 24);
    uint32_t n_literals = field(v0, 0, 20), n_lit_payload = field(v0, 20, 20), n_matches = field(v0, 40, 20);
    int literal_bits = (int)field(v0, 60, 3) - 7;
    uint16_t lit_state[4] = {(uint16_t)field(v1, 0, 10), (uint16_t)field(v1, 10, 10), (uint16_t)field(v1, 20, 10),
                             (uint16_t)field(v1, 30, 10)};
    uint32_t n_lmd_payload = field(v1, 40, 20);
    int lmd_bits = (int)field(v1, 60, 3) - 7;
    uint32_t header_size = field(v2, 0, 32);
    uint16_t l_state = (uint16_t)field(v2, 32, 10), m_state = (uint16_t)field(v2, 42, 10),
             d_state = (uint16_t)field(v2, 52, 10);
    if (header_size < 32 || header_size > (size_t)(e - p) || n_literals > LITERALS_PER_BLOCK ||
        n_matches > MATCHES_PER_BLOCK || l_state >= L_STATES || m_state >= M_STATES || d_state >= D_STATES)
        return 0;
    for (int i = 0; i < 4; i++)
        if (lit_state[i] >= LIT_STATES)
            return 0;
    size_t total = (size_t)header_size + n_lit_payload + n_lmd_payload;
    if (total > (size_t)(e - p) || n_raw > cap - *pos)
        return 0;

    /* Häufigkeiten: L, M, D, Literale */
    uint16_t freq[L_SYMBOLS + M_SYMBOLS + D_SYMBOLS + LIT_SYMBOLS];
    const uint8_t *f = p + 32, *fe = p + header_size;
    uint32_t acc = 0;
    int accn = 0;
    for (size_t i = 0; i < sizeof freq / sizeof freq[0]; i++) {
        while (f < fe && accn + 8 <= 32) {
            acc |= (uint32_t)*f++ << accn;
            accn += 8;
        }
        int nb;
        int v = freq_value(acc, &nb);
        if (nb > accn)
            return 0;
        freq[i] = (uint16_t)v;
        acc >>= nb;
        accn -= nb;
    }
    if (accn >= 8 || f != fe)
        return 0;
    if (fse_val_table(L_STATES, L_SYMBOLS, freq, l_extra, l_base, w->l_t) ||
        fse_val_table(M_STATES, M_SYMBOLS, freq + L_SYMBOLS, m_extra, m_base, w->m_t) ||
        fse_val_table(D_STATES, D_SYMBOLS, freq + L_SYMBOLS + M_SYMBOLS, d_extra, d_base, w->d_t) ||
        fse_lit_table(freq + L_SYMBOLS + M_SYMBOLS + D_SYMBOLS, w->lit_t))
        return 0;

    /* Literale */
    const uint8_t *lit_start = p + header_size, *lmd_start = lit_start + n_lit_payload;
    bitin in;
    if (bitin_init(&in, literal_bits, lmd_start, lit_start, p))
        return 0;
    for (uint32_t i = 0; i < n_literals; i += 4) {
        bitin_fill(&in);
        w->literals[i + 0] = fse_lit(&lit_state[0], w->lit_t, &in);
        w->literals[i + 1] = fse_lit(&lit_state[1], w->lit_t, &in);
        w->literals[i + 2] = fse_lit(&lit_state[2], w->lit_t, &in);
        w->literals[i + 3] = fse_lit(&lit_state[3], w->lit_t, &in);
        if (in.err)
            return 0;
    }

    /* L, M, D ausführen */
    if (bitin_init(&in, lmd_bits, lmd_start + n_lmd_payload, lmd_start, p))
        return 0;
    const uint8_t *lit = w->literals, *lit_end = w->literals + n_literals;
    size_t o = *pos, end = *pos + n_raw;
    int32_t D = 0;
    for (uint32_t i = 0; i < n_matches; i++) {
        bitin_fill(&in);
        int32_t L = fse_val(&l_state, w->l_t, &in);
        int32_t M = fse_val(&m_state, w->m_t, &in);
        int32_t nd = fse_val(&d_state, w->d_t, &in);
        if (in.err)
            return 0;
        if (nd)
            D = nd;
        if (L > lit_end - lit || (size_t)L + (size_t)M > end - o)
            return 0;
        memcpy(out + o, lit, (size_t)L);
        lit += L;
        o += (size_t)L;
        if (M) {
            if (D <= 0 || (size_t)D > o)
                return 0;
            for (int32_t j = 0; j < M; j++, o++)
                out[o] = out[o - (size_t)D];
        }
    }
    if (o != end)
        return 0;
    *pos = o;
    return total;
}

/* --- lzvn ------------------------------------------------------------------------------------- */
/* Opcodes (L Literale aus dem Strom, dann M Bytes ab Abstand D kopieren):
 *   LLMMMDDD DDDDDDDD            sml_d  (DDD nicht 110/111; L 0..3, M 3..10, D 11 Bit)
 *   LLMMM110                     pre_d  (D wie zuvor); 00000110 = Ende, 00001110/00010110 = nop
 *   LLMMM111 DDDDDDDD DDDDDDDD   lrg_d  (D 16 Bit)
 *   101LLMMM DDDDDDMM DDDDDDDD   med_d  (M 5 Bit, D 14 Bit)
 *   1110LLLL / 11100000 LLLLLLLL sml_l / lrg_l (nur Literale, lrg: L + 16)
 *   1111MMMM / 11110000 MMMMMMMM sml_m / lrg_m (nur Treffer mit altem D, lrg: M + 16)
 *   0111xxxx, 1101xxxx, 00011110…00111110  undefiniert */
static int lzvn_decode(const uint8_t *s, const uint8_t *se, uint8_t *out, size_t *pos, size_t end) {
    size_t o = *pos, D = 0;
    while (s < se) {
        uint8_t c = *s;
        size_t L, M, n;
        if (c == 0x06) {
            *pos = o;
            return 0;
        }
        if (c == 0x0e || c == 0x16) {
            s++;
            continue;
        }
        if (c >= 0xf0) {
            L = 0;
            n = c == 0xf0 ? 2 : 1;
            if ((size_t)(se - s) < n)
                return -1;
            M = c == 0xf0 ? (size_t)s[1] + 16 : (size_t)(c & 15);
        } else if (c >= 0xe0) {
            M = 0;
            n = c == 0xe0 ? 2 : 1;
            if ((size_t)(se - s) < n)
                return -1;
            L = c == 0xe0 ? (size_t)s[1] + 16 : (size_t)(c & 15);
        } else if (c >= 0xd0 || (c >= 0x70 && c < 0x80)) {
            return -1;
        } else if (c >= 0xa0 && c < 0xc0) {
            n = 3;
            if (se - s < 3)
                return -1;
            L = (c >> 3) & 3;
            M = ((size_t)((c & 7) << 2 | (s[1] & 3))) + 3;
            D = (size_t)s[2] << 6 | (size_t)(s[1] >> 2);
        } else {
            L = c >> 6;
            M = (size_t)((c >> 3) & 7) + 3;
            switch (c & 7) {
            case 6:
                if (L == 0)
                    return -1;
                n = 1;
                break;
            case 7:
                n = 3;
                if (se - s < 3)
                    return -1;
                D = (size_t)s[1] | (size_t)s[2] << 8;
                break;
            default:
                n = 2;
                if (se - s < 2)
                    return -1;
                D = (size_t)(c & 7) << 8 | s[1];
            }
        }
        s += n;
        if (L > (size_t)(se - s) || L + M > end - o)
            return -1;
        memcpy(out + o, s, L);
        s += L;
        o += L;
        if (M) {
            if (D == 0 || D > o)
                return -1;
            for (size_t j = 0; j < M; j++, o++)
                out[o] = out[o - D];
        }
    }
    return -1;   /* ohne Endmarke */
}

size_t cloke_lzvn_decode(uint8_t *dst, size_t cap, const uint8_t *src, size_t n) {
    size_t o = 0;
    return lzvn_decode(src, src + n, dst, &o, cap) ? (size_t)-1 : o;
}

size_t cloke_lzfse_decode(uint8_t *dst, size_t cap, const uint8_t *src, size_t n) {
    const uint8_t *p = src, *e = src + n;
    size_t o = 0;
    lzfse_work *w = NULL;
    size_t result = (size_t)-1;
    while (e - p >= 4) {
        uint32_t magic = rd32(p);
        if (magic == 0x24787662) {   /* bvx$ */
            result = o;
            break;
        }
        if (e - p < 8)
            break;
        uint32_t n_raw = rd32(p + 4);
        if (n_raw > cap - o)
            break;
        if (magic == 0x2d787662) {   /* bvx- */
            if ((size_t)(e - p - 8) < n_raw)
                break;
            memcpy(dst + o, p + 8, n_raw);
            o += n_raw;
            p += 8 + n_raw;
        } else if (magic == 0x6e787662) {   /* bvxn */
            if (e - p < 12)
                break;
            uint32_t n_payload = rd32(p + 8);
            size_t start = o;
            if ((size_t)(e - p - 12) < n_payload || lzvn_decode(p + 12, p + 12 + n_payload, dst, &o, o + n_raw) ||
                o != start + n_raw)
                break;
            p += 12 + n_payload;
        } else if (magic == 0x32787662) {   /* bvx2 */
            /* genullt wie in der Referenz: bei Häufigkeitssummen unter der Zustandszahl bleiben
             * Tabelleneinträge sonst ungefüllt */
            if (w == NULL && (w = calloc(1, sizeof *w)) == NULL)
                break;
            size_t len = lzfse_block(w, p, e, dst, &o, cap);
            if (len == 0)
                break;
            p += len;
        } else {
            break;   /* bvx1 oder unbekannt */
        }
    }
    free(w);
    return result;
}
