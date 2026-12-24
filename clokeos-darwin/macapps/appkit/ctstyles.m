/* CoreText: Absatzstile, Schriftbeschreibungen und Schriftnamen (bei Darling Platzhalter mit NULL-Ergebnis).
 * Wie bei Apple sind CTParagraphStyle und NSParagraphStyle sowie CTFontDescriptor und NSFontDescriptor dieselben Objekte. CoreText linkt nicht
 * gegen AppKit, die Klassen werden zur Laufzeit gesucht; ohne AppKit trägt ClkCTStyle die Werte. */
#import <CoreText/CoreText.h>
#import <CoreText/CTParagraphStyle.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

extern const CFStringRef kCTFontSymbolicTrait, kCTFontWeightTrait, kCTFontWidthTrait, kCTFontSlantTrait;   /* constants.c, in Darlings Kopfdateien vergessen */
static id m0(id o, const char *s) { return o ? ((id (*)(id, SEL)) objc_msgSend)(o, sel_registerName(s)) : nil; }
static id m1(id o, const char *s, id a) { return o ? ((id (*)(id, SEL, id)) objc_msgSend)(o, sel_registerName(s), a) : nil; }

/* --- CTParagraphStyle ---------------------------------------------------------------------------------------------------------------- */
@interface ClkCTStyle : NSObject { NSMutableDictionary *v; } @end
@implementation ClkCTStyle
- init { self = [super init]; v = [NSMutableDictionary new]; return self; }
- (void) dealloc { [v release]; [super dealloc]; }
- copyWithZone: (NSZone *) z { return [self retain]; }
- (void) setValue: (id) x forKey: (NSString *) k { if (x) [v setObject: x forKey: k]; }
- valueForKey: (NSString *) k { return [v objectForKey: k]; }
@end

/* Art der Werte: a Ausrichtung (uint8), b uint8, c int8, f CGFloat, o Objekt */
static const struct { const char *key; char type; } spec[] = {
    { "alignment", 'a' }, { "firstLineHeadIndent", 'f' }, { "headIndent", 'f' }, { "tailIndent", 'f' }, { "tabStops", 'o' }, { "defaultTabInterval", 'f' },
    { "lineBreakMode", 'b' }, { "lineHeightMultiple", 'f' }, { "maximumLineHeight", 'f' }, { "minimumLineHeight", 'f' }, { "lineSpacing", 'f' },
    { "paragraphSpacing", 'f' }, { "paragraphSpacingBefore", 'f' }, { "baseWritingDirection", 'c' }, { NULL, 'f' }, { NULL, 'f' }, { "lineSpacing", 'f' }, { NULL, 'b' } };
enum { NSPEC = sizeof(spec) / sizeof(spec[0]) };
/* CoreText zählt links, rechts, Mitte; AppKit auf arm64 links, Mitte, rechts. Die Umrechnung ist ihre eigene Umkehrung. */
static int swap_alignment(int a) {
#if __arm64__
    return a == 1 ? 2 : a == 2 ? 1 : a;
#else
    return a;
#endif
}

CTParagraphStyleRef CTParagraphStyleCreate(const CTParagraphStyleSetting *s, size_t n) {
    Class c = objc_getClass("NSMutableParagraphStyle") ?: [ClkCTStyle class];
    id p = [[c alloc] init];
    for (size_t i = 0; s && i < n; i++) {
        unsigned k = s[i].spec;
        if (k >= NSPEC || !spec[k].key || !s[i].value) continue;
        id v = nil;
        switch (spec[k].type) {
        case 'a': v = [NSNumber numberWithInt: swap_alignment(*(const uint8_t *) s[i].value)]; break;
        case 'b': v = [NSNumber numberWithInt: *(const uint8_t *) s[i].value]; break;
        case 'c': v = [NSNumber numberWithInt: *(const int8_t *) s[i].value]; break;
        case 'f': v = [NSNumber numberWithDouble: s[i].valueSize == sizeof(float) ? *(const float *) s[i].value : *(const CGFloat *) s[i].value]; break;
        case 'o': v = *(id const *) s[i].value; break;
        }
        if (v) [p setValue: v forKey: [NSString stringWithUTF8String: spec[k].key]];
    }
    return (CTParagraphStyleRef) p;
}
CTParagraphStyleRef CTParagraphStyleCreateCopy(CTParagraphStyleRef p) { return (CTParagraphStyleRef) [(id) p copy]; }
CFTypeID CTParagraphStyleGetTypeID(void) { return 0; }
bool CTParagraphStyleGetValueForSpecifier(CTParagraphStyleRef p, CTParagraphStyleSpecifier k, size_t size, void *out) {
    if (!p || !out || (unsigned) k >= NSPEC || !spec[k].key) return false;
    id v = [(id) p valueForKey: [NSString stringWithUTF8String: spec[k].key]];
    switch (spec[k].type) {
    case 'a': if (size < 1) return false; *(uint8_t *) out = swap_alignment([v intValue]); return true;
    case 'b': case 'c': if (size < 1) return false; *(int8_t *) out = [v intValue]; return true;
    case 'o': if (size < sizeof(id)) return false; *(id *) out = v; return true;
    default: if (size < sizeof(CGFloat)) return false; *(CGFloat *) out = [v doubleValue]; return true;
    }
}

