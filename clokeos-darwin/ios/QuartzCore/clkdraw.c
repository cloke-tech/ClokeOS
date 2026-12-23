/* Software-Compositor für iOS-Apps (clkdraw.h). Gleichmäßige Zeilen laufen ohne Deckungspuffer durch, nur Zeilen in Ecken und an
 * gebrochenen Kanten rechnen je Pixel. */
#include "clkdraw.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define MAXW 16384
static inline int imin(int a, int b) { return a < b ? a : b; }
static inline int imax(int a, int b) { return a > b ? a : b; }
static inline double clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

clk_irect clk_isect(clk_irect a, clk_irect b) {
    clk_irect r = {imax(a.x0, b.x0), imax(a.y0, b.y0), imin(a.x1, b.x1), imin(a.y1, b.y1)};
    return r;
}
bool clk_iempty(clk_irect r) { return r.x1 <= r.x0 || r.y1 <= r.y0; }

clk_mat clk_mat_mul(clk_mat p, clk_mat q) {
    clk_mat r;
    r.a = p.a * q.a + p.b * q.c + p.g * q.tx;  r.b = p.a * q.b + p.b * q.d + p.g * q.ty;  r.g = p.a * q.g + p.b * q.h + p.g * q.i;
    r.c = p.c * q.a + p.d * q.c + p.h * q.tx;  r.d = p.c * q.b + p.d * q.d + p.h * q.ty;  r.h = p.c * q.g + p.d * q.h + p.h * q.i;
    r.tx = p.tx * q.a + p.ty * q.c + p.i * q.tx; r.ty = p.tx * q.b + p.ty * q.d + p.i * q.ty; r.i = p.tx * q.g + p.ty * q.h + p.i * q.i;
    return r;
}
bool clk_mat_inv(clk_mat m, clk_mat *o) {
    double A = m.d * m.i - m.h * m.ty, B = -(m.c * m.i - m.h * m.tx), C = m.c * m.ty - m.d * m.tx;
    double det = m.a * A + m.b * B + m.g * C;
    if (fabs(det) < 1e-12) return false;
    double k = 1 / det;
    o->a = A * k;  o->b = -(m.b * m.i - m.g * m.ty) * k;  o->g = (m.b * m.h - m.g * m.d) * k;
    o->c = B * k;  o->d = (m.a * m.i - m.g * m.tx) * k;   o->h = -(m.a * m.h - m.g * m.c) * k;
    o->tx = C * k; o->ty = -(m.a * m.ty - m.b * m.tx) * k; o->i = (m.a * m.d - m.b * m.c) * k;
    return true;
}
bool clk_mat_affine(const clk_mat *m) { return fabs(m->g) < 1e-9 && fabs(m->h) < 1e-9 && fabs(m->i - 1) < 1e-9; }
bool clk_mat_simple(const clk_mat *m) {
    return clk_mat_affine(m) && fabs(m->b) < 1e-7 && fabs(m->c) < 1e-7 && m->a > 0 && m->d > 0;
}
void clk_mat_apply(const clk_mat *m, double x, double y, double *X, double *Y) {
    double w = x * m->g + y * m->h + m->i;
    if (w < 1e-6) w = 1e-6;
    *X = (x * m->a + y * m->c + m->tx) / w;
    *Y = (x * m->b + y * m->d + m->ty) / w;
}
static int toint(double v) { return v < -1e6 ? -1000000 : v > 1e6 ? 1000000 : (int)v; }
clk_irect clk_mat_bounds(const clk_mat *m, double x, double y, double w, double h) {
    double x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
    for (int k = 0; k < 4; k++) {
        double X, Y;
        clk_mat_apply(m, x + (k & 1 ? w : 0), y + (k & 2 ? h : 0), &X, &Y);
        x0 = fmin(x0, X); x1 = fmax(x1, X); y0 = fmin(y0, Y); y1 = fmax(y1, Y);
    }
    clk_irect r = {toint(floor(x0 + 1e-4)), toint(floor(y0 + 1e-4)), toint(ceil(x1 - 1e-4)), toint(ceil(y1 - 1e-4))};
    return r;
}

