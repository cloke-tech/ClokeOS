/* Logic Pro, "Sound Library…": Apples Fenster zum Nachladen der Klänge ist in SwiftUI geschrieben, das ClokeOS nicht hat, und lädt aus Apples eigenem
 * Dienst. Statt eines Absturzes erscheint hier ein eigenes Fenster, das eine auf einem Mac geladene Bibliothek ("Logic Pro Library" im Ordner Musik)
 * übernimmt: vorhandene Dateien bleiben, fehlende und neuere kommen dazu. Es wird nichts aus dem Netz geladen.
 * Alles über objc_msgSend, weil diese Bibliothek vor AppKit geladen wird. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dispatch/dispatch.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <sys/mount.h>

#define SEND(R, ...) ((R (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define S(n) NSSelectorFromString(@n)
#define CLS(n) ((id)NSClassFromString(@n))

static NSString *t(NSString *en, NSString *de) {
    NSArray *l = [[[NSBundle mainBundle] preferredLocalizations] arrayByAddingObject:@"en"];
    return [[l objectAtIndex:0] hasPrefix:@"de"] ? de : en;
}

static NSInteger ask(NSString *title, NSString *text, NSArray *buttons) {
    id a = SEND(id)(SEND(id)(CLS("NSAlert"), S("alloc")), S("init"));
    SEND(void, id)(a, S("setMessageText:"), title);
    SEND(void, id)(a, S("setInformativeText:"), text);
    for (NSString *b in buttons) SEND(id, id)(a, S("addButtonWithTitle:"), b);
    return SEND(NSInteger)(a, S("runModal")) - 1000;   /* 0 = erster Knopf */
}

/* die Bibliothek selbst oder eine im gewählten Ordner */
static NSString *libraryAt(NSString *path) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in @[path, [path stringByAppendingPathComponent:@"Logic Pro Library.bundle"],
                          [path stringByAppendingPathComponent:@"Music/Logic Pro Library.bundle"]])
        if ([fm fileExistsAtPath:[p stringByAppendingPathComponent:@"Application Support/Package Definitions"]]) return p;
    return nil;
}

static id bar, line, panel;
static volatile BOOL stop;
static BOOL running;

static void stopClicked(id self, SEL _cmd, id sender) { stop = YES; }

static void showProgress(void) {
    static id target;
    if (!target) {
        Class c = objc_allocateClassPair([NSObject class], "ClokeSoundLibraryStop", 0);
        class_addMethod(c, S("stop:"), (IMP)stopClicked, "v@:@");
        objc_registerClassPair(c);
        target = [[c alloc] init];
    }
    panel = SEND(id, CGRect, NSUInteger, NSUInteger, BOOL)(SEND(id)(CLS("NSWindow"), S("alloc")), S("initWithContentRect:styleMask:backing:defer:"),
                                                          CGRectMake(0, 0, 420, 112), 1, 2, NO);
    SEND(void, BOOL)(panel, S("setReleasedWhenClosed:"), NO);
    SEND(void, id)(panel, S("setTitle:"), t(@"Sound Library", @"Sound Library"));
    id v = SEND(id)(panel, S("contentView"));
    line = SEND(id, CGRect)(SEND(id)(CLS("NSTextField"), S("alloc")), S("initWithFrame:"), CGRectMake(20, 80, 380, 17));
    SEND(void, BOOL)(line, S("setBezeled:"), NO);
    SEND(void, BOOL)(line, S("setDrawsBackground:"), NO);
    SEND(void, BOOL)(line, S("setEditable:"), NO);
    SEND(void, BOOL)(line, S("setSelectable:"), NO);
    SEND(void, id)(line, S("setStringValue:"), t(@"Comparing the libraries…", @"Bibliotheken werden verglichen …"));
    bar = SEND(id, CGRect)(SEND(id)(CLS("NSProgressIndicator"), S("alloc")), S("initWithFrame:"), CGRectMake(20, 54, 380, 16));
    SEND(void, BOOL)(bar, S("setIndeterminate:"), NO);
    SEND(void, double)(bar, S("setMinValue:"), 0);
    SEND(void, double)(bar, S("setMaxValue:"), 1);
    id b = SEND(id, CGRect)(SEND(id)(CLS("NSButton"), S("alloc")), S("initWithFrame:"), CGRectMake(310, 12, 90, 28));
    SEND(void, NSUInteger)(b, S("setBezelStyle:"), 1);
    SEND(void, id)(b, S("setTitle:"), t(@"Stop", @"Stoppen"));
    SEND(void, id)(b, S("setTarget:"), target);
    SEND(void, SEL)(b, S("setAction:"), S("stop:"));
    for (id s in @[line, bar, b]) SEND(void, id)(v, S("addSubview:"), s);
    SEND(void)(panel, S("center"));
    SEND(void, id)(panel, S("makeKeyAndOrderFront:"), nil);
}

