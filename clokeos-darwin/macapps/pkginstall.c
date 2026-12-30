/*
 * clokeos-pkginstall: installiert ein flaches Mac-Installationspaket (.pkg, xar) wie macOS' installer.
 *
 *   clokeos-pkginstall [-target /] [-n] [-v] [-info] [-progress] [-noscripts] [-appledouble] <paket.pkg>
 *
 *   -target <wurzel>   Zielvolume (Standard /); die Dateien landen unter <wurzel><install-location>
 *   -n                 nur auflisten ("Modus Größe Pfad"), nichts schreiben
 *   -v                 jeden Pfad ausgeben
 *   -info              was das Paket mitbringt: PACKAGE <kennung> <version> | SCRIPTS <anzahl> | SIZE <bytes>
 *   -progress          für ../pd26/macsys/open.m: PROGRESS <0-1000> | SCRIPT <name> (gescheitert) | DONE | ERROR <grund>
 *                      Gründe: unsupported, damaged, space, script, write
 *   -noscripts         die Skripte des Pakets auslassen
 *   -appledouble       ._name-Dateien (AppleDouble: xattrs) als Dateien anlegen; sonst werden sie übersprungen
 *
 * Ablauf: xar-Kopf und TOC (zlib-gepacktes XML) lesen, jede Payload eines Pakets (auch in
 * Produktarchiven mit mehreren Paketen) als Strom durch gzip, pbzx, xz oder bzip2 -> cpio (odc oder
 * newc) schicken und beim Lesen anlegen. Es gibt keine Zwischendatei: gelesen wird mit pread aus dem
 * Paket, der Speicherbedarf ist unabhängig von der Paketgröße. Ein 1,7-GB-Paket braucht also nur den
 * Platz der entpackten Dateien.
 *
 * In einem Produktarchiv sagt Distribution, welche Teile in welcher Reihenfolge kommen. Abgewählte
 * Teile (start_selected="false") bleiben weg wie bei einem Klick auf "Installieren"; JavaScript darin
 * wertet das Programm nicht aus, solche Teile gelten als gewählt.
 *
 * Skripte (preinstall, postinstall) laufen als root aus einem Ordner, in den nur root kommt, mit den
 * Argumenten und Variablen von macOS; ihre Ausgaben stehen in /var/log/install.log. Scheitert
 * preinstall, wird nichts installiert. Scheitert postinstall, sind die Dateien da: das wird nur gemeldet.
 *
 * Besitzer ist root (wenn als root gestartet), Modi, Zeiten, Symlinks und Hardlinks kommen aus dem
 * cpio. Programme in /Applications gehören der Person, die sudo benutzt hat: so lassen sie sich
 * bewegen und löschen wie ein hineingezogenes. Bestehende Verzeichnisse behalten ihre Rechte.
 * Danach schreibt es <wurzel>/var/db/receipts/<kennung>.plist und <kennung>.files (Pfad, Modus,
 * Größe je Zeile; ein BOM erzeugt es nicht).
 * Nicht unterstützt: Payloads als Apple Archive, Erweiterte Attribute/Resource Forks.
 *
 * Bauen: pd26/macsys.sh (libz vom System, liblzma und libbz2 aus pd26/archive/libs.sh).
 */
#include <errno.h>
#include <limits.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <bzlib.h>
#include <lzma.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <sys/mount.h>
#include <sys/wait.h>
#include <zlib.h>

extern char **environ;

#define CHUNK (1 << 20)

static int opt_list, opt_verbose, opt_keep_ad, opt_info, opt_progress, opt_noscripts;
static const char *reason = "damaged";      /* was -progress meldet, wenn die() kommt */
static char scriptdir[PATH_MAX];
static char target[PATH_MAX] = "";
static int is_root;

static void remove_scripts(void);
static void die(const char *fmt, ...) __attribute__((noreturn, format(printf, 1, 2)));
static void die(const char *fmt, ...) {
  int full = errno == ENOSPC || errno == EDQUOT;
  va_list ap; va_start(ap, fmt);
  fputs("clokeos-pkginstall: ", stderr); vfprintf(stderr, fmt, ap); fputc('\n', stderr);
  va_end(ap);
  if (opt_progress) printf("ERROR %s\n", full ? "space" : reason);
  remove_scripts();
  exit(1);
}
static void *xmalloc(size_t n) { void *p = malloc(n ? n : 1); if (!p) die("kein Speicher"); return p; }
static void *xrealloc(void *p, size_t n) { p = realloc(p, n ? n : 1); if (!p) die("kein Speicher"); return p; }

/* ---------- Stromkette: Sink-Funktionen ---------- */

typedef int (*sinkfn)(void *ctx, const unsigned char *p, size_t n);

struct zs {                       /* inflate-Stufe */
  z_stream z; int done;           /* done: Ende erreicht, ein weiterer gzip-Teil kann folgen */
  sinkfn out; void *octx;
  unsigned char *buf;
};
static void zs_init(struct zs *s, sinkfn out, void *octx) {
  memset(s, 0, sizeof *s);
  if (inflateInit2(&s->z, 15 + 32) != Z_OK) die("zlib: inflateInit2");   /* zlib oder gzip erkennen */
  s->out = out; s->octx = octx; s->buf = xmalloc(CHUNK);
}
static int zs_feed(void *ctx, const unsigned char *p, size_t n) {
  struct zs *s = ctx;
  s->z.next_in = (Bytef *)p; s->z.avail_in = (uInt)n;
  while (s->z.avail_in > 0) {
    if (s->done) {
      if (*s->z.next_in != 0x1f || inflateReset(&s->z) != Z_OK) return 0;
      s->done = 0;
    }
    s->z.next_out = s->buf; s->z.avail_out = CHUNK;
    int r = inflate(&s->z, Z_NO_FLUSH);
    if (r != Z_OK && r != Z_STREAM_END) { fprintf(stderr, "zlib: %s\n", s->z.msg ? s->z.msg : "Fehler"); return -1; }
    size_t have = CHUNK - s->z.avail_out;
    if (have && s->out(s->octx, s->buf, have) < 0) return -1;
    if (r == Z_STREAM_END) s->done = 1;
  }
  return 0;
}
static void zs_free(struct zs *s) { inflateEnd(&s->z); free(s->buf); }

struct xz {                       /* xz-Stufe, auch mehrere Ströme hintereinander */
  lzma_stream z; sinkfn out; void *octx; unsigned char *buf;
};
static void xz_init(struct xz *s, sinkfn out, void *octx) {
  memset(s, 0, sizeof *s);
  if (lzma_auto_decoder(&s->z, UINT64_MAX, LZMA_CONCATENATED) != LZMA_OK) die("xz: Start");
  s->out = out; s->octx = octx; s->buf = xmalloc(CHUNK);
}
static int xz_feed(void *ctx, const unsigned char *p, size_t n) {
  struct xz *s = ctx;
  s->z.next_in = p; s->z.avail_in = n;
  do {
    s->z.next_out = s->buf; s->z.avail_out = CHUNK;
    lzma_ret r = lzma_code(&s->z, LZMA_RUN);
    size_t have = CHUNK - s->z.avail_out;
    if (r != LZMA_OK && r != LZMA_STREAM_END && !(r == LZMA_BUF_ERROR && !have)) { fprintf(stderr, "xz: Fehler %d\n", r); return -1; }
    if (have && s->out(s->octx, s->buf, have) < 0) return -1;
  } while (s->z.avail_in > 0 || s->z.avail_out == 0);
  return 0;
}
static void xz_free(struct xz *s) { lzma_end(&s->z); free(s->buf); }

