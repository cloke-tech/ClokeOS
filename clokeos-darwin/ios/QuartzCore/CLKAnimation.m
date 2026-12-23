/* CAAnimation und Unterklassen, Zeitfunktionen, CADisplayLink, Form-, Verlaufs-, Text- und weitere Ebenen, CATransform3D, Konstanten. */
#import "CLKAnimation.h"
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#include <math.h>

#pragma mark - Zeitfunktion

@implementation CAMediaTimingFunction { float _c[4]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithControlPoints:0:0:1:1]; }
- (void)encodeWithCoder:(NSCoder *)c {}
+ (instancetype)functionWithName:(NSString *)n {
    if ([n isEqualToString:kCAMediaTimingFunctionEaseIn]) return [self functionWithControlPoints:.42:0:1:1];
    if ([n isEqualToString:kCAMediaTimingFunctionEaseOut]) return [self functionWithControlPoints:0:0:.58:1];
    if ([n isEqualToString:kCAMediaTimingFunctionEaseInEaseOut]) return [self functionWithControlPoints:.42:0:.58:1];
    if ([n isEqualToString:kCAMediaTimingFunctionDefault]) return [self functionWithControlPoints:.25:.1:.25:1];
    return [self functionWithControlPoints:0:0:1:1];
}
+ (instancetype)functionWithControlPoints:(float)a :(float)b :(float)c :(float)d { return [[self alloc] initWithControlPoints:a:b:c:d]; }
- (instancetype)initWithControlPoints:(float)a :(float)b :(float)c :(float)d { if ((self = [super init])) { _c[0] = a; _c[1] = b; _c[2] = c; _c[3] = d; } return self; }
- (void)getControlPointAtIndex:(size_t)i values:(float[2])p {
    p[0] = i == 0 ? 0 : i == 3 ? 1 : _c[(i - 1) * 2]; p[1] = i == 0 ? 0 : i == 3 ? 1 : _c[(i - 1) * 2 + 1];
}
static double bez(double a, double b, double t) { double u = 1 - t; return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t; }
- (double)clkValue:(double)x {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    if (_c[0] == _c[1] && _c[2] == _c[3]) return x;
    double lo = 0, hi = 1, t = x;
    for (int i = 0; i < 24; i++) { double v = bez(_c[0], _c[2], t); if (fabs(v - x) < 1e-5) break; if (v < x) lo = t; else hi = t; t = (lo + hi) / 2; }
    return bez(_c[1], _c[3], t);
}
- (float)_solveForInput:(float)x { return (float)[self clkValue:x]; }
@end

#pragma mark - CAAnimation

@interface CAAnimation () { @public CLKTxGroup *_clkGroup; BOOL _clkStopped, _clkStarted; id _clkSnapshot; clk_irect _clkSnapRect; }
@end

