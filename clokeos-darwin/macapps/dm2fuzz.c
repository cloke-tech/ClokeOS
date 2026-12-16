/* Differenztest für den Deepmap2-Dekodierer (appkit/carreader.c, dm2_decode) gegen Apples
 * vImageDeepmap2Decode (Accelerate): erzeugt zufällige dmp2-Ströme in allen Modi (roh, Standard
 * mit allen Prädiktoren und Wertebereichen, verlustfrei, Palette Art 3/4, Kacheln, Chroma-
 * Verschiebung, lzvn unter 4096 Byte) und allen Pixelformaten (2 GA88, 4 RGBA8888, 18 GA16F,
 * 20 RGBA16F mit wechselnder Genauigkeit in Kopfbyte 6) und vergleicht Erfolg und Pixel.
 *
 *   clang -O1 -Imacapps/appkit macapps/dm2fuzz.c macapps/appkit/lzfsedec.c -lcompression -lz -o dm2fuzz
 *   ./dm2fuzz <Läufe> <Startwert> [beschädigen 0|1] [nur-ClokeOS]
 *
 * "beschädigen" verändert Bytes, Längen und Kopf und kürzt den Strom. "nur-ClokeOS" ruft vImage
 * nicht und arbeitet auf genau großen Puffern (für libgmalloc mit MALLOC_STRICT_SIZE=1 oder
 * -fsanitize=undefined). Rückgabe 1, wenn bei unbeschädigten Strömen etwas abweicht. */
#include <compression.h>
#include <dlfcn.h>
#include <stdio.h>
#include "carreader.c"

typedef struct {
    void *data;
    size_t height, width, rowBytes;
} vimage_buffer;
static size_t (*vdecode)(const vimage_buffer *, uint32_t, const void *, size_t, void *);

static uint64_t seed;
static uint32_t rnd(void) {
    seed ^= seed << 13;
    seed ^= seed >> 7;
    seed ^= seed << 17;
    return (uint32_t)(seed >> 11);
}
static uint32_t below(uint32_t n) { return n ? rnd() % n : 0; }

static uint8_t *buf;
static size_t blen, bcap;
static void put(const void *p, size_t n) {
    if (blen + n > bcap) {
        bcap = (blen + n) * 2;
        buf = realloc(buf, bcap);
    }
    memcpy(buf + blen, p, n);
    blen += n;
}
static void put32(uint32_t v) { put(&v, 4); }

/* eine Kachel: Rohdaten wie im jeweiligen Modus, gepackt wie vImage (lzvn unter 4096 Byte) */
static void tile(int mode, int fmt, int bpp, int tw, int th, int npal, int paltype, int first, int badidx) {
    size_t px = (size_t)tw * th, size;
    uint8_t *raw;
    if (mode == 3) {
        size = px * bpp;
        raw = malloc(size + 1);
        for (size_t i = 0; i < size; i++)
            raw[i] = rnd();
    } else if (mode == 4) {
        size = paltype == 3 ? 2 * px : px;
        raw = malloc(size + 1);
        for (size_t i = 0; i < size; i++)
            raw[i] = paltype == 3 && i < px ? rnd() : badidx && !below(500) ? rnd() : below(npal);
    } else {
        size_t comp = fmt == 4 || fmt == 20 ? 3 : 1;
        size = ((size_t)th + px + 2 * comp * px + 15) & ~(size_t)15;
        raw = calloc(1, size + 1);
        int range = below(3);   /* kleine Restwerte, mittlere, beliebige (16-Bit-Überlauf) */
        for (size_t i = 0; i < px; i++)
            raw[i] = rnd();
        for (int y = 0; y < th; y++) {
            static const uint8_t preds[] = {0, 1, 2, 3, 4, 5, 200};
            int p = preds[below(sizeof preds)];
            /* Zeile 0 späterer Kacheln: vImage sähe dort Reste der Kachel davor */
            if (y == 0 && !first && p != 0 && p != 2)
                p = below(2) * 2;
            raw[px + y] = p;
        }
        uint8_t *hi = raw + px + th, *lo = hi + comp * px;
        for (size_t i = 0; i < comp * px; i++) {
            hi[i] = range == 0 ? 0 : range == 1 ? below(4) : rnd();
            lo[i] = range == 0 ? below(16) : rnd();
        }
    }
    uint8_t *z = malloc(size * 2 + 1024);
    size_t zl = compression_encode_buffer(z, size * 2 + 1024, raw, size, NULL,
                                          size < 4096 ? (compression_algorithm)0x900 : COMPRESSION_LZFSE);
    put32((uint32_t)zl);
    put(z, zl);
    free(z);
    free(raw);
}

