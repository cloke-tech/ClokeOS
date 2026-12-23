// clicon.m - ClokeOS: zeichnet die farbigen Symbole (Programme, Ordner, Dateien, Laufwerke, Bilder) aus Glasschichten.
//
//   clicon <symbole.json> <ausgabeordner>      die JSON-Datei schreibt clicons.py
//
// Läuft beim Bauen auf dem Mac. Jede Schicht ist ein SVG-Stück: seine Deckung ist die Form des Glases, seine Farbe die Tönung.
// Gerechnet wird mit 1024 Punkten und Fließkomma: der Hintergrund schimmert unscharf und am Rand gebrochen durch, Licht kommt von
// oben links, dazu Gegenschein, dunkle Kante und ein weicher Schatten auf die Schicht darunter. Stile je Programm:
//   light wie gezeichnet, dark dunkle Grundform und farbiges Motiv, clear durchsichtig, mono Grauwerte (die Tönung kommt zur Laufzeit)
#import <AppKit/AppKit.h>
#include <dispatch/dispatch.h>
#include <math.h>

#define S 1024
typedef struct { float r, g, b, a; } px4;       // vormultipliziert
enum { Light, Dark, Clear, Mono };

static float cl(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
static float mix(float a, float b, float t) { return a + (b - a) * t; }
static float lum(float r, float g, float b) { return .2126f * r + .7152f * g + .0722f * b; }

static void hex(NSString *s, float o[3])
{
    unsigned v = 0;
    [[NSScanner scannerWithString:[s substringFromIndex:1]] scanHexInt:&v];
    o[0] = (v >> 16 & 255) / 255.0f, o[1] = (v >> 8 & 255) / 255.0f, o[2] = (v & 255) / 255.0f;
}

// ein SVG-Stück in 1024 x 1024 Bildpunkte
static px4 *raster(NSString *body)
{
    NSString *svg = [NSString stringWithFormat:@"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">%@</svg>",
                     S, S, S, S, body];
    NSImage *image = [[NSImage alloc] initWithData:[svg dataUsingEncoding:NSUTF8StringEncoding]];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:S pixelsHigh:S bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:S * 4 bitsPerPixel:32];
    px4 *out = calloc(S * S, sizeof(px4));

    if (image == nil) {
        fprintf(stderr, "SVG nicht lesbar: %.120s\n", [body UTF8String]);
        exit(1);
    }
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [image drawInRect:NSMakeRect(0, 0, S, S)];
    [NSGraphicsContext restoreGraphicsState];
    const unsigned char *p = [rep bitmapData];
    for (int i = 0; i < S * S; i++)
        out[i] = (px4){ p[i * 4] / 255.0f, p[i * 4 + 1] / 255.0f, p[i * 4 + 2] / 255.0f, p[i * 4 + 3] / 255.0f };
    return out;
}

// drei Mittelungen je Richtung, n Werte je Punkt
static void blur(float *v, int n, int r)
{
    float *line = malloc(S * n * sizeof(float));

    if (r < 1) {
        free(line);
        return;
    }
    for (int pass = 0; pass < 6; pass++) {
        size_t step = pass & 1 ? (size_t)S * n : (size_t)n, next = pass & 1 ? (size_t)n : (size_t)S * n;
        for (int i = 0; i < S; i++) {
            float *base = v + i * next;
            for (int k = 0; k < S; k++)
                memcpy(line + k * n, base + k * step, n * sizeof(float));
            for (int c = 0; c < n; c++) {
                double sum = 0;
                for (int k = -r; k <= r; k++)
                    sum += line[(k < 0 ? 0 : k >= S ? S - 1 : k) * n + c];
                for (int k = 0; k < S; k++) {
                    base[k * step + c] = (float)(sum / (2 * r + 1));
                    sum += line[(k + r + 1 >= S ? S - 1 : k + r + 1) * n + c] - line[(k - r < 0 ? 0 : k - r) * n + c];
                }
            }
        }
    }
    free(line);
}