struct bz {                       /* bzip2-Stufe */
  bz_stream z; int done; sinkfn out; void *octx; unsigned char *buf;
};
static void bz_init(struct bz *s, sinkfn out, void *octx) {
  memset(s, 0, sizeof *s);
  if (BZ2_bzDecompressInit(&s->z, 0, 0) != BZ_OK) die("bzip2: Start");
  s->out = out; s->octx = octx; s->buf = xmalloc(CHUNK);
}
static int bz_feed(void *ctx, const unsigned char *p, size_t n) {
  struct bz *s = ctx;
  s->z.next_in = (char *)p; s->z.avail_in = (unsigned)n;
  while (!s->done && s->z.avail_in > 0) {
    s->z.next_out = (char *)s->buf; s->z.avail_out = CHUNK;
    int r = BZ2_bzDecompress(&s->z);
    if (r != BZ_OK && r != BZ_STREAM_END) { fprintf(stderr, "bzip2: Fehler %d\n", r); return -1; }
    size_t have = CHUNK - s->z.avail_out;
    if (have && s->out(s->octx, s->buf, have) < 0) return -1;
    if (r == BZ_STREAM_END) s->done = 1;
  }
  return 0;
}
static void bz_free(struct bz *s) { BZ2_bzDecompressEnd(&s->z); free(s->buf); }

/* pbzx: nach "pbzx" die Blockgröße, dann Blöcke mit je 8 Byte Größe entpackt und gepackt; sind beide gleich, liegt der Block roh da */
struct pbzx { struct xz x; unsigned char head[16]; size_t have, need; uint64_t left; int raw; };
static void pbzx_init(struct pbzx *s, sinkfn out, void *octx) { memset(s, 0, sizeof *s); xz_init(&s->x, out, octx); s->need = 12; }
static uint64_t be64(const unsigned char *p) { uint64_t v = 0; for (int i = 0; i < 8; i++) v = v << 8 | p[i]; return v; }
static int pbzx_feed(void *ctx, const unsigned char *p, size_t n) {
  struct pbzx *s = ctx;
  while (n > 0) {
    if (s->left == 0) {
      size_t take = s->need - s->have; if (take > n) take = n;
      memcpy(s->head + s->have, p, take); s->have += take; p += take; n -= take;
      if (s->have < s->need) return 0;
      if (s->need == 16) { s->left = be64(s->head + 8); s->raw = s->left == be64(s->head); }
      s->need = 16; s->have = 0;
      continue;
    }
    size_t take = s->left < n ? (size_t)s->left : n;
    if ((s->raw ? s->x.out(s->x.octx, p, take) : xz_feed(&s->x, p, take)) < 0) return -1;
    s->left -= take; p += take; n -= take;
  }
  return 0;
}

enum { K_OPEN, K_RAW, K_GZ, K_XZ, K_BZ, K_PBZX };
struct det {                      /* erkennt die Kompression an den ersten Bytes */
  unsigned char head[8]; size_t have; int kind;
  union { struct zs z; struct xz x; struct bz b; struct pbzx p; } u;
  sinkfn out; void *octx;
};
static int det_pass(struct det *d, const unsigned char *p, size_t n) {
  switch (d->kind) {
  case K_GZ: return zs_feed(&d->u.z, p, n);
  case K_XZ: return xz_feed(&d->u.x, p, n);
  case K_BZ: return bz_feed(&d->u.b, p, n);
  case K_PBZX: return pbzx_feed(&d->u.p, p, n);
  default: return d->out(d->octx, p, n);
  }
}
static int det_feed(void *ctx, const unsigned char *p, size_t n) {
  struct det *d = ctx;
  if (d->kind == K_OPEN) {
    while (n > 0 && d->have < 6) d->head[d->have++] = *p++, n--;
    if (d->have < 6) return 0;
    if (d->head[0] == 0x1f && d->head[1] == 0x8b) { d->kind = K_GZ; zs_init(&d->u.z, d->out, d->octx); }
    else if (!memcmp(d->head, "\xfd" "7zXZ", 6)) { d->kind = K_XZ; xz_init(&d->u.x, d->out, d->octx); }
    else if (!memcmp(d->head, "BZh", 3)) { d->kind = K_BZ; bz_init(&d->u.b, d->out, d->octx); }
    else if (!memcmp(d->head, "pbzx", 4)) { d->kind = K_PBZX; pbzx_init(&d->u.p, d->out, d->octx); }
    else if (!memcmp(d->head, "070707", 6) || !memcmp(d->head, "070701", 6) || !memcmp(d->head, "070702", 6)) d->kind = K_RAW;
    else {
      fprintf(stderr, "Payload hat kein bekanntes Format (Anfang %02x%02x%02x%02x)\n", d->head[0], d->head[1], d->head[2], d->head[3]);
      reason = "unsupported";
      return -1;
    }
    if (det_pass(d, d->head, 6) < 0) return -1;
  }
  return n == 0 ? 0 : det_pass(d, p, n);
}
static void det_free(struct det *d) {
  if (d->kind == K_GZ) zs_free(&d->u.z);
  else if (d->kind == K_XZ) xz_free(&d->u.x);
  else if (d->kind == K_BZ) bz_free(&d->u.b);
  else if (d->kind == K_PBZX) xz_free(&d->u.p.x);
}

/* ---------- xar ---------- */

struct ent {
  char *name; int parent;
  int dir, has_data, enc;          /* enc: 0 roh, 1 zlib/gzip, 2 bzip2 (pkgutil --flatten), 3 xz oder lzma, 4 sonstiges */
  uint64_t off, len, size;
};
static struct ent *ents; static int nents, capents;
static int pkgfd = -1; static uint64_t heap;

static char *ent_path(int i) {
  char tmp[2048]; size_t pos = sizeof tmp - 1; tmp[pos] = 0;
  for (; i >= 0; i = ents[i].parent) {
    size_t l = strlen(ents[i].name);
    if (l + 1 > pos) break;
    pos -= l; memcpy(tmp + pos, ents[i].name, l);
    if (ents[i].parent >= 0) tmp[--pos] = '/';
  }
  return strdup(tmp + pos);
}

