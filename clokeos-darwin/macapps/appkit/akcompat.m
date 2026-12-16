/* Ergänzungen für Darlings AppKit auf ClokeOS: Methoden, die echte Mac-Programme aufrufen und
 * die darling-cocotron nicht hat. Gefunden mit StuffIt Expander (x86_64, 2020) in der VM.
 *
 * 1. Asset-Kataloge (Assets.car): +[NSColor colorNamed:] und +colorNamed:bundle: (seit macOS
 *    10.13), benannte Bilder für +[NSImage imageNamed:] (Darlings Methode fragt CLKAssetImageNamed,
 *    wenn keine Bilddatei passt; patches/darling-cocotron/AppKit/NSImage.m.sed) und
 *    -[NSBundle imageForResource:]. Gelesen wird mit appkit/carreader.c; Apple nimmt dafür das
 *    private CoreUI. Farben gibt es fest statt dynamisch, im Erscheinungsbild Aqua, solange
 *    Darlings AppKit nur helle Bedienelemente zeichnet (CloakServers AppleInterfaceStyle=Dark
 *    würde dunkle Flächen unter helle Knöpfe legen). Unbekannte Namen liefern nil wie bei Apple
 *    und werden einmal gemeldet; ohne colorNamed: wirft jeder Aufruf "unrecognized selector", bei
 *    StuffIt in jedem drawRect:. Dazu -[NSColor colorUsingColorSpace:], mit dem Programme solche
 *    Farben auslesen. Lokalisierte Fassungen wählt catalog_localization wie CoreUI nach der
 *    Sprache des Hauptprogramms (Abschnitt „Sprache“ unten).
 * 2. -[NSWindow animator] (NSAnimatablePropertyContainer). Darling hat es nur bei NSView, dort
 *    ebenfalls als self. Änderungen über den Animator gelten sofort, ohne Animation. StuffIt
 *    blendet sein Fenster so ein: setAlphaValue:0, makeKeyAndOrderFront:, [[w animator]
 *    setAlphaValue:1]. */
#import <AppKit/NSBitmapImageRep.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSColorSpace.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSWindow.h>
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include "carreader.h"

/* --- Sprache lokalisierter Fassungen ------------------------------------------------------------
 * Wie CoreUI (Maschinencode macOS 27): -[CUICatalog initWithName:fromBundle:error:] ruft
 * -_setPreferredLocalization: mit nil, und das legt für den ganzen Katalog fest
 *   +[NSLocale mostPreferredLanguageOf: <Namen aus LOCALIZATIONKEYS>
 *              withPreferredLanguages: [[NSBundle mainBundle] preferredLocalizations]
 *                            forUsage: 1 options: 0]
 * AppKit gibt beim Bild kein eigenes Locale mit (-[NSImage locale] ist nil, außer nach
 * -imageWithLocale:). mostPreferredLanguageOf: nimmt (Foundation) das erste Ergebnis von
 * +[NSBundle preferredLocalizationsFromArray:forPreferences:], also CFBundleCopyLocalizationsForPreferences,
 * aber nur, wenn dessen Basissprache (Sprache und Schrift ohne Region, base_language) in beiden
 * Listen vorkommt; sonst nil, und es gelten die Basisfassungen. Beispiele (Music, macapps/loctest.m):
 * AppleLanguages de -> "de"; de-AT -> "de" (Music hat kein de_AT.lproj); en-IN -> "en_GB"; Pages
 * (Katalog nur "en") unter de -> keine, die Rückfallsprache "en" besteht die Prüfung nicht.
 * Es zählt die Sprache des Hauptprogramms (seine .lproj-Ordner gegen AppleLanguages), nicht die
 * des Bundles mit dem Katalog. Unter ClokeOS liefert Darlings NSBundle diese Liste (CFBundle;
 * Sprachen nur aus dem Argument -AppleLanguages, sonst "en"), dieselbe, nach der Darling die
 * .lproj-Texte des Programms wählt. Darlings CoreFoundation hat dieselbe Abgleichfunktion (Apples
 * quelloffener Code, Elternkette mit ICUs uloc_getParent statt Apples ualoc_getAppleParent). */