// genauer Abstand nach innen zum Rand der Form (Felzenszwalb/Huttenlocher)
static void edt1(const float *f, float *d, int *v, float *z, int n)
{
    int k = 0;
    v[0] = 0, z[0] = -1e20f, z[1] = 1e20f;
    for (int q = 1; q < n; q++) {
        float s;
        do {
            int p = v[k];
            s = ((f[q] + (float)q * q) - (f[p] + (float)p * p)) / (2 * q - 2 * p);
        } while (s <= z[k] && --k >= 0);
        k++;
        v[k] = q, z[k] = s, z[k + 1] = 1e20f;
    }
    k = 0;
    for (int q = 0; q < n; q++) {
        while (z[k + 1] < q)
            k++;
        d[q] = (float)(q - v[k]) * (q - v[k]) + f[v[k]];
    }
}

static float *inside(const float *mask)
{
    float *d = malloc(S * S * sizeof(float)), f[S], o[S], z[S + 1];
    int v[S];

    for (int i = 0; i < S * S; i++)
        d[i] = mask[i] > .5f ? 1e12f : 0;
    for (int x = 0; x < S; x++) {
        for (int y = 0; y < S; y++) f[y] = d[y * S + x];
        edt1(f, o, v, z, S);
        for (int y = 0; y < S; y++) d[y * S + x] = o[y];
    }
    for (int y = 0; y < S; y++) {
        memcpy(f, d + y * S, sizeof(f));
        edt1(f, d + y * S, v, z, S);
    }
    for (int i = 0; i < S * S; i++)
        d[i] = d[i] > 1e11f ? 600 : sqrtf(d[i]) - (d[i] > 0 ? 1 : 0) + (mask[i] < 1 ? mask[i] : 0);
    return d;
}

static px4 sample(const px4 *b, float x, float y)
{
    x = cl(x, 0, S - 1.01f), y = cl(y, 0, S - 1.01f);
    int ix = (int)x, iy = (int)y;
    float fx = x - ix, fy = y - iy;
    const px4 *p = b + iy * S + ix, *q = p + S;
    px4 o;
#define M(c) o.c = mix(mix(p[0].c, p[1].c, fx), mix(q[0].c, q[1].c, fx), fy)
    M(r); M(g); M(b); M(a);
#undef M
    return o;
}

typedef struct {
    float opacity, blur, rim, shadow, shadowBlur, shadowY, lens, press, keep, gradient, hair, sat;
} mat;

static float val(NSDictionary *d, NSString *k, float f) { return d[k] ? [d[k] floatValue] : f; }

// Farbe einer Schicht im gewählten Stil; hue: die Farbe des Symbols
static void restyle(px4 *paint, int style, const float hue[3], float keep)
{
    if (style == Light)
        return;
    for (int i = 0; i < S * S; i++) {
        float a = paint[i].a;
        if (a <= 0)
            continue;
        float r = paint[i].r / a, g = paint[i].g / a, b = paint[i].b / a;
        float hi = fmaxf(r, fmaxf(g, b)), lo = fminf(r, fminf(g, b)), l = lum(r, g, b), n = (1 - cl((hi - lo) * 3.2f, 0, 1)) * (1 - keep);
        if (style == Dark) {
            r *= mix(1, hue[0], n), g *= mix(1, hue[1], n), b *= mix(1, hue[2], n);
        } else if (style == Clear) {
            a *= .34f + .66f * l;
            r = g = b = 1;
        } else {
            r = g = b = cl(.12f + l * .86f, 0, 1);
        }
        paint[i] = (px4){ r * a, g * a, b * a, a };
    }
}

