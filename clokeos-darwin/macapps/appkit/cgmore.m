/* Weitere CoreGraphics-Funktionen, die Cocotron nicht kannte: Palettenfarbräume, Eigenschaften und Verwandte von Farbräumen, ICC-Profile, Farben
 * in anderen Farbräumen, zerlegte Transformationen, Bild-Abfragen, Datenquellen mit Rückruffunktionen. Gemessen am Mac mit dem Test cgf. */
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <Onyx2D/O2ColorSpace.h>
#import <Onyx2D/O2DataProvider.h>
#import <Onyx2D/O2Image.h>
#import <objc/runtime.h>
#include <math.h>
#include <sys/stat.h>

/* --- Farbräume ------------------------------------------------------------------------------------------------------------------- */
@interface O2ColorSpace (ClkMore)
- (void) clkSetName: (NSString *) name;
- (void) clkSetType: (O2ColorSpaceModel) type;
@end

@implementation O2ColorSpace (ClkMore)
- (void) clkSetName: (NSString *) name { _name = (CFStringRef) [name copy]; }
- (void) clkSetType: (O2ColorSpaceModel) type { _type = type; }
@end

static char iccKey;
extern CFStringRef CGColorSpaceCopyName(CGColorSpaceRef c);
#define CS(c) ((O2ColorSpace *) (c))
enum { MGray, MRGB, MCMYK, MLab, MDeviceN, MIndexed, MPattern, MXYZ };

/* ohne Namen: "" als Name, CGColorSpaceCopyName liefert dann NULL */
static CGColorSpaceRef unnamed(int model) {
    O2ColorSpace *c = model == MGray ? O2ColorSpaceCreateDeviceGray() : model == MCMYK ? O2ColorSpaceCreateDeviceCMYK() : O2ColorSpaceCreateDeviceRGB();
    [c clkSetType: model];
    [c clkSetName: @""];
    return (CGColorSpaceRef) c;
}

static NSString *shortName(CGColorSpaceRef c) {
    NSString *n = [(NSString *) CGColorSpaceCopyName(c) autorelease];
    return [n hasPrefix: @"kCGColorSpace"] ? [n substringFromIndex: 13] : n;
}

static CGColorSpaceRef named(NSString *kurz) { return CGColorSpaceCreateWithName((CFStringRef) [@"kCGColorSpace" stringByAppendingString: kurz]); }

CGColorSpaceRef CGColorSpaceCreateIndexed(CGColorSpaceRef base, size_t last, const unsigned char *table) {
    if (base == NULL || table == NULL || last > 255 || CGColorSpaceGetModel(base) == MIndexed || CGColorSpaceGetModel(base) == MPattern)
        return NULL;
    return (CGColorSpaceRef) [[O2ColorSpace_indexed alloc] initWithColorSpace: CS(base) hival: last bytes: table];
}

CGColorSpaceRef CGColorSpaceGetBaseColorSpace(CGColorSpaceRef c) {
    return CGColorSpaceGetModel(c) == MIndexed ? (CGColorSpaceRef) [(O2ColorSpace_indexed *) c baseColorSpace] : NULL;
}

CGColorSpaceRef CGColorSpaceCopyBaseColorSpace(CGColorSpaceRef c) { return CGColorSpaceRetain(CGColorSpaceGetBaseColorSpace(c)); }

size_t CGColorSpaceGetColorTableCount(CGColorSpaceRef c) { return CGColorSpaceGetModel(c) == MIndexed ? [(O2ColorSpace_indexed *) c hival] + 1 : 0; }

void CGColorSpaceGetColorTable(CGColorSpaceRef c, uint8_t *table) {
    size_t n = CGColorSpaceGetColorTableCount(c);
    if (n != 0 && table != NULL)
        memcpy(table, [(O2ColorSpace_indexed *) c paletteBytes], n * CGColorSpaceGetNumberOfComponents(CGColorSpaceGetBaseColorSpace(c)));
}

