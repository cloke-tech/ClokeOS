// ClokeOS: /usr/bin/open für PureDarwin 26.5 (PD bringt keins mit; Fundus öffnet Dateien darüber, fcore.c fc_open).
//
//   open [-a <Programm>] [-b <Bundle-ID>] [Datei|Programm ...]
//   open --compress <Datei> ...   Zip-Archiv daneben anlegen ("Komprimieren" im Fundus)
//   open --eject <Volume|/dev/diskN>  Image oder Datenträger auswerfen (Seitenleiste des Fundus, Disks)
//
// - Mac-Programme (Apples SDK) startet /usr/libexec/clokeos-macapp mit ClokeOS' Mac-Frameworks (pd26/include/clokemacapp.h)
// - Images (.dmg, .iso, .img, .cdr): hdiutil hängt sie nach /Volumes ein. Was PDs Treiber nicht lesen, packen clokeos-dmg oder
//   clokeos-archive aus; danach öffnet sich der Ordner
// - Archive (.zip, .7z, .rar, .tar.gz, …): /usr/libexec/clokeos-archive packt sie daneben aus (archive/archive.c)
// - .pkg: Rückfrage, dann /usr/sbin/clokeos-pkginstall als root; das Ergebnis kommt als Meldung
// - .ipa: Rückfrage, dann /usr/libexec/clokeos-ipa install (ios/install); danach startet das Programm
// - Dokumente und Dokumentpakete (.logicx), die ein Mac-Programm in CFBundleDocumentTypes als seine angibt, bekommt dieses
// - alles andere über NSWorkspace (PDs LaunchServices)
#import <AppKit/AppKit.h>
#import "clokemacapp.h"
#import "clokepath.h"
#include <sys/stat.h>
#import "clokerun.h"
#import "OpenPanel.h"

// ein Werkzeug ohne Bundle: seine Texte liegen in der Sprachliste des Systems (pd26/build.sh, l10n.py flach)
static NSString *T(NSString *english)
{
    static NSDictionary *table;

    for (NSString *l in table ? nil : [NSLocale preferredLanguages])     // die erste Sprache, die es gibt; für "en" ist die Datei leer
        for (NSString *name in @[ l, [[l componentsSeparatedByString:@"-"] firstObject] ]) {
            NSString *file = [@"/System/Library/Themes/Default.theme/Languages" stringByAppendingPathComponent:name];

            if (!table && access(file.UTF8String, F_OK) == 0)
                table = [NSDictionary dictionaryWithContentsOfFile:file] ?: @{};
        }
    table = table ?: @{};
    return table[english] ?: english;
}

// Vor dem ersten Fenster: PDs NSApplication stellt Ereignisse erst zu, wenn ein Hauptmenü veröffentlicht ist
static void ui(void)
{
    static BOOL done;
    if (done) return;
    done = YES;
    NSMenu *bar = [NSMenu new];
    NSMenuItem *it = [bar addItemWithTitle:@"open" action:NULL keyEquivalent:@""];
    NSMenu *m = [[NSMenu alloc] initWithTitle:@"open"];
    [m addItemWithTitle:T(@"Quit") action:@selector(terminate:) keyEquivalent:@"q"];
    it.submenu = m;
    NSApp.mainMenu = bar;
}

// lange Namen in der Mitte kürzen, sonst passen sie in kein Fenster
static NSString *shown(NSString *path)
{
    NSString *n = path.lastPathComponent;
    if (n.length <= 34) return n;
    return [NSString stringWithFormat:@"%@…%@", [n substringWithRange:[n rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 19)]],
            [n substringWithRange:[n rangeOfComposedCharacterSequencesForRange:NSMakeRange(n.length - 13, 13)]]];
}

// eine Meldung; format enthält %@ für den Namen der Datei
static void message(NSString *format, NSString *path, NSString *text, BOOL good)
{
    OpenAsk([NSString stringWithFormat:format, shown(path)], text, good ? @"package" : @"triangle-alert", good ? @"green" : @"orange", @"OK", nil);
}