/* --- Pixel ------------------------------------------------------------------------------------------------------------------ */
static inline uint32_t mul8(uint32_t c, uint32_t a) {   /* alle vier Kanäle mal a/255 */
    uint32_t rb = (c & 0xff00ff) * a + 0x800080, ag = ((c >> 8) & 0xff00ff) * a + 0x800080;
    rb = (rb + ((rb >> 8) & 0xff00ff)) >> 8 & 0xff00ff;
    ag = (ag + ((ag >> 8) & 0xff00ff)) & 0xff00ff00;
    return rb | ag;
}
static inline uint32_t over(uint32_t d, uint32_t s) {
    uint32_t a = s >> 24;
    return a == 255 ? s : a == 0 && s == 0 ? d : s + mul8(d, 255 - a);
}
static inline uint32_t pack(const double c[4], double alpha) {
    double a = clamp01(c[3] * alpha);
    uint32_t A = (uint32_t)(a * 255 + .5), R = (uint32_t)(clamp01(c[0]) * a * 255 + .5), G = (uint32_t)(clamp01(c[1]) * a * 255 + .5),
             B = (uint32_t)(clamp01(c[2]) * a * 255 + .5);
    return A << 24 | R << 16 | G << 8 | B;
}

/* --- Deckung ---------------------------------------------------------------------------------------------------------------- */
static inline float rr_cov(const clk_rrect *q, float px, float py) {   /* px,py: Pixelmitte */
    float cx = fminf(clamp01(px + .5f - q->x0), clamp01(q->x1 - px + .5f)), cy = fminf(clamp01(py + .5f - q->y0), clamp01(q->y1 - py + .5f));
    float c = cx * cy;
    if (c <= 0) return 0;
    float mx = (q->x0 + q->x1) / 2, my = (q->y0 + q->y1) / 2;
    float r = q->r[(px > mx ? 1 : 0) + (py > my ? 2 : 0)];
    if (r > 0) {
        float dx = px < mx ? q->x0 + r - px : px - (q->x1 - r), dy = py < my ? q->y0 + r - py : py - (q->y1 - r);
        if (dx > 0 && dy > 0) c = fminf(c, clamp01(r - sqrtf(dx * dx + dy * dy) + .5f));
    }
    return c;
}
/* multipliziert Zeile y in cov[x0..x1) mit q; false: Zeile leer. *full bleibt wahr, solange die Zeile ganz gedeckt ist (cov ungenutzt) */
static bool rr_row(const clk_rrect *q, int y, int *px0, int *px1, float *cov, bool *full) {
    float cy = y + .5f;
    if (cy <= q->y0 - .5f || cy >= q->y1 + .5f) return false;
    int x0 = imax(*px0, toint(floorf(q->x0 + 1e-3f))), x1 = imin(*px1, toint(ceilf(q->x1 - 1e-3f)));
    if (x1 <= x0) return false;
    float top = fmaxf(q->r[0], q->r[1]), bot = fmaxf(q->r[2], q->r[3]);
    bool corner = cy < q->y0 + top || cy > q->y1 - bot;
    bool edge = y < q->y0 - 1e-3f || y + 1 > q->y1 + 1e-3f || fabsf(q->x0 - roundf(q->x0)) > 1e-3f || fabsf(q->x1 - roundf(q->x1)) > 1e-3f;
    if (corner || edge) {
        if (*full) { for (int x = x0; x < x1; x++) cov[x - *px0] = 1; *full = false; }
        /* Mitte der Zeile ist gleichmäßig: nur die Enden einzeln rechnen */
        float rl = fmaxf(q->r[0], q->r[2]) + 1.5f, rr = fmaxf(q->r[1], q->r[3]) + 1.5f;
        int l = imax(x0, imin(x1, toint(ceilf(q->x0 + rl)))), r = imax(l, imin(x1, toint(floorf(q->x1 - rr))));
        for (int x = x0; x < l; x++) cov[x - *px0] *= rr_cov(q, x + .5f, cy);
        if (r > l) {
            float c = rr_cov(q, (l + r) / 2 + .5f, cy);
            if (c < 1) for (int x = l; x < r; x++) cov[x - *px0] *= c;
        }
        for (int x = r; x < x1; x++) cov[x - *px0] *= rr_cov(q, x + .5f, cy);
    }
    if (!*full && x0 > *px0) memmove(cov, cov + (x0 - *px0), (size_t)(x1 - x0) * sizeof(float));
    *px0 = x0; *px1 = x1;
    return true;
}
static bool clip_row(const clk_clip *c, int y, int *x0, int *x1, float *cov, bool *full) {
    for (int i = 0; i < c->n; i++)
        if (!rr_row(&c->rr[i], y, x0, x1, cov, full)) return false;
    return true;
}
static clk_irect limit(const clk_target *t, const clk_clip *c) {
    clk_irect r = {t->ox, t->oy, t->ox + t->w, t->oy + t->h};
    return clk_isect(r, c->r);
}
static clk_rrect dev_rr(const clk_mat *m, double x, double y, double w, double h, const float r[4]) {
    clk_rrect q = {(float)(x * m->a + m->tx), (float)(y * m->d + m->ty), (float)((x + w) * m->a + m->tx), (float)((y + h) * m->d + m->ty), {0}};
    double s = fmin(m->a, m->d), lim = fmin(q.x1 - q.x0, q.y1 - q.y0) / 2;
    if (r) for (int i = 0; i < 4; i++) q.r[i] = (float)fmax(0, fmin(r[i] * s, lim));
    return q;
}
/* Abstand (in Gerätepixeln, innen positiv) zum Rundrechteck in Ebenenkoordinaten, für gedrehte Ebenen */
static double rr_dist(double x, double y, double w, double h, const float r[4], double px, double py) {
    double hw = w / 2, hh = h / 2, qx = px - x - hw, qy = py - y - hh;
    double rad = r ? r[(qx > 0 ? 1 : 0) + (qy > 0 ? 2 : 0)] : 0;
    rad = fmin(rad, fmin(hw, hh));
    double dx = fabs(qx) - hw + rad, dy = fabs(qy) - hh + rad;
    return rad - (fmin(fmax(dx, dy), 0) + hypot(fmax(dx, 0), fmax(dy, 0)));
}