typedef int32_t (*likely_subtags_fn)(const char *id, char *out, int32_t cap, int *err);

/* Basissprache wie Foundations GetBaseLanguageIdentifierFromIdentifier: uloc_addLikelySubtags,
 * Region weg, kanonische Sprachkennung ("de_AT" -> "de-Latn", "zh_TW" -> "zh-Hant"). ICU über dlsym:
 * auf dem Mac libicucore, unter ClokeOS PureDarwins libicuuc.76, die Darlings CoreFoundation lädt.
 * Schlägt ICU fehl (alte Namen wie "English"), gilt die Kennung selbst, wie bei Apple. */
static NSString *base_language(NSString *ident) {
    static likely_subtags_fn likely;
    static int looked;
    if (!looked) {
        likely = (likely_subtags_fn)dlsym(RTLD_DEFAULT, "uloc_addLikelySubtags");
        looked = 1;
    }
    if ([ident length] == 0)
        return nil;
    char buf[157];
    int err = 0;
    int32_t n = likely ? likely([ident UTF8String], buf, (int32_t)sizeof buf, &err) : 0;
    NSString *full = likely && err < 1 && n >= 0 && n <= (int32_t)sizeof buf
                         ? [[[NSString alloc] initWithBytes: buf length: (NSUInteger)n encoding: NSUTF8StringEncoding] autorelease]
                         : ident;
    NSMutableDictionary *parts = [[[NSLocale componentsFromLocaleIdentifier: full] mutableCopy] autorelease];
    [parts removeObjectForKey: (NSString *)kCFLocaleCountryCode];
    return [NSLocale canonicalLanguageIdentifierFromString: [NSLocale localeIdentifierFromComponents: parts]];
}

static BOOL base_in(NSString *base, NSArray *idents) {
    for (NSString *ident in idents)
        if ([base isEqualToString: base_language(ident)])
            return YES;
    return NO;
}

/* +[NSLocale mostPreferredLanguageOf:withPreferredLanguages:forUsage:1 options:0] nachgebaut
 * (Darlings Foundation hat es nicht, auch nicht +preferredLocalizationsFromArray:forPreferences:). */
NSString *CLKMostPreferredLanguage(NSArray *available, NSArray *preferred) __attribute__((visibility("hidden")));
NSString *CLKMostPreferredLanguage(NSArray *available, NSArray *preferred) {
    if (available == nil)
        return nil;
    CFArrayRef r = CFBundleCopyLocalizationsForPreferences((CFArrayRef)available, (CFArrayRef)preferred);
    NSString *first = r && CFArrayGetCount(r) > 0 ? [[(NSString *)CFArrayGetValueAtIndex(r, 0) retain] autorelease] : nil;
    if (r)
        CFRelease(r);
    NSString *base = base_language(first);
    return base && base_in(base, available) && base_in(base, preferred) ? first : nil;
}

static void collect_localization(const char *name, int id, void *ctx) {
    (void)id;
    [(NSMutableArray *)ctx addObject: [NSString stringWithUTF8String: name]];
}

/* Wie -[CUICatalog _setPreferredLocalization:nil]: Lokalisierung für den ganzen Katalog */
static void catalog_localization(cloke_car *car) {
    NSMutableArray *names = [[NSMutableArray alloc] init];
    cloke_car_each_localization(car, collect_localization, names);
    NSString *loc = [names count] ? CLKMostPreferredLanguage(names, [[NSBundle mainBundle] preferredLocalizations]) : nil;
    if (loc)
        cloke_car_set_localization(car, [loc UTF8String]);
    [names release];
}

/* Geöffnete Kataloge je Bundle-Pfad (NSValue mit cloke_car *, NSNull = keiner). Sie bleiben offen
 * (mmap), wie bei Apple. Die Lokalisierung wird beim Öffnen festgelegt, wie bei CoreUI. */
