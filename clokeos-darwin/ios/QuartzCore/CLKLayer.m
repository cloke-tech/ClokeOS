/* CALayer, CATransaction und der Bildtakt für iOS-Apps. Darlings QuartzCore braucht OpenGL und kennt kaum Eigenschaften; UIKit lebt aber
 * ganz von Core Animation. Hier hält jede Ebene ihre Werte in CLKProps; beim Malen werden laufende Animationen darauf angewendet und das
 * Ergebnis mit clkdraw.c in den Fensterpuffer gemischt (Software). Ein Takt (60 Hz, nur solange etwas läuft oder sich etwas geändert hat)
 * ruft Display Links, Layout, Zeichnen und das Malen auf. */
#import "CLKLayer.h"
#import "CLKAnimation.h"
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#include <math.h>
#include <mach/mach_time.h>

int clk_frames, clk_live_animations;

double CACurrentMediaTime(void) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9;
}

#pragma mark - Pixel

@implementation CLKPixels
- (instancetype)initWithWidth:(int)width height:(int)height {
    if ((self = [super init])) {
        w = width; h = height;
        if (w < 1 || h < 1 || w > 16384 || h > 16384 || !(px = calloc((size_t)w * h, 4))) return nil;
    }
    return self;
}
- (void)dealloc { free(px); }
- (CGContextRef)newContext {
    static CGColorSpaceRef cs;
    if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    return CGBitmapContextCreate(px, w, h, 8, (size_t)w * 4, cs, kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
}
@end

CLKPixels *clk_image_pixels(id image) {
    if (!image) return nil;
    static char key;
    CLKPixels *p = objc_getAssociatedObject(image, &key);
    if (p) return p;
    CGImageRef im = (__bridge CGImageRef)image;
    size_t w = CGImageGetWidth(im), h = CGImageGetHeight(im);
    p = [[CLKPixels alloc] initWithWidth:(int)w height:(int)h];
    if (!p) return nil;
    CGContextRef c = [p newContext];
    if (c) { CGContextDrawImage(c, CGRectMake(0, 0, w, h), im); CGContextFlush(c); CGContextRelease(c); }
    objc_setAssociatedObject(image, &key, p, OBJC_ASSOCIATION_RETAIN);
    return p;
}

void clk_color(id color, double o[4]) {
    o[0] = o[1] = o[2] = o[3] = 0;
    if (!color) return;
    CGColorRef c = (__bridge CGColorRef)color;
    const CGFloat *k = CGColorGetComponents(c);
    size_t n = CGColorGetNumberOfComponents(c);
    if (!k) return;
    if (n >= 5) { for (int i = 0; i < 3; i++) o[i] = (1 - k[i]) * (1 - k[3]); o[3] = k[4]; }
    else if (n == 4) for (int i = 0; i < 4; i++) o[i] = k[i];
    else if (n == 3) { for (int i = 0; i < 3; i++) o[i] = k[i]; o[3] = 1; }
    else if (n >= 1) { o[0] = o[1] = o[2] = k[0]; o[3] = n == 2 ? k[1] : 1; }
}

#pragma mark - Takt

static BOOL g_dirty, g_pendingTree;
static void (*g_handler)(double);
static CFRunLoopTimerRef g_timer;
static NSHashTable *g_animated;      /* Ebenen mit laufenden Animationen */
NSMutableArray *clk_links;           /* CADisplayLink */

static void tick(CFRunLoopTimerRef t, void *info);
static void start_timer(void) {
    if (g_timer) return;
    g_timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent(), 1 / 60.0, 0, 0, tick, NULL);
    CFRunLoopRef rl = CFRunLoopGetMain();
    CFRunLoopAddTimer(rl, g_timer, kCFRunLoopCommonModes);
    CFRunLoopAddTimer(rl, g_timer, CFSTR("UITrackingRunLoopMode"));
    CFRunLoopAddTimer(rl, g_timer, CFSTR("NSEventTrackingRunLoopMode"));
    CFRunLoopAddTimer(rl, g_timer, CFSTR("NSModalPanelRunLoopMode"));
    if (![NSThread isMainThread]) CFRunLoopWakeUp(rl);
}
void clk_set_dirty(void) { g_dirty = YES; start_timer(); }
void clk_start_ticking(void) { start_timer(); }
void clk_set_frame_handler(void (*fn)(double)) { g_handler = fn; clk_set_dirty(); }

static void finish_animations(double now) {
    if (!g_animated.count) return;
    for (CALayer *l in g_animated.allObjects) {
        for (NSString *k in [l->_clkAnimOrder copy]) {
            CAAnimation *a = l->_clkAnims[k];
            if (!a || !clk_anim_done(a, clk_layer_time(l, now))) continue;
            if (a.removedOnCompletion) [l clkRemoveAnimation:k finished:YES];
            else clk_anim_stopped(a, YES);
        }
    }
}
static void frame(double now) {
    [CATransaction flush];
    if (g_handler && (g_dirty || clk_live_animations)) {
        g_dirty = NO;
        clk_frames++;
        g_handler(now);
    }
}
static void tick(CFRunLoopTimerRef t, void *info) {
    @autoreleasepool {
        double now = CACurrentMediaTime();
        finish_animations(now);
        BOOL links = clk_fire_links(now);
        frame(now);
        clk_live_animations = 0;
        for (CALayer *l in g_animated) for (NSString *k in l->_clkAnims) if (!clk_anim_done(l->_clkAnims[k], clk_layer_time(l, now))) clk_live_animations++;
        if (!links && !g_dirty && !clk_live_animations && g_timer) {
            CFRunLoopTimerInvalidate(g_timer); CFRelease(g_timer); g_timer = NULL;
        }
    }
}
void clk_flush(void) { frame(CACurrentMediaTime()); }

#pragma mark - Werte über Schlüssel

static NSValue *box(const void *v, const char *t) { return [NSValue valueWithBytes:v objCType:t]; }
static BOOL unbox(id v, void *out, size_t n) {
    if (![v isKindOfClass:[NSValue class]]) return NO;
    NSUInteger s = 0;
    NSGetSizeAndAlignment([v objCType], &s, NULL);
    if (s != n) return NO;
    [v getValue:out];
    return YES;
}

/* bekannte Eigenschaften in CLKProps; NO: liegt in _clkExtra */
static BOOL prop_get(const CLKProps *p, NSString *k, id *out) {
#define N(x) if ([k isEqualToString:@#x]) { *out = @(p->x); return YES; }
#define S(x) if ([k isEqualToString:@#x]) { *out = box(&p->x, @encode(__typeof__(p->x))); return YES; }
#define O(x) if ([k isEqualToString:@#x]) { *out = p->x; return YES; }
    S(position) S(bounds) N(opacity) S(transform) O(backgroundColor) N(hidden) S(anchorPoint) N(cornerRadius) O(contents) N(zPosition)
    S(sublayerTransform) N(borderWidth) O(borderColor) N(shadowOpacity) N(shadowRadius) S(shadowOffset) O(shadowColor) O(shadowPath)
    S(contentsRect) S(contentsCenter) N(anchorPointZ) N(masksToBounds) N(doubleSided) N(geometryFlipped)
#undef N
#undef S
#undef O
    return NO;
}
static BOOL prop_set(CLKProps *p, NSString *k, id v) {
#define N(x) if ([k isEqualToString:@#x]) { p->x = [v doubleValue]; return YES; }
#define B(x) if ([k isEqualToString:@#x]) { p->x = [v boolValue]; return YES; }
#define S(x) if ([k isEqualToString:@#x]) { __typeof__(p->x) t; if (unbox(v, &t, sizeof t)) p->x = t; return YES; }
#define O(x) if ([k isEqualToString:@#x]) { p->x = v == [NSNull null] ? nil : v; return YES; }
    S(position) S(bounds) N(opacity) S(transform) O(backgroundColor) B(hidden) S(anchorPoint) N(cornerRadius) O(contents) N(zPosition)
    S(sublayerTransform) N(borderWidth) O(borderColor) N(shadowOpacity) N(shadowRadius) S(shadowOffset) O(shadowColor) O(shadowPath)
    S(contentsRect) S(contentsCenter) N(anchorPointZ) B(masksToBounds) B(doubleSided) B(geometryFlipped)
#undef N
#undef B
#undef S
#undef O
    return NO;
}

/* Teilpfade: position.x, bounds.size.width, transform.rotation.z … */
typedef struct { double s[3], r[3], t[3], m34; } CLKDecomp;
static CLKDecomp decompose(CATransform3D m) {
    CLKDecomp d;
    double r[3][3] = {{m.m11, m.m12, m.m13}, {m.m21, m.m22, m.m23}, {m.m31, m.m32, m.m33}};
    for (int i = 0; i < 3; i++) {
        d.s[i] = sqrt(r[i][0] * r[i][0] + r[i][1] * r[i][1] + r[i][2] * r[i][2]);
        for (int j = 0; j < 3; j++) r[i][j] = d.s[i] > 1e-12 ? r[i][j] / d.s[i] : i == j;
    }
    double det = r[0][0] * (r[1][1] * r[2][2] - r[1][2] * r[2][1]) - r[0][1] * (r[1][0] * r[2][2] - r[1][2] * r[2][0]) +
                 r[0][2] * (r[1][0] * r[2][1] - r[1][1] * r[2][0]);
    if (det < 0) { d.s[0] = -d.s[0]; for (int j = 0; j < 3; j++) r[0][j] = -r[0][j]; }
    d.r[0] = atan2(r[1][2], r[2][2]); d.r[1] = atan2(-r[0][2], hypot(r[1][2], r[2][2])); d.r[2] = atan2(r[0][1], r[0][0]);
    d.t[0] = m.m41; d.t[1] = m.m42; d.t[2] = m.m43; d.m34 = m.m34;
    return d;
}
static CATransform3D recompose(CLKDecomp d) {
    CATransform3D m = CATransform3DMakeScale(d.s[0], d.s[1], d.s[2]);
    if (d.r[0]) m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[0], 1, 0, 0));
    if (d.r[1]) m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[1], 0, 1, 0));
    if (d.r[2]) m = CATransform3DConcat(m, CATransform3DMakeRotation(d.r[2], 0, 0, 1));
    m.m41 = d.t[0]; m.m42 = d.t[1]; m.m43 = d.t[2];
    if (d.m34) { CATransform3D p = CATransform3DIdentity; p.m34 = d.m34; m = CATransform3DConcat(m, p); }
    return m;
}
static int axis(NSString *s) { return [s hasSuffix:@".x"] ? 0 : [s hasSuffix:@".y"] ? 1 : [s hasSuffix:@".z"] ? 2 : -1; }

