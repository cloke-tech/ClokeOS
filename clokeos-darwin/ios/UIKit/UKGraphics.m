/* Farben, Schriften, Pfade, Zeichenkontexte, Traits */
#import "UK.h"
#include <pthread.h>

void uk_missing(const char *what) {
    static NSMutableSet *seen; if (!seen) seen = [NSMutableSet set];
    NSString *s = @(what); @synchronized(seen) { if ([seen containsObject:s]) return; [seen addObject:s]; }
    fprintf(stderr, "[clokeos-uikit] fehlt: %s\n", what);
}
NSString *uk_l(NSString *en, NSString *de) {
    static int d = -1; if (d < 0) d = [[NSLocale preferredLanguages].firstObject hasPrefix:@"de"];
    return d ? de : en;
}

#pragma mark - Traits

@implementation UITraitCollection { NSDictionary *_v; }
static __thread void *t_current;      /* unretained: der Aufrufer hält sie */
static UITraitCollection *g_traits;
+ (instancetype)ukDict:(NSDictionary *)d { UITraitCollection *t = [[self alloc] init]; t->_v = [d copy]; return t; }
- (instancetype)init { if ((self = [super init])) _v = @{}; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (id)ukValue:(NSString *)k { return _v[k]; }
- (UITraitCollection *)ukWith:(NSString *)k value:(id)v { NSMutableDictionary *d = [_v mutableCopy]; d[k] = v; return [UITraitCollection ukDict:d]; }
+ (UITraitCollection *)currentTraitCollection {
    if (t_current) return (__bridge UITraitCollection *)t_current;
    if (!g_traits) g_traits = [self ukDict:@{@"style": @(clkhost_dark() ? 2 : 1), @"idiom": @0, @"h": @1, @"v": @2, @"scale": @(clkhost_scale()), @"level": @0, @"gamut": @0,
                                             @"dir": @0, @"contrast": @0, @"legibility": @0, @"size": UIContentSizeCategoryLarge, @"active": @1}];
    return g_traits;
}
+ (void)setCurrentTraitCollection:(UITraitCollection *)t { if (pthread_main_np()) g_traits = t; }
void uk_with_traits(UITraitCollection *t, void (^b)(void)) { void *old = t_current; t_current = (__bridge void *)t; b(); t_current = old; }
- (void)performAsCurrentTraitCollection:(void (NS_NOESCAPE ^)(void))a { uk_with_traits(self, a); }
#define TR(type, get, key, make, conv) - (type)get { return (type)[_v[key] conv]; } + (UITraitCollection *)make:(type)x { return [self ukDict:@{key: @(x)}]; }
TR(UIUserInterfaceStyle, userInterfaceStyle, @"style", traitCollectionWithUserInterfaceStyle, integerValue)
TR(UIUserInterfaceSizeClass, horizontalSizeClass, @"h", traitCollectionWithHorizontalSizeClass, integerValue)
TR(UIUserInterfaceSizeClass, verticalSizeClass, @"v", traitCollectionWithVerticalSizeClass, integerValue)
TR(UIAccessibilityContrast, accessibilityContrast, @"contrast", traitCollectionWithAccessibilityContrast, integerValue)
TR(UIUserInterfaceLevel, userInterfaceLevel, @"level", traitCollectionWithUserInterfaceLevel, integerValue)
TR(UILegibilityWeight, legibilityWeight, @"legibility", traitCollectionWithLegibilityWeight, integerValue)
TR(UIDisplayGamut, displayGamut, @"gamut", traitCollectionWithDisplayGamut, integerValue)
TR(UIForceTouchCapability, forceTouchCapability, @"force", traitCollectionWithForceTouchCapability, integerValue)
TR(CGFloat, displayScale, @"scale", traitCollectionWithDisplayScale, doubleValue)
TR(UITraitEnvironmentLayoutDirection, layoutDirection, @"dir", traitCollectionWithLayoutDirection, integerValue)
TR(UIUserInterfaceActiveAppearance, activeAppearance, @"active", traitCollectionWithActiveAppearance, integerValue)
TR(UIImageDynamicRange, imageDynamicRange, @"range", traitCollectionWithImageDynamicRange, integerValue)
- (UIUserInterfaceIdiom)userInterfaceIdiom { return _v[@"idiom"] ? [_v[@"idiom"] integerValue] : UIUserInterfaceIdiomUnspecified; }
+ (UITraitCollection *)traitCollectionWithUserInterfaceIdiom:(UIUserInterfaceIdiom)i { return [self ukDict:@{@"idiom": @(i)}]; }
- (UIContentSizeCategory)preferredContentSizeCategory { return _v[@"size"] ?: UIContentSizeCategoryUnspecified; }
+ (UITraitCollection *)traitCollectionWithPreferredContentSizeCategory:(UIContentSizeCategory)c { return [self ukDict:c ? @{@"size": c} : @{}]; }
+ (UITraitCollection *)traitCollectionWithTraitsFromCollections:(NSArray<UITraitCollection *> *)a {
    NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (UITraitCollection *t in a) [d addEntriesFromDictionary:t->_v]; return [self ukDict:d];
}
static NSString *trait_key(id t) { return [NSString stringWithFormat:@"trait:%@", NSStringFromClass((Class)t)]; }
- (NSInteger)valueForNSIntegerTrait:(Class)t { NSString *n = NSStringFromClass(t); id v = _v[trait_key(t)]; if (v) return [v integerValue];
    if ([n isEqualToString:@"UITraitUserInterfaceStyle"]) return self.userInterfaceStyle;
    if ([n isEqualToString:@"UITraitHorizontalSizeClass"]) return self.horizontalSizeClass;
    if ([n isEqualToString:@"UITraitVerticalSizeClass"]) return self.verticalSizeClass;
    if ([n isEqualToString:@"UITraitUserInterfaceIdiom"]) return self.userInterfaceIdiom;
    return [t respondsToSelector:@selector(defaultValue)] ? ((NSInteger (*)(id, SEL))objc_msgSend)(t, @selector(defaultValue)) : 0; }
- (id)objectForTrait:(Class)t { id v = _v[trait_key(t)]; return v ?: [t respondsToSelector:@selector(defaultValue)] ? ((id (*)(id, SEL))objc_msgSend)(t, @selector(defaultValue)) : nil; }
- (CGFloat)valueForCGFloatTrait:(Class)t { id v = _v[trait_key(t)]; return v ? [v doubleValue] : [t respondsToSelector:@selector(defaultValue)] ? ((CGFloat (*)(id, SEL))objc_msgSend)(t, @selector(defaultValue)) : 0; }
- (BOOL)containsTraitsInCollection:(UITraitCollection *)t { for (NSString *k in t->_v) if (![_v[k] isEqual:t->_v[k]]) return NO; return YES; }
- (BOOL)hasDifferentColorAppearanceComparedToTraitCollection:(UITraitCollection *)t { return t.userInterfaceStyle != self.userInterfaceStyle || t.userInterfaceLevel != self.userInterfaceLevel || t.accessibilityContrast != self.accessibilityContrast; }
- (BOOL)isEqual:(id)o { return o == self || ([o isKindOfClass:[UITraitCollection class]] && [_v isEqual:((UITraitCollection *)o)->_v]); }
- (NSUInteger)hash { return _v.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<UITraitCollection: %@>", _v]; }
- (UIImageConfiguration *)imageConfiguration { return nil; }
@end

#pragma mark - UIColor

@implementation UIColor { double _c[4]; CGColorRef _cg; UIColor *(^_dyn)(UITraitCollection *); UIImage *_pat; __strong NSString *_name; }
static CGColorSpaceRef rgb_space(void) { static CGColorSpaceRef s; if (!s) s = CGColorSpaceCreateDeviceRGB(); return s; }
- (instancetype)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { if ((self = [super init])) { _c[0] = r; _c[1] = g; _c[2] = b; _c[3] = a; } return self; }
- (instancetype)initWithWhite:(CGFloat)w alpha:(CGFloat)a { return [self initWithRed:w green:w blue:w alpha:a]; }
- (instancetype)initWithDisplayP3Red:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return [self initWithRed:r green:g blue:b alpha:a]; }
- (instancetype)initWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)v alpha:(CGFloat)a {
    h = (h - floor(h)) * 6; if (h >= 6) h = 0; int i = (int)h; double f = h - i, p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    double m[6][3] = {{v, t, p}, {q, v, p}, {p, v, t}, {p, q, v}, {t, p, v}, {v, p, q}};
    return [self initWithRed:m[i][0] green:m[i][1] blue:m[i][2] alpha:a];
}
- (instancetype)initWithCGColor:(CGColorRef)c { double k[4] = {0, 0, 0, 0}; if (c) clk_color((__bridge id)c, k); return [self initWithRed:k[0] green:k[1] blue:k[2] alpha:k[3]]; }
- (instancetype)initWithPatternImage:(UIImage *)i { if ((self = [super init])) { _pat = i; _c[3] = 1; } return self; }
- (instancetype)initWithDynamicProvider:(UIColor *(^)(UITraitCollection *))b { if ((self = [super init])) _dyn = [b copy]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c {
    /* Nib: UISystemColorName, sonst UIRed.. oder UIWhite; benannte Farbe aus dem Katalog: UIColorName */
    NSString *n = [c containsValueForKey:@"UISystemColorName"] ? [c decodeObjectForKey:@"UISystemColorName"] : nil;
    if (n && [UIColor respondsToSelector:NSSelectorFromString(n)]) return ((id (*)(id, SEL))objc_msgSend)([UIColor class], NSSelectorFromString(n));
    if ([c containsValueForKey:@"UIDynamicCatalogName"]) { UIColor *k = [UIColor colorNamed:[c decodeObjectForKey:@"UIDynamicCatalogName"]]; if (k) return k; }
    if ([c containsValueForKey:@"UIWhite"]) return [self initWithWhite:[c decodeDoubleForKey:@"UIWhite"] alpha:[c decodeDoubleForKey:@"UIAlpha"]];
    return [self initWithRed:[c decodeDoubleForKey:@"UIRed"] green:[c decodeDoubleForKey:@"UIGreen"] blue:[c decodeDoubleForKey:@"UIBlue"] alpha:[c containsValueForKey:@"UIAlpha"] ? [c decodeDoubleForKey:@"UIAlpha"] : 1];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { UIColor *r = [self ukNow]; [c encodeDouble:r->_c[0] forKey:@"UIRed"]; [c encodeDouble:r->_c[1] forKey:@"UIGreen"]; [c encodeDouble:r->_c[2] forKey:@"UIBlue"]; [c encodeDouble:r->_c[3] forKey:@"UIAlpha"]; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (void)dealloc { if (_cg) CGColorRelease(_cg); }
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return [[self alloc] initWithRed:r green:g blue:b alpha:a]; }
+ (UIColor *)colorWithDisplayP3Red:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return [[self alloc] initWithRed:r green:g blue:b alpha:a]; }
+ (UIColor *)colorWithWhite:(CGFloat)w alpha:(CGFloat)a { return [[self alloc] initWithWhite:w alpha:a]; }
+ (UIColor *)colorWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)v alpha:(CGFloat)a { return [[self alloc] initWithHue:h saturation:s brightness:v alpha:a]; }
+ (UIColor *)colorWithCGColor:(CGColorRef)c { return [[self alloc] initWithCGColor:c]; }
+ (UIColor *)colorWithPatternImage:(UIImage *)i { return [[self alloc] initWithPatternImage:i]; }
+ (UIColor *)colorWithDynamicProvider:(UIColor *(^)(UITraitCollection *))b { return [[self alloc] initWithDynamicProvider:b]; }
+ (UIColor *)colorNamed:(NSString *)n { return [self colorNamed:n inBundle:nil compatibleWithTraitCollection:nil]; }
+ (UIColor *)colorNamed:(NSString *)n inBundle:(NSBundle *)b compatibleWithTraitCollection:(UITraitCollection *)t { return uk_carved_color(n, b ?: [NSBundle mainBundle]); }
- (UIColor *)ukNow {
    UIColor *c = self; for (int i = 0; c->_dyn && i < 8; i++) c = c->_dyn([UITraitCollection currentTraitCollection]) ?: [UIColor clearColor]; return c;
}
- (BOOL)ukDynamic { return _dyn != nil; }
- (UIImage *)ukPattern { return [self ukNow]->_pat; }
- (CGColorRef)CGColor {
    UIColor *c = [self ukNow];
    if (!c->_cg) { if (c->_pat) { c->_cg = CGColorCreate(rgb_space(), (CGFloat[]){.5, .5, .5, 1}); } else c->_cg = CGColorCreate(rgb_space(), (CGFloat[]){c->_c[0], c->_c[1], c->_c[2], c->_c[3]}); }
    if (c != self) return (CGColorRef)CFAutorelease(CGColorRetain(c->_cg));
    return c->_cg;
}
- (CIColor *)CIColor { return nil; }
- (UIColor *)resolvedColorWithTraitCollection:(UITraitCollection *)t { if (!_dyn) return self; __block UIColor *r; uk_with_traits(t ?: [UITraitCollection currentTraitCollection], ^{ r = [self ukNow]; }); return r; }
- (UIColor *)colorWithAlphaComponent:(CGFloat)a {
    if (_dyn) return [UIColor colorWithDynamicProvider:^(UITraitCollection *t) { return [[self resolvedColorWithTraitCollection:t] colorWithAlphaComponent:a]; }];
    return [[UIColor alloc] initWithRed:_c[0] green:_c[1] blue:_c[2] alpha:a];
}
- (BOOL)getRed:(CGFloat *)r green:(CGFloat *)g blue:(CGFloat *)b alpha:(CGFloat *)a { UIColor *c = [self ukNow]; if (r) *r = c->_c[0]; if (g) *g = c->_c[1]; if (b) *b = c->_c[2]; if (a) *a = c->_c[3]; return YES; }
- (BOOL)getWhite:(CGFloat *)w alpha:(CGFloat *)a { UIColor *c = [self ukNow]; if (w) *w = c->_c[0] * .2126 + c->_c[1] * .7152 + c->_c[2] * .0722; if (a) *a = c->_c[3]; return YES; }
- (BOOL)getHue:(CGFloat *)h saturation:(CGFloat *)s brightness:(CGFloat *)v alpha:(CGFloat *)a {
    UIColor *c = [self ukNow]; double r = c->_c[0], g = c->_c[1], b = c->_c[2], mx = fmax(r, fmax(g, b)), mn = fmin(r, fmin(g, b)), d = mx - mn, hh = 0;
    if (d > 0) hh = mx == r ? fmod((g - b) / d + 6, 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
    if (h) *h = hh / 6; if (s) *s = mx > 0 ? d / mx : 0; if (v) *v = mx; if (a) *a = c->_c[3]; return YES;
}
- (void)setFill { CGContextRef c = UIGraphicsGetCurrentContext(); if (c) CGContextSetFillColorWithColor(c, self.CGColor); }
- (void)setStroke { CGContextRef c = UIGraphicsGetCurrentContext(); if (c) CGContextSetStrokeColorWithColor(c, self.CGColor); }
- (void)set { [self setFill]; [self setStroke]; }
- (BOOL)isEqual:(id)o {
    if (o == self) return YES; if (![o isKindOfClass:[UIColor class]]) return NO; UIColor *b = o;
    if (_dyn || b->_dyn || _pat || b->_pat) return NO;
    for (int i = 0; i < 4; i++) if (fabs(_c[i] - b->_c[i]) > 1e-6) return NO; return YES;
}
- (NSUInteger)hash { return _dyn ? (NSUInteger)(__bridge void *)self : (NSUInteger)(_c[0] * 255) << 16 | (NSUInteger)(_c[1] * 255) << 8 | (NSUInteger)(_c[2] * 255); }
- (NSString *)description { UIColor *c = [self ukNow]; return [NSString stringWithFormat:@"UIExtendedSRGBColorSpace %g %g %g %g", c->_c[0], c->_c[1], c->_c[2], c->_c[3]]; }
- (UIColor *)colorWithProminence:(UIColorProminence)p { double a[] = {1, .6, .3, .18}; return [self colorWithAlphaComponent:a[MIN((int)p, 3)]]; }
static UIColor *hex(uint32_t v) { return [UIColor colorWithRed:(v >> 24) / 255. green:(v >> 16 & 255) / 255. blue:(v >> 8 & 255) / 255. alpha:(v & 255) / 255.]; }
UIColor *uk_dyn(uint32_t l, uint32_t d) { UIColor *a = hex(l), *b = hex(d); return [UIColor colorWithDynamicProvider:^(UITraitCollection *t) { return t.userInterfaceStyle == UIUserInterfaceStyleDark ? b : a; }]; }
#define FIX(n, v) + (UIColor *)n { static UIColor *c; if (!c) c = hex(v); return c; }
#define DYN(n, l, d) + (UIColor *)n { static UIColor *c; if (!c) c = uk_dyn(l, d); return c; }
FIX(blackColor, 0x000000ff) FIX(darkGrayColor, 0x555555ff) FIX(lightGrayColor, 0xaaaaaaff) FIX(whiteColor, 0xffffffff) FIX(grayColor, 0x808080ff) FIX(redColor, 0xff0000ff)
FIX(greenColor, 0x00ff00ff) FIX(blueColor, 0x0000ffff) FIX(cyanColor, 0x00ffffff) FIX(yellowColor, 0xffff00ff) FIX(magentaColor, 0xff00ffff) FIX(orangeColor, 0xff8000ff)
FIX(purpleColor, 0x800080ff) FIX(brownColor, 0x996633ff) FIX(clearColor, 0x00000000) FIX(lightTextColor, 0xffffff99) FIX(darkTextColor, 0x000000ff)
DYN(systemRedColor, 0xff383cff, 0xff4245ff) DYN(systemGreenColor, 0x34c759ff, 0x30d158ff) DYN(systemBlueColor, 0x0088ffff, 0x0091ffff) DYN(systemOrangeColor, 0xff8d28ff, 0xff9230ff)
DYN(systemYellowColor, 0xffcc00ff, 0xffd600ff) DYN(systemPinkColor, 0xff2d55ff, 0xff375fff) DYN(systemPurpleColor, 0xcb30e0ff, 0xdb34f2ff) DYN(systemTealColor, 0x00c3d0ff, 0x00d2e0ff)
DYN(systemIndigoColor, 0x6155f5ff, 0x6d7cffff) DYN(systemBrownColor, 0xac7f5eff, 0xb78a66ff) DYN(systemMintColor, 0x00c8b3ff, 0x00dac3ff) DYN(systemCyanColor, 0x00c0e8ff, 0x3cd3feff)
DYN(systemGrayColor, 0x8e8e93ff, 0x8e8e93ff) DYN(systemGray2Color, 0xaeaeb2ff, 0x636366ff) DYN(systemGray3Color, 0xc7c7ccff, 0x48484aff) DYN(systemGray4Color, 0xd1d1d6ff, 0x3a3a3cff)
DYN(systemGray5Color, 0xe5e5eaff, 0x2c2c2eff) DYN(systemGray6Color, 0xf2f2f7ff, 0x1c1c1eff) DYN(labelColor, 0x000000ff, 0xffffffff) DYN(secondaryLabelColor, 0x3c3c4399, 0xebebf599)
DYN(tertiaryLabelColor, 0x3c3c434d, 0xebebf54d) DYN(quaternaryLabelColor, 0x3c3c432e, 0xebebf52e) DYN(linkColor, 0x007affff, 0x0984ffff) DYN(placeholderTextColor, 0x3c3c434d, 0xebebf54d)
DYN(separatorColor, 0x3c3c434a, 0x54545899) DYN(opaqueSeparatorColor, 0xc6c6c8ff, 0x38383aff) DYN(systemBackgroundColor, 0xffffffff, 0x000000ff)
DYN(secondarySystemBackgroundColor, 0xf2f2f7ff, 0x1c1c1eff) DYN(tertiarySystemBackgroundColor, 0xffffffff, 0x2c2c2eff) DYN(systemGroupedBackgroundColor, 0xf2f2f7ff, 0x000000ff)
DYN(secondarySystemGroupedBackgroundColor, 0xffffffff, 0x1c1c1eff) DYN(tertiarySystemGroupedBackgroundColor, 0xf2f2f7ff, 0x2c2c2eff) DYN(systemFillColor, 0x78788033, 0x7878805c)
DYN(secondarySystemFillColor, 0x78788029, 0x78788052) DYN(tertiarySystemFillColor, 0x7676801f, 0x7676803d) DYN(quaternarySystemFillColor, 0x74748014, 0x7676802e)
DYN(tintColor, 0x0088ffff, 0x0091ffff)
+ (UIColor *)groupTableViewBackgroundColor { return [self systemGroupedBackgroundColor]; }
@end

#pragma mark - UIFont

@interface UIFont () { @public CGFontRef _cgFont; CGFloat _size, _asc, _desc, _cap, _xh, _upm; UIFontWeight _weight; BOOL _italic, _mono; id _ns; NSString *_req; }
@end
static NSMutableDictionary *g_fonts;       /* "Name/Größe" -> UIFont */
static NSMutableDictionary *g_appFonts;    /* Name -> CGFont aus UIAppFonts */
static NSString *inter(UIFontWeight w, BOOL it) {
    static const struct { double w; const char *n; } t[] = {{-.8, "Thin"}, {-.6, "ExtraLight"}, {-.4, "Light"}, {0, "Regular"}, {.23, "Medium"}, {.3, "SemiBold"}, {.4, "Bold"}, {.56, "ExtraBold"}, {.62, "Black"}};
    int b = 3; for (int i = 0; i < 9; i++) if (fabs(t[i].w - w) < fabs(t[b].w - w)) b = i;
    NSString *n = @(t[b].n);
    return !it ? [@"Inter-" stringByAppendingString:n] : b == 3 ? @"Inter-Italic" : [NSString stringWithFormat:@"Inter-%@Italic", n];
}
static NSString *mono(UIFontWeight w, BOOL it) { NSString *n = w < -.5 ? @"ExtraLight" : w < -.2 ? @"Light" : w < .15 ? (it ? @"" : @"Regular") : w < .27 ? @"Medium" : w < .35 ? @"Semibold" : w < .6 ? @"Bold" : @"Black"; return [NSString stringWithFormat:@"SourceCodePro-%@%@", n, it ? @"It" : @""]; }
static UIFontWeight weight_of(NSString *n) {
    NSString *l = n.lowercaseString; NSRange d = [l rangeOfString:@"-"]; if (d.location != NSNotFound) l = [l substringFromIndex:d.location];
    static const struct { const char *s; double w; } t[] = {{"ultralight", -.8}, {"extralight", -.6}, {"thin", -.6}, {"semibold", .3}, {"demibold", .3}, {"extrabold", .56}, {"heavy", .56}, {"black", .62}, {"bold", .4}, {"medium", .23}, {"light", -.4}};
    for (int i = 0; i < 11; i++) if ([l rangeOfString:@(t[i].s)].location != NSNotFound) return t[i].w;
    return 0;
}
static CTFontRef ct_of(CGFontRef f) {   /* Darlings CoreGraphics kennt weder Zeichentabelle noch PostScript-Namen, CoreText schon */
    static CFMutableDictionaryRef d; if (!f) return NULL; if (!d) d = CFDictionaryCreateMutable(NULL, 0, NULL, &kCFTypeDictionaryValueCallBacks);
    CTFontRef t = CFDictionaryGetValue(d, f); if (!t && (t = CTFontCreateWithGraphicsFont(f, 16, NULL, NULL))) { CFRetain(f); CFDictionarySetValue(d, f, t); CFRelease(t); } return t;
}
static NSString *ps_name(CGFontRef g) { CTFontRef t = ct_of(g); return t ? CFBridgingRelease(CTFontCopyPostScriptName(t)) : nil; }
extern CGFontRef O2FontCreateWithDataProvider(CGDataProviderRef p);   /* CGFontCreateWithDataProvider ist in Darlings CoreGraphics leer */
static void load_app_fonts(void) {
    if (g_appFonts) return; g_appFonts = [NSMutableDictionary dictionary];
    for (NSString *f in [NSBundle mainBundle].infoDictionary[@"UIAppFonts"]) {
        NSData *d = [NSData dataWithContentsOfFile:[[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:f]]; if (!d) continue;
        CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)d); CGFontRef g = O2FontCreateWithDataProvider(p); CGDataProviderRelease(p);
        NSString *n = g ? ps_name(g) : nil;
        if (n) g_appFonts[n] = (__bridge id)g; else uk_missing([[@"Schrift " stringByAppendingString:f] UTF8String]);
        if (g) g_appFonts[f.stringByDeletingPathExtension.lastPathComponent] = (__bridge id)g;
    }
}
void CGFontGetGlyphsForUnichars_(CGFontRef f, const unichar *c, CGGlyph *g, size_t n);
/* Fontconfig liest "Inter-Bold" als Familie "Inter" und verliert den Schnitt: Systemschriften direkt aus ihrer Datei laden (Dateiname = Schriftname) */
static CGFontRef system_file(NSString *name) {
    static NSMutableDictionary *paths, *made; NSString *root = @"/System/Library/Fonts";
    if (!paths) { paths = [NSMutableDictionary dictionary]; made = [NSMutableDictionary dictionary]; for (NSString *f in [[NSFileManager defaultManager] enumeratorAtPath:root]) if ([@[@"otf", @"ttf"] containsObject:f.pathExtension.lowercaseString]) paths[f.lastPathComponent.stringByDeletingPathExtension] = [root stringByAppendingPathComponent:f]; }
    if (made[name]) return (__bridge CGFontRef)made[name]; if (!paths[name]) return NULL;
    CFDataRef d = CFBridgingRetain([NSData dataWithContentsOfFile:paths[name] options:NSDataReadingMappedIfSafe error:nil]); if (!d) return NULL;   /* bleibt: FreeType liest daraus */
    CGDataProviderRef p = CGDataProviderCreateWithCFData(d); CGFontRef g = O2FontCreateWithDataProvider(p); if (g) made[name] = CFBridgingRelease(g); return (__bridge CGFontRef)made[name];
}
@implementation UIFont
/* actual: Schriftname im System; name: was fontName meldet */
+ (UIFont *)uk:(NSString *)actual name:(NSString *)name size:(CGFloat)z weight:(UIFontWeight)w italic:(BOOL)it {
    if (z <= 0) z = 17;
    NSString *k = [NSString stringWithFormat:@"%@|%@/%g", actual, name, z];
    if (!g_fonts) g_fonts = [NSMutableDictionary dictionary];
    @synchronized(g_fonts) {
        UIFont *f = g_fonts[k]; if (f) return f;
        f = [[UIFont alloc] init]; f->_size = z; f->_weight = w; f->_italic = it; f->_req = name; f->_mono = [actual hasPrefix:@"SourceCode"];
        load_app_fonts();
        CGFontRef g = (__bridge CGFontRef)g_appFonts[actual] ?: system_file(actual);
        if (!g) {
            f->_ns = CFBridgingRelease(CTFontCreateWithName((__bridge CFStringRef)actual, z, NULL));
            Ivar iv = f->_ns ? class_getInstanceVariable(object_getClass(f->_ns), "_cgFont") : NULL;
            if (iv) g = *(CGFontRef *)((char *)(__bridge void *)f->_ns + ivar_getOffset(iv));
        }
        if (!g) return nil;
        f->_cgFont = CGFontRetain(g); f->_upm = CGFontGetUnitsPerEm(g) ?: 1000;
        double u = z / f->_upm;
        f->_asc = CGFontGetAscent(g) * u; f->_desc = CGFontGetDescent(g) * u; if (f->_desc > 0) f->_desc = -f->_desc;
        f->_cap = CGFontGetCapHeight(g) * u; f->_xh = CGFontGetXHeight(g) * u;
        if (f->_cap <= 0) f->_cap = f->_asc * .73; if (f->_xh <= 0) f->_xh = f->_cap * .74;
        g_fonts[k] = f; return f;
    }
}
UIFont *uk_font(CGFloat z, UIFontWeight w) { return [UIFont uk:inter(w, NO) name:w < .15 && w > -.2 ? @".SFUI-Regular" : [@".SFUI-" stringByAppendingString:[inter(w, NO) substringFromIndex:6]] size:z weight:w italic:NO]; }
+ (UIFont *)systemFontOfSize:(CGFloat)z { return uk_font(z, 0); }
+ (UIFont *)boldSystemFontOfSize:(CGFloat)z { return uk_font(z, UIFontWeightSemibold); }
+ (UIFont *)italicSystemFontOfSize:(CGFloat)z { return [self uk:inter(0, YES) name:@".SFUI-RegularItalic" size:z weight:0 italic:YES]; }
+ (UIFont *)systemFontOfSize:(CGFloat)z weight:(UIFontWeight)w { return uk_font(z, w); }
+ (UIFont *)systemFontOfSize:(CGFloat)z weight:(UIFontWeight)w width:(UIFontWidth)b { return uk_font(z, w); }
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)z weight:(UIFontWeight)w { return uk_font(z, w); }
+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)z weight:(UIFontWeight)w { return [self uk:mono(w, NO) name:@".SFUIMono-Regular" size:z weight:w italic:NO]; }
+ (UIFont *)fontWithName:(NSString *)n size:(CGFloat)z {
    if (!n) return nil; load_app_fonts();
    NSString *l = n.lowercaseString; BOOL it = [l rangeOfString:@"italic"].location != NSNotFound || [l rangeOfString:@"oblique"].location != NSNotFound; UIFontWeight w = weight_of(n);
    if (g_appFonts[n]) return [self uk:n name:n size:z weight:w italic:it];
    for (NSString *p in @[@".sfui", @"sfpro", @"sf pro", @"sfui", @"helvetica", @"arial", @"avenir", @"gillsans", @"futura", @"verdana", @"trebuchet", @"roboto", @"opensans", @"appleSDGothic".lowercaseString, @"pingfang", @"hiragino", @"inter"])
        if ([l hasPrefix:p]) return [l rangeOfString:@"mono"].location != NSNotFound ? [self uk:mono(w, it) name:n size:z weight:w italic:it] : [self uk:inter(w, it) name:n size:z weight:w italic:it];
    for (NSString *p in @[@"menlo", @"courier", @"sfmono", @"monaco", @"sourcecode", @"andale"]) if ([l hasPrefix:p]) return [self uk:mono(w, it) name:n size:z weight:w italic:it];
    for (NSString *p in @[@"georgia", @"times", @"palatino", @"baskerville", @"didot", @"hoefler", @"newyork", @"charter", @"cochin", @"iowan"])
        if ([l hasPrefix:p]) return [self uk:w >= .3 ? (it ? @"NimbusRoman-BoldItalic" : @"NimbusRoman-Bold") : it ? @"NimbusRoman-Italic" : @"NimbusRoman-Regular" name:n size:z weight:w italic:it];
    uk_missing([[@"Schrift " stringByAppendingString:n] UTF8String]);
    return nil;
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)s {
    static NSDictionary *t;
    if (!t) t = @{UIFontTextStyleLargeTitle: @[@34, @0], UIFontTextStyleTitle1: @[@28, @0], UIFontTextStyleTitle2: @[@22, @0], UIFontTextStyleTitle3: @[@20, @0], UIFontTextStyleHeadline: @[@17, @.3],
                  UIFontTextStyleSubheadline: @[@15, @0], UIFontTextStyleBody: @[@17, @0], UIFontTextStyleCallout: @[@16, @0], UIFontTextStyleFootnote: @[@13, @0], UIFontTextStyleCaption1: @[@12, @0], UIFontTextStyleCaption2: @[@11, @0]};
    NSArray *a = t[s] ?: @[@17, @0]; return uk_font([a[0] doubleValue], [a[1] doubleValue]);
}
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)s compatibleWithTraitCollection:(UITraitCollection *)t { return [self preferredFontForTextStyle:s]; }
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)d size:(CGFloat)z {
    if (z <= 0) z = d.pointSize ?: 17;
    NSDictionary *a = d.fontAttributes, *t = a[UIFontDescriptorTraitsAttribute]; UIFontDescriptorSymbolicTraits s = d.symbolicTraits;
    UIFontWeight w = t[UIFontWeightTrait] ? [t[UIFontWeightTrait] doubleValue] : s & UIFontDescriptorTraitBold ? .4 : 0; BOOL it = (s & UIFontDescriptorTraitItalic) != 0;
    NSString *n = a[UIFontDescriptorNameAttribute], *fam = a[UIFontDescriptorFamilyAttribute];
    if (s & UIFontDescriptorTraitMonoSpace) return [self uk:mono(w, it) name:@".SFUIMono-Regular" size:z weight:w italic:it];
    if (n && ![n hasPrefix:@".SFUI"] && !(s & 3)) return [self fontWithName:n size:z] ?: uk_font(z, w);
    if ((fam ?: n) && ![(fam ?: n) hasPrefix:@"."] ) { UIFont *f = [self fontWithName:[NSString stringWithFormat:@"%@-%@%@", [[(fam ?: n) componentsSeparatedByString:@"-"][0] stringByReplacingOccurrencesOfString:@" " withString:@""], w >= .3 ? @"Bold" : @"", it ? @"Italic" : w >= .3 ? @"" : @"Regular"] size:z]; if (f) return f; }
    if (n && !t[UIFontWeightTrait] && !(s & UIFontDescriptorTraitBold)) w = weight_of(n);
    return [self uk:inter(w, it) name:it ? [NSString stringWithFormat:@".SFUI-%@Italic", w >= .3 ? @"Bold" : @"Regular"] : uk_font(z, w).fontName size:z weight:w italic:it];
}
- (instancetype)initWithCoder:(NSCoder *)c {
    CGFloat z = [c decodeDoubleForKey:@"UIFontPointSize"]; NSString *n = [c decodeObjectForKey:@"UIFontName"], *st = [c decodeObjectForKey:@"UIFontTextStyleForScaling"]; if (z <= 0) z = 17; (void)st;
    NSInteger tr = [c decodeIntegerForKey:@"UIFontTraits"]; UIFontDescriptor *d = [c decodeObjectForKey:@"UIFontDescriptor"];
    if ([c decodeBoolForKey:@"UISystemFont"] || !n) { UIFontWeight w = d && [d.fontAttributes[UIFontDescriptorTraitsAttribute] isKindOfClass:[NSDictionary class]] ? [d.fontAttributes[UIFontDescriptorTraitsAttribute][UIFontWeightTrait] doubleValue] : tr & 2 ? .3 : n ? weight_of(n) : 0; return (id)(tr & 1 ? [UIFont italicSystemFontOfSize:z] : uk_font(z, w)); }
    return (id)([UIFont fontWithName:n size:z] ?: uk_font(z, weight_of(n)));
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:self.fontName forKey:@"UIFontName"]; [c encodeDouble:_size forKey:@"UIFontPointSize"]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (CGFontRef)ukCGFont { return _cgFont; }
- (UIFontWeight)ukWeight { return _weight; }
- (BOOL)ukItalic { return _italic; }
- (UIFont *)fontWithSize:(CGFloat)z { NSString *a = g_appFonts[_req] ? _req : _ns ? [_ns performSelector:@selector(fontName)] : _req; return [UIFont uk:a name:_req size:z weight:_weight italic:_italic]; }
- (NSString *)fontName { return _req; }
- (NSString *)familyName { return [_req hasPrefix:@".SFUI"] ? @".AppleSystemUIFont" : [_req componentsSeparatedByString:@"-"][0]; }
- (CGFloat)pointSize { return _size; }
- (CGFloat)ascender { return _asc; }
- (CGFloat)descender { return _desc; }
- (CGFloat)capHeight { return _cap; }
- (CGFloat)xHeight { return _xh; }
- (CGFloat)leading { return 0; }
- (CGFloat)lineHeight { return _asc - _desc; }
- (UIFontDescriptor *)fontDescriptor {
    UIFontDescriptorSymbolicTraits s = (_weight >= .3 ? UIFontDescriptorTraitBold : 0) | (_italic ? UIFontDescriptorTraitItalic : 0) | (_mono ? UIFontDescriptorTraitMonoSpace : 0);
    return [UIFontDescriptor fontDescriptorWithFontAttributes:@{UIFontDescriptorNameAttribute: _req, UIFontDescriptorSizeAttribute: @(_size), UIFontDescriptorTraitsAttribute: @{UIFontSymbolicTrait: @(s), UIFontWeightTrait: @(_weight)}}];
}
+ (NSArray<NSString *> *)familyNames { return @[@"Helvetica Neue", @"Inter", @"Menlo", @"Georgia"]; }
+ (NSArray<NSString *> *)fontNamesForFamilyName:(NSString *)f { load_app_fonts(); NSMutableArray *a = [NSMutableArray array]; NSString *k = [f stringByReplacingOccurrencesOfString:@" " withString:@""]; for (NSString *n in g_appFonts) if ([n hasPrefix:k]) [a addObject:n]; if (!a.count) for (NSString *s in @[@"", @"-Bold", @"-Italic"]) [a addObject:[k stringByAppendingString:s]]; return a; }
- (NSString *)description { return [NSString stringWithFormat:@"<UIFont: %@ %g>", _req, _size]; }
+ (CGFloat)labelFontSize { return 17; } + (CGFloat)buttonFontSize { return 18; } + (CGFloat)smallSystemFontSize { return 12; } + (CGFloat)systemFontSize { return 14; }
/* Darlings CTLine und CTFont fragen eine Schrift wie ein NSFont */
- (id)forwardingTargetForSelector:(SEL)s { return _ns; }
- (void)getGlyphs:(NSUInteger *)g forCharacters:(const unichar *)c length:(NSUInteger)n { CGGlyph *t = calloc(n + 1, 2); CGFontGetGlyphsForUnichars_(_cgFont, c, t, n); for (NSUInteger i = 0; i < n; i++) g[i] = t[i]; free(t); }
- (CGSize)advancementForGlyph:(NSUInteger)g { CGGlyph k = (CGGlyph)g; int a = 0; CGFontGetGlyphAdvances(_cgFont, &k, 1, &a); return CGSizeMake(a * _size / _upm, 0); }
/* Zeichen -> Glyphen: über das NSFont, das AppKit dafür hat; ohne (App-Schriften) über CoreGraphics */
void CGFontGetGlyphsForUnichars_(CGFontRef f, const unichar *c, CGGlyph *g, size_t n) { CTFontRef t = ct_of(f); if (t && n) CTFontGetGlyphsForCharacters(t, c, g, n); }
@end

