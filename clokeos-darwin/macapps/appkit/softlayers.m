/* Ebenen (CALayer) ohne OpenGL: ClokeOS schaltet Cocotrons Ebenen-Darstellung aus (sie braucht OpenGL). Ebenengestützte Ansichten
 * zeichneten damit nur, was in drawRect: steht; alles, was ein Programm über die Ebene macht, fehlte (Logic Pro: dunkle Hintergründe aus
 * layer.backgroundColor, Ansichten mit updateLayer, eigene Unterebenen). Hier wird die Ebene beim Zeichnen der Ansicht in deren Kontext
 * gemalt, in Software, wie Core Animation es täte:
 *
 *   Hintergrundfarbe (mit cornerRadius), Inhalt (contents: CGImage/NSImage, contentsGravity), bei updateLayer-Ansichten statt drawRect:
 *   updateLayer, sonst drawRect:, dann die Unterebenen (nicht die anderer Ansichten) und zuletzt der Rand (borderWidth/borderColor).
 *   Unterebenen: position/anchorPoint/bounds, affine transform, geometryFlipped, masksToBounds, hidden, opacity (als Alpha);
 *   Inhalt mit drawInContext: (Delegat drawLayer:inContext:), CATextLayer (string, font, fontSize, foregroundColor, alignmentMode),
 *   CAShapeLayer (path, fillColor, strokeColor, lineWidth; Eigenschaften aus modern.m), CAGradientLayer (colors, locations, start/endPoint).
 *
 * Fehlende CALayer-Eigenschaften (Cocotrons CALayer kennt nur Geometrie, contents und opacity) werden hier mit class_addMethod ergänzt
 * und in einem Wörterbuch an der Ebene gespeichert; Setzen markiert die Ansicht, zu der die Ebene gehört, zum Neuzeichnen.
 * Nicht: Animationen, Schatten, Filter, Masken-Ebenen, 3D-Transformationen. NSView.m.sed ruft -_clkDrawLayerBackedRect: auf. */
#import <AppKit/AppKit.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CATextLayer.h>
#import <QuartzCore/CAGradientLayer.h>
#import <QuartzCore/CAShapeLayer.h>
#import <QuartzCore/CATransform3D.h>
#import <CoreText/CTLine.h>
#import <CoreText/CTTypesetter.h>
#import <objc/runtime.h>
#import <objc/message.h>

CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef string);
CFIndex CTTypesetterSuggestLineBreak(CTTypesetterRef typesetter, CFIndex start, double width);
CTLineRef CTTypesetterCreateLine(CTTypesetterRef typesetter, CFRange range);
CFTypeID CGFontGetTypeID(void);
CFStringRef CGFontCopyPostScriptName(CGFontRef font);

static char k_props;

