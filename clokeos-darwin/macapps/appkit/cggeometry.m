/* CGGeometry und CGAffineTransform wie bei Apple; ersetzt Cocotrons CGGeometry.m. Dort galt ein Rechteck erst als leer, wenn beide Seiten 0 sind,
 * leere Schnitte ergaben CGRectZero statt CGRectNull, negative Größen wurden nicht umgerechnet und CGRectInfinite hatte andere Werte.
 * Gemessen am Mac mit dem Test geo. */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGAffineTransform.h>
#include <CoreGraphics/CGGeometry.h>
#include <float.h>
#include <math.h>

/* in Cocotrons Kopfzeilen Makros */
#undef CGAffineTransformMake
#undef CGPointApplyAffineTransform
#undef CGSizeApplyAffineTransform

const CGRect CGRectZero = { { 0, 0 }, { 0, 0 } };
const CGRect CGRectNull = { { INFINITY, INFINITY }, { 0, 0 } };
const CGPoint CGPointZero = { 0, 0 };
const CGSize CGSizeZero = { 0, 0 };
const CGRect CGRectInfinite = { { -DBL_MAX / 2, -DBL_MAX / 2 }, { DBL_MAX, DBL_MAX } };

static CGRect rect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return (CGRect) { { x, y }, { w, h } }; }

bool CGPointEqualToPoint(CGPoint a, CGPoint b) { return a.x == b.x && a.y == b.y; }
bool CGSizeEqualToSize(CGSize a, CGSize b) { return a.width == b.width && a.height == b.height; }
bool CGRectIsNull(CGRect r) { return r.origin.x == INFINITY || r.origin.y == INFINITY; }
bool CGRectIsInfinite(CGRect r) { return CGPointEqualToPoint(r.origin, CGRectInfinite.origin) && CGSizeEqualToSize(r.size, CGRectInfinite.size); }
bool CGRectIsEmpty(CGRect r) { return CGRectIsNull(r) || r.size.width == 0 || r.size.height == 0; }

CGRect CGRectStandardize(CGRect r) {
    if (CGRectIsNull(r)) return CGRectNull;
    if (r.size.width < 0) r.origin.x += r.size.width, r.size.width = -r.size.width;
    if (r.size.height < 0) r.origin.y += r.size.height, r.size.height = -r.size.height;
    return r;
}

bool CGRectEqualToRect(CGRect a, CGRect b) {
    a = CGRectStandardize(a), b = CGRectStandardize(b);
    return CGPointEqualToPoint(a.origin, b.origin) && CGSizeEqualToSize(a.size, b.size);
}

CGFloat CGRectGetWidth(CGRect r) { return fabs(r.size.width); }
CGFloat CGRectGetHeight(CGRect r) { return fabs(r.size.height); }
CGFloat CGRectGetMinX(CGRect r) { return r.size.width < 0 ? r.origin.x + r.size.width : r.origin.x; }
CGFloat CGRectGetMinY(CGRect r) { return r.size.height < 0 ? r.origin.y + r.size.height : r.origin.y; }
CGFloat CGRectGetMaxX(CGRect r) { return r.size.width < 0 ? r.origin.x : r.origin.x + r.size.width; }
CGFloat CGRectGetMaxY(CGRect r) { return r.size.height < 0 ? r.origin.y : r.origin.y + r.size.height; }
CGFloat CGRectGetMidX(CGRect r) { return r.origin.x + r.size.width * 0.5; }
CGFloat CGRectGetMidY(CGRect r) { return r.origin.y + r.size.height * 0.5; }

CGRect CGRectIntegral(CGRect r) {
    if (CGRectIsNull(r) || CGRectIsInfinite(r)) return r;
    CGFloat x = floor(CGRectGetMinX(r)), y = floor(CGRectGetMinY(r));
    return rect(x, y, ceil(CGRectGetMaxX(r)) - x, ceil(CGRectGetMaxY(r)) - y);
}

