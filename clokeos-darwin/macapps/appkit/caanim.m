/* Core Animation für die Software-Ebenen (softlayers.m): laufende Animationen, Zeitfunktionen, Transaktionen, Zwischenwerte.
 * Cocotrons Fassung legte Animationen nur für den OpenGL-Weg ab, den es hier nicht gibt; Delegaten und Fertig-Blöcke kamen nie, und die
 * float-Eigenschaften (speed, repeatCount, Stützpunkte) waren als CGFloat deklariert, was auf arm64 falsche Werte ergab.
 * Verhalten am Mac gemessen: compat-Tests cae (Meldungen, Lebensdauer) und cav (Zwischenwerte).
 *
 * Ablauf: addAnimation:forKey: kopiert die Animation und trägt einen ClkRun ein. Ein Takt (höchstens 60 je Sekunde, bei teurem Malen seltener)
 * meldet Beginn und Ende und stößt die Ansicht an. Beim Malen fragt softlayers.m mit ClkAnimated() die Zwischenwerte ab. */
#import <AppKit/AppKit.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAAnimation.h>
#import <QuartzCore/CATransaction.h>
#import <QuartzCore/CAMediaTimingFunction.h>
#import <QuartzCore/CAAnimationGroup.h>
#import <QuartzCore/CATransform3D.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>
#import "clkanim.h"

bool _objc_rootIsDeallocating(id obj);   /* libobjc */

CFTimeInterval CACurrentMediaTime(void);

static void later(void (^b)(void)) { CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, b); CFRunLoopWakeUp(CFRunLoopGetMain()); }
static id prop(id o, NSString *k) { return ClkProp(o, k); }
static double num(id o, NSString *k) { return [ClkProp(o, k) doubleValue]; }

#pragma mark Werte rechnen

/* Zahl oder CG-Struktur als Folge von double; 0: lässt sich nicht rechnen */
static int vec(id v, double *o) {
    if ([v isKindOfClass: [NSNumber class]]) { o[0] = [v doubleValue]; return 1; }
    if (![v isKindOfClass: [NSValue class]]) return 0;
    const char *t = [v objCType];
    int n = !strncmp(t, "{CGPoint", 8) || !strncmp(t, "{CGSize", 7) || !strncmp(t, "{_NSPoint", 9) || !strncmp(t, "{_NSSize", 8) ? 2
          : !strncmp(t, "{CGRect", 7) || !strncmp(t, "{_NSRect", 8) ? 4 : !strncmp(t, "{CATransform3D", 14) ? 16 : 0;
    if (n) [v getValue: o];
    return n;
}
static id unvec(id like, const double *v) {
    if ([like isKindOfClass: [NSNumber class]]) return @(v[0]);
    return [NSValue valueWithBytes: v objCType: [like objCType]];
}
static id t3value(CATransform3D m) { return [NSValue valueWithBytes: &m objCType: @encode(CATransform3D)]; }

typedef struct { double t[3], s[3], r[3]; } TRS;
/* M = S · Rx · Ry · Rz · T (Zeilenvektoren) */
static TRS split3(CATransform3D m) {
    TRS d = { { m.m41, m.m42, m.m43 }, { 1, 1, 1 }, { 0, 0, 0 } };
    double a[3][3] = { { m.m11, m.m12, m.m13 }, { m.m21, m.m22, m.m23 }, { m.m31, m.m32, m.m33 } };
    double det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
               + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]);
    for (int i = 0; i < 3; i++) {
        d.s[i] = sqrt(a[i][0] * a[i][0] + a[i][1] * a[i][1] + a[i][2] * a[i][2]);
        if (i == 0 && det < 0) d.s[i] = -d.s[i];
        if (d.s[i] != 0) for (int k = 0; k < 3; k++) a[i][k] /= d.s[i];
    }
    d.r[1] = asin(MAX(-1, MIN(1, -a[0][2])));
    d.r[2] = atan2(a[0][1], a[0][0]);
    d.r[0] = atan2(a[1][2], a[2][2]);
    return d;
}
static CATransform3D join3(TRS d) {
    CATransform3D m = CATransform3DMakeScale(d.s[0], d.s[1], d.s[2]);
    m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[0], 1, 0, 0));
    m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[1], 0, 1, 0));
    m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[2], 0, 0, 1));
    return CATransform3DConcat(m, CATransform3DMakeTranslation(d.t[0], d.t[1], d.t[2]));
}
static void quat(const double r[3], double q[4]) {
    double cx = cos(r[0] / 2), sx = sin(r[0] / 2), cy = cos(r[1] / 2), sy = sin(r[1] / 2), cz = cos(r[2] / 2), sz = sin(r[2] / 2);
    q[0] = cx * cy * cz + sx * sy * sz;
    q[1] = sx * cy * cz - cx * sy * sz;
    q[2] = cx * sy * cz + sx * cy * sz;
    q[3] = cx * cy * sz - sx * sy * cz;
}
static CATransform3D blend3(CATransform3D a, CATransform3D b, double f) {
    if (a.m14 || a.m24 || a.m34 || b.m14 || b.m24 || b.m34) {
        double *x = (double *) &a, *y = (double *) &b;
        for (int i = 0; i < 16; i++) x[i] += (y[i] - x[i]) * f;
        return a;
    }
    TRS p = split3(a), q = split3(b), o;
    for (int i = 0; i < 3; i++) { o.t[i] = p.t[i] + (q.t[i] - p.t[i]) * f; o.s[i] = p.s[i] + (q.s[i] - p.s[i]) * f; }
    double u[4], v[4], w[4], dot = 0;
    quat(p.r, u); quat(q.r, v);
    for (int i = 0; i < 4; i++) dot += u[i] * v[i];
    if (dot < 0) { dot = -dot; for (int i = 0; i < 4; i++) v[i] = -v[i]; }
    double th = acos(MIN(1, dot)), k0 = 1 - f, k1 = f, len = 0;
    if (th > 1e-6) { k0 = sin((1 - f) * th) / sin(th); k1 = sin(f * th) / sin(th); }
    for (int i = 0; i < 4; i++) { w[i] = k0 * u[i] + k1 * v[i]; len += w[i] * w[i]; }
    len = sqrt(len);
    for (int i = 0; i < 4; i++) w[i] /= len;
    o.r[0] = atan2(2 * (w[0] * w[1] + w[2] * w[3]), 1 - 2 * (w[1] * w[1] + w[2] * w[2]));
    o.r[1] = asin(MAX(-1, MIN(1, 2 * (w[0] * w[2] - w[3] * w[1]))));
    o.r[2] = atan2(2 * (w[0] * w[3] + w[1] * w[2]), 1 - 2 * (w[2] * w[2] + w[3] * w[3]));
    return join3(o);
}

