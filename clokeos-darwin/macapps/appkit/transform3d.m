/* CATransform3D: in Cocotrons QuartzCore gab es nur die Konstante, die Funktionen waren leere Platzhalter (Logic Pros Drehknopfzeiger verschwanden) */
#import <QuartzCore/CATransform3D.h>
#import <QuartzCore/CALayer.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <string.h>

bool CATransform3DEqualToTransform(CATransform3D a, CATransform3D b) {
    const CGFloat *p = &a.m11, *q = &b.m11;
    for (int i = 0; i < 16; i++) if (p[i] != q[i]) return false;
    return true;
}
bool CATransform3DIsIdentity(CATransform3D t) { return CATransform3DEqualToTransform(t, CATransform3DIdentity); }
CATransform3D CATransform3DMakeTranslation(CGFloat x, CGFloat y, CGFloat z) {
    CATransform3D t = CATransform3DIdentity;
    t.m41 = x; t.m42 = y; t.m43 = z;
    return t;
}
CATransform3D CATransform3DMakeScale(CGFloat x, CGFloat y, CGFloat z) {
    CATransform3D t = CATransform3DIdentity;
    t.m11 = x; t.m22 = y; t.m33 = z;
    return t;
}
CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z) {
    CGFloat n = sqrt(x * x + y * y + z * z);
    CATransform3D t = CATransform3DIdentity;
    if (n == 0) return t;
    x /= n; y /= n; z /= n;
    CGFloat c = cos(angle), s = sin(angle), k = 1 - c;
    t.m11 = c + x * x * k;     t.m12 = x * y * k + z * s; t.m13 = x * z * k - y * s;
    t.m21 = y * x * k - z * s; t.m22 = c + y * y * k;     t.m23 = y * z * k + x * s;
    t.m31 = z * x * k + y * s; t.m32 = z * y * k - x * s; t.m33 = c + z * z * k;
    return t;
}
CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b) {
    CATransform3D r;
    const CGFloat *p = &a.m11, *q = &b.m11;
    CGFloat *o = &r.m11;
    for (int i = 0; i < 4; i++)
        for (int j = 0; j < 4; j++) {
            CGFloat v = 0;
            for (int k = 0; k < 4; k++) v += p[i * 4 + k] * q[k * 4 + j];
            o[i * 4 + j] = v;
        }
    return r;
}
CATransform3D CATransform3DTranslate(CATransform3D t, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeTranslation(x, y, z), t); }
CATransform3D CATransform3DScale(CATransform3D t, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeScale(x, y, z), t); }
CATransform3D CATransform3DRotate(CATransform3D t, CGFloat a, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeRotation(a, x, y, z), t); }
CATransform3D CATransform3DInvert(CATransform3D t) {   /* Gauß-Jordan; nicht umkehrbar: unverändert wie bei Apple */
    CGFloat m[4][8];
    const CGFloat *p = &t.m11;
    for (int i = 0; i < 4; i++) for (int j = 0; j < 8; j++) m[i][j] = j < 4 ? p[i * 4 + j] : j - 4 == i;
    for (int c = 0; c < 4; c++) {
        int b = c;
        for (int r = c + 1; r < 4; r++) if (fabs(m[r][c]) > fabs(m[b][c])) b = r;
        if (m[b][c] == 0) return t;
        for (int j = 0; j < 8; j++) { CGFloat v = m[c][j]; m[c][j] = m[b][j]; m[b][j] = v; }
        CGFloat d = m[c][c];
        for (int j = 0; j < 8; j++) m[c][j] /= d;
        for (int r = 0; r < 4; r++) {
            CGFloat f = m[r][c];
            if (r != c && f != 0) for (int j = 0; j < 8; j++) m[r][j] -= f * m[c][j];
        }
    }
    CATransform3D o;
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) (&o.m11)[i * 4 + j] = m[i][j + 4];
    return o;
}
CATransform3D CATransform3DMakeAffineTransform(CGAffineTransform a) {
    CATransform3D t = CATransform3DIdentity;
    t.m11 = a.a; t.m12 = a.b; t.m21 = a.c; t.m22 = a.d; t.m41 = a.tx; t.m42 = a.ty;
    return t;
}
bool CATransform3DIsAffine(CATransform3D t) {
    return t.m13 == 0 && t.m14 == 0 && t.m23 == 0 && t.m24 == 0 && t.m31 == 0 && t.m32 == 0 && t.m33 == 1 && t.m34 == 0 && t.m43 == 0 && t.m44 == 1;
}
CGAffineTransform CATransform3DGetAffineTransform(CATransform3D t) {
    return CGAffineTransformMake(t.m11, t.m12, t.m21, t.m22, t.m41, t.m42);
}