typedef struct { double x, y, w, h; const float *r; double bw; uint32_t col; const clk_image *im; double sx, sy, sw, sh; const double *tint;
                 double alpha; bool nearest; } clk_src;

static inline uint32_t samp(const clk_image *im, int x, int y) {
    return im->px[(size_t)(y < 0 ? 0 : y >= im->h ? im->h - 1 : y) * im->stride + (x < 0 ? 0 : x >= im->w ? im->w - 1 : x)];
}
static inline uint32_t lerp8(uint32_t a, uint32_t b, uint32_t f) {   /* f 0..256 */
    uint32_t rb = (((a & 0xff00ff) * (256 - f) + (b & 0xff00ff) * f) >> 8) & 0xff00ff;
    uint32_t ag = (((a >> 8) & 0xff00ff) * (256 - f) + ((b >> 8) & 0xff00ff) * f) & 0xff00ff00;
    return rb | ag;
}
static inline uint32_t bilinear(const clk_image *im, double u, double v) {
    u -= .5; v -= .5;
    double fu = floor(u), fv = floor(v);
    int x = toint(fu), y = toint(fv);
    uint32_t fx = (uint32_t)((u - fu) * 256), fy = (uint32_t)((v - fv) * 256);
    return lerp8(lerp8(samp(im, x, y), samp(im, x + 1, y), fx), lerp8(samp(im, x, y + 1), samp(im, x + 1, y + 1), fx), fy);
}

