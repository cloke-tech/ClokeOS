// chart.c: siehe chart.h
#include "chart.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define HALF 136                // damit dunklere Stufen: Zeilen aus diesem Wert statt aus 255
#define GROUND 186              // Grau um die Felder: halbes Licht, damit belichtet keine Kamera die Felder zu hell

// eine Stufe: on von vier Bildpunkten leuchten mit full, daneben vier einfarbige Felder um den Wert, der dasselbe Licht gibt
static const struct { uint8_t on, full, near[4]; } levels[CHART_LEVELS] = {
    { 3, 255, { 208, 219, 229, 239 } }, { 2, 255, { 164, 179, 193, 207 } }, { 1, 255, { 108, 127, 145, 163 } },
    { 2, HALF, { 72, 91, 109, 127 } },  { 1, HALF, { 48, 66, 84, 102 } },
};

struct field { int x, y, channel, level, solid; bool second; };     // solid: Wert oder -1 = Muster; second: zweite Messung

// Das Muster wiederholt sich alle zwei Bildpunkte, feiner geht es nicht. Die Hälfte sind Zeilen, bei der zweiten Messung
// Spalten: mischt der Bildschirm Nachbarn, gehen die beiden auseinander
static bool lit(int level, bool second, int x, int y)
{
    int on = levels[level].on;

    return on == 2 ? ((second ? x : y) & 1) == 0 : on == 1 ? !(x & 1) && !(y & 1) : !(x & 1) || !(y & 1);
}

bool chart_place(struct chart *c, int width, int height)
{
    float f = fminf(width / 28.5f, height / 18.f);

    c->width = width;
    c->height = height;
    c->field = (int)(f / 4) * 4;
    if (c->field > 120)
        c->field = 120;
    c->left = (width - c->field * 55 / 2) / 2;
    c->top = (height - c->field * 17) / 2;
    return c->field >= 24;
}

// Zelle: 3 × 3 Felder, Muster in Mitte und Ecken, die vier Stufen dazwischen. Jede Messung kommt zweimal vor, die zweite
// punktgespiegelt, damit ein Helligkeitsverlauf über den Bildschirm die Hälften gegeneinander aufhebt
static struct field field(const struct chart *c, int cell, int part)
{
    int twin = CHART_CELLS - 1 - cell, first = cell < twin ? cell : twin, at = cell < twin ? part : 8 - part, step = c->field * 7 / 2;
    static const int8_t solids[9] = { -1, 1, -1, 0, -1, 3, -1, 2, -1 };
    struct field f;

    f.channel = first % 3;
    f.level = (first / 3 + first % 3 * 2) % CHART_LEVELS;
    f.x = c->left + (cell % 6 + 1) * step + part % 3 * c->field;
    f.y = c->top + cell / 6 * step + part / 3 * c->field;
    f.solid = solids[at] < 0 ? -1 : levels[f.level].near[solids[at]];
    f.second = cell > twin;
    return f;
}

// Eckmarken: schwarzer Ring, weißer Ring, schwarzer Kern auf weißem Grund, 9 × 9 Einheiten so groß wie eine Zelle
static void corner(const struct chart *c, int i, float *x, float *y)
{
    *x = c->left + (i == 1 || i == 2 ? c->field * 26.f : c->field * 1.5f);
    *y = c->top + (i >= 2 ? c->field * 15.5f : c->field * 1.5f);
}