static NSMutableDictionary *props(id l) {
    NSMutableDictionary *d = objc_getAssociatedObject(l, &k_props);
    if (d == nil) {
        d = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(l, &k_props, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return d;
}

/* Ansicht, zu der eine Ebene gehört: die Ebene selbst oder eine darüber hat eine NSView als Delegaten */
static NSView *owner_view(CALayer *l) {
    for (int i = 0; l != nil && i < 64; i++, l = [l superlayer]) {
        id d = [l delegate];
        if ([d isKindOfClass: [NSView class]]) return d;
    }
    return nil;
}
static int g_painting;   /* während des Malens (updateLayer setzt Eigenschaften) nicht neu anstoßen: sonst Endlosschleife */
static void touched(CALayer *l) {
    if (g_painting) return;
    NSView *v = owner_view(l);
    /* an Überschreibungen vorbei: am Mac erfährt die Ansicht von Ebenenänderungen nichts. Logics Mixer erklärt in setNeedsDisplay: alle Elemente
       für veraltet und zeichnete sonst ohne Ende, weil schon das Zeichnen Ebenen ändert */
    static IMP base;
    if (base == NULL) base = [NSView instanceMethodForSelector: @selector(setNeedsDisplay:)];
    if (v != nil) ((void (*)(id, SEL, BOOL)) base)(v, @selector(setNeedsDisplay:), YES);
}
CFTypeID CGColorGetTypeID(void);
static BOOL same_value(id a, id b) {
    if (a == b) return YES;
    if (a == nil || b == nil) return NO;
    return ([a isKindOfClass: [NSValue class]] || CFGetTypeID(a) == CGColorGetTypeID()) && CFGetTypeID(a) == CFGetTypeID(b) && [a isEqual: b];
}

/* Schlüssel aus dem Selektor: setFooBar: -> fooBar, isFoo -> foo */
static NSString *key_for(SEL s) {
    const char *n = sel_getName(s);
    if (strncmp(n, "set", 3) == 0 && n[strlen(n) - 1] == ':') {
        NSString *k = [[NSString alloc] initWithBytes: n + 3 length: strlen(n) - 4 encoding: NSUTF8StringEncoding];
        NSString *r = [[[k substringToIndex: 1] lowercaseString] stringByAppendingString: [k substringFromIndex: 1]];
        [k release];
        return r;
    }
    if (strncmp(n, "is", 2) == 0 && n[2] >= 'A' && n[2] <= 'Z')
        return [[[NSString stringWithUTF8String: n + 2] substringToIndex: 1].lowercaseString
                   stringByAppendingString: [[NSString stringWithUTF8String: n + 2] substringFromIndex: 1]];
    return [NSString stringWithUTF8String: n];
}

static NSDictionary *g_defaults;
static id dflt(id l, NSString *k) {
    if ([l isKindOfClass: [CATextLayer class]]) {
        if ([k isEqualToString: @"fontSize"]) return @36.0;
        if ([k isEqualToString: @"alignmentMode"]) return kCAAlignmentNatural;
        if ([k isEqualToString: @"truncationMode"]) return @"none";
        if ([k isEqualToString: @"foregroundColor"]) return (id) CGColorGetConstantColor(kCGColorWhite);
    }
    if ([l isKindOfClass: [CAGradientLayer class]]) {
        if ([k isEqualToString: @"startPoint"]) return [NSValue valueWithPoint: NSMakePoint(0.5, 0)];
        if ([k isEqualToString: @"endPoint"]) return [NSValue valueWithPoint: NSMakePoint(0.5, 1)];
    }
    return g_defaults[k];
}
static id get(id l, NSString *k) { id v = props(l)[k]; return v ? v : dflt(l, k); }
static void put(id l, NSString *k, id v) {
    if (same_value(get(l, k), v)) { if (v && props(l)[k] == nil) props(l)[k] = v; return; }
    if (v) props(l)[k] = v; else [props(l) removeObjectForKey: k];
    touched(l);
}

static id g_obj(id s, SEL c) { return get(s, key_for(c)); }
static void s_obj(id s, SEL c, id v) { put(s, key_for(c), v); }
static CGFloat g_f(id s, SEL c) { return [get(s, key_for(c)) doubleValue]; }
static void s_f(id s, SEL c, CGFloat v) { put(s, key_for(c), @(v)); }
/* float bei Apple (shadowOpacity), wird in s0 übergeben */
static float g_fl(id s, SEL c) { return [get(s, key_for(c)) floatValue]; }
static void s_fl(id s, SEL c, float v) { put(s, key_for(c), @(v)); }
static BOOL g_b(id s, SEL c) { return [get(s, key_for(c)) boolValue]; }
static void s_b(id s, SEL c, BOOL v) { put(s, key_for(c), @(v)); }
static NSUInteger g_u(id s, SEL c) { return [get(s, key_for(c)) unsignedIntegerValue]; }
static void s_u(id s, SEL c, NSUInteger v) { put(s, key_for(c), @(v)); }
static CGPoint g_p(id s, SEL c) { id v = get(s, key_for(c)); return v ? NSPointToCGPoint([v pointValue]) : CGPointZero; }
static void s_p(id s, SEL c, CGPoint v) { put(s, key_for(c), [NSValue valueWithPoint: NSPointFromCGPoint(v)]); }
static CGRect g_r(id s, SEL c) { id v = get(s, key_for(c)); return v ? NSRectToCGRect([v rectValue]) : CGRectMake(0, 0, 1, 1); }
static void s_r(id s, SEL c, CGRect v) { put(s, key_for(c), [NSValue valueWithRect: NSRectFromCGRect(v)]); }

static void add_prop(Class cls, const char *name, char type, BOOL isGetter) {
    char setter[96];
    snprintf(setter, sizeof setter, "set%c%s:", toupper((unsigned char) name[0]), name + 1);
    IMP g = NULL, s = NULL;
    const char *gt = NULL, *st = NULL;
    switch (type) {
    case 'o': g = (IMP) g_obj; s = (IMP) s_obj; gt = "@@:"; st = "v@:@"; break;
    case 'f': g = (IMP) g_f; s = (IMP) s_f; gt = "d@:"; st = "v@:d"; break;
    case 'e': g = (IMP) g_fl; s = (IMP) s_fl; gt = "f@:"; st = "v@:f"; break;
    case 'b': g = (IMP) g_b; s = (IMP) s_b; gt = "c@:"; st = "v@:c"; break;
    case 'u': g = (IMP) g_u; s = (IMP) s_u; gt = "Q@:"; st = "v@:Q"; break;
    case 'p': g = (IMP) g_p; s = (IMP) s_p; gt = "{CGPoint=dd}@:"; st = "v@:{CGPoint=dd}"; break;
    case 'r': g = (IMP) g_r; s = (IMP) s_r; gt = "{CGRect={CGPoint=dd}{CGSize=dd}}@:"; st = "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"; break;
    }
    class_addMethod(cls, sel_registerName(name), g, gt);
    if (type == 'b') {
        char is[96];
        snprintf(is, sizeof is, "is%c%s", toupper((unsigned char) name[0]), name + 1);
        class_addMethod(cls, sel_registerName(is), g, gt);
    }
    class_addMethod(cls, sel_registerName(setter), s, st);
}

/* --- Beliebige Schlüssel und @dynamic-Eigenschaften wie bei Apples CALayer (gemessen mit compat/ckv). Logics EQ- und Synthesizer-Ansichten
 * legen Schrift und Maße so ab. --------------------------------------------------------------------------------------------------- */
@interface CALayer (ClkKeys)
+ (id) defaultValueForKey: (NSString *) k;
+ (BOOL) needsDisplayForKey: (NSString *) k;
@end

static objc_property_t dynamic_property(Class c, NSString *key) {
    for (; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        objc_property_t p = class_getProperty(c, [key UTF8String]);
        if (p) return p;
    }
    return NULL;
}
static id dyn_get(id l, NSString *k) { id v = props(l)[k]; return v ? v : [[l class] defaultValueForKey: k]; }
static void dyn_put(id l, NSString *k, id v) {
    if (v) props(l)[k] = v; else [props(l) removeObjectForKey: k];
    if ([[l class] needsDisplayForKey: k]) [l setNeedsDisplay]; else touched(l);
}

@implementation CALayer (ClkKeys)
+ (id) defaultValueForKey: (NSString *) k { return nil; }
- (id) initWithLayer: (id) other { return [self init]; }

+ (BOOL) resolveInstanceMethod: (SEL) sel {
    if (self == [CALayer class]) return [super resolveInstanceMethod: sel];
    const char *n = sel_getName(sel);
    BOOL setter = strncmp(n, "set", 3) == 0 && n[3] && n[strlen(n) - 1] == ':';
    if (!setter && strchr(n, ':')) return [super resolveInstanceMethod: sel];
    NSString *k = [key_for(sel) retain];
    objc_property_t p = dynamic_property(self, k);
    char *dyn = p ? property_copyAttributeValue(p, "D") : NULL, *t = p ? property_copyAttributeValue(p, "T") : NULL;
    BOOL ok = dyn != NULL && t != NULL;
    free(dyn);
    if (!ok) { free(t); [k release]; return [super resolveInstanceMethod: sel]; }
    id b = nil;
#define NUM(T, get) b = setter ? (id) ^(id s, T v) { dyn_put(s, k, @(v)); } : (id) ^T(id s) { return (T) [dyn_get(s, k) get]; }
#define STRUCT(T) b = setter ? (id) ^(id s, T v) { dyn_put(s, k, [NSValue valueWithBytes: &v objCType: @encode(T)]); } \
                             : (id) ^T(id s) { T v; memset(&v, 0, sizeof v); [dyn_get(s, k) getValue: &v]; return v; }
    switch (t[0]) {
    case '@': case '#': case '^':
        b = setter ? (id) ^(id s, id v) { dyn_put(s, k, v); } : (id) ^id(id s) { return dyn_get(s, k); }; break;
    case 'd': NUM(double, doubleValue); break;
    case 'f': NUM(float, floatValue); break;
    case 'B': NUM(bool, boolValue); break;
    case 'c': NUM(signed char, charValue); break;
    case 'C': NUM(unsigned char, unsignedCharValue); break;
    case 's': NUM(short, shortValue); break;
    case 'S': NUM(unsigned short, unsignedShortValue); break;
    case 'i': NUM(int, intValue); break;
    case 'I': NUM(unsigned, unsignedIntValue); break;
    case 'l': case 'q': NUM(long long, longLongValue); break;
    case 'L': case 'Q': NUM(unsigned long long, unsignedLongLongValue); break;
    case '{':
        if (strncmp(t, "{CGPoint", 8) == 0) { STRUCT(CGPoint); }
        else if (strncmp(t, "{CGSize", 7) == 0) { STRUCT(CGSize); }
        else if (strncmp(t, "{CGRect", 7) == 0) { STRUCT(CGRect); }
        else if (strncmp(t, "{CATransform3D", 14) == 0) { STRUCT(CATransform3D); }
        else if (strncmp(t, "{CGAffineTransform", 18) == 0) { STRUCT(CGAffineTransform); }
        break;
    }
    if (b) {
        char enc[600];
        snprintf(enc, sizeof enc, setter ? "v@:%s" : "%s@:", t);
        class_addMethod(self, sel, imp_implementationWithBlock([b copy]), enc);
    }
    free(t);
    return b != nil ? YES : [super resolveInstanceMethod: sel];   /* k bleibt mit dem Block bestehen */
}

/* Core-Foundation-Setter (setFont: (CTFontRef)) lehnt NSObjects KVC ab; alles andere Unbekannte wird einfach abgelegt */
- (void) setValue: (id) v forUndefinedKey: (NSString *) k {
    if ([k length]) {
        NSString *n = [NSString stringWithFormat: @"set%@%@:", [[k substringToIndex: 1] uppercaseString], [k substringFromIndex: 1]];
        SEL s = NSSelectorFromString(n);
        Method m = class_getInstanceMethod([self class], s);
        char a[8] = "";
        if (m) method_getArgumentType(m, 2, a, sizeof a);
        if (a[0] == '^') { ((void (*)(id, SEL, id)) objc_msgSend)(self, s, v); return; }
    }
    if (k) put(self, k, v);
}
- (id) valueForUndefinedKey: (NSString *) k {
    Method m = [k length] ? class_getInstanceMethod([self class], NSSelectorFromString(k)) : NULL;
    if (m) {
        char r[8] = "";
        method_getReturnType(m, r, sizeof r);
        if (r[0] == '^') return ((id (*)(id, SEL)) objc_msgSend)(self, NSSelectorFromString(k));
    }
    return k ? get(self, k) : nil;
}
@end

/* --- Malen ------------------------------------------------------------------------------------------------------------------------ */

/* corners wie CACornerMask: 1 minXminY, 2 maxXminY, 4 minXmaxY, 8 maxXmaxY */
static CGPathRef rounded_corners(CGRect r, CGFloat rad, unsigned corners) {
    CGMutablePathRef p = CGPathCreateMutable();
    rad = MIN(rad, MIN(r.size.width, r.size.height) / 2);
    if (rad <= 0 || (corners & 15) == 0) { CGPathAddRect(p, NULL, r); return p; }
    CGFloat x0 = CGRectGetMinX(r), x1 = CGRectGetMaxX(r), y0 = CGRectGetMinY(r), y1 = CGRectGetMaxY(r);
    CGPathMoveToPoint(p, NULL, (x0 + x1) / 2, y0);
    if (corners & 2) CGPathAddArcToPoint(p, NULL, x1, y0, x1, y1, rad); else CGPathAddLineToPoint(p, NULL, x1, y0);
    if (corners & 8) CGPathAddArcToPoint(p, NULL, x1, y1, x0, y1, rad); else CGPathAddLineToPoint(p, NULL, x1, y1);
    if (corners & 4) CGPathAddArcToPoint(p, NULL, x0, y1, x0, y0, rad); else CGPathAddLineToPoint(p, NULL, x0, y1);
    if (corners & 1) CGPathAddArcToPoint(p, NULL, x0, y0, x1, y0, rad); else CGPathAddLineToPoint(p, NULL, x0, y0);
    CGPathCloseSubpath(p);
    return p;
}
static unsigned corner_mask(CALayer *l) { return [get(l, @"maskedCorners") unsignedIntValue]; }

static CGColorRef as_cgcolor(id c) {
    if (c == nil) return NULL;
    if ([c isKindOfClass: [NSColor class]]) return [(NSColor *) c CGColor];
    return (CGColorRef) c;
}

static void paint_background(CALayer *l, CGContextRef c) {
    CGColorRef bg = as_cgcolor(get(l, @"backgroundColor"));
    static int trace = -1;
    if (trace < 0) trace = getenv("CLOKE_LAYER_TRACE") != NULL;
    if (trace && bg) {   /* je Ebene einmal: Farbe des Hintergrunds und wem sie gehört */
        static NSMutableSet *seen;
        if (!seen) seen = [NSMutableSet new];
        NSValue *k = [NSValue valueWithPointer: l];
        if (![seen containsObject: k]) {
            [seen addObject: k];
            const CGFloat *q = CGColorGetComponents(bg);
            size_t n = CGColorGetNumberOfComponents(bg);
            NSView *v = owner_view(l);
            fprintf(stderr, "[clokeos-layer] %s/%s bg n=%zu %.2f %.2f %.2f %.2f (%s)\n", v ? class_getName(object_getClass(v)) : "-",
                    class_getName(object_getClass(l)), n, n > 0 ? q[0] : -1, n > 1 ? q[1] : -1, n > 2 ? q[2] : -1, n > 3 ? q[3] : -1,
                    class_getName(object_getClass(get(l, @"backgroundColor"))));
        }
    }
    if (bg == NULL || CGColorGetAlpha(bg) <= 0) return;
    CGPathRef p = rounded_corners([l bounds], g_f(l, @selector(cornerRadius)), corner_mask(l));
    CGContextSaveGState(c);
    CGContextSetFillColorWithColor(c, bg);
    CGContextAddPath(c, p);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    CGPathRelease(p);
}

static void paint_border(CALayer *l, CGContextRef c) {
    CGFloat w = g_f(l, @selector(borderWidth));
    CGColorRef bc = as_cgcolor(get(l, @"borderColor"));
    if (w <= 0) return;
    CGRect b = CGRectInset([l bounds], w / 2, w / 2);
    CGPathRef p = rounded_corners(b, MAX(0, g_f(l, @selector(cornerRadius)) - w / 2), corner_mask(l));
    CGContextSaveGState(c);
    if (bc) CGContextSetStrokeColorWithColor(c, bc); else CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
    CGContextSetLineWidth(c, w);
    CGContextAddPath(c, p);
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
    CGPathRelease(p);
}

/* Inhalt aufrecht zeichnen: im gekippten System innerhalb der Ebene zurückkippen */
static void upright_begin(CGContextRef c, CGRect b, BOOL flipped) {
    CGContextSaveGState(c);
    if (flipped) {
        CGContextTranslateCTM(c, 0, CGRectGetMinY(b) + CGRectGetMaxY(b));
        CGContextScaleCTM(c, 1, -1);
    }
}

static CGRect gravity_rect(NSString *g, CGRect b, CGSize s, BOOL flipped) {
    if (g == nil || [g isEqualToString: kCAGravityResize] || s.width <= 0 || s.height <= 0) return b;
    if ([g isEqualToString: kCAGravityResizeAspect] || [g isEqualToString: kCAGravityResizeAspectFill]) {
        CGFloat f = [g isEqualToString: kCAGravityResizeAspect] ? MIN(b.size.width / s.width, b.size.height / s.height)
                                                                 : MAX(b.size.width / s.width, b.size.height / s.height);
        s = CGSizeMake(s.width * f, s.height * f);
    }
    CGFloat x = CGRectGetMidX(b) - s.width / 2, y = CGRectGetMidY(b) - s.height / 2;
    /* oben/unten im aufrechten System: oben = MaxY */
    if ([g rangeOfString: @"left" options: NSCaseInsensitiveSearch].location != NSNotFound) x = CGRectGetMinX(b);
    if ([g rangeOfString: @"right" options: NSCaseInsensitiveSearch].location != NSNotFound) x = CGRectGetMaxX(b) - s.width;
    if ([g hasPrefix: @"top"]) y = CGRectGetMaxY(b) - s.height;
    if ([g hasPrefix: @"bottom"]) y = CGRectGetMinY(b);
    return CGRectMake(x, y, s.width, s.height);
}

static void paint_contents(CALayer *l, CGContextRef c, BOOL flipped) {
    id contents = [l contents];
    if (contents == nil) return;
    CGRect b = [l bounds];
    if ([contents isKindOfClass: [NSImage class]]) {
        /* über NSImage selbst zeichnen: auch Bilder ohne Bitmap (imageWithSize:flipped:drawingHandler:, PDF, Zeichenblock) */
        NSImage *ni = contents;
        upright_begin(c, b, flipped);
        CGRect r = gravity_rect(get(l, @"contentsGravity"), b, NSSizeToCGSize([ni size]), flipped);
        [ni drawInRect: NSRectFromCGRect(r) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1.0];
        CGContextRestoreGState(c);
        return;
    }
    CGImageRef img = NULL;
    if ([contents isKindOfClass: NSClassFromString(@"O2Image")]) img = (CGImageRef) contents;
    if (img == NULL) return;
    upright_begin(c, b, flipped);
    CGContextDrawImage(c, gravity_rect(get(l, @"contentsGravity"), b, CGSizeMake(CGImageGetWidth(img), CGImageGetHeight(img)), flipped), img);
    CGContextRestoreGState(c);
}

/* --- CATextLayer (gemessen mit compat/txl) --------------------------------------------------------------------------------------------- */

static NSFont *text_font(CATextLayer *l) {
    id font = get(l, @"font");
    CGFloat size = g_f(l, @selector(fontSize));
    NSFont *f = nil;
    if (font && CFGetTypeID((CFTypeRef) font) == CGFontGetTypeID()) font = [(NSString *) CGFontCopyPostScriptName((CGFontRef) font) autorelease];
    if ([font isKindOfClass: [NSFont class]]) f = [font pointSize] == size ? font : [NSFont fontWithDescriptor: [font fontDescriptor] size: size];
    else if ([font isKindOfClass: [NSString class]]) f = [NSFont fontWithName: font size: size];
    return f ? f : [NSFont systemFontOfSize: size > 0 ? size : 12];
}

/* Zeilen der Ebene: getrennt bei Zeilenumbrüchen, mit wrapped auch an der Breite; mit truncationMode wird die letzte passende gekürzt */
static NSArray *text_lines(CATextLayer *l, CGFloat width, CGFloat height) {
    id str = get(l, @"string");
    if (str == nil) return nil;
    NSMutableDictionary *base = [NSMutableDictionary dictionaryWithObject: text_font(l) forKey: NSFontAttributeName];
    CGColorRef fg = as_cgcolor(get(l, @"foregroundColor"));
    if (fg) base[@"CTForegroundColor"] = (id) fg;
    NSMutableAttributedString *as;
    if ([str isKindOfClass: [NSAttributedString class]]) {
        as = [[[NSMutableAttributedString alloc] initWithAttributedString: str] autorelease];
        for (NSUInteger i = 0; i < [as length];) {   /* wo keine Schrift angegeben ist, gilt die der Ebene */
            NSRange r;
            NSDictionary *d = [as attributesAtIndex: i effectiveRange: &r];
            if (d[NSFontAttributeName] == nil) [as addAttribute: NSFontAttributeName value: base[NSFontAttributeName] range: r];
            i = NSMaxRange(r);
        }
    } else as = [[[NSMutableAttributedString alloc] initWithString: [str description] attributes: base] autorelease];
    NSString *t = [as string], *mode = get(l, @"truncationMode");
    BOOL wrap = g_b(l, @selector(wrapped)), cut = [mode isEqual: @"start"] || [mode isEqual: @"middle"] || [mode isEqual: @"end"];
    NSMutableArray *out = [NSMutableArray array];
    CTTypesetterRef ts = CTTypesetterCreateWithAttributedString((CFAttributedStringRef) as);
    if (ts == NULL) return nil;
    CGFloat y = 0;
    for (NSUInteger i = 0, n = [t length]; i < n;) {
        NSUInteger stop, next;
        [t getLineStart: NULL end: &next contentsEnd: &stop forRange: NSMakeRange(i, 0)];
        NSUInteger len = stop - i, whole = len;
        if (wrap && len) { CFIndex k = CTTypesetterSuggestLineBreak(ts, i, width); if (k > 0 && (NSUInteger) k < len) len = k; }
        CTLineRef line = CTTypesetterCreateLine(ts, CFRangeMake(i, len));
        CGFloat asc = 0, desc = 0, lead = 0;
        double w = line ? CTLineGetTypographicBounds(line, &asc, &desc, &lead) - (wrap ? CTLineGetTrailingWhitespaceWidth(line) : 0) : 0;
        BOOL last = len < whole && y + 2 * (asc + desc + lead) > height + 0.5;
        if (line && cut && (w > width + 0.01 || last)) {
            CTLineRef full = last ? CTTypesetterCreateLine(ts, CFRangeMake(i, whole)) : (CTLineRef) CFRetain(line);
            NSAttributedString *dots = [[[NSAttributedString alloc] initWithString: @"\u2026" attributes: [as attributesAtIndex: i effectiveRange: NULL]] autorelease];
            CTLineRef tok = CTLineCreateWithAttributedString((CFAttributedStringRef) dots);
            CTLineRef sh = CTLineCreateTruncatedLine(full, width, [mode isEqual: @"start"] ? kCTLineTruncationStart
                                                     : [mode isEqual: @"middle"] ? kCTLineTruncationMiddle : kCTLineTruncationEnd, tok);
            if (tok) CFRelease(tok);
            CFRelease(full);
            if (sh) { CFRelease(line); line = sh; w = CTLineGetTypographicBounds(line, NULL, NULL, NULL); }
        }
        if (line) { [out addObject: @[(id) line, @(w), @(asc), @(desc + lead)]]; CFRelease(line); }
        y += asc + desc + lead;
        i = len < whole ? i + len : next;
        if (last) break;
    }
    CFRelease(ts);
    return out;
}

/* Text oben in der Ebene, nicht beschnitten; ein gekippter Kontext (contentsAreFlipped) wird aufrecht gestellt */
static void t_draw(CATextLayer *l, SEL cmd, CGContextRef c) {
    CGRect b = {CGPointZero, [l bounds].size};   /* der Ursprung der Ebene zählt bei Apple nicht */
    NSString *al = get(l, @"alignmentMode");
    CGFloat y = CGRectGetMaxY(b);
    upright_begin(c, b, CGContextGetCTM(c).d < 0);
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    for (NSArray *e in text_lines(l, b.size.width, b.size.height)) {
        CGFloat w = [e[1] doubleValue], x = CGRectGetMinX(b);
        if ([al isEqualToString: kCAAlignmentCenter]) x = CGRectGetMidX(b) - w / 2;
        else if ([al isEqualToString: kCAAlignmentRight]) x = CGRectGetMaxX(b) - w;
        CGContextSetTextPosition(c, x, y - [e[2] doubleValue]);
        CTLineDraw((CTLineRef) e[0], c);
        y -= [e[2] doubleValue] + [e[3] doubleValue];
    }
    CGContextRestoreGState(c);
}
static CGSize t_preferred(CATextLayer *l, SEL cmd) {
    CGFloat w = 0, h = 0;
    for (NSArray *e in text_lines(l, 1e6, 1e6)) { w = MAX(w, [e[1] doubleValue]); h += [e[2] doubleValue] + [e[3] doubleValue]; }
    return CGSizeMake(ceil(w), ceil(h));
}

static void paint_shape(CALayer *l, CGContextRef c) {
    id (*o)(id, SEL) = (id (*)(id, SEL)) objc_msgSend;
    CGFloat (*f)(id, SEL) = (CGFloat (*)(id, SEL)) objc_msgSend;
    CGPathRef path = (CGPathRef) o(l, sel_registerName("path"));
    if (path == NULL) return;
    CGColorRef fill = as_cgcolor(o(l, sel_registerName("fillColor"))), stroke = as_cgcolor(o(l, sel_registerName("strokeColor")));
    CGContextSaveGState(c);
    if (fill) {
        CGContextSetFillColorWithColor(c, fill);
        CGContextAddPath(c, path);
        if ([o(l, sel_registerName("fillRule")) isEqual: @"even-odd"]) CGContextEOFillPath(c); else CGContextFillPath(c);
    }
    if (stroke) {
        CGContextSetStrokeColorWithColor(c, stroke);
        CGContextSetLineWidth(c, f(l, sel_registerName("lineWidth")));
        CGContextAddPath(c, path);
        CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
}

static void paint_gradient(CALayer *l, CGContextRef c, BOOL flipped) {
    NSArray *colors = get(l, @"colors");
    if ([colors count] == 0) return;
    NSArray *locs = get(l, @"locations");
    CGFloat lc[[colors count] + 1];
    BOOL haveLocs = [locs count] == [colors count];
    for (NSUInteger i = 0; haveLocs && i < [locs count]; i++) lc[i] = [locs[i] doubleValue];
    NSMutableArray *cg = [NSMutableArray array];
    for (id col in colors) { CGColorRef cc = as_cgcolor(col); if (cc) [cg addObject: (id) cc]; }
    if ([cg count] != [colors count]) return;
    CGGradientRef g = CGGradientCreateWithColors(NULL, (CFArrayRef) cg, haveLocs ? lc : NULL);
    if (g == NULL) return;
    CGRect b = [l bounds];
    CGPoint sp = g_p(l, @selector(startPoint)), ep = g_p(l, @selector(endPoint));
    /* Einheitskoordinaten der Ebene; Apple: (0,0) unten links (aufrecht) */
    upright_begin(c, b, flipped);
    CGContextClipToRect(c, b);
    CGContextDrawLinearGradient(c, g, CGPointMake(b.origin.x + sp.x * b.size.width, b.origin.y + sp.y * b.size.height),
                                CGPointMake(b.origin.x + ep.x * b.size.width, b.origin.y + ep.y * b.size.height),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(c);
    CGGradientRelease(g);
}

static BOOL overrides(Class cls, SEL sel, Class base) {
    IMP mine = class_getMethodImplementation(cls, sel), b = class_getMethodImplementation(base, sel);
    return mine && mine != b;
}

/* Delegat mit displayLayer: setzt contents selbst (Logics Instrumentenbild); wie bei Apple nur nach setNeedsDisplay, beim ersten Mal und
 * nach geänderter Größe */
static char k_shown;
static BOOL display_by_delegate(CALayer *l) {
    id d = [l delegate];
    if (d == nil || ![d respondsToSelector: @selector(displayLayer:)]) return NO;
    /* Cocotrons NSView hat selbst ein displayLayer: (für den OpenGL-Weg), das den ganzen Unterbaum noch einmal zeichnet: Schrift wurde doppelt
     * gemalt und dadurch fett. Nur eine eigene Fassung des Programms zählt. */
    if ([d isKindOfClass: [NSView class]] && !overrides([d class], @selector(displayLayer:), [NSView class])) return NO;
    NSValue *was = objc_getAssociatedObject(l, &k_shown);
    NSSize now = NSSizeFromCGSize([l bounds].size);
    if (was == nil || !NSEqualSizes([was sizeValue], now)) {
        objc_setAssociatedObject(l, &k_shown, [NSValue valueWithSize: now], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        g_painting++;
        @try { [d displayLayer: l]; } @catch (id e) {}
        g_painting--;
    }
    return YES;
}

static void paint_own_content(CALayer *l, CGContextRef c, BOOL flipped) {
    display_by_delegate(l);
    if ([l contents] != nil) { paint_contents(l, c, flipped); return; }
    if ([l isKindOfClass: [CAGradientLayer class]]) { paint_gradient(l, c, flipped); return; }
    if ([l isKindOfClass: [CAShapeLayer class]]) { paint_shape(l, c); return; }
    id d = [l delegate];
    /* Textebenen immer über drawInContext:, Unterklassen richten den Text dort aus (_MATextLayer) */
    BOOL custom = [l isKindOfClass: [CATextLayer class]] || overrides([l class], @selector(drawInContext:), [CALayer class]);
    if (custom || (d && ![d isKindOfClass: [NSView class]] && [d respondsToSelector: @selector(drawLayer:inContext:)])) {
        upright_begin(c, [l bounds], flipped);
        @try { [l drawInContext: c]; } @catch (id e) {}
        CGContextRestoreGState(c);
    }
}

static void paint_sublayers(CALayer *l, CGContextRef c, BOOL flipped, int depth);
static void paint_layer(CALayer *l, CGContextRef c, BOOL parentFlipped, int depth);

/* Maskenebene: ihre Deckkraft (gemalt in ein eigenes Bild) schneidet alles, was die Ebene malt */
static void clip_to_mask(CALayer *l, CGContextRef c, BOOL flipped, int depth) {
    CALayer *m = get(l, @"mask");
    if (m == nil || depth > 32) return;
    CGRect b = [l bounds];
    CGAffineTransform t = CGContextGetCTM(c);
    CGFloat q = MIN(4, MAX(1, ceil(sqrt(fabs(t.a * t.d - t.b * t.c)))));
    size_t w = (size_t) ceil(b.size.width * q), h = (size_t) ceil(b.size.height * q);
    if (w == 0 || h == 0 || w > 8192 || h > 8192) { CGContextClipToRect(c, CGRectZero); return; }
    unsigned char *px = calloc(h, w * 4), *grey = malloc(w * h);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), g = CGColorSpaceCreateDeviceGray();
    CGContextRef mc = CGBitmapContextCreate(px, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast);
    if (mc) {
        CGContextScaleCTM(mc, q, q);
        CGContextTranslateCTM(mc, -b.origin.x, -b.origin.y);
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext: [NSGraphicsContext graphicsContextWithGraphicsPort: mc flipped: flipped]];
        paint_layer(m, mc, flipped, depth + 1);
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(mc);
    }
    for (size_t i = 0; i < w * h; i++) grey[i] = px[i * 4 + 3];
    CFDataRef d = CFDataCreate(NULL, grey, w * h);
    CGDataProviderRef p = CGDataProviderCreateWithCFData(d);
    CGImageRef img = CGImageCreate(w, h, 8, 8, w, g, kCGImageAlphaNone, p, NULL, false, kCGRenderingIntentDefault);
    if (img) CGContextClipToMask(c, b, img);
    CGImageRelease(img); CGDataProviderRelease(p); CFRelease(d);
    CGColorSpaceRelease(rgb); CGColorSpaceRelease(g);
    free(px); free(grey);
}

static void paint_layer(CALayer *l, CGContextRef c, BOOL parentFlipped, int depth) {
    if (depth > 32 || g_b(l, @selector(hidden))) return;
    /* Ebene einer anderen Ansicht: zeichnet die Ansicht selbst. Unterebenen, deren Delegat die Ansicht nur ist (Logics Drehknöpfe), gehören hierher. */
    if ([[l delegate] isKindOfClass: [NSView class]] && [(NSView *) [l delegate] layer] == l) return;
    CGFloat op = [l opacity];
    if (op <= 0.001f) return;
    CGRect b = [l bounds];
    CGPoint pos = [l position], ap = [l anchorPoint];
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, pos.x, pos.y);
    CATransform3D t = ((CATransform3D (*)(id, SEL)) objc_msgSend)(l, @selector(transform));
    if (!(t.m11 == 1 && t.m12 == 0 && t.m21 == 0 && t.m22 == 1 && t.m41 == 0 && t.m42 == 0))
        CGContextConcatCTM(c, CGAffineTransformMake(t.m11, t.m12, t.m21, t.m22, t.m41, t.m42));
    CGContextTranslateCTM(c, -ap.x * b.size.width - b.origin.x, -ap.y * b.size.height - b.origin.y);
    static CGFloat g_op = 1;   /* Deckkraft der Vorfahren: CGContextSetAlpha ersetzt, die Ebenen multiplizieren sich */
    CGFloat op0 = g_op;
    g_op *= op;
    if (g_op < 0.999f) CGContextSetAlpha(c, g_op);
    if (g_b(l, @selector(masksToBounds))) {
        CGPathRef p = rounded_corners(b, g_f(l, @selector(cornerRadius)), corner_mask(l));
        CGContextAddPath(c, p);
        CGContextClip(c);
        CGPathRelease(p);
    }
    clip_to_mask(l, c, parentFlipped, depth);
    paint_background(l, c);
    paint_own_content(l, c, parentFlipped);
    paint_sublayers(l, c, parentFlipped, depth);
    paint_border(l, c);
    CGContextRestoreGState(c);
    g_op = op0;
}

static void paint_sublayers(CALayer *l, CGContextRef c, BOOL flipped, int depth) {
    NSArray *subs = [l sublayers];
    if ([subs count] == 0) return;
    CGContextSaveGState(c);
    if (g_b(l, @selector(geometryFlipped))) {
        CGRect b = [l bounds];
        CGContextTranslateCTM(c, 0, CGRectGetMinY(b) + CGRectGetMaxY(b));
        CGContextScaleCTM(c, 1, -1);
        flipped = !flipped;
    }
    /* nach zPosition, sonst in Reihenfolge */
    NSArray *sorted = [subs sortedArrayWithOptions: NSSortStable usingComparator: ^NSComparisonResult(id a, id b2) {
        CGFloat za = g_f(a, @selector(zPosition)), zb = g_f(b2, @selector(zPosition));
        return za < zb ? NSOrderedAscending : za > zb ? NSOrderedDescending : NSOrderedSame;
    }];
    for (CALayer *s in sorted) paint_layer(s, c, flipped, depth + 1);
    CGContextRestoreGState(c);
}

/* --- NSView ----------------------------------------------------------------------------------------------------------------------- */

static BOOL v_wants_update(id s, SEL c) { return NO; }

/* Zeichnet eine Ansicht mit Ebene: Hintergrund, updateLayer-Inhalt oder drawRect:, Unterebenen, Rand. Kontext und CTM sind die der
 * Ansicht (lockFocus); die Geometrie der Ebene ist die der Ansicht (bounds), gekippt wie die Ansicht. */
static void v_draw_layer_backed(NSView *self, SEL cmd, NSRect rect) {
    CALayer *l = [self layer];
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    if (l == nil || c == NULL) { [self drawRect: rect]; return; }
    g_painting++;
    BOOL upd = [self wantsUpdateLayer] && overrides([self class], @selector(updateLayer), [NSView class]);
    if (upd) {
        @try { [self updateLayer]; } @catch (id e) {}
    }
    /* Die Ebene der Ansicht deckt deren bounds (wie bei Apple nachgeführt) */
    CGRect vb = NSRectToCGRect([self bounds]);
    static char k_laid;
    BOOL resized = !CGRectEqualToRect([l bounds], vb);
    if (resized) [l setBounds: vb];
    /* Ansicht legt ihre Unterebenen selbst (layoutSublayersOfLayer:): beim ersten Malen, nach neuer Größe und nach setNeedsLayout */
    if ([[l sublayers] count] && (resized || [l needsLayout] || objc_getAssociatedObject(l, &k_laid) == nil)) {
        objc_setAssociatedObject(l, &k_laid, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        @try {
            if ([l delegate] == nil && [self respondsToSelector: @selector(layoutSublayersOfLayer:)]) [(id) self layoutSublayersOfLayer: l];
            [l setNeedsLayout];
            [l layoutIfNeeded];
        } @catch (id e) {}
    }
    display_by_delegate(l);
    CGContextSaveGState(c);
    BOOL flipped = [self isFlipped];
    if (!g_b(l, @selector(hidden))) {
        paint_background(l, c);
        paint_contents(l, c, flipped);
    }
    CGContextRestoreGState(c);
    /* updateLayer, das weder Inhalt noch Hintergrund setzt (oder nur über Wege, die es hier nicht gibt): wie vorher drawRect: */
    if (upd && [l contents] == nil && as_cgcolor(get(l, @"backgroundColor")) == NULL && [[l sublayers] count] == 0)
        upd = NO;
    if (!upd) {
        /* Abgerundete Ansichtsebene: was drawRect: malt, endet an den Ecken (Logic Pros LCD füllt seine ganzen bounds) */
        CGFloat rad = g_f(l, @selector(cornerRadius));
        if (rad > 0) {
            CGContextSaveGState(c);
            CGPathRef p = rounded_corners(vb, rad, corner_mask(l));
            CGContextAddPath(c, p);
            CGContextClip(c);
            CGPathRelease(p);
        }
        @try { [self drawRect: rect]; }
        @catch (id e) { if (rad > 0) CGContextRestoreGState(c); g_painting--; @throw; }
        if (rad > 0) CGContextRestoreGState(c);
    }
    if (!g_b(l, @selector(hidden))) {
        CGContextSaveGState(c);
        paint_sublayers(l, c, flipped, 0);
        paint_border(l, c);
        CGContextRestoreGState(c);
    }
    g_painting--;
}

static IMP o_addsub, o_remove, o_setneeds, o_setcontents, o_setlayout;
static void l_setlayout(CALayer *s, SEL c) { ((void (*)(id, SEL)) o_setlayout)(s, c); touched(s); }
static void l_addsub(CALayer *s, SEL c, CALayer *sub) { ((void (*)(id, SEL, id)) o_addsub)(s, c, sub); touched(s); }
static void l_remove(CALayer *s, SEL c) { CALayer *sup = [s superlayer]; ((void (*)(id, SEL)) o_remove)(s, c); if (sup) touched(sup); }
static void l_setneeds(CALayer *s, SEL c) { objc_setAssociatedObject(s, &k_shown, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); ((void (*)(id, SEL)) o_setneeds)(s, c); touched(s); }
static void l_setcontents(CALayer *s, SEL c, id v) { ((void (*)(id, SEL, id)) o_setcontents)(s, c, v); touched(s); }

/* CALayer: insertSublayer:atIndex:, affineTransform/setAffineTransform: (über transform), isOpaque (Cocotron nennt den Getter opaque) */
static void l_insert(CALayer *self, SEL c, CALayer *sub, unsigned idx) {
    if (sub == nil) return;
    NSMutableArray *a = [NSMutableArray arrayWithArray: [self sublayers] ?: @[]];
    [a removeObjectIdenticalTo: sub];
    if (idx > [a count]) idx = (unsigned) [a count];
    [sub removeFromSuperlayer];
    [a insertObject: sub atIndex: idx];
    [self setSublayers: a];
    touched(self);
}
static CGAffineTransform l_affine(CALayer *self, SEL c) {
    CATransform3D t = ((CATransform3D (*)(id, SEL)) objc_msgSend)(self, @selector(transform));
    return CGAffineTransformMake(t.m11, t.m12, t.m21, t.m22, t.m41, t.m42);
}
static void l_set_affine(CALayer *self, SEL c, CGAffineTransform a) {
    CATransform3D t = CATransform3DIdentity;
    t.m11 = a.a; t.m12 = a.b; t.m21 = a.c; t.m22 = a.d; t.m41 = a.tx; t.m42 = a.ty;
    ((void (*)(id, SEL, CATransform3D)) objc_msgSend)(self, sel_registerName("setTransform:"), t);
    touched(self);
}
static BOOL l_is_opaque(CALayer *self, SEL c) { return [self opaque]; }

__attribute__((constructor)) static void clk_softlayers_init(void) {
    Class L = objc_getClass("CALayer");
    if (L == Nil) return;
    g_defaults = [@{ @"opacity": @1.0, @"contentsGravity": kCAGravityResize, @"maskedCorners": @15, @"rasterizationScale": @1.0,
                     @"shadowRadius": @3.0, @"doubleSided": @YES, @"edgeAntialiasingMask": @15, @"cornerCurve": @"circular" } retain];
    struct { const char *name; char type; } p[] = {
        {"backgroundColor", 'o'}, {"borderColor", 'o'}, {"borderWidth", 'f'}, {"cornerRadius", 'f'}, {"masksToBounds", 'b'},
        {"hidden", 'b'}, {"zPosition", 'f'}, {"contentsGravity", 'o'}, {"geometryFlipped", 'b'}, {"name", 'o'}, {"mask", 'o'},
        {"maskedCorners", 'u'}, {"cornerCurve", 'o'}, {"shadowColor", 'o'}, {"shadowOpacity", 'e'}, {"shadowRadius", 'f'},
        {"shadowPath", 'o'}, {"filters", 'o'}, {"backgroundFilters", 'o'}, {"compositingFilter", 'o'}, {"actions", 'o'},
        {"style", 'o'}, {"contentsRect", 'r'}, {"contentsCenter", 'r'}, {"needsDisplayOnBoundsChange", 'b'},
        {"allowsEdgeAntialiasing", 'b'}, {"edgeAntialiasingMask", 'u'}, {"drawsAsynchronously", 'b'}, {"doubleSided", 'b'},
        {"rasterizationScale", 'f'}, {"shouldRasterize", 'b'}, {"contentsFormat", 'o'}, {"layoutManager", 'o'},
        {"autoresizingMask", 'u'},
    };
    for (size_t i = 0; i < sizeof p / sizeof *p; i++) add_prop(L, p[i].name, p[i].type, YES);
    Class T = objc_getClass("CATextLayer");
    struct { const char *name; char type; } tp[] = {
        {"string", 'o'}, {"font", 'o'}, {"fontSize", 'f'}, {"foregroundColor", 'o'}, {"alignmentMode", 'o'}, {"truncationMode", 'o'},
        {"wrapped", 'b'}, {"allowsFontSubpixelQuantization", 'b'},
    };
    for (size_t i = 0; T && i < sizeof tp / sizeof *tp; i++) add_prop(T, tp[i].name, tp[i].type, YES);
    if (T) {
        class_replaceMethod(T, @selector(drawInContext:), (IMP) t_draw, "v@:^{CGContext=}");
        class_replaceMethod(T, sel_registerName("preferredFrameSize"), (IMP) t_preferred, "{CGSize=dd}@:");
    }
    Class G = objc_getClass("CAGradientLayer");
    struct { const char *name; char type; } gp[] = { {"colors", 'o'}, {"locations", 'o'}, {"startPoint", 'p'}, {"endPoint", 'p'}, {"type", 'o'} };
    for (size_t i = 0; G && i < sizeof gp / sizeof *gp; i++) add_prop(G, gp[i].name, gp[i].type, YES);
    o_addsub = method_setImplementation(class_getInstanceMethod(L, @selector(addSublayer:)), (IMP) l_addsub);
    o_remove = method_setImplementation(class_getInstanceMethod(L, @selector(removeFromSuperlayer)), (IMP) l_remove);
    o_setlayout = method_setImplementation(class_getInstanceMethod(L, @selector(setNeedsLayout)), (IMP) l_setlayout);
    o_setneeds = method_setImplementation(class_getInstanceMethod(L, @selector(setNeedsDisplay)), (IMP) l_setneeds);
    o_setcontents = method_setImplementation(class_getInstanceMethod(L, @selector(setContents:)), (IMP) l_setcontents);
    class_addMethod(L, sel_registerName("insertSublayer:atIndex:"), (IMP) l_insert, "v@:@I");
    class_addMethod(L, sel_registerName("affineTransform"), (IMP) l_affine, "{CGAffineTransform=dddddd}@:");
    class_addMethod(L, sel_registerName("setAffineTransform:"), (IMP) l_set_affine, "v@:{CGAffineTransform=dddddd}");
    class_addMethod(L, sel_registerName("isOpaque"), (IMP) l_is_opaque, "c@:");
    class_addMethod([NSView class], @selector(wantsUpdateLayer), (IMP) v_wants_update, "c@:");
    class_addMethod([NSView class], sel_registerName("_clkDrawLayerBackedRect:"), (IMP) v_draw_layer_backed,
                    "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
}