static BOOL is_color(id v) { return v && CFGetTypeID((CFTypeRef) v) == CGColorGetTypeID(); }
static BOOL is_path(id v) { return v && CFGetTypeID((CFTypeRef) v) == CGPathGetTypeID(); }
static void rgba(CGColorRef c, double o[4]) {
    size_t n = CGColorGetNumberOfComponents(c);
    const CGFloat *p = CGColorGetComponents(c);
    if (n == 2) { o[0] = o[1] = o[2] = p[0]; o[3] = p[1]; }
    else if (n == 4) for (int i = 0; i < 4; i++) o[i] = p[i];
    else { NSColor *r = [[NSColor colorWithCGColor: c] colorUsingColorSpaceName: NSCalibratedRGBColorSpace]; o[0] = [r redComponent]; o[1] = [r greenComponent]; o[2] = [r blueComponent]; o[3] = [r alphaComponent]; }
}
typedef struct { int n, cap; double *v; int kinds, kcap; char *k; } Flat;
static void flat_add(void *info, const CGPathElement *e) {
    static const int pts[] = { 1, 1, 2, 3, 0 };
    Flat *f = info;
    if (f->kinds == f->kcap) f->k = realloc(f->k, f->kcap = f->kcap * 2 + 16);
    f->k[f->kinds++] = e->type;
    for (int i = 0; i < pts[e->type]; i++) {
        if (f->n + 2 > f->cap) f->v = realloc(f->v, (f->cap = f->cap * 2 + 32) * sizeof(double));
        f->v[f->n++] = e->points[i].x;
        f->v[f->n++] = e->points[i].y;
    }
}
static CGPathRef blend_path(CGPathRef a, CGPathRef b, double f) {
    Flat x = { 0 }, y = { 0 };
    CGPathApply(a, &x, flat_add);
    CGPathApply(b, &y, flat_add);
    CGMutablePathRef r = NULL;
    if (x.kinds == y.kinds && x.n == y.n && (x.kinds == 0 || !memcmp(x.k, y.k, x.kinds))) {
        r = CGPathCreateMutable();
        for (int i = 0; i < x.n; i++) x.v[i] += (y.v[i] - x.v[i]) * f;
        double *p = x.v;
        for (int i = 0; i < x.kinds; i++) switch (x.k[i]) {
            case kCGPathElementMoveToPoint: CGPathMoveToPoint(r, NULL, p[0], p[1]); p += 2; break;
            case kCGPathElementAddLineToPoint: CGPathAddLineToPoint(r, NULL, p[0], p[1]); p += 2; break;
            case kCGPathElementAddQuadCurveToPoint: CGPathAddQuadCurveToPoint(r, NULL, p[0], p[1], p[2], p[3]); p += 4; break;
            case kCGPathElementAddCurveToPoint: CGPathAddCurveToPoint(r, NULL, p[0], p[1], p[2], p[3], p[4], p[5]); p += 6; break;
            default: CGPathCloseSubpath(r);
        }
    }
    free(x.v); free(x.k); free(y.v); free(y.k);
    return r;
}

/* a + (b - a) · f. Was sich nicht rechnen lässt (Bilder, Text), springt gleich auf das Ziel. */
static id blend(id a, id b, double f) {
    if (a == nil || b == nil) return b ? b : a;
    double x[16], y[16];
    int n = vec(a, x);
    if (n && n == vec(b, y)) {
        if (n == 16) return t3value(blend3(*(CATransform3D *) x, *(CATransform3D *) y, f));
        for (int i = 0; i < n; i++) x[i] += (y[i] - x[i]) * f;
        return unvec(a, x);
    }
    if ([a isKindOfClass: [NSColor class]]) a = (id) [a CGColor];
    if ([b isKindOfClass: [NSColor class]]) b = (id) [b CGColor];
    if (is_color(a) && is_color(b)) {
        rgba((CGColorRef) a, x); rgba((CGColorRef) b, y);
        CGFloat c[4];
        for (int i = 0; i < 4; i++) c[i] = x[i] + (y[i] - x[i]) * f;
        CGColorSpaceRef s = CGColorSpaceCreateDeviceRGB();
        CGColorRef r = CGColorCreate(s, c);
        CGColorSpaceRelease(s);
        return [(id) r autorelease];
    }
    if (is_path(a) && is_path(b)) { CGPathRef r = blend_path((CGPathRef) a, (CGPathRef) b, f); return r ? [(id) r autorelease] : b; }
    if ([a isKindOfClass: [NSArray class]] && [b isKindOfClass: [NSArray class]] && [a count] == [b count]) {
        NSMutableArray *r = [NSMutableArray array];
        for (NSUInteger i = 0; i < [a count]; i++) [r addObject: blend([a objectAtIndex: i], [b objectAtIndex: i], f)];
        return r;
    }
    return b;
}
/* a + f · b */
static id plus(id a, id b, double f) {
    double x[16], y[16];
    int n = vec(a, x);
    if (n == 0 || n != vec(b, y)) return a ? a : b;
    if (n == 16) return t3value(CATransform3DConcat(*(CATransform3D *) y, *(CATransform3D *) x));
    for (int i = 0; i < n; i++) x[i] += f * y[i];
    return unvec(a, x);
}

#pragma mark Schlüsselpfade in Strukturen

/* Feld eines Punktes, einer Größe oder eines Rechtecks: Lage im double-Feld und Länge */
static BOOL field(int n, const char *type, NSString *sub, int *at, int *len) {
    *len = 1;
    if (n == 2) { *at = [sub isEqualToString: @"x"] || [sub isEqualToString: @"width"] ? 0 : [sub isEqualToString: @"y"] || [sub isEqualToString: @"height"] ? 1 : -1; return *at >= 0; }
    if (n != 4) return NO;
    NSArray *k = @[ @"origin.x", @"origin.y", @"size.width", @"size.height" ];
    NSUInteger i = [k indexOfObject: sub];
    if (i != NSNotFound) { *at = (int) i; return YES; }
    *len = 2;
    *at = [sub isEqualToString: @"origin"] ? 0 : [sub isEqualToString: @"size"] ? 2 : -1;
    return *at >= 0;
}
static int axis(NSString *sub) { return [sub hasSuffix: @".x"] ? 0 : [sub hasSuffix: @".y"] ? 1 : [sub hasSuffix: @".z"] ? 2 : -1; }
static id part(id base, NSString *sub) {
    double v[16];
    int n = vec(base, v), at, len;
    if (n == 16) {
        TRS d = split3(*(CATransform3D *) v);
        int a = axis(sub);
        if ([sub hasPrefix: @"rotation"]) return @(d.r[a < 0 ? 2 : a]);
        if ([sub hasPrefix: @"scale"]) return @(d.s[a < 0 ? 0 : a]);
        if ([sub hasPrefix: @"translation"]) {
            if (a >= 0) return @(d.t[a]);
            CGSize s = CGSizeMake(d.t[0], d.t[1]);
            return [NSValue valueWithBytes: &s objCType: @encode(CGSize)];
        }
        return nil;
    }
    if (!n || !field(n, [base objCType], sub, &at, &len)) return nil;
    if (len == 1) return @(v[at]);
    return [NSValue valueWithBytes: v + at objCType: at ? @encode(CGSize) : @encode(CGPoint)];
}
static id with_part(id base, NSString *sub, id value) {
    double v[16], w[16];
    int n = vec(base, v), m = vec(value, w), at, len;
    if (!n || !m) return base;
    if (n == 16) {
        TRS d = split3(*(CATransform3D *) v);
        int a = axis(sub);
        if ([sub hasPrefix: @"rotation"]) d.r[a < 0 ? 2 : a] = w[0];
        else if ([sub hasPrefix: @"scale"]) { if (a < 0) d.s[0] = d.s[1] = d.s[2] = w[0]; else d.s[a] = w[0]; }
        else if ([sub hasPrefix: @"translation"]) { if (a >= 0) d.t[a] = w[0]; else { d.t[0] = w[0]; if (m > 1) d.t[1] = w[1]; } }
        else return base;
        return t3value(join3(d));
    }
    if (!field(n, [base objCType], sub, &at, &len) || len > m) return base;
    for (int i = 0; i < len; i++) v[at + i] = w[i];
    return unvec(base, v);
}
static NSString *head_of(NSString *path, NSString **sub) {
    NSRange r = [path rangeOfString: @"."];
    *sub = r.location == NSNotFound ? nil : [path substringFromIndex: r.location + 1];
    return r.location == NSNotFound ? path : [path substringToIndex: r.location];
}
static BOOL is_struct_key(NSString *k) {
    static NSSet *s;
    if (s == nil) s = [[NSSet alloc] initWithObjects: @"position", @"bounds", @"frame", @"anchorPoint", @"transform", @"sublayerTransform", @"shadowOffset", @"contentsRect", @"contentsCenter",
                                                      @"startPoint", @"endPoint", nil];
    return [s containsObject: k];
}
static id model(CALayer *l, NSString *k) {
    SEL s = NSSelectorFromString(k);
    if ([k isEqualToString: @"position"] || [k isEqualToString: @"anchorPoint"]) { CGPoint p = ((CGPoint (*)(id, SEL)) objc_msgSend)(l, s); return [NSValue valueWithBytes: &p objCType: @encode(CGPoint)]; }
    if ([k isEqualToString: @"bounds"] || [k isEqualToString: @"frame"]) { CGRect r = ((CGRect (*)(id, SEL)) objc_msgSend)(l, s); return [NSValue valueWithBytes: &r objCType: @encode(CGRect)]; }
    if ([k isEqualToString: @"transform"] || [k isEqualToString: @"sublayerTransform"]) return t3value(((CATransform3D (*)(id, SEL)) objc_msgSend)(l, s));
    if ([k isEqualToString: @"shadowOffset"]) { CGSize z = ((CGSize (*)(id, SEL)) objc_msgSend)(l, s); return [NSValue valueWithBytes: &z objCType: @encode(CGSize)]; }
    if ([k isEqualToString: @"opacity"]) return @([l opacity]);
    @try { return [l valueForKey: k]; } @catch (id e) { return nil; }
}
static void set_model(CALayer *l, NSString *k, id v) {
    double d[16];
    int n = vec(v, d);
    SEL s = NSSelectorFromString([NSString stringWithFormat: @"set%@%@:", [[k substringToIndex: 1] uppercaseString], [k substringFromIndex: 1]]);
    if (is_struct_key(k) && [l respondsToSelector: s]) {
        if (n == 2) { ((void (*)(id, SEL, CGPoint)) objc_msgSend)(l, s, *(CGPoint *) d); return; }
        if (n == 4) { ((void (*)(id, SEL, CGRect)) objc_msgSend)(l, s, *(CGRect *) d); return; }
        if (n == 16) { ((void (*)(id, SEL, CATransform3D)) objc_msgSend)(l, s, *(CATransform3D *) d); return; }
    }
    if ([k isEqualToString: @"opacity"]) { [l setOpacity: d[0]]; return; }
    @try { [l setValue: v forKey: k]; } @catch (id e) {}
}