CGColorSpaceRef CGColorSpaceCreateCalibratedGray(const CGFloat *white, const CGFloat *black, CGFloat gamma) { return white ? unnamed(MGray) : NULL; }
CGColorSpaceRef CGColorSpaceCreateCalibratedRGB(const CGFloat *white, const CGFloat *black, const CGFloat *gamma, const CGFloat *matrix) {
    return white ? unnamed(MRGB) : NULL;
}
CGColorSpaceRef CGColorSpaceCreateLab(const CGFloat *white, const CGFloat *black, const CGFloat *range) { return white ? unnamed(MLab) : NULL; }

bool CGColorSpaceSupportsOutput(CGColorSpaceRef c) { return c != NULL && CGColorSpaceGetModel(c) != MIndexed && CGColorSpaceGetModel(c) != MPattern; }
bool CGColorSpaceIsHLGBased(CGColorSpaceRef c) { return [shortName(c) hasSuffix: @"_HLG"]; }
bool CGColorSpaceIsPQBased(CGColorSpaceRef c) { return [shortName(c) hasSuffix: @"_PQ"]; }
bool CGColorSpaceUsesITUR_2100TF(CGColorSpaceRef c) { return CGColorSpaceIsHLGBased(c) || CGColorSpaceIsPQBased(c); }
bool CGColorSpaceIsHDR(CGColorSpaceRef c) { return CGColorSpaceUsesITUR_2100TF(c); }
bool CGColorSpaceUsesExtendedRange(CGColorSpaceRef c) { NSString *n = shortName(c); return [n hasPrefix: @"Extended"] || [n isEqualToString: @"GenericXYZ"]; }
bool CGColorSpaceIsWideGamutRGB(CGColorSpaceRef c) {
    NSString *n = shortName(c);
    if (n == nil || CGColorSpaceGetModel(c) != MRGB) return false;
    if ([n hasPrefix: @"Extended"]) return true;
    for (NSString *t in @[ @"P3", @"2020", @"2100", @"AdobeRGB", @"ROMM", @"ACES" ])
        if ([n rangeOfString: t].length != 0) return true;
    return false;
}

/* Stamm eines Farbraums, dessen Verwandte Namen haben */
static NSString *stem(NSString *n) {
    if ([n hasPrefix: @"Extended"]) n = [n substringFromIndex: 8];
    if ([n hasPrefix: @"Linear"]) n = [n substringFromIndex: 6];
    if ([n isEqualToString: @"GenericGrayGamma2_2"] || [n isEqualToString: @"Gray"]) return @"Gray";
    if ([n hasPrefix: @"ITUR_2100"] || [n isEqualToString: @"ITUR_2020"] || [n isEqualToString: @"ITUR_2020_sRGBGamma"]) return @"ITUR_2020";
    if ([n hasPrefix: @"DisplayP3"]) return @"DisplayP3";
    if ([n hasPrefix: @"ITUR_709"]) return @"709";
    return [n isEqualToString: @"SRGB"] ? n : nil;
}

static CGColorSpaceRef relative(CGColorSpaceRef c, BOOL linear, BOOL extended) {
    int model = CGColorSpaceGetModel(c);
    NSString *full = shortName(c), *n = full, *s;
    if (c == NULL || (model != MGray && model != MRGB) || [n hasPrefix: @"Device"]) return NULL;
    if (extended && !linear && CGColorSpaceUsesITUR_2100TF(c)) return NULL;
    if ((s = stem(n)) == nil) return unnamed(model);
    if ([s isEqualToString: @"709"]) {
        if (!linear) return unnamed(model);
        s = @"SRGB";
    }
    if ([n hasPrefix: @"Extended"]) extended = YES, n = [n substringFromIndex: 8];
    if ([n hasPrefix: @"Linear"]) linear = YES;
    return named([NSString stringWithFormat: @"%@%@%@", extended ? @"Extended" : @"", linear ? @"Linear" : @"", s]);
}

