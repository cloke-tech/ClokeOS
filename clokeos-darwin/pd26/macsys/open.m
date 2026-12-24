// ClokeOS: /usr/bin/open für PureDarwin 26.5 (PD bringt keins mit; Fundus öffnet Dateien darüber, fcore.c fc_open).
//
//   open [-a <Programm>] [-b <Bundle-ID>] [Datei|Programm ...]
//
// - Mac-Programme (Apples SDK) startet /usr/libexec/clokeos-macapp mit ClokeOS' Mac-Frameworks (pd26/include/clokemacapp.h)
// - .dmg: /usr/libexec/clokeos-dmg packt das Image nach /Volumes/<Name> aus, danach öffnet sich der Ordner
// - .pkg: Rückfrage, dann /usr/sbin/clokeos-pkginstall; das Ergebnis kommt als Meldung
// - .ipa: Rückfrage, dann /usr/libexec/clokeos-ipa install (ios/install); danach startet das Programm
// - Dokumente und Dokumentpakete (.logicx), die ein Mac-Programm in CFBundleDocumentTypes als seine angibt, bekommt dieses
// - alles andere über NSWorkspace (PDs LaunchServices)
#import <AppKit/AppKit.h>
#import "clokemacapp.h"
#include <sys/stat.h>
#import "clokerun.h"

static BOOL de(void)
{
    NSString *l = [[NSLocale preferredLanguages] firstObject] ?: @"";
    const char *e = getenv("LANG");
    return [l hasPrefix:@"de"] || (e && !strncmp(e, "de", 2));
}
#define T(en, dd) (de() ? (dd) : (en))

// Vor dem ersten Fenster: PDs NSApplication stellt Ereignisse erst zu, wenn ein Hauptmenü veröffentlicht ist
static void ui(void)
{
    static BOOL done;
    if (done) return;
    done = YES;
    NSMenu *bar = [NSMenu new];
    NSMenuItem *it = [bar addItemWithTitle:@"open" action:NULL keyEquivalent:@""];
    NSMenu *m = [[NSMenu alloc] initWithTitle:@"open"];
    [m addItemWithTitle:T(@"Quit", @"Beenden") action:@selector(terminate:) keyEquivalent:@"q"];
    it.submenu = m;
    NSApp.mainMenu = bar;
}

static void message(NSString *title, NSString *text)
{
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = text ?: @"";
    [a addButtonWithTitle:@"OK"];   // ohne eigenen Knopf stürzt PDs NSAlert ab (SIGILL)
    ClokeRunAlert(a);
}

// Programm laufen lassen, Ausgabe (stdout+stderr) und Rückgabewert liefern
static int run(NSString *tool, NSArray *args, NSString **output)
{
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:tool]) {
        if (output) *output = [NSString stringWithFormat:T(@"%@ is missing.", @"%@ fehlt."), tool];
        return 127;
    }
    NSData *d = nil;
    int rc = ClokeRunTool(tool, args, YES, &d);
    if (output) *output = [[NSString alloc] initWithData:d ?: [NSData data] encoding:NSUTF8StringEncoding] ?: @"";
    return rc;
}

// Ordner zeigt Fundus (PDs NSWorkspace öffnet keine Ordner); jeder Aufruf ist ein eigenes Fundus-Fenster
static BOOL openFolder(NSString *path)
{
    NSString *fundus = @"/System/Library/CoreServices/Fundus.app/Contents/MacOS/Fundus";
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:fundus]) return [[NSWorkspace sharedWorkspace] openFile:path];
    NSTask *t = [NSTask new];
    t.launchPath = fundus;
    t.arguments = @[ path ];
    t.currentDirectoryPath = NSHomeDirectory();
    [t launch];
    return YES;
}

// Ein arm64-Programm ohne x86_64-Teil (nur auf x86_64 und wenn a64run da ist, pd26/a64run.sh)
static BOOL isArm64Program(NSString *path)
{
#ifdef __x86_64__
    if (access(path.fileSystemRepresentation, X_OK) || access("/usr/bin/a64run", X_OK)) return NO;
    FILE *f = fopen(path.fileSystemRepresentation, "rb");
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
                        quoted, T(@"Program ended with status", @"Programm beendet mit Status")];
    NSData *d = [script dataUsingEncoding:NSUTF8StringEncoding];
    BOOL ok = write(fd, d.bytes, d.length) == (ssize_t)d.length && fchmod(fd, 0700) == 0;
    close(fd);
    if (!ok) return NO;
    NSTask *t = [NSTask new];
    t.launchPath = term;
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"SHELL"] = @(tmpl);
    t.environment = env;
    @try { [t launch]; } @catch (NSException *e) { return NO; }
    return YES;
}