#pragma mark Zeitfunktion

/* Stützpunkte in den Eigenschaften; Apple nimmt float */
static id tf_new(Class c, SEL s, float a, float b, float d, float e) {
    id f = [[[c alloc] init] autorelease];
    ClkProps(f)[@"cp"] = @[ @(a), @(b), @(d), @(e) ];
    return f;
}
static id tf_init(id self, SEL s, float a, float b, float d, float e) {
    if ((self = ((id (*)(id, SEL)) objc_msgSend)(self, @selector(init)))) ClkProps(self)[@"cp"] = @[ @(a), @(b), @(d), @(e) ];
    return self;
}
static id tf_named(Class c, SEL s, NSString *n) {
    static const struct { const char *n; float p[4]; } t[] = {
        { "linear", { 0, 0, 1, 1 } }, { "easeIn", { .42f, 0, 1, 1 } }, { "easeOut", { 0, 0, .58f, 1 } },
        { "easeInEaseOut", { .42f, 0, .58f, 1 } }, { "default", { .25f, .1f, .25f, 1 } } };
    for (int i = 0; i < 5; i++) if ([n isEqualToString: [NSString stringWithUTF8String: t[i].n]]) {
        id f = tf_new(c, s, t[i].p[0], t[i].p[1], t[i].p[2], t[i].p[3]);
        ClkProps(f)[@"name"] = n;
        return f;
    }
    return nil;
}
static void tf_point(id f, SEL s, size_t i, float *o) {
    NSArray *c = ClkProps(f)[@"cp"];
    o[0] = i == 0 ? 0 : i >= 3 ? 1 : [c[i * 2 - 2] floatValue];
    o[1] = i == 0 ? 0 : i >= 3 ? 1 : [c[i * 2 - 1] floatValue];
}
static id tf_text(id f, SEL s) {
    NSArray *c = ClkProps(f)[@"cp"];
    return ClkProps(f)[@"name"] ?: [NSString stringWithFormat: @"(%@)", [c componentsJoinedByString: @", "]];
}
static id tf_copy(id f, SEL s, NSZone *z) { return [f retain]; }
static double curve(double a, double b, double t) { double u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t; }
static double eased(id f, double x) {
    if (f == nil || x <= 0 || x >= 1) return x;
    float p[2], q[2];
    tf_point(f, NULL, 1, p); tf_point(f, NULL, 2, q);
    double lo = 0, hi = 1, t = x;
    for (int i = 0; i < 40; i++) { if (curve(p[0], q[0], t) < x) lo = t; else hi = t; t = (lo + hi) / 2; }
    return curve(p[1], q[1], t);
}

#pragma mark Eine Animation auswerten

static BOOL phase(CAAnimation *a, double local, double pdur, double *frac, double *dur, int *cycle) {
    double d = num(a, @"duration");
    if (d <= 0) d = pdur;
    double rep = num(a, @"repeatCount"), rd = num(a, @"repeatDuration");
    BOOL rev = [prop(a, @"autoreverses") boolValue];
    double period = d * (rev ? 2 : 1), total = rd > 0 ? rd : period * (rep > 0 ? rep : 1);
    NSString *fill = prop(a, @"fillMode");
    BOOL both = [fill isEqualToString: @"both"];
    if (local < 0) { if (!both && ![fill isEqualToString: @"backwards"]) return NO; local = 0; }
    BOOL end = local >= total;
    if (end) { if (!both && ![fill isEqualToString: @"forwards"]) return NO; local = total; }
    double x = local + num(a, @"timeOffset"), c = period > 0 ? floor(x / period) : 0, p = x - c * period;
    if (end && p < 1e-9 && c > 0) { p = period; c--; }
    if (rev && p > d) p = 2 * d - p;
    *dur = d;
    *cycle = (int) c;
    *frac = d > 0 ? p / d : 1;
    return YES;
}

static double spring(CAAnimation *a, double t) {
    double m = num(a, @"mass"), w = sqrt(num(a, @"stiffness") / m), z = num(a, @"damping") / (2 * m), v = num(a, @"initialVelocity");
    if (z < w) { double o = sqrt(w * w - z * z); return 1 - exp(-z * t) * (cos(o * t) + (z - v) / o * sin(o * t)); }
    if ([prop(a, @"allowsOverdamping") boolValue] && z > w) {
        double o = sqrt(z * z - w * w), r1 = -z + o, r2 = -z - o, c1 = (v + r2) / (r2 - r1), c2 = 1 - c1;
        return 1 - (c1 * exp(r1 * t) + c2 * exp(r2 * t));
    }
    return 1 - exp(-w * t) * (1 + (w - v) * t);   /* Überdämpfung nur mit allowsOverdamping */
}