void chart_draw(const struct chart *c, uint32_t *bgra, size_t perRow)
{
    for (int y = 0; y < c->height; y++)
        for (int x = 0; x < c->width; x++)
            bgra[(size_t)y * perRow + x] = 0xff000000u | GROUND * 0x10101u;
    for (int i = 0; i < 4; i++) {
        float cx, cy;
        int side = c->field * 3;

        corner(c, i, &cx, &cy);
        for (int y = 0; y < side; y++)
            for (int x = 0; x < side; x++) {
                int u = x * 9 / side - 4, v = y * 9 / side - 4, ring = abs(u) > abs(v) ? abs(u) : abs(v);
                bgra[((size_t)(cy - side / 2.f) + y) * perRow + (size_t)(cx - side / 2.f) + x] = ring == 3 || ring <= 1 ? 0xff000000u : 0xffffffffu;
            }
    }
    for (int i = 0; i < CHART_CELLS; i++)
        for (int k = 0; k < 9; k++) {
            struct field f = field(c, i, k);

            for (int y = 0; y < c->field; y++)
                for (int x = 0; x < c->field; x++) {
                    int v = f.solid >= 0 ? f.solid : lit(f.level, f.second, x, y) ? levels[f.level].full : 0;

                    bgra[(size_t)(f.y + y) * perRow + f.x + x] = 0xff000000u | (uint32_t)v << (16 - 8 * f.channel);
                }
        }
}

// --- Tonkurve

static float slope(const struct response *r, int i)          // monotone Steigung an einer Stützstelle (Fritsch-Carlson)
{
    float a, b;

    if (i == 0)
        return (r->light[1] - r->light[0]) / (r->code[1] - r->code[0]);
    if (i == r->count - 1)
        return (r->light[i] - r->light[i - 1]) / (r->code[i] - r->code[i - 1]);
    a = (r->light[i] - r->light[i - 1]) / (r->code[i] - r->code[i - 1]);
    b = (r->light[i + 1] - r->light[i]) / (r->code[i + 1] - r->code[i]);
    return a * b <= 0 ? 0 : 2 * a * b / (a + b);
}

float response_light(const struct response *r, float code)
{
    float x, h, t, a, b;
    int i = 0;

    if (code <= 0)
        return 0;
    if (code >= 255)
        return 1;
    x = logf(code / 255);
    if (x <= r->code[0])
        return expf(r->light[0] + (x - r->code[0]) * fminf(fmaxf(slope(r, 0), 1.5f), 3.2f));
    while (i < r->count - 2 && x > r->code[i + 1])
        i++;
    h = r->code[i + 1] - r->code[i];
    t = (x - r->code[i]) / h;
    a = slope(r, i) * h;
    b = slope(r, i + 1) * h;
    return expf((1 + 2 * t) * (1 - t) * (1 - t) * r->light[i] + t * (1 - t) * (1 - t) * a + t * t * (3 - 2 * t) * r->light[i + 1] + t * t * (t - 1) * b);
}

float response_code(const struct response *r, float light)
{
    float low = 0, high = 255;

    if (light <= 0)
        return 0;
    if (light >= 1)
        return 255;
    for (int i = 0; i < 26; i++) {
        float mid = (low + high) / 2;

        if (response_light(r, mid) < light)
            low = mid;
        else
            high = mid;
    }
    return (low + high) / 2;
}

bool response_set(struct response *r, const float *code, const float *light, int count)
{
    r->count = 0;
    for (int i = 0; i < count; i++) {
        int at = r->count++;

        if (code[i] <= 1 || code[i] >= 254.5f || light[i] <= 0 || light[i] >= 1)
            return false;
        for (; at > 0 && r->code[at - 1] > logf(code[i] / 255); at--) {
            r->code[at] = r->code[at - 1];
            r->light[at] = r->light[at - 1];
        }
        r->code[at] = logf(code[i] / 255);
        r->light[at] = logf(light[i]);
    }
    r->code[r->count] = r->light[r->count] = 0;
    r->count++;
    for (int i = 1; i < r->count; i++)
        if (r->code[i] - r->code[i - 1] < .01f || r->light[i] - r->light[i - 1] < .01f)
            return false;
    return true;
}

void response_power(struct response *r, float gamma)
{
    r->count = 2;
    r->code[0] = -1;
    r->light[0] = -gamma;
    r->code[1] = r->light[1] = 0;
}

// --- Foto

struct plane { uint8_t *p; int w, h, by; };                  // Helligkeit, um by verkleinert
struct mark { float x, y, unit; int hits; };