static cloke_car *catalog_for(NSBundle *bundle) {
    static NSMutableDictionary *catalogs;
    NSString *key = [bundle bundlePath];
    if (key == nil)
        return NULL;
    @synchronized([NSBundle class]) {
        if (catalogs == nil)
            catalogs = [[NSMutableDictionary alloc] init];
        id entry = [catalogs objectForKey: key];
        if (entry == nil) {
            NSString *path = [bundle pathForResource: @"Assets" ofType: @"car"];
            cloke_car *car = path ? cloke_car_open([path fileSystemRepresentation]) : NULL;
            if (path != nil && car == NULL)
                NSLog(@"ClokeOS: Asset-Katalog %@ nicht lesbar", path);
            if (car)
                catalog_localization(car);
            entry = car ? [NSValue valueWithPointer: car] : (id)[NSNull null];
            [catalogs setObject: entry forKey: key];
        }
        return entry == [NSNull null] ? NULL : [entry pointerValue];
    }
}

static int catalog_appearance(cloke_car *car) {
    return cloke_car_appearance(car, "NSAppearanceNameAqua");
}

static void report_missing(NSString *what, NSString *name) {
    static NSMutableSet *reported;
    @synchronized([NSBundle class]) {
        if (reported == nil)
            reported = [[NSMutableSet alloc] init];
        NSString *key = [what stringByAppendingString: name];
        if (![reported containsObject: key]) {
            [reported addObject: key];
            NSLog(@"ClokeOS: %@ %@ nicht im Asset-Katalog", what, name);
        }
    }
}

/* Bitmap-Fassung aus RGBA-Pixeln (vormultipliert). Übergeben wird CoreUIs eigenes Format, BGRA mit
 * kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, ausdrücklich als CGImage: Onyx2D
 * nimmt kCGBitmapByteOrderDefault auf x86 als Little Endian (bei Apple Big Endian) und läse eine
 * gewöhnliche RGBA-NSBitmapImageRep als ABGR – Alpha und Rot vertauscht, beim Mischen läuft Rot
 * über (weißes Symbol wurde cyan). */
static NSBitmapImageRep *rep_from_rgba(const uint8_t *rgba, int w, int h) {
    size_t n = (size_t)w * (size_t)h * 4;
    uint8_t *bgra = malloc(n);
    if (bgra == NULL)
        return nil;
    for (size_t i = 0; i < n; i += 4) {
        bgra[i] = rgba[i + 2];
        bgra[i + 1] = rgba[i + 1];
        bgra[i + 2] = rgba[i];
        bgra[i + 3] = rgba[i + 3];
    }
    NSData *data = [NSData dataWithBytesNoCopy: bgra length: n freeWhenDone: YES];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)data);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGImageRef cg = CGImageCreate(w, h, 8, 32, (size_t)w * 4, space,
                                  kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, NO,
                                  kCGRenderingIntentDefault);
    NSBitmapImageRep *rep = cg ? [[[NSBitmapImageRep alloc] initWithCGImage: cg] autorelease] : nil;
    CGImageRelease(cg);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return rep;
}