static NSString *size(unsigned long long n) { return [NSByteCountFormatter stringFromByteCount:(long long)n countStyle:NSByteCountFormatterCountStyleFile]; }

static void finish(NSString *title, NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SEND(void, id)(panel, S("orderOut:"), nil);
        running = NO;
        ask(title, text, @[t(@"OK", @"OK")]);
    });
}

static void merge(NSString *from, NSString *to) {
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray *todo = [NSMutableArray array];
        unsigned long long bytes = 0, done = 0;
        for (NSString *rel in [fm enumeratorAtPath:from]) {
            if (stop) break;
            @autoreleasepool {
                NSString *src = [from stringByAppendingPathComponent:rel], *dst = [to stringByAppendingPathComponent:rel];
                NSDictionary *a = [fm attributesOfItemAtPath:src error:NULL], *b = [fm attributesOfItemAtPath:dst error:NULL];
                if ([[a fileType] isEqual:NSFileTypeDirectory]) {
                    if (!b) [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:NULL];
                    continue;
                }
                /* die Kennung der Bibliothek und Finder-Reste bleiben, wie sie hier sind */
                NSString *name = [rel lastPathComponent];
                if ([name isEqual:@".DS_Store"] || [name hasPrefix:@"._"] || ([name isEqual:@"LibraryUUID"] && b)) continue;
                /* vorhandene Dateien nur gegen neuere tauschen */
                if (b && ([b fileSize] == [a fileSize] || [[a fileModificationDate] compare:[b fileModificationDate]] != NSOrderedDescending)) continue;
                [todo addObject:@[rel, @([a fileSize])]];
                bytes += [a fileSize];
            }
        }
        if (stop) { finish(t(@"The import was stopped.", @"Die Übernahme wurde gestoppt."), t(@"Nothing was copied.", @"Es wurde nichts kopiert.")); return; }
        if (![todo count]) {
            finish(t(@"Your library is up to date.", @"Die Bibliothek ist auf dem neuesten Stand."),
                   t(@"It already contains all sounds of the chosen library.", @"Sie enthält schon alle Klänge der gewählten Bibliothek."));
            return;
        }
        struct statfs fs;
        if (statfs([to fileSystemRepresentation], &fs) == 0 && (unsigned long long)fs.f_bavail * fs.f_bsize < bytes + (200ull << 20)) {
            finish(t(@"There is not enough free space.", @"Es ist nicht genug Platz frei."),
                   [NSString stringWithFormat:t(@"The sounds need %@.", @"Die Klänge brauchen %@."), size(bytes)]);
            return;
        }
        NSUInteger failed = 0, copied = 0;
        CFAbsoluteTime shown = 0;
        for (NSArray *e in todo) {
            if (stop) break;
            @autoreleasepool {
                NSString *src = [from stringByAppendingPathComponent:e[0]], *dst = [to stringByAppendingPathComponent:e[0]], *tmp = [dst stringByAppendingString:@".teil"];
                [fm removeItemAtPath:tmp error:NULL];
                /* erst vollständig daneben, dann tauschen: eine unterbrochene Übernahme hinterlässt keine halben Dateien */
                if ([fm copyItemAtPath:src toPath:tmp error:NULL] && rename([tmp fileSystemRepresentation], [dst fileSystemRepresentation]) == 0) copied++;
                else { failed++; [fm removeItemAtPath:tmp error:NULL]; }
                done += [e[1] unsignedLongLongValue];
                if (CFAbsoluteTimeGetCurrent() - shown > 0.2) {
                    shown = CFAbsoluteTimeGetCurrent();
                    double part = bytes ? (double)done / bytes : 1;
                    NSString *s = [NSString stringWithFormat:t(@"%@ of %@ copied", @"%@ von %@ kopiert"), size(done), size(bytes)];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        SEND(void, double)(bar, S("setDoubleValue:"), part);
                        SEND(void, id)(line, S("setStringValue:"), s);
                    });
                }
            }
        }
        if (failed)
            finish(t(@"Some sounds could not be copied.", @"Einige Klänge ließen sich nicht kopieren."),
                   [NSString stringWithFormat:t(@"%lu files were copied, %lu failed.", @"%lu Dateien kopiert, %lu fehlgeschlagen."), (unsigned long)copied, (unsigned long)failed]);
        else
            finish(stop ? t(@"The import was stopped.", @"Die Übernahme wurde gestoppt.") : t(@"The sounds were imported.", @"Die Klänge sind übernommen."),
                   [NSString stringWithFormat:t(@"%lu files were copied. Logic Pro shows the new sounds the next time you open it.",
                                                @"%lu Dateien kopiert. Logic Pro zeigt die neuen Klänge beim nächsten Öffnen."), (unsigned long)copied]);
    }
}