static bool ratio(const int *run)                            // 1 : 1 : 3 : 1 : 1
{
    float u = (run[0] + run[1] + run[2] + run[3] + run[4]) / 7.f, off = u * .62f;

    return u >= 1.4f && fabsf(run[0] - u) < off && fabsf(run[1] - u) < off && fabsf(run[2] - 3 * u) < 3 * off * .7f &&
           fabsf(run[3] - u) < off && fabsf(run[4] - u) < off;
}

// durch (x, y) in Richtung (dx, dy) die fünf Läufe abzählen; der Versatz zur Mitte des Kerns kommt nach shift
static bool cross(const uint8_t *dark, int w, int h, int x, int y, int dx, int dy, float *shift, float *unit)
{
    int run[5] = { 0 }, n[2] = { 0 };

    for (int side = 0; side < 2; side++) {
        int s = side ? 1 : -1, px = x, py = y, at = 0, count[3] = { 0 };

        while (at < 3) {
            if (px < 0 || py < 0 || px >= w || py >= h)
                break;
            if (dark[(size_t)py * w + px] == (at != 1))
                count[at]++;
            else if (at++ == 2 || count[at - 1] == 0)
                break;
            else
                continue;
            px += s * dx;
            py += s * dy;
        }
        if (count[0] == 0 || count[1] == 0 || count[2] == 0)
            return false;
        n[side] = count[0];
        run[2] += count[0];
        run[side ? 3 : 1] = count[1];
        run[side ? 4 : 0] = count[2];
    }
    run[2]--;
    *shift = (n[1] - n[0]) / 2.f;
    *unit = (run[0] + run[1] + run[2] + run[3] + run[4]) / 7.f;
    return ratio(run);
}

static int marks(const struct plane *g, struct mark *m, int most)
{
    int w = g->w, h = g->h, reach = (w > h ? w : h) / 36, found = 0;
    uint32_t *sum = malloc(((size_t)w + 1) * (h + 1) * sizeof(*sum));
    uint8_t *dark = malloc((size_t)w * h);

    if (sum == NULL || dark == NULL) {
        free(sum);
        free(dark);
        return 0;
    }
    memset(sum, 0, ((size_t)w + 1) * sizeof(*sum));
    for (int y = 0; y < h; y++) {
        uint32_t line = 0;

        sum[(size_t)(y + 1) * (w + 1)] = 0;
        for (int x = 0; x < w; x++) {
            line += g->p[(size_t)y * w + x];
            sum[(size_t)(y + 1) * (w + 1) + x + 1] = sum[(size_t)y * (w + 1) + x + 1] + line;
        }
    }
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            int x0 = x < reach ? 0 : x - reach, x1 = x + reach >= w ? w : x + reach + 1, y0 = y < reach ? 0 : y - reach, y1 = y + reach >= h ? h : y + reach + 1;
            uint32_t s = sum[(size_t)y1 * (w + 1) + x1] - sum[(size_t)y0 * (w + 1) + x1] - sum[(size_t)y1 * (w + 1) + x0] + sum[(size_t)y0 * (w + 1) + x0];

            dark[(size_t)y * w + x] = g->p[(size_t)y * w + x] * 100u * (uint32_t)((x1 - x0) * (y1 - y0)) < s * 82u;
        }
    for (int y = 0; y < h; y++) {
        const uint8_t *row = dark + (size_t)y * w;
        int run[5] = { 0 }, start = 0;

        for (int x = 1; x <= w; x++) {
            float shift, unit, cx, cy, ux;

            if (x < w && row[x] == row[x - 1])
                continue;
            memmove(run, run + 1, 4 * sizeof(*run));
            run[4] = x - start;
            start = x;
            if (!row[x - 1] || run[0] == 0 || !ratio(run))
                continue;
            cx = x - run[4] - run[3] - run[2] / 2.f;
            if (!cross(dark, w, h, (int)cx, y, 0, 1, &shift, &unit))
                continue;
            cy = y + shift;
            if (cy < 0 || cy >= h || !cross(dark, w, h, (int)cx, (int)cy, 1, 0, &shift, &ux) || ux > unit * 1.8f || unit > ux * 1.8f)
                continue;
            cx = (int)cx + shift;
            unit = (unit + ux) / 2;
            int i = 0;
            while (i < found && hypotf(m[i].x - cx, m[i].y - cy) > 2.5f * unit)
                i++;
            if (i == most)
                continue;
            if (i == found) {
                m[found++] = (struct mark){ cx, cy, unit, 1 };
            } else {
                float n = m[i].hits++;
                m[i].x = (m[i].x * n + cx) / (n + 1);
                m[i].y = (m[i].y * n + cy) / (n + 1);
                m[i].unit = (m[i].unit * n + unit) / (n + 1);
            }
        }
    }
    // die Mitte genauer: Schwerpunkt des schwarzen Kerns
    for (int i = 0; i < found; i++) {
        int r = (int)(m[i].unit * 2.1f + .5f), cx = (int)m[i].x, cy = (int)m[i].y;
        double sx = 0, sy = 0, n = 0;

        for (int y = cy - r; y <= cy + r; y++)
            for (int x = cx - r; x <= cx + r; x++)
                if (x >= 0 && y >= 0 && x < w && y < h && hypotf(x - m[i].x, y - m[i].y) < m[i].unit * 2.3f && dark[(size_t)y * w + x]) {
                    sx += x;
                    sy += y;
                    n++;
                }
        if (n > 0) {
            m[i].x = (float)(sx / n);
            m[i].y = (float)(sy / n);
        }
    }
    free(sum);
    free(dark);
    return found;
}