CGColorSpaceRef CGColorSpaceCreateLinearized(CGColorSpaceRef c) { return relative(c, YES, NO); }
CGColorSpaceRef CGColorSpaceCreateExtended(CGColorSpaceRef c) { return relative(c, NO, YES); }
CGColorSpaceRef CGColorSpaceCreateExtendedLinearized(CGColorSpaceRef c) { return relative(c, YES, YES); }
CGColorSpaceRef CGColorSpaceCreateCopyWithStandardRange(CGColorSpaceRef c) {
    NSString *n = shortName(c);
    if (![n hasPrefix: @"Extended"]) return CGColorSpaceRetain(c);
    n = [n substringFromIndex: 8];
    return named([n isEqualToString: @"Gray"] ? @"GenericGrayGamma2_2" : n);
}

/* --- ICC-Profile: Matrix und Gammawert je Farbraum, geschrieben nach ICC.1 (Version 2) ---------------------------------------------- */
typedef struct { const char *name, *desc; double m[9], gamma; } Profile;
/* Primärfarben (X Y Z je Spalte R, G, B) an D50 angepasst */
static const Profile profiles[] = {
    { "SRGB", "sRGB IEC61966-2.1", { .4360, .2225, .0139, .3851, .7169, .0971, .1431, .0606, .7141 }, 2.2 },
    { "LinearSRGB", "sRGB IEC61966-2.1 Linear", { .4360, .2225, .0139, .3851, .7169, .0971, .1431, .0606, .7141 }, 1 },
    { "DisplayP3", "Display P3", { .5151, .2412, -.0011, .2920, .6922, .0419, .1571, .0666, .7841 }, 2.2 },
    { "AdobeRGB1998", "Adobe RGB (1998)", { .6097, .3111, .0195, .2053, .6257, .0609, .1492, .0632, .7446 }, 2.19921875 },
    { "ITUR_2020", "Rec. ITU-R BT.2020-1", { .6735, .2790, -.0019, .1657, .6753, .0299, .1251, .0456, .7969 }, 2.4 },
    { "GenericRGB", "Generic RGB Profile", { .4543, .2419, .0149, .3533, .6736, .0906, .1566, .0845, .7195 }, 1.8 },
    { "GenericGrayGamma2_2", "Generic Gray Gamma 2.2 Profile", { 0 }, 2.2 },
    { "GenericGray", "Generic Gray Profile", { 0 }, 1.8 },
};
#define PROFILES ((int) (sizeof profiles / sizeof *profiles))

static void be32(uint8_t *p, uint32_t v) { p[0] = v >> 24, p[1] = v >> 16, p[2] = v >> 8, p[3] = v; }
static uint32_t rd32(const uint8_t *p) { return (uint32_t) p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }

static NSData *makeProfile(const Profile *f) {
    BOOL gray = f->m[0] == 0;
    size_t dl = strlen(f->desc) + 1;
    int count = gray ? 4 : 9, at = 128 + 4 + 12 * count, k = 0;
    NSMutableData *d = [NSMutableData dataWithLength: at];
    #define P ((uint8_t *) [d mutableBytes])
    NSMutableArray *tags = [NSMutableArray array];
    NSMutableData *t = [NSMutableData dataWithLength: 12 + dl + 78];
    memcpy([t mutableBytes], "desc", 4), be32((uint8_t *) [t mutableBytes] + 8, (uint32_t) dl), memcpy((uint8_t *) [t mutableBytes] + 12, f->desc, dl);
    [tags addObject: @[ @"desc", t ]];
    t = [NSMutableData dataWithLength: 16], memcpy([t mutableBytes], "text\0\0\0\0ClokeOS", 15);
    [tags addObject: @[ @"cprt", t ]];
    const double white[] = { .9642, 1, .8249 };
    for (int i = 0; i < (gray ? 1 : 4); i++) {
        const double *v = i == 0 ? white : f->m + 3 * (i - 1);
        t = [NSMutableData dataWithLength: 20], memcpy([t mutableBytes], "XYZ ", 4);
        for (int c = 0; c < 3; c++) be32((uint8_t *) [t mutableBytes] + 8 + 4 * c, (uint32_t) (int32_t) lround(v[c] * 65536));
        [tags addObject: @[ @[ @"wtpt", @"rXYZ", @"gXYZ", @"bXYZ" ][i], t ]];
    }
    for (int i = 0; i < (gray ? 1 : 3); i++) {
        int g = (int) lround(f->gamma * 256);
        t = [NSMutableData dataWithLength: 16], memcpy([t mutableBytes], "curv", 4), be32((uint8_t *) [t mutableBytes] + 8, 1);
        ((uint8_t *) [t mutableBytes])[12] = g >> 8, ((uint8_t *) [t mutableBytes])[13] = g;
        [tags addObject: @[ gray ? @"kTRC" : @[ @"rTRC", @"gTRC", @"bTRC" ][i], t ]];
    }
    count = (int) [tags count];
    [d setLength: 128 + 4 + 12 * count];
    be32(P + 128, count);
    for (NSArray *e in tags) {
        NSData *v = e[1];
        uint8_t *q = P + 132 + 12 * k++;
        memcpy(q, [e[0] UTF8String], 4), be32(q + 4, (uint32_t) [d length]), be32(q + 8, (uint32_t) [v length]);
        [d appendData: v];
        [d setLength: ([d length] + 3) & ~3u];
    }
    uint8_t *h = P;
    static const uint8_t date[] = { 0x07, 0xea, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0 };
    be32(h, (uint32_t) [d length]), be32(h + 8, 0x02100000), memcpy(h + 12, "mntr", 4), memcpy(h + 16, gray ? "GRAY" : "RGB ", 4), memcpy(h + 20, "XYZ ", 4);
    memcpy(h + 24, date, 12), memcpy(h + 36, "acsp", 4), memcpy(h + 40, "APPL", 4);
    be32(h + 68, 0xf6d6), be32(h + 72, 0x10000), be32(h + 76, 0xd32d);
    #undef P
    return d;
}