static void xml_text(char *dst, size_t cap, const char *s, size_t n) {   /* Entitäten auflösen */
  size_t o = 0;
  for (size_t i = 0; i < n && o + 4 < cap; i++) {
    if (s[i] == '&') {
      if (!strncmp(s + i, "&amp;", 5)) { dst[o++] = '&'; i += 4; }
      else if (!strncmp(s + i, "&lt;", 4)) { dst[o++] = '<'; i += 3; }
      else if (!strncmp(s + i, "&gt;", 4)) { dst[o++] = '>'; i += 3; }
      else if (!strncmp(s + i, "&quot;", 6)) { dst[o++] = '"'; i += 5; }
      else if (!strncmp(s + i, "&apos;", 6)) { dst[o++] = '\''; i += 5; }
      else if (s[i + 1] == '#') {
        unsigned long c = (s[i + 2] == 'x') ? strtoul(s + i + 3, NULL, 16) : strtoul(s + i + 2, NULL, 10);
        const char *semi = memchr(s + i, ';', n - i);
        if (c < 0x80) dst[o++] = (char)c;
        else if (c < 0x800) { dst[o++] = 0xc0 | (c >> 6); dst[o++] = 0x80 | (c & 63); }
        else if (c < 0x10000) { dst[o++] = 0xe0 | (c >> 12); dst[o++] = 0x80 | ((c >> 6) & 63); dst[o++] = 0x80 | (c & 63); }
        else { dst[o++] = 0xf0 | (c >> 18); dst[o++] = 0x80 | ((c >> 12) & 63); dst[o++] = 0x80 | ((c >> 6) & 63); dst[o++] = 0x80 | (c & 63); }
        if (semi) i = semi - s;
      } else dst[o++] = s[i];
    } else dst[o++] = s[i];
  }
  dst[o] = 0;
}

static void parse_toc(const char *x, size_t n) {
  int stack[256], sp = 0, in_ea = 0, in_data = 0;
  const char *p = x, *end = x + n;
  while (p < end && (p = memchr(p, '<', end - p))) {
    const char *gt = memchr(p, '>', end - p);
    if (!gt) break;
    const char *tag = p + 1; size_t tl = gt - tag;
    p = gt + 1;
    if (tl == 0 || *tag == '?' || *tag == '!') continue;
    int top = sp ? stack[sp - 1] : -1;
    int selfclose = tag[tl - 1] == '/';
    if (!strncmp(tag, "file", 4) && (tag[4] == ' ' || tag[4] == '>')) {
      if (nents == capents) { capents = capents ? capents * 2 : 64; ents = xrealloc(ents, capents * sizeof *ents); }
      memset(&ents[nents], 0, sizeof ents[0]);
      ents[nents].parent = top; ents[nents].name = strdup("");
      if (sp < 256) stack[sp++] = nents;
      nents++;
    } else if (tl == 5 && !strncmp(tag, "/file", 5)) { if (sp) sp--; }
    else if (!strncmp(tag, "ea", 2) && (tag[2] == ' ' || tag[2] == '>')) in_ea = 1;
    else if (tl == 3 && !strncmp(tag, "/ea", 3)) in_ea = 0;
    else if (tl == 4 && !strncmp(tag, "data", 4)) { in_data = 1; if (top >= 0) ents[top].has_data = 1; }
    else if (tl == 5 && !strncmp(tag, "/data", 5)) in_data = 0;
    else if (!strncmp(tag, "encoding", 8) && in_data && !in_ea && top >= 0) {
      const char *st = strstr(tag, "style=\"");
      if (st && st < gt) {
        st += 7;
        if (!strncmp(st, "application/octet-stream", 24)) ents[top].enc = 0;
        else if (!strncmp(st, "application/x-gzip", 18) || !strncmp(st, "application/zlib", 16)) ents[top].enc = 1;
        else if (!strncmp(st, "application/x-bzip2", 19)) ents[top].enc = 2;
        else if (!strncmp(st, "application/x-xz", 16) || !strncmp(st, "application/x-lzma", 18)) ents[top].enc = 3;
        else ents[top].enc = 4;
      }
    } else if (!selfclose && top >= 0 && *tag != '/') {
      /* Textknoten: <name>, <type>, <offset>, <length>, <size> */
      const char *tx = p, *lt = memchr(tx, '<', end - tx);
      if (!lt) break;
      size_t txl = lt - tx;
      if (tl == 4 && !strncmp(tag, "name", 4) && !in_ea) {
        char buf[1024]; xml_text(buf, sizeof buf, tx, txl);
        free(ents[top].name); ents[top].name = strdup(buf);
      } else if (tl == 4 && !strncmp(tag, "type", 4) && !in_ea) ents[top].dir = txl == 9 && !strncmp(tx, "directory", 9);
      else if (in_data && !in_ea) {
        char buf[32]; size_t m = txl < 31 ? txl : 31; memcpy(buf, tx, m); buf[m] = 0;
        if (tl == 6 && !strncmp(tag, "offset", 6)) ents[top].off = strtoull(buf, NULL, 10);
        else if (tl == 6 && !strncmp(tag, "length", 6)) ents[top].len = strtoull(buf, NULL, 10);
        else if (tl == 4 && !strncmp(tag, "size", 4)) ents[top].size = strtoull(buf, NULL, 10);
      }
    }
  }
}

static void pread_full(void *buf, size_t n, uint64_t off) {
  unsigned char *b = buf;
  while (n) {
    ssize_t r = pread(pkgfd, b, n, (off_t)off);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) die("Paket zu kurz oder Lesefehler bei Offset %llu", (unsigned long long)off);
    b += r; n -= r; off += r;
  }
}

/* Eintrag als Strom aus dem Paket lesen, xar-Kompression (falls vorhanden) entfernen */
static uint64_t g_read, g_total;   /* gepackte Bytes der gewählten Payloads, für -progress */
static void progress(uint64_t n) {
  static int last = -1;
  g_read += n;
  int v = g_total ? (int)(g_read * 1000 / g_total) : 0;
  if (!opt_progress || v == last || v > 1000) return;
  last = v;
  printf("PROGRESS %d\n", v); fflush(stdout);
}
static int ent_stream(const struct ent *e, sinkfn out, void *ctx) {
  unsigned char *buf = xmalloc(CHUNK);
  union { struct zs z; struct bz b; struct xz x; } u; int rc = 0;
  sinkfn feed = out; void *to = &u;
  if (e->enc == 1) zs_init(&u.z, out, ctx), feed = zs_feed;
  else if (e->enc == 2) bz_init(&u.b, out, ctx), feed = bz_feed;
  else if (e->enc == 3) xz_init(&u.x, out, ctx), feed = xz_feed;
  else if (e->enc) { fprintf(stderr, "xar-Kodierung nicht unterstützt\n"); reason = "unsupported"; free(buf); return -1; }
  else to = ctx;
  for (uint64_t done = 0; done < e->len && rc == 0;) {
    size_t n = e->len - done < CHUNK ? (size_t)(e->len - done) : CHUNK;
    pread_full(buf, n, heap + e->off + done);
    done += n;
    rc = feed(to, buf, n);
    if (out == det_feed) progress(n);
  }
  if (e->enc == 1) zs_free(&u.z);
  else if (e->enc == 2) bz_free(&u.b);
  else if (e->enc == 3) xz_free(&u.x);
  free(buf);
  return rc;
}

struct mem { char *p; size_t n, cap; };
static int mem_sink(void *ctx, const unsigned char *p, size_t n) {
  struct mem *m = ctx;
  if (m->n + n + 1 > m->cap) { m->cap = (m->n + n + 1) * 2; m->p = xrealloc(m->p, m->cap); }
  memcpy(m->p + m->n, p, n); m->n += n; m->p[m->n] = 0;
  return 0;
}