static double *field(NSString *sub, CGPoint *p, CGRect *r, CGSize *z) {
    if (p) return [sub isEqualToString:@"x"] ? &p->x : [sub isEqualToString:@"y"] ? &p->y : NULL;
    if (z) return [sub isEqualToString:@"width"] ? &z->width : [sub isEqualToString:@"height"] ? &z->height : NULL;
    if ([sub isEqualToString:@"origin.x"]) return &r->origin.x;
    if ([sub isEqualToString:@"origin.y"]) return &r->origin.y;
    if ([sub isEqualToString:@"size.width"]) return &r->size.width;
    if ([sub isEqualToString:@"size.height"]) return &r->size.height;
    return NULL;
}
static id path_get(CLKProps *p, NSDictionary *extra, NSString *path) {
    NSRange dot = [path rangeOfString:@"."];
    NSString *k = dot.length ? [path substringToIndex:dot.location] : path;
    id v = nil;
    if (!prop_get(p, k, &v)) v = extra[k];
    if (!dot.length) return v;
    NSString *sub = [path substringFromIndex:dot.location + 1];
    CGPoint pt; CGRect r; CGSize z; CATransform3D m; double *f = NULL;
    if ([sub hasPrefix:@"rotation"] || [sub hasPrefix:@"scale"] || [sub hasPrefix:@"translation"]) {
        if (!unbox(v, &m, sizeof m)) return nil;
        CLKDecomp d = decompose(m); int a = axis(sub);
        if ([sub hasPrefix:@"rotation"]) return @(d.r[a < 0 ? 2 : a]);
        if ([sub hasPrefix:@"scale"]) return @(a < 0 ? (d.s[0] + d.s[1] + d.s[2]) / 3 : d.s[a]);
        if (a >= 0) return @(d.t[a]);
        z = CGSizeMake(d.t[0], d.t[1]);
        return box(&z, @encode(CGSize));
    }
    if ([sub isEqualToString:@"size"] && unbox(v, &r, sizeof r)) return box(&r.size, @encode(CGSize));
    if ([sub isEqualToString:@"origin"] && unbox(v, &r, sizeof r)) return box(&r.origin, @encode(CGPoint));
    if (unbox(v, &r, sizeof r)) f = field(sub, NULL, &r, NULL);
    else if ([k hasSuffix:@"Offset"] && unbox(v, &z, sizeof z)) f = field(sub, NULL, NULL, &z);
    else if (unbox(v, &pt, sizeof pt)) f = field(sub, &pt, NULL, NULL);
    return f ? @(*f) : nil;
}
static void path_set(CLKProps *p, NSMutableDictionary *extra, NSString *path, id v) {
    NSRange dot = [path rangeOfString:@"."];
    if (!dot.length) {
        if (!prop_set(p, path, v)) { if (v) extra[path] = v; else [extra removeObjectForKey:path]; }
        return;
    }
    NSString *k = [path substringToIndex:dot.location], *sub = [path substringFromIndex:dot.location + 1];
    id old = path_get(p, extra, k);
    CGPoint pt; CGRect r; CGSize z; CATransform3D m; double *f;
    if ([sub hasPrefix:@"rotation"] || [sub hasPrefix:@"scale"] || [sub hasPrefix:@"translation"]) {
        if (!unbox(old, &m, sizeof m)) m = CATransform3DIdentity;
        CLKDecomp d = decompose(m); int a = axis(sub); double x = [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0;
        if ([sub hasPrefix:@"rotation"]) d.r[a < 0 ? 2 : a] = x;
        else if ([sub hasPrefix:@"scale"]) { if (a < 0) d.s[0] = d.s[1] = d.s[2] = x; else d.s[a] = x; }
        else if (a >= 0) d.t[a] = x;
        else if (unbox(v, &z, sizeof z)) { d.t[0] = z.width; d.t[1] = z.height; }
        m = recompose(d);
        path_set(p, extra, k, box(&m, @encode(CATransform3D)));
        return;
    }
    if (unbox(old, &r, sizeof r)) {
        if ([sub isEqualToString:@"size"]) unbox(v, &r.size, sizeof r.size);
        else if ([sub isEqualToString:@"origin"]) unbox(v, &r.origin, sizeof r.origin);
        else if ((f = field(sub, NULL, &r, NULL))) *f = [v doubleValue];
        path_set(p, extra, k, box(&r, @encode(CGRect)));
    } else if ([k hasSuffix:@"Offset"] && unbox(old, &z, sizeof z)) {
        if ((f = field(sub, NULL, NULL, &z))) *f = [v doubleValue];
        path_set(p, extra, k, box(&z, @encode(CGSize)));
    } else if (unbox(old, &pt, sizeof pt)) {
        if ((f = field(sub, &pt, NULL, NULL))) *f = [v doubleValue];
        path_set(p, extra, k, box(&pt, @encode(CGPoint)));
    }
}

/* Darlings CGColor und CGPath sind Objekte ohne eigene CFTypeID: an der Klasse erkennen */
static Class family(id o) { Class c = object_getClass(o); while (class_getSuperclass(c) && class_getSuperclass(class_getSuperclass(c))) c = class_getSuperclass(c); return c; }
BOOL clk_is_color(id o) { static Class k; if (!k) k = family((__bridge id)CGColorGetConstantColor(kCGColorBlack)); return o && family(o) == k; }
BOOL clk_is_path(id o) { static Class k; if (!k) { CGMutablePathRef p = CGPathCreateMutable(); k = family((__bridge id)p); CGPathRelease(p); } return o && family(o) == k; }

/* Mischen zweier Werte; f darf über 0..1 hinausgehen (Federn) */
id clk_mix(id a, id b, double f, BOOL add) {
    if (!a) return b;
    if (!b) return a;
    if ([a isKindOfClass:[NSNumber class]] && [b isKindOfClass:[NSNumber class]]) {
        double x = [a doubleValue], y = [b doubleValue];
        return @(add ? x + y * f : x + (y - x) * f);
    }
    if ([a isKindOfClass:[NSArray class]] && [b isKindOfClass:[NSArray class]] && [a count] == [b count]) {
        NSMutableArray *m = [NSMutableArray array];
        for (NSUInteger i = 0; i < [a count]; i++) [m addObject:clk_mix(a[i], b[i], f, add)];
        return m;
    }
    CATransform3D m, n;
    if (unbox(a, &m, sizeof m) && unbox(b, &n, sizeof n)) {
        if (add) { m = CATransform3DConcat(m, n); return box(&m, @encode(CATransform3D)); }
        CLKDecomp d = decompose(m), e = decompose(n);
        for (int i = 0; i < 3; i++) {
            double w = e.r[i] - d.r[i];
            while (w > M_PI + 1e-9) w -= 2 * M_PI;
            while (w < -M_PI - 1e-9) w += 2 * M_PI;
            d.s[i] += (e.s[i] - d.s[i]) * f; d.r[i] += w * f; d.t[i] += (e.t[i] - d.t[i]) * f;
        }
        d.m34 += (e.m34 - d.m34) * f;
        m = recompose(d);
        return box(&m, @encode(CATransform3D));
    }
    double u[4], v[4];
    for (size_t n8 = 4; n8 >= 2; n8 -= 2)
        if (unbox(a, u, n8 * 8) && unbox(b, v, n8 * 8)) {
            for (size_t i = 0; i < n8; i++) u[i] = add ? u[i] + v[i] * f : u[i] + (v[i] - u[i]) * f;
            return box(u, [a objCType]);
        }
    if ([a isKindOfClass:[NSValue class]] || [b isKindOfClass:[NSValue class]]) return f < 0.5 ? a : b;
    if (clk_is_color(a) && clk_is_color(b)) {
        clk_color(a, u); clk_color(b, v);
        CGFloat c[4];
        for (int i = 0; i < 4; i++) c[i] = fmin(1, fmax(0, u[i] + (v[i] - u[i]) * f));
        static CGColorSpaceRef cs;
        if (!cs) cs = CGColorSpaceCreateDeviceRGB();
        return CFBridgingRelease(CGColorCreate(cs, c));
    }
    if (clk_is_path(a) && clk_is_path(b)) return clk_mix_paths(a, b, f);
    return f < 0.5 ? a : b;
}

#pragma mark - CATransaction

@implementation CLKTxGroup
- (void)add { pending++; [parent add]; }
- (void)done { pending--; [self check]; [parent done]; }
- (void)check {
    if (!committed || pending > 0 || !block) return;
    void (^b)(void) = block;
    block = nil;
    b();
}
@end

@interface CLKTx : NSObject { @public double duration; BOOL hasDuration, disable; CAMediaTimingFunction *timing; CLKTxGroup *group; NSMutableDictionary *vals; } @end
@implementation CLKTx @end

static NSMutableArray<CLKTx *> *tx_stack(void) {
    static __thread void *s;
    if (!s) { s = (__bridge_retained void *)[NSMutableArray arrayWithObject:[CLKTx new]]; }
    return (__bridge NSMutableArray *)s;
}
static CLKTx *tx(void) { return tx_stack().lastObject; }
CLKTxGroup *clk_tx_group(void) {
    CLKTx *t = tx();
    if (!t->group) {
        t->group = [CLKTxGroup new];
        NSMutableArray *s = tx_stack();
        for (NSInteger i = (NSInteger)s.count - 2; i >= 0; i--) if (((CLKTx *)s[i])->group) { t->group->parent = ((CLKTx *)s[i])->group; break; }
    }
    return t->group;
}
static NSMutableArray *g_committed;   /* Gruppen, deren Ende noch zu prüfen ist */
static void commit_group(CLKTx *t) {
    if (!t->group) return;
    t->group->committed = YES;
    if (t->group->block && !t->group->pending) {
        if (!g_committed) g_committed = [NSMutableArray array];
        @synchronized (g_committed) { [g_committed addObject:t->group]; }
        clk_start_ticking();
    }
}

@implementation CATransaction
+ (void)begin {
    CLKTx *n = [CLKTx new], *o = tx();
    n->duration = o->duration; n->hasDuration = o->hasDuration; n->disable = o->disable; n->timing = o->timing;
    if (o->group || [tx_stack() count] > 1) clk_tx_group();
    [tx_stack() addObject:n];
}
+ (void)commit {
    if (tx_stack().count < 2) { [self flush]; return; }
    CLKTx *t = tx();
    [tx_stack() removeLastObject];
    commit_group(t);
}
+ (void)activate {}
+ (void)flush {
    static BOOL busy;
    if (busy || ![NSThread isMainThread]) return;
    busy = YES;
    clk_layout_and_display(nil);
    if (tx_stack().count == 1) { CLKTx *t = tx(); commit_group(t); tx_stack()[0] = [CLKTx new]; }
    busy = NO;
    if (g_committed.count) {
        NSArray *g;
        @synchronized (g_committed) { g = [g_committed copy]; [g_committed removeAllObjects]; }
        for (CLKTxGroup *x in g) [x check];
    }
}
+ (void)lock {}
+ (void)unlock {}
+ (CFTimeInterval)animationDuration { return tx()->hasDuration ? tx()->duration : 0.25; }
+ (void)setAnimationDuration:(CFTimeInterval)d { tx()->duration = d; tx()->hasDuration = YES; }
+ (CAMediaTimingFunction *)animationTimingFunction { return tx()->timing; }
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)f { tx()->timing = f; }
+ (BOOL)disableActions { return tx()->disable; }
+ (void)setDisableActions:(BOOL)f { tx()->disable = f; }
+ (void (^)(void))completionBlock { return tx()->group ? tx()->group->block : nil; }
+ (void)setCompletionBlock:(void (^)(void))b { clk_tx_group()->block = [b copy]; if (tx_stack().count == 1) clk_start_ticking(); }
+ (id)valueForKey:(NSString *)k {
    if ([k isEqualToString:kCATransactionAnimationDuration]) return @(self.animationDuration);
    if ([k isEqualToString:kCATransactionDisableActions]) return @(self.disableActions);
    if ([k isEqualToString:kCATransactionAnimationTimingFunction]) return self.animationTimingFunction;
    if ([k isEqualToString:kCATransactionCompletionBlock]) return self.completionBlock;
    return tx()->vals[k];
}
+ (void)setValue:(id)v forKey:(NSString *)k {
    if ([k isEqualToString:kCATransactionAnimationDuration]) self.animationDuration = [v doubleValue];
    else if ([k isEqualToString:kCATransactionDisableActions]) self.disableActions = [v boolValue];
    else if ([k isEqualToString:kCATransactionAnimationTimingFunction]) self.animationTimingFunction = v;
    else if ([k isEqualToString:kCATransactionCompletionBlock]) self.completionBlock = v;
    else { if (!tx()->vals) tx()->vals = [NSMutableDictionary dictionary]; [tx()->vals setValue:v forKey:k]; }
}
@end