@implementation UIFontDescriptor { NSDictionary *_a; }
- (instancetype)initWithFontAttributes:(NSDictionary *)a { if ((self = [super init])) _a = [a copy] ?: @{}; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithFontAttributes:[c decodeObjectForKey:@"UIFontDescriptorAttributes"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_a forKey:@"UIFontDescriptorAttributes"]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)z { return self; }
+ (UIFontDescriptor *)fontDescriptorWithFontAttributes:(NSDictionary *)a { return [[self alloc] initWithFontAttributes:a]; }
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)n size:(CGFloat)z { return [[self alloc] initWithFontAttributes:@{UIFontDescriptorNameAttribute: n ?: @"", UIFontDescriptorSizeAttribute: @(z)}]; }
+ (UIFontDescriptor *)fontDescriptorWithName:(NSString *)n matrix:(CGAffineTransform)m { return [self fontDescriptorWithName:n size:0]; }
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)s { UIFont *f = [UIFont preferredFontForTextStyle:s]; return [f.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorTextStyleAttribute: s}]; }
+ (UIFontDescriptor *)preferredFontDescriptorWithTextStyle:(UIFontTextStyle)s compatibleWithTraitCollection:(UITraitCollection *)t { return [self preferredFontDescriptorWithTextStyle:s]; }
- (NSString *)postscriptName { return _a[UIFontDescriptorNameAttribute] ?: @""; }
- (CGFloat)pointSize { return [_a[UIFontDescriptorSizeAttribute] doubleValue]; }
- (CGAffineTransform)matrix { return CGAffineTransformIdentity; }
- (UIFontDescriptorSymbolicTraits)symbolicTraits { return [_a[UIFontDescriptorTraitsAttribute][UIFontSymbolicTrait] unsignedIntValue]; }
- (id)objectForKey:(NSString *)k { return _a[k]; }
- (NSDictionary *)fontAttributes { return _a; }
- (NSArray *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)k { return @[self]; }
- (UIFontDescriptor *)fontDescriptorByAddingAttributes:(NSDictionary *)a { NSMutableDictionary *d = [_a mutableCopy]; NSMutableDictionary *t = [_a[UIFontDescriptorTraitsAttribute] mutableCopy]; [d addEntriesFromDictionary:a]; if (t && a[UIFontDescriptorTraitsAttribute]) { [t addEntriesFromDictionary:a[UIFontDescriptorTraitsAttribute]]; d[UIFontDescriptorTraitsAttribute] = t; } return [[UIFontDescriptor alloc] initWithFontAttributes:d]; }
- (UIFontDescriptor *)fontDescriptorWithSize:(CGFloat)z { return [self fontDescriptorByAddingAttributes:@{UIFontDescriptorSizeAttribute: @(z)}]; }
- (UIFontDescriptor *)fontDescriptorWithSymbolicTraits:(UIFontDescriptorSymbolicTraits)s {
    NSMutableDictionary *t = [_a[UIFontDescriptorTraitsAttribute] mutableCopy] ?: [NSMutableDictionary dictionary]; BOOL was = self.symbolicTraits & 2, is = s & 2;
    t[UIFontSymbolicTrait] = @(s); if (was != is) t[UIFontWeightTrait] = is ? @.4 : @0;
    NSMutableDictionary *d = [_a mutableCopy]; d[UIFontDescriptorTraitsAttribute] = t; return [[UIFontDescriptor alloc] initWithFontAttributes:d];
}
- (UIFontDescriptor *)fontDescriptorWithFamily:(NSString *)f { NSMutableDictionary *d = [_a mutableCopy]; [d removeObjectForKey:UIFontDescriptorNameAttribute]; d[UIFontDescriptorFamilyAttribute] = f; return [[UIFontDescriptor alloc] initWithFontAttributes:d]; }
- (UIFontDescriptor *)fontDescriptorWithFace:(NSString *)f { return self; }
- (UIFontDescriptor *)fontDescriptorWithMatrix:(CGAffineTransform)m { return self; }
- (UIFontDescriptor *)fontDescriptorWithDesign:(UIFontDescriptorSystemDesign)d { return [d isEqualToString:UIFontDescriptorSystemDesignMonospaced] ? [self fontDescriptorWithSymbolicTraits:self.symbolicTraits | UIFontDescriptorTraitMonoSpace] : self; }
@end