/* ---------- cpio -> Dateisystem ---------- */

static uint64_t g_appledouble, g_files, g_bytes, g_dirs, g_links, g_next_report = 100ull << 20;
static FILE *flist;           /* Dateiliste für die Quittung */

struct dirrec { char *path; mode_t mode; time_t mtime; };
static struct dirrec *dirs; static size_t ndirs, capdirs;

struct hl { uint64_t dev, ino, size; char *data_path; char **empties; int ne, left; struct hl *next; };
static struct hl *hltab[65536];

static char prefix[PATH_MAX];  /* Zielwurzel + install-location */

enum { S_HDR1, S_HDR2, S_NAME, S_DATA, S_SKIP };
struct cp {
  int st, after_skip, fmt;      /* fmt: 0 odc, 1 newc */
  unsigned char hdr[128]; size_t need, have;
  char *name; size_t namecap;
  uint64_t dev, ino, mode, uid, gid, nlink, mtime, namesize, filesize, remain;
  char *path; int fd; int skipent; char linkbuf[4100]; size_t linklen;
  int trailer;
};

/* root und die Gruppe aus dem Paket (wheel oder admin); in /Applications die Person, die installiert */
static uid_t person; static char appdir[PATH_MAX];
static uid_t owner(const char *path, mode_t mode) {
  size_t n = strlen(appdir);
  return person && !(mode & 06000) && !strncmp(path, appdir, n) && path[n] ? person : 0;
}
static gid_t group(uint64_t gid) { return gid == 80 ? 80 : 0; }

static uint64_t parse_num(const unsigned char *p, int len, int base) {
  uint64_t v = 0;
  for (int i = 0; i < len; i++) {
    int c = p[i], d;
    if (c >= '0' && c <= '9') d = c - '0';
    else if (c >= 'a' && c <= 'f') d = c - 'a' + 10;
    else if (c >= 'A' && c <= 'F') d = c - 'A' + 10;
    else die("cpio: ungültige Ziffer im Kopf");
    v = v * base + d;
  }
  return v;
}

static void mkdirs(char *path) {   /* mkdir -p für alles oberhalb von path */
  for (char *s = path + 1; (s = strchr(s, '/')); s++) {
    *s = 0;
    if (mkdir(path, 0755) < 0 && errno != EEXIST) { int e = errno; *s = '/'; die("mkdir %s: %s", path, strerror(e)); }
    *s = '/';
  }
}

static int safe_name(const char *n) {
  for (const char *p = n; *p;) {
    const char *e = strchr(p, '/'); size_t l = e ? (size_t)(e - p) : strlen(p);
    if (l == 2 && p[0] == '.' && p[1] == '.') return 0;
    if (!e) break; p = e + 1;
  }
  return 1;
}

static void set_times(const char *path, int fd, time_t mt, int nofollow) {
  struct timespec ts[2] = {{mt, 0}, {mt, 0}};
  if (fd >= 0) futimens(fd, ts);
  else utimensat(AT_FDCWD, path, ts, nofollow ? AT_SYMLINK_NOFOLLOW : 0);
}

static struct hl *hl_find(uint64_t dev, uint64_t ino, int create, int nlink) {
  unsigned h = (unsigned)((ino * 2654435761u) ^ dev) & 0xffff;
  for (struct hl *g = hltab[h]; g; g = g->next) if (g->ino == ino && g->dev == dev) return g;
  if (!create) return NULL;
  struct hl *g = xmalloc(sizeof *g); memset(g, 0, sizeof *g);
  g->dev = dev; g->ino = ino; g->left = nlink; g->next = hltab[h]; hltab[h] = g;
  return g;
}

static void record(const char *rel, mode_t mode, uint64_t size) {
  g_files++;
  if (flist) fprintf(flist, "%s\t%o\t%llu\n", rel, (unsigned)mode, (unsigned long long)size);
  if (opt_verbose || opt_list) printf("%06o %llu %s\n", (unsigned)mode, (unsigned long long)size, rel);
}

static const char *relname(struct cp *c) { return c->name[0] ? c->name : "."; }

static void cp_entry_begin(struct cp *c) {      /* Name steht in c->name, Modus etc. in c */
  c->fd = -1; c->skipent = 0; c->linklen = 0;
  char *nm = c->name;
  while (nm[0] == '.' && nm[1] == '/') nm += 2;
  if (!strcmp(nm, ".")) nm = nm + 1;                 /* "." = Installationsort selbst */
  if (nm != c->name) memmove(c->name, nm, strlen(nm) + 1);
  size_t l = strlen(c->name);
  while (l > 1 && c->name[l - 1] == '/') c->name[--l] = 0;
  if (!safe_name(c->name)) { fprintf(stderr, "Pfad mit .. übersprungen: %s\n", c->name); c->skipent = 1; return; }
  mode_t fmt = c->mode & S_IFMT;
  if (fmt == S_IFREG && !opt_keep_ad) {          /* AppleDouble (._name) trägt xattrs/Resource Forks von name */
    const char *bn = strrchr(c->name, '/'); bn = bn ? bn + 1 : c->name;
    if (bn[0] == '.' && bn[1] == '_' && bn[2]) { g_appledouble++; c->skipent = 1; return; }
  }
  if (opt_list) {
    if (fmt == S_IFREG || fmt == S_IFDIR || fmt == S_IFLNK) record(relname(c), c->mode & 07777 | (fmt == S_IFDIR ? 040000 : fmt == S_IFLNK ? 0120000 : 0100000), fmt == S_IFREG ? c->filesize : 0);
    c->skipent = fmt != S_IFLNK; return;             /* Symlink-Ziel überspringt cp_entry_end */
  }
  free(c->path);
  size_t pl = strlen(prefix) + 1 + strlen(c->name) + 1;
  c->path = xmalloc(pl);
  snprintf(c->path, pl, "%s%s%s", prefix, c->name[0] ? "/" : "", c->name);
  if (!c->path[0]) strcpy(c->path, "/");   /* Wurzeleintrag "." bei Ziel / und Installationsort / (pkgbuild --root) */
  if (fmt == S_IFDIR) {
    struct stat st;
    if (stat(c->path, &st) == 0 && S_ISDIR(st.st_mode)) { c->skipent = 1; return; }   /* bleibt wie es ist */
    if (mkdir(c->path, 0700) < 0) {
      if (errno == ENOENT) { mkdirs(c->path); if (mkdir(c->path, 0700) < 0 && errno != EEXIST) die("mkdir %s: %s", c->path, strerror(errno)); }
      else if (errno != EEXIST) die("mkdir %s: %s", c->path, strerror(errno));
    }
    if (is_root) lchown(c->path, owner(c->path, 0), group(c->gid));
    if (ndirs == capdirs) { capdirs = capdirs ? capdirs * 2 : 1024; dirs = xrealloc(dirs, capdirs * sizeof *dirs); }
    dirs[ndirs++] = (struct dirrec){strdup(c->path), c->mode & 07777, (time_t)c->mtime};
    record(relname(c), (c->mode & 07777) | 040000, 0);
    g_dirs++; c->skipent = 1; return;
  }
  if (fmt == S_IFLNK) return;                         /* Ziel kommt als Daten */
  if (fmt != S_IFREG) { c->skipent = 1; return; }     /* Geräte, Sockets, FIFOs: keine in Paketen */
  if (c->nlink > 1) {
    struct hl *g = hl_find(c->dev, c->ino, 1, (int)c->nlink);
    if (g->data_path && (c->filesize == 0 || c->filesize == g->size)) {      /* odc bringt die Daten bei jedem Namen noch einmal mit */
      unlink(c->path);
      if (link(g->data_path, c->path) < 0 && errno == ENOENT) { mkdirs(c->path); link(g->data_path, c->path); }
      record(relname(c), c->mode & 07777 | 0100000, 0); g_links++; c->skipent = 1; return;
    }
  }
  unlink(c->path);
  c->fd = open(c->path, O_WRONLY | O_CREAT | O_EXCL, 0600);
  if (c->fd < 0 && errno == ENOENT) { mkdirs(c->path); c->fd = open(c->path, O_WRONLY | O_CREAT | O_EXCL, 0600); }
  if (c->fd < 0) die("%s: %s", c->path, strerror(errno));
}