@implementation CAAnimation
@synthesize beginTime, duration, speed, timeOffset, repeatCount, repeatDuration, autoreverses, fillMode, timingFunction, delegate, removedOnCompletion, preferredFrameRateRange;
+ (instancetype)animation { return [[self alloc] init]; }
+ (id)defaultValueForKey:(NSString *)k { return nil; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { if ((self = [super init])) { self.speed = 1; self.removedOnCompletion = YES; self.fillMode = kCAFillModeRemoved; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (BOOL)shouldArchiveValueForKey:(NSString *)k { return NO; }
- (NSMutableDictionary *)clkValues:(BOOL)make {
    static char key; NSMutableDictionary *d = objc_getAssociatedObject(self, &key);
    if (!d && make) { d = [NSMutableDictionary dictionary]; objc_setAssociatedObject(self, &key, d, OBJC_ASSOCIATION_RETAIN); }
    return d;
}
- (id)valueForUndefinedKey:(NSString *)k { return [self clkValues:NO][k]; }
- (void)setValue:(id)v forUndefinedKey:(NSString *)k { [[self clkValues:YES] setValue:v forKey:k]; }
- (id)copyWithZone:(NSZone *)z {
    CAAnimation *a = [[self class] new];
    for (Class c = [self class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned n; objc_property_t *ps = class_copyPropertyList(c, &n);
        for (unsigned i = 0; i < n; i++) {
            char *iv = property_copyAttributeValue(ps[i], "V"), *ty = property_copyAttributeValue(ps[i], "T"), *ro = property_copyAttributeValue(ps[i], "R");
            Ivar v = iv ? class_getInstanceVariable(c, iv) : NULL;
            if (v && !ro) {
                if (ty[0] == '@') { id o = object_getIvar(self, v); NSString *k = @(property_getName(ps[i])); if (o) [a setValue:o forKey:k]; }
                else { NSUInteger s; NSGetSizeAndAlignment(ty, &s, NULL); memcpy((char *)(__bridge void *)a + ivar_getOffset(v), (char *)(__bridge void *)self + ivar_getOffset(v), s); }
            }
            free(iv); free(ty); free(ro);
        }
        free(ps);
    }
    [[self clkValues:NO] enumerateKeysAndObjectsUsingBlock:^(NSString *k, id v, BOOL *stop) { [a clkValues:YES][k] = v; }];
    return a;
}
- (void)runActionForKey:(NSString *)key object:(id)o arguments:(NSDictionary *)d { [(CALayer *)o addAnimation:self forKey:key]; }

static double total(CAAnimation *a) {
    if (a.repeatDuration > 0) return a.repeatDuration;
    double n = a.repeatCount > 0 ? a.repeatCount : 1;
    return a.duration * n * (a.autoreverses ? 2 : 1);
}
static double local(CAAnimation *a, double t) { return (t - a.beginTime) * a.speed + a.timeOffset; }
/* Anteil 0..1 im laufenden Durchgang; NO: wirkt gerade nicht. *elapsed: Zeit im Durchgang */
static BOOL progress(CAAnimation *a, double t, double *f, double *elapsed) {
    double l = local(a, t), T = total(a), d = a.duration;
    BOOL back = [a.fillMode isEqualToString:kCAFillModeBackwards] || [a.fillMode isEqualToString:kCAFillModeBoth];
    BOOL fwd = [a.fillMode isEqualToString:kCAFillModeForwards] || [a.fillMode isEqualToString:kCAFillModeBoth];
    if (l < 0) { if (!back) return NO; l = 0; }
    if (l >= T) { if (!fwd) return NO; l = T; }
    if (d <= 0) { *f = 1; *elapsed = 0; return YES; }
    double c = floor(l / d), fr = l / d - c;
    if (l >= T && fr < 1e-9 && c > 0) { fr = 1; c -= 1; }
    if (a.autoreverses && fmod(c, 2) == 1) fr = 1 - fr;
    *elapsed = fr * d;
    *f = a.timingFunction ? [a.timingFunction clkValue:fr] : fr;
    return YES;
}
- (void)clkApply:(double)t get:(id (^)(NSString *))get set:(void (^)(NSString *, id))set {}
@end

void clk_anim_start(CAAnimation *a, CALayer *l, double now, CLKTxGroup *g) {
    if (a.beginTime == 0) a.beginTime = now;
    a->_clkGroup = g;
    [g add];
    if ([a isKindOfClass:[CATransition class]]) {   /* bisheriges Bild festhalten */
        CGRect b = l.bounds; double s = clk_pass_scale;
        CLKPixels *p = [[CLKPixels alloc] initWithWidth:(int)ceil(b.size.width * s) height:(int)ceil(b.size.height * s)];
        if (p) clk_render(l, p->px, p->w, p->h, p->w, s);
        a->_clkSnapshot = p;
    }
    if ([a.delegate respondsToSelector:@selector(animationDidStart:)]) {
        id<CAAnimationDelegate> d = a.delegate;
        dispatch_async(dispatch_get_main_queue(), ^{ [d animationDidStart:a]; });
    }
}
BOOL clk_anim_done(CAAnimation *a, double t) { return a->_clkStopped || (a.speed > 0 && local(a, t) >= total(a)); }
void clk_anim_stopped(CAAnimation *a, BOOL fin) {
    if (a->_clkStopped) return;
    a->_clkStopped = YES;
    if ([a.delegate respondsToSelector:@selector(animationDidStop:finished:)]) [a.delegate animationDidStop:a finished:fin];
    CLKTxGroup *g = a->_clkGroup; a->_clkGroup = nil;
    [g done];
}
void clk_anim_apply(CAAnimation *a, double t, id (^get)(NSString *), void (^set)(NSString *, id)) { [a clkApply:t get:get set:set]; }

@implementation CAPropertyAnimation
@synthesize keyPath, additive, cumulative, valueFunction;
+ (instancetype)animationWithKeyPath:(NSString *)p { CAPropertyAnimation *a = [[self alloc] init]; a.keyPath = p; return a; }
- (void)clkPut:(id)v get:(id (^)(NSString *))get set:(void (^)(NSString *, id))set {
    if (!v || !self.keyPath) return;
    NSString *k = self.keyPath, *fn = self.valueFunction.name;
    if (fn && [k isEqualToString:@"transform"]) {   /* rotateZ -> transform.rotation.z */
        NSString *ax = [[fn substringFromIndex:fn.length - 1] lowercaseString];
        k = [fn hasPrefix:@"rotate"] ? [@"transform.rotation." stringByAppendingString:ax] : [fn hasPrefix:@"scale"] ? [@"transform.scale." stringByAppendingString:ax]
            : [@"transform.translation." stringByAppendingString:ax];
    }
    set(k, self.additive ? clk_mix(get(k), v, 1, YES) : v);
}
@end

@implementation CABasicAnimation
@synthesize fromValue, toValue, byValue;
- (double)clkFraction:(double)f elapsed:(double)e { return f; }
- (void)clkApply:(double)t get:(id (^)(NSString *))get set:(void (^)(NSString *, id))set {
    double f, e;
    if (!progress(self, t, &f, &e)) return;
    f = [self clkFraction:f elapsed:e];
    id a = self.fromValue, b = self.toValue, by = self.byValue, cur = nil;
    if (!a || (!b && !by)) cur = get(self.keyPath);
    if (a && b) {} else if (a && by) b = clk_mix(a, by, 1, YES);
    else if (by && b) a = clk_mix(b, by, -1, YES);
    else if (a) b = cur;
    else if (b) a = cur;
    else if (by) { a = cur; b = clk_mix(cur, by, 1, YES); }
    else return;
    if (a == [NSNull null]) a = nil;
    if (b == [NSNull null]) b = nil;
    if (!a && b && clk_is_color(b)) a = CFBridgingRelease(CGColorCreateCopyWithAlpha((__bridge CGColorRef)b, 0));
    if (!b && a && clk_is_color(a)) b = CFBridgingRelease(CGColorCreateCopyWithAlpha((__bridge CGColorRef)a, 0));
    [self clkPut:clk_mix(a, b, f, NO) get:get set:set];
}
@end

@implementation CASpringAnimation
@synthesize mass, stiffness, damping, initialVelocity, allowsOverdamping;
- (instancetype)init { if ((self = [super init])) { self.mass = 1; self.stiffness = 100; self.damping = 10; } return self; }
- (instancetype)initWithPerceptualDuration:(CFTimeInterval)d bounce:(CGFloat)b {
    if ((self = [self init])) { double w = 2 * M_PI / fmax(d, .01); self.stiffness = w * w; self.damping = 2 * (b >= 0 ? 1 - b : 1 / (1 + b)) * w; self.duration = self.settlingDuration; }
    return self;
}
- (CFTimeInterval)perceptualDuration { return 2 * M_PI / sqrt(self.stiffness / self.mass); }
- (CGFloat)bounce { return 1 - self.damping / (2 * sqrt(self.stiffness * self.mass)); }
- (CFTimeInterval)settlingDuration { double w = sqrt(self.stiffness / self.mass), z = self.damping / (2 * sqrt(self.stiffness * self.mass)); return fmin(10, 6.9 / fmax(.05, fmin(z, 1) * w)); }
- (double)clkFraction:(double)f elapsed:(double)t {
    double w = sqrt(self.stiffness / self.mass), z = self.damping / (2 * sqrt(self.stiffness * self.mass)), v = self.initialVelocity;
    if (z < 1) { double wd = w * sqrt(1 - z * z); return 1 - exp(-z * w * t) * (cos(wd * t) + (z * w - v) / wd * sin(wd * t)); }
    return 1 - exp(-w * t) * (1 + (w - v) * t);
}
@end

typedef struct { CGPoint *p; int n, cap; } CLKPoly;
static void poly_add(CLKPoly *y, CGPoint q) { if (y->n == y->cap) y->p = realloc(y->p, (size_t)(y->cap = y->cap * 2 + 64) * sizeof *y->p); y->p[y->n++] = q; }
typedef struct { CLKPoly y; CGPoint cur, start; void (*sub)(void *, CLKPoly *); void *ctx; } CLKFlat;
static void flat_el(void *info, const CGPathElement *e) {
    CLKFlat *f = info; CGPoint a = f->cur; const CGPoint *q = e->points;
    switch (e->type) {
    case kCGPathElementMoveToPoint: if (f->y.n > 1) f->sub(f->ctx, &f->y); f->y.n = 0; f->start = f->cur = q[0]; poly_add(&f->y, q[0]); break;
    case kCGPathElementAddLineToPoint: poly_add(&f->y, f->cur = q[0]); break;
    case kCGPathElementAddQuadCurveToPoint: for (int i = 1; i <= 16; i++) { double t = i / 16., u = 1 - t; poly_add(&f->y, CGPointMake(u * u * a.x + 2 * u * t * q[0].x + t * t * q[1].x, u * u * a.y + 2 * u * t * q[0].y + t * t * q[1].y)); } f->cur = q[1]; break;
    case kCGPathElementAddCurveToPoint: for (int i = 1; i <= 24; i++) { double t = i / 24., u = 1 - t; poly_add(&f->y, CGPointMake(u * u * u * a.x + 3 * u * u * t * q[0].x + 3 * u * t * t * q[1].x + t * t * t * q[2].x,
            u * u * u * a.y + 3 * u * u * t * q[0].y + 3 * u * t * t * q[1].y + t * t * t * q[2].y)); } f->cur = q[2]; break;
    case kCGPathElementCloseSubpath: poly_add(&f->y, f->cur = f->start); break;
    }
}
static void flatten(CGPathRef p, void (*sub)(void *, CLKPoly *), void *ctx) {
    CLKFlat f = {{0}, {0}, {0}, sub, ctx};
    CGPathApply(p, &f, flat_el);
    if (f.y.n > 1) sub(ctx, &f.y);
    free(f.y.p);
}
static void poly_all(void *ctx, CLKPoly *y) { for (int i = 0; i < y->n; i++) poly_add(ctx, y->p[i]); }

@implementation CAKeyframeAnimation { CLKPoly _poly; }
#pragma clang diagnostic ignored "-Watomic-property-with-user-defined-accessor"
@synthesize values, path, keyTimes, timingFunctions, calculationMode, tensionValues, continuityValues, biasValues, rotationMode;
- (void)dealloc { CGPathRelease(path); free(_poly.p); }
- (instancetype)init { if ((self = [super init])) self.calculationMode = kCAAnimationLinear; return self; }
- (void)setPath:(CGPathRef)p { CGPathRef c = p ? CGPathCreateCopy(p) : NULL; CGPathRelease(path); path = c; }
- (id)copyWithZone:(NSZone *)z {
    CGPathRef keep = path; path = NULL; CLKPoly y = _poly; _poly = (CLKPoly){0};
    CAKeyframeAnimation *a = [super copyWithZone:z];
    a->path = NULL; a->_poly = (CLKPoly){0}; path = keep; _poly = y; a.path = keep;
    return a;
}
- (void)clkApply:(double)t get:(id (^)(NSString *))get set:(void (^)(NSString *, id))set {
    double f, e;
    if (!progress(self, t, &f, &e)) return;
    if (path) {   /* gleichmäßig entlang des Pfads */
        if (!_poly.n) flatten(path, poly_all, &_poly);
        double len = 0, s = 0; int n = _poly.n; CGPoint *q = _poly.p;
        if (n < 1) return;
        for (int i = 1; i < n; i++) len += hypot(q[i].x - q[i - 1].x, q[i].y - q[i - 1].y);
        CGPoint r = q[n - 1];
        for (int i = 1; i < n; i++) { double d = hypot(q[i].x - q[i - 1].x, q[i].y - q[i - 1].y);
            if (s + d >= f * len) { double k = d > 0 ? (f * len - s) / d : 0; r = CGPointMake(q[i - 1].x + (q[i].x - q[i - 1].x) * k, q[i - 1].y + (q[i].y - q[i - 1].y) * k); break; } s += d; }
        [self clkPut:[NSValue valueWithBytes:&r objCType:@encode(CGPoint)] get:get set:set];
        return;
    }
    NSArray *v = self.values, *kt = self.keyTimes; NSInteger n = (NSInteger)v.count;
    if (!n) return;
    BOOL disc = [self.calculationMode isEqualToString:kCAAnimationDiscrete];
    if (n == 1) { [self clkPut:v[0] get:get set:set]; return; }
    NSInteger i; double a, b;
    if (disc) {
        for (i = n - 1; i > 0; i--) if (f >= (kt.count > (NSUInteger)i ? [kt[i] doubleValue] : (double)i / n)) break;
        [self clkPut:v[i] get:get set:set];
        return;
    }
#define KT(i) (kt.count == (NSUInteger)n ? [kt[i] doubleValue] : (double)(i) / (n - 1))
    for (i = 0; i < n - 2 && f >= KT(i + 1); i++) {}
    a = KT(i); b = KT(i + 1);
    double g = b > a ? fmin(1, fmax(0, (f - a) / (b - a))) : 1;
    if (self.timingFunctions.count > (NSUInteger)i) g = [self.timingFunctions[i] clkValue:g];
    [self clkPut:clk_mix(v[i], v[i + 1], g, NO) get:get set:set];
}
@end

@implementation CAAnimationGroup
@synthesize animations;
- (void)clkApply:(double)t get:(id (^)(NSString *))get set:(void (^)(NSString *, id))set {
    double f, e;
    if (!progress(self, t, &f, &e)) return;
    if (self.timingFunction) e = f * self.duration;
    for (CAAnimation *a in self.animations) { if (a.duration <= 0) a.duration = self.duration; [a clkApply:e get:get set:set]; }
}
@end

@implementation CATransition
@synthesize type, subtype, startProgress, endProgress, filter;
- (instancetype)init { if ((self = [super init])) { self.type = kCATransitionFade; self.endProgress = 1; } return self; }
@end

void clk_transition_blend(CATransition *tr, double t, const clk_clip *clip, clk_target *dst, clk_target *now, const clk_mat *m, CGRect b, double alpha) {
    double f = 1, e;
    if (!progress(tr, t, &f, &e)) { clk_group(dst, clip, now, NULL, alpha); return; }
    CLKPixels *o = tr->_clkSnapshot;
    if (!o) { clk_group(dst, clip, now, NULL, alpha * f); return; }
    clk_image oi = {o->px, o->w, o->h, o->w};
    double dx = 0, dy = 0; NSString *s = tr.subtype;
    if ([s isEqualToString:kCATransitionFromLeft]) dx = -1; else if ([s isEqualToString:kCATransitionFromTop]) dy = 1;
    else if ([s isEqualToString:kCATransitionFromBottom]) dy = -1; else dx = 1;
    if ([tr.type isEqualToString:kCATransitionFade]) {
        clk_blit(dst, clip, m, &oi, 0, 0, o->w, o->h, b.origin.x, b.origin.y, b.size.width, b.size.height, NULL, NULL, alpha * (1 - f), false);
        clk_group(dst, clip, now, NULL, alpha * f);
        return;
    }
    BOOL push = [tr.type isEqualToString:kCATransitionPush], reveal = [tr.type isEqualToString:kCATransitionReveal];
    double ox = push || reveal ? -dx * f * b.size.width : 0, oy = push || reveal ? -dy * f * b.size.height : 0;
    clk_target n = *now; n.ox += reveal ? 0 : (int)round(dx * (1 - f) * now->w); n.oy += reveal ? 0 : (int)round(dy * (1 - f) * now->h);
    if (reveal) clk_group(dst, clip, &n, NULL, alpha);
    clk_blit(dst, clip, m, &oi, 0, 0, o->w, o->h, b.origin.x + ox, b.origin.y + oy, b.size.width, b.size.height, NULL, NULL, alpha, false);
    if (!reveal) clk_group(dst, clip, &n, NULL, alpha);
}

@implementation CAValueFunction { NSString *_n; }
+ (instancetype)functionWithName:(NSString *)n { CAValueFunction *f = [self new]; f->_n = [n copy]; return f; }
- (NSString *)name { return _n; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
@end

#pragma mark - Pfade mischen und beschneiden

typedef struct { CGPathElementType t; CGPoint p[3]; } CLKEl;
typedef struct { CLKEl *e; int n, cap; } CLKEls;
static void el_add(void *info, const CGPathElement *e) {
    CLKEls *s = info;
    if (s->n == s->cap) s->e = realloc(s->e, (size_t)(s->cap = s->cap * 2 + 32) * sizeof *s->e);
    CLKEl *q = &s->e[s->n++]; q->t = e->type;
    int k = e->type == kCGPathElementAddCurveToPoint ? 3 : e->type == kCGPathElementAddQuadCurveToPoint ? 2 : e->type == kCGPathElementCloseSubpath ? 0 : 1;
    for (int i = 0; i < k; i++) q->p[i] = e->points[i];
}
id clk_mix_paths(id a, id b, double f) {
    CLKEls x = {0}, y = {0};
    CGPathApply((__bridge CGPathRef)a, &x, el_add); CGPathApply((__bridge CGPathRef)b, &y, el_add);
    BOOL same = x.n == y.n;
    for (int i = 0; same && i < x.n; i++) same = x.e[i].t == y.e[i].t;
    id out = f < .5 ? a : b;
    if (same) {
        CGMutablePathRef p = CGPathCreateMutable();
        for (int i = 0; i < x.n; i++) {
            CGPoint q[3]; for (int j = 0; j < 3; j++) q[j] = CGPointMake(x.e[i].p[j].x + (y.e[i].p[j].x - x.e[i].p[j].x) * f, x.e[i].p[j].y + (y.e[i].p[j].y - x.e[i].p[j].y) * f);
            switch (x.e[i].t) {
            case kCGPathElementMoveToPoint: CGPathMoveToPoint(p, NULL, q[0].x, q[0].y); break;
            case kCGPathElementAddLineToPoint: CGPathAddLineToPoint(p, NULL, q[0].x, q[0].y); break;
            case kCGPathElementAddQuadCurveToPoint: CGPathAddQuadCurveToPoint(p, NULL, q[0].x, q[0].y, q[1].x, q[1].y); break;
            case kCGPathElementAddCurveToPoint: CGPathAddCurveToPoint(p, NULL, q[0].x, q[0].y, q[1].x, q[1].y, q[2].x, q[2].y); break;
            case kCGPathElementCloseSubpath: CGPathCloseSubpath(p); break;
            }
        }
        out = CFBridgingRelease(p);
    }
    free(x.e); free(y.e);
    return out;
}
typedef struct { double from, to, pos, len; CGMutablePathRef out; } CLKTrim;
static void trim_len(void *c, CLKPoly *y) { for (int i = 1; i < y->n; i++) ((CLKTrim *)c)->len += hypot(y->p[i].x - y->p[i - 1].x, y->p[i].y - y->p[i - 1].y); }
static void trim_sub(void *c, CLKPoly *y) {
    CLKTrim *t = c; BOOL pen = NO;
    for (int i = 1; i < y->n; i++) {
        CGPoint a = y->p[i - 1], b = y->p[i]; double d = hypot(b.x - a.x, b.y - a.y), s = t->pos, e = s + d;
        t->pos = e;
        if (d <= 0 || e <= t->from || s >= t->to) { pen = NO; continue; }
        double u = fmax(0, (t->from - s) / d), v = fmin(1, (t->to - s) / d);
        if (!pen) CGPathMoveToPoint(t->out, NULL, a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u);
        CGPathAddLineToPoint(t->out, NULL, a.x + (b.x - a.x) * v, a.y + (b.y - a.y) * v);
        pen = v >= 1;
    }
}
static CGPathRef trim(CGPathRef p, double a, double b) CF_RETURNS_RETAINED;
static CGPathRef trim(CGPathRef p, double a, double b) {
    CLKTrim t = {0, 0, 0, 0, CGPathCreateMutable()};
    flatten(p, trim_len, &t); t.from = a * t.len; t.to = b * t.len; flatten(p, trim_sub, &t);
    return t.out;
}

#pragma mark - Besondere Ebenen

#define XO(T, name, Set, d) - (T)name { return _clkExtra[@#name] ?: (d); } - (void)Set:(T)v { [self clkSetExtra:v key:@#name redraw:NO]; [self clkStale]; }
#define XC(T, name, Set) - (T)name { return (__bridge T)_clkExtra[@#name]; } - (void)Set:(T)v { [self clkSetExtra:(__bridge id)v key:@#name redraw:NO]; [self clkStale]; }
#define XN(T, name, Set, conv, d) - (T)name { NSNumber *n = _clkExtra[@#name]; return n ? (T)[n conv] : (T)(d); } - (void)Set:(T)v { [self clkSetExtra:@(v) key:@#name redraw:NO]; [self clkStale]; }
#define XP(name, Set, x, y) - (CGPoint)name { CGPoint p = {x, y}; [_clkExtra[@#name] getValue:&p]; return p; } \
    - (void)Set:(CGPoint)v { [self clkSetExtra:[NSValue valueWithBytes:&v objCType:@encode(CGPoint)] key:@#name redraw:NO]; [self clkStale]; }

@implementation CAShapeLayer { CLKPixels *_shape; CGRect _shapeRect; double _shapeScale; }
- (void)clkStale { _shape = nil; }
- (instancetype)init { if ((self = [super init])) _clkExtra[@"fillColor"] = (__bridge id)CGColorGetConstantColor(kCGColorBlack); return self; }
- (CGPathRef)path { return (__bridge CGPathRef)_clkExtra[@"path"]; }
- (void)setPath:(CGPathRef)p { id c = p ? CFBridgingRelease(CGPathCreateCopy(p)) : nil; [_clkExtra setValue:c forKey:@"path"]; [self clkStale]; [self clkTouched]; }
XC(CGColorRef, fillColor, setFillColor)
XC(CGColorRef, strokeColor, setStrokeColor)
XO(NSString *, fillRule, setFillRule, kCAFillRuleNonZero)
XO(NSString *, lineCap, setLineCap, kCALineCapButt)
XO(NSString *, lineJoin, setLineJoin, kCALineJoinMiter)
XO(NSArray *, lineDashPattern, setLineDashPattern, nil)
XN(CGFloat, strokeStart, setStrokeStart, doubleValue, 0)
XN(CGFloat, strokeEnd, setStrokeEnd, doubleValue, 1)
XN(CGFloat, lineWidth, setLineWidth, doubleValue, 1)
XN(CGFloat, miterLimit, setMiterLimit, doubleValue, 10)
XN(CGFloat, lineDashPhase, setLineDashPhase, doubleValue, 0)
- (void)clkPaintContent:(const CLKProps *)p extra:(NSDictionary *)ex radii:(const float *)r mat:(const clk_mat *)m clip:(const clk_clip *)clip target:(clk_target *)t alpha:(double)alpha {
    [super clkPaintContent:p extra:ex radii:r mat:m clip:clip target:t alpha:alpha];
    NSDictionary *d = ex ?: _clkExtra; id po = d[@"path"], fc = d[@"fillColor"], sc = d[@"strokeColor"];
    if (!po || (!fc && !sc)) return;
    double s = clk_pass_scale * fmax(1, fmin(4, sqrt(fabs(m->a * m->d - m->b * m->c)) / clk_pass_scale));
    if (ex || !_shape || _shapeScale != s) {
        CGPathRef path = (__bridge CGPathRef)po; double lw = d[@"lineWidth"] ? [d[@"lineWidth"] doubleValue] : 1;
        CGRect b = CGPathGetBoundingBox(path);
        if (CGRectIsNull(b) || CGRectIsInfinite(b)) return;
        if (sc) b = CGRectInset(b, -lw * 1.5 - 1, -lw * 1.5 - 1);
        b = CGRectIntegral(b);
        CLKPixels *q = [[CLKPixels alloc] initWithWidth:(int)ceil(b.size.width * s) height:(int)ceil(b.size.height * s)];
        CGContextRef c = [q newContext];
        if (!c) return;
        CGContextTranslateCTM(c, 0, q->h); CGContextScaleCTM(c, s, -s); CGContextTranslateCTM(c, -b.origin.x, -b.origin.y);
        if (fc && CGColorGetAlpha((__bridge CGColorRef)fc) > 0) {
            CGContextSetFillColorWithColor(c, (__bridge CGColorRef)fc); CGContextAddPath(c, path);
            if ([self.fillRule isEqualToString:kCAFillRuleEvenOdd]) CGContextEOFillPath(c); else CGContextFillPath(c);
        }
        double a = d[@"strokeStart"] ? [d[@"strokeStart"] doubleValue] : 0, e = d[@"strokeEnd"] ? [d[@"strokeEnd"] doubleValue] : 1;
        if (sc && lw > 0 && e > a) {
            CGPathRef sp = a > 0 || e < 1 ? trim(path, a, e) : CGPathRetain(path);
            CGContextSetStrokeColorWithColor(c, (__bridge CGColorRef)sc); CGContextSetLineWidth(c, lw);
            NSString *cap = self.lineCap, *join = self.lineJoin;
            CGContextSetLineCap(c, [cap isEqualToString:kCALineCapRound] ? kCGLineCapRound : [cap isEqualToString:kCALineCapSquare] ? kCGLineCapSquare : kCGLineCapButt);
            CGContextSetLineJoin(c, [join isEqualToString:kCALineJoinRound] ? kCGLineJoinRound : [join isEqualToString:kCALineJoinBevel] ? kCGLineJoinBevel : kCGLineJoinMiter);
            CGContextSetMiterLimit(c, self.miterLimit);
            NSArray *dash = self.lineDashPattern; CGFloat dd[16]; size_t dn = MIN(dash.count, 16);
            for (size_t i = 0; i < dn; i++) dd[i] = [dash[i] doubleValue];
            if (dn) CGContextSetLineDash(c, self.lineDashPhase, dd, dn);
            CGContextAddPath(c, sp); CGContextStrokePath(c); CGPathRelease(sp);
        }
        CGContextFlush(c); CGContextRelease(c);
        _shape = q; _shapeRect = b; _shapeScale = s;
    }
    clk_image im = {_shape->px, _shape->w, _shape->h, _shape->w};
    clk_blit(t, clip, m, &im, 0, 0, im.w, im.h, _shapeRect.origin.x, _shapeRect.origin.y, im.w / _shapeScale, im.h / _shapeScale, NULL, NULL, alpha, false);
    if (ex) _shape = nil;
}
@end

@implementation CAGradientLayer { CLKPixels *_grad; }
- (void)clkStale { _grad = nil; }
XO(NSArray *, colors, setColors, nil)
XO(NSArray *, locations, setLocations, nil)
XO(NSString *, type, setType, kCAGradientLayerAxial)
XP(startPoint, setStartPoint, .5, 0)
XP(endPoint, setEndPoint, .5, 1)
- (void)clkPaintContent:(const CLKProps *)p extra:(NSDictionary *)ex radii:(const float *)r mat:(const clk_mat *)m clip:(const clk_clip *)clip target:(clk_target *)t alpha:(double)alpha {
    [super clkPaintContent:p extra:ex radii:r mat:m clip:clip target:t alpha:alpha];
    NSDictionary *d = ex ?: _clkExtra; NSArray *cs = d[@"colors"], *ls = d[@"locations"]; int n = (int)MIN(cs.count, 64);
    CGRect b = p->bounds;
    int w = (int)ceil(b.size.width * clk_pass_scale), h = (int)ceil(b.size.height * clk_pass_scale);
    if (!n || w < 1 || h < 1) return;
    if (ex || !_grad || _grad->w != w || _grad->h != h) {
        double st[64], c[256]; CGPoint a = {.5, 0}, e = {.5, 1};
        [d[@"startPoint"] getValue:&a]; [d[@"endPoint"] getValue:&e];
        for (int i = 0; i < n; i++) { st[i] = ls.count == cs.count ? [ls[i] doubleValue] : n > 1 ? (double)i / (n - 1) : 0; clk_color(cs[i], c + 4 * i); }
        NSString *ty = self.type;
        _grad = [[CLKPixels alloc] initWithWidth:w height:h];
        if (!_grad) return;
        clk_gradient(_grad->px, w, h, w, [ty isEqualToString:kCAGradientLayerRadial] ? 1 : [ty isEqualToString:kCAGradientLayerConic] ? 2 : 0, n, st, c, a.x, a.y, e.x, e.y);
    }
    clk_image im = {_grad->px, w, h, w};
    clk_blit(t, clip, m, &im, 0, 0, w, h, b.origin.x, b.origin.y, b.size.width, b.size.height, r, NULL, alpha, false);
    if (ex) _grad = nil;
}
@end

@implementation CATextLayer
- (void)clkStale { [self setNeedsDisplay]; }
- (instancetype)init { if ((self = [super init])) { _clkExtra[@"foregroundColor"] = (__bridge id)CGColorGetConstantColor(kCGColorWhite); _clkExtra[@"needsDisplayOnBoundsChange"] = @YES; } return self; }
XO(id, string, setString, nil)
XC(CFTypeRef, font, setFont)
XC(CGColorRef, foregroundColor, setForegroundColor)
XN(CGFloat, fontSize, setFontSize, doubleValue, 36)
XN(BOOL, wrapped, setWrapped, boolValue, NO)
XN(BOOL, allowsFontSubpixelQuantization, setAllowsFontSubpixelQuantization, boolValue, NO)
XO(NSString *, truncationMode, setTruncationMode, kCATruncationNone)
XO(NSString *, alignmentMode, setAlignmentMode, kCAAlignmentNatural)
- (BOOL)isWrapped { return [_clkExtra[@"wrapped"] boolValue]; }
- (void)drawInContext:(CGContextRef)c {
    id s = self.string; CGRect b = self.bounds;
    if (!s) return;
    if ([s isKindOfClass:[NSString class]]) {
        id f = _clkExtra[@"font"]; CTFontRef ct;
        if ([f isKindOfClass:[NSString class]]) ct = CTFontCreateWithName((__bridge CFStringRef)f, self.fontSize, NULL);
        else { NSString *n = f && [f respondsToSelector:@selector(fontName)] ? [f performSelector:@selector(fontName)] : @"Helvetica"; ct = CTFontCreateWithName((__bridge CFStringRef)n, self.fontSize, NULL); }
        s = [[NSAttributedString alloc] initWithString:s attributes:@{(id)kCTFontAttributeName: (__bridge id)ct, (id)kCTForegroundColorAttributeName: (__bridge id)self.foregroundColor}];
        CFRelease(ct);
    }
    NSMutableArray *lines = [NSMutableArray array];
    if (self.wrapped) {
        CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
        CGPathRef p = CGPathCreateWithRect(CGRectMake(0, 0, b.size.width, 1e5), NULL); CTFrameRef fr = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), p, NULL);
        for (id l in (__bridge NSArray *)CTFrameGetLines(fr)) [lines addObject:l];
        CFRelease(fr); CGPathRelease(p); CFRelease(fs);
    } else for (NSAttributedString *part in @[s]) [lines addObject:CFBridgingRelease(CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)part))];
    CGFloat y = b.origin.y; NSString *al = self.alignmentMode;
    CGContextSetTextMatrix(c, CGAffineTransformMakeScale(1, -1));
    for (id l in lines) {
        CGFloat as, de, le; double w = CTLineGetTypographicBounds((__bridge CTLineRef)l, &as, &de, &le);
        CGFloat x = [al isEqualToString:kCAAlignmentCenter] ? (b.size.width - w) / 2 : [al isEqualToString:kCAAlignmentRight] ? b.size.width - w : 0;
        CGContextSetTextPosition(c, b.origin.x + x, y + as);
        CTLineDraw((__bridge CTLineRef)l, c);
        y += as + de + le;
    }
}
@end

@implementation CAReplicatorLayer
- (void)clkStale {}
XN(NSInteger, instanceCount, setInstanceCount, integerValue, 1)
XN(BOOL, preservesDepth, setPreservesDepth, boolValue, NO)
XN(CFTimeInterval, instanceDelay, setInstanceDelay, doubleValue, 0)
XN(float, instanceRedOffset, setInstanceRedOffset, floatValue, 0)
XN(float, instanceGreenOffset, setInstanceGreenOffset, floatValue, 0)
XN(float, instanceBlueOffset, setInstanceBlueOffset, floatValue, 0)
XN(float, instanceAlphaOffset, setInstanceAlphaOffset, floatValue, 0)
XC(CGColorRef, instanceColor, setInstanceColor)
- (CATransform3D)instanceTransform { CATransform3D t = CATransform3DIdentity; [_clkExtra[@"instanceTransform"] getValue:&t]; return t; }
- (void)setInstanceTransform:(CATransform3D)t { [self clkSetExtra:[NSValue valueWithBytes:&t objCType:@encode(CATransform3D)] key:@"instanceTransform" redraw:NO]; }
@end

@implementation CAScrollLayer
- (void)clkStale {}
XO(NSString *, scrollMode, setScrollMode, kCAScrollBoth)
- (void)scrollToPoint:(CGPoint)p { CGRect b = self.bounds; b.origin = p; self.bounds = b; }
- (void)scrollToRect:(CGRect)r { [self scrollToPoint:r.origin]; }
@end
@implementation CATransformLayer @end
@implementation CATiledLayer
- (void)clkStale {}
+ (CFTimeInterval)fadeDuration { return 0.25; }
XN(size_t, levelsOfDetail, setLevelsOfDetail, unsignedLongValue, 1)
XN(size_t, levelsOfDetailBias, setLevelsOfDetailBias, unsignedLongValue, 0)
- (CGSize)tileSize { return CGSizeMake(256, 256); }
- (void)setTileSize:(CGSize)s {}
@end
@implementation CAEmitterLayer
- (void)clkStale {}
XO(NSArray *, emitterCells, setEmitterCells, nil)
@dynamic birthRate, lifetime, emitterPosition, emitterZPosition, emitterSize, emitterDepth, emitterShape, emitterMode, renderMode, preservesDepth, velocity, scale, spin, seed;
@end
@implementation CAEmitterCell { NSMutableDictionary *_v; }
@dynamic name, enabled, birthRate, lifetime, lifetimeRange, emissionLatitude, emissionLongitude, emissionRange, velocity, velocityRange, xAcceleration, yAcceleration, zAcceleration, scale, scaleRange,
    scaleSpeed, spin, spinRange, color, redRange, greenRange, blueRange, alphaRange, redSpeed, greenSpeed, blueSpeed, alphaSpeed, contents, contentsRect, contentsScale, minificationFilter,
    magnificationFilter, minificationFilterBias, emitterCells, style, beginTime, duration, speed, timeOffset, repeatCount, repeatDuration, autoreverses, fillMode;
+ (instancetype)emitterCell { return [self new]; }
+ (id)defaultValueForKey:(NSString *)k { return nil; }
- (BOOL)shouldArchiveValueForKey:(NSString *)k { return NO; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (id)valueForUndefinedKey:(NSString *)k { return _v[k]; }
- (void)setValue:(id)v forUndefinedKey:(NSString *)k { if (!_v) _v = [NSMutableDictionary dictionary]; [_v setValue:v forKey:k]; }
/* Teilchen werden nicht gemalt: Setter schlucken, Getter liefern 0 */
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { NSString *n = NSStringFromSelector(s); return [NSMethodSignature signatureWithObjCTypes:[n hasSuffix:@":"] ? "v@:@" : "@@:"]; }
- (void)forwardInvocation:(NSInvocation *)i { if (![NSStringFromSelector(i.selector) hasSuffix:@":"]) { void *z = NULL; [i setReturnValue:&z]; } }
@end

/* Darlings AppKit bindet diese beiden; ebenengestützte Ansichten kommen in iOS-Prozessen nicht vor */
@interface CALayerContext : NSObject @end
@implementation CALayerContext
- (instancetype)initWithFrame:(CGRect)f { return [super init]; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [NSMethodSignature signatureWithObjCTypes:"v@:"]; }
- (void)forwardInvocation:(NSInvocation *)i {}
@end
/* verlangt Darlings X11-Backend beim Laden */
@interface CAWindowOpenGLContext : NSObject @end
@implementation CAWindowOpenGLContext @end
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation CAOpenGLLayer @end
#pragma clang diagnostic pop

#pragma mark - CADisplayLink

extern NSMutableArray *clk_links;
@implementation CADisplayLink { id _t; SEL _s; double _next, _ts; BOOL _dead; }
@synthesize paused = _paused, preferredFramesPerSecond = _fps, preferredFrameRateRange = _range, frameInterval = _interval;
+ (CADisplayLink *)displayLinkWithTarget:(id)t selector:(SEL)s { CADisplayLink *l = [self new]; l->_t = t; l->_s = s; l->_interval = 1; return l; }
- (void)addToRunLoop:(NSRunLoop *)r forMode:(NSRunLoopMode)m { if (!clk_links) clk_links = [NSMutableArray array]; if (![clk_links containsObject:self]) [clk_links addObject:self]; clk_start_ticking(); }
- (void)removeFromRunLoop:(NSRunLoop *)r forMode:(NSRunLoopMode)m { [clk_links removeObjectIdenticalTo:self]; }
- (void)invalidate { _dead = YES; _t = nil; [clk_links removeObjectIdenticalTo:self]; }
- (void)setPaused:(BOOL)p { _paused = p; if (!p) clk_start_ticking(); }
- (CFTimeInterval)timestamp { return _ts; }
- (CFTimeInterval)duration { return 1 / 60.; }
- (CFTimeInterval)targetTimestamp { return _ts + [self clkStep]; }
- (double)clkStep { double f = _fps > 0 ? _fps : _range.preferred > 0 ? _range.preferred : _range.maximum > 0 ? _range.maximum : 60; return fmax(1, _interval) / fmin(60, f); }
- (void)clkFire:(double)now {
    if (_paused || _dead || now < _next - 0.004) return;
    _ts = now; _next = fmax(now, _next + [self clkStep]);
    ((void (*)(id, SEL, id))[_t methodForSelector:_s])(_t, _s, self);
}
@end
BOOL clk_fire_links(double now) {
    BOOL any = NO;
    for (CADisplayLink *l in [clk_links copy]) if (!l.paused) { any = YES; [l clkFire:now]; }
    return any;
}

#pragma mark - CATransform3D

const CATransform3D CATransform3DIdentity = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1};
bool CATransform3DEqualToTransform(CATransform3D a, CATransform3D b) { const CGFloat *x = &a.m11, *y = &b.m11; for (int i = 0; i < 16; i++) if (x[i] != y[i]) return false; return true; }
bool CATransform3DIsIdentity(CATransform3D t) { return CATransform3DEqualToTransform(t, CATransform3DIdentity); }
CATransform3D CATransform3DMakeTranslation(CGFloat x, CGFloat y, CGFloat z) { CATransform3D t = CATransform3DIdentity; t.m41 = x; t.m42 = y; t.m43 = z; return t; }
CATransform3D CATransform3DMakeScale(CGFloat x, CGFloat y, CGFloat z) { CATransform3D t = CATransform3DIdentity; t.m11 = x; t.m22 = y; t.m33 = z; return t; }
CATransform3D CATransform3DMakeRotation(CGFloat a, CGFloat x, CGFloat y, CGFloat z) {
    double l = sqrt(x * x + y * y + z * z); CATransform3D t = CATransform3DIdentity;
    if (l <= 0) return t;
    x /= l; y /= l; z /= l;
    double c = cos(a), s = sin(a), k = 1 - c;
    t.m11 = c + x * x * k;     t.m12 = x * y * k + z * s; t.m13 = x * z * k - y * s;
    t.m21 = y * x * k - z * s; t.m22 = c + y * y * k;     t.m23 = y * z * k + x * s;
    t.m31 = z * x * k + y * s; t.m32 = z * y * k - x * s; t.m33 = c + z * z * k;
    return t;
}
CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b) {
    CATransform3D r; const CGFloat *x = &a.m11, *y = &b.m11; CGFloat *o = &r.m11;
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) o[i * 4 + j] = x[i * 4] * y[j] + x[i * 4 + 1] * y[4 + j] + x[i * 4 + 2] * y[8 + j] + x[i * 4 + 3] * y[12 + j];
    return r;
}
CATransform3D CATransform3DTranslate(CATransform3D t, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeTranslation(x, y, z), t); }
CATransform3D CATransform3DScale(CATransform3D t, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeScale(x, y, z), t); }
CATransform3D CATransform3DRotate(CATransform3D t, CGFloat a, CGFloat x, CGFloat y, CGFloat z) { return CATransform3DConcat(CATransform3DMakeRotation(a, x, y, z), t); }
CATransform3D CATransform3DInvert(CATransform3D t) {
    double m[4][8]; const CGFloat *x = &t.m11;
    for (int i = 0; i < 4; i++) for (int j = 0; j < 8; j++) m[i][j] = j < 4 ? x[i * 4 + j] : j - 4 == i;
    for (int i = 0; i < 4; i++) {
        int p = i; for (int k = i + 1; k < 4; k++) if (fabs(m[k][i]) > fabs(m[p][i])) p = k;
        if (fabs(m[p][i]) < 1e-12) return t;
        for (int j = 0; j < 8; j++) { double s = m[i][j]; m[i][j] = m[p][j]; m[p][j] = s; }
        double d = m[i][i]; for (int j = 0; j < 8; j++) m[i][j] /= d;
        for (int k = 0; k < 4; k++) if (k != i) { double f = m[k][i]; for (int j = 0; j < 8; j++) m[k][j] -= f * m[i][j]; }
    }
    CATransform3D r; CGFloat *o = &r.m11; for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) o[i * 4 + j] = m[i][j + 4];
    return r;
}
CATransform3D CATransform3DMakeAffineTransform(CGAffineTransform a) { CATransform3D t = CATransform3DIdentity; t.m11 = a.a; t.m12 = a.b; t.m21 = a.c; t.m22 = a.d; t.m41 = a.tx; t.m42 = a.ty; return t; }
bool CATransform3DIsAffine(CATransform3D t) { return !t.m13 && !t.m14 && !t.m23 && !t.m24 && !t.m31 && !t.m32 && !t.m34 && !t.m43 && t.m33 == 1 && t.m44 == 1; }
CGAffineTransform CATransform3DGetAffineTransform(CATransform3D t) { return (CGAffineTransform){t.m11, t.m12, t.m21, t.m22, t.m41, t.m42}; }
@implementation NSValue (CATransform3DAdditions)
+ (NSValue *)valueWithCATransform3D:(CATransform3D)t { return [self valueWithBytes:&t objCType:@encode(CATransform3D)]; }
- (CATransform3D)CATransform3DValue { CATransform3D t; [self getValue:&t]; return t; }
@end

