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