/* Bahn einer Pfad-Animation: jedes Stück des Pfads ein Abschnitt */
typedef struct { CGPoint p[4]; int kind; double len; } Seg;
typedef struct { Seg *s; int n, cap; CGPoint at, start; } Segs;
static CGPoint seg_at(const Seg *s, double t) {
    double u = 1 - t;
    if (s->kind == 1) return CGPointMake(s->p[0].x * u + s->p[1].x * t, s->p[0].y * u + s->p[1].y * t);
    if (s->kind == 2) return CGPointMake(u * u * s->p[0].x + 2 * u * t * s->p[1].x + t * t * s->p[2].x, u * u * s->p[0].y + 2 * u * t * s->p[1].y + t * t * s->p[2].y);
    return CGPointMake(u * u * u * s->p[0].x + 3 * u * u * t * s->p[1].x + 3 * u * t * t * s->p[2].x + t * t * t * s->p[3].x,
                       u * u * u * s->p[0].y + 3 * u * u * t * s->p[1].y + 3 * u * t * t * s->p[2].y + t * t * t * s->p[3].y);
}
static void seg_add(void *info, const CGPathElement *e) {
    Segs *g = info;
    if (e->type == kCGPathElementMoveToPoint) { g->at = g->start = e->points[0]; return; }
    if (g->n == g->cap) g->s = realloc(g->s, (g->cap = g->cap * 2 + 8) * sizeof(Seg));
    Seg *s = &g->s[g->n++];
    s->p[0] = g->at;
    s->kind = e->type == kCGPathElementAddCurveToPoint ? 3 : e->type == kCGPathElementAddQuadCurveToPoint ? 2 : 1;
    if (e->type == kCGPathElementCloseSubpath) s->p[1] = g->start; else for (int i = 0; i < s->kind; i++) s->p[i + 1] = e->points[i];
    g->at = s->p[s->kind];
    s->len = 0;
    CGPoint o = s->p[0];
    for (int i = 1, k = s->kind == 1 ? 1 : 32; i <= k; i++) { CGPoint q = seg_at(s, (double) i / k); s->len += hypot(q.x - o.x, q.y - o.y); o = q; }
}

/* Abschnitt und Anteil darin für f in 0…1 */
static int locate(double f, int n, NSArray *times, const double *lens, double *t) {
    if (n < 1) { *t = 0; return 0; }
    if (lens) {
        double all = 0, at = 0;
        for (int i = 0; i < n; i++) all += lens[i];
        for (int i = 0; i < n; i++) { if (f * all <= at + lens[i] || i == n - 1) { *t = lens[i] > 0 ? MIN(1, (f * all - at) / lens[i]) : 1; return i; } at += lens[i]; }
    }
    if ((int) [times count] == n + 1) {
        for (int i = 0; i < n; i++) {
            double a = [times[i] doubleValue], b = [times[i + 1] doubleValue];
            if (f < b || i == n - 1) { *t = b > a ? MAX(0, MIN(1, (f - a) / (b - a))) : 1; return i; }
        }
    }
    int i = MIN(n - 1, (int) floor(f * n));
    *t = f * n - i;
    return i;
}
static id keyframes(CAAnimation *a, double f, double *angle) {
    NSArray *vals = prop(a, @"values"), *times = prop(a, @"keyTimes"), *funcs = prop(a, @"timingFunctions");
    NSString *mode = prop(a, @"calculationMode");
    BOOL paced = [mode hasSuffix: @"aced"], cubic = [mode hasPrefix: @"cubic"];
    CGPathRef path = (CGPathRef) prop(a, @"path");
    double t;
    if (path) {
        Segs g = { 0 };
        CGPathApply(path, &g, seg_add);
        id r = nil;
        if (g.n) {
            double *len = malloc(g.n * sizeof(double));
            for (int i = 0; i < g.n; i++) len[i] = g.s[i].len;
            int i = locate(f, g.n, times, paced ? len : NULL, &t);
            if (!paced && i < (int) [funcs count]) t = eased(funcs[i], t);
            if (paced && g.s[i].kind > 1) {   /* gleichmäßig auch innerhalb der Kurve */
                double want = t * len[i], run = 0;
                CGPoint o = g.s[i].p[0];
                for (int k = 1; k <= 64; k++) { CGPoint q = seg_at(&g.s[i], k / 64.0); double d = hypot(q.x - o.x, q.y - o.y); if (run + d >= want) { t = (k - 1 + (d > 0 ? (want - run) / d : 0)) / 64; break; } run += d; o = q; }
            }
            CGPoint p = seg_at(&g.s[i], t), q = seg_at(&g.s[i], MAX(0, t - 1e-3)), z = seg_at(&g.s[i], MIN(1, t + 1e-3));
            NSString *rot = prop(a, @"rotationMode");
            if (rot) *angle = atan2(z.y - q.y, z.x - q.x) + ([rot isEqualToString: @"autoReverse"] ? M_PI : 0);
            r = [NSValue valueWithBytes: &p objCType: @encode(CGPoint)];
            free(len);
        }
        free(g.s);
        return r;
    }
    int n = (int) [vals count];
    if (n == 0) return nil;
    if (n == 1) return vals[0];
    if ([mode isEqualToString: @"discrete"]) {
        int i = MIN(n - 1, (int) floor(f * n));
        if ((int) [times count] >= n) { i = 0; while (i + 1 < n && f >= [times[i + 1] doubleValue]) i++; }
        return vals[i];
    }
    double *len = NULL;
    if (paced) {
        len = calloc(n, sizeof(double));
        for (int i = 0; i + 1 < n; i++) { double x[16], y[16]; int k = vec(vals[i], x); if (k == vec(vals[i + 1], y)) for (int j = 0; j < k; j++) len[i] += (y[j] - x[j]) * (y[j] - x[j]); len[i] = sqrt(len[i]); }
    }
    int i = locate(f, n - 1, times, len, &t);
    free(len);
    if (!paced && i < (int) [funcs count]) t = eased(funcs[i], t);
    double p0[16], p1[16], p2[16], p3[16];
    int k = vec(vals[i], p1);
    if (cubic && k && k < 16 && vec(vals[i + 1], p2) == k) {   /* Hermite; an den Enden die einfache Differenz als Steigung */
        BOOL b = i > 0 && vec(vals[i - 1], p0) == k, e = i + 2 < n && vec(vals[i + 2], p3) == k;
        double t2 = t * t, t3 = t2 * t;
        for (int j = 0; j < k; j++) {
            double m0 = b ? (p2[j] - p0[j]) / 2 : p2[j] - p1[j], m1 = e ? (p3[j] - p1[j]) / 2 : p2[j] - p1[j];
            p1[j] = (2 * t3 - 3 * t2 + 1) * p1[j] + (t3 - 2 * t2 + t) * m0 + (3 * t2 - 2 * t3) * p2[j] + (t3 - t2) * m1;
        }
        return unvec(vals[i], p1);
    }
    return blend(vals[i], vals[i + 1], t);
}