#pragma mark - Konstanten

const CAFrameRateRange CAFrameRateRangeDefault = {0, 0, 0};
CAFrameRateRange CAFrameRateRangeMake(float a, float b, float c) { return (CAFrameRateRange){a, b, c}; }
bool CAFrameRateRangeIsEqualToRange(CAFrameRateRange a, CAFrameRateRange b) { return a.minimum == b.minimum && a.maximum == b.maximum && a.preferred == b.preferred; }
#define K(name, val) NSString *const name = @val;
K(kCAGravityCenter, "center") K(kCAGravityTop, "top") K(kCAGravityBottom, "bottom") K(kCAGravityLeft, "left") K(kCAGravityRight, "right")
K(kCAGravityTopLeft, "topLeft") K(kCAGravityTopRight, "topRight") K(kCAGravityBottomLeft, "bottomLeft") K(kCAGravityBottomRight, "bottomRight")
K(kCAGravityResize, "resize") K(kCAGravityResizeAspect, "resizeAspect") K(kCAGravityResizeAspectFill, "resizeAspectFill")
K(kCAFilterNearest, "nearest") K(kCAFilterLinear, "linear") K(kCAFilterTrilinear, "trilinear") K(kCAOnOrderIn, "onOrderIn") K(kCAOnOrderOut, "onOrderOut")
K(kCATransition, "transition") K(kCAContentsFormatRGBA8Uint, "RGBA8") K(kCAContentsFormatRGBA16Float, "RGBAh") K(kCAContentsFormatGray8Uint, "Gray8")
K(kCACornerCurveCircular, "circular") K(kCACornerCurveContinuous, "continuous")
K(kCAFillModeForwards, "forwards") K(kCAFillModeBackwards, "backwards") K(kCAFillModeBoth, "both") K(kCAFillModeRemoved, "removed")
K(kCAMediaTimingFunctionLinear, "linear") K(kCAMediaTimingFunctionEaseIn, "easeIn") K(kCAMediaTimingFunctionEaseOut, "easeOut")
K(kCAMediaTimingFunctionEaseInEaseOut, "easeInEaseOut") K(kCAMediaTimingFunctionDefault, "default")
K(kCAAnimationLinear, "linear") K(kCAAnimationDiscrete, "discrete") K(kCAAnimationPaced, "paced") K(kCAAnimationCubic, "cubic") K(kCAAnimationCubicPaced, "cubicPaced")
K(kCAAnimationRotateAuto, "auto") K(kCAAnimationRotateAutoReverse, "autoReverse")
K(kCATransitionFade, "fade") K(kCATransitionMoveIn, "moveIn") K(kCATransitionPush, "push") K(kCATransitionReveal, "reveal")
K(kCATransitionFromRight, "fromRight") K(kCATransitionFromLeft, "fromLeft") K(kCATransitionFromTop, "fromTop") K(kCATransitionFromBottom, "fromBottom")
K(kCATransactionAnimationDuration, "animationDuration") K(kCATransactionDisableActions, "disableActions")
K(kCATransactionAnimationTimingFunction, "animationTimingFunction") K(kCATransactionCompletionBlock, "completionBlock")
K(kCAFillRuleNonZero, "non-zero") K(kCAFillRuleEvenOdd, "even-odd") K(kCALineJoinMiter, "miter") K(kCALineJoinRound, "round") K(kCALineJoinBevel, "bevel")
K(kCALineCapButt, "butt") K(kCALineCapRound, "round") K(kCALineCapSquare, "square")
K(kCAGradientLayerAxial, "axial") K(kCAGradientLayerRadial, "radial") K(kCAGradientLayerConic, "conic")
K(kCATruncationNone, "none") K(kCATruncationStart, "start") K(kCATruncationEnd, "end") K(kCATruncationMiddle, "middle")
K(kCAAlignmentNatural, "natural") K(kCAAlignmentLeft, "left") K(kCAAlignmentRight, "right") K(kCAAlignmentCenter, "center") K(kCAAlignmentJustified, "justified")
K(kCAScrollNone, "none") K(kCAScrollVertically, "vertically") K(kCAScrollHorizontally, "horizontally") K(kCAScrollBoth, "both")
K(kCAValueFunctionRotateX, "rotateX") K(kCAValueFunctionRotateY, "rotateY") K(kCAValueFunctionRotateZ, "rotateZ") K(kCAValueFunctionScale, "scale")
K(kCAValueFunctionScaleX, "scaleX") K(kCAValueFunctionScaleY, "scaleY") K(kCAValueFunctionScaleZ, "scaleZ") K(kCAValueFunctionTranslate, "translate")
K(kCAValueFunctionTranslateX, "translateX") K(kCAValueFunctionTranslateY, "translateY") K(kCAValueFunctionTranslateZ, "translateZ")
K(kCAEmitterLayerPoint, "point") K(kCAEmitterLayerLine, "line") K(kCAEmitterLayerRectangle, "rectangle") K(kCAEmitterLayerCuboid, "cuboid") K(kCAEmitterLayerCircle, "circle")
K(kCAEmitterLayerSphere, "sphere") K(kCAEmitterLayerPoints, "points") K(kCAEmitterLayerOutline, "outline") K(kCAEmitterLayerSurface, "surface") K(kCAEmitterLayerVolume, "volume")
K(kCAEmitterLayerUnordered, "unordered") K(kCAEmitterLayerOldestFirst, "oldestFirst") K(kCAEmitterLayerOldestLast, "oldestLast") K(kCAEmitterLayerBackToFront, "backToFront") K(kCAEmitterLayerAdditive, "additive")
