/* Pixelformate von CGImage für Onyx2D. Cocotron kannte nur eine Handvoll und lieferte sonst NULL (Logic Pros Ultrabeat blieb leer: ARGB mit nicht
 * vormultiplizierter Deckung). Hier: jede Bittiefe von 1 bis 16 Bit und 16/32-Bit-Gleitkomma, Grau/RGB/CMYK/Palette mit und ohne Deckung, alle
 * Bytefolgen, Decode-Tabellen, Bildmasken, Maskierungsfarben, Ausschnitte. Gemessen am Mac mit dem Test cgi. */
#import <Foundation/Foundation.h>
#import <Onyx2D/O2ColorSpace.h>
#import <Onyx2D/O2DataProvider.h>
#import <Onyx2D/O2Image.h>
#import <Onyx2D/O2Surface.h>
#include <math.h>

typedef struct { int n, bpc, bpp, info, swap, first, skip; BOOL alpha, pre, flt; } ClkFormat;

static int colorComponents(O2ColorSpaceRef cs) {
    switch ([cs type]) {
    case kO2ColorSpaceModelMonochrome: case kO2ColorSpaceModelIndexed: return 1;
    case kO2ColorSpaceModelRGB: return 3;
    case kO2ColorSpaceModelCMYK: return 4;
    default: return cs ? (int) O2ColorSpaceGetNumberOfComponents(cs) : 1;
    }
}

static BOOL format(ClkFormat *f, size_t bpc, size_t bpp, O2ColorSpaceRef cs, O2BitmapInfo info) {
    int a = info & kO2BitmapAlphaInfoMask, order = info & kO2BitmapByteOrderMask;
    *f = (ClkFormat) { .n = colorComponents(cs), .bpc = (int) bpc, .bpp = (int) bpp, .info = a };
    f->flt = (info & kO2BitmapFloatComponents) != 0;
    f->alpha = a >= kO2ImageAlphaPremultipliedLast && a <= kO2ImageAlphaFirst;
    f->pre = a == kO2ImageAlphaPremultipliedLast || a == kO2ImageAlphaPremultipliedFirst;
    f->first = a == kO2ImageAlphaPremultipliedFirst || a == kO2ImageAlphaFirst || a == kO2ImageAlphaNoneSkipFirst;
    f->skip = a >= kO2ImageAlphaPremultipliedLast && a <= kO2ImageAlphaNoneSkipFirst;
    /* Reihenfolge der Bytes in Einheiten von 2 oder 4; "Standard" ist die Folge im Speicher (groß zuerst) */
    f->swap = order == kO2BitmapByteOrder16Little ? (bpc == 16 || (bpc == 5 && bpp == 16)) : order == kO2BitmapByteOrder32Little ? 3 : 0;
    if (f->n < 1 || f->n > 8 || bpc < 1 || (bpc > 16 && bpc != 32) || (f->flt && bpc < 16))
        return NO;
    if (bpc * (f->n + (f->skip != 0)) == bpp)
        return YES;
    /* gepackt: 1555 und x2101010, die Deckung bekommt die übrigen Bits */
    return f->skip && bpp == (bpc == 5 ? 16 : bpc == 10 ? 32 : 0) && f->n == 3;
}

BOOL ClkImageParametersValid(size_t w, size_t h, size_t bpc, size_t bpp, size_t bpr, O2ColorSpaceRef cs, O2BitmapInfo info, id provider) {
    ClkFormat f;
    int order = (info & kO2BitmapByteOrderMask) >> 12;
    if ((info & kO2BitmapAlphaInfoMask) == kO2ImageAlphaOnly || w == 0 || h == 0 || provider == nil || cs == nil || bpr < (w * bpp + 7) / 8 || !format(&f, bpc, bpp, cs, info))
        return NO;
    if (f.pre && ([cs type] == kO2ColorSpaceModelIndexed || bpc * (f.n + 1) != bpp))
        return NO;
    if ((order == 1 || order == 3) && bpc != 16 && bpp != 16)
        return NO;
    if ((order == 2 || order == 4) && bpc != 32 && (bpp != 32 || bpc == 16))
        return NO;
    return order <= 4;
}