static void evaluate(CALayer *l, CAAnimation *a, double local, double pdur, NSMutableDictionary *over) {
    double f, dur;
    int cycle;
    if (!phase(a, local, pdur, &f, &dur, &cycle)) return;
    f = eased(prop(a, @"timingFunction"), f);
    if ([a isKindOfClass: [CAAnimationGroup class]]) {
        for (CAAnimation *k in prop(a, @"animations")) evaluate(l, k, (f * dur - num(k, @"beginTime")) * num(k, @"speed"), dur, over);
        return;
    }
    NSString *path = prop(a, @"keyPath"), *sub;
    if (![a isKindOfClass: [CAPropertyAnimation class]] || path == nil) return;
    NSString *base = head_of(path, &sub);
    id whole = over[base] ?: model(l, base), cur = sub ? part(whole, sub) : whole, v = nil, last = nil;
    double angle = NAN;
    if ([a isKindOfClass: [CAKeyframeAnimation class]]) { v = keyframes(a, f, &angle); last = [prop(a, @"values") lastObject]; }
    else {
        id from = prop(a, @"fromValue"), to = prop(a, @"toValue"), by = prop(a, @"byValue");
        if (from && to) {}
        else if (from && by) to = plus(from, by, 1);
        else if (to && by) from = plus(to, by, -1);
        else if (from) to = cur;
        else if (to) from = cur;
        else if (by) { from = cur; to = plus(cur, by, 1); }
        else return;
        if ([a isKindOfClass: objc_getClass("CASpringAnimation")]) f = spring(a, f * dur);
        v = blend(from, to, f);
        last = to;
    }
    if (v == nil) return;
    if ([prop(a, @"cumulative") boolValue] && cycle > 0) v = plus(v, last, cycle);
    if ([prop(a, @"additive") boolValue]) v = plus(cur, v, 1);
    static NSSet *flags;   /* Ja/Nein-Werte: alles außer 0 ist Ja */
    if (flags == nil) flags = [[NSSet alloc] initWithObjects: @"hidden", @"doubleSided", @"masksToBounds", @"geometryFlipped", nil];
    if ([flags containsObject: base] && [v isKindOfClass: [NSNumber class]]) v = [v doubleValue] != 0 ? @YES : @NO;
    over[base] = sub ? with_part(whole, sub, v) : v;
    if (!isnan(angle)) {
        double m[16];
        if (vec(over[@"transform"] ?: model(l, @"transform"), m) == 16)
            over[@"transform"] = t3value(CATransform3DConcat(CATransform3DMakeRotation(angle, 0, 0, 1), *(CATransform3D *) m));
    }
}

#pragma mark Transaktionen

@interface ClkTxn : NSObject { @public NSMutableDictionary *values; void (^block)(void); int pending; BOOL committed, implicit; ClkTxn *up; } @end
@implementation ClkTxn
- (void) dealloc { [values release]; [block release]; [up release]; [super dealloc]; }
- (void) settle {
    if (!committed || pending > 0 || block == nil) return;
    void (^b)(void) = [block autorelease];
    block = nil;
    later(b);
}
@end
static NSMutableArray *stack(void) {
    NSMutableDictionary *t = [[NSThread currentThread] threadDictionary];
    NSMutableArray *a = t[@"ClkTransactions"];
    if (a == nil) t[@"ClkTransactions"] = a = [NSMutableArray array];
    return a;
}
static ClkTxn *push(BOOL implicit) {
    ClkTxn *x = [[ClkTxn new] autorelease];
    x->values = [NSMutableDictionary new];
    x->implicit = implicit;
    @synchronized ([CATransaction class]) { x->up = [[stack() lastObject] retain]; [stack() addObject: x]; }
    return x;
}
static void pop(NSMutableArray *s, ClkTxn *x) {
    @synchronized ([CATransaction class]) {
        if (![s containsObject: x]) return;
        [x retain];
        [s removeObjectIdenticalTo: x];
    }
    x->committed = YES;
    [x settle];
    [x release];
}
/* ohne begin gilt eine Transaktion bis zum nächsten Durchlauf der Schleife */
static ClkTxn *current(void) {
    ClkTxn *x = [stack() lastObject];
    if (x) return x;
    x = push(YES);
    NSMutableArray *s = stack();
    later(^{ pop(s, x); });
    return x;
}
static void run_starts(void), layout_pass(void);
static id txn_get(NSString *k) {
    for (ClkTxn *x = [stack() lastObject]; x; x = x->up) { id v = x->values[k]; if (v) return v == [NSNull null] ? nil : v; }
    return nil;
}
static void x_begin(id c, SEL s) { push(NO); }
static void x_commit(id c, SEL s) { ClkTxn *x = [stack() lastObject]; if (x) pop(stack(), x); }
static void x_flush(id c, SEL s) {
    ClkTxn *x = [stack() lastObject];
    if (x && x->implicit) pop(stack(), x);
    if ([NSThread isMainThread]) { layout_pass(); run_starts(); }
}
static id x_value(id c, SEL s, NSString *k) { return txn_get(k); }
static void x_set_value(id c, SEL s, id v, NSString *k) { if (k) current()->values[k] = v ?: [NSNull null]; }
static double x_duration(id c, SEL s) { id v = txn_get(@"kCATransactionAnimationDuration"); return v ? [v doubleValue] : 0.25; }
static void x_set_duration(id c, SEL s, double d) { x_set_value(c, s, @(d), @"kCATransactionAnimationDuration"); }
static BOOL x_disabled(id c, SEL s) { return [txn_get(@"kCATransactionDisableActions") boolValue]; }
static void x_set_disabled(id c, SEL s, BOOL b) { x_set_value(c, s, @(b), @"kCATransactionDisableActions"); }
static id x_timing(id c, SEL s) { return txn_get(@"kCATransactionAnimationTimingFunction"); }
static void x_set_timing(id c, SEL s, id f) { x_set_value(c, s, f, @"kCATransactionAnimationTimingFunction"); }
static void x_set_block(id c, SEL s, void (^b)(void)) {
    ClkTxn *x = current();
    void (^old)(void) = x->block;
    x->block = [b copy];
    [old release];
}
static id x_block(id c, SEL s) { ClkTxn *x = [stack() lastObject]; return x ? [[x->block retain] autorelease] : nil; }

#pragma mark Laufende Animationen

@interface ClkRun : NSObject { @public CAAnimation *anim; NSString *key; CALayer *layer; double begin, end; BOOL started, over; NSMutableArray *txns; } @end
@implementation ClkRun
- (void) dealloc { [anim release]; [key release]; [layer release]; [txns release]; [super dealloc]; }
@end
static char k_runs;
static NSMutableArray *g_active;      /* ClkRun, hält Ebene und Animation, solange sie läuft */
static NSMutableArray *g_stops;       /* abgebrochene, deren Ende noch gemeldet wird */
static BOOL g_scheduled, g_ticking;
static double g_last_tick, g_delay;