/* beliebige Abbildung: je Pixel zurückrechnen */
static void draw_general(clk_target *t, const clk_clip *clip, const clk_mat *m, const clk_src *s) {
    clk_mat inv;
    if (!clk_mat_inv(*m, &inv)) return;
    clk_irect b = clk_mat_bounds(m, s->x, s->y, s->w, s->h);
    b.x0--; b.y0--; b.x1++; b.y1++;
    b = clk_isect(b, limit(t, clip));
    if (clk_iempty(b) || b.x1 - b.x0 > MAXW) return;
    float *cov = malloc((size_t)(b.x1 - b.x0 + 1) * sizeof(float));
    double scale = sqrt(fabs(m->a * m->d - m->b * m->c));
    if (!(scale > 1e-6)) scale = 1;
    for (int y = b.y0; y < b.y1; y++) {
        int x0 = b.x0, x1 = b.x1; bool full = true;
        if (!clip_row(clip, y, &x0, &x1, cov, &full)) continue;
        uint32_t *d = t->px + (size_t)(y - t->oy) * t->stride - t->ox;
        for (int x = x0; x < x1; x++) {
            double X = x + .5, Y = y + .5, W = X * inv.g + Y * inv.h + inv.i;
            if (W * (inv.i >= 0 ? 1 : -1) <= 0 && fabs(W) < 1e-9) continue;
            double lx = (X * inv.a + Y * inv.c + inv.tx) / W, ly = (X * inv.b + Y * inv.d + inv.ty) / W;
            double dist = rr_dist(s->x, s->y, s->w, s->h, s->r, lx, ly) * scale;
            double c = clamp01(dist + .5);
            if (s->bw > 0) c -= clamp01(dist - s->bw * scale + .5);
            if (c <= 0) continue;
            if (!full) c *= cov[x - x0];
            uint32_t p = s->col;
            if (s->im) {
                double u = s->sx + (lx - s->x) / s->w * s->sw, v = s->sy + (ly - s->y) / s->h * s->sh;
                p = s->nearest ? samp(s->im, toint(floor(u)), toint(floor(v))) : bilinear(s->im, u, v);
                if (s->tint) p = mul8(s->col, p >> 24);
                c *= s->tint ? 1 : s->alpha;
            }
            uint32_t a = (uint32_t)(c * 255 + .5);
            d[x] = over(d[x], a >= 255 ? p : mul8(p, a));
        }
    }
    free(cov);
}

static void span_solid(uint32_t *d, int n, uint32_t c) {
    uint32_t a = c >> 24;
    if (a == 255) { for (int i = 0; i < n; i++) d[i] = c; return; }
    for (int i = 0; i < n; i++) d[i] = c + mul8(d[i], 255 - a);
}

void clk_fill(clk_target *t, const clk_clip *clip, const clk_mat *m, double x, double y, double w, double h, const float r[4],
              const double rgba[4], double alpha) {
    if (w <= 0 || h <= 0) return;
    uint32_t c = pack(rgba, alpha);
    if (!(c >> 24)) return;
    if (!clk_mat_simple(m)) {
        clk_src s = {x, y, w, h, r, 0, c, NULL, 0, 0, 0, 0, NULL, 1, false};
        draw_general(t, clip, m, &s);
        return;
    }
    clk_rrect q = dev_rr(m, x, y, w, h, r);
    clk_irect b = clk_isect(clk_mat_bounds(m, x, y, w, h), limit(t, clip));
    if (clk_iempty(b) || b.x1 - b.x0 > MAXW) return;
    float *cov = malloc((size_t)(b.x1 - b.x0 + 1) * sizeof(float));
    for (int yy = b.y0; yy < b.y1; yy++) {
        int x0 = b.x0, x1 = b.x1; bool full = true;
        if (!clip_row(clip, yy, &x0, &x1, cov, &full) || !rr_row(&q, yy, &x0, &x1, cov, &full)) continue;
        uint32_t *d = t->px + (size_t)(yy - t->oy) * t->stride + (x0 - t->ox);
        if (full) { span_solid(d, x1 - x0, c); continue; }
        for (int i = 0; i < x1 - x0; i++) {
            uint32_t a = (uint32_t)(cov[i] * 255 + .5f);
            if (a) d[i] = over(d[i], a >= 255 ? c : mul8(c, a));
        }
    }
    free(cov);
}