// eine Schicht auf die Leinwand; clip: Deckung der Grundform oder NULL
static void layer(px4 *canvas, px4 *paint, const mat *m, const float *clip, const float shadowColor[3])
{
    size_t n = S * S;
    float *mask = malloc(n * sizeof(float)), *dist, *soft, *shadow = NULL;
    px4 *back = NULL;
    int top = S, bottom = 0;

    for (int i = 0; i < S * S; i++) {
        mask[i] = paint[i].a;
        if (mask[i] > .05f) {
            if (i / S < top) top = i / S;
            if (i / S > bottom) bottom = i / S;
        }
    }
    // Form ohne die Durchsichtigkeit der Farbe: der größte Wert ist ganz gedeckt
    float peak = 0;
    for (int i = 0; i < S * S; i++)
        peak = fmaxf(peak, mask[i]);
    if (peak <= 0) {
        free(mask);
        return;
    }
    dist = inside(mask);
    soft = malloc(n * sizeof(float));
    memcpy(soft, dist, n * sizeof(float));
    blur(soft, 1, 2);

    if (m->shadow > 0) {
        int off = (int)lroundf(m->shadowY);
        shadow = calloc(n, sizeof(float));
        for (int y = 0; y < S; y++)
            if (y - off >= 0 && y - off < S)
                memcpy(shadow + y * S, mask + (y - off) * S, S * sizeof(float));
        blur(shadow, 1, (int)(m->shadowBlur / 3 + .5f));
        for (int i = 0; i < S * S; i++) {
            float a = shadow[i] * m->shadow * (clip ? clip[i] : 1), k = 1 - a;
            canvas[i] = (px4){ canvas[i].r * k + shadowColor[0] * a, canvas[i].g * k + shadowColor[1] * a, canvas[i].b * k + shadowColor[2] * a, canvas[i].a * k + a };
        }
        free(shadow);
    }
    if (m->opacity < 1) {
        back = malloc(n * sizeof(px4));
        memcpy(back, canvas, n * sizeof(px4));
        blur((float *)back, 4, (int)(m->blur / 3 + .5f));
    }

    for (int y = 0; y < S; y++) {
        for (int x = 0; x < S; x++) {
            int i = y * S + x;
            float cov = mask[i];
            if (clip)
                cov *= clip[i];
            if (cov <= 0)
                continue;
            float d = dist[i], nx = 0, ny = 0;
            if (x > 1 && y > 1 && x < S - 2 && y < S - 2 && d < 90) {
                nx = soft[i + 2] - soft[i - 2], ny = soft[i + 2 * S] - soft[i - 2 * S];
                float l = sqrtf(nx * nx + ny * ny);
                if (l > .02f)
                    nx /= l, ny /= l;
                else
                    nx = ny = 0;
            }
            float r = paint[i].r / mask[i], g = paint[i].g / mask[i], b = paint[i].b / mask[i], a = 1;
            if (back) {
                float e = 1 - cl(d, 0, m->lens) / m->lens, off = m->lens * (1 - sqrtf(1 - e * e));
                px4 q = sample(back, x + nx * off, y + ny * off);
                float l = lum(q.r, q.g, q.b), o = m->opacity;
                q.r = l + (q.r - l) * m->sat, q.g = l + (q.g - l) * m->sat, q.b = l + (q.b - l) * m->sat;
                r = r * o + fmaxf(q.r, 0) * (1 - o), g = g * o + fmaxf(q.g, 0) * (1 - o), b = b * o + fmaxf(q.b, 0) * (1 - o);
                a = o + q.a * (1 - o);       // r, g, b sind jetzt mit a vormultipliziert
            }
            float v = bottom > top ? cl((float)(y - top) / (bottom - top), 0, 1) : .5f, up = m->gradient * (1 - 2 * v);
            if (up > 0)
                r = mix(r, a, up), g = mix(g, a, up), b = mix(b, a, up);
            else
                r *= 1 + up, g *= 1 + up, b *= 1 + up;
            float dot = -(nx * -.5f + ny * -.866f), l1 = dot > 0 ? dot : 0, l2 = dot < 0 ? -dot : 0;
            if (m->press) {      // eingeprägt: oben ein Schatten von innen, unten Licht
                float in = expf(-d / 9);
                float dark = .34f * l1 * in, light = .55f * l2 * expf(-d / 4);
                r *= 1 - dark, g *= 1 - dark, b *= 1 - dark;
                r = mix(r, a, light), g = mix(g, a, light), b = mix(b, a, light);
            } else if (m->rim > 0 && d < 120) {
                float lobe = l1 + .5f * l2;
                float spec = m->rim * (.07f + .90f * powf(l1, 1.8f) + .52f * powf(l2, 2.4f)) * expf(-powf((d - 5) / 4.6f, 2));
                float glow = m->rim * .24f * (.18f + .82f * lobe) * expf(-d / 26);
                float dark = .11f * (1 - .8f * l1) * expf(-powf((d - 15) / 9, 2)), hair = m->hair * (1 - .55f * l1) * expf(-powf(d / 2.6f, 2));
                float w = cl(spec + glow, 0, .97f);
                r *= 1 - dark, g *= 1 - dark, b *= 1 - dark;
                r = mix(r, 1, w), g = mix(g, 1, w), b = mix(b, 1, w), a = mix(a, 1, w);
                r *= 1 - hair, g *= 1 - hair, b *= 1 - hair, a = mix(a, 1, hair * .5f);
            }
            float k = 1 - cov * a;
            canvas[i] = (px4){ canvas[i].r * k + r * cov, canvas[i].g * k + g * cov, canvas[i].b * k + b * cov, canvas[i].a * k + a * cov };
        }
    }
    free(mask);
    free(dist);
    free(soft);
    free(back);
}