static void cp_entry_end(struct cp *c) {
  mode_t fmt = c->mode & S_IFMT;
  if (c->fd >= 0) {
    if (is_root) fchown(c->fd, owner(c->path, c->mode), group(c->gid));
    fchmod(c->fd, c->mode & 07777);
    set_times(NULL, c->fd, (time_t)c->mtime, 0);
    close(c->fd); c->fd = -1;
    record(relname(c), (c->mode & 07777) | 0100000, c->filesize);
    if (c->nlink > 1) {
      struct hl *g = hl_find(c->dev, c->ino, 1, (int)c->nlink);
      if (c->filesize > 0) {
        free(g->data_path); g->data_path = strdup(c->path); g->size = c->filesize;
        for (int i = 0; i < g->ne; i++) {       /* früher leer angelegte Verweise auf die Datei mit Daten umlenken */
          unlink(g->empties[i]);
          if (link(g->data_path, g->empties[i]) < 0) fprintf(stderr, "link %s: %s\n", g->empties[i], strerror(errno));
          free(g->empties[i]);
        }
        free(g->empties); g->empties = NULL; g->ne = 0;
      } else {
        g->empties = xrealloc(g->empties, (g->ne + 1) * sizeof *g->empties);
        g->empties[g->ne++] = strdup(c->path);
        if (!g->data_path && g->ne == 1) { /* erste leere Datei dient bis zur Datenfassung als Platzhalter */ }
      }
    }
  } else if (fmt == S_IFLNK && !c->skipent) {
    c->linkbuf[c->linklen] = 0;
    if (opt_list) { return; }
    unlink(c->path);
    if (symlink(c->linkbuf, c->path) < 0 && errno == ENOENT) { mkdirs(c->path); symlink(c->linkbuf, c->path); }
    if (is_root) lchown(c->path, owner(c->path, 0), group(c->gid));
    set_times(c->path, -1, (time_t)c->mtime, 1);
    record(relname(c), 0120000 | (c->mode & 07777), 0);
  }
}

static int cp_data_chunk(struct cp *c, const unsigned char *p, size_t n) {
  mode_t fmt = c->mode & S_IFMT;
  if (fmt == S_IFLNK) {
    if (c->linklen + n < sizeof c->linkbuf - 1) { memcpy(c->linkbuf + c->linklen, p, n); c->linklen += n; }
  } else if (c->fd >= 0) {
    while (n) {
      ssize_t w = write(c->fd, p, n);
      if (w < 0) { if (errno == EINTR) continue; die("Schreibfehler %s: %s", c->path, strerror(errno)); }
      p += w; n -= w;
    }
  }
  return 0;
}

static int cp_feed(void *ctx, const unsigned char *p, size_t n) {
  struct cp *c = ctx;
  while (n > 0 && !c->trailer) {
    switch (c->st) {
    case S_HDR1:                                  /* 6 Byte Magic */
    case S_HDR2: {
      size_t take = c->need - c->have; if (take > n) take = n;
      memcpy(c->hdr + c->have, p, take); c->have += take; p += take; n -= take;
      if (c->have < c->need) break;
      if (c->st == S_HDR1) {
        if (!memcmp(c->hdr, "070707", 6)) { c->fmt = 0; c->need = 76; }
        else if (!memcmp(c->hdr, "070701", 6) || !memcmp(c->hdr, "070702", 6)) { c->fmt = 1; c->need = 110; }
        else { fprintf(stderr, "cpio: unbekannte Magic %.6s\n", c->hdr); return -1; }
        c->st = S_HDR2; break;
      }
      const unsigned char *h = c->hdr;
      if (c->fmt == 0) {
        c->dev = parse_num(h + 6, 6, 8); c->ino = parse_num(h + 12, 6, 8); c->mode = parse_num(h + 18, 6, 8);
        c->uid = parse_num(h + 24, 6, 8); c->gid = parse_num(h + 30, 6, 8); c->nlink = parse_num(h + 36, 6, 8);
        c->mtime = parse_num(h + 48, 11, 8); c->namesize = parse_num(h + 59, 6, 8); c->filesize = parse_num(h + 65, 11, 8);
      } else {
        c->ino = parse_num(h + 6, 8, 16); c->mode = parse_num(h + 14, 8, 16); c->uid = parse_num(h + 22, 8, 16);
        c->gid = parse_num(h + 30, 8, 16); c->nlink = parse_num(h + 38, 8, 16); c->mtime = parse_num(h + 46, 8, 16);
        c->filesize = parse_num(h + 54, 8, 16);
        c->dev = (parse_num(h + 62, 8, 16) << 20) ^ parse_num(h + 70, 8, 16);
        c->namesize = parse_num(h + 94, 8, 16);
      }
      if (c->namesize == 0 || c->namesize > 65536) { fprintf(stderr, "cpio: Namenslänge %llu\n", (unsigned long long)c->namesize); return -1; }
      if (c->namesize > c->namecap) { c->namecap = c->namesize + 64; c->name = xrealloc(c->name, c->namecap); }
      c->st = S_NAME; c->need = c->namesize; c->have = 0;
      break;
    }
    case S_NAME: {
      size_t take = c->need - c->have; if (take > n) take = n;
      memcpy(c->name + c->have, p, take); c->have += take; p += take; n -= take;
      if (c->have < c->need) break;
      c->name[c->namesize - 1] = 0;
      if (!strcmp(c->name, "TRAILER!!!")) { c->trailer = 1; break; }
      cp_entry_begin(c);
      c->remain = c->filesize;
      size_t pad = c->fmt ? (4 - ((110 + c->namesize) & 3)) & 3 : 0;
      if (pad) { c->st = S_SKIP; c->need = pad; c->after_skip = S_DATA; }
      else c->st = S_DATA;
      c->have = 0;
      if (c->st == S_DATA && c->remain == 0) { cp_entry_end(c); c->st = S_HDR1; c->need = 6; c->have = 0; }
      break;
    }
    case S_DATA: {
      size_t take = c->remain < n ? (size_t)c->remain : n;
      if (!c->skipent && cp_data_chunk(c, p, take) < 0) return -1;
      g_bytes += take;
      p += take; n -= take; c->remain -= take;
      if (c->remain == 0) {
        if (!c->skipent) cp_entry_end(c);
        size_t pad = c->fmt ? (4 - (c->filesize & 3)) & 3 : 0;
        if (pad) { c->st = S_SKIP; c->need = pad; c->after_skip = S_HDR1; }
        else c->st = S_HDR1, c->need = 6;
        c->have = 0;
      }
      break;
    }
    case S_SKIP: {
      size_t take = c->need - c->have; if (take > n) take = n;
      c->have += take; p += take; n -= take;
      if (c->have < c->need) break;
      c->have = 0;
      if (c->after_skip == S_DATA) {
        c->st = S_DATA;
        if (c->remain == 0) { if (!c->skipent) cp_entry_end(c); c->st = S_HDR1; c->need = 6; }
      } else { c->st = S_HDR1; c->need = 6; }
      break;
    }
    }
    if (g_bytes >= g_next_report) { fprintf(stderr, "  %llu MB, %llu Dateien\r", (unsigned long long)(g_bytes >> 20), (unsigned long long)g_files); g_next_report += 100ull << 20; }
  }
  return 0;
}