/* --- NSImage.size wie bei Apple ---------------------------------------------------------------
 * Nachgelesen im Maschinencode von AppKit (macOS 27), auf dem Mac an allen Bildnamen der Programme
 * geprüft (macapps/sizetest.m):
 * - Symbolsätze (Xcode „Icon Set“, jede Fassung mit Dimension ≠ 0) bekommen fest 128×128 Punkte
 *   (+[NSImage _catalogIconImageWithName:bundle:], gleich welche Größen darin sind).
 * - Sonst geht +[NSImage _catalogImageWithName:bundle:] die Erscheinungsbilder in der Reihenfolge
 *   von -[CUICatalog appearanceNames] durch, je Erscheinungsbild Skalierung 1 vor 2 (3 nie), und
 *   nimmt die erste Fassung genau dieses Erscheinungsbilds (keine Ersatzfassung). Der Abbruch gilt
 *   nur innerhalb eines Erscheinungsbilds, das nächste überschreibt den Treffer: es zählt das letzte
 *   Erscheinungsbild mit eigener Fassung, gleich welches eingestellt ist. In Music hat
 *   Player_Scrubber_Track so auch unter Aqua die Größe der DarkAqua-Fassung (19×7, Aqua 9×7).
 * - appearanceNames ist allKeys eines NSMutableDictionary, das CoreUI in Dateireihenfolge füllt, also
 *   Apples Hash-Reihenfolge (appearance_order). Ohne Erscheinungsbilder im Katalog gibt es nur
 *   "NSAppearanceNameSystem", das sind die Fassungen ohne Erscheinungsbild.
 * - Symbolbilder (SF Symbols im Katalog) misst Apple an der Vektorglyphe. ClokeOS hat nur deren
 *   Rasterfassungen und nimmt die mittlere Symbolgröße (Dimension 2 = 1); am Mac im Mittel 4 Punkte
 *   neben Apple. */

enum { MAX_APPEARANCES = 32 };

typedef struct {
    int n, order[MAX_APPEARANCES];
    int id[MAX_APPEARANCES];
    char name[MAX_APPEARANCES][128];
} appearance_list;

static void collect_appearance(const char *name, int id, void *ctx) {
    appearance_list *a = ctx;
    if (a->n < MAX_APPEARANCES && strlen(name) < sizeof a->name[0]) {
        strcpy(a->name[a->n], name);
        a->order[a->n] = a->n;
        a->id[a->n++] = id;
    }
}

/* -[NSString hash] bei Apple (CFString mit 8-Bit-Zeichen, bis 96 Zeichen); 0 für andere Namen */
static unsigned long apple_string_hash(const char *s) {
    size_t len = strlen(s);
    const unsigned char *p = (const unsigned char *)s, *e = p + len, *e4 = p + (len & ~(size_t)3);
    unsigned long r = len;
    for (const unsigned char *q = p; q < e; q++)
        if (*q >= 0x80)
            return 0;
    if (len > 96)
        return 0;
    for (; p < e4; p += 4)
        r = r * 67503105UL + p[0] * 16974593UL + p[1] * 66049UL + p[2] * 257UL + p[3];
    for (; p < e; p++)
        r = r * 257 + *p;
    return r + (r << (len & 31));
}

/* Tabelle eines __NSDictionaryM: offene Adressierung, Index hash % Größe, lineares Sondieren */
enum { DICT_MAX = 41 };
static const int dict_sizes[] = {3, 7, 13, 23, 41}, dict_caps[] = {3, 6, 11, 19, 32};

static void dict_put(int *slot, int size, const unsigned long *hash, int key) {
    int j = (int)(hash[key] % (unsigned long)size);
    while (slot[j] >= 0)
        j = (j + 1) % size;
    slot[j] = key;
}

static void dict_grow(int *slot, int *si, const unsigned long *hash) {
    int old[DICT_MAX], n = dict_sizes[(*si)++];
    memcpy(old, slot, sizeof old);
    for (int k = 0; k < DICT_MAX; k++)
        slot[k] = -1;
    for (int k = 0; k < n; k++)   /* in Slotreihenfolge */
        if (old[k] >= 0)
            dict_put(slot, dict_sizes[*si], hash, old[k]);
}

/* a->order: Reihenfolge von allKeys, wenn die Namen in Dateireihenfolge in ein NSMutableDictionary
 * kommen (macOS 27, an Zufallsmengen bis 30 Schlüssel gegen Apple geprüft): ein neuer Schlüssel kommt
 * in die bisherige Tabelle, nur eine volle wächst vorher; übersteigt die Anzahl danach die
 * Kapazität, wächst sie. Bei Namen ohne bekannten Hash bleibt die Dateireihenfolge. */