static void save(const px4 *c, int size, NSString *file)
{
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:size * 4 bitsPerPixel:32];
    unsigned char *p = [rep bitmapData];
    double f = (double)S / size;
    unsigned seed = 1;

    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            double s[4] = { 0 }, w = 0;
            // Flächenmittel; bei kleinen Größen eine Spur schärfer, weil der Filter schmaler ist als das Feld
            double x0 = x * f, x1 = x0 + f, y0 = y * f, y1 = y0 + f;
            for (int j = (int)y0; j < y1 && j < S; j++) {
                double wy = fmin(j + 1, y1) - fmax(j, y0);
                for (int i = (int)x0; i < x1 && i < S; i++) {
                    double k = wy * (fmin(i + 1, x1) - fmax(i, x0));
                    const px4 *q = c + j * S + i;
                    s[0] += q->r * k, s[1] += q->g * k, s[2] += q->b * k, s[3] += q->a * k, w += k;
                }
            }
            for (int k = 0; k < 4; k++) {
                seed = seed * 1103515245 + 12345;
                double noise = k < 3 && s[3] / w > .02 ? ((seed >> 16 & 255) / 255.0 - .5) * .9 : 0;   // gegen Streifen in dunklen Verläufen
                p[(y * size + x) * 4 + k] = (unsigned char)(cl((float)(s[k] / w), 0, 1) * 255 + .5 + (s[k] / w > .004 && s[k] / w < .996 ? noise : 0));
            }
            for (int k = 0; k < 3; k++)
                if (p[(y * size + x) * 4 + k] > p[(y * size + x) * 4 + 3])
                    p[(y * size + x) * 4 + k] = p[(y * size + x) * 4 + 3];
        }
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:[file stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES];
}