// Programm laufen lassen, Ausgabe (stdout+stderr) und Rückgabewert liefern
static int run(NSString *tool, NSArray *args, NSString **output)
{
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:tool]) {
        if (output) *output = [NSString stringWithFormat:T(@"%@ is missing."), tool];
        return 127;
    }
    NSData *d = nil;
    int rc = ClokeRunTool(tool, args, YES, &d);
    if (output) *output = [[NSString alloc] initWithData:d ?: [NSData data] encoding:NSUTF8StringEncoding] ?: @"";
    return rc;
}

// Ein Programm starten, ohne darauf zu warten. NSTask gäbe ihm die gesperrten Signale dieses Threads mit (include/clokespawn.h)
static BOOL start(NSString *tool, NSArray *args)
{
    const char *argv[16] = { tool.UTF8String };
    int n = 1;
    for (NSString *a in args) if (n < 15) argv[n++] = a.UTF8String;
    posix_spawnattr_t at;
    pid_t pid;
    ClokeSpawnAttr(&at, 0);
    int error = posix_spawn(&pid, argv[0], NULL, &at, (char *const *)argv, *_NSGetEnviron());
    posix_spawnattr_destroy(&at);
    return error == 0;
}

// Ordner zeigt Fundus (PDs NSWorkspace öffnet keine Ordner); jeder Aufruf ist ein eigenes Fundus-Fenster
static BOOL openFolder(NSString *path)
{
    NSString *fundus = @"/System/Library/CoreServices/Fundus.app/Contents/MacOS/Fundus";
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:fundus]) return [[NSWorkspace sharedWorkspace] openFile:path];
    chdir(NSHomeDirectory().UTF8String);
    return start(fundus, @[ ClokeExistingPath(path) ]);
}

// Ein arm64-Programm ohne x86_64-Teil (nur auf x86_64 und wenn a64run da ist, pd26/a64run.sh)
static BOOL isArm64Program(NSString *path)
{
#ifdef __x86_64__
    if (access(path.UTF8String, X_OK) || access("/usr/bin/a64run", X_OK)) return NO;
    FILE *f = fopen(path.UTF8String, "rb");
    if (!f) return NO;
    uint32_t h[1024] = {0};
    size_t n = fread(h, 1, sizeof h, f);
    fclose(f);
    if (n < 32) return NO;
    if (h[0] == 0xfeedfacf) return h[1] == 0x0100000c && h[3] == 2;   // dünn: arm64, MH_EXECUTE
    if (h[0] != 0xbebafeca) return NO;                                  // universal (Kopf big endian)
    BOOL arm = NO;
    for (uint32_t i = 0, c = __builtin_bswap32(h[1]); i < c && i < 40; i++) {
        uint32_t cpu = __builtin_bswap32(h[2 + 5 * i]);
        if (cpu == 0x01000007) return NO;
        if (cpu == 0x0100000c) arm = YES;
    }
    return arm;
#else
    return NO;
#endif
}