static inline unsigned bits(const uint8_t *row, size_t at, int n, int swap) {
    unsigned v = 0;
    if ((at & 7) == 0 && n == 8)
        return row[(at >> 3) ^ swap];
    for (int got = 0; got < n;) {
        int in = (int) (at & 7), take = MIN(8 - in, n - got);
        v = (v << take) | ((row[(at >> 3) ^ swap] >> (8 - in - take)) & ((1u << take) - 1));
        at += take, got += take;
    }
    return v;
}

static inline float clamp01(float v) { return v > 0 ? (v < 1 ? v : 1) : 0; }   /* NaN wird 0 */

static inline float value(const ClkFormat *f, unsigned v, int n) {
    if (!f->flt)
        return n >= 32 ? v / 4294967295.0f : (float) v / ((1u << n) - 1);
    if (n == 32) { float x; memcpy(&x, &v, 4); return x; }
    __fp16 h; uint16_t s = v; memcpy(&h, &s, 2); return h;
}

/* CMYK des Standard-Druckprofils: zwischen den 16 am Mac gemessenen Eckfarben interpoliert (im Mittel 9/255 daneben, (1-c)(1-k) läge 30 daneben) */
void ClkCMYKToRGB(const float *v, float *rgb) {
    static const uint8_t corner[16][3] = {   /* Stellen: c m y k */
        { 255, 255, 254 }, { 27, 25, 25 }, { 255, 241, 1 }, { 20, 19, 0 }, { 216, 16, 126 }, { 27, 0, 0 }, { 216, 35, 42 }, { 25, 0, 0 },
        { 0, 163, 218 }, { 0, 7, 18 }, { 0, 153, 74 }, { 0, 10, 0 }, { 41, 45, 120 }, { 10, 0, 18 }, { 45, 48, 48 }, { 0, 1, 0 } };
    float sum[3] = { 0 };
    for (int i = 0; i < 16; i++) {
        float w = (i & 8 ? v[0] : 1 - v[0]) * (i & 4 ? v[1] : 1 - v[1]) * (i & 2 ? v[2] : 1 - v[2]) * (i & 1 ? v[3] : 1 - v[3]);
        for (int k = 0; k < 3; k++) sum[k] += w * corner[i][k];
    }
    for (int k = 0; k < 3; k++) rgb[k] = clamp01(sum[k] / 255);
}

@implementation O2Image (ClkFormats)

static const uint8_t *row(O2Image *self, int y, size_t *have) {
    const uint8_t *p = [self directBytes];
    size_t at = self->_bytesPerRow * y;
    if (p == NULL || at >= self->_directLength)
        return NULL;
    *have = self->_directLength - at;
    return p + at;
}