// perspektivische Abbildung aus vier Punktpaaren
static bool homography(const float from[4][2], const float to[4][2], double h[9])
{
    double a[8][9];

    for (int i = 0; i < 4; i++) {
        double x = from[i][0], y = from[i][1], u = to[i][0], v = to[i][1];
        double r0[9] = { x, y, 1, 0, 0, 0, -u * x, -u * y, u }, r1[9] = { 0, 0, 0, x, y, 1, -v * x, -v * y, v };

        memcpy(a[i * 2], r0, sizeof(r0));
        memcpy(a[i * 2 + 1], r1, sizeof(r1));
    }
    for (int i = 0; i < 8; i++) {
        int best = i;

        for (int k = i + 1; k < 8; k++)
            if (fabs(a[k][i]) > fabs(a[best][i]))
                best = k;
        if (fabs(a[best][i]) < 1e-9)
            return false;
        for (int j = 0; j < 9; j++) {
            double t = a[i][j];
            a[i][j] = a[best][j];
            a[best][j] = t;
        }
        for (int k = 0; k < 8; k++) {
            double f = a[k][i] / a[i][i];

            for (int j = i; j < 9 && k != i; j++)
                a[k][j] -= f * a[i][j];
        }
    }
    for (int i = 0; i < 8; i++)
        h[i] = a[i][8] / a[i][i];
    h[8] = 1;
    return true;
}

static void through(const double h[9], double x, double y, double *u, double *v)
{
    double w = h[6] * x + h[7] * y + h[8];

    *u = (h[0] * x + h[1] * y + h[2]) / w;
    *v = (h[3] * x + h[4] * y + h[5]) / w;
}

struct photo { const uint8_t *rgb; int w, h; size_t rowBytes; };

static const uint8_t *pixel(const struct photo *p, double x, double y)
{
    int ix = (int)floor(x), iy = (int)floor(y);

    return ix < 0 || iy < 0 || ix >= p->w || iy >= p->h ? NULL : p->rgb + (size_t)iy * p->rowBytes + (size_t)ix * 3;
}