static int install_payload(const struct ent *e) {
  for (int i = 0; i < 65536; i++)                    /* Hardlinks gelten nur innerhalb einer Payload */
    for (struct hl *g; (g = hltab[i]);) {
      hltab[i] = g->next;
      for (int k = 0; k < g->ne; k++) free(g->empties[k]);
      free(g->empties); free(g->data_path); free(g);
    }
  struct cp *c = xmalloc(sizeof *c); memset(c, 0, sizeof *c);
  c->st = S_HDR1; c->need = 6; c->fd = -1;
  struct det d; memset(&d, 0, sizeof d); d.out = cp_feed; d.octx = c;
  reason = "damaged";
  int rc = ent_stream(e, det_feed, &d);
  det_free(&d);
  int incomplete = !c->trailer;
  if (rc == 0 && incomplete) { fprintf(stderr, "Payload endet ohne cpio-Trailer\n"); rc = -1; }
  /* Verzeichnisse zuletzt: Modi und Zeiten, innerste zuerst */
  for (size_t i = ndirs; i-- > 0;) {
    chmod(dirs[i].path, dirs[i].mode);
    set_times(dirs[i].path, -1, dirs[i].mtime, 0);
    free(dirs[i].path);
  }
  ndirs = 0;
  free(c->name); free(c->path); free(c);
  return rc;
}

/* ---------- Quittung ---------- */

static char *attr(const char *tag, const char *key) {      /* Attribut aus <pkg-info …> */
  char pat[64]; snprintf(pat, sizeof pat, " %s=\"", key);
  const char *p = strstr(tag, pat); if (!p) return NULL;
  p += strlen(pat);
  const char *q = strchr(p, '"'); if (!q) return NULL;
  char *out = xmalloc(q - p + 8); xml_text(out, q - p + 8, p, q - p);
  return out;
}
static void plist_str(FILE *f, const char *s) {
  for (; *s; s++) {
    if (*s == '&') fputs("&amp;", f); else if (*s == '<') fputs("&lt;", f); else if (*s == '>') fputs("&gt;", f); else fputc(*s, f);
  }
}

static int find_ent(const char *dir, const char *name) {
  char want[2048]; snprintf(want, sizeof want, "%s%s%s", dir, dir[0] ? "/" : "", name);
  for (int i = 0; i < nents; i++) {
    if (strcmp(ents[i].name, name)) continue;
    char *p = ent_path(i); int m = !strcmp(p, want); free(p);
    if (m) return i;
  }
  return -1;
}

static char *ent_text(int i) {
  struct mem m = {0};
  if (i < 0 || ent_stream(&ents[i], mem_sink, &m) < 0) { free(m.p); return NULL; }
  return m.p;
}

/* ---------- Teile eines Pakets ---------- */

struct comp {
  char dir[1024];                  /* Ordner im xar, "" bei einem einfachen Paket */
  char *id, *ver, *loc, pre[256], post[256];
  int payload, scripts;
  uint64_t size;                   /* Bytes auf der Platte */
};
static struct comp comps[256]; static int ncomps;

static char *tag_attr(const char *tag, const char *end, const char *key) {   /* Attribut nur aus diesem Tag */
  char *t = strndup(tag, end - tag), *v = attr(t, key);
  free(t);
  return v;
}

static void add_comp(const char *dir) {
  if (ncomps == 256) return;
  for (int i = 0; i < ncomps; i++) if (!strcmp(comps[i].dir, dir)) return;
  struct comp *c = &comps[ncomps];
  memset(c, 0, sizeof *c);
  snprintf(c->dir, sizeof c->dir, "%s", dir);
  int info = find_ent(dir, "PackageInfo");
  c->payload = find_ent(dir, "Payload");
  c->scripts = find_ent(dir, "Scripts");
  if (info < 0 && c->payload < 0) return;
  strcpy(c->pre, "preinstall"); strcpy(c->post, "postinstall");
  char *x = ent_text(info);
  if (info >= 0 && !x) die("PackageInfo lässt sich nicht lesen");
  if (c->payload >= 0) c->size = ents[c->payload].size;
  for (char *t = x; t && (t = strchr(t, '<')); t++) {
    char *e = strchr(t, '>'), *v;
    if (!e) break;
    if (!strncmp(t, "<pkg-info ", 10)) { c->id = tag_attr(t, e, "identifier"); c->ver = tag_attr(t, e, "version"); c->loc = tag_attr(t, e, "install-location"); }
    else if (!strncmp(t, "<payload ", 9) && (v = tag_attr(t, e, "installKBytes"))) { c->size = strtoull(v, NULL, 10) * 1024; free(v); }
    else if ((!strncmp(t, "<preinstall ", 12) || !strncmp(t, "<postinstall ", 13)) && (v = tag_attr(t, e, "file"))) {
      const char *f = !strncmp(v, "./", 2) ? v + 2 : v;
      if (*f && safe_name(f) && *f != '/') snprintf(t[2] == 'r' ? c->pre : c->post, sizeof c->pre, "%s", f);
      free(v);
    }
  }
  free(x);
  if (!c->loc || !*c->loc) { free(c->loc); c->loc = strdup("/"); }
  if (!safe_name(c->loc)) die("Installationsort %s", c->loc);
  ncomps++;
}

