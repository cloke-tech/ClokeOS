/* Host-Test für NSImage.size benannter Bilder: vergleicht auf dem Mac CLKAssetImage aus
 * appkit/akcompat.m (so wie ClokeOS es aufruft) mit Apples eigenem -[NSBundle imageForResource:],
 * für jeden Bildnamen im Asset-Katalog (Assets.car) der angegebenen Programme.
 *
 *   clang -fno-objc-arc -O1 -Imacapps/appkit macapps/sizetest.m macapps/appkit/akcompat.m \
 *     macapps/appkit/carreader.c macapps/appkit/lzfsedec.c -framework AppKit -lz -o sizetest
 *   ./sizetest "/Applications/VMware Fusion.app" /System/Applications/Music.app …
 *
 * akcompat.m ersetzt -[NSBundle imageForResource:] durch eine Kategorie; Apples Fassung wird über
 * den Methodeneintrag aus AppKit aufgerufen (dladdr). Namen, für die eine Bilddatei im Bundle liegt,
 * und benannte Farben zählen nicht. Ausgabe je Abweichung eine Zeile, am Ende die Summen; getrennt
 * gezählt werden Namen, für die nur eine Seite ein Bild liefert (keine Frage der Größe).
 * Bekannte Ausnahme: Symbolbilder (SF Symbols im Katalog) baut Apple aus der Vektorglyphe
 * (NSSymbolImageRep), ClokeOS hat nur deren Rasterfassungen; sie werden getrennt gezählt.
 * Ebenso getrennt: leere Bilder, die nur Apple liefert (0×0, nur NSCustomImageRep 0×0, zeichnet
 * nichts). So entstehen SVG-Ebenen aus Icon Composer mit Richtung „links nach rechts“: CoreUI hat
 * für sie kein CGImage, AppKit spiegelt das fehlende Bild trotzdem für rechts nach links. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include "carreader.h"

NSImage *CLKAssetImage(NSString *name, NSBundle *bundle);

static NSImage *(*apple_image_for_resource)(id, SEL, NSString *);

static void find_apple_imp(void) {
    unsigned n;
    Method *m = class_copyMethodList([NSBundle class], &n);
    for (unsigned i = 0; i < n; i++) {
        Dl_info di;
        IMP imp = method_getImplementation(m[i]);
        if (method_getName(m[i]) == @selector(imageForResource:) && dladdr((void *)imp, &di) && strstr(di.dli_fname, "/AppKit"))
            apple_image_for_resource = (NSImage * (*)(id, SEL, NSString *))imp;
    }
    free(m);
}

static void collect(const char *name, void *ctx) {
    [(NSMutableArray *)ctx addObject: [NSString stringWithUTF8String: name]];
}

static BOOL is_empty(NSImage *image) {
    if (image.size.width != 0 || image.size.height != 0 || image.representations.count == 0)
        return NO;
    for (NSImageRep *r in image.representations)
        if (![r isKindOfClass: [NSCustomImageRep class]] || r.size.width != 0 || r.size.height != 0)
            return NO;
    return YES;
}

static BOOL is_symbol(NSImage *image) {
    for (NSImageRep *r in image.representations)
        if ([NSStringFromClass([r class]) isEqual: @"NSSymbolImageRep"])
            return YES;
    return NO;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "Aufruf: sizetest <Programm.app> …\n");
            return 2;
        }
        [NSApplication sharedApplication].appearance = [NSAppearance appearanceNamed: NSAppearanceNameAqua];
        find_apple_imp();
        if (apple_image_for_resource == NULL) {
            fprintf(stderr, "Apples -[NSBundle imageForResource:] nicht gefunden\n");
            return 1;
        }
        int total = 0, same = 0, differ = 0, sym_total = 0, sym_differ = 0, catalogs = 0, only_apple = 0, only_mine = 0,
            only_apple_empty = 0;
        for (int a = 1; a < argc; a++) {
            NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[a]]];
            NSString *path = [b pathForResource: @"Assets" ofType: @"car"];
            cloke_car *car = path ? cloke_car_open(path.fileSystemRepresentation) : NULL;
            if (car == NULL)
                continue;
            catalogs++;
            int aqua = cloke_car_appearance(car, "NSAppearanceNameAqua");
            NSMutableArray *names = [NSMutableArray array];
            cloke_car_each_name(car, collect, names);
            for (NSString *name in names) {
                @autoreleasepool {
                    cloke_car_color col;
                    if (cloke_car_find_color(car, name.UTF8String, aqua, &col) == 0 || [b pathForImageResource: name] != nil)
                        continue;
                    NSImage *apple = apple_image_for_resource(b, @selector(imageForResource:), name);
                    NSImage *mine = CLKAssetImage(name, b);
                    if (apple == nil || mine == nil) {
                        BOOL empty = apple && is_empty(apple);
                        if (apple || mine)
                            printf("%s %s: nur %s liefert ein Bild%s\n", b.bundlePath.lastPathComponent.UTF8String, name.UTF8String,
                                   apple ? "Apple" : "ClokeOS", empty ? " (leer, 0×0)" : "");
                        only_apple += apple != nil;
                        only_apple_empty += empty;
                        only_mine += mine != nil;
                        continue;
                    }
                    BOOL sym = is_symbol(apple);
                    BOOL ok = NSEqualSizes(apple.size, mine.size);
                    total++;
                    sym_total += sym;
                    same += ok;
                    differ += !ok && !sym;
                    sym_differ += !ok && sym;
                    if (!ok)
                        printf("%s %s: Apple %s, ClokeOS %s%s\n", b.bundlePath.lastPathComponent.UTF8String, name.UTF8String,
                               NSStringFromSize(apple.size).UTF8String, NSStringFromSize(mine.size).UTF8String,
                               sym ? " (Symbolbild)" : "");
                }
            }
            cloke_car_close(car);
        }
        printf("%d Kataloge, %d Bildnamen mit Bild auf beiden Seiten: %d gleich, %d abweichend; dazu %d von %d "
               "Symbolbildern abweichend; nur Apple: %d (davon %d leer), nur ClokeOS: %d\n", catalogs, total, same, differ,
               sym_differ, sym_total, only_apple, only_apple_empty, only_mine);
        return differ != 0;
    }
}