/* --- CTFontDescriptor ---------------------------------------------------------------------------------------------------------------- */
static CTFontDescriptorRef descriptor(NSDictionary *a) {
    return (CTFontDescriptorRef) [m1((id) objc_getClass("NSFontDescriptor"), "fontDescriptorWithFontAttributes:", a ?: [NSDictionary dictionary]) retain];
}
static NSDictionary *attributes(CTFontDescriptorRef d) { return m0((id) d, "fontAttributes") ?: [NSDictionary dictionary]; }
static CTFontDescriptorRef adding(CTFontDescriptorRef d, id key, id value) {
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary: attributes(d)];
    if (key && value) [a setObject: value forKey: key];
    return descriptor(a);
}
CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef a) { return descriptor((NSDictionary *) a); }
CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size) {
    NSMutableDictionary *a = [NSMutableDictionary dictionary];
    if (name) [a setObject: (id) name forKey: (id) kCTFontNameAttribute];
    if (size > 0) [a setObject: [NSNumber numberWithDouble: size] forKey: (id) kCTFontSizeAttribute];
    return descriptor(a);
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef d, CFDictionaryRef add) {
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary: attributes(d)];
    if (add) [a addEntriesFromDictionary: (NSDictionary *) add];
    return descriptor(a);
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithFamily(CTFontDescriptorRef d, CFStringRef family) { return adding(d, (id) kCTFontFamilyNameAttribute, (id) family); }
CTFontDescriptorRef CTFontDescriptorCreateCopyWithFeature(CTFontDescriptorRef d, CFNumberRef type, CFNumberRef selector) {
    NSArray *old = [attributes(d) objectForKey: (id) kCTFontFeatureSettingsAttribute] ?: [NSArray array];
    if (!type || !selector) return adding(d, nil, nil);
    NSDictionary *f = [NSDictionary dictionaryWithObjectsAndKeys: (id) type, (id) kCTFontFeatureTypeIdentifierKey, (id) selector, (id) kCTFontFeatureSelectorIdentifierKey, nil];
    return adding(d, (id) kCTFontFeatureSettingsAttribute, [old arrayByAddingObject: f]);
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithVariation(CTFontDescriptorRef d, CFNumberRef axis, CGFloat value) {
    NSMutableDictionary *v = [NSMutableDictionary dictionaryWithDictionary: [attributes(d) objectForKey: (id) kCTFontVariationAttribute] ?: [NSDictionary dictionary]];
    if (axis) [v setObject: [NSNumber numberWithDouble: value] forKey: (id) axis];
    return adding(d, (id) kCTFontVariationAttribute, v);
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithSymbolicTraits(CTFontDescriptorRef d, CTFontSymbolicTraits value, CTFontSymbolicTraits mask) {
    NSMutableDictionary *t = [NSMutableDictionary dictionaryWithDictionary: [attributes(d) objectForKey: (id) kCTFontTraitsAttribute] ?: [NSDictionary dictionary]];
    uint32_t old = [[t objectForKey: (id) kCTFontSymbolicTrait] unsignedIntValue];
    [t setObject: [NSNumber numberWithUnsignedInt: (old & ~mask) | (value & mask)] forKey: (id) kCTFontSymbolicTrait];
    return adding(d, (id) kCTFontTraitsAttribute, t);
}
CFDictionaryRef CTFontDescriptorCopyAttributes(CTFontDescriptorRef d) { return d ? (CFDictionaryRef) [attributes(d) copy] : NULL; }
CTFontDescriptorRef CTFontDescriptorCreateMatchingFontDescriptor(CTFontDescriptorRef d, CFSetRef keys) { return (CTFontDescriptorRef) [(id) d retain]; }
CFArrayRef CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef d, CFSetRef keys) { return d ? (CFArrayRef) [[NSArray alloc] initWithObjects: (id) d, nil] : NULL; }
CFTypeID CTFontDescriptorGetTypeID(void) { return 0; }
bool CTFontManagerUnregisterFontsForURL(CFURLRef url, int scope, CFErrorRef *error) { if (error) *error = NULL; return true; }

/* --- Schrift: Merkmale und Namen ----------------------------------------------------------------------------------------------------- */
/* Strichstärke nach dem Namen, Zahlen wie NSFontWeight… */
static double weight_of(NSString *n) {
    static const struct { NSString *part; double w; } t[] = { { @"ultralight", -0.8 }, { @"thin", -0.6 }, { @"semibold", 0.3 }, { @"light", -0.4 }, { @"medium", 0.23 },
        { @"heavy", 0.56 }, { @"black", 0.62 }, { @"bold", 0.4 } };
    n = [n lowercaseString];
    for (unsigned i = 0; i < sizeof t / sizeof *t; i++) if ([n rangeOfString: t[i].part].length) return t[i].w;
    return 0;
}
CFDictionaryRef CTFontCopyTraits(CTFontRef f) {
    if (!f) return NULL;
    CTFontSymbolicTraits s = CTFontGetSymbolicTraits(f);
    NSString *n = [(id) CTFontCopyPostScriptName(f) autorelease];
    return (CFDictionaryRef) [[NSDictionary alloc] initWithObjectsAndKeys: [NSNumber numberWithUnsignedInt: s], (id) kCTFontSymbolicTrait,
        [NSNumber numberWithDouble: weight_of(n)], (id) kCTFontWeightTrait, [NSNumber numberWithDouble: 0], (id) kCTFontWidthTrait,
        [NSNumber numberWithDouble: s & kCTFontItalicTrait ? 0.07 : 0], (id) kCTFontSlantTrait, nil];
}
static NSString *style_name(CTFontRef f) {
    CTFontSymbolicTraits s = CTFontGetSymbolicTraits(f);
    BOOL b = (s & kCTFontBoldTrait) != 0, i = (s & kCTFontItalicTrait) != 0;
    return b && i ? @"Bold Italic" : b ? @"Bold" : i ? @"Italic" : @"Regular";
}
CFTypeRef CTFontCopyAttribute(CTFontRef f, CFStringRef key) {
    if (!f || !key) return NULL;
    NSString *k = (NSString *) key;
    if ([k isEqual: (id) kCTFontNameAttribute]) return CTFontCopyPostScriptName(f);
    if ([k isEqual: (id) kCTFontFamilyNameAttribute]) return CTFontCopyFamilyName(f);
    if ([k isEqual: (id) kCTFontDisplayNameAttribute]) return CTFontCopyFullName(f);
    if ([k isEqual: (id) kCTFontStyleNameAttribute]) return [style_name(f) copy];
    if ([k isEqual: (id) kCTFontSizeAttribute]) return [[NSNumber numberWithDouble: CTFontGetSize(f)] retain];
    if ([k isEqual: (id) kCTFontTraitsAttribute]) return CTFontCopyTraits(f);
    return [[m0(m0((id) f, "fontDescriptor"), "fontAttributes") objectForKey: k] retain];
}
CFStringRef CTFontCopyName(CTFontRef f, CFStringRef key) {
    if (!f || !key) return NULL;
    NSString *k = (NSString *) key;
    if ([k isEqual: (id) kCTFontFamilyNameKey]) return CTFontCopyFamilyName(f);
    if ([k isEqual: (id) kCTFontPostScriptNameKey]) return CTFontCopyPostScriptName(f);
    if ([k isEqual: (id) kCTFontFullNameKey] || [k isEqual: (id) kCTFontUniqueNameKey]) return CTFontCopyFullName(f);
    if ([k isEqual: (id) kCTFontStyleNameKey]) return (CFStringRef) [style_name(f) copy];
    return NULL;
}
CFStringRef CTFontCopyLocalizedName(CTFontRef f, CFStringRef key, CFStringRef *language) {
    if (language) *language = (CFStringRef) [@"en" copy];
    return CTFontCopyName(f, key);
}
CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef d, CFStringRef key) {
    if (!d || !key) return NULL;
    id v = [attributes(d) objectForKey: (id) key];
    if (v) return [v retain];
    /* nicht gesetzt: wie bei Apple aus der passenden Schrift */
    CTFontRef f = CTFontCreateWithFontDescriptor(d, 0, NULL);
    CFTypeRef r = CTFontCopyAttribute(f, key);
    if (f) CFRelease(f);
    return r;
}