/* Distribution: <choice> nennt mit <pkg-ref id> ihre Teile, ein <pkg-ref id>#teil.pkg</pkg-ref> sagt, wo im Archiv das Teil liegt */
static void read_distribution(const char *x) {
  struct ref { char *id, *file; int choice; } refs[512];
  int nrefs = 0, choices = 0, on = 1, inside = 0;
  for (const char *t = x; (t = strchr(t, '<')); t++) {
    if (!strncmp(t, "<!--", 4)) { t = strstr(t, "-->"); if (!t) break; continue; }
    const char *e = strchr(t, '>');
    if (!e) break;
    if (!strncmp(t, "<choice ", 8)) {
      on = 1; choices++; inside = e[-1] != '/';
      const char *keys[] = { "start_selected", "selected" };
      for (int k = 0; k < 2; k++) {
        char *v = tag_attr(t, e, keys[k]);
        if (v) { on = strcmp(v, "false") && strcmp(v, "0") && strcmp(v, "no"); free(v); break; }
      }
    } else if (!strncmp(t, "</choice>", 9)) inside = 0;
    else if (!strncmp(t, "<pkg-ref ", 9) && nrefs < 512) {
      struct ref *f = &refs[nrefs];
      f->id = tag_attr(t, e, "id"); f->file = NULL; f->choice = inside ? on ? 1 : -1 : 0;
      const char *end = e[-1] == '/' ? NULL : strstr(e, "</pkg-ref>");
      if (!f->id) continue;
      if (end) {
        char buf[1024], *o = buf; const char *q = e + 1;
        while (q < end && strchr(" \t\r\n#", *q)) q++;
        if (!strncmp(q, "file:", 5)) q += 5;
        while (!strncmp(q, "./", 2)) q += 2;
        for (; q < end && *q != '<' && o < buf + sizeof buf - 1; q++) {
          char h[3] = { q[1], q[1] ? q[2] : 0, 0 };
          if (*q == '%' && strspn(h, "0123456789abcdefABCDEF") == 2) *o++ = (char)strtoul(h, NULL, 16), q += 2;
          else *o++ = *q;
        }
        while (o > buf && strchr(" \t\r\n", o[-1])) o--;
        *o = 0;
        if (buf[0]) f->file = strdup(buf);
      }
      nrefs++;
    }
    t = e;
  }
  for (int i = 0; i < nrefs; i++) {
    if (refs[i].choice != (choices ? 1 : 0) && !(choices == 0 && refs[i].file)) continue;
    for (int k = 0; k < nrefs; k++)
      if (refs[k].file && !strcmp(refs[k].id, refs[i].id)) add_comp(refs[k].file);
  }
  for (int i = 0; i < nrefs; i++) { free(refs[i].id); free(refs[i].file); }
}

/* ---------- Skripte ---------- */

static void remove_scripts(void) {
  if (!scriptdir[0]) return;
  char *argv[] = { "/bin/rm", "-rf", scriptdir, NULL };
  pid_t pid; int st;
  if (posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) == 0) waitpid(pid, &st, 0);
  scriptdir[0] = 0;
}

/* wie macOS: $1 Paket, $2 Installationsort, $3 Zielvolume, $4 Wurzel des laufenden Systems. 0 gut, sonst gescheitert */
static int run_script(const char *file, const char *kind, const char *pkg, const char *dest) {
  char path[PATH_MAX * 2], real[PATH_MAX], vars[14][PATH_MAX + 32];
  const char *volume = target[0] ? target : "/";
  struct stat st; pid_t pid; int status, n = 0;
  snprintf(path, sizeof path, "%s/%s", scriptdir, file);
  if (stat(path, &st) < 0 || !S_ISREG(st.st_mode)) return 0;
  chmod(path, 0755);
  if (!realpath(pkg, real)) snprintf(real, sizeof real, "%s", pkg);
  struct passwd *pw = getpwuid(person ? person : getuid());
#define VAR(k, v) snprintf(vars[n++], sizeof vars[0], k "=%s", v)
  VAR("PATH", "/usr/bin:/bin:/usr/sbin:/sbin:/usr/libexec"); VAR("LANG", "en_US.UTF-8"); VAR("SHELL", "/bin/sh");
  VAR("HOME", pw ? pw->pw_dir : "/var/root"); VAR("USER", pw ? pw->pw_name : "root"); VAR("LOGNAME", pw ? pw->pw_name : "root");
  VAR("SCRIPT_NAME", kind); VAR("PACKAGE_PATH", real); VAR("DSTROOT", dest); VAR("DSTVOLUME", volume);
  VAR("INSTALLER_TEMP", scriptdir); VAR("INSTALLER_SECURE_TEMP", scriptdir); VAR("SHARED_INSTALLER_TEMP", scriptdir); VAR("COMMAND_LINE_INSTALL", "1");
  char *env[15] = {0}; for (int i = 0; i < n; i++) env[i] = vars[i];
  char *argv[] = { "/bin/sh", path, real, (char *)dest, (char *)volume, "/", NULL };
  char log[PATH_MAX]; snprintf(log, sizeof log, "%s/var/log/install.log", target);
  mkdirs(log);
  int out = open(log, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
  if (out >= 0) dprintf(out, "== %s: %s\n", real, kind);
  posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_adddup2(&fa, out >= 0 ? out : 2, 1); posix_spawn_file_actions_adddup2(&fa, out >= 0 ? out : 2, 2);
  int cwd = open(".", O_RDONLY | O_CLOEXEC);
  chdir(scriptdir);
  int err = posix_spawn(&pid, path, &fa, NULL, argv + 1, env);
  if (err) err = posix_spawn(&pid, "/bin/sh", &fa, NULL, argv, env);      /* ohne brauchbares #! */
  if (cwd >= 0) { fchdir(cwd); close(cwd); }
  posix_spawn_file_actions_destroy(&fa);
  if (!err) { while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {} err = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status); }
  if (out >= 0) { dprintf(out, "== %s: %d\n", kind, err); close(out); }
  if (err) fprintf(stderr, "%s endet mit %d, siehe %s\n", kind, err, log);
  return err;
}