static BOOL openDMG(NSString *path)
{
    NSString *out = nil;
    int rc = run(@"/usr/libexec/clokeos-dmg", @[ @"mount", path ], &out);
    NSString *vol = nil, *err = nil;
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        if ([l hasPrefix:@"MOUNTED "]) vol = [l substringFromIndex:8];
        if ([l hasPrefix:@"ERROR "]) err = [l substringFromIndex:6];
    }
    if (rc || !vol) {
        message([NSString stringWithFormat:T(@"“%@” could not be opened.", @"„%@“ ließ sich nicht öffnen."), path.lastPathComponent],
                err ?: out);
        return NO;
    }
    return openFolder(vol);
}

static BOOL openPKG(NSString *path)
{
    NSString *name = path.lastPathComponent;
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:T(@"Install “%@”?", @"„%@“ installieren?"), name];
    a.informativeText = T(@"The package is installed on the system volume. Its scripts are not run.",
                          @"Das Paket wird auf dem Systemvolume installiert. Seine Skripte werden nicht ausgeführt.");
    [a addButtonWithTitle:T(@"Install", @"Installieren")];
    [a addButtonWithTitle:T(@"Cancel", @"Abbrechen")];
    if (ClokeRunAlert(a) != NSAlertFirstButtonReturn) return YES;
    NSString *out = nil;
    int rc = run(@"/usr/sbin/clokeos-pkginstall", @[ path ], &out);
    if (rc == 0)
        message([NSString stringWithFormat:T(@"“%@” was installed.", @"„%@“ wurde installiert."), name], nil);
    else
        message([NSString stringWithFormat:T(@"“%@” could not be installed.", @"„%@“ ließ sich nicht installieren."), name], out);
    return rc == 0;
}

static BOOL openIPA(NSString *path)
{
    NSString *tool = @"/usr/libexec/clokeos-ipa", *name = path.lastPathComponent, *out = nil, *app = nil;
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:T(@"Install “%@”?", @"„%@“ installieren?"), name];
    a.informativeText = T(@"The iPhone or iPad app is added to your applications and then opened.",
                          @"Das iPhone- oder iPad-Programm kommt zu deinen Programmen und wird dann geöffnet.");
    [a addButtonWithTitle:T(@"Install", @"Installieren")];
    [a addButtonWithTitle:T(@"Cancel", @"Abbrechen")];
    if (ClokeRunAlert(a) != NSAlertFirstButtonReturn) return YES;
    int rc = run(tool, @[ @"install", path ], &out);
    for (NSString *l in [out componentsSeparatedByString:@"\n"])
        if ([l hasPrefix:@"Installed "]) app = [l substringFromIndex:10];
    if (rc || !app) {
        message([NSString stringWithFormat:T(@"“%@” could not be installed.", @"„%@“ ließ sich nicht installieren."), name],
                [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
        return NO;
    }
    return ClokeOpenMacApp(app, nil);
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
        } else if ([ext isEqualToString:@"dmg"]) {
            ok &= openDMG(f);
        } else if ([ext isEqualToString:@"pkg"] || [ext isEqualToString:@"mpkg"]) {
            ok &= openPKG(f);
        } else if ([ext isEqualToString:@"ipa"]) {
            ok &= openIPA(f);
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

// Mit Fenstern (.dmg, .pkg, .ipa): PDs runModal liefert Klicks erst innerhalb von -[NSApplication run], also dort arbeiten
@interface OpenDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSString *app;
@property (strong) NSArray *files;
@end
@implementation OpenDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    [NSApp activateIgnoringOtherApps:YES];
    exit(openFiles(self.app, self.files));
}
@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *app = nil;
        NSMutableArray *files = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "-a") && i + 1 < argc) {
                app = appByName(@(argv[++i]));
                if (!app) { fprintf(stderr, "open: no application named %s\n", argv[i]); return 1; }
            } else if (!strcmp(argv[i], "-b") && i + 1 < argc) {
                app = appForBundleID(@(argv[++i]));
                if (!app) { fprintf(stderr, "open: no application with bundle identifier %s\n", argv[i]); return 1; }
            } else if (argv[i][0] == '-') {
                fprintf(stderr, "usage: open [-a application] [-b bundle-id] [file ...]\n");
                return 1;
            } else {
                NSString *f = @(argv[i]);
                if (![f hasPrefix:@"/"]) f = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:f];
                f = f.stringByStandardizingPath;
                if (![[NSFileManager defaultManager] fileExistsAtPath:f]) {
                    fprintf(stderr, "The file %s does not exist.\n", f.fileSystemRepresentation);
                    return 1;
                }
                [files addObject:f];
            }
        }
        if (!app && !files.count) {
            fprintf(stderr, "usage: open [-a application] [-b bundle-id] [file ...]\n");
            return 1;
        }
        BOOL windows = NO;
        for (NSString *f in files)
            if ([@[ @"dmg", @"pkg", @"mpkg", @"ipa" ] containsObject:f.pathExtension.lowercaseString]) windows = YES;
        if (!windows) return openFiles(app, files);
        OpenDelegate *d = [OpenDelegate new];
        d.app = app;
        d.files = files;
        NSApp.delegate = d;
        ui();
        [NSApp run];
        return 0;
    }
}