void clk_stroke(clk_target *t, const clk_clip *clip, const clk_mat *m, double x, double y, double w, double h, const float r[4],
                double bw, const double rgba[4], double alpha) {
    if (w <= 0 || h <= 0 || bw <= 0) return;
    uint32_t c = pack(rgba, alpha);
    if (!(c >> 24)) return;
    bool round = r && (r[0] > 0 || r[1] > 0 || r[2] > 0 || r[3] > 0);
    if (!round && clk_mat_simple(m)) {   /* vier Rechtecke */
        bw = fmin(bw, fmin(w, h) / 2);
        clk_fill(t, clip, m, x, y, w, bw, NULL, rgba, alpha);
        clk_fill(t, clip, m, x, y + h - bw, w, bw, NULL, rgba, alpha);
        clk_fill(t, clip, m, x, y + bw, bw, h - 2 * bw, NULL, rgba, alpha);
        clk_fill(t, clip, m, x + w - bw, y + bw, bw, h - 2 * bw, NULL, rgba, alpha);
        return;
    }
    clk_src s = {x, y, w, h, r, bw, c, NULL, 0, 0, 0, 0, NULL, 1, false};
    draw_general(t, clip, m, &s);
}

void clk_blit(clk_target *t, const clk_clip *clip, const clk_mat *m, const clk_image *im, double sx, double sy, double sw, double sh,
              double x, double y, double w, double h, const float r[4], const double *tint, double alpha, bool nearest) {
    if (w <= 0 || h <= 0 || sw <= 0 || sh <= 0 || !im || !im->px || alpha <= 0) return;
    uint32_t col = tint ? pack(tint, alpha) : 0;
    clk_src s = {x, y, w, h, r, 0, col, im, sx, sy, sw, sh, tint, alpha, nearest};
    if (!clk_mat_simple(m)) { draw_general(t, clip, m, &s); return; }
    double kx = sw / (w * m->a), ky = sh / (h * m->d);   /* Quellpixel je Gerätepixel */
    clk_rrect q = dev_rr(m, x, y, w, h, r);
    bool unit = fabs(kx - 1) < 1e-3 && fabs(ky - 1) < 1e-3;
    if (unit) {   /* 1:1: auf ganze Pixel setzen, damit Schrift scharf bleibt */
        float dx = roundf(q.x0) - q.x0, dy = roundf(q.y0) - q.y0;
        q.x0 += dx; q.x1 = roundf(q.x1 + dx); q.y0 += dy; q.y1 = roundf(q.y1 + dy);
    }
    clk_irect b = {toint(floorf(q.x0 + 1e-3f)), toint(floorf(q.y0 + 1e-3f)), toint(ceilf(q.x1 - 1e-3f)), toint(ceilf(q.y1 - 1e-3f))};
    b = clk_isect(b, limit(t, clip));
    if (clk_iempty(b) || b.x1 - b.x0 > MAXW) return;
    float *cov = malloc((size_t)(b.x1 - b.x0 + 1) * sizeof(float));
    uint32_t A = (uint32_t)(clamp01(alpha) * 255 + .5);
    /* Verkleinern um mehr als 1,5: Mittelwert über ein Raster aus Proben statt nur vier Nachbarn */
    int nx = nearest ? 1 : imin(8, imax(1, (int)ceil(kx - .5))), ny = nearest ? 1 : imin(8, imax(1, (int)ceil(ky - .5)));
    for (int yy = b.y0; yy < b.y1; yy++) {
        int x0 = b.x0, x1 = b.x1; bool full = true;
        if (!clip_row(clip, yy, &x0, &x1, cov, &full) || !rr_row(&q, yy, &x0, &x1, cov, &full)) continue;
        uint32_t *d = t->px + (size_t)(yy - t->oy) * t->stride + (x0 - t->ox);
        int n = x1 - x0;
        const uint32_t *row = NULL; int iu = 0;
        if (unit) {
            int iv = toint(floor(sy + 1e-6)) + yy - (int)q.y0;
            iu = toint(floor(sx + 1e-6)) + x0 - (int)q.x0;
            if (iv < 0 || iv >= im->h) continue;
            if (iu < 0) { d -= iu; n += iu; if (!full && n > 0) memmove(cov, cov - iu, (size_t)n * sizeof(float)); iu = 0; }
            if (iu + n > im->w) n = im->w - iu;
            if (n <= 0) continue;
            row = im->px + (size_t)iv * im->stride + iu;
            if (full && !tint && A == 255) {
                for (int i = 0; i < n; i++) { uint32_t p = row[i], a = p >> 24; d[i] = p + mul8(d[i], 255 - a); }
                continue;
            }
        }
        double v = sy + (yy + .5 - q.y0) * ky;
        for (int i = 0; i < n; i++) {
            uint32_t p;
            if (row) p = row[i];
            else {
                double u = sx + (x0 + i + .5 - q.x0) * kx;
                if (nearest) p = samp(im, toint(floor(u)), toint(floor(v)));
                else if (nx == 1 && ny == 1) p = bilinear(im, u, v);
                else {
                    uint32_t c0 = 0, c1 = 0, c2 = 0, c3 = 0, k = (uint32_t)(nx * ny);
                    for (int j = 0; j < ny; j++) for (int o = 0; o < nx; o++) {
                        uint32_t e = bilinear(im, u + ((o + .5) / nx - .5) * kx, v + ((j + .5) / ny - .5) * ky);
                        c0 += e & 255; c1 += e >> 8 & 255; c2 += e >> 16 & 255; c3 += e >> 24;
                    }
                    p = (c3 / k) << 24 | (c2 / k) << 16 | (c1 / k) << 8 | c0 / k;
                }
            }
            if (tint) p = mul8(col, p >> 24);
            else if (A < 255) p = mul8(p, A);
            if (!full) { uint32_t a = (uint32_t)(cov[i] * 255 + .5f); if (a < 255) p = mul8(p, a); }
            if (p) d[i] = over(d[i], p);
        }
    }
    free(cov);
}