static void openLibrary(id self, SEL _cmd, id direct, id filter) {
    if (running) { SEND(void, id)(panel, S("makeKeyAndOrderFront:"), nil); return; }
    if (ask(t(@"Sound Library", @"Sound Library"),
            t(@"Downloading sounds from Apple does not work on ClokeOS yet. You can use the sounds you have already downloaded on a Mac: copy “Logic Pro Library” from the "
              @"Music folder on that Mac to an external disk, connect the disk and import it here.",
              @"Klänge von Apple zu laden geht auf ClokeOS noch nicht. Schon auf einem Mac geladene Klänge lassen sich übernehmen: Kopiere dort „Logic Pro Library“ aus dem "
              @"Ordner „Musik“ auf eine externe Festplatte, schließe sie an und importiere sie hier."),
            @[t(@"Import…", @"Importieren …"), t(@"Cancel", @"Abbrechen")]) != 0) return;
    id p = SEND(id)(CLS("NSOpenPanel"), S("openPanel"));
    SEND(void, BOOL)(p, S("setCanChooseFiles:"), YES);
    SEND(void, BOOL)(p, S("setCanChooseDirectories:"), YES);
    SEND(void, BOOL)(p, S("setAllowsMultipleSelection:"), NO);
    SEND(void, id)(p, S("setPrompt:"), t(@"Import", @"Importieren"));
    if (SEND(NSInteger)(p, S("runModal")) != 1) return;
    NSString *from = libraryAt([(NSURL *)[SEND(id)(p, S("URLs")) lastObject] path]);
    NSString *to = [NSHomeDirectory() stringByAppendingPathComponent:@"Music/Logic Pro Library.bundle"];
    if (!from) {
        ask(t(@"This is not a Logic Pro library.", @"Das ist keine Logic-Pro-Bibliothek."),
            t(@"Choose “Logic Pro Library” or the folder that contains it.", @"Wähle „Logic Pro Library“ oder den Ordner, in dem sie liegt."), @[t(@"OK", @"OK")]);
        return;
    }
    if ([[from stringByResolvingSymlinksInPath] isEqual:[to stringByResolvingSymlinksInPath]]) {
        ask(t(@"This is the library Logic Pro already uses.", @"Diese Bibliothek benutzt Logic Pro schon."), @"", @[t(@"OK", @"OK")]);
        return;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:NULL];
    stop = NO;
    running = YES;
    showProgress();
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ merge(from, to); });
}
static void openPlain(id self, SEL _cmd) { openLibrary(self, _cmd, nil, nil); }

static void swap(const char *cls, SEL s, IMP f) {
    Method m = class_getInstanceMethod(objc_getClass(cls), s);
    if (m) method_setImplementation(m, f);
}

static void install(void) {
    static BOOL done;
    if (done || !objc_getClass("CLgTowerWindowInterface")) return;
    done = YES;
    swap("CLgTowerWindowInterface", S("showSoundLibraryWithContentPackIDToOpenDirectly:contentPackIDsToFilter:"), (IMP)openLibrary);
    swap("CLgTowerWindowInterface", S("openTowerWindow"), (IMP)openPlain);
}

@interface ClokeSoundLibraryLoader : NSObject
@end
@implementation ClokeSoundLibraryLoader
+ (void)launched:(NSNotification *)n { install(); }
@end

__attribute__((constructor)) static void init(void) {
    [[NSNotificationCenter defaultCenter] addObserver:[ClokeSoundLibraryLoader class] selector:@selector(launched:)
                                                 name:@"NSApplicationDidFinishLaunchingNotification" object:nil];
}