CGRect CGRectUnion(CGRect a, CGRect b) {
    if (CGRectIsNull(a)) return b;
    if (CGRectIsNull(b)) return a;
    if (CGRectIsInfinite(a) || CGRectIsInfinite(b)) return CGRectInfinite;
    CGFloat x = fmin(CGRectGetMinX(a), CGRectGetMinX(b)), y = fmin(CGRectGetMinY(a), CGRectGetMinY(b));
    return rect(x, y, fmax(CGRectGetMaxX(a), CGRectGetMaxX(b)) - x, fmax(CGRectGetMaxY(a), CGRectGetMaxY(b)) - y);
}

/* Rechtecke, die sich nur berühren, ergeben ein Rechteck ohne Fläche; getrennte CGRectNull */
CGRect CGRectIntersection(CGRect a, CGRect b) {
    if (CGRectIsNull(a) || CGRectIsNull(b)) return CGRectNull;
    if (CGRectIsInfinite(a) && CGRectIsInfinite(b)) return CGRectInfinite;
    CGFloat x = fmax(CGRectGetMinX(a), CGRectGetMinX(b)), y = fmax(CGRectGetMinY(a), CGRectGetMinY(b));
    CGFloat mx = fmin(CGRectGetMaxX(a), CGRectGetMaxX(b)), my = fmin(CGRectGetMaxY(a), CGRectGetMaxY(b));
    return x > mx || y > my ? CGRectNull : rect(x, y, mx - x, my - y);
}

/* Kanten, die sich nur berühren, zählen nicht; ein leeres Rechteck zählt, wenn sein Ursprung innen liegt (halboffen) */
static bool overlap(CGFloat a0, CGFloat a1, CGFloat b0, CGFloat b1) {
    if (a0 == a1 && b0 == b1) return a0 == b0;
    if (a0 == a1) return a0 >= b0 && a0 < b1;
    if (b0 == b1) return b0 >= a0 && b0 < a1;
    return a0 < b1 && b0 < a1;
}
bool CGRectIntersectsRect(CGRect a, CGRect b) {
    if (CGRectIsNull(a) || CGRectIsNull(b)) return false;
    return overlap(CGRectGetMinX(a), CGRectGetMaxX(a), CGRectGetMinX(b), CGRectGetMaxX(b))
            && overlap(CGRectGetMinY(a), CGRectGetMaxY(a), CGRectGetMinY(b), CGRectGetMaxY(b));
}
bool CGRectContainsRect(CGRect a, CGRect b) {
    if (CGRectIsNull(b)) return true;
    return !CGRectIsNull(a) && CGRectGetMinX(b) >= CGRectGetMinX(a) && CGRectGetMaxX(b) <= CGRectGetMaxX(a) && CGRectGetMinY(b) >= CGRectGetMinY(a)
            && CGRectGetMaxY(b) <= CGRectGetMaxY(a);
}
bool CGRectContainsPoint(CGRect r, CGPoint p) {
    return !CGRectIsNull(r) && p.x >= CGRectGetMinX(r) && p.x < CGRectGetMaxX(r) && p.y >= CGRectGetMinY(r) && p.y < CGRectGetMaxY(r);
}

CGRect CGRectInset(CGRect r, CGFloat dx, CGFloat dy) {
    if (CGRectIsNull(r) || CGRectIsInfinite(r)) return r;
    r = CGRectStandardize(r);
    r = rect(r.origin.x + dx, r.origin.y + dy, r.size.width - 2 * dx, r.size.height - 2 * dy);
    return r.size.width < 0 || r.size.height < 0 ? CGRectNull : r;
}

CGRect CGRectOffset(CGRect r, CGFloat dx, CGFloat dy) {
    if (CGRectIsNull(r) || CGRectIsInfinite(r)) return r;
    r = CGRectStandardize(r);
    return rect(r.origin.x + dx, r.origin.y + dy, r.size.width, r.size.height);
}