static void unpack_scripts(const struct comp *c, const char *pkg) {
  if (c->scripts < 0 || opt_noscripts || opt_list) return;
  if (ents[c->scripts].dir) { fprintf(stderr, "Skripte als Ordner im xar: %s\n", pkg); return; }
  reason = "write";
  snprintf(scriptdir, sizeof scriptdir, "%s/clokeos-pkg.XXXXXX", is_root ? "/var/db" : getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
  if (!mkdtemp(scriptdir)) { scriptdir[0] = 0; die("Ordner für Skripte: %s", strerror(errno)); }
  snprintf(prefix, sizeof prefix, "%s", scriptdir);
  FILE *keep = flist; flist = NULL;
  if (install_payload(&ents[c->scripts]) < 0) die("Skripte lassen sich nicht lesen");
  flist = keep;
}

/* ---------- Installieren ---------- */

static void write_receipt(const struct comp *c, const char *pkg) {
  char path[PATH_MAX], date[40]; time_t now = time(NULL);
  snprintf(path, sizeof path, "%s/var/db/receipts/%s.plist", target, c->id);
  FILE *f = fopen(path, "w");
  if (!f) die("%s: %s", path, strerror(errno));
  strftime(date, sizeof date, "%Y-%m-%dT%H:%M:%SZ", gmtime(&now));
  const char *base = strrchr(pkg, '/'); base = base ? base + 1 : pkg;
  fputs("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n<dict>\n", f);
  fprintf(f, "\t<key>InstallDate</key>\n\t<date>%s</date>\n", date);
  const char *kv[][2] = { { "InstallPrefixPath", c->loc }, { "InstallProcessName", "clokeos-pkginstall" }, { "PackageFileName", base },
                          { "PackageIdentifier", c->id }, { "PackageVersion", c->ver ? c->ver : "" } };
  for (int i = 0; i < 5; i++) { fprintf(f, "\t<key>%s</key>\n\t<string>", kv[i][0]); plist_str(f, kv[i][1]); fputs("</string>\n", f); }
  fputs("</dict>\n</plist>\n", f);
  fclose(f);
}

static void install_comp(const struct comp *c, const char *pkg) {
  char dest[PATH_MAX], recpath[PATH_MAX];
  const char *id = c->id && *c->id && !strchr(c->id, '/') ? c->id : NULL;      /* die Kennung wird ein Dateiname */
  snprintf(dest, sizeof dest, "%s%s%s", target, c->loc[0] == '/' ? "" : "/", c->loc);
  size_t pl = strlen(dest); while (pl > 0 && dest[pl - 1] == '/') dest[--pl] = 0;
  fprintf(stderr, "Paket %s %s -> %s (%llu MB)\n", id ? id : "(ohne Kennung)", c->ver ? c->ver : "", pl ? dest : "/", (unsigned long long)(c->size >> 20));
  unpack_scripts(c, pkg);
  if (scriptdir[0]) {
    reason = "script"; errno = 0;
    if (run_script(c->pre, "preinstall", pkg, pl ? dest : "/")) die("preinstall ist gescheitert");
  }
  reason = "write";
  snprintf(prefix, sizeof prefix, "%s", dest);
  flist = NULL;
  if (!opt_list && id) {
    snprintf(recpath, sizeof recpath, "%s/var/db/receipts/%s.files", target, id);
    mkdirs(recpath);
    flist = fopen(recpath, "w");
  }
  if (c->payload >= 0) {
    if (!opt_list && pl) { char tmp[PATH_MAX]; snprintf(tmp, sizeof tmp, "%s/x", prefix); mkdirs(tmp); }   /* Installationsort anlegen */
    g_files = g_bytes = g_dirs = g_links = g_appledouble = 0;
    errno = 0;
    if (install_payload(&ents[c->payload]) < 0) die("Installation von %s fehlgeschlagen", id ? id : c->dir);
    fprintf(stderr, "%llu Einträge (%llu Verzeichnisse, %llu Hardlinks, %llu AppleDouble-Dateien übersprungen), %llu MB\n", (unsigned long long)g_files,
            (unsigned long long)g_dirs, (unsigned long long)g_links, (unsigned long long)g_appledouble, (unsigned long long)(g_bytes >> 20));
  }
  if (flist) fclose(flist);
  flist = NULL;
  if (scriptdir[0] && run_script(c->post, "postinstall", pkg, pl ? dest : "/") && opt_progress) printf("SCRIPT %s\n", id ? id : "postinstall");
  remove_scripts();
  reason = "write";
  if (!opt_list && id) write_receipt(c, pkg);
}

int main(int argc, char **argv) {
  const char *pkg = NULL;
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);     /* auch die Skripte erben die Maske */
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-target") && i + 1 < argc) snprintf(target, sizeof target, "%s", argv[++i]);
    else if (!strcmp(argv[i], "-n")) opt_list = 1;
    else if (!strcmp(argv[i], "-v")) opt_verbose = 1;
    else if (!strcmp(argv[i], "-info")) opt_info = 1;
    else if (!strcmp(argv[i], "-progress")) opt_progress = 1;
    else if (!strcmp(argv[i], "-noscripts")) opt_noscripts = 1;
    else if (!strcmp(argv[i], "-appledouble")) opt_keep_ad = 1;
    else if (argv[i][0] == '-' && argv[i][1]) die("unbekannte Option %s", argv[i]);
    else pkg = argv[i];
  }
  if (!pkg) { fprintf(stderr, "Aufruf: clokeos-pkginstall [-target /] [-n] [-v] [-info] [-progress] [-noscripts] [-appledouble] <paket.pkg>\n"); return 2; }
  size_t tl = strlen(target); while (tl > 0 && target[tl - 1] == '/') target[--tl] = 0;   /* "/" wird "" */
  is_root = geteuid() == 0;
  if (is_root && getenv("SUDO_UID")) person = (uid_t)strtoul(getenv("SUDO_UID"), NULL, 10);
  snprintf(appdir, sizeof appdir, "%s/Applications/", target);

  reason = "unsupported";
  pkgfd = open(pkg, O_RDONLY | O_CLOEXEC);
  if (pkgfd < 0) die("%s: %s", pkg, strerror(errno));
  unsigned char h[28];
  errno = 0;
  pread_full(h, 28, 0);
  if (memcmp(h, "xar!", 4)) die("%s ist kein xar-Paket", pkg);
  reason = "damaged";
  uint32_t hsz = h[4] << 8 | h[5];
  uint64_t clen = be64(h + 8), ulen = be64(h + 16);
  if (hsz < 28 || clen > (1u << 30) || ulen > (1u << 30)) die("xar-Kopf unplausibel");
  heap = hsz + clen;
  unsigned char *ctoc = xmalloc(clen);
  pread_full(ctoc, clen, hsz);
  struct mem toc = {0};
  struct zs z; zs_init(&z, mem_sink, &toc);
  if (zs_feed(&z, ctoc, clen) < 0 || !toc.p) die("TOC lässt sich nicht entpacken");
  zs_free(&z); free(ctoc);
  parse_toc(toc.p, toc.n);

  char *dist = ent_text(find_ent("", "Distribution"));
  if (dist) read_distribution(dist);
  free(dist);
  if (!ncomps) add_comp("");                    /* ein einfaches Paket */
  if (!ncomps)                                  /* Distribution hilft nicht: alles, was ein Teil ist */
    for (int i = 0; i < nents; i++)
      if (ents[i].dir && ents[i].parent < 0) add_comp(ents[i].name);
  if (!ncomps) { reason = "unsupported"; die("keine Payload im Paket"); }

  uint64_t size = 0; int scripts = 0;
  for (int i = 0; i < ncomps; i++) {
    size += comps[i].size;
    scripts += comps[i].scripts >= 0;
    if (comps[i].payload >= 0) g_total += ents[comps[i].payload].len;
    if (comps[i].scripts >= 0 && !opt_noscripts) g_total += ents[comps[i].scripts].len;
    if (opt_info) printf("PACKAGE %s %s\n", comps[i].id ? comps[i].id : "-", comps[i].ver ? comps[i].ver : "-");
  }
  if (opt_info) { printf("SCRIPTS %d\nSIZE %llu\n", scripts, (unsigned long long)size); return 0; }
  struct statfs fs;
  if (!opt_list && statfs(target[0] ? target : "/", &fs) == 0 && size > (uint64_t)fs.f_bavail * fs.f_bsize) { reason = "space"; die("zu wenig Platz: %llu MB nötig", (unsigned long long)(size >> 20)); }
  for (int i = 0; i < ncomps; i++) install_comp(&comps[i], pkg);
  if (opt_progress) puts("PROGRESS 1000\nDONE");
  return 0;
}
