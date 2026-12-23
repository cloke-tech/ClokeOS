/*
 * cloke_glass.h - ClokeOS: das Liquid Glass der Oberfläche als reine Pixelrechnung.
 *
 * Eine Quelle für alles, was aus Glas ist und nicht vom Compositor kommt: Knöpfe und Felder (CLGlass.m), die
 * AppKit-Bedienelemente (pd26/theme), Ziffern der Uhr und die Programmsymbole (pd26/icons). Der Compositor hat
 * dieselbe Rechnung für ganze Fenster (neuwld/renderer.c lg_apply, gl.c glass_source).
 *
 * Ein Glaskörper besteht aus:
 *   Brechung    am Rand wird der Hintergrund von weiter innen gelesen (Viertelkreis), je Farbe etwas anders
 *   Streuung    der Hintergrund ist leicht oder stark unscharf (regular) oder klar (clear)
 *   Tönung      Farbe über dem Bild, oben heller als unten
 *   Glanzkante  Licht von oben links, schwächer zurückgeworfen von unten rechts, dünn und hell
 *   Kante       dunkle Linie außen, gibt dem Glas auf hellem Grund eine Form
 *   Schatten    weich unter dem Körper
 *
 * Alle Bilder sind RGBA, 8 Bit, vormultipliziert, oberste Zeile zuerst.
 */
#ifndef CLOKE_GLASS_H
#define CLOKE_GLASS_H

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    float lens;          // Breite des Linsenstreifens in Pixeln
    float power;         // Stärke der Brechung, 1 = wie der Compositor
    float sat;           // Sättigung des Hintergrunds
    float fog[4];        // Schleier (r, g, b, Deckkraft) unter der Tönung
    float tint[4];       // Tönung (r, g, b, Deckkraft)
    float tintGradient;  // wie viel heller oben und dunkler unten
    float light;         // Stärke der Glanzkante
    float glow;          // breiter Saum innen
    float shade;         // dunkler Gegenschatten knapp innen
    float hair;          // feine dunkle Linie ganz außen, für Glas auf hellen Flächen; das Licht rückt dann nach innen
    float scale;         // Pixel je Punkt, Kanten und Säume wachsen mit
    float alpha;         // Deckkraft des Ganzen (abgeschaltet: unter 1)
    float shadow, shadowBlur, shadowY; // Schatten: Deckkraft, Weite, Versatz nach unten
    float shadowTint[3];
} cg_style;

typedef struct {
    const uint8_t *px;   // Hintergrund oder NULL: dann die Farbe
    int w, h, stride;
    float x, y;          // Lage des Zielbilds im Hintergrund
    float color[4];
} cg_backdrop;

static inline float cg_clamp(float v, float lo, float hi)
{
    return v < lo ? lo : v > hi ? hi : v;
}

static inline float cg_mix(float a, float b, float t)
{
    return a + (b - a) * t;
}

// Abstand zum Rand eines Rechtecks mit runden Ecken (innen positiv), n zeigt nach innen
static inline float cg_round_rect(float px, float py, float w, float h, float r, float *nx, float *ny)
{
    float qx = fabsf(px - w / 2) - (w / 2 - r), qy = fabsf(py - h / 2) - (h / 2 - r);
    float sx = px < w / 2 ? 1 : -1, sy = py < h / 2 ? 1 : -1;

    if (qx > 0 && qy > 0) {
        float l = sqrtf(qx * qx + qy * qy);
        *nx = l > 0 ? sx * qx / l : 0;
        *ny = l > 0 ? sy * qy / l : 0;
        return r - l;
    }
    if (qx > qy) {
        *nx = sx, *ny = 0;
        return r - qx;
    }
    *nx = 0, *ny = sy;
    return r - qy;
}