CFDataRef CGColorSpaceCopyICCData(CGColorSpaceRef c) {
    if (c == NULL) return NULL;
    NSData *own = objc_getAssociatedObject((id) c, &iccKey);
    if (own != nil) return (CFDataRef) [own retain];
    NSString *n = shortName(c);
    for (int i = 0; n != nil && i < PROFILES; i++)
        if ([n isEqualToString: @(profiles[i].name)]) return (CFDataRef) [makeProfile(profiles + i) retain];
    return NULL;
}
CFDataRef CGColorSpaceCopyICCProfile(CGColorSpaceRef c) { return CGColorSpaceCopyICCData(c); }

CGColorSpaceRef CGColorSpaceCreateWithICCData(CFTypeRef data) {
    if (data == NULL) return NULL;
    NSData *d = nil;
    if ([(id) data isKindOfClass: [NSData class]]) d = (NSData *) data;
    else if ([(id) data isKindOfClass: [O2DataProvider class]]) d = [(NSData *) CGDataProviderCopyData((CGDataProviderRef) data) autorelease];
    const uint8_t *b = [d bytes];
    size_t len = [d length];
    if (len < 132 || memcmp(b + 36, "acsp", 4) != 0) return NULL;
    int model = !memcmp(b + 16, "GRAY", 4) ? MGray : !memcmp(b + 16, "RGB ", 4) ? MRGB : !memcmp(b + 16, "CMYK", 4) ? MCMYK : !memcmp(b + 16, "Lab ", 4) ? MLab : -1;
    if (model < 0) return NULL;
    CGColorSpaceRef c = NULL;
    uint32_t n = rd32(b + 128);
    for (uint32_t i = 0; i < n && 132 + 12 * (size_t) (i + 1) <= len; i++) {
        const uint8_t *q = b + 132 + 12 * i;
        size_t o = rd32(q + 4), l = rd32(q + 8);
        if (memcmp(q, "desc", 4) != 0 || o > len || l > len - o || l < 13 || memcmp(b + o, "desc", 4) != 0) continue;
        for (int k = 0; k < PROFILES; k++) {
            size_t dl = strlen(profiles[k].desc);
            if (l >= 12 + dl + 1 && memcmp(b + o + 12, profiles[k].desc, dl + 1) == 0) c = named(@(profiles[k].name));
        }
    }
    if (c == NULL) c = unnamed(model);
    objc_setAssociatedObject((id) c, &iccKey, d, OBJC_ASSOCIATION_COPY);
    return c;
}
CGColorSpaceRef CGColorSpaceCreateWithICCProfile(CFDataRef data) { return CGColorSpaceCreateWithICCData(data); }
CGColorSpaceRef CGColorSpaceCreateWithColorSyncProfile(CFTypeRef profile, CFDictionaryRef options) { return CGColorSpaceCreateWithICCData(profile); }
CGColorSpaceRef CGColorSpaceCreateWithPlatformColorSpace(const void *ref) { return CGColorSpaceCreateWithICCData(ref); }
CGColorSpaceRef CGColorSpaceCreateICCBased(size_t n, const CGFloat *range, CGDataProviderRef profile, CGColorSpaceRef alternate) {
    CGColorSpaceRef c = CGColorSpaceCreateWithICCData(profile);
    return c != NULL ? c : CGColorSpaceRetain(alternate);
}