// wie gut eine Zuordnung der Ecken passt: jede Zelle muss in ihrer Farbe leuchten, das Grau dazwischen in keiner
static int fits(const struct chart *c, const struct photo *p, const double h[9])
{
    int good = 0;

    for (int i = 0; i < CHART_CELLS; i++) {
        struct field f = field(c, i, 4);
        int s[3] = { 0 }, o[3] = { 0 };

        for (int k = 0; k < 9; k++) {
            const uint8_t *q;
            double u, v;

            through(h, f.x + c->field * (.3 + k % 3 * .2), f.y + c->field * (.3 + k / 3 * .2), &u, &v);
            if ((q = pixel(p, u, v)) != NULL)
                for (int j = 0; j < 3; j++)
                    s[j] += q[j];
            through(h, f.x + c->field * 2.25, f.y + c->field * (.3 + k * .05), &u, &v);
            if ((q = pixel(p, u, v)) != NULL)
                for (int j = 0; j < 3; j++)
                    o[j] += q[j];
        }
        int a = s[f.channel], b = s[(f.channel + 1) % 3], d = s[(f.channel + 2) % 3], top = o[0] > o[1] ? o[0] : o[1], low = o[0] < o[1] ? o[0] : o[1];
        top = top > o[2] ? top : o[2];
        low = low < o[2] ? low : o[2];
        good += a > b + b / 8 + 18 && a > d + d / 8 + 18 && low > 9 * 40 && top - low < top / 3;
    }
    return good;
}

// Was die Kamera vom Muster noch auflöst, macht das Feld im Foto zu dunkel, denn gemittelt wird hinter ihrer Tonkurve. Der Rest
// steht in der Helligkeit: die Farbe selbst speichert ein JPEG nur halb so fein.
struct patch { double value, luma, square; int count, solid; };
struct cell { struct patch part[9]; int channel, level; };

static float rough(const struct patch *p)                    // Streuung der Helligkeit im Feld
{
    return (float)fmax(p->square / p->count - p->luma * p->luma / p->count / p->count, 0);
}

// eine Zelle auswerten: bei welchem Wert ist ein einfarbiges Feld so hell wie das Muster? Aus den fünf Musterfeldern kommt eine
// schiefe Ebene, die einfarbigen werden je an ihrem Ort damit verglichen
static float match(const struct cell *z, const struct response *r, float *contrast)
{
    static const float px[9] = { -1, 0, 1, -1, 0, 1, -1, 0, 1 }, py[9] = { -1, -1, -1, 0, 0, 0, 1, 1, 1 };
    float mean[9], luma[9], sw = 0, sx = 0, sy = 0, sxx = 0, sxy = 0, quiet = 0, power, gain, a, e, p0 = 0, gx = 0, gy = 0;

    for (int k = 0; k < 9; k++) {
        mean[k] = (float)fmax(z->part[k].value / z->part[k].count, 1);
        luma[k] = (float)(z->part[k].luma / z->part[k].count);
    }
    // Steigung der Kamera an dieser Stelle: Licht über Fotowert, und Fotowert über Helligkeit
    for (int k = 0; k < 9; k++)
        if (z->part[k].solid >= 0) {
            float x = logf(response_light(r, z->part[k].solid)), y = logf(mean[k]);

            sw++, sx += x, sy += y, sxx += x * x, sxy += x * y;
            quiet += rough(&z->part[k]) / 4;
        }
    power = 1 / fminf(fmaxf((sw * sxy - sx * sy) / (sw * sxx - sx * sx), .15f), 1.2f);
    sw = sx = sy = sxx = sxy = 0;
    for (int k = 0; k < 9; k++)
        if (z->part[k].solid >= 0)
            sw++, sx += luma[k], sy += mean[k], sxx += luma[k] * luma[k], sxy += luma[k] * mean[k];
    gain = (sw * sxy - sx * sy) / fmaxf(sw * sxx - sx * sx, .01f);
    *contrast = 0;
    for (int k = 0; k < 9; k++)
        if (z->part[k].solid < 0) {
            // die 1,2: Handys schärfen nach, das hebt den Rest über das hinaus, was die Linse gesehen hat
            float left = fmaxf(rough(&z->part[k]) - quiet, 0) * gain * gain / (mean[k] * mean[k]), v = logf(mean[k] * (1 + (power - 1) * left / 2 / 1.2f));

            *contrast += sqrtf(left) / 5;
            p0 += v / 5, gx += v * px[k] / 4, gy += v * py[k] / 4;
        }
    sw = sx = sy = sxx = sxy = 0;
    for (int k = 0; k < 9; k++)
        if (z->part[k].solid >= 0) {
            float x = logf(z->part[k].solid / 255.f), y = logf(mean[k]) - (p0 + gx * px[k] + gy * py[k]), w = 1 / (.004f + y * y);

            sw += w, sx += w * x, sy += w * y, sxx += w * x * x, sxy += w * x * y;
        }
    a = (sw * sxy - sx * sy) / (sw * sxx - sx * sx);
    e = (sy - a * sx) / sw;
    return a > .05f ? expf(-e / a) * 255 : 0;
}