@implementation UIFontMetrics
+ (UIFontMetrics *)defaultMetrics { static UIFontMetrics *m; if (!m) m = [[self alloc] initForTextStyle:UIFontTextStyleBody]; return m; }
+ (instancetype)metricsForTextStyle:(UIFontTextStyle)s { return [[self alloc] initForTextStyle:s]; }
- (instancetype)initForTextStyle:(UIFontTextStyle)s { return [super init]; }
- (UIFont *)scaledFontForFont:(UIFont *)f { return f; }
- (UIFont *)scaledFontForFont:(UIFont *)f maximumPointSize:(CGFloat)m { return f.pointSize > m && m > 0 ? [f fontWithSize:m] : f; }
- (UIFont *)scaledFontForFont:(UIFont *)f compatibleWithTraitCollection:(UITraitCollection *)t { return f; }
- (UIFont *)scaledFontForFont:(UIFont *)f maximumPointSize:(CGFloat)m compatibleWithTraitCollection:(UITraitCollection *)t { return [self scaledFontForFont:f maximumPointSize:m]; }
- (CGFloat)scaledValueForValue:(CGFloat)v { return v; }
- (CGFloat)scaledValueForValue:(CGFloat)v compatibleWithTraitCollection:(UITraitCollection *)t { return v; }
@end
NSComparisonResult UIContentSizeCategoryCompareToCategory(UIContentSizeCategory a, UIContentSizeCategory b) {
    static NSArray *o; if (!o) o = @[UIContentSizeCategoryExtraSmall, UIContentSizeCategorySmall, UIContentSizeCategoryMedium, UIContentSizeCategoryLarge, UIContentSizeCategoryExtraLarge, UIContentSizeCategoryExtraExtraLarge, UIContentSizeCategoryExtraExtraExtraLarge,
        UIContentSizeCategoryAccessibilityMedium, UIContentSizeCategoryAccessibilityLarge, UIContentSizeCategoryAccessibilityExtraLarge, UIContentSizeCategoryAccessibilityExtraExtraLarge, UIContentSizeCategoryAccessibilityExtraExtraExtraLarge];
    return [@([o indexOfObject:a]) compare:@([o indexOfObject:b])];
}
BOOL UIContentSizeCategoryIsAccessibilityCategory(UIContentSizeCategory c) { return [c rangeOfString:@"Accessibility"].location != NSNotFound; }