void CGRectDivide(CGRect r, CGRect *slice, CGRect *rest, CGFloat amount, CGRectEdge edge) {
    CGRect a, b;
    r = a = b = CGRectStandardize(r);
    if (!CGRectIsNull(r)) {
        CGFloat n = fmin(fmax(amount, 0), edge == CGRectMinXEdge || edge == CGRectMaxXEdge ? r.size.width : r.size.height);
        switch (edge) {
        case CGRectMinXEdge: a.size.width = n, b.origin.x += n, b.size.width -= n; break;
        case CGRectMaxXEdge: a.origin.x += r.size.width - n, a.size.width = n, b.size.width -= n; break;
        case CGRectMinYEdge: a.size.height = n, b.origin.y += n, b.size.height -= n; break;
        case CGRectMaxYEdge: a.origin.y += r.size.height - n, a.size.height = n, b.size.height -= n; break;
        }
    }
    if (slice != NULL) *slice = a;
    if (rest != NULL) *rest = b;
}

/* --- als Wörterbuch --------------------------------------------------------------------------------------------------------------- */
static CFDictionaryRef pack(int n, const CFStringRef *keys, const CGFloat *v) {
    CFNumberRef num[4];
    for (int i = 0; i < n; i++) num[i] = CFNumberCreate(NULL, kCFNumberCGFloatType, v + i);
    CFDictionaryRef d = CFDictionaryCreate(NULL, (const void **) keys, (const void **) num, n, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    for (int i = 0; i < n; i++) CFRelease(num[i]);
    return d;
}
static bool unpack(CFDictionaryRef d, CFStringRef key, CGFloat *v) {
    CFTypeRef n = d ? CFDictionaryGetValue(d, key) : NULL;
    return n != NULL && CFGetTypeID(n) == CFNumberGetTypeID() && CFNumberGetValue(n, kCFNumberCGFloatType, v);
}
CFDictionaryRef CGPointCreateDictionaryRepresentation(CGPoint p) { return pack(2, (CFStringRef[]) { CFSTR("X"), CFSTR("Y") }, (CGFloat[]) { p.x, p.y }); }
CFDictionaryRef CGSizeCreateDictionaryRepresentation(CGSize s) {
    return pack(2, (CFStringRef[]) { CFSTR("Width"), CFSTR("Height") }, (CGFloat[]) { s.width, s.height });
}
CFDictionaryRef CGRectCreateDictionaryRepresentation(CGRect r) {
    return pack(4, (CFStringRef[]) { CFSTR("X"), CFSTR("Y"), CFSTR("Width"), CFSTR("Height") }, (CGFloat[]) { r.origin.x, r.origin.y, r.size.width, r.size.height });
}
bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef d, CGPoint *p) { return p && unpack(d, CFSTR("X"), &p->x) && unpack(d, CFSTR("Y"), &p->y); }
bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef d, CGSize *s) {
    return s && unpack(d, CFSTR("Width"), &s->width) && unpack(d, CFSTR("Height"), &s->height);
}
bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef d, CGRect *r) {
    return r && CGPointMakeWithDictionaryRepresentation(d, &r->origin) && CGSizeMakeWithDictionaryRepresentation(d, &r->size);
}

/* --- in den Kopfzeilen inline, bei Apple auch als Funktion --------------------------------------------------------------------------- */
CGAffineTransform CGAffineTransformMake(CGFloat a, CGFloat b, CGFloat c, CGFloat d, CGFloat tx, CGFloat ty) { return (CGAffineTransform) { a, b, c, d, tx, ty }; }
CGPoint CGPointApplyAffineTransform(CGPoint p, CGAffineTransform t) { return (CGPoint) { t.a * p.x + t.c * p.y + t.tx, t.b * p.x + t.d * p.y + t.ty }; }
CGSize CGSizeApplyAffineTransform(CGSize s, CGAffineTransform t) { return (CGSize) { t.a * s.width + t.c * s.height, t.b * s.width + t.d * s.height }; }
bool CGAffineTransformEqualToTransform(CGAffineTransform a, CGAffineTransform b) {
    return a.a == b.a && a.b == b.b && a.c == b.c && a.d == b.d && a.tx == b.tx && a.ty == b.ty;
}