enum chart_result chart_read(const struct chart *c, const uint8_t *rgb, int width, int height, size_t rowBytes, struct reading *out)
{
    struct photo photo = { rgb, width, height, rowBytes };
    struct plane g = { NULL, 0, 0, ((width > height ? width : height) + 1999) / 2000 };
    struct mark m[14];
    struct cell *z = NULL;
    double h[9], best[9];
    float from[4][2], code[3][CHART_LEVELS][2], contrast = 0;
    int found, top = 0, bright = 0, faint = 0, all = 0;
    enum chart_result result = CHART_GOOD;

    memset(out, 0, sizeof(*out));
    if (width < 200 || height < 200)
        return CHART_TOO_FAR;
    g.w = width / g.by;
    g.h = height / g.by;
    g.p = malloc((size_t)g.w * g.h);
    if (g.p == NULL)
        return CHART_NOT_FOUND;
    for (int y = 0; y < g.h; y++)
        for (int x = 0; x < g.w; x++) {
            uint32_t s = 0;

            for (int j = 0; j < g.by; j++) {
                const uint8_t *q = rgb + (size_t)(y * g.by + j) * rowBytes + (size_t)x * g.by * 3;

                for (int i = 0; i < g.by; i++, q += 3)
                    s += q[0] + 2u * q[1] + q[2];
            }
            g.p[(size_t)y * g.w + x] = (uint8_t)(s / (4u * g.by * g.by));
        }
    found = marks(&g, m, 14);
    free(g.p);
    for (int i = 0; i < 4; i++)
        corner(c, i, &from[i][0], &from[i][1]);