/* Farbe in r, g, b (vormultipliziert) und Deckung eines Laufs */
static void readAny(O2Image *self, int x, int y, O2argb32f *out, int length) {
    ClkFormat f;
    size_t have = 0;
    const uint8_t *p = row(self, y, &have);
    if (p == NULL || !format(&f, self->_bitsPerComponent, self->_bitsPerPixel, self->_colorSpace, self->_bitmapInfo)) {
        memset(out, 0, sizeof *out * length);
        return;
    }
    O2ColorSpaceRef cs = self->_colorSpace, base = cs;
    const uint8_t *pal = NULL;
    size_t hival = 0;
    if ([cs type] == kO2ColorSpaceModelIndexed) {
        pal = [(O2ColorSpace_indexed *) cs paletteBytes], hival = [(O2ColorSpace_indexed *) cs hival];
        base = [(O2ColorSpace_indexed *) cs baseColorSpace];
    }
    int bn = pal ? colorComponents(base) : f.n;
    int other = f.skip ? f.bpp - f.n * f.bpc : 0, off = f.first ? other : 0;
    const O2Float *dec = self->_decode, *key = self->_clkKey;
    float top = pal ? (float) ((1u << MIN(f.bpc, 16)) - 1) : 1;
    for (int i = 0; i < length; i++) {
        size_t at = (size_t) (x + i) * f.bpp;
        O2argb32f *o = out + i;
        if ((at + f.bpp + 7) / 8 > have) { memset(o, 0, sizeof *o); continue; }
        float c[8], a = 1;
        unsigned raw[8];
        BOOL gone = key != NULL;
        if (f.alpha)
{
            unsigned v = bits(p, at + (f.first ? 0 : f.n * f.bpc), other, f.swap);
            a = pal && !f.flt && other <= 8 ? v / 255.0f : clamp01(value(&f, v, other));   /* Palette: Apple nimmt die Deckung als 8-Bit-Zahl */
        }
        for (int k = 0; k < f.n; k++) {
            raw[k] = bits(p, at + off + k * f.bpc, f.bpc, f.swap);
            if (key != NULL && (raw[k] < key[2 * k] || raw[k] > key[2 * k + 1])) gone = NO;
            c[k] = pal ? raw[k] : value(&f, raw[k], f.bpc);
        }
        if (gone) { memset(o, 0, sizeof *o); continue; }
        if (dec != NULL) {
            /* Apple bildet das angegebene Intervall auf 0…1 ab (nicht umgekehrt wie in PDF); Farbe dafür ohne Deckung */
            for (int k = 0; k < f.n; k++) {
                float d0 = dec[2 * k], d1 = dec[2 * k + 1], v = c[k];
                if (f.pre) v = a > 0 ? MIN(v / a, 1) : 0;
                v = clamp01(d1 != d0 ? (v - d0) / (d1 - d0) : 0);
                c[k] = f.pre ? v * a : v * top;
            }
        }
        if (self->_isMask) {
            o->r = o->g = o->b = o->a = 1 - clamp01(c[0]);
            continue;
        }
        if (pal) {
            size_t ix = MIN((size_t) (c[0] + 0.5f), hival);
            for (int k = 0; k < bn && k < 8; k++) c[k] = pal[ix * bn + k] / 255.0f;
        }
        if (bn == 1) o->r = o->g = o->b = f.pre && f.n == 1 && !pal ? MIN(clamp01(c[0]), a) : clamp01(c[0]);
        else if (bn == 3) o->r = clamp01(c[0]), o->g = clamp01(c[1]), o->b = clamp01(c[2]);
        else if (bn == 4) {
            for (int k = 0; k < 4; k++) c[k] = f.pre ? (a > 0 ? clamp01(c[k] / a) : 0) : clamp01(c[k]);
            ClkCMYKToRGB(c, &o->r);
            if (f.pre) o->r *= a, o->g *= a, o->b *= a;
        } else o->r = o->g = o->b = 0;
        if (f.alpha && !f.pre) o->r *= a, o->g *= a, o->b *= a;
        o->a = a;
    }
}

static O2argb32f *readAny32(O2Image *self, int x, int y, O2argb32f *span, int length) { readAny(self, x, y, span, length); return NULL; }

static O2argb8u *readAny8(O2Image *self, int x, int y, O2argb8u *span, int length) {
    O2argb32f part[64];
    for (int i = 0; i < length; i += 64) {
        int n = MIN(64, length - i);
        readAny(self, x + i, y, part, n);
        for (int k = 0; k < n; k++) {
            span[i + k].r = (uint8_t) (part[k].r * 255 + 0.5f), span[i + k].g = (uint8_t) (part[k].g * 255 + 0.5f);
            span[i + k].b = (uint8_t) (part[k].b * 255 + 0.5f), span[i + k].a = (uint8_t) (part[k].a * 255 + 0.5f);
        }
    }
    return NULL;
}