// Wie auf dem Mac läuft ein Programm ohne Oberfläche beim Öffnen in einem Terminalfenster. PDs Terminal nimmt keine
// Argumente, startet aber $SHELL: dort steht ein kleines Skript, das das Programm ausführt und dann zur Shell wird.
static BOOL openInTerminal(NSString *path)
{
    NSString *term = @"/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal";
    char tmpl[] = "/tmp/clokeos-run-XXXXXX";
    int fd = mkstemp(tmpl);
    if (fd < 0) return NO;
    NSString *quoted = [path stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    NSString *script = [NSString stringWithFormat:@"#!/bin/sh\nrm -f \"$0\"\nexport SHELL=/bin/zsh\ncd \"$HOME\"\n"
                        "/usr/bin/a64run '%@'\nprintf '\\n[%@ %%d]\\n' \"$?\"\nexec /bin/zsh -l\n",
                        quoted, T(@"Program ended with status")];
    NSData *d = [script dataUsingEncoding:NSUTF8StringEncoding];
    BOOL ok = write(fd, d.bytes, d.length) == (ssize_t)d.length && fchmod(fd, 0700) == 0;
    close(fd);
    if (!ok) return NO;
    setenv("SHELL", tmpl, 1);
    return start(term, nil);
}

// Warum ein Werkzeug aufgehört hat (Zeile "ERROR <grund> …" aus archive/archive.c oder macapps/pkginstall.c), als Satz
static NSString *why(NSString *line)
{
    NSArray *w = [line componentsSeparatedByString:@" "];
    NSString *reason = w.count > 1 ? w[1] : @"";
    if ([reason isEqualToString:@"space"]) return T(@"There is not enough space on the disk.");
    if ([reason isEqualToString:@"unsupported"]) return T(@"Its format is not supported.");
    if ([reason isEqualToString:@"encrypted"]) return T(@"This kind of encryption is not supported.");
    if ([reason isEqualToString:@"write"]) return T(@"The files could not be written.");
    if ([reason isEqualToString:@"script"]) return T(@"A script in the package stopped the installation. Details are in /var/log/install.log.");
    return T(@"The file is damaged or incomplete.");
}

// Was dem System gehört, ändert root über sudo; Verwalter brauchen dafür kein Kennwort (Settings/SettingsData.m, asRoot)
static NSArray *asRoot(NSArray *argv)
{
    return getuid() == 0 ? argv : [@[ @"/usr/bin/sudo", @"-n" ] arrayByAddingObjectsFromArray:argv];
}

static NSArray *tail(NSArray *a) { return [a subarrayWithRange:NSMakeRange(1, a.count - 1)]; }

// Fundus zeigt neue Dateien im offenen Ordner von selbst und setzt CLOKE_FUNDUS; von anderswo geht ein Fenster auf
static BOOL fromFundus;

static void reveal(NSString *made, NSString *from)
{
    NSString *dir = made.stringByDeletingLastPathComponent;
    if (!fromFundus || ![dir isEqualToString:from.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath])
        openFolder(dir);
}

#define ARCHIVER @"/usr/libexec/clokeos-archive"

static BOOL openArchive(NSString *path)
{
    NSString *password = nil;
    for (;;) {
        NSArray *args = password ? @[ @"-p", @"expand", path ] : @[ @"expand", path ];
        NSString *last = OpenWork([NSString stringWithFormat:T(@"Expanding “%@”…"), shown(path)], @"archive", @"yellow", T(@"Cancel"), ARCHIVER, args, password).lastObject;
        if ([last hasPrefix:@"DONE "]) {
            reveal([last substringFromIndex:5], path);
            return YES;
        }
        if ([last hasPrefix:@"PASSWORD "]) {
            password = OpenPassword([NSString stringWithFormat:T(@"“%@” is protected with a password."), shown(path)],
                                    password ? T(@"The password is not correct. Try again.") : T(@"Enter the password to expand it."), T(@"Expand"), T(@"Cancel"));
            if (!password) return YES;
            continue;
        }
        if ([last hasPrefix:@"ERROR stopped"]) return YES;
        message(T(@"“%@” could not be opened."), path, why(last), NO);
        return NO;
    }
}

static int compress(NSArray *files)
{
    NSString *name = files.count == 1 ? [files[0] lastPathComponent] : T(@"Archive");
    NSString *title = files.count == 1 ? [NSString stringWithFormat:T(@"Compressing “%@”…"), shown(name)] : [NSString stringWithFormat:T(@"Compressing %d items…"), (int)files.count];
    NSString *last = OpenWork(title, @"archive", @"yellow", T(@"Cancel"), ARCHIVER, [@[ @"compress", name ] arrayByAddingObjectsFromArray:files], nil).lastObject;
    if ([last hasPrefix:@"DONE "]) {
        reveal([last substringFromIndex:5], files[0]);
        return 0;
    }
    if ([last hasPrefix:@"ERROR stopped"]) return 0;
    message(T(@"“%@” could not be compressed."), name, why(last), NO);
    return 1;
}

// hdiutil nennt je Partition eine Zeile, am Ende der Ordner unter /Volumes
static BOOL openImage(NSString *path)
{
    NSString *out = nil, *volume = nil, *device = nil;
    BOOL dmg = [path.pathExtension.lowercaseString isEqualToString:@"dmg"];
    if (run(@"/usr/bin/hdiutil", @[ @"attach", path ], &out) == 0)
        for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
            NSRange r = [l rangeOfString:@"/Volumes/"];
            if (r.location != NSNotFound && !volume) volume = [[l substringFromIndex:r.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!device && [l hasPrefix:@"/dev/disk"]) device = [l componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet][0];
        }
    if (volume) return openFolder(volume);
    if (device) run(@"/usr/bin/hdiutil", @[ @"detach", device ], NULL);     // kein Dateisystem, das der Kernel kennt: auspacken
    if (!dmg) return openArchive(path);
    NSArray *argv = asRoot(@[ @"/usr/libexec/clokeos-dmg", @"mount", path ]);
    for (NSString *l in OpenWork([NSString stringWithFormat:T(@"Opening “%@”…"), shown(path)], @"disc", @"gray", nil, argv[0], tail(argv), nil))
        if ([l hasPrefix:@"MOUNTED "]) return openFolder([l substringFromIndex:8]);
    message(T(@"“%@” could not be opened."), path, T(@"The file is damaged or incomplete."), NO);
    return NO;
}

static int eject(NSString *volume)
{
    NSString *mark = [volume stringByAppendingPathComponent:@".clokeos-dmg"];
    int rc = 1;
    if ([NSFileManager.defaultManager fileExistsAtPath:mark]) {
        NSArray *argv = asRoot(@[ @"/usr/libexec/clokeos-dmg", @"eject", volume ]);
        rc = run(argv[0], tail(argv), NULL);
    } else {
        // hdiutil kennt nur Images; Sticks, Discs und externe Platten wirft clokeos-volume aus
        if (![volume hasPrefix:@"/dev/"]) rc = run(@"/usr/bin/hdiutil", @[ @"detach", volume ], NULL);
        if (rc != 0) rc = run(@"/usr/libexec/clokeos-volume", @[ @"eject", volume ], NULL);
    }
    if (rc != 0) message(T(@"“%@” could not be ejected."), volume, T(@"Check that nothing is using the volume, then try again."), NO);
    return rc != 0;
}

static BOOL openPKG(NSString *path)
{
    NSString *tool = @"/usr/sbin/clokeos-pkginstall", *out = nil, *last;
    BOOL script = NO;
    if (run(tool, @[ @"-info", @"-progress", path ], &out) != 0) {
        NSRange r = [out rangeOfString:@"ERROR "];
        message(T(@"“%@” could not be opened."), path, why(r.location == NSNotFound ? nil : [out substringFromIndex:r.location]), NO);
        return NO;
    }
    if (!OpenAsk([NSString stringWithFormat:T(@"Install “%@”?"), shown(path)],
                 [out rangeOfString:@"SCRIPTS 0"].location != NSNotFound ? T(@"The package is installed on the system volume.")
                     : T(@"The package is installed on the system volume and runs its own scripts as administrator. Only install software you trust."),
                 @"package", @"orange", T(@"Install"), T(@"Cancel"))) return YES;
    if (getuid() != 0 && run(@"/usr/bin/sudo", @[ @"-n", @"/usr/bin/true" ], NULL) != 0) {
        message(T(@"“%@” could not be installed."), path, T(@"Only an administrator can install packages."), NO);
        return NO;
    }
    NSArray *argv = asRoot(@[ tool, @"-progress", path ]);
    NSArray *lines = OpenWork([NSString stringWithFormat:T(@"Installing “%@”…"), shown(path)], @"package", @"orange", nil, argv[0], tail(argv), nil);
    for (NSString *l in lines) script |= [l hasPrefix:@"SCRIPT "];
    last = lines.lastObject;
    if (![last isEqualToString:@"DONE"]) {
        message(T(@"“%@” could not be installed."), path, why(last), NO);
        return NO;
    }
    message(T(@"“%@” was installed."), path, script ? T(@"One of its scripts reported an error, some functions may be missing. Details are in /var/log/install.log.") : @"", YES);
    return YES;
}

static BOOL openIPA(NSString *path)
{
    NSString *out = nil, *app = nil;
    if (!OpenAsk([NSString stringWithFormat:T(@"Install “%@”?"), shown(path)], T(@"The iPhone or iPad app is added to your applications and then opened."),
                 @"package", @"blue", T(@"Install"), T(@"Cancel"))) return YES;
    int rc = run(@"/usr/libexec/clokeos-ipa", @[ @"install", path ], &out);
    for (NSString *l in [out componentsSeparatedByString:@"\n"])
        if ([l hasPrefix:@"Installed "]) app = [l substringFromIndex:10];
    if (rc || !app) {
        message(T(@"“%@” could not be installed."), path, [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet], NO);
        return NO;
    }
    return ClokeOpenMacApp(app, nil);
}

// Dateien, die hier selbst geöffnet werden und dabei Fenster zeigen; nil für alle anderen
typedef BOOL (*Opener)(NSString *);
static Opener openerFor(NSString *path)
{
    NSString *ext = path.pathExtension.lowercaseString;
    BOOL dir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&dir] || dir) return NULL;
    if ([@[ @"dmg", @"iso", @"img", @"cdr", @"toast" ] containsObject:ext]) return openImage;
    if ([@[ @"pkg", @"mpkg" ] containsObject:ext]) return openPKG;
    if ([ext isEqualToString:@"ipa"]) return openIPA;
    if ([@[ @"zip", @"7z", @"rar", @"tar", @"gz", @"tgz", @"bz2", @"tbz", @"tbz2", @"xz", @"txz", @"lzma", @"tlz", @"lz", @"zst", @"tzst", @"z", @"cpio",
            @"cpgz", @"cab", @"lha", @"lzh", @"001" ] containsObject:ext]) return openArchive;
    return NULL;
}