#pragma mark - CALayer

static NSHashTable *g_roots;      /* Ebenen ohne Elternteil mit offenem Layout/Zeichnen */
static BOOL g_layout, g_display;

@implementation CALayer
@synthesize beginTime = _clkBegin, duration = _clkDuration, speed = _clkSpeed, timeOffset = _clkTimeOffset, repeatCount = _clkRepeat,
            repeatDuration = _clkRepeatDuration, autoreverses = _clkAutoreverses, fillMode = _clkFill;
@dynamic contentsHeadroom, wantsDynamicContentScaling, preferredDynamicRange;

+ (instancetype)layer { return [[self alloc] init]; }
+ (id)defaultValueForKey:(NSString *)key { return nil; }
+ (BOOL)needsDisplayForKey:(NSString *)key { return NO; }
+ (BOOL)supportsSecureCoding { return YES; }
+ (CAEdgeAntialiasingMask)defaultEdgeMask { return 15; }

static void defaults(CALayer *l) {
    CLKProps *p = &l->_p;
    p->anchorPoint = CGPointMake(.5, .5);
    p->transform = p->sublayerTransform = CATransform3DIdentity;
    p->contentsRect = p->contentsCenter = CGRectMake(0, 0, 1, 1);
    p->opacity = 1; p->shadowRadius = 3; p->shadowOffset = CGSizeMake(0, -3); p->doubleSided = YES;
    l->_clkSpeed = 1; l->_clkFill = kCAFillModeRemoved;
}
- (instancetype)init {
    if ((self = [super init])) {
        defaults(self);
        _clkStoreScale = 1;
        self->_clkExtra = [NSMutableDictionary dictionary];
        for (Class c = [self class]; c != [CALayer class] && c; c = class_getSuperclass(c)) {   /* @dynamic-Eigenschaften mit Vorgabewert */
            unsigned n; objc_property_t *ps = class_copyPropertyList(c, &n);
            for (unsigned i = 0; i < n; i++) {
                NSString *k = @(property_getName(ps[i])); id v = [[self class] defaultValueForKey:k];
                if (v && !_clkExtra[k]) _clkExtra[k] = v;
            }
            free(ps);
        }
    }
    return self;
}
- (instancetype)initWithLayer:(CALayer *)o {
    if ((self = [super init])) {
        _p = o->_p; _clkExtra = [o->_clkExtra mutableCopy]; _clkStoreScale = o->_clkStoreScale; _clkSpeed = 1;
        _clkStore = o->_clkStore; _clkDelegate = nil;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)dealloc {
    for (CALayer *s in _clkSubs) if (s->_clkSuper == self) s->_clkSuper = nil;
    if (_clkMask && _clkMask->_clkMaskOwner == self) _clkMask->_clkMaskOwner = nil;
}

/* --- Eigenschaften: vor der Änderung die Aktion holen (UIKit liest dort den alten Wert), danach starten --- */
static BOOL equal(id a, id b) { return a == b || [a isEqual:b]; }
- (id)clkActionBefore:(NSString *)key old:(id *)old {
    if (!_clkDelegate && !_clkSuper && !_clkMaskOwner) return nil;
    id<CAAction> act = [self actionForKey:key];
    if (!act || act == (id)[NSNull null]) return nil;
    prop_get(&_p, key, old) || (*old = _clkExtra[key]) || 0;
    return act;
}
- (void)clkRun:(id)act key:(NSString *)key old:(id)old {
    if (!act) return;
    if ([act isKindOfClass:[CAAnimation class]]) {
        CAAnimation *a = act;
        if ([a isKindOfClass:[CABasicAnimation class]] && !((CABasicAnimation *)a).keyPath) ((CABasicAnimation *)a).keyPath = key;
        if ([a isMemberOfClass:[CABasicAnimation class]] && !((CABasicAnimation *)a).fromValue && !((CABasicAnimation *)a).toValue && !((CABasicAnimation *)a).byValue) {
            id cur = _clkAnims.count ? [[self clkPresent:CACurrentMediaTime()] valueForKeyPath:key] : old;
            ((CABasicAnimation *)a).fromValue = cur ?: old;
        }
        [self addAnimation:a forKey:key];
    } else [act runActionForKey:key object:self arguments:nil];
}
- (void)clkTouched { clk_set_dirty(); }

#define PROP(T, name, Set) \
    - (T)name { return _p.name; } \
    - (void)Set:(T)v { if (!memcmp(&v, &_p.name, sizeof(T))) return; id old = nil; id act = [self clkActionBefore:@#name old:&old]; _p.name = v; \
        [self clkRun:act key:@#name old:old]; [self clkTouched]; }
#define PROPF(T, name, Set) \
    - (T)name { return (T)_p.name; } \
    - (void)Set:(T)v { if (_p.name == v) return; id old = nil; id act = [self clkActionBefore:@#name old:&old]; _p.name = v; \
        [self clkRun:act key:@#name old:old]; [self clkTouched]; }
#define PROPO(T, name, Set) \
    - (T)name { return (__bridge T)_p.name; } \
    - (void)Set:(T)v { if ((__bridge id)v == _p.name) return; id old = nil; id act = [self clkActionBefore:@#name old:&old]; _p.name = (__bridge id)v; \
        [self clkRun:act key:@#name old:old]; [self clkTouched]; }
PROP(CGPoint, position, setPosition)
PROP(CGPoint, anchorPoint, setAnchorPoint)
PROP(CATransform3D, transform, setTransform)
PROP(CATransform3D, sublayerTransform, setSublayerTransform)
PROP(CGRect, contentsRect, setContentsRect)
PROP(CGRect, contentsCenter, setContentsCenter)
PROP(CGSize, shadowOffset, setShadowOffset)
PROPF(CGFloat, zPosition, setZPosition)
PROPF(CGFloat, anchorPointZ, setAnchorPointZ)
PROPF(float, opacity, setOpacity)
PROPF(CGFloat, cornerRadius, setCornerRadius)
PROPF(CGFloat, borderWidth, setBorderWidth)
PROPF(float, shadowOpacity, setShadowOpacity)
PROPF(CGFloat, shadowRadius, setShadowRadius)
PROPF(BOOL, masksToBounds, setMasksToBounds)
PROPO(CGColorRef, backgroundColor, setBackgroundColor)
PROPO(CGColorRef, borderColor, setBorderColor)
PROPO(CGColorRef, shadowColor, setShadowColor)
PROPO(CGPathRef, shadowPath, setShadowPath)
- (BOOL)isHidden { return _p.hidden; }
- (void)setHidden:(BOOL)v { if (_p.hidden == v) return; id old = nil, act = [self clkActionBefore:@"hidden" old:&old]; _p.hidden = v; [self clkRun:act key:@"hidden" old:old]; [self clkTouched]; }
- (BOOL)isDoubleSided { return _p.doubleSided; }
- (void)setDoubleSided:(BOOL)v { _p.doubleSided = v; [self clkTouched]; }
- (BOOL)isGeometryFlipped { return _p.geometryFlipped; }
- (void)setGeometryFlipped:(BOOL)v { _p.geometryFlipped = v; [self clkTouched]; }
- (BOOL)contentsAreFlipped { return NO; }
- (id)contents { return _p.contents; }
- (void)setContents:(id)v {
    if (v == _p.contents) return;
    id old = nil, act = [self clkActionBefore:@"contents" old:&old];
    _p.contents = v; _clkStore = nil; _clkNeedsDisplay = NO;
    [self clkRun:act key:@"contents" old:old]; [self clkTouched];
}
- (CGRect)bounds { return _p.bounds; }
- (void)setBounds:(CGRect)b {
    if (CGRectEqualToRect(b, _p.bounds)) return;
    BOOL size = !CGSizeEqualToSize(b.size, _p.bounds.size);
    id old = nil, act = [self clkActionBefore:@"bounds" old:&old];
    _p.bounds = b;
    if (size) { [self setNeedsLayout]; if (self.needsDisplayOnBoundsChange) [self setNeedsDisplay]; }
    [self clkRun:act key:@"bounds" old:old]; [self clkTouched];
}
- (CGRect)frame {
    CGRect b = _p.bounds;
    CGFloat ax = _p.anchorPoint.x * b.size.width, ay = _p.anchorPoint.y * b.size.height;
    if (CATransform3DIsIdentity(_p.transform)) return CGRectMake(_p.position.x - ax, _p.position.y - ay, b.size.width, b.size.height);
    CGRect r = CGRectApplyAffineTransform(CGRectMake(-ax, -ay, b.size.width, b.size.height), CATransform3DGetAffineTransform(_p.transform));
    return CGRectOffset(r, _p.position.x, _p.position.y);
}
- (void)setFrame:(CGRect)f {
    if (f.size.width < 0) { f.origin.x += f.size.width; f.size.width = -f.size.width; }
    if (f.size.height < 0) { f.origin.y += f.size.height; f.size.height = -f.size.height; }
    CGSize s = f.size;
    if (!CATransform3DIsIdentity(_p.transform)) {
        CGAffineTransform t = CATransform3DGetAffineTransform(_p.transform);
        if (fabs(t.a * t.d - t.b * t.c) > 1e-9) s = CGRectApplyAffineTransform(CGRectMake(0, 0, s.width, s.height), CGAffineTransformInvert(t)).size;
        self.bounds = (CGRect){_p.bounds.origin, s};
        CGRect n = self.frame;
        self.position = CGPointMake(_p.position.x + f.origin.x - n.origin.x, _p.position.y + f.origin.y - n.origin.y);
        return;
    }
    self.position = CGPointMake(f.origin.x + _p.anchorPoint.x * s.width, f.origin.y + _p.anchorPoint.y * s.height);
    self.bounds = (CGRect){_p.bounds.origin, s};
}
- (CGAffineTransform)affineTransform { return CATransform3DGetAffineTransform(_p.transform); }
- (void)setAffineTransform:(CGAffineTransform)t { self.transform = CATransform3DMakeAffineTransform(t); }
- (CGSize)preferredFrameSize { return _p.bounds.size; }

/* seltener gebrauchte Werte in _clkExtra */
#define EXN(T, name, Set, conv, dflt) \
    - (T)name { NSNumber *n = _clkExtra[@#name]; return n ? (T)[n conv] : (T)(dflt); } \
    - (void)Set:(T)v { _clkExtra[@#name] = @(v); [self clkTouched]; }
#define EXO(T, name, Set, dflt) \
    - (T)name { return _clkExtra[@#name] ?: (dflt); } \
    - (void)Set:(T)v { [_clkExtra setValue:v forKey:@#name]; [self clkTouched]; }
EXN(CACornerMask, maskedCorners, setMaskedCorners, unsignedIntegerValue, 15)
EXN(BOOL, needsDisplayOnBoundsChange, setNeedsDisplayOnBoundsChange, boolValue, NO)
EXN(BOOL, drawsAsynchronously, setDrawsAsynchronously, boolValue, NO)
EXN(BOOL, shouldRasterize, setShouldRasterize, boolValue, NO)
EXN(CGFloat, rasterizationScale, setRasterizationScale, doubleValue, 1)
EXN(BOOL, allowsEdgeAntialiasing, setAllowsEdgeAntialiasing, boolValue, NO)
EXN(BOOL, allowsGroupOpacity, setAllowsGroupOpacity, boolValue, YES)
EXN(CAEdgeAntialiasingMask, edgeAntialiasingMask, setEdgeAntialiasingMask, unsignedIntValue, 15)
EXN(float, minificationFilterBias, setMinificationFilterBias, floatValue, 0)
EXN(BOOL, wantsExtendedDynamicRangeContent, setWantsExtendedDynamicRangeContent, boolValue, NO)
EXO(NSString *, contentsGravity, setContentsGravity, kCAGravityResize)
EXO(NSString *, contentsFormat, setContentsFormat, kCAContentsFormatRGBA8Uint)
EXO(NSString *, minificationFilter, setMinificationFilter, kCAFilterLinear)
EXO(NSString *, magnificationFilter, setMagnificationFilter, kCAFilterLinear)
EXO(NSString *, cornerCurve, setCornerCurve, kCACornerCurveCircular)
EXO(NSString *, toneMapMode, setToneMapMode, nil)
EXO(NSString *, name, setName, nil)
EXO(NSArray *, filters, setFilters, nil)
EXO(NSArray *, backgroundFilters, setBackgroundFilters, nil)
EXO(id, compositingFilter, setCompositingFilter, nil)
EXO(NSDictionary *, actions, setActions, nil)
EXO(NSDictionary *, style, setStyle, nil)
- (BOOL)isOpaque { return [_clkExtra[@"opaque"] boolValue]; }
- (void)setOpaque:(BOOL)v { _clkExtra[@"opaque"] = @(v); }
- (CGFloat)contentsScale { return _clkStoreScale; }
- (void)setContentsScale:(CGFloat)s { if (s > 0 && s != _clkStoreScale) { _clkStoreScale = s; if (_clkStore) [self setNeedsDisplay]; [self clkTouched]; } }
+ (CGFloat)cornerCurveExpansionFactor:(CALayerCornerCurve)c { return 1; }
- (id<CALayerDelegate>)delegate { return _clkDelegate; }
- (void)setDelegate:(id<CALayerDelegate>)d { _clkDelegate = d; }
- (CALayer *)mask { return _clkMask; }
- (void)setMask:(CALayer *)m {
    if (_clkMask) _clkMask->_clkMaskOwner = nil;
    _clkMask = m;
    if (m) { m->_clkMaskOwner = self; g_layout = g_display = YES; }
    [self clkTouched];
}

/* --- KVC --- */
- (id)valueForUndefinedKey:(NSString *)k { return _clkExtra[k]; }
- (void)setValue:(id)v forUndefinedKey:(NSString *)k { [_clkExtra setValue:v forKey:k]; }
- (id)valueForKey:(NSString *)k {
    id v = nil;
    if (prop_get(&_p, k, &v)) return v;
    if ([k isEqualToString:@"frame"]) { CGRect f = self.frame; return box(&f, @encode(CGRect)); }
    return [super valueForKey:k];
}
- (void)setValue:(id)v forKey:(NSString *)k {
    id cur = nil; CGRect r;
    if ([k isEqualToString:@"frame"] && unbox(v, &r, sizeof r)) { self.frame = r; return; }
    if (prop_get(&_p, k, &cur)) {   /* über die Setter, damit Layout und Aktionen laufen */
        CLKProps t = _p;
        prop_set(&t, k, v);
#define VIA(x) else if ([k isEqualToString:@#x]) self.x = t.x;
#define VIAO(T, x) else if ([k isEqualToString:@#x]) self.x = (__bridge T)t.x;
        if (0) {}
        VIA(position) VIA(bounds) VIA(anchorPoint) VIA(transform) VIA(sublayerTransform) VIA(hidden) VIA(cornerRadius) VIA(borderWidth) VIA(shadowRadius)
        VIA(shadowOffset) VIA(zPosition) VIA(masksToBounds) VIA(contentsRect) VIA(contentsCenter) VIA(doubleSided) VIA(contents)
        VIAO(CGColorRef, backgroundColor) VIAO(CGColorRef, borderColor) VIAO(CGColorRef, shadowColor) VIAO(CGPathRef, shadowPath)
        else if ([k isEqualToString:@"opacity"]) self.opacity = (float)t.opacity;
        else if ([k isEqualToString:@"shadowOpacity"]) self.shadowOpacity = (float)t.shadowOpacity;
        else { _p = t; [self clkTouched]; }
        return;
    }
    [super setValue:v forKey:k];
}
- (id)valueForKeyPath:(NSString *)path {
    NSString *k = [path componentsSeparatedByString:@"."][0]; id v;
    return prop_get(&_p, k, &v) ? path_get(&_p, _clkExtra, path) : [super valueForKeyPath:path];
}
- (void)setValue:(id)v forKeyPath:(NSString *)path {
    NSRange dot = [path rangeOfString:@"."]; id cur;
    if (!dot.length || !prop_get(&_p, [path substringToIndex:dot.location], &cur)) { [super setValue:v forKeyPath:path]; return; }
    CLKProps t = _p; NSString *k = [path substringToIndex:dot.location];
    path_set(&t, _clkExtra, path, v);
    prop_get(&t, k, &cur);
    [self setValue:cur forKey:k];
}
- (BOOL)shouldArchiveValueForKey:(NSString *)key { return NO; }

/* @dynamic-Eigenschaften in Unterklassen: Werte in _clkExtra, mit Aktion und Neuzeichnen wie bei Core Animation */
+ (BOOL)resolveInstanceMethod:(SEL)sel {
    const char *n = sel_getName(sel);
    BOOL set = !strncmp(n, "set", 3) && n[strlen(n) - 1] == ':' && isupper(n[3]);
    NSString *k = set ? [NSString stringWithFormat:@"%c%.*s", tolower(n[3]), (int)strlen(n) - 5, n + 4] : @(n);
    objc_property_t pr = class_getProperty(self, k.UTF8String);
    char *dyn = pr ? property_copyAttributeValue(pr, "D") : NULL;
    if (!dyn) return [super resolveInstanceMethod:sel];
    free(dyn);
    char *type = property_copyAttributeValue(pr, "T"); char c = type[0]; NSString *ty = @(type); free(type);
    BOOL redraw = [self needsDisplayForKey:k];
    IMP imp = NULL; NSString *sig = nil;
#define DYN(T, conv) { \
        if (set) { imp = imp_implementationWithBlock(^(CALayer *s, T v) { [s clkSetExtra:@(v) key:k redraw:redraw]; }); sig = [NSString stringWithFormat:@"v@:%c", c]; } \
        else { imp = imp_implementationWithBlock(^T(CALayer *s) { return (T)[s->_clkExtra[k] conv]; }); sig = [NSString stringWithFormat:@"%c@:", c]; } }
    if (c == 'd') DYN(double, doubleValue)
    else if (c == 'f') DYN(float, floatValue)
    else if (c == 'B' || c == 'c') DYN(BOOL, boolValue)
    else if (c == 'q' || c == 'l') DYN(long long, longLongValue)
    else if (c == 'Q' || c == 'L') DYN(unsigned long long, unsignedLongLongValue)
    else if (c == 'i') DYN(int, intValue)
    else if (c == '@' || c == '^') {
        if (set) { imp = imp_implementationWithBlock(^(CALayer *s, id v) { [s clkSetExtra:v key:k redraw:redraw]; }); sig = @"v@:@"; }
        else { imp = imp_implementationWithBlock(^id(CALayer *s) { return s->_clkExtra[k]; }); sig = @"@@:"; }
    } else if ([ty hasPrefix:@"{CGPoint"] || [ty hasPrefix:@"{CGSize"]) {
        if (set) { imp = imp_implementationWithBlock(^(CALayer *s, CGPoint v) { [s clkSetExtra:box(&v, ty.UTF8String) key:k redraw:redraw]; }); sig = [NSString stringWithFormat:@"v@:%@", ty]; }
        else { imp = imp_implementationWithBlock(^CGPoint(CALayer *s) { CGPoint v = CGPointZero; unbox(s->_clkExtra[k], &v, sizeof v); return v; }); sig = [ty stringByAppendingString:@"@:"]; }
    }
    if (!imp) return [super resolveInstanceMethod:sel];
    class_addMethod(self, sel, imp, sig.UTF8String);
    return YES;
}
- (void)clkSetExtra:(id)v key:(NSString *)k redraw:(BOOL)redraw {
    if (equal(v, _clkExtra[k])) return;
    id old = nil, act = [self clkActionBefore:k old:&old];
    [_clkExtra setValue:v forKey:k];
    if (redraw) [self setNeedsDisplay];
    [self clkRun:act key:k old:old];
    [self clkTouched];
}

/* --- Baum --- */
- (CALayer *)superlayer { return _clkSuper; }
- (NSArray *)sublayers { return _clkSubs.count ? [_clkSubs copy] : nil; }
- (void)setSublayers:(NSArray *)a {
    for (CALayer *l in [_clkSubs copy]) [l removeFromSuperlayer];
    for (CALayer *l in a) [self addSublayer:l];
}
- (void)clkInsert:(CALayer *)l at:(NSUInteger)i {
    if (!l || l == self) return;
    if (l->_clkSuper == self) { NSUInteger o = [_clkSubs indexOfObjectIdenticalTo:l]; if (o < i) i--; }
    CALayer *keep = l;
    if (l->_clkSuper) { [l->_clkSuper->_clkSubs removeObjectIdenticalTo:l]; l->_clkSuper = nil; }
    if (!_clkSubs) _clkSubs = [NSMutableArray array];
    [_clkSubs insertObject:keep atIndex:MIN(i, _clkSubs.count)];
    keep->_clkSuper = self;
    g_layout = g_display = YES;
    [self setNeedsLayout];
    [self clkTouched];
}
- (void)addSublayer:(CALayer *)l { [self clkInsert:l at:_clkSubs.count]; }
- (void)insertSublayer:(CALayer *)l atIndex:(unsigned)i { [self clkInsert:l at:i]; }
- (void)insertSublayer:(CALayer *)l below:(CALayer *)s { NSUInteger i = s ? [_clkSubs indexOfObjectIdenticalTo:s] : 0; [self clkInsert:l at:!_clkSubs || i == NSNotFound ? 0 : i]; }
- (void)insertSublayer:(CALayer *)l above:(CALayer *)s { NSUInteger i = s ? [_clkSubs indexOfObjectIdenticalTo:s] : NSNotFound; [self clkInsert:l at:!_clkSubs || i == NSNotFound ? _clkSubs.count : i + 1]; }
- (void)replaceSublayer:(CALayer *)a with:(CALayer *)b { NSUInteger i = [_clkSubs indexOfObjectIdenticalTo:a]; if (!_clkSubs || i == NSNotFound) return; [a removeFromSuperlayer]; [self clkInsert:b at:i]; }
- (void)removeFromSuperlayer {
    if (_clkMaskOwner) { _clkMaskOwner.mask = nil; return; }
    CALayer *s = _clkSuper, *me = self;
    if (!s) return;
    [s->_clkSubs removeObjectIdenticalTo:me];
    me->_clkSuper = nil;
    [s setNeedsLayout];
    [me clkTouched];
}

/* --- Layout und Zeichnen --- */
- (void)setNeedsLayout { _clkNeedsLayout = YES; g_layout = YES; if (!_clkSuper) { if (!g_roots) g_roots = [NSHashTable weakObjectsHashTable]; } start_timer(); }
- (BOOL)needsLayout { return _clkNeedsLayout; }
static void layout_tree(CALayer *l, int depth) {
    for (int i = 0; l->_clkNeedsLayout && i < 8; i++) { l->_clkNeedsLayout = NO; BOOL w = l->_clkInLayout; l->_clkInLayout = YES; [l layoutSublayers]; l->_clkInLayout = w; }
    if (l->_clkMask) layout_tree(l->_clkMask, depth);
    if (l->_clkSubs.count && depth < 200) for (CALayer *s in [l->_clkSubs copy]) layout_tree(s, depth + 1);
}
- (void)layoutIfNeeded {
    CALayer *top = self;
    if (_clkInLayout) { for (CALayer *s in [_clkSubs copy]) layout_tree(s, 1); return; }
    for (CALayer *l = self; l && !l->_clkInLayout; l = l->_clkSuper) if (l->_clkNeedsLayout) top = l;     /* nicht über eine Ebene hinaus, die gerade anordnet */
    layout_tree(top, 0);
}
- (void)layoutSublayers {
    if ([_clkDelegate respondsToSelector:@selector(layoutSublayersOfLayer:)]) [_clkDelegate layoutSublayersOfLayer:self];
}
- (void)resizeSublayersWithOldSize:(CGSize)s {}
- (void)resizeWithOldSuperlayerSize:(CGSize)s {}
- (void)setNeedsDisplay { _clkNeedsDisplay = YES; g_display = YES; [self clkTouched]; }
- (void)setNeedsDisplayInRect:(CGRect)r { [self setNeedsDisplay]; }
- (BOOL)needsDisplay { return _clkNeedsDisplay; }
- (void)displayIfNeeded { if (_clkNeedsDisplay) { _clkNeedsDisplay = NO; [self display]; } }
- (BOOL)clkDraws {
    if ([_clkDelegate respondsToSelector:@selector(clkWantsDrawing)]) return [_clkDelegate clkWantsDrawing] || [self clkOverridesDraw];
    return [_clkDelegate respondsToSelector:@selector(drawLayer:inContext:)] || [self clkOverridesDraw];
}
- (BOOL)clkOverridesDraw {
    static IMP base; if (!base) base = class_getMethodImplementation([CALayer class], @selector(drawInContext:));
    return class_getMethodImplementation(object_getClass(self), @selector(drawInContext:)) != base;
}
- (void)display {
    if ([_clkDelegate respondsToSelector:@selector(displayLayer:)]) { [_clkDelegate displayLayer:self]; return; }
    if (![self clkDraws]) return;
    CGRect b = _p.bounds;
    if (b.size.width <= 0 || b.size.height <= 0) { _clkStore = nil; return; }
    [self clkRenderInto:b];
    _p.contents = nil;
}
- (void)clkRenderInto:(CGRect)b {
    CGFloat s = _clkStoreScale;
    CLKPixels *px = [[CLKPixels alloc] initWithWidth:(int)ceil(b.size.width * s - 1e-6) height:(int)ceil(b.size.height * s - 1e-6)];
    CGContextRef c = [px newContext];
    if (!c) return;
    CGContextTranslateCTM(c, 0, px->h);
    CGContextScaleCTM(c, s, -s);
    CGContextTranslateCTM(c, -b.origin.x, -b.origin.y);
    if ([_clkDelegate respondsToSelector:@selector(layerWillDraw:)]) [_clkDelegate layerWillDraw:self];
    [self drawInContext:c];
    CGContextFlush(c);
    CGContextRelease(c);
    _clkStore = px; _clkStoreOrigin = b.origin;
    [self clkTouched];
}
- (void)drawInContext:(CGContextRef)c {
    if ([_clkDelegate respondsToSelector:@selector(drawLayer:inContext:)]) [_clkDelegate drawLayer:self inContext:c];
}
static void display_tree(CALayer *l, int depth) {
    if (l->_clkNeedsDisplay) [l displayIfNeeded];
    if (l->_clkMask) display_tree(l->_clkMask, depth);
    if (l->_clkSubs.count && depth < 200 && !l->_p.hidden) for (CALayer *s in [l->_clkSubs copy]) display_tree(s, depth + 1);
}
static __weak CALayer *g_root;
void clk_layout_and_display(CALayer *root) {
    if (!root) return;
    if (root) g_root = root;
    CALayer *r = g_root;
    if (!r) return;
    for (int i = 0; i < 4 && g_layout; i++) { g_layout = NO; layout_tree(r, 0); }
    if (g_display) { g_display = NO; display_tree(r, 0); }
}
- (void)renderInContext:(CGContextRef)c {
    [self layoutIfNeeded]; display_tree(self, 0);
    CGAffineTransform t = CGContextGetCTM(c);
    double s = fmax(1, sqrt(fabs(t.a * t.d - t.b * t.c)));
    CGRect b = _p.bounds;
    CLKPixels *px = [[CLKPixels alloc] initWithWidth:(int)ceil(b.size.width * s) height:(int)ceil(b.size.height * s)];
    if (!px) return;
    clk_render(self, px->px, px->w, px->h, px->w, s);
    CGContextRef bc = [px newContext];
    CGImageRef im = CGBitmapContextCreateImage(bc);
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, b.size.height); CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, b.size.width, b.size.height), im);
    CGContextRestoreGState(c);
    CGImageRelease(im); CGContextRelease(bc);
}

/* --- Aktionen und Animationen --- */
+ (id<CAAction>)defaultActionForKey:(NSString *)key { return nil; }
- (id<CAAction>)actionForKey:(NSString *)key {
    if ([CATransaction disableActions]) return nil;
    id a = nil;
    if ([_clkDelegate respondsToSelector:@selector(actionForLayer:forKey:)] && (a = [_clkDelegate actionForLayer:self forKey:key])) return a == [NSNull null] ? nil : a;
    if ((a = self.actions[key])) return a == [NSNull null] ? nil : a;
    if ((a = self.style[@"actions"][key])) return a == [NSNull null] ? nil : a;
    if ((a = [[self class] defaultActionForKey:key])) return a == [NSNull null] ? nil : a;
    static NSSet *implicit;
    if (!implicit) implicit = [NSSet setWithObjects:@"position", @"bounds", @"opacity", @"transform", @"backgroundColor", @"cornerRadius", @"borderWidth",
        @"borderColor", @"shadowOpacity", @"shadowRadius", @"shadowOffset", @"shadowColor", @"sublayerTransform", @"zPosition", @"anchorPoint", @"contentsRect",
        @"strokeStart", @"strokeEnd", @"fillColor", @"strokeColor", @"lineWidth", @"colors", @"locations", @"startPoint", @"endPoint", @"path_", nil];
    if (![implicit containsObject:key]) return nil;
    CABasicAnimation *b = [CABasicAnimation animationWithKeyPath:key];
    b.duration = [CATransaction animationDuration];
    b.timingFunction = [CATransaction animationTimingFunction] ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
    return b.duration > 0 ? b : nil;
}
- (void)addAnimation:(CAAnimation *)src forKey:(NSString *)key {
    if (!src) return;
    static int n;
    if (!key) key = [NSString stringWithFormat:@"clk-%d", ++n];
    if ([src isKindOfClass:[CATransition class]]) key = kCATransition;
    if (_clkAnims[key]) [self clkRemoveAnimation:key finished:NO];
    CAAnimation *a = [src copy];
    if (a.duration <= 0 && !a.repeatDuration) a.duration = [CATransaction animationDuration];
    clk_anim_start(a, self, clk_layer_time(self, CACurrentMediaTime()), clk_tx_group());
    if (!_clkAnims) { _clkAnims = [NSMutableDictionary dictionary]; _clkAnimOrder = [NSMutableArray array]; }
    _clkAnims[key] = a; [_clkAnimOrder addObject:key];
    if (!g_animated) g_animated = [NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality];
    [g_animated addObject:self];
    clk_live_animations++;
    [self clkTouched];
}
- (void)clkRemoveAnimation:(NSString *)key finished:(BOOL)f {
    CAAnimation *a = _clkAnims[key];
    if (!a) return;
    CALayer *me = self;
    [_clkAnims removeObjectForKey:key]; [_clkAnimOrder removeObject:key];
    if (!_clkAnims.count) [g_animated removeObject:me];
    clk_anim_stopped(a, f);
    [me clkTouched];
}
- (void)removeAllAnimations { for (NSString *k in [_clkAnimOrder copy]) [self clkRemoveAnimation:k finished:NO]; }
- (void)removeAnimationForKey:(NSString *)k { [self clkRemoveAnimation:k finished:NO]; }
- (NSArray *)animationKeys { return _clkAnimOrder.count ? [_clkAnimOrder copy] : nil; }
- (CAAnimation *)animationForKey:(NSString *)k { return _clkAnims[k]; }

double clk_layer_time(CALayer *l, double t) {
    if (l->_clkSuper) t = clk_layer_time(l->_clkSuper, t);
    return (t - l->_clkBegin) * l->_clkSpeed + l->_clkTimeOffset;
}
- (CFTimeInterval)convertTime:(CFTimeInterval)t fromLayer:(CALayer *)o {
    double a = clk_layer_time(self, 0), k = clk_layer_time(self, 1) - a;
    if (o) { double b = clk_layer_time(o, 0), j = clk_layer_time(o, 1) - b; t = j ? (t - b) / j : 0; }
    return t * k + a;
}
- (CFTimeInterval)convertTime:(CFTimeInterval)t toLayer:(CALayer *)o {
    double a = clk_layer_time(self, 0), k = clk_layer_time(self, 1) - a, g = k ? (t - a) / k : 0;
    return o ? clk_layer_time(o, g) : g;
}
- (void)setSpeed:(float)s { _clkSpeed = s; [self clkTouched]; }

/* aktuelle Werte mit angewendeten Animationen; extra nur, wenn eine Animation dort schreibt */
static NSMutableDictionary *present(CALayer *l, CLKProps *out, double time) {
    *out = l->_p;
    if (!l->_clkAnims.count) return nil;
    NSMutableDictionary *ex = nil;
    for (NSString *k in l->_clkAnimOrder) {
        CAAnimation *a = l->_clkAnims[k];
        if (!ex) ex = [l->_clkExtra mutableCopy];
        CLKProps *p = out; NSMutableDictionary *e = ex;
        clk_anim_apply(a, time, ^id(NSString *path) { return path_get(p, e, path); }, ^(NSString *path, id v) { path_set(p, e, path, v); });
    }
    return ex;
}
- (CALayer *)clkPresent:(double)now {
    CALayer *c = [[[self class] alloc] initWithLayer:self];
    CLKProps p; NSMutableDictionary *ex = present(self, &p, clk_layer_time(self, now));
    c->_p = p; if (ex) c->_clkExtra = ex;
    return c;
}
- (instancetype)presentationLayer {
    CALayer *c = [self clkPresent:CACurrentMediaTime()];
    objc_setAssociatedObject(c, @selector(modelLayer), self, OBJC_ASSOCIATION_RETAIN);
    c->_clkSuper = _clkSuper;
    return c;
}
- (instancetype)modelLayer { return objc_getAssociatedObject(self, @selector(modelLayer)) ?: self; }

/* --- Koordinaten --- */
static CATransform3D to_super(const CLKProps *p) {
    CGFloat x = p->bounds.origin.x + p->anchorPoint.x * p->bounds.size.width, y = p->bounds.origin.y + p->anchorPoint.y * p->bounds.size.height;
    if (CATransform3DIsIdentity(p->transform)) return CATransform3DMakeTranslation(p->position.x - x, p->position.y - y, p->zPosition);
    CATransform3D m = CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, -p->anchorPointZ), p->transform);
    return CATransform3DConcat(m, CATransform3DMakeTranslation(p->position.x, p->position.y, p->zPosition + p->anchorPointZ));
}
static clk_mat flat(CATransform3D m) {
    return (clk_mat){m.m11, m.m12, m.m14, m.m21, m.m22, m.m24, m.m41, m.m42, m.m44};
}
static clk_mat root_mat(CALayer *l) {
    clk_mat m = flat(to_super(&l->_p));
    for (CALayer *s = l->_clkSuper; s; s = s->_clkSuper) m = clk_mat_mul(m, flat(to_super(&s->_p)));
    return m;
}
static CGPoint conv(CGPoint p, CALayer *from, CALayer *to) {
    if (from == to) return p;
    if (from) { clk_mat m = root_mat(from); clk_mat_apply(&m, p.x, p.y, &p.x, &p.y); }
    if (to) { clk_mat m = root_mat(to), i; if (clk_mat_inv(m, &i)) { double w = p.x * i.g + p.y * i.h + i.i; CGPoint q = {(p.x * i.a + p.y * i.c + i.tx) / w, (p.x * i.b + p.y * i.d + i.ty) / w}; p = q; } }
    return p;
}
static CGRect convr(CGRect r, CALayer *from, CALayer *to) {
    CGPoint a[4] = {r.origin, {CGRectGetMaxX(r), r.origin.y}, {r.origin.x, CGRectGetMaxY(r)}, {CGRectGetMaxX(r), CGRectGetMaxY(r)}};
    double x0 = INFINITY, y0 = INFINITY, x1 = -INFINITY, y1 = -INFINITY;
    for (int i = 0; i < 4; i++) { CGPoint q = conv(a[i], from, to); x0 = fmin(x0, q.x); x1 = fmax(x1, q.x); y0 = fmin(y0, q.y); y1 = fmax(y1, q.y); }
    return CGRectMake(x0, y0, x1 - x0, y1 - y0);
}
- (CGPoint)convertPoint:(CGPoint)p fromLayer:(CALayer *)l { return conv(p, l, self); }
- (CGPoint)convertPoint:(CGPoint)p toLayer:(CALayer *)l { return conv(p, self, l); }
- (CGRect)convertRect:(CGRect)r fromLayer:(CALayer *)l { return convr(r, l, self); }
- (CGRect)convertRect:(CGRect)r toLayer:(CALayer *)l { return convr(r, self, l); }
- (BOOL)containsPoint:(CGPoint)p { return CGRectContainsPoint(_p.bounds, p); }
- (CALayer *)hitTest:(CGPoint)p {
    if (_p.hidden || _p.opacity <= 0.01) return nil;
    clk_mat m = flat(to_super(&_p)), i;
    if (!clk_mat_inv(m, &i)) return nil;
    double w = p.x * i.g + p.y * i.h + i.i;
    CGPoint q = {(p.x * i.a + p.y * i.c + i.tx) / w, (p.x * i.b + p.y * i.d + i.ty) / w};
    BOOL in = [self containsPoint:q];
    if (!in && _p.masksToBounds) return nil;
    for (CALayer *s in _clkSubs.reverseObjectEnumerator) { CALayer *h = [s hitTest:q]; if (h) return h; }
    return in ? self : nil;
}
- (CGRect)visibleRect {
    CGRect r = _p.bounds;
    for (CALayer *s = _clkSuper; s; s = s->_clkSuper) if (s->_p.masksToBounds || !s->_clkSuper) r = CGRectIntersection(r, [self convertRect:s->_p.bounds fromLayer:s]);
    return r;
}
- (void)scrollPoint:(CGPoint)p { [_clkSuper scrollPoint:[self convertPoint:p toLayer:_clkSuper]]; }
- (void)scrollRectToVisible:(CGRect)r { [_clkSuper scrollRectToVisible:[self convertRect:r toLayer:_clkSuper]]; }

/* AppKit (Darling) fragt diese ab; ebenengestützte NSViews gibt es in iOS-Prozessen nicht */
- (id)_context { return nil; }
- (void)_setContext:(id)c {}
- (void)_setSuperLayer:(CALayer *)l {}

#pragma mark - Malen

typedef struct { double now, scale; } CLKPass;
double clk_pass_scale = 1;
static double round_(double v) { return round(v); }
static void paint(CALayer *l, CATransform3D parent, const clk_clip *clip, clk_target *t, double alpha, double time, const CLKPass *pass, BOOL root);

static void corners(const CLKProps *p, NSUInteger mask, float r[4]) {
    float c = (float)fmin(p->cornerRadius, fmin(p->bounds.size.width, p->bounds.size.height) / 2);
    for (int i = 0; i < 4; i++) r[i] = mask >> i & 1 ? c : 0;
}
static void draw_contents(CALayer *l, const CLKProps *p, CLKPixels *im, CGFloat iscale, const clk_clip *clip, clk_target *t, const clk_mat *m, double alpha) {
    CGRect b = p->bounds, cr = p->contentsRect, cc = p->contentsCenter;
    double sx = cr.origin.x * im->w, sy = cr.origin.y * im->h, sw = cr.size.width * im->w, sh = cr.size.height * im->h;
    double w = sw / iscale, h = sh / iscale;   /* natürliche Größe in Punkten */
    NSString *g = l.contentsGravity;
    CGRect d = b;
    if (g != kCAGravityResize && ![g isEqualToString:kCAGravityResize] && w > 0 && h > 0) {
        double k = [g isEqualToString:kCAGravityResizeAspect] ? fmin(b.size.width / w, b.size.height / h)
                 : [g isEqualToString:kCAGravityResizeAspectFill] ? fmax(b.size.width / w, b.size.height / h) : 1;
        d.size = CGSizeMake(w * k, h * k);
        /* Namen meinen Quartz-Richtungen; UIKit-Ebenen sind gespiegelt, "Top" liegt bei y = 0 */
        BOOL left = [g hasSuffix:@"eft"], right = [g hasSuffix:@"ight"], top = [g hasPrefix:@"top"], bot = [g hasPrefix:@"bottom"];
        d.origin.x = left ? b.origin.x : right ? CGRectGetMaxX(b) - d.size.width : CGRectGetMidX(b) - d.size.width / 2;
        d.origin.y = bot ? CGRectGetMaxY(b) - d.size.height : top ? b.origin.y : CGRectGetMidY(b) - d.size.height / 2;
        if (k == 1) { d.origin.x = round(d.origin.x * clk_pass_scale) / clk_pass_scale; d.origin.y = round(d.origin.y * clk_pass_scale) / clk_pass_scale; }
    }
    clk_image ci = {im->px, im->w, im->h, im->w};
    BOOL near = [l.magnificationFilter isEqualToString:kCAFilterNearest];
    double tc[4]; id tint = l->_clkExtra[@"clkTint"];
    if (tint) clk_color(tint, tc);
    if (CGRectEqualToRect(cc, CGRectMake(0, 0, 1, 1))) {
        clk_blit(t, clip, m, &ci, sx, sy, sw, sh, d.origin.x, d.origin.y, d.size.width, d.size.height, NULL, tint ? tc : NULL, alpha, near);
        return;
    }
    /* neun Teile: Ecken in natürlicher Größe, Mitte gedehnt */
    double sl = cc.origin.x * sw, st = cc.origin.y * sh, smw = cc.size.width * sw, smh = cc.size.height * sh;
    double sr = sw - sl - smw, sb = sh - st - smh, kx = fmin(1, d.size.width / fmax(1e-9, (sl + sr) / iscale)), ky = fmin(1, d.size.height / fmax(1e-9, (st + sb) / iscale));
    double SX[4] = {sx, sx + sl, sx + sl + smw, sx + sw}, SY[4] = {sy, sy + st, sy + st + smh, sy + sh};
    double DX[4] = {d.origin.x, d.origin.x + sl / iscale * kx, CGRectGetMaxX(d) - sr / iscale * kx, CGRectGetMaxX(d)};
    double DY[4] = {d.origin.y, d.origin.y + st / iscale * ky, CGRectGetMaxY(d) - sb / iscale * ky, CGRectGetMaxY(d)};
    for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++)
        clk_blit(t, clip, m, &ci, SX[i], SY[j], fmax(SX[i + 1] - SX[i], 0), fmax(SY[j + 1] - SY[j], 0), DX[i], DY[j], DX[i + 1] - DX[i], DY[j + 1] - DY[j],
                 NULL, tint ? tc : NULL, alpha, near);
}
static void draw_shadow(CALayer *l, const CLKProps *p, const float r[4], const clk_clip *clip, clk_target *t, const clk_mat *m, double alpha) {
    double c[4];
    if (p->shadowColor) clk_color(p->shadowColor, c); else { c[0] = c[1] = c[2] = 0; c[3] = 1; }
    c[3] *= p->shadowOpacity;
    CGRect b = p->shadowPath ? CGPathGetBoundingBox((__bridge CGPathRef)p->shadowPath) : p->bounds;
    double s = clk_pass_scale, rad = p->shadowRadius, pad = ceil(rad * 2.5 + 1), cr = r[0];
    if (p->shadowPath && cr <= 0) cr = 0;
    if (!l->_clkShadow || !CGSizeEqualToSize(l->_clkShadowSize, b.size) || l->_clkShadowRad != rad || l->_clkShadowCorner != cr) {
        CLKPixels *q = [[CLKPixels alloc] initWithWidth:(int)ceil((b.size.width + 2 * pad) * s) height:(int)ceil((b.size.height + 2 * pad) * s)];
        if (!q) return;
        clk_target qt = {q->px, q->w, q->h, q->w, 0, 0}; clk_clip qc = {{0, 0, q->w, q->h}, 0, {{0}}};
        clk_mat qm = {s, 0, 0, 0, s, 0, pad * s, pad * s, 1}; double white[4] = {1, 1, 1, 1};
        clk_fill(&qt, &qc, &qm, 0, 0, b.size.width, b.size.height, r, white, 1);
        clk_blur(q->px, q->w, q->h, q->w, rad * s);
        l->_clkShadow = q; l->_clkShadowSize = b.size; l->_clkShadowRad = rad; l->_clkShadowCorner = cr;
    }
    CLKPixels *q = l->_clkShadow; clk_image im = {q->px, q->w, q->h, q->w};
    clk_blit(t, clip, m, &im, 0, 0, q->w, q->h, b.origin.x - pad + p->shadowOffset.width, b.origin.y - pad + p->shadowOffset.height, q->w / s, q->h / s, NULL, c, alpha, false);
}

static void paint_subs(CALayer *l, const CLKProps *p, CATransform3D m, const clk_clip *clip, clk_target *t, double alpha, double time, const CLKPass *pass) {
    if (!l->_clkSubs.count) return;
    if (!CATransform3DIsIdentity(p->sublayerTransform)) {
        CGFloat x = p->bounds.origin.x + p->anchorPoint.x * p->bounds.size.width, y = p->bounds.origin.y + p->anchorPoint.y * p->bounds.size.height;
        m = CATransform3DConcat(CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), p->sublayerTransform), CATransform3DMakeTranslation(x, y, 0)), m);
    }
    NSArray *subs = l->_clkSubs; BOOL z = NO;
    for (CALayer *s in subs) if (s->_p.zPosition != 0) { z = YES; break; }
    if (z) subs = [subs sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(CALayer *a, CALayer *b) {
        return a->_p.zPosition < b->_p.zPosition ? NSOrderedAscending : a->_p.zPosition > b->_p.zPosition ? NSOrderedDescending : NSOrderedSame; }];
    if ([l isKindOfClass:[CAReplicatorLayer class]]) {
        CAReplicatorLayer *r = (id)l; CATransform3D k = CATransform3DIdentity;
        CGFloat x = CGRectGetMidX(p->bounds), y = CGRectGetMidY(p->bounds);
        for (NSInteger i = 0; i < r.instanceCount; i++) {
            CATransform3D n = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), k), CATransform3DMakeTranslation(x, y, 0));
            for (CALayer *s in subs) paint(s, CATransform3DConcat(n, m), clip, t, alpha * fmax(0, 1 + i * r.instanceAlphaOffset), time - i * r.instanceDelay, pass, NO);
            k = CATransform3DConcat(k, r.instanceTransform);
        }
        return;
    }
    for (CALayer *s in subs) paint(s, m, clip, t, alpha, time, pass, NO);
}

static clk_target make_target(clk_irect r) {
    clk_target g = {calloc((size_t)(r.x1 - r.x0) * (r.y1 - r.y0), 4), r.x1 - r.x0, r.y1 - r.y0, r.x1 - r.x0, r.x0, r.y0};
    return g;
}

static void paint(CALayer *l, CATransform3D parent, const clk_clip *clip, clk_target *t, double alpha, double ptime, const CLKPass *pass, BOOL root) {
    double time = (ptime - l->_clkBegin) * l->_clkSpeed + l->_clkTimeOffset;
    if (!l->_clkAnims.count && (l->_p.hidden || l->_p.opacity <= 0)) return;
    CLKProps p; NSMutableDictionary *ex = present(l, &p, time);
    if (p.hidden || p.opacity <= 0.001) return;
    if (root) { p.position = CGPointMake(p.anchorPoint.x * p.bounds.size.width, p.anchorPoint.y * p.bounds.size.height); p.transform = CATransform3DIdentity; }
    CATransform3D m4 = CATransform3DConcat(to_super(&p), parent);
    clk_mat m = flat(m4);
    if (!p.doubleSided && m.a * m.d - m.b * m.c < 0) return;
    alpha *= p.opacity;
    CGRect b = p.bounds;
    clk_irect box = clk_mat_bounds(&m, b.origin.x, b.origin.y, b.size.width, b.size.height);
    clk_irect vis = clk_isect(clk_isect(box, clip->r), (clk_irect){t->ox, t->oy, t->ox + t->w, t->oy + t->h});
    if (p.masksToBounds && clk_iempty(vis)) return;
    float r[4]; corners(&p, l.maskedCorners, r);
    BOOL round = p.cornerRadius > 0, simple = clk_mat_simple(&m);
    BOOL clips = p.masksToBounds, subs = l->_clkSubs.count > 0;
    CATransition *tr = (id)l->_clkAnims[kCATransition];
    BOOL group = l->_clkMask || tr || (alpha < 0.999 && subs && l.allowsGroupOpacity) || (clips && (!simple || clip->n >= CLK_MAXCLIP) && (subs || round));

    clk_clip inner = *clip;
    if (group) {
        clk_irect a = clips ? vis : clk_isect(clip->r, (clk_irect){t->ox, t->oy, t->ox + t->w, t->oy + t->h});
        if (clk_iempty(a)) return;
        clk_target g = make_target(a);
        if (!g.px) return;
        clk_clip gc = {a, 0, {{0}}};
        /* Inhalt ohne Deckkraft in die Gruppe malen */
        CALayer *mask = l->_clkMask;
        if (p.shadowOpacity > 0 && !clips) draw_shadow(l, &p, r, &gc, &g, &m, 1);
        [l clkPaintContent:&p extra:ex radii:r mat:&m clip:&gc target:&g alpha:1];
        clk_clip sc = gc;
        if (clips && simple) { sc.n = 1; sc.rr[0] = (clk_rrect){(float)(b.origin.x * m.a + m.tx), (float)(b.origin.y * m.d + m.ty), (float)(CGRectGetMaxX(b) * m.a + m.tx),
            (float)(CGRectGetMaxY(b) * m.d + m.ty), {(float)(r[0] * m.a), (float)(r[1] * m.a), (float)(r[2] * m.a), (float)(r[3] * m.a)}}; }
        paint_subs(l, &p, m4, &sc, &g, 1, time, pass);
        double c[4]; clk_color(p.borderColor ?: (id)CGColorGetConstantColor(kCGColorBlack), c);
        if (p.borderWidth > 0) clk_stroke(&g, &gc, &m, b.origin.x, b.origin.y, b.size.width, b.size.height, r, p.borderWidth, c, 1);
        if (clips && !simple) {   /* gedrehter Beschnitt: Form als Maske */
            clk_target k = make_target(a); double white[4] = {1, 1, 1, 1};
            clk_fill(&k, &gc, &m, b.origin.x, b.origin.y, b.size.width, b.size.height, r, white, 1);
            for (size_t i = 0; i < (size_t)g.w * g.h; i++) if ((k.px[i] >> 24) != 255) {
                uint32_t A = k.px[i] >> 24, v = g.px[i];
                g.px[i] = ((v >> 24) * A / 255) << 24 | ((v >> 16 & 255) * A / 255) << 16 | ((v >> 8 & 255) * A / 255) << 8 | (v & 255) * A / 255;
            }
            free(k.px);
        }
        clk_target k = {0};
        if (mask) { k = make_target(a); paint(mask, m4, &gc, &k, 1, time, pass, NO); }
        if (tr) clk_transition_blend(tr, time, clip, t, &g, &m, b, alpha);
        else clk_group(t, clip, &g, mask ? &k : NULL, alpha);
        free(k.px); free(g.px);
        return;
    }
    if (p.shadowOpacity > 0 && !clips && (p.shadowPath || p.backgroundColor || p.contents)) draw_shadow(l, &p, r, clip, t, &m, alpha);
    if (clips && (round || subs || p.contents || l->_clkStore)) {
        double x0 = b.origin.x * m.a + m.tx, y0 = b.origin.y * m.d + m.ty, x1 = CGRectGetMaxX(b) * m.a + m.tx, y1 = CGRectGetMaxY(b) * m.d + m.ty;
        BOOL whole = fabs(x0 - round_(x0)) < 1e-3 && fabs(y0 - round_(y0)) < 1e-3 && fabs(x1 - round_(x1)) < 1e-3 && fabs(y1 - round_(y1)) < 1e-3;
        inner.r = clk_isect(inner.r, box);
        if (round || !whole) inner.rr[inner.n++] = (clk_rrect){(float)x0, (float)y0, (float)x1, (float)y1, {(float)(r[0] * m.a), (float)(r[1] * m.a), (float)(r[2] * m.a), (float)(r[3] * m.a)}};
    }
    [l clkPaintContent:&p extra:ex radii:r mat:&m clip:&inner target:t alpha:alpha];
    paint_subs(l, &p, m4, &inner, t, alpha, time, pass);
    if (p.borderWidth > 0) {
        double c[4]; clk_color(p.borderColor ?: (id)CGColorGetConstantColor(kCGColorBlack), c);
        clk_stroke(t, clip, &m, b.origin.x, b.origin.y, b.size.width, b.size.height, r, p.borderWidth, c, alpha);
    }
}
/* Hintergrund und Inhalt; Unterklassen (Form, Verlauf, Unschärfe) erweitern das */
- (void)clkPaintContent:(const CLKProps *)p extra:(NSDictionary *)ex radii:(const float *)r mat:(const clk_mat *)m clip:(const clk_clip *)clip target:(clk_target *)t alpha:(double)alpha {
    CGRect b = p->bounds;
    if (p->backgroundColor) {
        double c[4]; clk_color(p->backgroundColor, c);
        clk_fill(t, clip, m, b.origin.x, b.origin.y, b.size.width, b.size.height, r, c, alpha);
    }
    if (p->contents) {
        id c = p->contents; CGFloat s = _clkStoreScale;
        if ([c isKindOfClass:[CLKPixels class]]) { draw_contents(self, p, c, s, clip, t, m, alpha); return; }
        CLKPixels *px = clk_image_pixels(c);
        if (px) draw_contents(self, p, px, s, clip, t, m, alpha);
    } else if (_clkStore) {
        clk_image im = {_clkStore->px, _clkStore->w, _clkStore->h, _clkStore->w};
        CGFloat s = _clkStoreScale;
        /* ein Puffer, der noch die alte Größe hat, wird gedehnt, solange die Größe animiert wird */
        double w = _clkStore->w / s, h = _clkStore->h / s; BOOL grow = _clkAnims.count && (fabs(w - b.size.width) > 1 || fabs(h - b.size.height) > 1) &&
            [self.contentsGravity isEqualToString:kCAGravityResize];
        clk_blit(t, clip, m, &im, 0, 0, im.w, im.h, b.origin.x, b.origin.y, grow ? b.size.width : w, grow ? b.size.height : h, NULL, NULL, alpha, false);
    }
}

void clk_render(CALayer *root, uint32_t *px, int w, int h, int stride, double scale) {
    if (!root) return;
    double now = CACurrentMediaTime();
    clk_target t = {px, w, h, stride, 0, 0};
    clk_clip c = {{0, 0, w, h}, 0, {{0}}};
    CLKPass pass = {now, scale};
    double save = clk_pass_scale; clk_pass_scale = scale;
    double pt = root->_clkSuper ? clk_layer_time(root->_clkSuper, now) : now;
    paint(root, CATransform3DMakeScale(scale, scale, 1), &c, &t, 1, pt, &pass, YES);
    clk_pass_scale = save;
}
@end

#pragma mark - Unschärfe

@implementation CLKBackdropLayer
- (instancetype)init { if ((self = [super init])) { _blurRadius = 20; _saturation = 1.8; } return self; }
- (instancetype)initWithLayer:(CLKBackdropLayer *)l { if ((self = [super initWithLayer:l])) { _blurRadius = l->_blurRadius; _saturation = l->_saturation; } return self; }
- (void)clkPaintContent:(const CLKProps *)p extra:(NSDictionary *)ex radii:(const float *)r mat:(const clk_mat *)m clip:(const clk_clip *)clip target:(clk_target *)t alpha:(double)alpha {
    CGRect b = p->bounds;
    clk_irect a = clk_isect(clk_isect(clk_mat_bounds(m, b.origin.x, b.origin.y, b.size.width, b.size.height), clip->r), (clk_irect){t->ox, t->oy, t->ox + t->w, t->oy + t->h});
    if (!clk_iempty(a) && _blurRadius > 0) {
        /* verkleinert weichzeichnen: ein Viertel der Kantenlänge genügt und kostet ein Sechzehntel */
        int k = 4, w = (a.x1 - a.x0 + k - 1) / k, h = (a.y1 - a.y0 + k - 1) / k;
        CLKPixels *q = [[CLKPixels alloc] initWithWidth:w height:h];
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            uint32_t s[4] = {0}, n = 0;
            for (int j = 0; j < k; j += 1) for (int i = 0; i < k; i += 1) {
                int X = a.x0 + x * k + i, Y = a.y0 + y * k + j;
                if (X >= a.x1 || Y >= a.y1) continue;
                uint32_t v = t->px[(size_t)(Y - t->oy) * t->stride + (X - t->ox)];
                s[0] += v & 255; s[1] += v >> 8 & 255; s[2] += v >> 16 & 255; s[3] += v >> 24; n++;
            }
            if (n) q->px[y * w + x] = (s[3] / n) << 24 | (s[2] / n) << 16 | (s[1] / n) << 8 | s[0] / n;
        }
        clk_blur(q->px, w, h, w, _blurRadius * clk_pass_scale / k);
        if (_saturation != 1) clk_saturate(q->px, w, h, w, _saturation);
        clk_image im = {q->px, w, h, w};
        clk_mat id_ = {1, 0, 0, 0, 1, 0, 0, 0, 1}; clk_clip c = *clip;
        if (r[0] > 0 && c.n < CLK_MAXCLIP) c.rr[c.n++] = (clk_rrect){(float)(b.origin.x * m->a + m->tx), (float)(b.origin.y * m->d + m->ty), (float)(CGRectGetMaxX(b) * m->a + m->tx),
            (float)(CGRectGetMaxY(b) * m->d + m->ty), {(float)(r[0] * m->a), (float)(r[1] * m->a), (float)(r[2] * m->a), (float)(r[3] * m->a)}};
        clk_blit(t, &c, &id_, &im, 0, 0, (a.x1 - a.x0) / (double)k, (a.y1 - a.y0) / (double)k, a.x0, a.y0, a.x1 - a.x0, a.y1 - a.y0, NULL, NULL, alpha, false);
    }
    [super clkPaintContent:p extra:ex radii:r mat:m clip:clip target:t alpha:alpha];
}
@end