/* der häufige Fall: 8 Bit RGB mit 3 oder 4 Bytes je Punkt, eigener oder ungenutzter Deckung */
static O2argb8u *readPlain8(O2Image *self, int x, int y, O2argb8u *span, int length) {
    size_t have = 0;
    const uint8_t *p = row(self, y, &have);
    int info = self->_bitmapInfo & kO2BitmapAlphaInfoMask, step = (int) self->_bitsPerPixel / 8;
    BOOL first = info == kO2ImageAlphaFirst || info == kO2ImageAlphaNoneSkipFirst, own = info == kO2ImageAlphaFirst || info == kO2ImageAlphaLast;
    int s = step == 4 && (self->_bitmapInfo & kO2BitmapByteOrderMask) == kO2BitmapByteOrder32Little ? 3 : 0, ia = (first ? 0 : 3) ^ s, c = first;
    int ir = c ^ s, ig = (c + 1) ^ s, ib = (c + 2) ^ s;
    if (p == NULL || (size_t) (x + length) * step > have) return readAny8(self, x, y, span, length);
    p += (size_t) x * step;
    for (int i = 0; i < length; i++, p += step) {
        unsigned a = own ? p[ia] : 255;
        if (a == 255) span[i].r = p[ir], span[i].g = p[ig], span[i].b = p[ib];
        else span[i].r = (p[ir] * a + 127) / 255, span[i].g = (p[ig] * a + 127) / 255, span[i].b = (p[ib] * a + 127) / 255;
        span[i].a = a;
    }
    return NULL;
}

static O2Float *copyFloats(const O2Float *v, int n) {
    O2Float *r = NSZoneMalloc(NULL, sizeof *r * n);
    if (r) memcpy(r, v, sizeof *r * n);
    return r;
}

/* nach dem Anlegen: Decode-Tabelle übernehmen und den passenden Leser wählen; ok: Cocotron hat einen. NO: Format gibt es nicht */
- (BOOL) _clkSetupDecode: (const O2Float *) decode known: (BOOL) ok {
    ClkFormat f;
    if ([self isKindOfClass: [O2Surface class]])
        return ok;
    BOOL valid = format(&f, _bitsPerComponent, _bitsPerPixel, _colorSpace, _bitmapInfo);
    if (!valid)
        return ok;
    if (decode != NULL && _decode == NULL) {
        float top = [_colorSpace type] == kO2ColorSpaceModelIndexed ? (float) ((1u << MIN(f.bpc, 16)) - 1) : 1;
        BOOL plain = YES;
        for (int k = 0; k < f.n; k++) plain = plain && decode[2 * k] == 0 && decode[2 * k + 1] == top;
        if (!plain) _decode = copyFloats(decode, 2 * f.n);
    }
    BOOL special = _decode != NULL || _clkKey != NULL || _isMask || !ok;
    if (!special && f.bpc == 8 && f.n == 3 && !f.pre) {
        _read_argb8u = readPlain8;
        _read_argb32f = readAny32;
        _read_a8u = O2Image_read_a8u_src_argb8u;
    }
    else if (special || f.bpc != 8 || f.n == 4 || (f.n == 1 && f.bpp != 8)) {
        _read_argb8u = readAny8;
        _read_argb32f = readAny32;
        _read_a8u = O2Image_read_a8u_src_argb8u;
    }
    return YES;
}

- (O2Image *) _clkCopyColorSpace: (O2ColorSpaceRef) cs {
    O2Image *r = [[O2Image alloc] initWithWidth: _width height: _height bitsPerComponent: _bitsPerComponent bitsPerPixel: _bitsPerPixel
                                    bytesPerRow: _bytesPerRow colorSpace: cs bitmapInfo: _bitmapInfo decoder: _decoder provider: _provider
                                         decode: _decode interpolate: _interpolate renderingIntent: _renderingIntent];
    if (r != nil) {
        if (_clkKey != NULL) r->_clkKey = copyFloats(_clkKey, 2 * colorComponents(cs));
        r->_isMask = _isMask;
        r->_mask = [_mask retain];
        if (r->_clkKey != NULL || _isMask) [r _clkSetupDecode: NULL known: YES];
    }
    return r;
}

- copyWithColorSpace: (O2ColorSpaceRef) cs {
    if (_isMask || cs == nil || colorComponents(cs) != colorComponents(_colorSpace) || [cs type] == kO2ColorSpaceModelIndexed)
        return nil;
    return [self _clkCopyColorSpace: cs];
}