#pragma mark - Pfade

@implementation UIBezierPath { CGMutablePathRef _p; CGFloat *_dash; NSInteger _nd; CGFloat _phase; }
- (instancetype)init { if ((self = [super init])) { _p = CGPathCreateMutable(); _lineWidth = 1; _miterLimit = 10; _flatness = .6; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)dealloc { CGPathRelease(_p); free(_dash); }
- (id)copyWithZone:(NSZone *)z { UIBezierPath *b = [[self class] new]; CGPathAddPath(b->_p, NULL, _p); b.lineWidth = _lineWidth; b.lineCapStyle = _lineCapStyle; b.lineJoinStyle = _lineJoinStyle; b.miterLimit = _miterLimit; b.usesEvenOddFillRule = _usesEvenOddFillRule; if (_nd) [b setLineDash:_dash count:_nd phase:_phase]; return b; }
+ (instancetype)bezierPath { return [self new]; }
+ (instancetype)bezierPathWithRect:(CGRect)r { UIBezierPath *b = [self new]; CGPathAddRect(b->_p, NULL, r); return b; }
+ (instancetype)bezierPathWithOvalInRect:(CGRect)r { UIBezierPath *b = [self new]; CGPathAddEllipseInRect(b->_p, NULL, r); return b; }
+ (instancetype)bezierPathWithRoundedRect:(CGRect)r cornerRadius:(CGFloat)c { return [self bezierPathWithRoundedRect:r byRoundingCorners:UIRectCornerAllCorners cornerRadii:CGSizeMake(c, c)]; }
+ (instancetype)bezierPathWithRoundedRect:(CGRect)r byRoundingCorners:(UIRectCorner)k cornerRadii:(CGSize)s {
    UIBezierPath *b = [self new]; CGMutablePathRef p = b->_p; double x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height, m = fmin(w, h) / 2, c = fmin(fmax(0, s.width), m);
    if (c <= 0) { CGPathAddRect(p, NULL, r); return b; }
    double tl = k & UIRectCornerTopLeft ? c : 0, tr = k & UIRectCornerTopRight ? c : 0, bl = k & UIRectCornerBottomLeft ? c : 0, br = k & UIRectCornerBottomRight ? c : 0, q = .5522847;
    CGPathMoveToPoint(p, NULL, x + tl, y); CGPathAddLineToPoint(p, NULL, x + w - tr, y);
    if (tr) CGPathAddCurveToPoint(p, NULL, x + w - tr + tr * q, y, x + w, y + tr - tr * q, x + w, y + tr);
    CGPathAddLineToPoint(p, NULL, x + w, y + h - br); if (br) CGPathAddCurveToPoint(p, NULL, x + w, y + h - br + br * q, x + w - br + br * q, y + h, x + w - br, y + h);
    CGPathAddLineToPoint(p, NULL, x + bl, y + h); if (bl) CGPathAddCurveToPoint(p, NULL, x + bl - bl * q, y + h, x, y + h - bl + bl * q, x, y + h - bl);
    CGPathAddLineToPoint(p, NULL, x, y + tl); if (tl) CGPathAddCurveToPoint(p, NULL, x, y + tl - tl * q, x + tl - tl * q, y, x + tl, y);
    CGPathCloseSubpath(p); return b;
}
+ (instancetype)bezierPathWithArcCenter:(CGPoint)c radius:(CGFloat)r startAngle:(CGFloat)a endAngle:(CGFloat)e clockwise:(BOOL)cw { UIBezierPath *b = [self new]; [b addArcWithCenter:c radius:r startAngle:a endAngle:e clockwise:cw]; return b; }
+ (instancetype)bezierPathWithCGPath:(CGPathRef)p { UIBezierPath *b = [self new]; if (p) CGPathAddPath(b->_p, NULL, p); return b; }
- (CGPathRef)CGPath { return _p; }
- (void)setCGPath:(CGPathRef)p { CGMutablePathRef n = CGPathCreateMutable(); if (p) CGPathAddPath(n, NULL, p); CGPathRelease(_p); _p = n; }
- (void)moveToPoint:(CGPoint)p { CGPathMoveToPoint(_p, NULL, p.x, p.y); }
- (void)addLineToPoint:(CGPoint)p { if (CGPathIsEmpty(_p)) CGPathMoveToPoint(_p, NULL, p.x, p.y); else CGPathAddLineToPoint(_p, NULL, p.x, p.y); }
- (void)addCurveToPoint:(CGPoint)p controlPoint1:(CGPoint)a controlPoint2:(CGPoint)b { CGPathAddCurveToPoint(_p, NULL, a.x, a.y, b.x, b.y, p.x, p.y); }
- (void)addQuadCurveToPoint:(CGPoint)p controlPoint:(CGPoint)c { CGPathAddQuadCurveToPoint(_p, NULL, c.x, c.y, p.x, p.y); }
- (void)addArcWithCenter:(CGPoint)c radius:(CGFloat)r startAngle:(CGFloat)a endAngle:(CGFloat)e clockwise:(BOOL)cw {
    /* selbst in Kurven zerlegt: unabhängig davon, wie CoreGraphics hier Drehsinn und volle Kreise auslegt */
    double d = e - a; if (cw) { while (d < 0) d += 2 * M_PI; if (d > 2 * M_PI) d = 2 * M_PI; } else { while (d > 0) d -= 2 * M_PI; if (d < -2 * M_PI) d = -2 * M_PI; }
    int n = (int)ceil(fabs(d) / (M_PI / 2) - 1e-9); if (n < 1) n = 1; double s = d / n, k = 4. / 3 * tan(s / 4);
    [self addLineToPoint:CGPointMake(c.x + r * cos(a), c.y + r * sin(a))];
    for (int i = 0; i < n; i++) { double u = a + i * s, v = u + s;
        CGPathAddCurveToPoint(_p, NULL, c.x + r * (cos(u) - k * sin(u)), c.y + r * (sin(u) + k * cos(u)), c.x + r * (cos(v) + k * sin(v)), c.y + r * (sin(v) - k * cos(v)), c.x + r * cos(v), c.y + r * sin(v)); }
}
- (void)closePath { if (!CGPathIsEmpty(_p)) CGPathCloseSubpath(_p); }
- (void)removeAllPoints { CGPathRelease(_p); _p = CGPathCreateMutable(); }
- (void)appendPath:(UIBezierPath *)b { if (b) CGPathAddPath(_p, NULL, b->_p); }
static void rev_collect(void *i, const CGPathElement *e) { NSMutableArray *a = (__bridge id)i; int n[] = {1, 1, 2, 3, 0}; NSMutableArray *p = [NSMutableArray arrayWithObject:@(e->type)]; for (int k = 0; k < n[e->type]; k++) [p addObject:[NSValue valueWithCGPoint:e->points[k]]]; [a addObject:p]; }
- (UIBezierPath *)bezierPathByReversingPath {
    NSMutableArray *a = [NSMutableArray array]; CGPathApply(_p, (__bridge void *)a, rev_collect); UIBezierPath *b = [UIBezierPath new]; NSUInteger i = 0;
    while (i < a.count) {
        NSUInteger j = i + 1; while (j < a.count && [a[j][0] intValue] != 0) j++;
        BOOL closed = NO; NSMutableArray *seg = [NSMutableArray array]; for (NSUInteger k = i; k < j; k++) { if ([a[k][0] intValue] == 4) closed = YES; else [seg addObject:a[k]]; }
        if (seg.count) { [b moveToPoint:[[seg.lastObject lastObject] CGPointValue]];
            for (NSUInteger k = seg.count - 1; k > 0; k--) { NSArray *s = seg[k]; CGPoint e = [[seg[k - 1] lastObject] CGPointValue]; int t = [s[0] intValue];
                if (t == 1) [b addLineToPoint:e]; else if (t == 2) [b addQuadCurveToPoint:e controlPoint:[s[1] CGPointValue]]; else [b addCurveToPoint:e controlPoint1:[s[2] CGPointValue] controlPoint2:[s[1] CGPointValue]]; }
            if (closed) [b closePath]; }
        i = j;
    }
    return b;
}
- (void)applyTransform:(CGAffineTransform)t { CGMutablePathRef n = CGPathCreateMutable(); CGPathAddPath(n, &t, _p); CGPathRelease(_p); _p = n; }
- (BOOL)isEmpty { return CGPathIsEmpty(_p); }
- (CGRect)bounds { return CGPathIsEmpty(_p) ? CGRectNull : CGPathGetBoundingBox(_p); }
- (CGPoint)currentPoint { return CGPathGetCurrentPoint(_p); }
- (BOOL)containsPoint:(CGPoint)p { return CGPathContainsPoint(_p, NULL, p, _usesEvenOddFillRule); }
- (void)setLineDash:(const CGFloat *)d count:(NSInteger)n phase:(CGFloat)p { free(_dash); _dash = NULL; _nd = d ? n : 0; _phase = p; if (_nd) { _dash = malloc(sizeof(CGFloat) * _nd); memcpy(_dash, d, sizeof(CGFloat) * _nd); } }
- (void)getLineDash:(CGFloat *)d count:(NSInteger *)n phase:(CGFloat *)p { if (d) memcpy(d, _dash, sizeof(CGFloat) * _nd); if (n) *n = _nd; if (p) *p = _phase; }
- (void)fill { CGContextRef c = UIGraphicsGetCurrentContext(); if (!c || CGPathIsEmpty(_p)) return; CGContextSaveGState(c); CGContextBeginPath(c); CGContextAddPath(c, _p); if (_usesEvenOddFillRule) CGContextEOFillPath(c); else CGContextFillPath(c); CGContextRestoreGState(c); }
- (void)stroke {
    CGContextRef c = UIGraphicsGetCurrentContext(); if (!c || CGPathIsEmpty(_p)) return; CGContextSaveGState(c);
    CGContextSetLineWidth(c, _lineWidth); CGContextSetLineCap(c, _lineCapStyle); CGContextSetLineJoin(c, _lineJoinStyle); CGContextSetMiterLimit(c, _miterLimit); if (_nd) CGContextSetLineDash(c, _phase, _dash, _nd);
    CGContextBeginPath(c); CGContextAddPath(c, _p); CGContextStrokePath(c); CGContextRestoreGState(c);
}
- (void)fillWithBlendMode:(CGBlendMode)m alpha:(CGFloat)a { CGContextRef c = UIGraphicsGetCurrentContext(); if (!c) return; CGContextSaveGState(c); CGContextSetBlendMode(c, m); CGContextSetAlpha(c, a); [self fill]; CGContextRestoreGState(c); }
- (void)strokeWithBlendMode:(CGBlendMode)m alpha:(CGFloat)a { CGContextRef c = UIGraphicsGetCurrentContext(); if (!c) return; CGContextSaveGState(c); CGContextSetBlendMode(c, m); CGContextSetAlpha(c, a); [self stroke]; CGContextRestoreGState(c); }
- (void)addClip { CGContextRef c = UIGraphicsGetCurrentContext(); if (!c) return; CGContextBeginPath(c); CGContextAddPath(c, _p); if (_usesEvenOddFillRule) CGContextEOClip(c); else CGContextClip(c); }
@end

#pragma mark - Zeichenkontexte

typedef struct UKCtx { CGContextRef c; CLKPixels *__unsafe_unretained px; CGFloat scale; struct UKCtx *up; } UKCtx;
static __thread UKCtx *t_ctx;
CGContextRef UIGraphicsGetCurrentContext(void) { return t_ctx ? t_ctx->c : NULL; }
void UIGraphicsPushContext(CGContextRef c) { UKCtx *n = calloc(1, sizeof *n); n->c = CGContextRetain(c); n->scale = clkhost_scale(); n->up = t_ctx; t_ctx = n; }
void UIGraphicsPopContext(void) { UKCtx *n = t_ctx; if (!n) return; t_ctx = n->up; if (n->px) CFRelease((__bridge CFTypeRef)n->px); CGContextRelease(n->c); free(n); }
void UIGraphicsBeginImageContextWithOptions(CGSize z, BOOL opaque, CGFloat s) {
    if (s <= 0) s = clkhost_scale();
    int w = (int)ceil(z.width * s - 1e-6), h = (int)ceil(z.height * s - 1e-6); if (w < 1) w = 1; if (h < 1) h = 1;
    CLKPixels *px = [[CLKPixels alloc] initWithWidth:w height:h]; if (!px) { px = [[CLKPixels alloc] initWithWidth:1 height:1]; h = 1; }
    if (opaque) for (long i = 0, n = (long)px->w * px->h; i < n; i++) px->px[i] = 0xff000000;
    UKCtx *n = calloc(1, sizeof *n); n->c = [px newContext]; n->px = (__bridge CLKPixels *)CFBridgingRetain(px); n->scale = s; n->up = t_ctx; t_ctx = n;
    CGContextTranslateCTM(n->c, 0, h); CGContextScaleCTM(n->c, s, -s);
}
void UIGraphicsBeginImageContext(CGSize z) { UIGraphicsBeginImageContextWithOptions(z, NO, 1); }
CLKPixels *uk_ctx_pixels(void) { return t_ctx ? t_ctx->px : nil; }
UIImage *UIGraphicsGetImageFromCurrentImageContext(void) { if (!t_ctx) return nil; CGContextFlush(t_ctx->c); CGImageRef i = CGBitmapContextCreateImage(t_ctx->c); if (!i) return nil; UIImage *u = [UIImage imageWithCGImage:i scale:t_ctx->scale orientation:UIImageOrientationUp]; CGImageRelease(i); return u; }
void UIGraphicsEndImageContext(void) { UIGraphicsPopContext(); }
void UIRectFill(CGRect r) { CGContextRef c = UIGraphicsGetCurrentContext(); if (c) CGContextFillRect(c, r); }
void UIRectFillUsingBlendMode(CGRect r, CGBlendMode m) { CGContextRef c = UIGraphicsGetCurrentContext(); if (!c) return; CGContextSaveGState(c); CGContextSetBlendMode(c, m); CGContextFillRect(c, r); CGContextRestoreGState(c); }
void UIRectFrame(CGRect r) { CGContextRef c = UIGraphicsGetCurrentContext(); if (c) CGContextStrokeRectWithWidth(c, CGRectInset(r, .5, .5), 1); }
void UIRectFrameUsingBlendMode(CGRect r, CGBlendMode m) { UIRectFrame(r); }
void UIRectClip(CGRect r) { CGContextRef c = UIGraphicsGetCurrentContext(); if (c) CGContextClipToRect(c, r); }
BOOL UIGraphicsBeginPDFContextToFile(NSString *p, CGRect b, NSDictionary *d) { uk_missing("PDF-Kontext"); return NO; }
void UIGraphicsBeginPDFContextToData(NSMutableData *o, CGRect b, NSDictionary *d) { uk_missing("PDF-Kontext"); }
void UIGraphicsEndPDFContext(void) {} void UIGraphicsBeginPDFPage(void) {} void UIGraphicsBeginPDFPageWithInfo(CGRect b, NSDictionary *d) {}
CGRect UIGraphicsGetPDFContextBounds(void) { return CGRectZero; }

@implementation UIGraphicsRendererFormat { @public CGRect _b; }
+ (instancetype)defaultFormat { return [self new]; }
+ (instancetype)preferredFormat { return [self new]; }
+ (instancetype)formatForTraitCollection:(UITraitCollection *)t { return [self new]; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (CGRect)bounds { return _b; }
@end
@implementation UIGraphicsImageRendererFormat
- (instancetype)init { if ((self = [super init])) self.scale = clkhost_scale(); return self; }
@end
@implementation UIGraphicsRendererContext { @public CGContextRef _c; UIGraphicsRendererFormat *_f; }
- (CGContextRef)CGContext { return _c; }
- (UIGraphicsRendererFormat *)format { return _f; }
- (void)fillRect:(CGRect)r { CGContextFillRect(_c, r); }
- (void)fillRect:(CGRect)r blendMode:(CGBlendMode)m { UIRectFillUsingBlendMode(r, m); }
- (void)strokeRect:(CGRect)r { UIRectFrame(r); }
- (void)strokeRect:(CGRect)r blendMode:(CGBlendMode)m { UIRectFrame(r); }
- (void)clipToRect:(CGRect)r { CGContextClipToRect(_c, r); }
@end
@implementation UIGraphicsImageRendererContext
- (UIImage *)currentImage { return UIGraphicsGetImageFromCurrentImageContext(); }
@end
@implementation UIGraphicsRenderer { @public CGRect _bounds; UIGraphicsRendererFormat *_format; }
- (instancetype)initWithBounds:(CGRect)b { return [self initWithBounds:b format:[UIGraphicsImageRendererFormat new]]; }
- (instancetype)initWithBounds:(CGRect)b format:(UIGraphicsRendererFormat *)f { if ((self = [super init])) { _bounds = b; _format = f; f->_b = b; } return self; }
- (UIGraphicsRendererFormat *)format { return _format; }
- (BOOL)allowsImageOutput { return YES; }
@end
@implementation UIGraphicsImageRenderer
- (instancetype)initWithSize:(CGSize)z { return [self initWithSize:z format:[UIGraphicsImageRendererFormat new]]; }
- (instancetype)initWithSize:(CGSize)z format:(UIGraphicsImageRendererFormat *)f { return [super initWithBounds:(CGRect){CGPointZero, z} format:f]; }
- (instancetype)initWithBounds:(CGRect)b format:(UIGraphicsImageRendererFormat *)f { return [super initWithBounds:b format:f]; }
- (UIImage *)imageWithActions:(UIGraphicsImageDrawingActions)a {
    UIGraphicsImageRendererFormat *f = (id)_format; UIGraphicsBeginImageContextWithOptions(_bounds.size, f.opaque, f.scale);
    CGContextTranslateCTM(t_ctx->c, -_bounds.origin.x, -_bounds.origin.y);
    UIGraphicsImageRendererContext *x = [UIGraphicsImageRendererContext new]; x->_c = t_ctx->c; x->_f = f; a(x);
    UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return i;
}
- (NSData *)PNGDataWithActions:(UIGraphicsImageDrawingActions)a { return UIImagePNGRepresentation([self imageWithActions:a]); }
- (NSData *)JPEGDataWithCompressionQuality:(CGFloat)q actions:(UIGraphicsImageDrawingActions)a { return UIImageJPEGRepresentation([self imageWithActions:a], q); }
@end

#pragma mark - Geometrie

NSString *NSStringFromCGPoint(CGPoint p) { return [NSString stringWithFormat:@"{%.17g, %.17g}", p.x, p.y]; }
NSString *NSStringFromCGVector(CGVector p) { return [NSString stringWithFormat:@"{%.17g, %.17g}", p.dx, p.dy]; }
NSString *NSStringFromCGSize(CGSize p) { return [NSString stringWithFormat:@"{%.17g, %.17g}", p.width, p.height]; }
NSString *NSStringFromCGRect(CGRect r) { return [NSString stringWithFormat:@"{{%.17g, %.17g}, {%.17g, %.17g}}", r.origin.x, r.origin.y, r.size.width, r.size.height]; }
NSString *NSStringFromCGAffineTransform(CGAffineTransform t) { return [NSString stringWithFormat:@"[%.17g, %.17g, %.17g, %.17g, %.17g, %.17g]", t.a, t.b, t.c, t.d, t.tx, t.ty]; }
NSString *NSStringFromUIEdgeInsets(UIEdgeInsets i) { return [NSString stringWithFormat:@"{%.17g, %.17g, %.17g, %.17g}", i.top, i.left, i.bottom, i.right]; }
NSString *NSStringFromDirectionalEdgeInsets(NSDirectionalEdgeInsets i) { return [NSString stringWithFormat:@"{%.17g, %.17g, %.17g, %.17g}", i.top, i.leading, i.bottom, i.trailing]; }
NSString *NSStringFromUIOffset(UIOffset o) { return [NSString stringWithFormat:@"{%.17g, %.17g}", o.horizontal, o.vertical]; }
static void nums(NSString *s, double *v, int n) { const char *p = s.UTF8String ?: ""; for (int i = 0; i < n; i++) { while (*p && !strchr("0123456789+-.", *p)) p++; char *e; v[i] = strtod(p, &e); if (e == p) break; p = e; } }
CGPoint CGPointFromString(NSString *s) { double v[2] = {0}; nums(s, v, 2); return CGPointMake(v[0], v[1]); }
CGVector CGVectorFromString(NSString *s) { double v[2] = {0}; nums(s, v, 2); return CGVectorMake(v[0], v[1]); }
CGSize CGSizeFromString(NSString *s) { double v[2] = {0}; nums(s, v, 2); return CGSizeMake(v[0], v[1]); }
CGRect CGRectFromString(NSString *s) { double v[4] = {0}; nums(s, v, 4); return CGRectMake(v[0], v[1], v[2], v[3]); }
CGAffineTransform CGAffineTransformFromString(NSString *s) { double v[6] = {1, 0, 0, 1, 0, 0}; nums(s, v, 6); return CGAffineTransformMake(v[0], v[1], v[2], v[3], v[4], v[5]); }
UIEdgeInsets UIEdgeInsetsFromString(NSString *s) { double v[4] = {0}; nums(s, v, 4); return UIEdgeInsetsMake(v[0], v[1], v[2], v[3]); }
NSDirectionalEdgeInsets NSDirectionalEdgeInsetsFromString(NSString *s) { double v[4] = {0}; nums(s, v, 4); return NSDirectionalEdgeInsetsMake(v[0], v[1], v[2], v[3]); }
UIOffset UIOffsetFromString(NSString *s) { double v[2] = {0}; nums(s, v, 2); return UIOffsetMake(v[0], v[1]); }
#define VAL(T, get) + (NSValue *)valueWith##T:(T)x { return [NSValue valueWithBytes:&x objCType:@encode(T)]; } - (T)get { T x; memset(&x, 0, sizeof x); [self getValue:&x]; return x; }
@implementation NSValue (UKGeometry)
VAL(CGPoint, CGPointValue) VAL(CGVector, CGVectorValue) VAL(CGSize, CGSizeValue) VAL(CGRect, CGRectValue) VAL(CGAffineTransform, CGAffineTransformValue)
VAL(UIEdgeInsets, UIEdgeInsetsValue) VAL(UIOffset, UIOffsetValue)
+ (NSValue *)valueWithDirectionalEdgeInsets:(NSDirectionalEdgeInsets)x { return [NSValue valueWithBytes:&x objCType:@encode(NSDirectionalEdgeInsets)]; }
- (NSDirectionalEdgeInsets)directionalEdgeInsetsValue { NSDirectionalEdgeInsets x = {0}; [self getValue:&x]; return x; }
@end
@implementation NSCoder (UKGeometry)
#define COD(T) - (void)encode##T:(T)x forKey:(NSString *)k { [self encodeObject:NSStringFrom##T(x) forKey:k]; }
COD(CGPoint) COD(CGVector) COD(CGSize) COD(CGRect) COD(CGAffineTransform) COD(UIEdgeInsets) COD(UIOffset)
/* Nibs: Punkt, Größe, Rechteck als Folge von Zahlen (UKNib.m legt sie als Text oder NSData ab) */
#define DEC(T, F) - (T)decode##T##ForKey:(NSString *)k { id o = [self containsValueForKey:k] ? [self decodeObjectForKey:k] : nil; return F([o isKindOfClass:[NSString class]] ? o : @""); }
DEC(CGPoint, CGPointFromString) DEC(CGVector, CGVectorFromString) DEC(CGSize, CGSizeFromString) DEC(CGRect, CGRectFromString) DEC(CGAffineTransform, CGAffineTransformFromString)
DEC(UIEdgeInsets, UIEdgeInsetsFromString) DEC(UIOffset, UIOffsetFromString)
- (void)encodeDirectionalEdgeInsets:(NSDirectionalEdgeInsets)x forKey:(NSString *)k { [self encodeObject:NSStringFromDirectionalEdgeInsets(x) forKey:k]; }
- (NSDirectionalEdgeInsets)decodeDirectionalEdgeInsetsForKey:(NSString *)k { id o = [self containsValueForKey:k] ? [self decodeObjectForKey:k] : nil; return NSDirectionalEdgeInsetsFromString([o isKindOfClass:[NSString class]] ? o : @""); }
@end
