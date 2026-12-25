# ClokeOS: abgerundete Rechtecke fehlten (Programme bekamen NULL); cornerWidth/cornerHeight höchstens halbe Seitenlänge
/^CGPathRef CGPathCreateWithEllipseInRect\(CGRect rect,$/i\
void CGPathAddRoundedRect(CGMutablePathRef path, const CGAffineTransform *m, CGRect r, CGFloat cw, CGFloat ch) {\
    if (r.size.width < 0)\
        r.origin.x += r.size.width, r.size.width = -r.size.width;\
    if (r.size.height < 0)\
        r.origin.y += r.size.height, r.size.height = -r.size.height;\
    cw = MAX(0, MIN(cw, r.size.width / 2));\
    ch = MAX(0, MIN(ch, r.size.height / 2));\
    if (cw == 0 || ch == 0) {\
        CGPathAddRect(path, m, r);\
        return;\
    }\
    const CGFloat k = 1 - 0.5522847498;\
    CGFloat x0 = r.origin.x, y0 = r.origin.y, x1 = x0 + r.size.width, y1 = y0 + r.size.height;\
    CGPathMoveToPoint(path, m, x1, (y0 + y1) / 2);\
    CGPathAddLineToPoint(path, m, x1, y1 - ch);\
    CGPathAddCurveToPoint(path, m, x1, y1 - ch * k, x1 - cw * k, y1, x1 - cw, y1);\
    CGPathAddLineToPoint(path, m, x0 + cw, y1);\
    CGPathAddCurveToPoint(path, m, x0 + cw * k, y1, x0, y1 - ch * k, x0, y1 - ch);\
    CGPathAddLineToPoint(path, m, x0, y0 + ch);\
    CGPathAddCurveToPoint(path, m, x0, y0 + ch * k, x0 + cw * k, y0, x0 + cw, y0);\
    CGPathAddLineToPoint(path, m, x1 - cw, y0);\
    CGPathAddCurveToPoint(path, m, x1 - cw * k, y0, x1, y0 + ch * k, x1, y0 + ch);\
    CGPathCloseSubpath(path);\
}\
\
CGPathRef CGPathCreateWithRoundedRect(CGRect rect, CGFloat cornerWidth, CGFloat cornerHeight, const CGAffineTransform *transform) {\
    CGMutablePathRef path = CGPathCreateMutable();\
    CGPathAddRoundedRect(path, transform, rect, cornerWidth, cornerHeight);\
    return path;\
}\

# CGPathGetPathBoundingBox: das wirkliche Umrechteck der Kurven, nicht das ihrer Kontrollpunkte (das liefert CGPathGetBoundingBox)
/^CGRect CGPathGetPathBoundingBox\(CGPathRef path\) \{$/,/^\}$/c\
struct clk_box { double x0, y0, x1, y1; CGPoint at; int any; };\
static void clk_box_pt(struct clk_box *b, double x, double y) {\
    if (!b->any) { b->x0 = b->x1 = x; b->y0 = b->y1 = y; b->any = 1; return; }\
    b->x0 = MIN(b->x0, x); b->x1 = MAX(b->x1, x); b->y0 = MIN(b->y0, y); b->y1 = MAX(b->y1, y);\
}\
static double clk_bez(double a, double b, double c, double d, double t) {\
    double u = 1 - t;\
    return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;\
}\
static void clk_box_curve(struct clk_box *b, CGPoint p, CGPoint q, CGPoint r, CGPoint s) {\
    for (int k = 0; k < 2; k++) {   /* Nullstellen der Ableitung in x und y */\
        double a0 = k ? p.y : p.x, a1 = k ? q.y : q.x, a2 = k ? r.y : r.x, a3 = k ? s.y : s.x;\
        double A = a3 - 3 * a2 + 3 * a1 - a0, B = 2 * (a2 - 2 * a1 + a0), C = a1 - a0, t[2] = {-1, -1};\
        if (fabs(A) < 1e-12) { if (fabs(B) > 1e-12) t[0] = -C / B; }\
        else { double D = B * B - 4 * A * C; if (D >= 0) { t[0] = (-B + sqrt(D)) / (2 * A); t[1] = (-B - sqrt(D)) / (2 * A); } }\
        for (int i = 0; i < 2; i++) if (t[i] > 0 \&\& t[i] < 1) clk_box_pt(b, clk_bez(p.x, q.x, r.x, s.x, t[i]), clk_bez(p.y, q.y, r.y, s.y, t[i]));\
    }\
    clk_box_pt(b, s.x, s.y);\
}\
static void clk_box_el(void *info, const CGPathElement *e) {\
    struct clk_box *b = info;\
    CGPoint *p = e->points, c = b->at;\
    switch (e->type) {\
        case kCGPathElementMoveToPoint: case kCGPathElementAddLineToPoint: clk_box_pt(b, p[0].x, p[0].y); b->at = p[0]; break;\
        case kCGPathElementAddQuadCurveToPoint:\
            clk_box_curve(b, c, CGPointMake((c.x + 2 * p[0].x) / 3, (c.y + 2 * p[0].y) / 3), CGPointMake((p[1].x + 2 * p[0].x) / 3, (p[1].y + 2 * p[0].y) / 3), p[1]);\
            b->at = p[1]; break;\
        case kCGPathElementAddCurveToPoint: clk_box_curve(b, c, p[0], p[1], p[2]); b->at = p[2]; break;\
        default: break;\
    }\
}\
CGRect CGPathGetPathBoundingBox(CGPathRef path) {\
    struct clk_box b = {0};\
    CGPathApply(path, \&b, clk_box_el);\
    return b.any ? CGRectMake(b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0) : CGRectNull;\
}