static void appearance_order(appearance_list *a) {
    unsigned long hash[MAX_APPEARANCES];
    int slot[DICT_MAX], si = 0, n = 0;
    for (int i = 0; i < a->n; i++)
        if ((hash[i] = apple_string_hash(a->name[i])) == 0)
            return;
    for (int k = 0; k < DICT_MAX; k++)
        slot[k] = -1;
    for (int i = 0; i < a->n; i++) {
        if (i == dict_sizes[si])
            dict_grow(slot, &si, hash);
        dict_put(slot, dict_sizes[si], hash, i);
        if (i + 1 > dict_caps[si])
            dict_grow(slot, &si, hash);
    }
    for (int k = 0; k < dict_sizes[si]; k++)
        if (slot[k] >= 0)
            a->order[n++] = slot[k];
}

/* NSImage.size wie bei Apple (Kommentar oben), aus den Fassungen img[0..n) für Aqua. Gibt die
 * Skalierung der maßgeblichen Fassung zurück, -1 bei Symbolsätzen, 0 wenn keine passt (kein
 * passendes Erscheinungsbild). Bei JPEG-Dateien steht keine Größe in der Rendition, dann
 * bleibt *size 0×0. @3x- und iPad-Fassungen liefert der Leser gar nicht (carreader.c, Kopf). */
static int apple_image_size(cloke_car *car, const char *name, const cloke_car_image *img, int n, NSSize *size) {
    int dims = 0, medium = 0;
    for (int i = 0; i < n; i++) {
        dims += img[i].dim1 != 0 || img[i].dim2 != 0;
        medium += img[i].dim1 == 0 && img[i].dim2 == 1;
    }
    if (n > 0 && dims == n) {
        *size = NSMakeSize(128, 128);
        return -1;
    }
    int dim2 = dims && medium ? 1 : 0, scale = 0;   /* dim2 1: Rasterfassungen eines SF-Symbols */
    appearance_list a;
    memset(&a, 0, sizeof a);
    cloke_car_each_appearance(car, collect_appearance, &a);
    if (a.n == 0)
        collect_appearance("NSAppearanceNameSystem", 0, &a);
    appearance_order(&a);
    for (int k = 0; k < a.n; k++) {
        int id = a.id[a.order[k]], best = -1;
        cloke_car_image info[16];
        int m = cloke_car_find_image_infos(car, name, id, info, 16);
        for (int i = 0; i < m; i++)
            if (info[i].appearance == id && info[i].dim1 == 0 && info[i].dim2 == dim2 && info[i].scale <= 2 &&
                (best < 0 || info[i].scale < info[best].scale))
                best = i;
        if (best >= 0) {
            scale = info[best].scale;
            *size = NSMakeSize((CGFloat)info[best].width / scale, (CGFloat)info[best].height / scale);
        }
    }
    return scale;
}

/* Alle Fassungen eines benannten Bilds als ein NSImage, Größe in Punkten wie bei Apple. Darlings
 * NSImage nimmt bei gleicher Punktgröße die erste Fassung, deshalb @1x zuerst. nil wie bei Apple,
 * wenn der Name nur @3x- oder iPad-Fassungen hat (Apple fragt nur @1x und @2x, Idiom universal). */