void clk_group(clk_target *t, const clk_clip *clip, const clk_target *g, const clk_target *mask, double alpha) {
    clk_irect b = {g->ox, g->oy, g->ox + g->w, g->oy + g->h};
    b = clk_isect(b, limit(t, clip));
    if (clk_iempty(b) || b.x1 - b.x0 > MAXW) return;
    float *cov = malloc((size_t)(b.x1 - b.x0 + 1) * sizeof(float));
    uint32_t A = (uint32_t)(clamp01(alpha) * 255 + .5);
    for (int y = b.y0; y < b.y1; y++) {
        int x0 = b.x0, x1 = b.x1; bool full = true;
        if (!clip_row(clip, y, &x0, &x1, cov, &full)) continue;
        uint32_t *d = t->px + (size_t)(y - t->oy) * t->stride - t->ox;
        const uint32_t *s = g->px + (size_t)(y - g->oy) * g->stride - g->ox;
        const uint32_t *k = mask ? mask->px + (size_t)(y - mask->oy) * mask->stride - mask->ox : NULL;
        for (int x = x0; x < x1; x++) {
            uint32_t p = s[x];
            if (!p) continue;
            if (k) p = mul8(p, k[x] >> 24);
            if (A < 255) p = mul8(p, A);
            if (!full) p = mul8(p, (uint32_t)(cov[x - x0] * 255 + .5f));
            d[x] = over(d[x], p);
        }
    }
    free(cov);
}