static NSString *appForBundleID(NSString *bid)
{
    NSString *p = [[NSWorkspace sharedWorkspace] absolutePathForAppBundleWithIdentifier:bid];
    if (p) return p;
    for (NSString *dir in @[ @"/Applications", @"/Applications/Utilities", @"/System/Applications", @"/System/Library/CoreServices" ]) {
        for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
            if (![n.pathExtension isEqualToString:@"app"]) continue;
            NSString *a = [dir stringByAppendingPathComponent:n];
            if ([[[NSBundle bundleWithPath:a] bundleIdentifier] isEqualToString:bid]) return a;
        }
    }
    return nil;
}

static NSString *appByName(NSString *name)
{
    if ([name hasPrefix:@"/"]) return name;
    NSString *n = [name.pathExtension isEqualToString:@"app"] ? name : [name stringByAppendingPathExtension:@"app"];
    for (NSString *dir in @[ @"/Applications", @"/Applications/Utilities", @"/System/Applications", @"/System/Library/CoreServices" ]) {
        NSString *a = [dir stringByAppendingPathComponent:n];
        if ([[NSFileManager defaultManager] fileExistsAtPath:a]) return a;
    }
    return [[NSWorkspace sharedWorkspace] fullPathForApplication:name];
}

// Programm, das die Endung in CFBundleDocumentTypes führt (PDs LaunchServices kennt die Dokumenttypen der Mac-Programme nicht).
// owner: nur Einträge mit LSHandlerRank Owner; sonst auch Default (fehlender Rang), nie Alternate oder None
static NSString *appForDocument(NSString *ext, BOOL owner)
{
    if (!ext.length) return nil;
    NSString *found = nil;
    for (NSString *dir in @[ @"/Applications", @"/Applications/Utilities", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"] ]) {
        for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
            if ([n hasPrefix:@"."] || ![n.pathExtension isEqualToString:@"app"]) continue;
            NSString *a = [dir stringByAppendingPathComponent:n];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[a stringByAppendingPathComponent:@"Contents/Info.plist"]];
            NSArray *types = info[@"CFBundleDocumentTypes"];
            if (![types isKindOfClass:[NSArray class]]) continue;
            for (NSDictionary *t in types) {
                BOOL has = NO;
                for (NSString *e in t[@"CFBundleTypeExtensions"]) has |= [e.lowercaseString isEqualToString:ext];
                if (!has || [t[@"CFBundleTypeRole"] isEqual:@"None"]) continue;
                NSString *rank = t[@"LSHandlerRank"] ?: @"Default";
                if ([rank isEqualToString:@"Owner"]) return a;
                if (!owner && !found && [rank isEqualToString:@"Default"]) found = a;
            }
        }
    }
    return found;
}