int main(int argc, char **argv) {
    long runs = argc > 1 ? atol(argv[1]) : 1000;
    seed = (argc > 2 ? strtoull(argv[2], NULL, 0) : 1) * 2654435761u + 1;
    int damage = argc > 3 && atoi(argv[3]), onlymine = argc > 4;
    dlopen("/System/Library/Frameworks/Accelerate.framework/Accelerate", RTLD_NOW);
    vdecode = dlsym(RTLD_DEFAULT, "vImageDeepmap2Decode");
    if (vdecode == NULL && !onlymine) {
        fprintf(stderr, "vImageDeepmap2Decode fehlt\n");
        return 2;
    }
    long same = 0, differ = 0, bothfail = 0, onlyapple = 0, onlycloke = 0;
    for (long it = 0; it < runs; it++) {
        static const int fmts[] = {2, 4, 18, 20};
        int mode = 1 + below(4), fmt = fmts[below(4)];
        if (mode == 4 && below(4))
            fmt = 4;
        int bpp = fmt == 2 ? 2 : fmt == 20 ? 8 : 4;
        /* Genauigkeit: meist 10 wie in allen Katalogen, sonst klein, groß oder beliebig */
        int prec = below(2) ? 10 : below(2) ? (int)below(24) : (int)below(256);
        int w = 1 + (below(3) ? below(40) : below(300)), h = 1 + (below(3) ? below(30) : below(120));
        int tw = below(2) ? w : 1 + below(w + 3), th = below(2) ? h : 1 + below(h + 3);
        int npal = 1 + below(256), paltype = below(2) ? 3 : 4, badidx = !below(4);
        blen = 0;
        uint8_t hd[12] = {'d', 'm', 'p', '2', mode, below(4) ? 1 : 0, prec, fmt, tw, tw >> 8, th, th >> 8};
        put(hd, sizeof hd);
        if (mode == 4) {
            put32(npal | (uint32_t)paltype << 16);
            for (int i = 0; i < npal; i++)
                put32(rnd());
        }
        if (mode == 1)
            for (long i = 0; i < (long)w * h * bpp; i++) {
                uint8_t b = rnd();
                put(&b, 1);
            }
        else
            for (int y = 0; y < h; y += th)
                for (int x = 0; x < w; x += tw)
                    tile(mode, fmt, bpp, w - x < tw ? w - x : tw, h - y < th ? h - y : th, npal, paltype, x == 0 && y == 0,
                         badidx);
        if (damage)
            for (int k = 1 + below(4); k > 0 && blen; k--) {
                int what = below(4);
                if (what == 0)
                    buf[below(blen)] ^= 1 << below(8);
                else if (what == 1)
                    buf[below(32) % blen] = rnd();
                else if (what == 2)
                    blen = below(blen + 1);
                else if (blen > 12)
                    buf[12 + below(blen - 12 > 8 ? 8 : blen - 12)] = rnd();
            }
        size_t bpr = (size_t)w * bpp + below(3) * 4;
        uint8_t *in = malloc(blen ? blen : 1), *mine = malloc(bpr * h);
        memcpy(in, buf, blen);
        int okm = dm2_decode(mine, bpr, w, h, fmt, in, blen) == 0;
        if (onlymine) {
            free(in);
            free(mine);
            continue;
        }
        /* eigener, genullter Arbeitspuffer: vImage nimmt sonst malloc, Zeile 0 sähe Zufall */
        size_t scratch = 3 * (((size_t)w * 6 + 31) & ~(size_t)15) + (1 << 20) + ((size_t)w * h * 8 + h + 64) * 2;
        void *work = calloc(1, scratch);
        uint8_t *apple = calloc(1, bpr * h);
        vimage_buffer vb = {apple, h, w, bpr};
        int oka = vdecode(&vb, fmt, in, blen, work) != 0;
        if (oka && okm) {
            int eq = 1;
            for (int y = 0; y < h && eq; y++)
                eq = memcmp(apple + y * bpr, mine + y * bpr, (size_t)w * bpp) == 0;
            eq ? same++ : differ++;
            if (!eq && differ <= 10)
                printf("verschieden: Lauf %ld Modus %d Format %d Genauigkeit %d %dx%d Kachel %dx%d\n", it, mode, fmt, prec, w, h, tw, th);
        } else if (!oka && !okm)
            bothfail++;
        else if (oka) {
            if (++onlyapple <= 10)
                printf("nur Apple gelesen: Lauf %ld Modus %d Format %d %dx%d Kachel %dx%d\n", it, mode, fmt, w, h, tw, th);
        } else if (++onlycloke <= 10)
            printf("nur ClokeOS gelesen: Lauf %ld Modus %d Format %d %dx%d Kachel %dx%d\n", it, mode, fmt, w, h, tw, th);
        free(work);
        free(apple);
        free(in);
        free(mine);
    }
    printf("%ld Läufe: %ld gleich, %ld verschieden, %ld beide abgelehnt, %ld nur Apple gelesen, %ld nur ClokeOS gelesen\n",
           runs, same, differ, bothfail, onlyapple, onlycloke);
    return !damage && (differ || onlyapple || onlycloke);
}
