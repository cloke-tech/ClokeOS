/* Auto Layout: NSLayoutConstraint, Anker, visuelle Formate, UIStackView und die Rechnung mit dem Löser aus macapps/appkit/alsolver.c.
 *
 * Gerechnet wird je "Bereich": Wurzel ist eine Ansicht mit fester Größe (translatesAutoresizingMaskIntoConstraints == YES), beteiligt sind
 * die Unteransichten ohne eigene Lage (NO), so weit die Kette reicht. Alles außerhalb zählt mit seiner jetzigen Lage als Konstante. So
 * bleibt jede Rechnung klein, eine Tabellenzelle zum Beispiel kostet nur ihre eigenen Bedingungen. */
#import "UK.h"
#include "../../macapps/appkit/alsolver.h"

@interface NSLayoutConstraint () { @public __weak id _a, _b; __unsafe_unretained id _ra, _rb; NSLayoutAttribute _aa, _ab; NSLayoutRelation _rel; CGFloat _mul, _con; UILayoutPriority _pri; BOOL _on; __weak UIView *_holder; }
@end
static char k_refs;      /* Ansicht/Hilfe -> Bedingungen, die sie nennen */
static NSMutableArray *refs(id o, BOOL make) { NSMutableArray *a = objc_getAssociatedObject(o, &k_refs); if (!a && make) { a = [NSMutableArray array]; objc_setAssociatedObject(o, &k_refs, a, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } return a; }
static UIView *view_of(id o) { return [o isKindOfClass:[UILayoutGuide class]] ? ((UILayoutGuide *)o).owningView : [o isKindOfClass:[UIView class]] ? o : nil; }
NSArray *uk_held(UIView *v) { NSMutableArray *r = [NSMutableArray array]; for (NSLayoutConstraint *c in [v ukConstraintList]) if (c->_a) [r addObject:c]; return r; }
static UIView *common(UIView *a, UIView *b) { if (!b) return a; for (UIView *p = a; p; p = p.superview) if ([b isDescendantOfView:p]) return p; return nil; }

@implementation NSLayoutConstraint
+ (instancetype)constraintWithItem:(id)a attribute:(NSLayoutAttribute)x relatedBy:(NSLayoutRelation)r toItem:(id)b attribute:(NSLayoutAttribute)y multiplier:(CGFloat)m constant:(CGFloat)k {
    NSLayoutConstraint *c = [[self alloc] init]; c->_a = a; c->_b = b; c->_aa = x; c->_ab = b ? y : 0; c->_rel = r; c->_mul = b && y ? m : 0; if (b && !y) c->_b = nil; c->_con = k; c->_pri = 1000; return c;
}
- (instancetype)init { if ((self = [super init])) { _pri = 1000; _mul = 1; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c {
    if (!(self = [self init])) return nil;
#define I(k) ([c containsValueForKey:k] ? [c decodeIntegerForKey:k] : 0)
    _aa = I(@"NSFirstAttribute"); _ab = I(@"NSSecondAttribute"); _rel = I(@"NSRelation"); _a = [c decodeObjectForKey:@"NSFirstItem"]; _b = [c containsValueForKey:@"NSSecondItem"] ? [c decodeObjectForKey:@"NSSecondItem"] : nil;
    if ([c containsValueForKey:@"NSFirstAttributeV2"]) _aa = I(@"NSFirstAttributeV2"); if ([c containsValueForKey:@"NSSecondAttributeV2"]) _ab = I(@"NSSecondAttributeV2");
    _con = [c containsValueForKey:@"NSConstantV2"] ? [c decodeDoubleForKey:@"NSConstantV2"] : [c containsValueForKey:@"NSConstant"] ? [c decodeDoubleForKey:@"NSConstant"] : 0;
    if ([c containsValueForKey:@"NSSymbolicConstant"] && !_con) { NSString *s = [c decodeObjectForKey:@"NSSymbolicConstant"]; if ([s isKindOfClass:[NSString class]]) _con = [s rangeOfString:@"CONTAINER"].location != NSNotFound || [s rangeOfString:@"anvas"].location != NSNotFound ? 20 : 8; }
    _mul = [c containsValueForKey:@"NSMultiplier"] ? [c decodeDoubleForKey:@"NSMultiplier"] : _b ? 1 : 0; if ([c containsValueForKey:@"NSPriority"]) _pri = [c decodeDoubleForKey:@"NSPriority"]; if ([c containsValueForKey:@"NSLayoutIdentifier"]) self.identifier = [c decodeObjectForKey:@"NSLayoutIdentifier"];
    if (!_a) return self; return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (id)firstItem { return _a; } - (id)secondItem { return _b; } - (NSLayoutAttribute)firstAttribute { return _aa; } - (NSLayoutAttribute)secondAttribute { return _ab; } - (NSLayoutRelation)relation { return _rel; } - (CGFloat)multiplier { return _mul; }
static id anchor_for(id i, NSLayoutAttribute a) { Class c = a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight ? [NSLayoutDimension class] : a == NSLayoutAttributeTop || a == NSLayoutAttributeBottom || a == NSLayoutAttributeCenterY || a >= 11 ? [NSLayoutYAxisAnchor class] : [NSLayoutXAxisAnchor class]; return ((id (*)(id, SEL, id, NSInteger))objc_msgSend)(c, @selector(ukItem:attr:), i, a); }
- (NSLayoutAnchor *)firstAnchor { return anchor_for(_a, _aa); } - (NSLayoutAnchor *)secondAnchor { return _b ? anchor_for(_b, _ab) : nil; }
- (CGFloat)constant { return _con; } - (void)setConstant:(CGFloat)k { if (k == _con) return; _con = k; [self ukTouch]; }
- (UILayoutPriority)priority { return _pri; } - (void)setPriority:(UILayoutPriority)p { if (p == _pri) return; _pri = p; [self ukTouch]; }
- (void)ukTouch { if (!_on) return; [view_of(_a) ukConstraintsChanged]; if (_b) [view_of(_b) ukConstraintsChanged]; }
- (BOOL)isActive { return _on; }
- (void)setActive:(BOOL)on {
    if (on == _on) return;
    if (on) {
        UIView *a = view_of(_a), *b = view_of(_b), *h = common(a, b); if (!h) { if (_b && _a) NSLog(@"NSLayoutConstraint: ohne gemeinsame Oberansicht: %@", self); return; }
        _on = YES; _holder = h; [[h ukConstraintList] addObject:self]; _ra = _a; _rb = _b; [refs(_a, YES) addObject:self]; if (_b && _b != _a) [refs(_b, YES) addObject:self]; [self ukTouch];
    } else {
        NSLayoutConstraint *me = self; [self ukTouch]; _on = NO; [[_holder ukConstraintList] removeObjectIdenticalTo:me]; if (_a) [refs(_a, NO) removeObjectIdenticalTo:me]; if (_b) [refs(_b, NO) removeObjectIdenticalTo:me]; _holder = nil;
    }
}
+ (void)activateConstraints:(NSArray *)a { for (NSLayoutConstraint *c in a) c.active = YES; } + (void)deactivateConstraints:(NSArray *)a { for (NSLayoutConstraint *c in [a copy]) c.active = NO; }
static NSString *an(NSLayoutAttribute a) { static const char *n[] = {"", "left", "right", "top", "bottom", "leading", "trailing", "width", "height", "centerX", "centerY", "lastBaseline", "firstBaseline", "leftMargin", "rightMargin", "topMargin", "bottomMargin", "leadingMargin", "trailingMargin", "centerXMargin", "centerYMargin"}; return a >= 0 && a <= 20 ? @(n[a]) : @"?"; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSLayoutConstraint:%p %@:%p.%@ %s %@%@ * %g + %g @%g>", self, [_a class], _a, an(_aa), _rel < 0 ? "<=" : _rel ? ">=" : "==", _b ? [NSString stringWithFormat:@"%@:%p.", [_b class], _b] : @"", an(_ab), _mul, _con, _pri]; }

/* Visuelles Format: H:|-[a(>=20,==b@750)]-(8)-[b]-| */
typedef struct { const char *p; __unsafe_unretained NSDictionary *metrics, *views; BOOL bad; } VF;
static void ws(VF *f) { while (*f->p == ' ') f->p++; }
static NSString *ident(VF *f) { const char *s = f->p; while (isalnum(*f->p) || *f->p == '_' || *f->p == '.') f->p++; return [[NSString alloc] initWithBytes:s length:f->p - s encoding:NSUTF8StringEncoding]; }
typedef struct { NSLayoutRelation r; double c; __unsafe_unretained id v; double pri; } VP;
static int preds(VF *f, VP *o, int max) {   /* nach '(' oder eine einfache Zahl */
    int n = 0; BOOL par = *f->p == '('; if (par) f->p++;
    do {
        ws(f); VP x = {NSLayoutRelationEqual, 0, nil, 1000};
        if (!strncmp(f->p, "==", 2)) f->p += 2; else if (!strncmp(f->p, ">=", 2)) { x.r = NSLayoutRelationGreaterThanOrEqual; f->p += 2; } else if (!strncmp(f->p, "<=", 2)) { x.r = NSLayoutRelationLessThanOrEqual; f->p += 2; }
        ws(f); char *e; if (isdigit(*f->p) || *f->p == '-' || *f->p == '.') { x.c = strtod(f->p, &e); f->p = e; } else { NSString *i = ident(f); id v = f->views[i]; if (v) x.v = v; else if (f->metrics[i]) x.c = [f->metrics[i] doubleValue]; else { f->bad = YES; return n; } }
        if (*f->p == '@') { f->p++; if (isdigit(*f->p)) { x.pri = strtod(f->p, &e); f->p = e; } else x.pri = [f->metrics[ident(f)] doubleValue]; }
        if (n < max) o[n++] = x; ws(f);
    } while (par && *f->p == ',' && f->p++);
    if (par) { if (*f->p == ')') f->p++; else f->bad = YES; } return n;
}
+ (NSArray<NSLayoutConstraint *> *)constraintsWithVisualFormat:(NSString *)s options:(NSLayoutFormatOptions)opt metrics:(NSDictionary *)m views:(NSDictionary *)views {
    VF f = {s.UTF8String, m, views, NO}; BOOL V = NO; if (!strncmp(f.p, "H:", 2)) f.p += 2; else if (!strncmp(f.p, "V:", 2)) { f.p += 2; V = YES; }
    NSMutableArray *r = [NSMutableArray array]; UIView *sup = [views.allValues.firstObject isKindOfClass:[UIView class]] ? [views.allValues.firstObject superview] : nil; for (id v in views.allValues) if ([v isKindOfClass:[UIView class]] && [v superview]) { sup = [v superview]; break; }
    NSLayoutAttribute lead = V ? NSLayoutAttributeTop : NSLayoutAttributeLeading, trail = V ? NSLayoutAttributeBottom : NSLayoutAttributeTrailing, size = V ? NSLayoutAttributeHeight : NSLayoutAttributeWidth;
    id prev = nil; BOOL prevSup = NO, conn = NO; VP gap[8]; int ng = 0; NSMutableArray *all = [NSMutableArray array];
    while (*f.p && !f.bad) {
        ws(&f); char ch = *f.p;
        if (ch == '|') { f.p++; if (!prev) { prev = sup; prevSup = YES; ng = 0; conn = NO; continue; }
            if (conn && !ng) { gap[0] = (VP){0, 20, nil, 1000}; ng = 1; } if (!conn) { gap[0] = (VP){0, 0, nil, 1000}; ng = 1; }
            for (int i = 0; i < ng; i++) { NSLayoutConstraint *c = [self constraintWithItem:sup attribute:trail relatedBy:gap[i].r toItem:prev attribute:trail multiplier:1 constant:gap[i].c]; c.priority = gap[i].pri; [r addObject:c]; } break; }
        if (ch == '-') { f.p++; conn = YES; ng = 0; if (*f.p != '[' && *f.p != '|' && *f.p != '-') { ng = preds(&f, gap, 8); } if (*f.p == '-') f.p++; continue; }
        if (ch == '[') {
            f.p++; NSString *n = ident(&f); id v = views[n]; if (!v) { f.bad = YES; break; } if ([v isKindOfClass:[UIView class]] && [v superview]) { if (prevSup && prev != [v superview]) prev = [v superview]; sup = [v superview]; }
            if (*f.p == '(') { VP d[8]; int k = preds(&f, d, 8); for (int i = 0; i < k; i++) { NSLayoutConstraint *c = d[i].v ? [self constraintWithItem:v attribute:size relatedBy:d[i].r toItem:d[i].v attribute:size multiplier:1 constant:0] : [self constraintWithItem:v attribute:size relatedBy:d[i].r toItem:nil attribute:0 multiplier:1 constant:d[i].c]; c.priority = d[i].pri; [r addObject:c]; } }
            if (*f.p == ']') f.p++; else { f.bad = YES; break; }
            if (prev) { if (conn && !ng) { gap[0] = (VP){0, prevSup ? 20 : 8, nil, 1000}; ng = 1; } if (!conn) { gap[0] = (VP){0, 0, nil, 1000}; ng = 1; }
                for (int i = 0; i < ng; i++) { NSLayoutConstraint *c = [self constraintWithItem:v attribute:lead relatedBy:gap[i].r toItem:prev attribute:prevSup ? lead : trail multiplier:1 constant:gap[i].c]; c.priority = gap[i].pri; [r addObject:c]; } }
            [all addObject:v]; prev = v; prevSup = NO; conn = NO; ng = 0; continue;
        }
        f.bad = YES;
    }
    if (f.bad) [NSException raise:NSInvalidArgumentException format:@"Unable to parse constraint format: %@ (%s)", s, f.p];
    static const struct { NSUInteger o; NSLayoutAttribute a; } al[] = {{NSLayoutFormatAlignAllLeft, 1}, {NSLayoutFormatAlignAllRight, 2}, {NSLayoutFormatAlignAllTop, 3}, {NSLayoutFormatAlignAllBottom, 4}, {NSLayoutFormatAlignAllLeading, 5}, {NSLayoutFormatAlignAllTrailing, 6}, {NSLayoutFormatAlignAllCenterX, 9}, {NSLayoutFormatAlignAllCenterY, 10}, {NSLayoutFormatAlignAllLastBaseline, 11}, {NSLayoutFormatAlignAllFirstBaseline, 12}};
    for (int k = 0; k < 10; k++) if (opt & al[k].o) for (NSUInteger i = 1; i < all.count; i++) [r addObject:[self constraintWithItem:all[i] attribute:al[k].a relatedBy:0 toItem:all[i - 1] attribute:al[k].a multiplier:1 constant:0]];
    return r;
}
@end
void uk_drop(UIView *from, UIView *gone) {   /* gone verlässt from: Bedingungen über diese Grenze enden */
    for (UIView *h = from; h; h = h.superview) for (NSLayoutConstraint *c in [[h ukConstraintList] copy]) { UIView *a = view_of(c->_a), *b = view_of(c->_b); if (!a || (b == nil && c->_rb) || [a isDescendantOfView:gone] || (b && [b isDescendantOfView:gone])) c.active = NO; }
}
NSDictionary *_NSDictionaryOfVariableBindings(NSString *s, id first, ...) { NSMutableDictionary *d = [NSMutableDictionary dictionary]; va_list ap; va_start(ap, first); id v = first; for (NSString *k in [s componentsSeparatedByString:@","]) { NSString *n = [k stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; if (v) d[n] = v; v = va_arg(ap, id); } va_end(ap); return d; }

#pragma mark - Anker

@implementation NSLayoutAnchor { @public __weak id _i; NSLayoutAttribute _at; }
+ (id)ukItem:(id)i attr:(NSInteger)a { NSLayoutAnchor *x = [[self alloc] init]; x->_i = i; x->_at = a; return x; }
- (id)copyWithZone:(NSZone *)z { return self; } - (instancetype)initWithCoder:(NSCoder *)c { return [super init]; } - (void)encodeWithCoder:(NSCoder *)c {}
- (NSString *)name { return an(_at); } - (id)item { return _i; } - (BOOL)hasAmbiguousLayout { return NO; } - (NSArray *)constraintsAffectingLayout { return @[]; }
static NSLayoutConstraint *mk(NSLayoutAnchor *a, NSLayoutRelation r, NSLayoutAnchor *b, double m, double k) { return [NSLayoutConstraint constraintWithItem:a->_i attribute:a->_at relatedBy:r toItem:b ? b->_i : nil attribute:b ? b->_at : 0 multiplier:m constant:k]; }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)b { return mk(self, 0, b, 1, 0); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)b { return mk(self, 1, b, 1, 0); } - (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)b { return mk(self, -1, b, 1, 0); }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)b constant:(CGFloat)k { return mk(self, 0, b, 1, k); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)b constant:(CGFloat)k { return mk(self, 1, b, 1, k); } - (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)b constant:(CGFloat)k { return mk(self, -1, b, 1, k); }
- (NSLayoutConstraint *)constraintEqualToSystemSpacingAfterAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, 0, b, 1, 8 * m); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, 1, b, 1, 8 * m); } - (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, -1, b, 1, 8 * m); }
- (NSLayoutConstraint *)constraintEqualToSystemSpacingBelowAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, 0, b, 1, 8 * m); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, 1, b, 1, 8 * m); } - (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutAnchor *)b multiplier:(CGFloat)m { return mk(self, -1, b, 1, 8 * m); }
- (NSLayoutDimension *)anchorWithOffsetToAnchor:(NSLayoutAnchor *)b { UIView *o = view_of(_i); UILayoutGuide *g = [UILayoutGuide new]; [o addLayoutGuide:g]; BOOL y = [self isKindOfClass:[NSLayoutYAxisAnchor class]]; (y ? [g.topAnchor constraintEqualToAnchor:(id)self] : [g.leadingAnchor constraintEqualToAnchor:(id)self]).active = YES; (y ? [g.bottomAnchor constraintEqualToAnchor:(id)b] : [g.trailingAnchor constraintEqualToAnchor:(id)b]).active = YES; return y ? g.heightAnchor : g.widthAnchor; }
@end
@implementation NSLayoutXAxisAnchor @end
@implementation NSLayoutYAxisAnchor @end
@implementation NSLayoutDimension
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)k { return mk(self, 0, nil, 0, k); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)k { return mk(self, 1, nil, 0, k); } - (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)k { return mk(self, -1, nil, 0, k); }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m { return mk(self, 0, b, m, 0); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m { return mk(self, 1, b, m, 0); } - (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m { return mk(self, -1, b, m, 0); }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m constant:(CGFloat)k { return mk(self, 0, b, m, k); } - (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m constant:(CGFloat)k { return mk(self, 1, b, m, k); } - (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)b multiplier:(CGFloat)m constant:(CGFloat)k { return mk(self, -1, b, m, k); }
@end

#pragma mark - Rechnung

/* x, y, w, h je Beteiligtem; feste haben Zahlen statt Variablen. sp: Koordinatenraum (Beteiligter einer Rollansicht: deren Inhalt), -1 Wurzel */
typedef struct { __unsafe_unretained id o; int v[4]; double c[4]; BOOL fixed, wrap, posfix; int sp; int content[2]; double iw, ih, off[2]; } UKPart;
typedef struct { al_solver *s; UKPart *p; int n, cap; __unsafe_unretained UIView *root; BOOL fit; CFMutableDictionaryRef idx; } UKReg;
typedef struct { int n, v[8]; double k[8], c; } Expr;
static int find(UKReg *r, id o) { const void *v; return CFDictionaryGetValueIfPresent(r->idx, (__bridge const void *)o, &v) ? (int)(intptr_t)v : -1; }
static int add(UKReg *r, id o, int sp) { if (r->n == r->cap) r->p = realloc(r->p, sizeof(UKPart) * (r->cap = r->cap * 2 + 16)); UKPart *p = &r->p[r->n]; memset(p, 0, sizeof *p); p->o = o; p->sp = sp; p->iw = p->ih = -1; p->content[0] = p->content[1] = -1; CFDictionarySetValue(r->idx, (__bridge const void *)o, (void *)(intptr_t)r->n); return r->n++; }
static void vars(UKReg *r, int i) { for (int k = 0; k < 4; k++) r->p[i].v[k] = al_var(r->s); for (int k = 2; k < 4; k++) { int v = r->p[i].v[k]; double c = 1; al_add(r->s, 1, &v, &c, 0, AL_GE, 1000); } }
static void content(UKReg *r, int i) { UIScrollView *s = r->p[i].o; for (int k = 0; k < 2; k++) { int v = r->p[i].content[k] = al_var(r->s); double c = 1; al_add(r->s, 1, &v, &c, 0, AL_GE, 1000); } r->p[i].off[0] = s.bounds.origin.x; r->p[i].off[1] = s.bounds.origin.y; }
static void collect(UKReg *r, UIView *v, int me) {
    int sp = [v isKindOfClass:[UIScrollView class]] ? me : r->p[me].sp; BOOL scroll = sp == me && [v isKindOfClass:[UIScrollView class]]; BOOL has = uk_layout_has(v);
    if (scroll && has) content(r, me);
    for (UIView *s in v.subviews) {
        if (s.ukUsesSolver) { int i = add(r, s, scroll ? me : sp); vars(r, i); collect(r, s, i); }
        else if (me || !scroll) { int i = add(r, s, scroll ? me : sp); r->p[i].fixed = YES; CGRect f = s.frame; r->p[i].c[0] = f.origin.x; r->p[i].c[1] = f.origin.y; r->p[i].c[2] = f.size.width; r->p[i].c[3] = f.size.height; r->p[i].posfix = scroll; if (!scroll && me) { r->p[i].posfix = NO; } else r->p[i].posfix = YES; if (!r->p[i].posfix) { /* Lage relativ zur Oberansicht */ r->p[i].v[0] = me; } }
        else { int i = add(r, s, me); r->p[i].fixed = r->p[i].posfix = YES; CGRect f = s.frame; r->p[i].c[0] = f.origin.x; r->p[i].c[1] = f.origin.y; r->p[i].c[2] = f.size.width; r->p[i].c[3] = f.size.height; }
    }
    for (UILayoutGuide *g in [v ukGuides]) if (!g.ukKind) { int i = add(r, g, scroll ? me : sp); vars(r, i); }
}
static void term(Expr *e, int v, double k) { e->v[e->n] = v; e->k[e->n++] = k; }
/* Kante k (0 x, 1 y) bzw. Größe (2 b, 3 h) eines Beteiligten in seinem Raum */
static void part_expr(UKReg *r, int i, int k, double m, Expr *e) {
    UKPart *p = &r->p[i];
    if (!p->fixed) { term(e, p->v[k], m); return; }
    e->c += m * p->c[k]; if (k < 2 && !p->posfix) part_expr(r, p->v[0], k, m, e);
}
static void to_space(UKReg *r, int from, int to, int k, double m, Expr *e) {   /* Position aus Raum from nach Raum to */
    if (from == to || k > 1) return;
    /* hinaus: Inhalt -> Rahmen der Rollansicht */
    int d = 0; for (int s = from; s >= 0 && d < 20; s = r->p[s].sp == s ? -1 : r->p[s].sp, d++) { if (s == to) return; part_expr(r, s, k, m, e); e->c -= m * r->p[s].off[k]; if (r->p[s].sp == to) return; if (r->p[s].sp == s) break; }
}
static BOOL expr(UKReg *r, id o, NSLayoutAttribute a, double m, int space, Expr *e, int *sp) {
    int i = find(r, o); double in[4] = {0, 0, 0, 0}; BOOL guide = [o isKindOfClass:[UILayoutGuide class]]; int cont = 0; UIView *v = view_of(o);
    if (a >= NSLayoutAttributeLeftMargin) { UIEdgeInsets q = v.layoutMargins; in[0] = q.top; in[1] = q.left; in[2] = q.bottom; in[3] = q.right; static const int mp[] = {1, 2, 3, 4, 5, 6, 9, 10}; a = mp[a - 13]; }
    if (i < 0 && guide) {
        i = find(r, v); int kind = ((UILayoutGuide *)o).ukKind; UIEdgeInsets q = kind == 1 ? v.safeAreaInsets : kind == 2 || kind == 3 ? v.layoutMargins : UIEdgeInsetsZero;
        if (kind == 3) { CGFloat x = (v.bounds.size.width - q.left - q.right - 672) / 2; if (x > 0) { q.left += x; q.right += x; } } if (kind == 6) q = UIEdgeInsetsMake(fmax(0, v.bounds.size.height - v.safeAreaInsets.bottom), 0, 0, 0);
        in[0] = q.top; in[1] = q.left; in[2] = q.bottom; in[3] = q.right; if (kind == 4) cont = 1; if (kind == 5) cont = -1;
    } else if (i >= 0 && !guide && [o isKindOfClass:[UIScrollView class]] && r->p[i].content[0] >= 0 && space == -2) cont = 1;
    Expr t = {0}; int s; int ax = a == 3 || a == 4 || a == 10 || a == 11 || a == 12; double base = 0;
    if (a == 11) { base = -[v ukBaseline:YES]; a = 4; } else if (a == 12) { base = [v ukBaseline:NO]; a = 3; }
    if (i >= 0) {
        UKPart *p = &r->p[i]; BOOL c = cont > 0 && p->content[0] >= 0; s = c ? i : p->sp;
#define POS(k, q) do { if (!c) part_expr(r, i, k, q, &t); } while (0)
#define SIZ(k, q) do { if (c) term(&t, p->content[k], q); else part_expr(r, i, 2 + k, q, &t); } while (0)
        if (a == 7) { SIZ(0, m); t.c -= m * (in[1] + in[3]); } else if (a == 8) { SIZ(1, m); t.c -= m * (in[0] + in[2]); }
        else { BOOL end = a == 2 || a == 4 || a == 6, mid = a == 9 || a == 10; POS(ax, m); if (end) SIZ(ax, m); if (mid) SIZ(ax, m / 2);
            double lo = ax ? in[0] : in[1], hi = ax ? in[2] : in[3]; t.c += m * (mid ? (lo - hi) / 2 : end ? -hi : lo); }
    } else {   /* außerhalb des Bereichs: jetzige Lage */
        s = -1; CGRect f = guide ? ((UILayoutGuide *)o).layoutFrame : v.bounds; f = UIEdgeInsetsInsetRect(f, UIEdgeInsetsMake(in[0], in[1], in[2], in[3]));
        if (r->fit && [r->root isDescendantOfView:v]) { term(&t, 0, 0); t.n = 0; Expr u = {0}; if (a == 7 || a == 8) { part_expr(r, 0, a == 7 ? 2 : 3, m, &u); u.c += m * (a == 7 ? f.size.width - v.bounds.size.width : f.size.height - v.bounds.size.height); } else { BOOL end = a == 2 || a == 4 || a == 6, mid = a == 9 || a == 10; part_expr(r, 0, ax, m, &u); if (end || mid) part_expr(r, 0, 2 + ax, mid ? m / 2 : m, &u); double lo = ax ? f.origin.y : f.origin.x, hi = ax ? v.bounds.size.height - CGRectGetMaxY(f) : v.bounds.size.width - CGRectGetMaxX(f); u.c += m * (end ? -hi : mid ? (lo - hi) / 2 : lo); } t = u; }
        else { f = [r->root convertRect:f fromView:v]; double q = a == 7 ? f.size.width : a == 8 ? f.size.height : a == 3 ? f.origin.y : a == 4 ? CGRectGetMaxY(f) : a == 9 ? CGRectGetMidX(f) : a == 10 ? CGRectGetMidY(f) : a == 2 || a == 6 ? CGRectGetMaxX(f) : f.origin.x; t.c += m * q; if ([r->root isKindOfClass:[UIScrollView class]]) s = 0; }
    }
    if (a != 7 && a != 8) t.c += m * base;
    if (sp) *sp = s;
    for (int k = 0; k < t.n && e->n < 8; k++) term(e, t.v[k], t.k[k]); e->c += t.c; return YES;
}
static BOOL inside(id o, UIScrollView *s) { UIView *v = view_of(o); return v && ((v != s && [v isDescendantOfView:s]) || (v == s && [o isKindOfClass:[UILayoutGuide class]] && ((UILayoutGuide *)o).ukKind == 0)); }
static int g_trace = -1;
static void apply(UKReg *r, NSLayoutConstraint *c) {
    id a = c->_a, b = c->_b; if (!a || (c->_ab && !b)) return; UIView *va = view_of(a), *vb = view_of(b); if (!va || (b && !vb)) return;
    Expr e = {0}, f = {0}; int sa = -1, sb = -1; int spa = 0, spb = 0;
    /* Rollansicht, von ihrem Inhalt aus gesehen: Kanten meinen den Inhalt, Breite und Höhe den Rahmen */
    BOOL pa = c->_aa != 7 && c->_aa != 8, pb = c->_ab != 7 && c->_ab != 8;
    if (b && pa && [a isKindOfClass:[UIScrollView class]] && inside(b, a)) spa = -2; if (b && pb && [b isKindOfClass:[UIScrollView class]] && inside(a, b)) spb = -2;
    expr(r, a, c->_aa, 1, spa, &e, &sa); if (b) expr(r, b, c->_ab, c->_mul, spb, &f, &sb);
    int ax = c->_aa == 3 || c->_aa == 4 || c->_aa == 10 || c->_aa == 11 || c->_aa == 12 || c->_aa == 15 || c->_aa == 16 || c->_aa == 20;
    if (b && pa && pb && sa != sb) { int da = 0, db = 0; for (int s = sa; s >= 0 && da < 20; da++) s = r->p[s].sp == s ? -1 : r->p[s].sp; for (int s = sb; s >= 0 && db < 20; db++) s = r->p[s].sp == s ? -1 : r->p[s].sp; if (da >= db) to_space(r, sa, sb, ax, 1, &e); else to_space(r, sb, sa, ax, c->_mul, &f); }
    Expr t = e; t.c -= f.c + c->_con; for (int k = 0; k < f.n; k++) { int q = 0; for (; q < t.n; q++) if (t.v[q] == f.v[k]) { t.k[q] -= f.k[k]; break; } if (q == t.n && t.n < 8) term(&t, f.v[k], -f.k[k]); }
    int n = 0; for (int k = 0; k < t.n; k++) if (fabs(t.k[k]) > 1e-9) { t.v[n] = t.v[k]; t.k[n++] = t.k[k]; } if (!n) return;
    if (al_add(r->s, n, t.v, t.k, t.c, c->_rel < 0 ? AL_LE : c->_rel ? AL_GE : AL_EQ, c->_pri) < 0 && g_trace) fprintf(stderr, "[clokeos-uikit] unerfüllbar: %s\n", c.description.UTF8String);
}
static void size_con(UKReg *r, int v, double k, int op, double pri) { double c = 1; al_add(r->s, 1, &v, &c, -k, op, pri); }
static BOOL wraps(id o) { return ([o isKindOfClass:[UILabel class]] && ((UILabel *)o).numberOfLines != 1) || ([o isKindOfClass:[UITextView class]] && !((UITextView *)o).scrollEnabled); }
static void solve(UKReg *r, UIView *root, CGSize target, double ph, double pv, CGSize *out) {
    if (g_trace < 0) g_trace = getenv("CLOKE_AL_TRACE") != NULL;
    NSMapTable *sizes = nil; int passes = 1;
    for (int pass = 0; pass < passes && pass < 3; pass++) {
        double *keep = NULL; int kn = r->n; if (pass) { keep = malloc(sizeof(double) * kn * 2); for (int i = 0; i < kn; i++) { keep[i * 2] = r->p[i].iw; keep[i * 2 + 1] = r->p[i].ih; } }
        r->n = 0; CFDictionaryRemoveAllValues(r->idx); r->s = al_new(); int z = add(r, root, -1);
        if (r->fit) { r->p[z].v[0] = al_var(r->s); r->p[z].v[1] = al_var(r->s); r->p[z].v[2] = al_var(r->s); r->p[z].v[3] = al_var(r->s); size_con(r, r->p[z].v[0], 0, AL_EQ, 1000); size_con(r, r->p[z].v[1], 0, AL_EQ, 1000); size_con(r, r->p[z].v[2], 0, AL_GE, 1000); size_con(r, r->p[z].v[3], 0, AL_GE, 1000); size_con(r, r->p[z].v[2], target.width, AL_EQ, ph); size_con(r, r->p[z].v[3], target.height, AL_EQ, pv); }
        else { r->p[z].fixed = r->p[z].posfix = YES; CGSize b = root.bounds.size; r->p[z].c[2] = b.width; r->p[z].c[3] = b.height; if ([root isKindOfClass:[UIScrollView class]]) { r->p[z].c[0] = root.bounds.origin.x; r->p[z].c[1] = root.bounds.origin.y; } }
        collect(r, root, z); if (r->p[z].content[0] >= 0) r->p[z].off[0] = r->p[z].off[1] = 0;
        NSMutableSet *seen = [NSMutableSet set]; NSMutableArray *cs = [NSMutableArray array];
        for (int i = 0; i < r->n; i++) {
            id o = r->p[i].o; BOOL g = [o isKindOfClass:[UILayoutGuide class]];
            if (!r->p[i].fixed || r->fit || i == 0) for (NSLayoutConstraint *c in refs(o, NO)) if (c->_on && ![seen containsObject:c]) { [seen addObject:c]; [cs addObject:c]; }
            if (g) continue; UIView *v = o;
            if (r->p[i].fixed && i) continue;
            if ([v respondsToSelector:@selector(ukImplicit)]) for (NSLayoutConstraint *c in ((NSArray * (*)(id, SEL))objc_msgSend)(v, @selector(ukImplicit))) [cs addObject:c];
        }
        [cs sortUsingComparator:^NSComparisonResult(NSLayoutConstraint *a, NSLayoutConstraint *b) { return a->_pri > b->_pri ? NSOrderedAscending : a->_pri < b->_pri ? NSOrderedDescending : NSOrderedSame; }];
        for (NSLayoutConstraint *c in cs) apply(r, c);
        for (int i = r->fit ? 0 : 1; i < r->n; i++) {
            UKPart *p = &r->p[i]; if (p->fixed || [p->o isKindOfClass:[UILayoutGuide class]]) continue; UIView *v = p->o; if (i == 0 && [v respondsToSelector:@selector(ukImplicit)]) continue;
            CGSize k; if (pass && i < kn && keep[i * 2] > -1.5) k = CGSizeMake(keep[i * 2], keep[i * 2 + 1]); else { if (wraps(v)) [v ukSetWrapWidth:0]; k = v.intrinsicContentSize; }
            if (pass && wraps(v)) { NSNumber *w = [sizes objectForKey:v]; if (w) { [v ukSetWrapWidth:w.doubleValue]; k.height = v.intrinsicContentSize.height; } }
            p->iw = k.width; p->ih = k.height;
            if (k.width >= 0) { size_con(r, p->v[2], k.width, AL_LE, [v contentHuggingPriorityForAxis:0]); size_con(r, p->v[2], k.width, AL_GE, [v contentCompressionResistancePriorityForAxis:0]); }
            if (k.height >= 0) { size_con(r, p->v[3], k.height, AL_LE, [v contentHuggingPriorityForAxis:1]); size_con(r, p->v[3], k.height, AL_GE, [v contentCompressionResistancePriorityForAxis:1]); }
        }
        free(keep);
        for (int i = r->fit ? 0 : 1; i < r->n; i++) { UKPart *p = &r->p[i]; if (p->fixed || !wraps(p->o)) continue; double w = al_value(r->s, p->v[2]), had = [[sizes objectForKey:p->o] doubleValue]; if (w + .5 < p->iw || (had && fabs(had - w) > .5)) { if (!sizes) sizes = [NSMapTable strongToStrongObjectsMapTable]; [sizes setObject:@(w) forKey:p->o]; if (passes < pass + 2) passes = pass + 2; } }
        if (pass + 1 < passes && pass + 1 < 3) { al_free(r->s); r->s = NULL; }
    }
    if (out) *out = CGSizeMake(al_value(r->s, r->p[0].v[2]), al_value(r->s, r->p[0].v[3]));
}
static void finish(UKReg *r) { if (r->s) al_free(r->s); free(r->p); CFRelease(r->idx); }
void uk_layout_solve(UIView *root) {
    UKReg r = {.root = root, .idx = CFDictionaryCreateMutable(NULL, 0, NULL, NULL)}; solve(&r, root, CGSizeZero, 0, 0, NULL);
    double (*q)[4] = calloc(r.n, sizeof *q);
    for (int i = 1; i < r.n; i++) if (!r.p[i].fixed) for (int k = 0; k < 4; k++) { q[i][k] = al_value(r.s, r.p[i].v[k]); if (isnan(q[i][k]) || isinf(q[i][k])) q[i][k] = 0; }
    for (int i = 1; i < r.n; i++) { UKPart *p = &r.p[i]; if (p->fixed) continue; CGRect f = uk_px_rect(CGRectMake(q[i][0], q[i][1], q[i][2], q[i][3]));
        BOOL g = [p->o isKindOfClass:[UILayoutGuide class]]; UIView *sup = g ? ((UILayoutGuide *)p->o).owningView : ((UIView *)p->o).superview; int s = find(&r, sup);
        if (s > 0 && s != p->sp && !r.p[s].fixed) { f.origin.x -= uk_px(q[s][0]); f.origin.y -= uk_px(q[s][1]); }
        if (g) ((UILayoutGuide *)p->o).ukFrame = f; else [(UIView *)p->o ukSetFrameFromSolver:f]; }
    for (int i = 0; i < r.n; i++) if (r.p[i].content[0] >= 0) { UIScrollView *s = r.p[i].o; BOOL any = NO; for (UIView *x in s.subviews) if (x.ukUsesSolver) any = YES; double w = al_value(r.s, r.p[i].content[0]), h = al_value(r.s, r.p[i].content[1]); if (any && (w > 0 || h > 0) && ![s isKindOfClass:[UITableView class]] && ![s isKindOfClass:[UICollectionView class]] && ![s isKindOfClass:[UITextView class]]) s.contentSize = CGSizeMake(uk_px(w), uk_px(h)); }
    free(q); finish(&r);
}
CGSize uk_layout_fit(UIView *v, CGSize target, UILayoutPriority h, UILayoutPriority ver) {
    if (!uk_layout_has(v) && ![v respondsToSelector:@selector(ukImplicit)]) {
        CGSize k = v.intrinsicContentSize; if (h >= 999 && target.width > 0) k.width = target.width; if (ver >= 999 && target.height > 0) k.height = target.height;
        for (NSLayoutConstraint *c in refs(v, NO)) if (c->_on && !c->_b && c->_rel == 0) { if (c->_aa == 7) k.width = c->_con; if (c->_aa == 8) k.height = c->_con; }
        if (k.width < 0) k.width = target.width; if (k.height < 0) k.height = target.height; return k;
    }
    UKReg r = {.root = v, .fit = YES, .idx = CFDictionaryCreateMutable(NULL, 0, NULL, NULL)}; CGSize z; solve(&r, v, target, fmin(h, 1000), fmin(ver, 1000), &z); finish(&r); return CGSizeMake(uk_ceil(z.width), uk_ceil(z.height));
}

#pragma mark - UIStackView

@implementation UIStackView { NSMutableArray<UIView *> *_arr; NSMutableArray *_imp; NSMutableArray<UILayoutGuide *> *_gaps; NSMapTable *_custom; NSString *_key; }
@synthesize axis = _axis, distribution = _dist, alignment = _al, spacing = _sp, baselineRelativeArrangement = _bra, layoutMarginsRelativeArrangement = _lmr;
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) _arr = [NSMutableArray array]; return self; }
- (instancetype)initWithArrangedSubviews:(NSArray<UIView *> *)a { if ((self = [self initWithFrame:CGRectZero])) for (UIView *v in a) [self addArrangedSubview:v]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c {
    _arr = [NSMutableArray array]; if (!(self = [super initWithCoder:c])) return nil; if (!_arr) _arr = [NSMutableArray array];
    _axis = I(@"UIStackViewAxis"); _dist = I(@"UIStackViewDistribution"); _al = I(@"UIStackViewAlignment"); _sp = [c containsValueForKey:@"UIStackViewSpacing"] ? [c decodeDoubleForKey:@"UIStackViewSpacing"] : 0; _bra = [c containsValueForKey:@"UIStackViewBaselineRelative"] && [c decodeBoolForKey:@"UIStackViewBaselineRelative"]; _lmr = [c containsValueForKey:@"UIStackViewLayoutMarginsRelative"] && [c decodeBoolForKey:@"UIStackViewLayoutMarginsRelative"];
    NSArray *a = [c containsValueForKey:@"UIStackViewArrangedSubviews"] ? [c decodeObjectForKey:@"UIStackViewArrangedSubviews"] : nil; for (UIView *v in a) if ([v isKindOfClass:[UIView class]]) [self addArrangedSubview:v]; return self;
}
- (NSArray *)arrangedSubviews { return [_arr copy]; }
- (void)ukDirty { _imp = nil; [self ukConstraintsChanged]; [self invalidateIntrinsicContentSize]; }
- (void)addArrangedSubview:(UIView *)v { [self insertArrangedSubview:v atIndex:_arr.count]; }
- (void)insertArrangedSubview:(UIView *)v atIndex:(NSUInteger)i { if (!v) return; NSUInteger k = [_arr indexOfObjectIdenticalTo:v]; if (k != NSNotFound) { [_arr removeObjectAtIndex:k]; if (k < i) i--; } v.translatesAutoresizingMaskIntoConstraints = NO; [_arr insertObject:v atIndex:MIN(i, _arr.count)]; if (v.superview != self) [self addSubview:v]; [self ukDirty]; }
- (void)removeArrangedSubview:(UIView *)v { [_arr removeObjectIdenticalTo:v]; [self ukDirty]; }
- (void)willRemoveSubview:(UIView *)v { [super willRemoveSubview:v]; [_arr removeObjectIdenticalTo:v]; [self ukDirty]; }
#define SETS(T, n, N) - (void)set##N:(T)x { if (x == n) return; n = x; [self ukDirty]; }
SETS(UILayoutConstraintAxis, _axis, Axis) SETS(UIStackViewDistribution, _dist, Distribution) SETS(UIStackViewAlignment, _al, Alignment) SETS(CGFloat, _sp, Spacing) SETS(BOOL, _bra, BaselineRelativeArrangement) SETS(BOOL, _lmr, LayoutMarginsRelativeArrangement)
- (void)setCustomSpacing:(CGFloat)s afterView:(UIView *)v { if (!_custom) _custom = [NSMapTable weakToStrongObjectsMapTable]; if (s == UIStackViewSpacingUseDefault) [_custom removeObjectForKey:v]; else [_custom setObject:@(s) forKey:v]; [self ukDirty]; }
- (CGFloat)customSpacingAfterView:(UIView *)v { NSNumber *n = [_custom objectForKey:v]; return n ? n.doubleValue : UIStackViewSpacingUseDefault; }
- (NSArray *)ukImplicit {
    NSMutableString *key = [NSMutableString stringWithFormat:@"%ld", (long)_axis]; NSMutableArray<UIView *> *vis = [NSMutableArray array]; for (UIView *v in _arr) if (!v.hidden) { [vis addObject:v]; [key appendFormat:@"%p,", v]; }
    if (_imp && [key isEqualToString:_key]) return _imp; _key = key; _imp = [NSMutableArray array]; for (UILayoutGuide *g in _gaps) [self removeLayoutGuide:g]; _gaps = [NSMutableArray array];
    BOOL H = _axis == UILayoutConstraintAxisHorizontal; NSLayoutAttribute lead = H ? 5 : 3, trail = H ? 6 : 4, size = H ? 7 : 8, cl = H ? 3 : 5, ct = H ? 4 : 6, cc = H ? 10 : 9, cs = H ? 8 : 7; id me = _lmr ? (id)self.layoutMarginsGuide : self; NSMutableArray *o = _imp;
#define C(a, aa, r, b, ab, m, k, p) do { NSLayoutConstraint *q = [NSLayoutConstraint constraintWithItem:a attribute:aa relatedBy:r toItem:b attribute:ab multiplier:m constant:k]; q.priority = p; [o addObject:q]; } while (0)
    for (UIView *v in _arr) if (v.hidden) { C(v, 7, 0, nil, 0, 0, 0, 1); C(v, 8, 0, nil, 0, 0, 0, 1); C(v, lead, 0, me, lead, 1, 0, 2); C(v, cl, 0, me, cl, 1, 0, 2); }
    UIView *prev = nil; UILayoutGuide *g0 = nil; double sum = 0; if (_dist == UIStackViewDistributionFillProportionally) for (UIView *v in vis) { CGSize z = v.intrinsicContentSize; if ([v isKindOfClass:[UIStackView class]]) z = uk_layout_fit(v, CGSizeZero, 50, 50); sum += fmax(0, H ? z.width : z.height); }
    NSUInteger idx = 0; double p0 = 0;
    for (UIView *v in vis) {
        if (!prev) C(v, lead, 0, me, lead, 1, 0, 1000);
        else { NSNumber *cu = [_custom objectForKey:prev]; double sp = cu ? cu.doubleValue : _sp;
            if (_dist >= UIStackViewDistributionEqualSpacing) { UILayoutGuide *g = [UILayoutGuide new]; [self addLayoutGuide:g]; [_gaps addObject:g]; C(g, lead, 0, prev, _dist == UIStackViewDistributionEqualCentering ? (H ? 9 : 10) : trail, 1, 0, 1000); C(g, trail, 0, v, _dist == UIStackViewDistributionEqualCentering ? (H ? 9 : 10) : lead, 1, 0, 1000); C(g, cl, 0, self, cl, 1, 0, 1000); C(g, cs, 0, nil, 0, 0, 0, 1000); if (g0) C(g, size, 0, g0, size, 1, 0, _dist == UIStackViewDistributionEqualCentering ? 150 : 1000); g0 = g; C(v, lead, 1, prev, trail, 1, sp, 1000); }
            else if (_bra && !H) C(v, 12, 0, prev, 11, 1, sp, 1000); else C(v, lead, 0, prev, trail, 1, sp, 1000); }
        if (_dist == UIStackViewDistributionFillEqually && prev) C(v, size, 0, vis[0], size, 1, 0, 1000);
        if (_dist == UIStackViewDistributionFillProportionally && sum > 0) { CGSize z = v.intrinsicContentSize; if ([v isKindOfClass:[UIStackView class]]) z = uk_layout_fit(v, CGSizeZero, 50, 50); double w = fmax(0, H ? z.width : z.height); if (!idx) p0 = w; else if (p0 > 0) C(v, size, 0, vis[0], size, w / p0, 0, 999 - fmin(idx, 100)); }
        if (_al == UIStackViewAlignmentFill) { C(v, cl, 0, me, cl, 1, 0, 1000); C(v, ct, 0, me, ct, 1, 0, 1000); }
        else { C(v, cl, _al == 1 ? 0 : 1, me, cl, 1, 0, 1000); C(v, ct, _al == 4 ? 0 : -1, me, ct, 1, 0, 1000); if (_al == 3) C(v, cc, 0, me, cc, 1, 0, 1000); if ((_al == 2 || _al == 5) && prev) C(v, _al == 2 ? 12 : 11, 0, prev, _al == 2 ? 12 : 11, 1, 0, 1000); C(v, cs, 0, me, cs, 1, 0, 51); }
        prev = v; idx++;
    }
    if (prev) { C(prev, trail, 0, me, trail, 1, 0, 1000); if (_al != UIStackViewAlignmentFill) C(me, cs, 0, nil, 0, 0, 0, 49); }
    if (_dist == UIStackViewDistributionFill || _dist == UIStackViewDistributionFillProportionally) for (UIView *v in vis) C(v, size, 0, nil, 0, 0, 0, 1);
    return o;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(-1, -1); }
- (CGSize)sizeThatFits:(CGSize)z { return uk_layout_fit(self, CGSizeMake(z.width < 1e5 ? z.width : 0, 0), 50, 50); }
- (UIView *)viewForFirstBaselineLayout { for (UIView *v in _arr) if (!v.hidden) return v.viewForFirstBaselineLayout; return self; }
- (UIView *)viewForLastBaselineLayout { UIView *r = nil; for (UIView *v in _arr) if (!v.hidden) r = v; return r ? r.viewForLastBaselineLayout : self; }
@end