NSImage *CLKAssetImage(NSString *name, NSBundle *bundle) __attribute__((visibility("hidden")));
NSImage *CLKAssetImage(NSString *name, NSBundle *bundle) {
    cloke_car *car = name ? catalog_for(bundle) : NULL;
    if (car == NULL)
        return nil;
    cloke_car_image img[16];
    int n = cloke_car_find_images(car, [name UTF8String], catalog_appearance(car), img, 16);
    if (n == 0)
        return nil;
    for (int i = 1; i < n; i++)   /* nach Skalierung sortieren, @1x zuerst */
        for (int j = i; j > 0 && img[j - 1].scale > img[j].scale; j--) {
            cloke_car_image t = img[j];
            img[j] = img[j - 1];
            img[j - 1] = t;
        }
    NSImage *image = [[[NSImage alloc] initWithSize: NSZeroSize] autorelease];
    NSSize size = NSZeroSize;
    int size_scale = apple_image_size(car, [name UTF8String], img, n, &size);
    for (int i = 0; i < n; i++) {
        NSBitmapImageRep *rep;
        if (img[i].encoded)
            rep = [NSBitmapImageRep imageRepWithData: [NSData dataWithBytes: img[i].encoded length: img[i].encoded_len]];
        else
            rep = rep_from_rgba(img[i].rgba, img[i].width, img[i].height);
        if (rep == nil)
            continue;
        /* JPEG-Dateien tragen in der Rendition keine Größe, dann gilt ihre eigene */
        CGFloat w = img[i].width ? img[i].width : [rep pixelsWide], h = img[i].height ? img[i].height : [rep pixelsHigh];
        NSSize pt = NSMakeSize(w / img[i].scale, h / img[i].scale);
        [rep setSize: pt];
        [image addRepresentation: rep];
        if (size_scale == 0 ? [[image representations] count] == 1
                            : size_scale > 0 && (size.width == 0 || size.height == 0) && img[i].scale == size_scale)
            size = pt;
    }
    cloke_car_free_images(img, n);
    if ([[image representations] count] == 0)
        return nil;
    [image setSize: size];
    return image;
}

NSImage *CLKAssetImageNamed(NSString *name) __attribute__((visibility("hidden")));
NSImage *CLKAssetImageNamed(NSString *name) {
    NSImage *image = CLKAssetImage(name, [NSBundle mainBundle]);
    if (image == nil && name != nil && catalog_for([NSBundle mainBundle]) != NULL)
        report_missing(@"Bild", name);
    return image;
}

@implementation NSColor (ClokeNamed)

+ (NSColor *) colorNamed: (NSColorName) name bundle: (NSBundle *) bundle {
    if (name == nil)
        return nil;
    cloke_car *car = catalog_for(bundle ? bundle : [NSBundle mainBundle]);
    cloke_car_color c;
    if (car == NULL || cloke_car_find_color(car, [name UTF8String], catalog_appearance(car), &c) != 0) {
        report_missing(@"Farbe", name);
        return nil;
    }
    /* Kalibriertes RGB statt colorWithSRGBRed:, das Darling im Raum NSNamedColorSpace anlegt, aus
     * dem colorUsingColorSpaceName: nicht umrechnen kann. Darling verwaltet Farben nicht; die
     * sRGB-Werte (auch Display P3) gehen unverändert auf den Bildschirm. */
    return [NSColor colorWithCalibratedRed: c.comp[0] green: c.comp[1] blue: c.comp[2] alpha: c.comp[3]];
}

+ (NSColor *) colorNamed: (NSColorName) name {
    return [self colorNamed: name bundle: nil];
}

/* -colorUsingColorSpace: (seit 10.4) fehlt Darling; Programme lesen benannte Farben oft so aus.
 * Nur nach Farbmodell auf colorUsingColorSpaceName: abgebildet. */
- (NSColor *) colorUsingColorSpace: (NSColorSpace *) space {
    switch (CGColorSpaceGetModel([space CGColorSpace])) {
    case kCGColorSpaceModelRGB:
        return [self colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
    case kCGColorSpaceModelMonochrome:
        return [self colorUsingColorSpaceName: NSCalibratedWhiteColorSpace];
    case kCGColorSpaceModelCMYK:
        return [self colorUsingColorSpaceName: NSDeviceCMYKColorSpace];
    default:
        return nil;
    }
}

@end

@implementation NSBundle (ClokeImageResource)

- (NSImage *) imageForResource: (NSImageName) name {
    NSString *path = [self pathForImageResource: name];
    NSImage *image = path ? [[[NSImage alloc] initWithContentsOfFile: path] autorelease] : nil;
    return image ? image : CLKAssetImage(name, self);
}

@end

@implementation NSWindow (ClokeAnimator)

- (id) animator {
    return self;
}

@end