/* nur für den Weg hin und zurück gedacht: Name oder Profil, Gerätefarbräume als Zahl */
CFPropertyListRef CGColorSpaceCopyPropertyList(CGColorSpaceRef c) {
    if (c == NULL) return NULL;
    CFTypeRef n = CGColorSpaceCopyName(c);
    return n != NULL ? n : (CFPropertyListRef) CGColorSpaceCopyICCData(c);
}
CGColorSpaceRef CGColorSpaceCreateWithPropertyList(CFPropertyListRef p) {
    if ([(id) p isKindOfClass: [NSData class]]) return CGColorSpaceCreateWithICCData(p);
    if (![(id) p isKindOfClass: [NSString class]]) return NULL;
    if (CFEqual(p, CFSTR("kCGColorSpaceDeviceRGB"))) return CGColorSpaceCreateDeviceRGB();
    if (CFEqual(p, CFSTR("kCGColorSpaceDeviceGray"))) return CGColorSpaceCreateDeviceGray();
    if (CFEqual(p, CFSTR("kCGColorSpaceDeviceCMYK"))) return CGColorSpaceCreateDeviceCMYK();
    return CGColorSpaceCreateWithName((CFStringRef) p);
}

/* --- Farben ------------------------------------------------------------------------------------------------------------------------ */
extern void ClkCMYKToRGB(const float *cmyk, float *rgb);   /* imageformats.m */
static CGColorRef inSpace(NSString *name, const CGFloat *v) {
    CGColorSpaceRef c = named(name);
    CGColorRef r = CGColorCreate(c, v);
    CGColorSpaceRelease(c);
    return r;
}
CGColorRef CGColorCreateSRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a) { return inSpace(@"SRGB", (CGFloat[]) { r, g, b, a }); }
CGColorRef CGColorCreateGenericGrayGamma2_2(CGFloat g, CGFloat a) { return inSpace(@"GenericGrayGamma2_2", (CGFloat[]) { g, a }); }
CGFloat CGColorGetContentHeadroom(CGColorRef c) { return c != NULL ? 1 : 0; }
CGColorRef CGColorCreateWithContentHeadroom(float headroom, CGColorSpaceRef s, CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return CGColorSpaceGetModel(s) == MRGB ? CGColorCreate(s, (CGFloat[]) { r, g, b, a }) : NULL;
}

CGColorRef CGColorCreateCopyByMatchingToColorSpace(CGColorSpaceRef space, CGColorRenderingIntent intent, CGColorRef color, CFDictionaryRef options) {
    if (color == NULL || space == NULL) return NULL;
    CGColorSpaceRef from = CGColorGetColorSpace(color);
    int f = CGColorSpaceGetModel(from), t = CGColorSpaceGetModel(space);
    const CGFloat *c = CGColorGetComponents(color);
    if (c == NULL || f > MCMYK || t > MCMYK) return NULL;
    CGFloat a = CGColorGetAlpha(color), v[5];
    if (f == t) {
        if (t == MRGB && [shortName(space) isEqualToString: @"DeviceRGB"]) return CGColorCreateSRGB(c[0], c[1], c[2], a);
        return CGColorCreate(space, c);
    }
    CGFloat r = c[0], g = c[0], b = c[0];
    if (f == MRGB) g = c[1], b = c[2];
    if (f == MCMYK) {
        float in[4] = { c[0], c[1], c[2], c[3] }, out[3];
        ClkCMYKToRGB(in, out);
        r = out[0], g = out[1], b = out[2];
    }
    if (t == MGray) v[0] = .299 * r + .587 * g + .114 * b, v[1] = a;
    else if (t == MRGB) v[0] = r, v[1] = g, v[2] = b, v[3] = a;
    else {
        CGFloat k = 1 - MAX(r, MAX(g, b)), w = 1 - k;
        v[0] = w > 0 ? 1 - r / w : 0, v[1] = w > 0 ? 1 - g / w : 0, v[2] = w > 0 ? 1 - b / w : 0, v[3] = k, v[4] = a;
    }
    return CGColorCreate(space, v);
}