static NSMutableArray *runs(CALayer *l, BOOL make) {
    NSMutableArray *a = objc_getAssociatedObject(l, &k_runs);
    if (a == nil && make) { a = [NSMutableArray array]; objc_setAssociatedObject(l, &k_runs, a, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return a;
}
static BOOL in_window(CALayer *l) {
    for (int i = 0; l && i < 64; i++, l = [l superlayer]) { id d = [l delegate]; if ([d isKindOfClass: [NSView class]] && [(NSView *) d layer] == l) return [d window] != nil; }
    return NO;
}
static double layer_time(CALayer *l, double t) {
    if (l == nil) return t;
    t = layer_time([l superlayer], t);
    id s = ClkProps(l)[@"speed"], o = ClkProps(l)[@"timeOffset"], b = ClkProps(l)[@"beginTime"];
    return (t - [b doubleValue]) * (s ? [s doubleValue] : 1) + [o doubleValue];
}
static double parent_time(CALayer *l, double t) {
    if (l == nil) return t;
    id s = ClkProps(l)[@"speed"], o = ClkProps(l)[@"timeOffset"], b = ClkProps(l)[@"beginTime"];
    double v = s ? [s doubleValue] : 1;
    return parent_time([l superlayer], (v != 0 ? (t - [o doubleValue]) / v : 0) + [b doubleValue]);
}

static void finish(ClkRun *r, BOOL ok) {
    if (r->over) return;
    r->over = YES;
    [[r retain] autorelease];
    [g_active removeObjectIdenticalTo: r];
    for (ClkTxn *x in r->txns) { x->pending--; [x settle]; }
    [r->txns removeAllObjects];
    id d = prop(r->anim, @"delegate");
    if ([d respondsToSelector: @selector(animationDidStop:finished:)]) ((void (*)(id, SEL, id, BOOL)) objc_msgSend)(d, @selector(animationDidStop:finished:), r->anim, ok);
}
static void start(ClkRun *r) {
    if (r->started) return;
    r->started = YES;
    id d = prop(r->anim, @"delegate");
    if ([d respondsToSelector: @selector(animationDidStart:)]) ((void (*)(id, SEL, id)) objc_msgSend)(d, @selector(animationDidStart:), r->anim);
}
static void take_out(ClkRun *r) {
    [runs(r->layer, NO) removeObjectIdenticalTo: r];
    ClkTouched(r->layer);
}
static void tick(void);
static void schedule_tick(double delay) {
    if (g_ticking) return;
    g_ticking = YES;
    CFRunLoopTimerRef t = CFRunLoopTimerCreateWithHandler(NULL, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0, ^(CFRunLoopTimerRef x) { g_ticking = NO; tick(); });
    CFRunLoopAddTimer(CFRunLoopGetMain(), t, kCFRunLoopCommonModes);
    CFRelease(t);
}
static void run_starts(void) {
    for (ClkRun *r in [[g_active copy] autorelease]) {
        if (r->started) continue;
        start(r);
        if (!r->over && !in_window(r->layer)) { take_out(r); finish(r, NO); }
    }
    NSArray *s = [[g_stops copy] autorelease];
    [g_stops removeAllObjects];
    for (ClkRun *r in s) { start(r); finish(r, NO); }
    if ([g_active count]) schedule_tick(1 / 60.0);
}
static void schedule_starts(void) {
    if (g_scheduled) return;
    g_scheduled = YES;
    later(^{ g_scheduled = NO; run_starts(); });
}
static void tick(void) {
    double now = CACurrentMediaTime();
    BOOL moving = NO;
    for (ClkRun *r in [[g_active copy] autorelease]) {
        if (r->over || !r->started) continue;
        if (!in_window(r->layer)) { take_out(r); finish(r, NO); continue; }
        double v = num(r->anim, @"speed");
        if (v == 0) continue;   /* angehalten: Wert ändert sich nicht */
        double t = layer_time(r->layer, now);
        if (t >= r->end) {
            if ([prop(r->anim, @"removedOnCompletion") boolValue]) take_out(r); else ClkTouched(r->layer);
            finish(r, YES);
            continue;
        }
        moving = YES;
        if (t >= r->begin) ClkTouched(r->layer);
    }
    /* Malen dauert je nach Ansicht lange: höchstens die halbe Zeit damit verbringen */
    double work = g_last_tick > 0 ? now - g_last_tick - g_delay : 0;
    g_delay = MAX(1 / 60.0, MIN(0.25, work));
    g_last_tick = moving ? now : 0;
    if (moving) schedule_tick(g_delay); else g_delay = 0;
}

static ClkRun *find(CALayer *l, NSString *key) {
    if (key) for (ClkRun *r in runs(l, NO)) if ([r->key isEqualToString: key]) return r;
    return nil;
}
static void cancel(ClkRun *r) {
    [[r retain] autorelease];
    take_out(r);
    if (r->over) return;
    [g_active removeObjectIdenticalTo: r];
    [g_stops addObject: r];
    schedule_starts();
}
static void add_run(CALayer *l, CAAnimation *a, NSString *key) {
    if (a == nil) return;
    ClkRun *r = [[ClkRun new] autorelease], *old = find(l, key);
    r->anim = [a copy];
    r->key = [key copy];
    r->layer = [l retain];
    if (num(r->anim, @"duration") <= 0) ClkProps(r->anim)[@"duration"] = @(x_duration(nil, NULL) > 0 ? x_duration(nil, NULL) : 0.25);
    double begin = num(r->anim, @"beginTime"), v = num(r->anim, @"speed"), rep = num(r->anim, @"repeatCount"), rd = num(r->anim, @"repeatDuration");
    r->begin = begin > 0 ? begin : layer_time(l, CACurrentMediaTime());
    double total = rd > 0 ? rd : num(r->anim, @"duration") * ([prop(r->anim, @"autoreverses") boolValue] ? 2 : 1) * (rep > 0 ? rep : 1);
    r->end = v > 0 ? r->begin + total / v : INFINITY;
    r->txns = [NSMutableArray new];
    for (ClkTxn *x = [stack() lastObject]; x; x = x->up) { x->pending++; [r->txns addObject: x]; }
    if (old) cancel(old);
    [runs(l, YES) addObject: r];
    [g_active addObject: r];
    ClkTouched(l);
    schedule_starts();
}
/* Animationen gehören der Hauptschleife; von anderen Fäden aus dorthin */
static void l_add(CALayer *l, SEL c, CAAnimation *a, NSString *key) {
    if ([NSThread isMainThread]) { add_run(l, a, key); return; }
    a = [[a copy] autorelease];
    later(^{ add_run(l, a, key); });
}
static id l_anim(CALayer *l, SEL c, NSString *key) { ClkRun *r = find(l, key); return r ? [[r->anim retain] autorelease] : nil; }
static id l_keys(CALayer *l, SEL c) {
    NSMutableArray *a = [NSMutableArray array];
    for (ClkRun *r in runs(l, NO)) if (r->key) [a addObject: r->key];
    return [a count] ? a : nil;
}
static void l_remove_key(CALayer *l, SEL c, NSString *key) { ClkRun *r = find(l, key); if (r) cancel(r); }
static void l_remove_all(CALayer *l, SEL c) { for (ClkRun *r in [[runs(l, NO) copy] autorelease]) cancel(r); }

NSDictionary *ClkAnimated(CALayer *l) {
    NSArray *a = runs(l, NO);
    if ([a count] == 0) return nil;
    double now = layer_time(l, CACurrentMediaTime());
    NSMutableDictionary *over = [NSMutableDictionary dictionary];
    for (ClkRun *r in [[a copy] autorelease]) {
        double v = num(r->anim, @"speed");
        evaluate(l, r->anim, (now - r->begin) * v, num(r->anim, @"duration"), over);
    }
    return [over count] ? over : nil;
}

#pragma mark Stille Übergänge beim Setzen einer Eigenschaft

static int g_quiet;
static BOOL animatable(NSString *k) {
    static NSSet *s;
    if (s == nil) s = [[NSSet alloc] initWithObjects: @"opacity", @"position", @"bounds", @"transform", @"sublayerTransform", @"anchorPoint", @"zPosition", @"backgroundColor", @"borderColor",
        @"borderWidth", @"cornerRadius", @"shadowColor", @"shadowOpacity", @"shadowRadius", @"shadowOffset", @"contentsRect", nil];
    return [s containsObject: k];
}
static id l_action(CALayer *l, SEL c, NSString *k) {
    if (k == nil) return nil;
    id d = [l delegate], a = nil;
    if ([d respondsToSelector: @selector(actionForLayer:forKey:)]) a = [d actionForLayer: l forKey: k];
    if (a == nil) a = [prop(l, @"actions") objectForKey: k];
    if (a == nil) a = [[prop(l, @"style") objectForKey: @"actions"] objectForKey: k];
    if (a == nil) a = ((id (*)(id, SEL, id)) objc_msgSend)([l class], sel_registerName("defaultActionForKey:"), k);
    if (a == [NSNull null]) return nil;
    if (a || !animatable(k)) return a;
    CABasicAnimation *b = [CABasicAnimation animationWithKeyPath: k];
    [b setFromValue: ClkAnimated(l)[k] ?: model(l, k)];
    [b setTimingFunction: x_timing(nil, NULL) ?: [CAMediaTimingFunction functionWithName: @"default"]];
    [b setDuration: x_duration(nil, NULL)];
    return b;
}
/* Vor der Änderung aufgerufen. Ebenen von Ansichten (und solche, deren Delegat eine Ansicht ist) ändern sich wie am Mac sofort. */
void ClkImplicit(CALayer *l, NSString *k) {
    if (g_quiet || ![NSThread isMainThread] || !animatable(k)) return;
    if ([[l delegate] isKindOfClass: [NSView class]] || [l superlayer] == nil) return;
    if (x_disabled(nil, NULL) || x_duration(nil, NULL) <= 0 || !in_window(l)) return;
    if (model(l, k) == nil) return;   /* z. B. erste Hintergrundfarbe: springt */
    id a = [l actionForKey: k];
    if ([a respondsToSelector: @selector(runActionForKey:object:arguments:)]) [a runActionForKey: k object: l arguments: nil];
}

#pragma mark Zwischenwerte als Ebene

static char k_model;
static id l_presentation(CALayer *l, SEL c) {
    if (objc_getAssociatedObject(l, &k_model)) return l;
    if (!in_window(l)) return nil;
    NSDictionary *o = ClkAnimated(l);
    if (o == nil) return l;
    g_quiet++;
    CALayer *p = [[[[l class] alloc] initWithLayer: l] autorelease];
    objc_setAssociatedObject(p, &k_model, l, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSString *k in o) set_model(p, k, o[k]);
    g_quiet--;
    return p;
}
static id l_model(CALayer *l, SEL c) { return objc_getAssociatedObject(l, &k_model) ?: l; }
static id l_init_layer(CALayer *self, SEL c, CALayer *other) {
    if ((self = [self init]) && [other isKindOfClass: [CALayer class]]) {
        g_quiet++;
        [ClkProps(self) addEntriesFromDictionary: ClkProps(other)];
        [ClkProps(self) removeObjectForKey: @"mask"];
        [self setAnchorPoint: [other anchorPoint]];
        [self setBounds: [other bounds]];
        [self setPosition: [other position]];
        [self setOpacity: [other opacity]];
        for (NSString *k in @[ @"transform", @"sublayerTransform" ]) set_model(self, k, model(other, k));
        g_quiet--;
    }
    return self;
}

static id l_value_path(CALayer *l, SEL c, NSString *path) {
    NSString *sub, *k = head_of(path, &sub);
    if (sub && is_struct_key(k)) return part(model(l, k), sub);
    struct objc_super s = { l, [NSObject class] };
    return ((id (*)(struct objc_super *, SEL, id)) objc_msgSendSuper)(&s, c, path);
}
static void l_set_value_path(CALayer *l, SEL c, id v, NSString *path) {
    NSString *sub, *k = head_of(path, &sub);
    if (sub && is_struct_key(k)) { set_model(l, k, with_part(model(l, k), sub, v)); return; }
    struct objc_super s = { l, [NSObject class] };
    ((void (*)(struct objc_super *, SEL, id, id)) objc_msgSendSuper)(&s, c, v, path);
}
static double l_from(CALayer *l, SEL c, double t, CALayer *o) { return layer_time(l, parent_time(o, t)); }
static double l_to(CALayer *l, SEL c, double t, CALayer *o) { return layer_time(o, parent_time(l, t)); }

#pragma mark Unterebenen anordnen (gemessen mit compat-Test lnl)

/* Vermerkt wird eine Ebene bei neuer Größe (auch ihre Oberebene), bei neuen oder entfernten Unterebenen und durch setNeedsLayout. Angeordnet
 * wird von oben nach unten am Ende des Durchlaufs, spätestens beim Malen; die Oberebenen wissen, dass darunter etwas ansteht. */
static char k_need, k_below;
static NSMutableArray *g_layout;   /* oberste Ebenen, unter denen etwas ansteht */
static int g_laying;
BOOL ClkLayoutNeeded(CALayer *l) { return objc_getAssociatedObject(l, &k_need) != nil; }
BOOL ClkLayoutBelow(CALayer *l) { return objc_getAssociatedObject(l, &k_below) != nil; }
static void lay(CALayer *l) {
    if (ClkLayoutNeeded(l)) {
        g_laying++;
        @try { [l layoutSublayers]; } @finally { g_laying--; }
        objc_setAssociatedObject(l, &k_need, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    if (!ClkLayoutBelow(l)) return;
    objc_setAssociatedObject(l, &k_below, nil, OBJC_ASSOCIATION_ASSIGN);
    for (CALayer *s in [[[l sublayers] copy] autorelease]) lay(s);
}
void ClkLayout(CALayer *l) {
    for (CALayer *p = [l superlayer]; p && ClkLayoutNeeded(p); p = [p superlayer]) l = p;
    lay(l);
}
static void layout_pass(void) {
    NSArray *a = [[g_layout copy] autorelease];
    [g_layout removeAllObjects];
    for (CALayer *l in a) if (in_window(l)) @try { lay(l); } @catch (id e) { NSLog(@"layoutSublayers: %@", e); }
}
void ClkMarkLayout(CALayer *l) {
    if (_objc_rootIsDeallocating(l)) return;
    if (!ClkLayoutNeeded(l)) objc_setAssociatedObject(l, &k_need, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CALayer *top = l;
    for (CALayer *p = [l superlayer]; p; p = [p superlayer]) {
        top = p;
        if (!ClkLayoutBelow(p)) objc_setAssociatedObject(p, &k_below, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (_objc_rootIsDeallocating(top)) return;   /* wird gerade freigegeben (Unterebenen gehen in dealloc) */
    if (![NSThread isMainThread] || g_laying || [g_layout indexOfObjectIdenticalTo: top] != NSNotFound) return;
    if ([g_layout count] == 0) later(^{ layout_pass(); });
    [g_layout addObject: top];
}
/* neue Unterebenen; eine davon kann schon etwas anstehen haben */
void ClkSublayersSet(CALayer *l) {
    BOOL any = NO;
    for (CALayer *s in [l sublayers]) any = any || ClkLayoutNeeded(s) || ClkLayoutBelow(s);
    if (any) objc_setAssociatedObject(l, &k_below, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ClkMarkLayout(l);
}
/* neue Größe: die Ebene und, wenn nicht gerade diese anordnet, die Oberebene */
void ClkResized(CALayer *l) {
    ClkMarkLayout(l);
    if (g_laying == 0 && [l superlayer]) ClkMarkLayout([l superlayer]);
}

#pragma mark CAAnimation

static id a_init(id self, SEL c) { return self; }
static id a_copy(CAAnimation *a, SEL c, NSZone *z) {
    CAAnimation *r = [[[a class] allocWithZone: z] init];
    [ClkProps(r) setDictionary: ClkProps(a)];
    return r;
}
static void a_run(CAAnimation *a, SEL c, NSString *key, id object, NSDictionary *args) { if ([object isKindOfClass: [CALayer class]]) [object addAnimation: a forKey: key]; }
static id a_with_path(Class c, SEL s, NSString *path) { id a = [c animation]; ClkSetProp(a, @"keyPath", path); return a; }
static id a_undefined(id a, SEL c, NSString *k) { return k ? ClkProp(a, k) : nil; }
static void a_set_undefined(id a, SEL c, id v, NSString *k) { if (k) ClkSetProp(a, k, v); }
static id a_default(id c, SEL s, NSString *k) { return ClkDefault(c, k); }
static BOOL a_archive(id a, SEL c, NSString *k) { return YES; }
static void a_dealloc(id a, SEL c) {
    struct objc_super s = { a, [NSObject class] };
    ((void (*)(struct objc_super *, SEL)) objc_msgSendSuper)(&s, c);
}

static void meth(Class k, const char *sel, IMP imp, const char *types) { if (k) class_replaceMethod(k, sel_registerName(sel), imp, types); }

__attribute__((constructor)) static void clk_caanim_init(void) {
    g_active = [NSMutableArray new];
    g_stops = [NSMutableArray new];
    g_layout = [NSMutableArray new];
    Class A = objc_getClass("CAAnimation"), P = objc_getClass("CAPropertyAnimation"), B = objc_getClass("CABasicAnimation"), K = objc_getClass("CAKeyframeAnimation"),
          G = objc_getClass("CAAnimationGroup"), T = objc_getClass("CATransition"), S = objc_getClass("CASpringAnimation"), L = objc_getClass("CALayer");
    struct { Class c; const char *name; char type; } p[] = {
        { A, "duration", 'f' }, { A, "beginTime", 'f' }, { A, "timeOffset", 'f' }, { A, "repeatDuration", 'f' }, { A, "repeatCount", 'e' }, { A, "speed", 'e' },
        { A, "autoreverses", 'b' }, { A, "fillMode", 'o' }, { A, "removedOnCompletion", 'b' }, { A, "timingFunction", 'o' }, { A, "delegate", 'o' },
        { P, "keyPath", 'o' }, { P, "additive", 'b' }, { P, "cumulative", 'b' }, { P, "valueFunction", 'o' },
        { B, "fromValue", 'o' }, { B, "toValue", 'o' }, { B, "byValue", 'o' },
        { K, "values", 'o' }, { K, "keyTimes", 'o' }, { K, "timingFunctions", 'o' }, { K, "path", 'o' }, { K, "calculationMode", 'o' }, { K, "rotationMode", 'o' },
        { K, "tensionValues", 'o' }, { K, "continuityValues", 'o' }, { K, "biasValues", 'o' },
        { G, "animations", 'o' },
        { T, "type", 'o' }, { T, "subtype", 'o' }, { T, "startProgress", 'e' }, { T, "endProgress", 'e' }, { T, "filter", 'o' },
        { S, "mass", 'f' }, { S, "stiffness", 'f' }, { S, "damping", 'f' }, { S, "initialVelocity", 'f' }, { S, "allowsOverdamping", 'b' },
        { L, "speed", 'e' }, { L, "timeOffset", 'f' }, { L, "beginTime", 'f' }, { L, "duration", 'f' }, { L, "repeatCount", 'e' }, { L, "repeatDuration", 'f' },
        { L, "autoreverses", 'b' }, { L, "fillMode", 'o' },
    };
    for (size_t i = 0; i < sizeof p / sizeof *p; i++) if (p[i].c) ClkAddProp(p[i].c, p[i].name, p[i].type);
    meth(A, "init", (IMP) a_init, "@@:");
    meth(A, "dealloc", (IMP) a_dealloc, "v@:");
    Class sub[] = { P, B, K, G, T, S };
    for (int i = 0; i < 6; i++) {   /* Cocotrons eigene init und dealloc fassen Instanzvariablen an, die leer bleiben: unschädlich, aber init übergehen */
        Method m = class_getInstanceMethod(sub[i], @selector(init));
        if (m && method_getImplementation(m) != (IMP) a_init) meth(sub[i], "init", (IMP) a_init, "@@:");
    }
    meth(A, "copyWithZone:", (IMP) a_copy, "@@:^v");
    meth(A, "runActionForKey:object:arguments:", (IMP) a_run, "v@:@@@");
    meth(A, "valueForUndefinedKey:", (IMP) a_undefined, "@@:@");
    meth(A, "setValue:forUndefinedKey:", (IMP) a_set_undefined, "v@:@@");
    meth(A, "shouldArchiveValueForKey:", (IMP) a_archive, "c@:@");
    meth(object_getClass(A), "defaultValueForKey:", (IMP) a_default, "@@:@");
    meth(object_getClass(P), "animationWithKeyPath:", (IMP) a_with_path, "@@:@");

    Class F = objc_getClass("CAMediaTimingFunction"), FM = object_getClass(F);
    meth(FM, "functionWithControlPoints::::", (IMP) tf_new, "@@:ffff");
    meth(FM, "functionWithName:", (IMP) tf_named, "@@:@");
    meth(F, "initWithControlPoints::::", (IMP) tf_init, "@@:ffff");
    meth(F, "getControlPointAtIndex:values:", (IMP) tf_point, "v@:Q^f");
    meth(F, "description", (IMP) tf_text, "@@:");
    meth(F, "copyWithZone:", (IMP) tf_copy, "@@:^v");

    Class X = object_getClass(objc_getClass("CATransaction"));
    meth(X, "begin", (IMP) x_begin, "v@:");
    meth(X, "commit", (IMP) x_commit, "v@:");
    meth(X, "flush", (IMP) x_flush, "v@:");
    meth(X, "valueForKey:", (IMP) x_value, "@@:@");
    meth(X, "setValue:forKey:", (IMP) x_set_value, "v@:@@");
    meth(X, "animationDuration", (IMP) x_duration, "d@:");
    meth(X, "setAnimationDuration:", (IMP) x_set_duration, "v@:d");
    meth(X, "disableActions", (IMP) x_disabled, "c@:");
    meth(X, "setDisableActions:", (IMP) x_set_disabled, "v@:c");
    meth(X, "animationTimingFunction", (IMP) x_timing, "@@:");
    meth(X, "setAnimationTimingFunction:", (IMP) x_set_timing, "v@:@");
    meth(X, "completionBlock", (IMP) x_block, "@?@:");
    meth(X, "setCompletionBlock:", (IMP) x_set_block, "v@:@?");

    meth(L, "addAnimation:forKey:", (IMP) l_add, "v@:@@");
    meth(L, "animationForKey:", (IMP) l_anim, "@@:@");
    meth(L, "animationKeys", (IMP) l_keys, "@@:");
    meth(L, "removeAnimationForKey:", (IMP) l_remove_key, "v@:@");
    meth(L, "removeAllAnimations", (IMP) l_remove_all, "v@:");
    meth(L, "actionForKey:", (IMP) l_action, "@@:@");
    meth(L, "presentationLayer", (IMP) l_presentation, "@@:");
    meth(L, "modelLayer", (IMP) l_model, "@@:");
    meth(L, "initWithLayer:", (IMP) l_init_layer, "@@:@");
    meth(L, "valueForKeyPath:", (IMP) l_value_path, "@@:@");
    meth(L, "setValue:forKeyPath:", (IMP) l_set_value_path, "v@:@@");
    meth(L, "convertTime:fromLayer:", (IMP) l_from, "d@:d@");
    meth(L, "convertTime:toLayer:", (IMP) l_to, "d@:d@");
}