@implementation NSValue (ClkCATransform3D)
+ (NSValue *) valueWithCATransform3D: (CATransform3D) t { return [NSValue valueWithBytes: &t objCType: @encode(CATransform3D)]; }
- (CATransform3D) CATransform3DValue {
    CATransform3D t = CATransform3DIdentity;
    if (strcmp([self objCType], @encode(CATransform3D)) == 0) [self getValue: &t];
    return t;
}
@end

/* Schlüsselpfade in Strukturen, die Core Animation zusätzlich zu KVC kennt: transform.rotation.z, transform.scale, position.x, bounds.size.width … */
static CGFloat row_len(const CGFloat *m) { return sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]); }

static BOOL t_get(CATransform3D t, NSString *k, CGFloat *v) {
    CGFloat *m = &t.m11, sx = row_len(m), sy = row_len(m + 4), sz = row_len(m + 8);
    if ([k isEqualToString: @"translation.x"]) *v = t.m41;
    else if ([k isEqualToString: @"translation.y"]) *v = t.m42;
    else if ([k isEqualToString: @"translation.z"]) *v = t.m43;
    else if ([k isEqualToString: @"scale"]) *v = (sx + sy + sz) / 3;
    else if ([k isEqualToString: @"scale.x"]) *v = sx;
    else if ([k isEqualToString: @"scale.y"]) *v = sy;
    else if ([k isEqualToString: @"scale.z"]) *v = sz;
    else if ([k isEqualToString: @"rotation"] || [k isEqualToString: @"rotation.z"]) *v = atan2(t.m12, t.m11);
    else if ([k isEqualToString: @"rotation.y"]) *v = sx > 0 ? asin(MAX(-1, MIN(1, -t.m13 / sx))) : 0;
    else if ([k isEqualToString: @"rotation.x"]) *v = atan2(sy > 0 ? t.m23 / sy : 0, sz > 0 ? t.m33 / sz : 1);
    else return NO;
    return YES;
}
static BOOL t_set(CATransform3D *t, NSString *k, id val) {
    CGFloat *m = &t->m11, v = [val respondsToSelector: @selector(doubleValue)] ? [val doubleValue] : 0, old;
    if ([k isEqualToString: @"translation"]) {
        if (![val isKindOfClass: [NSValue class]] || strcmp([val objCType], @encode(CGSize)) != 0) return NO;
        CGSize s;
        [val getValue: &s];
        t->m41 = s.width; t->m42 = s.height;
        return YES;
    }
    if (![val respondsToSelector: @selector(doubleValue)] || !t_get(*t, k, &old)) return NO;
    if ([k hasPrefix: @"translation."]) m[12 + [k characterAtIndex: [k length] - 1] - 'x'] = v;
    else if ([k hasPrefix: @"scale"]) {
        int only = [k length] > 5 ? [k characterAtIndex: 6] - 'x' : -1;
        for (int r = 0; r < 3; r++) {
            if (only >= 0 && r != only) continue;
            CGFloat l = row_len(m + r * 4);
            for (int j = 0; j < 3; j++) m[r * 4 + j] = l > 0 ? m[r * 4 + j] * v / l : r == j ? v : 0;
        }
    } else {   /* Drehung in der Reihenfolge x, y, z: aus den drei Winkeln und den Längen neu aufbauen */
        CGFloat a[3], l[3];
        t_get(*t, @"rotation.x", a); t_get(*t, @"rotation.y", a + 1); t_get(*t, @"rotation.z", a + 2);
        for (int r = 0; r < 3; r++) l[r] = row_len(m + r * 4);
        a[[k length] > 8 ? [k characterAtIndex: 9] - 'x' : 2] = v;
        CATransform3D n = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeRotation(a[0], 1, 0, 0), CATransform3DMakeRotation(a[1], 0, 1, 0)),
                                              CATransform3DMakeRotation(a[2], 0, 0, 1));
        for (int r = 0; r < 3; r++) for (int j = 0; j < 3; j++) m[r * 4 + j] = (&n.m11)[r * 4 + j] * l[r];
    }
    return YES;
}
/* Zahl in einem Punkt, einer Größe oder einem Rechteck */
static CGFloat *part(CGRect *r, NSString *key, NSString *k) {
    BOOL rect = [key isEqualToString: @"bounds"] || [key isEqualToString: @"frame"] || [key isEqualToString: @"contentsRect"];
    BOOL point = [key isEqualToString: @"position"] || [key isEqualToString: @"anchorPoint"] || [key isEqualToString: @"startPoint"] || [key isEqualToString: @"endPoint"];
    if ((rect && [k isEqualToString: @"origin.x"]) || (point && [k isEqualToString: @"x"])) return &r->origin.x;
    if ((rect && [k isEqualToString: @"origin.y"]) || (point && [k isEqualToString: @"y"])) return &r->origin.y;
    if ((rect && [k isEqualToString: @"size.width"]) || ([key isEqualToString: @"shadowOffset"] && [k isEqualToString: @"width"])) return rect ? &r->size.width : &r->origin.x;
    if ((rect && [k isEqualToString: @"size.height"]) || ([key isEqualToString: @"shadowOffset"] && [k isEqualToString: @"height"])) return rect ? &r->size.height : &r->origin.y;
    return NULL;
}