// ein Bildpunkt des Hintergrunds, dazwischen gemischt; am Bildrand wird der letzte wiederholt
static inline void cg_sample(const cg_backdrop *b, float x, float y, float out[4])
{
    if (b->px == NULL) {
        for (int c = 0; c < 4; c++)
            out[c] = b->color[c];
        return;
    }
    x = cg_clamp(x + b->x - .5f, 0, b->w - 1.001f);
    y = cg_clamp(y + b->y - .5f, 0, b->h - 1.001f);
    int ix = (int)x, iy = (int)y, jx = ix + 1 < b->w ? ix + 1 : ix, jy = iy + 1 < b->h ? iy + 1 : iy;
    float fx = x - ix, fy = y - iy;
    const uint8_t *p = b->px + (size_t)iy * b->stride + ix * 4, *q = b->px + (size_t)iy * b->stride + jx * 4;
    const uint8_t *s = b->px + (size_t)jy * b->stride + ix * 4, *t = b->px + (size_t)jy * b->stride + jx * 4;

    for (int c = 0; c < 4; c++)
        out[c] = ((p[c] * (1 - fx) + q[c] * fx) * (1 - fy) + (s[c] * (1 - fx) + t[c] * fx) * fy) / 255.0f;
}

// Farbe des Glases an einer Stelle: d = Abstand zum Rand, n nach innen, v = Höhe im Körper (0 oben, 1 unten)
static inline void cg_shade(const cg_style *s, const cg_backdrop *b, float x, float y, float d, float nx, float ny, float v, float rgb[3])
{
    static const float disp[3] = { .94f, 1, 1.06f };
    float k = s->scale > 0 ? s->scale : 1, off = 0, px[4];

    if (b->px != NULL && d < s->lens && s->lens > 0) {
        float e = 1 - cg_clamp(d, 0, s->lens) / s->lens;
        off = s->lens * (1 - sqrtf(1 - e * e)) * 1.1f * s->power;
    }
    if (off > .25f) {
        for (int c = 0; c < 3; c++) {
            cg_sample(b, x + nx * off * disp[c], y + ny * off * disp[c], px);
            rgb[c] = px[c];
        }
    } else {
        cg_sample(b, x, y, px);
        rgb[0] = px[0], rgb[1] = px[1], rgb[2] = px[2];
    }

    float l = .2126f * rgb[0] + .7152f * rgb[1] + .0722f * rgb[2];
    for (int c = 0; c < 3; c++) {
        rgb[c] = l + (rgb[c] - l) * s->sat;
        rgb[c] = cg_mix(rgb[c], s->fog[c], s->fog[3]);
        rgb[c] = cg_mix(rgb[c], s->tint[c], s->tint[3]);
        // oben heller, unten dunkler: der Körper ist gewölbt
        float g = s->tintGradient * (1 - 2 * v);
        rgb[c] = g > 0 ? cg_mix(rgb[c], 1, g) : rgb[c] * (1 + g);
    }

    // tief im Körper wirkt der Rand nicht mehr: große Flächen bestehen fast nur daraus
    if (d > 34 * k) {
        for (int c = 0; c < 3; c++)
            rgb[c] = cg_clamp(rgb[c], 0, 1);
        return;
    }

    // Licht von oben links, der Gegenschein unten rechts ist schwächer
    float dot = -(nx * -.55f + ny * -.835f), l1 = dot > 0 ? dot : 0, l2 = dot < 0 ? -dot : 0;
    float lobe = l1 + .55f * l2;
    float dd = d > 0 ? d : 0;
    float glow = s->glow * (.25f + .75f * lobe) * expf(-dd / (5 * k));
    float pos = s->hair > 0 ? 1.5f * k : 0;
    float spec = s->light * (.16f + .84f * (powf(l1, 2.2f) + .6f * powf(l2, 2.2f))) * expf(-powf((dd - pos) / (1.15f * k), 2));
    float hair = s->hair * (1 - .35f * l1) * expf(-powf(dd / (.85f * k), 2));
    float dark = s->shade * (1 - .55f * l1) * expf(-powf((dd - 1.9f * k) / (1.5f * k), 2));

    for (int c = 0; c < 3; c++) {
        rgb[c] *= 1 - dark;
        rgb[c] = cg_mix(rgb[c], 1, cg_clamp(glow + spec, 0, .96f));
        rgb[c] = cg_clamp(rgb[c] * (1 - hair), 0, 1);
    }
}

static inline void cg_put(uint8_t *p, const float rgb[3], float a, const float shadow[3], float sa)
{
    // Körper über Schatten, vormultipliziert
    float out = a + sa * (1 - a);

    for (int c = 0; c < 3; c++)
        p[c] = (uint8_t)(cg_clamp(rgb[c] * a + shadow[c] * sa * (1 - a), 0, 1) * 255 + .5f);
    p[3] = (uint8_t)(cg_clamp(out, 0, 1) * 255 + .5f);
}