/* --- Transformationen und Rechtecke (Fassungen als Funktion; in den Kopfzeilen sind sie inline) -------------------------------------- */
typedef struct { CGSize scale; CGFloat horizontalShear, rotation; struct { CGFloat dx, dy; } translation; } ClkComponents;

ClkComponents CGAffineTransformDecompose(CGAffineTransform m) {
    ClkComponents k = { 0 };
    CGFloat det = m.a * m.d - m.b * m.c, sx = hypot(m.a, m.b);
    k.translation.dx = m.tx, k.translation.dy = m.ty;
    if (det < 0) sx = -sx;
    if (sx == 0) return k;
    CGFloat co = m.a / sx, si = m.b / sx, sy = det / sx;
    k.scale = CGSizeMake(sx, sy);
    k.rotation = atan2(si, co) + 0.0;
    k.horizontalShear = sy != 0 ? (m.c * co + m.d * si) / sy : 0;
    return k;
}

CGAffineTransform CGAffineTransformMakeWithComponents(ClkComponents k) {
    CGFloat co = cos(k.rotation), si = sin(k.rotation), h = k.horizontalShear;
    return (CGAffineTransform) { k.scale.width * co, k.scale.width * si, k.scale.height * (h * co - si), k.scale.height * (h * si + co), k.translation.dx, k.translation.dy };
}

/* --- Bilder ------------------------------------------------------------------------------------------------------------------------- */
uint32_t CGImageGetByteOrderInfo(CGImageRef i) { return CGImageGetBitmapInfo(i) & 0x7000; }
uint32_t CGImageGetPixelFormatInfo(CGImageRef i) { return CGImageGetBitmapInfo(i) & 0xF0000; }
CFStringRef CGImageGetUTType(CGImageRef i) { return NULL; }
/* ohne HDR: Kopfraum 1, nichts anzupassen */
float CGImageGetContentHeadroom(CGImageRef i) { return i != NULL ? 1 : 0; }
float CGImageCalculateContentHeadroom(CGImageRef i) { return i != NULL ? 1 : 0; }
float CGImageGetContentAverageLightLevel(CGImageRef i) { return 0; }
float CGImageCalculateContentAverageLightLevel(CGImageRef i) { return 0; }
bool CGImageShouldToneMap(CGImageRef i) { return false; }
bool CGImageContainsImageSpecificToneMappingMetadata(CGImageRef i) { return false; }
CGImageRef CGImageCreateCopyWithContentHeadroom(float h, CGImageRef i) { return CGColorSpaceIsHDR(CGImageGetColorSpace(i)) || h == 1 ? CGImageCreateCopy(i) : NULL; }
CGImageRef CGImageCreateCopyWithContentAverageLightLevel(CGImageRef i, float l) { return CGImageCreateCopy(i); }
CGImageRef CGImageCreateCopyWithCalculatedHDRStats(CGImageRef i) { return CGImageCreateCopy(i); }

/* --- Datenquellen -------------------------------------------------------------------------------------------------------------------- */
typedef struct { unsigned version; const void *(*getPtr)(void *); void (*releasePtr)(void *, const void *);
    size_t (*getAt)(void *, void *, off_t, size_t); void (*release)(void *); } ClkDirect;

