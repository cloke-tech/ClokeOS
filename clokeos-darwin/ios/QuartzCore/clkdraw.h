/* Software-Compositor für iOS-Apps: mischt Ebeneninhalte (BGRA, vormultipliziert, oben zuerst) in einen Bildpuffer. Reines C. */
#ifndef CLKDRAW_H
#define CLKDRAW_H
#include <stdint.h>
#include <stdbool.h>

typedef struct { uint32_t *px; int w, h, stride; int ox, oy; } clk_target;   /* stride in Pixeln; ox/oy: Geräteposition von px[0] */
typedef struct { int x0, y0, x1, y1; } clk_irect;
/* Rundrechteck in Gerätepixeln; r[4]: links oben, rechts oben, links unten, rechts unten */
typedef struct { float x0, y0, x1, y1, r[4]; } clk_rrect;
#define CLK_MAXCLIP 6
typedef struct { clk_irect r; int n; clk_rrect rr[CLK_MAXCLIP]; } clk_clip;
/* Abbildung Ebene -> Gerät als 3x3 (Zeilenvektor): X = x*a+y*c+tx, Y = x*b+y*d+ty, W = x*g+y*h+i */
typedef struct { double a, b, g, c, d, h, tx, ty, i; } clk_mat;

clk_irect clk_isect(clk_irect a, clk_irect b);
bool clk_iempty(clk_irect r);
clk_mat clk_mat_mul(clk_mat a, clk_mat b);            /* erst a, dann b */
bool clk_mat_inv(clk_mat m, clk_mat *out);
bool clk_mat_simple(const clk_mat *m);                 /* nur Verschiebung und positive Skalierung */
bool clk_mat_affine(const clk_mat *m);
void clk_mat_apply(const clk_mat *m, double x, double y, double *X, double *Y);
clk_irect clk_mat_bounds(const clk_mat *m, double x, double y, double w, double h);

/* Rechteck x,y,w,h (Ebenenkoordinaten) mit Eckradien füllen; rgba nicht vormultipliziert 0..1 */
void clk_fill(clk_target *t, const clk_clip *clip, const clk_mat *m, double x, double y, double w, double h, const float r[4],
              const double rgba[4], double alpha);
/* Rand innen entlang des Rechtecks */
void clk_stroke(clk_target *t, const clk_clip *clip, const clk_mat *m, double x, double y, double w, double h, const float r[4],
                double bw, const double rgba[4], double alpha);
/* Bild: Ausschnitt sx,sy,sw,sh (Pixel) auf das Rechteck; tint != NULL: Bild nur als Alpha-Maske in dieser Farbe */
typedef struct { const uint32_t *px; int w, h, stride; } clk_image;
void clk_blit(clk_target *t, const clk_clip *clip, const clk_mat *m, const clk_image *im, double sx, double sy, double sw, double sh,
              double x, double y, double w, double h, const float r[4], const double *tint, double alpha, bool nearest);
/* ganze Gruppe (gleicher Maßstab, Position aus ox/oy) einmischen; mask: gleich großer Puffer, dessen Alpha multipliziert wird */
void clk_group(clk_target *t, const clk_clip *clip, const clk_target *g, const clk_target *mask, double alpha);
void clk_blur(uint32_t *px, int w, int h, int stride, double radius);
void clk_saturate(uint32_t *px, int w, int h, int stride, double sat);
/* Verläufe: stops aufsteigend 0..1, rgba je 4; type 0 linear, 1 radial, 2 konisch; Punkte in Einheitskoordinaten */
void clk_gradient(uint32_t *px, int w, int h, int stride, int type, int n, const double *stops, const double *rgba, double sx, double sy,
                  double ex, double ey);
#endif