- copyWithMask: (O2Image *) mask {
    if (mask == nil || _isMask)
        return nil;
    int a = mask->_bitmapInfo & kO2BitmapAlphaInfoMask;
    if (!mask->_isMask && ([mask->_colorSpace type] != kO2ColorSpaceModelMonochrome || (a >= kO2ImageAlphaPremultipliedLast && a <= kO2ImageAlphaFirst)))
        return nil;
    O2Image *r = [self _clkCopyColorSpace: _colorSpace];
    [r setMask: mask];
    return r;
}

- copyWithMaskingColors: (const O2Float *) components {
    int a = _bitmapInfo & kO2BitmapAlphaInfoMask;
    if (components == NULL || _isMask || _mask != nil || (a >= kO2ImageAlphaPremultipliedLast && a <= kO2ImageAlphaFirst))
        return nil;
    O2Image *r = [self _clkCopyColorSpace: _colorSpace];
    if (r != nil) {
        if (r->_clkKey != NULL) NSZoneFree(NULL, r->_clkKey);
        r->_clkKey = copyFloats(components, 2 * colorComponents(_colorSpace));
        [r _clkSetupDecode: NULL known: YES];
    }
    return r;
}

/* Ausschnitt: auf ganze Punkte erweitert und auf das Bild begrenzt, nichts übrig: NULL. Die Zeilenlänge bleibt wie im Original. */
- (O2Image *) _clkCopyRect: (O2Rect) r {
    r = O2RectIntegral(r);
    double x0 = MAX(0, r.origin.x), y0 = MAX(0, r.origin.y);
    double x1 = MIN((double) _width, r.origin.x + r.size.width), y1 = MIN((double) _height, r.origin.y + r.size.height);
    if (!(x1 > x0) || !(y1 > y0))
        return nil;
    size_t x = x0, y = y0, w = x1 - x0, h = y1 - y0, need = (w * _bitsPerPixel + 7) / 8, shift = (x * _bitsPerPixel) & 7;
    const uint8_t *src = [self directBytes];
    NSMutableData *d = [[NSMutableData alloc] initWithLength: h * _bytesPerRow];
    uint8_t *dst = [d mutableBytes];
    for (size_t k = 0; src != NULL && dst != NULL && k < h; k++) {
        size_t at = (y + k) * _bytesPerRow + (x * _bitsPerPixel) / 8;
        if (at >= _directLength) break;
        const uint8_t *s = src + at;
        size_t have = MIN(_directLength - at, need + (shift != 0));
        if (shift == 0) memcpy(dst + k * _bytesPerRow, s, MIN(have, need));
        else for (size_t i = 0; i < need && i < have; i++)
            dst[k * _bytesPerRow + i] = (uint8_t) (s[i] << shift) | (i + 1 < have ? s[i + 1] >> (8 - shift) : 0);
    }
    O2DataProviderRef p = O2DataProviderCreateWithCFData((CFDataRef) d);
    O2Image *n = [[O2Image alloc] initWithWidth: w height: h bitsPerComponent: _bitsPerComponent bitsPerPixel: _bitsPerPixel bytesPerRow: _bytesPerRow
                                     colorSpace: _colorSpace bitmapInfo: _bitmapInfo decoder: NULL provider: p decode: _decode
                                    interpolate: _interpolate renderingIntent: _renderingIntent];
    O2DataProviderRelease(p);
    [d release];
    if (n == nil) return nil;
    if (_clkKey != NULL) n->_clkKey = copyFloats(_clkKey, 2 * colorComponents(_colorSpace));
    n->_isMask = _isMask;
    if (_clkKey != NULL || _isMask) [n _clkSetupDecode: NULL known: YES];
    if (_mask != nil) {
        double sx = (double) _mask->_width / _width, sy = (double) _mask->_height / _height;
        O2Image *m = [_mask _clkCopyRect: O2RectMake(x * sx, y * sy, w * sx, h * sy)];
        [n setMask: m];
        [m release];
    }
    return n;
}
@end

O2ImageRef ClkImageCopyRect(O2ImageRef image, O2Rect rect) { return [image _clkCopyRect: rect]; }