// Absoluter Pfad: das gestartete Programm hat ein anderes Arbeitsverzeichnis
static NSString *absolute(NSString *f)
{
    return [f hasPrefix:@"/"] ? f : [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:f];
}

static int openFiles(NSString *app, NSArray *files)
{
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    BOOL ok = YES;
    if (app) {
        if (ClokeOpenMacApp(app, files)) return 0;
        if (!files.count) return [ws launchApplication:app] ? 0 : 1;
        for (NSString *f in files) ok &= [ws openFile:f withApplication:app];
        return ok ? 0 : 1;
    }
    for (NSString *f in files) {
        NSString *ext = f.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"app"]) {
            if (!ClokeOpenMacApp(f, nil)) ok &= [ws launchApplication:f];
        } else {
            BOOL dir = NO, exists = [[NSFileManager defaultManager] fileExistsAtPath:f isDirectory:&dir];
            NSString *a = exists ? appForDocument(ext, !dir) : nil;   // ein Paket ohne Programm bleibt ein Ordner
            if (a && ClokeOpenMacApp(a, @[ absolute(f) ])) continue;
            if (dir) ok &= openFolder(f);
            else if (isArm64Program(f)) ok &= openInTerminal(absolute(f));
            else if (![ws openFile:f]) {
                a = exists ? appForDocument(ext, NO) : nil;
                ok &= a && ClokeOpenMacApp(a, @[ absolute(f) ]);
            }
        }
    }
    return ok ? 0 : 1;
}