@implementation CALayer (ClkKeyPaths)
- (id) valueForKeyPath: (NSString *) path {
    NSRange d = [path rangeOfString: @"."];
    if (d.location != NSNotFound) {
        NSString *key = [path substringToIndex: d.location], *rest = [path substringFromIndex: d.location + 1];
        CGFloat v;
        if ([key isEqualToString: @"transform"] || [key isEqualToString: @"sublayerTransform"]) {
            if (t_get([[self valueForKey: key] CATransform3DValue], rest, &v)) return [NSNumber numberWithDouble: v];
        } else {
            CGRect r = CGRectZero;
            CGFloat *p = part(&r, key, rest);
            if (p) { [[self valueForKey: key] getValue: &r]; return [NSNumber numberWithDouble: *p]; }
        }
    }
    return [super valueForKeyPath: path];
}
- (void) setValue: (id) val forKeyPath: (NSString *) path {
    NSRange d = [path rangeOfString: @"."];
    if (d.location != NSNotFound) {
        NSString *key = [path substringToIndex: d.location], *rest = [path substringFromIndex: d.location + 1];
        if ([key isEqualToString: @"transform"] || [key isEqualToString: @"sublayerTransform"]) {
            CATransform3D t = [[self valueForKey: key] CATransform3DValue];
            if (t_set(&t, rest, val)) { [self setValue: [NSValue valueWithCATransform3D: t] forKey: key]; return; }
        } else {
            CGRect r = CGRectZero;
            CGFloat *p = part(&r, key, rest);
            if (p) {
                NSValue *old = [self valueForKey: key];
                [old getValue: &r];
                *p = [val doubleValue];
                [self setValue: [NSValue valueWithBytes: &r objCType: [old objCType]] forKey: key];
                return;
            }
        }
    }
    [super setValue: val forKeyPath: path];
}
@end