static void draw(NSDictionary *icon, int style, NSArray *outs, NSString *folder)
{
    px4 *canvas = calloc(S * S, sizeof(px4));
    NSString *kind = icon[@"kind"], *shape = icon[@"shape"];
    float c0[3] = { 1, 1, 1 }, c1[3] = { 1, 1, 1 }, hue[3], shadow[3] = { .08f, .05f, .16f }, *clip = NULL;

    if (icon[@"bg"]) {
        hex(icon[@"bg"][0], c0);
        hex(icon[@"bg"][1], c1);
    }
    float hi = 0;
    for (int c = 0; c < 3; c++) {
        hue[c] = mix(c0[c], 1, .22f);
        hi = fmaxf(hi, hue[c]);
        shadow[c] = c1[c] * .30f * (style == Light ? 1 : .35f);
    }
    for (int c = 0; c < 3; c++)
        hue[c] = cl(hue[c] / hi, 0, 1);
    if (![kind isEqualToString:@"free"]) {
        float t[3], b[3], o0 = 1, o1 = 1;
        static const float dt[3] = { .215f, .205f, .25f }, db[3] = { .075f, .07f, .095f };
        for (int c = 0; c < 3; c++) {
            t[c] = style == Dark ? mix(dt[c], c0[c], .10f) : style == Mono ? .42f : style == Clear ? 1 : c0[c];
            b[c] = style == Dark ? mix(db[c], c1[c], .06f) : style == Mono ? .25f : style == Clear ? 1 : c1[c];
        }
        if (style == Clear)
            o0 = .34f, o1 = .16f;
        NSString *base = [NSString stringWithFormat:@"<defs><linearGradient id=\"bg\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\"><stop offset=\"0\" stop-color=\"rgb(%d,%d,%d)\"/>"
            "<stop offset=\"1\" stop-color=\"rgb(%d,%d,%d)\"/></linearGradient><radialGradient id=\"sheen\" cx=\".3\" cy=\".02\" r=\".85\"><stop offset=\"0\" stop-color=\"#fff\" stop-opacity=\"%g\"/>"
            "<stop offset=\"1\" stop-color=\"#fff\" stop-opacity=\"0\"/></radialGradient></defs><path d=\"%@\" fill=\"url(#bg)\"/><path d=\"%@\" fill=\"url(#sheen)\"/>",
            (int)(t[0] * 255 + .5), (int)(t[1] * 255 + .5), (int)(t[2] * 255 + .5), (int)(b[0] * 255 + .5), (int)(b[1] * 255 + .5), (int)(b[2] * 255 + .5),
            style == Light ? .26 : style == Dark ? .10 : .12, shape, shape];
        px4 *paint = raster(base);
        BOOL square = [kind isEqualToString:@"square"];
        mat m = { .opacity = 1, .rim = square ? 0 : style == Dark ? .62f : .9f, .shadow = square || style == Clear ? 0 : .34f, .shadowBlur = 22, .shadowY = 12, .lens = 30,
                  .gradient = 0, .hair = square ? 0 : .10f, .sat = 1 };
        float black[3] = { .05f, .03f, .10f };
        clip = malloc(S * S * sizeof(float));
        for (int i = 0; i < S * S; i++)
            clip[i] = paint[i].a;
        if (style == Clear) {    // durchsichtige Platte: die Deckung sitzt in der Farbe, die Form bleibt ganz
            m.opacity = (o0 + o1) / 2;
            m.blur = 1;
            m.rim = 1;
        }
        layer(canvas, paint, &m, NULL, black);
        free(paint);
    }
    for (NSDictionary *l in icon[@"layers"]) {
        px4 *paint = raster(l[@"svg"]);
        mat m = { .opacity = val(l, @"o", 1), .blur = val(l, @"blur", 24), .rim = val(l, @"rim", 1), .shadow = val(l, @"shadow", .30f), .shadowBlur = val(l, @"sb", 34),
                  .shadowY = val(l, @"sy", 16), .lens = val(l, @"lens", 30), .press = val(l, @"press", 0), .keep = val(l, @"keep", 0), .gradient = val(l, @"grad", .07f),
                  .hair = val(l, @"hair", .06f), .sat = val(l, @"sat", 1.3f) };
        restyle(paint, style, hue, m.keep);
        if (style == Clear)
            m.shadow *= .45f;
        // Teile mit halber Farbe: Deckung wird zur Tönung, damit der Rand des Glases voll bleibt
        layer(canvas, paint, &m, l[@"free"] ? NULL : clip, shadow);
        free(paint);
    }
    for (NSDictionary *o in outs)
        save(canvas, [o[@"size"] intValue], [folder stringByAppendingPathComponent:o[@"file"]]);
    free(canvas);
    free(clip);
}

int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSArray *icons = argc > 2 ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:NULL] : nil;
        NSString *folder = argc > 2 ? @(argv[2]) : nil;
        NSMutableArray *jobs = [NSMutableArray array];
        NSDictionary *styles = @{ @"light": @(Light), @"dark": @(Dark), @"clear": @(Clear), @"mono": @(Mono) };

        if (icons == nil) {
            fprintf(stderr, "clicon <symbole.json> <ausgabeordner>\n");
            return 1;
        }
        for (NSDictionary *i in icons)
            for (NSString *s in i[@"out"])
                [jobs addObject:@[ i, styles[s], i[@"out"][s] ]];
        // höchstens acht Rechnungen zugleich, jede braucht rund 100 MB
        dispatch_semaphore_t gate = dispatch_semaphore_create(8);
        dispatch_apply([jobs count], dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t k) {
            dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
            @autoreleasepool {
                NSArray *j = jobs[k];
                draw(j[0], [j[1] intValue], j[2], folder);
            }
            dispatch_semaphore_signal(gate);
        });
        printf("%lu Symbole\n", (unsigned long)[jobs count]);
    }
    return 0;
}