/* Cocotrons Quelle merkt sich weder info noch die Freigabe: Speicher der Aufrufer blieb für immer belegt */
@interface ClkDataProvider : O2DataProvider {
@public
    void *_info;
    const void *_given;
    size_t _givenLength;
    void (*_free)(void *, const void *, size_t);
    void (*_freeInfo)(void *);
    void (*_freePtr)(void *, const void *);
    BOOL _borrowed;
}
@end
@implementation ClkDataProvider
- (void) dealloc {
    void *info = _info;
    const void *given = _given;
    size_t n = _givenLength;
    void (*f)(void *, const void *, size_t) = _free, (*fi)(void *) = _freeInfo, (*fp)(void *, const void *) = _freePtr;
    [super dealloc];
    if (fp) fp(info, given);
    if (f) f(info, given, n);
    if (fi) fi(info);
}
@end

CGDataProviderRef CGDataProviderCreateWithData(void *info, const void *data, size_t size, CGDataProviderReleaseDataCallback release) {
    ClkDataProvider *p = [[ClkDataProvider alloc] initWithBytes: data length: size];
    p->_info = info, p->_given = data, p->_givenLength = size, p->_free = (void *) release, p->_borrowed = YES;
    return (CGDataProviderRef) p;
}

CGDataProviderRef CGDataProviderCreateDirect(void *info, off_t size, const ClkDirect *c) {
    if (c == NULL || size <= 0 || (c->getPtr == NULL && c->getAt == NULL)) return NULL;
    ClkDataProvider *p;
    const void *b = c->getPtr ? c->getPtr(info) : NULL;
    if (b != NULL) {
        p = [[ClkDataProvider alloc] initWithBytes: b length: size];
        p->_given = b, p->_freePtr = c->releasePtr, p->_borrowed = YES;
    } else {
        NSMutableData *d = [NSMutableData dataWithLength: size];
        size_t got = 0, n;
        while (c->getAt != NULL && got < (size_t) size && (n = c->getAt(info, (char *) [d mutableBytes] + got, got, size - got)) > 0) got += n;
        [d setLength: got];
        p = [[ClkDataProvider alloc] initWithData: d];
    }
    p->_info = info, p->_givenLength = size, p->_freeInfo = c->release;
    return (CGDataProviderRef) p;
}

CGDataProviderRef CGDataProviderCreateSequential(void *info, const CGDataProviderSequentialCallbacks *c) {
    if (c == NULL || c->getBytes == NULL) return NULL;
    NSMutableData *d = [NSMutableData data];
    char part[4096];
    size_t n;
    while ((n = c->getBytes(info, part, sizeof part)) > 0) [d appendBytes: part length: n];
    ClkDataProvider *p = [[ClkDataProvider alloc] initWithData: d];
    p->_info = info, p->_freeInfo = c->releaseInfo;
    return (CGDataProviderRef) p;
}

CGDataProviderRef CGDataProviderCreateWithFilename(const char *path) {
    NSData *d = path ? [[NSData alloc] initWithContentsOfFile: [NSString stringWithUTF8String: path]] : nil;
    CGDataProviderRef p = d ? CGDataProviderCreateWithCFData((CFDataRef) d) : NULL;
    [d release];
    return p;
}
CGDataProviderRef CGDataProviderCreateWithURL(CFURLRef url) {
    NSData *d = url ? [[NSData alloc] initWithContentsOfURL: (NSURL *) url] : nil;
    CGDataProviderRef p = d ? CGDataProviderCreateWithCFData((CFDataRef) d) : NULL;
    [d release];
    return p;
}
void *CGDataProviderGetInfo(CGDataProviderRef p) { return [(id) p isKindOfClass: [ClkDataProvider class]] ? ((ClkDataProvider *) p)->_info : NULL; }

/* geliehener Speicher gehört dem Aufrufer und kann mit der Quelle verschwinden: echte Kopie */
CFDataRef CGDataProviderCopyData(CGDataProviderRef p) {
    if (p == NULL) return NULL;
    if ([(id) p isKindOfClass: [ClkDataProvider class]] && ((ClkDataProvider *) p)->_borrowed)
        return (CFDataRef) [[NSData alloc] initWithBytes: [(O2DataProvider *) p bytes] length: [(O2DataProvider *) p length]];
    return O2DataProviderCopyData((O2DataProviderRef) p);
}
