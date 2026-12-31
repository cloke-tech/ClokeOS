// profile.c: siehe profile.h
#include "profile.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

void panel_read(struct panel *p, const uint8_t *e, size_t length)
{
    static const uint8_t start[8] = { 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0 };
    float v[8];
    unsigned sum = 0;

    memset(p, 0, sizeof(*p));
    if (length < 128 || memcmp(e, start, 8) != 0)
        return;
    for (int i = 0; i < 128; i++)
        sum += e[i];
    if (sum & 255)
        return;
    for (int i = 0; i < 8; i++)          // Rx Ry Gx Gy Bx By Wx Wy, unten je zwei Bits
        v[i] = (e[0x1b + i] << 2 | (e[0x19 + i / 4] >> (6 - 2 * (i % 4)) & 3)) / 1024.f;
    memcpy(p->red, v, 8);
    memcpy(p->green, v + 2, 8);
    memcpy(p->blue, v + 4, 8);
    // manche Bildschirme tragen hier Unsinn ein
    p->colors = v[0] > .52f && v[0] < .74f && v[1] > .25f && v[1] < .40f && v[2] > .13f && v[2] < .40f && v[3] > .48f && v[3] < .83f &&
                v[4] > .11f && v[4] < .20f && v[5] > .01f && v[5] < .17f;
    for (int i = 0x36; i <= 0x6c; i += 18) {
        const uint8_t *d = e + i;

        if (d[0] || d[1]) {
            if (p->width == 0) {          // der erste Eintrag ist die eigene Auflösung
                p->width = d[2] | (d[4] & 0xf0) << 4;
                p->height = d[5] | (d[7] & 0xf0) << 4;
                if (d[17] & 0x80)
                    p->height *= 2;
            }
        } else if (d[3] == 0xfc) {
            int n = 0;

            for (int k = 5; k < 18 && d[k] >= 32 && d[k] < 127; k++)
                p->name[n++] = (char)d[k];
            while (n > 0 && p->name[n - 1] == ' ')
                n--;
            p->name[n] = 0;
        }
    }
}

static bool invert(const double m[9], double o[9])
{
    double d = 0;

    for (int i = 0; i < 9; i++) {
        int r = i % 3, c = i / 3, r1 = (r + 1) % 3, r2 = (r + 2) % 3, c1 = (c + 1) % 3, c2 = (c + 2) % 3;

        o[i] = m[r1 * 3 + c1] * m[r2 * 3 + c2] - m[r1 * 3 + c2] * m[r2 * 3 + c1];
    }
    for (int i = 0; i < 3; i++)
        d += m[i] * o[i * 3];
    if (fabs(d) < 1e-6)
        return false;
    for (int i = 0; i < 9; i++)
        o[i] /= d;
    return true;
}

// Grundfarben → XYZ, so gewichtet, dass gleich viel von allen dreien D65 ergibt
static bool to_xyz(const float r[2], const float g[2], const float b[2], double m[9])
{
    static const double white[3] = { .95047, 1, 1.08883 };
    const float *p[3] = { r, g, b };
    double back[9];

    for (int k = 0; k < 3; k++) {
        m[k] = p[k][0] / p[k][1];
        m[3 + k] = 1;
        m[6 + k] = (1 - p[k][0] - p[k][1]) / p[k][1];
    }
    if (!invert(m, back))
        return false;
    for (int k = 0; k < 3; k++) {
        double s = back[k * 3] * white[0] + back[k * 3 + 1] * white[1] + back[k * 3 + 2] * white[2];

        for (int i = 0; i < 3; i++)
            m[i * 3 + k] *= s;
    }
    return true;
}

// Das Weiß des Bildschirms gilt hier als richtig, dafür sorgt der Vergleich mit dem Handy: Grau bleibt Grau. Kann der Bildschirm
// weniger Farben als sRGB, würde die volle Umrechnung satte Farben abschneiden; dann nur so weit, wie es ohne geht.
float primaries_share(const struct panel *p, float matrix[9])
{
    static const float red[2] = { .64f, .33f }, green[2] = { .30f, .60f }, blue[2] = { .15f, .06f };
    double s[9], d[9], back[9], share = 1;

    for (int i = 0; i < 9; i++)
        matrix[i] = i % 4 == 0;
    if (!p->colors || !to_xyz(red, green, blue, s) || !to_xyz(p->red, p->green, p->blue, d) || !invert(d, back))
        return 0;
    for (int i = 0; i < 9; i++) {
        double m = 0, one = i % 4 == 0;

        for (int k = 0; k < 3; k++)
            m += back[i / 3 * 3 + k] * s[k * 3 + i % 3];
        d[i] = m;
        if (m > 1.03)
            share = fmin(share, .03 / (m - 1));
        if (m < -.03)
            share = fmin(share, .03 / (one - m));
    }
    for (int i = 0; i < 9; i++)
        matrix[i] = (float)((1 - share) * (i % 4 == 0) + share * d[i]);
    return (float)share;
}

void white_gains(float warm, float pink, float gain[3])
{
    float most = 0;

    gain[0] = expf(.28f * warm);
    gain[1] = expf(-.14f * pink);
    gain[2] = expf(-.28f * warm);
    for (int k = 0; k < 3; k++)
        most = fmaxf(most, gain[k]);
    for (int k = 0; k < 3; k++)
        gain[k] /= most;
}

void wish_color(const struct wish *w, const struct panel *p, struct cloke_color *out)
{
    float gain[3], matrix[9], lift = fminf(fmaxf(w->dark - DARK_USUAL, 0), 40);

    memset(out, 0, sizeof(*out));
    out->version = CLOKE_COLOR_VERSION;
    out->flags = CLOKE_COLOR_STAGE;
    white_gains(w->warm, w->pink, gain);
    if (w->primaries)
        primaries_share(p, matrix);
    for (int i = 0; i < 9; i++)
        out->matrix[i] = gain[i / 3] * (w->primaries ? matrix[i] : i % 4 == 0);
    for (int k = 0; k < 3; k++)
        for (int i = 0; i < 256; i++) {
            float code = w->measured ? response_code(&w->tone[k], powf(i / 255.f, 2.2f)) : i, rest = 1 - code / 80;

            // Schwarz bleibt Schwarz; alles darüber beginnt dort, wo man etwas sieht, und bei 80 ist die Kurve wieder die alte
            if (i > 0 && lift > 0 && rest > 0)
                code += lift * rest * rest * fminf(i / DARK_USUAL, 1);
            out->curve[k][i] = (uint16_t)lrintf(fminf(fmaxf(code, 0), 255) / 255 * 65535);
        }
}