// Mit Fenstern: die Arbeit läuft neben dem Hauptthread, der die Fenster zeichnet und Klicks zustellt (OpenPanel.h)
@interface OpenDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSString *app, *order;
@property (strong) NSArray *files;
@end
@implementation OpenDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    [NSApp activateIgnoringOtherApps:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block int rc = 0;
        if ([self.order isEqualToString:@"--eject"]) {
            for (NSString *f in self.files) rc |= eject(f);
        } else if (self.order) {
            rc = compress(self.files);
        } else {
            for (NSString *f in self.files) {
                Opener open = self.app ? NULL : openerFor(f);
                if (open) rc |= !open(f);
                else dispatch_sync(dispatch_get_main_queue(), ^{ rc |= openFiles(self.app, @[ f ]); });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ exit(rc); });
    });
}
@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        fromFundus = getenv("CLOKE_FUNDUS") != NULL;
        unsetenv("CLOKE_FUNDUS");     // gestartete Programme erben es sonst
        [NSApplication sharedApplication];
        NSString *app = nil, *order = nil;
        NSMutableArray *files = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "-a") && i + 1 < argc) {
                app = appByName(@(argv[++i]));
                if (!app) { fprintf(stderr, "open: no application named %s\n", argv[i]); return 1; }
            } else if (!strcmp(argv[i], "-b") && i + 1 < argc) {
                app = appForBundleID(@(argv[++i]));
                if (!app) { fprintf(stderr, "open: no application with bundle identifier %s\n", argv[i]); return 1; }
            } else if (i == 1 && (!strcmp(argv[i], "--eject") || !strcmp(argv[i], "--compress"))) {
                order = @(argv[i]);
            } else if (argv[i][0] == '-') {
                fprintf(stderr, "usage: open [-a application] [-b bundle-id] [file ...]\n");
                return 1;
            } else {
                NSString *f = @(argv[i]);
                if (![f hasPrefix:@"/"]) f = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:f];
                f = ClokeExistingPath(f.stringByStandardizingPath);
                if (![[NSFileManager defaultManager] fileExistsAtPath:f]) {
                    fprintf(stderr, "The file %s does not exist.\n", f.UTF8String);
                    return 1;
                }
                [files addObject:f];
            }
        }
        if (!app && !files.count) {
            fprintf(stderr, "usage: open [-a application] [-b bundle-id] [file ...]\n");
            return 1;
        }
        BOOL windows = order != nil;
        for (NSString *f in files) windows |= !app && openerFor(f) != NULL;
        if (!windows) return openFiles(app, files);
        OpenDelegate *d = [OpenDelegate new];
        d.app = app;
        d.order = order;
        d.files = files;
        NSApp.delegate = d;
        ui();
        [NSApp run];
        return 0;
    }
}