// weicher Abfall eines Schattens über seine Weite, t = Abstand nach außen
static inline float cg_soft(float t, float blur)
{
    if (blur <= 0)
        return t < 0 ? 1 : 0;
    t = cg_clamp((t + blur * .5f) / blur, 0, 1);
    return 1 - t * t * (3 - 2 * t);
}

/*
 * Glaskörper mit runden Ecken in ein leeres Bild dst (dw x dh). Der Körper liegt bei (bx, by) und ist bw x bh groß,
 * der Rest des Bilds ist Platz für den Schatten. b gilt für das ganze Bild.
 */
static void cg_glass_rect(uint8_t *dst, int dw, int dh, int stride, float bx, float by, float bw, float bh, float radius,
                          const cg_style *s, const cg_backdrop *b)
{
    float maxr = (bw < bh ? bw : bh) / 2;

    if (radius > maxr)
        radius = maxr;
    for (int y = 0; y < dh; y++) {
        for (int x = 0; x < dw; x++) {
            float px = x + .5f - bx, py = y + .5f - by, nx = 0, ny = 0, rgb[3] = { 0, 0, 0 };
            float d = cg_round_rect(px, py, bw, bh, radius, &nx, &ny), cov = cg_clamp(d + .5f, 0, 1), sa = 0;

            if (s->shadow > 0 && cov < 1) {
                float sx, sy;
                sa = s->shadow * cg_soft(-cg_round_rect(px, py - s->shadowY, bw, bh, radius, &sx, &sy), s->shadowBlur);
            }
            if (cov <= 0 && sa <= .002f)
                continue;
            if (cov > 0)
                cg_shade(s, b, x + .5f, y + .5f, d, nx, ny, cg_clamp(py / bh, 0, 1), rgb);
            cg_put(dst + (size_t)y * stride + x * 4, rgb, cov * s->alpha, s->shadowTint, sa * s->alpha);
        }
    }
}

// drei Mittelungen in jede Richtung ähneln einer Glockenkurve; n Werte je Bildpunkt
static void cg_box(uint8_t *px, int w, int h, int stride, int n, int r)
{
    int len = (w > h ? w : h) * n;
    uint8_t *line = (uint8_t *)malloc((size_t)len), *out = (uint8_t *)malloc((size_t)len);

    if (line == NULL || out == NULL || r < 1) {
        free(line);
        free(out);
        return;
    }
    for (int pass = 0; pass < 6; pass++) {
        int vertical = pass & 1, count = vertical ? h : w, lines = vertical ? w : h;
        size_t step = vertical ? (size_t)stride : (size_t)n, next = vertical ? (size_t)n : (size_t)stride;

        for (int i = 0; i < lines; i++) {
            uint8_t *base = px + (size_t)i * next;

            for (int k = 0; k < count; k++)
                memcpy(line + k * n, base + k * step, (size_t)n);
            for (int c = 0; c < n; c++) {
                int sum = 0, div = 2 * r + 1;

                for (int k = -r; k <= r; k++)
                    sum += line[(k < 0 ? 0 : k >= count ? count - 1 : k) * n + c];
                for (int k = 0; k < count; k++) {
                    out[k * n + c] = (uint8_t)((sum + div / 2) / div);
                    int add = k + r + 1 >= count ? count - 1 : k + r + 1, sub = k - r < 0 ? 0 : k - r;
                    sum += line[add * n + c] - line[sub * n + c];
                }
            }
            for (int k = 0; k < count; k++)
                memcpy(base + k * step, out + k * n, (size_t)n);
        }
    }
    free(line);
    free(out);
}

/*
 * Glas in der Form einer Maske (Ziffern, Symbole): mask ist w x h, 8 Bit Deckung. Abstand und Richtung zum Rand
 * kommen aus einer Abstandsrechnung über die Maske. offx/offy: Lage der Maske im Zielbild.
 */
static int cg_glass_mask(uint8_t *dst, int dw, int dh, int stride, const uint8_t *mask, int w, int h, int offx, int offy,
                         const cg_style *s, const cg_backdrop *b)
{
    size_t n = (size_t)w * h;
    float *dist = (float *)malloc(n * sizeof(float)), *soft = (float *)malloc(n * sizeof(float));
    uint8_t *shadow = NULL;
    int top = h, bottom = 0;

    if (dist == NULL || soft == NULL) {
        free(dist);
        free(soft);
        return -1;
    }
    // Abstand nach innen (Chamfer, zwei Durchläufe), die Randpunkte zählen mit ihrer Deckung
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint8_t m = mask[(size_t)y * w + x];
            dist[(size_t)y * w + x] = m == 0 ? 0 : m < 255 ? m / 255.0f : 1e6f;
            if (m && y < top) top = y;
            if (m && y > bottom) bottom = y;
        }
    }