    // aus allen Funden die vier, bei denen die Farben der Felder stimmen
    for (int a = 0; a < found; a++)
        for (int b = a + 1; b < found; b++)
            for (int d = b + 1; d < found; d++)
                for (int e = d + 1; e < found; e++) {
                    int four[4] = { a, b, d, e };
                    float mx = 0, my = 0, angle[4], small = 1e9f, large = 0;

                    for (int i = 0; i < 4; i++) {
                        mx += m[four[i]].x / 4;
                        my += m[four[i]].y / 4;
                        small = fminf(small, m[four[i]].unit);
                        large = fmaxf(large, m[four[i]].unit);
                    }
                    if (large > small * 2.2f)
                        continue;
                    for (int i = 0; i < 4; i++)
                        angle[i] = atan2f(m[four[i]].y - my, m[four[i]].x - mx);
                    for (int i = 1; i < 4; i++)
                        for (int k = i; k > 0 && angle[k - 1] > angle[k]; k--) {
                            float t = angle[k];
                            int n = four[k];
                            angle[k] = angle[k - 1], angle[k - 1] = t;
                            four[k] = four[k - 1], four[k - 1] = n;
                        }
                    for (int turn = 0; turn < 4; turn++) {
                        float to[4][2];
                        int good;

                        for (int i = 0; i < 4; i++) {
                            to[i][0] = (m[four[(i + turn) % 4]].x + .5f) * g.by;
                            to[i][1] = (m[four[(i + turn) % 4]].y + .5f) * g.by;
                        }
                        if (!homography(from, to, h) || (good = fits(c, &photo, h)) <= top)
                            continue;
                        top = good;
                        memcpy(best, h, sizeof(best));
                        memcpy(out->corner, to, sizeof(to));
                    }
                }
    if (top < 26)
        return CHART_NOT_FOUND;
    z = calloc(CHART_CELLS, sizeof(*z));
    if (z == NULL)
        return CHART_NOT_FOUND;
    out->field = 1 << 20;
    for (int i = 0; i < CHART_CELLS; i++) {
        for (int k = 0; k < 9; k++) {
            struct field f = field(c, i, k);
            double x0, y0, x1, y1, x2, y2;
            int nx, ny;

            z[i].channel = f.channel;
            z[i].level = f.level;
            z[i].part[k].solid = f.solid;
            through(best, f.x, f.y, &x0, &y0);
            through(best, f.x + c->field, f.y, &x1, &y1);
            through(best, f.x, f.y + c->field, &x2, &y2);
            nx = (int)(hypot(x1 - x0, y1 - y0) * .56);
            ny = (int)(hypot(x2 - x0, y2 - y0) * .56);
            if (nx < out->field)
                out->field = nx;
            if (ny < out->field)
                out->field = ny;
            nx = nx < 1 ? 1 : nx > 90 ? 90 : nx;
            ny = ny < 1 ? 1 : ny > 90 ? 90 : ny;
            for (int y = 0; y < ny; y++)
                for (int x = 0; x < nx; x++) {
                    const uint8_t *q;
                    double u, v;

                    through(best, f.x + c->field * (.22 + .56 * (x + .5) / nx), f.y + c->field * (.22 + .56 * (y + .5) / ny), &u, &v);
                    if ((q = pixel(&photo, u, v)) != NULL) {
                        struct patch *p = &z[i].part[k];
                        double light = .299 * q[0] + .587 * q[1] + .114 * q[2];

                        p->value += q[f.channel];
                        p->luma += light;
                        p->square += light * light;
                        p->count++;
                        if (f.solid >= 0) {
                            all++;
                            bright += q[f.channel] >= 252;
                            faint += q[f.channel] <= 6;
                        }
                    }
                }
            if (z[i].part[k].count < 20) {
                free(z);
                return CHART_TOO_FAR;
            }
        }
    }
    out->field = (int)(out->field / .56);
    if (out->field < 13)
        result = CHART_TOO_FAR;
    else if (bright > all / 50)
        result = CHART_TOO_BRIGHT;
    else if (faint > all / 12)
        result = CHART_TOO_DARK;
    for (int k = 0; k < 3; k++)
        response_power(&out->channel[k], 2.2f);
    // der Vergleich hängt über die Musterreste schwach von der Kurve ab, die er erst ergibt
    for (int pass = 0; pass < 4 && result == CHART_GOOD; pass++) {
        contrast = out->spread = 0;
        for (int i = 0; i < CHART_CELLS; i++) {
            float one;

            code[z[i].channel][z[i].level][i >= CHART_CELLS / 2] = match(&z[i], &out->channel[z[i].channel], &one);
            contrast += one / CHART_CELLS;
        }
        for (int k = 0; k < 3 && result == CHART_GOOD; k++) {
            float at[CHART_LEVELS], light[CHART_LEVELS], half = response_light(&out->channel[k], HALF);

            for (int i = 0; i < CHART_LEVELS; i++) {
                const float *v = code[k][i];

                at[i] = (v[0] + v[1]) / 2;
                light[i] = levels[i].on / 4.f * (levels[i].full == HALF ? half : 1);
                out->spread = fmaxf(out->spread, fabsf(v[0] - v[1]));
            }
            if (!response_set(&out->channel[k], at, light, CHART_LEVELS))
                result = CHART_UNSURE;
        }
    }
    out->lines = contrast;
    for (int k = 0; k < 3; k++)
        out->gamma[k] = logf(.5f) / logf(response_code(&out->channel[k], .5f) / 255);
    if ((result == CHART_GOOD || result == CHART_UNSURE) && contrast > .3f)     // der bessere Rat
        result = CHART_TOO_CLOSE;
    else if (result == CHART_GOOD && out->spread > 14)
        result = CHART_UNSURE;
    free(z);
    return result;
}