/* --- Weichzeichnen: drei Kastenfilter nähern die Glockenkurve an ------------------------------------------------------------- */
static void box_line(const uint32_t *s, int ss, uint32_t *d, int ds, int n, int r) {
    uint32_t a = 0, b = 0, c = 0, e = 0, k = (uint32_t)(2 * r + 1);
#define ADD(p, op) do { uint32_t v_ = (p); a op v_ & 255; b op v_ >> 8 & 255; c op v_ >> 16 & 255; e op v_ >> 24; } while (0)
    for (int i = -r; i <= r; i++) ADD(s[(size_t)(i < 0 ? 0 : i >= n ? n - 1 : i) * ss], +=);
    for (int i = 0; i < n; i++) {
        d[(size_t)i * ds] = (e / k) << 24 | (c / k) << 16 | (b / k) << 8 | a / k;
        int in = i + r + 1, out = i - r;
        ADD(s[(size_t)(in >= n ? n - 1 : in) * ss], +=);
        ADD(s[(size_t)(out < 0 ? 0 : out) * ss], -=);
    }
#undef ADD
}
void clk_blur(uint32_t *px, int w, int h, int stride, double sigma) {
    int r = (int)(sigma * 0.94 + .5);
    if (r < 1 || w < 1 || h < 1) return;
    uint32_t *tmp = malloc((size_t)imax(w, h) * 4);
    for (int k = 0; k < 3; k++)
        for (int y = 0; y < h; y++) { box_line(px + (size_t)y * stride, 1, tmp, 1, w, r); memcpy(px + (size_t)y * stride, tmp, (size_t)w * 4); }
    for (int k = 0; k < 3; k++)
        for (int x = 0; x < w; x++) {
            box_line(px + x, stride, tmp, 1, h, r);
            for (int y = 0; y < h; y++) px[(size_t)y * stride + x] = tmp[y];
        }
    free(tmp);
}
void clk_saturate(uint32_t *px, int w, int h, int stride, double sat) {
    int s = (int)(sat * 256);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        uint32_t p = px[(size_t)y * stride + x];
        int a = p >> 24, r = p >> 16 & 255, g = p >> 8 & 255, b = p & 255, l = (r * 54 + g * 183 + b * 19) >> 8;
        r = l + ((r - l) * s >> 8); g = l + ((g - l) * s >> 8); b = l + ((b - l) * s >> 8);
        r = r < 0 ? 0 : r > a ? a : r; g = g < 0 ? 0 : g > a ? a : g; b = b < 0 ? 0 : b > a ? a : b;
        px[(size_t)y * stride + x] = (uint32_t)a << 24 | (uint32_t)r << 16 | (uint32_t)g << 8 | (uint32_t)b;
    }
}

void clk_gradient(uint32_t *px, int w, int h, int stride, int type, int n, const double *stops, const double *rgba, double sx, double sy,
                  double ex, double ey) {
    if (n < 1) return;
    uint32_t lut[1025];
    for (int i = 0, k = 0; i <= 1024; i++) {
        double t = i / 1024.0;
        while (k < n - 1 && t > stops[k + 1]) k++;
        const double *a = rgba + 4 * k, *b = rgba + 4 * (k < n - 1 ? k + 1 : k);
        double s0 = stops[k], s1 = stops[k < n - 1 ? k + 1 : k], f = s1 > s0 ? clamp01((t - s0) / (s1 - s0)) : (t >= s1);
        /* vormultipliziert mischen, wie Core Animation: Übergänge nach durchsichtig werden nicht grau */
        double al = a[3] + (b[3] - a[3]) * f, c[4];
        for (int j = 0; j < 3; j++) c[j] = al > 0 ? (a[j] * a[3] + (b[j] * b[3] - a[j] * a[3]) * f) / al : 0;
        c[3] = al;
        lut[i] = pack(c, 1);
    }
    double x0 = sx * w, y0 = sy * h, dx = (ex - sx) * w, dy = (ey - sy) * h, len = dx * dx + dy * dy, rx = fabs(dx), ry = fabs(dy);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        double X = x + .5 - x0, Y = y + .5 - y0, t;
        if (type == 0) t = len > 0 ? (X * dx + Y * dy) / len : 0;
        else if (type == 1) t = rx > 0 && ry > 0 ? hypot(X / rx, Y / ry) : 1;
        else { t = (atan2(Y, X) - atan2(dy, dx)) / (2 * M_PI); t -= floor(t); }
        px[(size_t)y * stride + x] = lut[(int)(clamp01(t) * 1024 + .5)];
    }
}