#define CG_AT(xx, yy) ((xx) < 0 || (yy) < 0 || (xx) >= w || (yy) >= h ? 0 : dist[(size_t)(yy) * w + (xx)])
#define CG_MIN(v) do { float c_ = (v); if (c_ < m_) m_ = c_; } while (0)
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            float m_ = dist[(size_t)y * w + x];
            if (m_ <= 1) continue;
            CG_MIN(CG_AT(x - 1, y) + 1); CG_MIN(CG_AT(x, y - 1) + 1); CG_MIN(CG_AT(x - 1, y - 1) + 1.414f); CG_MIN(CG_AT(x + 1, y - 1) + 1.414f);
            dist[(size_t)y * w + x] = m_;
        }
    for (int y = h - 1; y >= 0; y--)
        for (int x = w - 1; x >= 0; x--) {
            float m_ = dist[(size_t)y * w + x];
            if (m_ <= 1) continue;
            CG_MIN(CG_AT(x + 1, y) + 1); CG_MIN(CG_AT(x, y + 1) + 1); CG_MIN(CG_AT(x + 1, y + 1) + 1.414f); CG_MIN(CG_AT(x - 1, y + 1) + 1.414f);
            dist[(size_t)y * w + x] = m_;
        }
#undef CG_MIN
    // die Richtung aus dem geglätteten Abstand, sonst zeigen sich die Mittellinien der Form
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            float sum = 0;
            for (int j = -1; j <= 1; j++)
                for (int i = -1; i <= 1; i++)
                    sum += CG_AT(x + i, y + j) * (i == 0 ? 2 : 1) * (j == 0 ? 2 : 1);
            soft[(size_t)y * w + x] = sum / 16;
        }
#undef CG_AT
#define CG_SOFT(xx, yy) ((xx) < 0 || (yy) < 0 || (xx) >= w || (yy) >= h ? 0 : soft[(size_t)(yy) * w + (xx)])
    if (s->shadow > 0 && (shadow = (uint8_t *)calloc((size_t)dw * dh, 1)) != NULL) {
        int sy = (int)lroundf(s->shadowY);
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
                int tx = x + offx, ty = y + offy + sy;
                if (tx >= 0 && ty >= 0 && tx < dw && ty < dh)
                    shadow[(size_t)ty * dw + tx] = mask[(size_t)y * w + x];
            }
        cg_box(shadow, dw, dh, dw, 1, (int)(s->shadowBlur / 5) > 0 ? (int)(s->shadowBlur / 5) : 1);
    }
    for (int y = 0; y < dh; y++) {
        for (int x = 0; x < dw; x++) {
            int mx = x - offx, my = y - offy;
            float rgb[3] = { 0, 0, 0 }, cov = 0, sa = shadow ? shadow[(size_t)y * dw + x] / 255.0f * s->shadow : 0;

            if (mx >= 0 && my >= 0 && mx < w && my < h)
                cov = mask[(size_t)my * w + mx] / 255.0f;
            if (cov <= 0 && sa <= .002f)
                continue;
            if (cov > 0) {
                float gx = CG_SOFT(mx + 1, my) - CG_SOFT(mx - 1, my), gy = CG_SOFT(mx, my + 1) - CG_SOFT(mx, my - 1);
                float len = sqrtf(gx * gx + gy * gy);
                if (len > .001f)
                    gx /= len, gy /= len;
                cg_shade(s, b, x + .5f, y + .5f, dist[(size_t)my * w + mx] - .5f, gx, gy,
                         bottom > top ? cg_clamp((float)(my - top) / (bottom - top), 0, 1) : .5f, rgb);
            }
            cg_put(dst + (size_t)y * stride + x * 4, rgb, cov * s->alpha, s->shadowTint, sa * s->alpha);
        }
    }
#undef CG_SOFT
    free(dist);
    free(soft);
    free(shadow);
    return 0;
}

#endif
