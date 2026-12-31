/* Globale Menüleiste für Darlings AppKit auf PureDarwin 26.5 (WS-Backend): das Hauptmenü steht wie bei macOS oben in
 * PDs Menüleiste (pd26/MenuBar), nicht im Fenster. Gegenstück zu clokemenu.m (X11/CloakServer).
 *
 * PDs Menüleiste spricht Distributed Objects (PDMenuServer/PDMenuClient, PDs Foundation). Darlings Foundation kann mit
 * PDs NSConnection nicht reden, deshalb startet das Programm /usr/libexec/clokemenubridge (pd26/macsys/clokemenubridge.m,
 * gegen PDs Foundation gebaut) und tauscht mit ihm JSON-Zeilen über zwei Pipes:
 *   an die Brücke:  {"windows":[id,…],"menu":{title,items:[{title,isSeparator,enabled,state,keyEquivalent,
 *                    keyEquivalentModifierMask,submenu}]}}   (Aufbau wie pdSerializeMenu in PDs NSApplication.m)
 *                   {"activate":id}                            (Fenster hat den Tastaturfokus)
 *   von der Brücke: {"path":[i,j,…],"window":id}               (Eintrag gewählt; Indizes im Menü wie gesendet)
 *                   {"refresh":1}                              (Menüleiste neu gestartet / fragt nach)
 *                   {"dock":1}                                 (Dock holt das Programm nach vorn)
 * Die Fenster-IDs sind die von libWindowServer (WSWindow -windowID), wie PDs AppKit sie als windowNumber meldet.
 *
 * Fenster bekommen keine Menüzeile (+[NSWindow hasMainMenuForStyleMask:] liefert NO), solange die Brücke läuft.
 * CLOKE_MENU_IM_FENSTER=1 lässt das Menü im Fenster. */
#import "WSDisplay.h"
#import "WSWindow.h"
#import <AppKit/NSApplication.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSMenuItem.h>
#import <AppKit/NSPanel.h>
#import <AppKit/NSWindow.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern char **environ;

#define BRIDGE "/usr/libexec/clokemenubridge"

@interface WSMenuBridge : NSObject
+ (void) readable: (NSNotification *) n;
+ (void) handleLine: (NSData *) line;
+ (void) activatePath: (NSDictionary *) msg;
@end

static int toBridge = -1;                 /* Schreibende zur Brücke */
static NSFileHandle *fromBridge;         /* Leseende (Darlings CoreFoundation hat kein CFFileDescriptor) */
static NSMutableData *inbuf;
static NSDictionary *lastMenu;            /* zuletzt gesendetes Menü (ohne Fensterliste) */
static NSMutableSet *sentWindows;         /* Fenster, für die das letzte Menü schon gilt */
static int lastActive;
static CFAbsoluteTime nextRun;            /* frühestens dann wieder: Logics Menü zu prüfen dauert länger als ein Tastendruck */
static BOOL retryPending;
static CFRunLoopTimerRef retryTimer;

static NSDictionary *serialize(NSMenu *menu) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSMenuItem *item in [menu itemArray]) {
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        [d setObject: [item title] ?: @"" forKey: @"title"];
        [d setObject: @([item isSeparatorItem]) forKey: @"isSeparator"];
        [d setObject: @([item isEnabled] && ![item isHidden]) forKey: @"enabled"];
        [d setObject: @([item state]) forKey: @"state"];
        [d setObject: [item keyEquivalent] ?: @"" forKey: @"keyEquivalent"];
        [d setObject: @([item keyEquivalentModifierMask]) forKey: @"keyEquivalentModifierMask"];
        if ([item submenu] != nil)
            [d setObject: serialize([item submenu]) forKey: @"submenu"];
        [items addObject: d];
    }
    return @{ @"title": [menu title] ?: @"", @"items": items };
}

static void sendLine(NSDictionary *msg) {
    if (toBridge < 0)
        return;
    NSData *d = [NSJSONSerialization dataWithJSONObject: msg options: 0 error: NULL];
    if (d == nil)
        return;
    NSMutableData *line = [NSMutableData dataWithData: d];
    [line appendBytes: "\n" length: 1];
    const char *p = [line bytes];
    size_t n = [line length];
    while (n > 0) {
        ssize_t w = write(toBridge, p, n);
        if (w <= 0) {   /* Brücke weg: Menü wieder im Fenster ist nicht mehr möglich, still weiter */
            close(toBridge);
            toBridge = -1;
            return;
        }
        p += w;
        n -= (size_t) w;
    }
}

static NSArray *appWindows(void) {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSWindow *w in [NSApp windows]) {
        id pw = [w platformWindow];
        if (![pw isKindOfClass: [WSWindow class]] || [w isKindOfClass: [NSPanel class]])
            continue;
        [ids addObject: @([(WSWindow *) pw windowID])];
    }
    return ids;
}

/* Programme prüfen ihre Einträge am Zustand des aktuellen Dokuments. macOS fragt erst, wenn jemand ein Menü öffnet, nie mitten im
 * Schließen eines Projekts (Logic liest dann schon freigegebene Daten). Öffnen oder schließen sich Fenster, wartet die Prüfung, bis
 * eine Weile Ruhe ist. */
static BOOL windowsSettled(CFAbsoluteTime now) {
    static NSUInteger seen;
    static CFAbsoluteTime since;
    NSUInteger sum = (NSUInteger) [NSApp keyWindow] * 31 + (NSUInteger) [NSApp modalWindow];
    for (NSWindow *w in [NSApp windows])
        if ([w isVisible]) sum = sum * 33 + (NSUInteger) w + ([w attachedSheet] != nil);
    if (sum != seen) { seen = sum; since = now; }
    return now - since >= 1;
}

static void update(BOOL force) {
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    nextRun = t0 + 0.2;
    NSMenu *main = [NSApp mainMenu];
    if (main == nil || toBridge < 0)
        return;
    if (windowsSettled(t0)) {
        /* Die Prüfung steht für das Öffnen der Menüs: Programme merken sich an diesen Mitteilungen, ob gerade eines offen ist, und erneuern nur
         * dann ihre Titel (Logic Pro: "Show Library" / "Hide Library") */
        [[NSNotificationCenter defaultCenter] postNotificationName: NSMenuDidBeginTrackingNotification object: main];
        [main update];
        [[NSNotificationCenter defaultCenter] postNotificationName: NSMenuDidEndTrackingNotification object: main];
    }
    else if (lastMenu != nil && !retryPending) {
        retryPending = YES;
        CFRunLoopTimerSetNextFireDate(retryTimer, t0 + 1.05);
    }
    /* Validierung (validateMenuItem: …), wie vor dem Öffnen eines Menüs */
    NSDictionary *menu = serialize(main);
    NSArray *ids = appWindows();
    BOOL changed = force || ![menu isEqualToDictionary: lastMenu ?: @{}];
    NSMutableArray *send = [NSMutableArray array];
    for (NSNumber *n in ids)
        if (changed || ![sentWindows containsObject: n])
            [send addObject: n];
    if ([send count]) {
        sendLine(@{ @"windows": send, @"menu": menu });
        if (changed) { [lastMenu release]; lastMenu = [menu retain]; }
        if (changed)
            [sentWindows removeAllObjects];
        [sentWindows addObjectsFromArray: send];
    }
    /* Fokus: das Fenster mit dem Tastaturfokus macht sein Menü zu dem der Leiste */
    NSWindow *key = [NSApp keyWindow];
    id pw = [key platformWindow];
    int active = [pw isKindOfClass: [WSWindow class]] && ![key isKindOfClass: [NSPanel class]] ? [(WSWindow *) pw windowID] : 0;
    if (active && (active != lastActive || force))
        sendLine(@{ @"activate": @(active) });
    lastActive = active;   /* ohne Fokus zurücksetzen: kommt dasselbe Fenster wieder nach vorn, muss die Leiste es erfahren */
    /* Ruhezeit nach dem Aufwand: höchstens ein Zwölftel der Zeit für das Menü (Logic: über tausend Einträge mit eigener Prüfung;
     * vorher lief der Hauptthread fast nur noch hier) */
    CFAbsoluteTime t1 = CFAbsoluteTimeGetCurrent();
    nextRun = t1 + MIN(MAX((t1 - t0) * 11, 0.2), 4);
}

static void observer(CFRunLoopObserverRef o, CFRunLoopActivity act, void *info) {
    @autoreleasepool {
        if (CFAbsoluteTimeGetCurrent() >= nextRun)
            update(NO);
        else if (!retryPending) {   /* letzte Änderung nicht liegen lassen */
            retryPending = YES;
            CFRunLoopTimerSetNextFireDate(retryTimer, nextRun + 0.01);
        }
    }
}

static void timerFired(CFRunLoopTimerRef t, void *info) {
    @autoreleasepool {
        retryPending = NO;
        update(NO);
    }
}

@implementation WSMenuBridge

static NSArray *modes(void) {
    return @[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode ];
}

+ (void) readable: (NSNotification *) n {
    NSData *d = [[n userInfo] objectForKey: NSFileHandleNotificationDataItem];
    if ([d length] == 0)
        return;   /* Brücke beendet */
    [inbuf appendData: d];
    for (;;) {
        const char *b = [inbuf bytes];
        const char *nl = memchr(b, '\n', [inbuf length]);
        if (nl == NULL)
            break;
        NSUInteger len = (NSUInteger) (nl - b);
        NSData *line = [inbuf subdataWithRange: NSMakeRange(0, len)];
        [inbuf replaceBytesInRange: NSMakeRange(0, len + 1) withBytes: NULL length: 0];
        [self handleLine: line];
    }
    [fromBridge readInBackgroundAndNotifyForModes: modes()];
}

+ (void) handleLine: (NSData *) line {
    NSDictionary *msg = [NSJSONSerialization JSONObjectWithData: line options: 0 error: NULL];
    if (![msg isKindOfClass: [NSDictionary class]])
        return;
    if ([msg objectForKey: @"path"]) {
        /* nicht im Rückruf der Pipe: öffnet die Aktion einen modalen Dialog, braucht dessen Run-Loop die Pipe wieder */
        [[NSRunLoop currentRunLoop] performSelector: @selector(activatePath:) target: self argument: msg order: 0
                                              modes: @[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode ]];
    } else if ([msg objectForKey: @"refresh"]) {
        [lastMenu release]; lastMenu = nil;
        lastActive = 0;
        update(YES);
    } else if ([msg objectForKey: @"dock"]) {
        [NSApp activateIgnoringOtherApps: YES];
        NSWindow *w = [NSApp mainWindow] ?: [NSApp keyWindow];
        if (w == nil)
            for (NSWindow *x in [NSApp windows])
                if ([x isVisible] || [x isMiniaturized]) { w = x; break; }
        if ([w isMiniaturized])
            [w deminiaturize: nil];
        [w makeKeyAndOrderFront: nil];
        /* ohne Fenster wie macOS' "reopen": Delegate fragen, sonst ein leeres Dokument */
        id d = [NSApp delegate];
        BOOL go = YES;
        if ([d respondsToSelector: @selector(applicationShouldHandleReopen:hasVisibleWindows:)])
            go = [d applicationShouldHandleReopen: NSApp hasVisibleWindows: w != nil];
        if (go && w == nil) {
            if ([d respondsToSelector: @selector(applicationShouldOpenUntitledFile:)]) go = [d applicationShouldOpenUntitledFile: NSApp];
            if (go && [d respondsToSelector: @selector(applicationOpenUntitledFile:)]) [d applicationOpenUntitledFile: NSApp];
            else if (go && [[[NSBundle mainBundle] infoDictionary] objectForKey: @"CFBundleDocumentTypes"])
                [[NSClassFromString(@"NSDocumentController") sharedDocumentController] newDocument: nil];
        }
        lastActive = 0;
        update(NO);
    }
}

+ (void) activatePath: (NSDictionary *) msg {
    NSMenu *menu = [NSApp mainMenu];
    NSMenuItem *item = nil;
    for (NSNumber *n in [msg objectForKey: @"path"]) {
        NSInteger i = [n integerValue];
        if (menu == nil || i < 0 || i >= [menu numberOfItems])
            return;
        item = [menu itemAtIndex: i];
        menu = [item submenu];
    }
    if (item == nil || [item submenu] != nil || [item isSeparatorItem])
        return;
    [[item menu] update];
    if (![item isEnabled] || [item action] == NULL)
        return;
    /* die Leiste hält den Fokus, solange sie offen ist: ohne Schlüsselfenster vom Fenster aus starten, für das das Menü galt */
    if ([item target] == nil && [NSApp keyWindow] == nil) {
        int wid = [[msg objectForKey: @"window"] intValue];
        for (NSWindow *w in [NSApp windows]) {
            id pw = [w platformWindow];
            if ([pw isKindOfClass: [WSWindow class]] && [(WSWindow *) pw windowID] == wid) {
                if ([[w firstResponder] tryToPerform: [item action] with: item])
                    goto done;
                break;
            }
        }
    }
    [NSApp sendAction: [item action] to: [item target] from: item];
done:
    nextRun = 0;   /* Haken und Sperren gleich neu melden */
}

@end

/* Fokus vom Compositor: auch wenn AppKit das Schlüsselfenster nicht wechselt (es bleibt beim Minimieren und Holen
 * dasselbe), muss die Leiste wieder auf dieses Programm umschalten */
static void (*origServerFocus)(id, SEL, BOOL);
static void focusChanged(id self, SEL _cmd, BOOL gained) {
    origServerFocus(self, _cmd, gained);
    if (gained) {
        lastActive = 0;
        nextRun = 0;
    }
}

static BOOL noMenuInWindow(id self, SEL _cmd, NSUInteger mask) {
    return NO;
}

static BOOL startBridge(void) {
    if (access(BRIDGE, X_OK) != 0)
        return NO;
    int up[2], down[2];   /* up: Programm -> Brücke, down: Brücke -> Programm */
    if (pipe(up) || pipe(down))
        return NO;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, up[0], 0);
    posix_spawn_file_actions_adddup2(&fa, down[1], 1);
    posix_spawn_file_actions_addclose(&fa, up[1]);
    posix_spawn_file_actions_addclose(&fa, down[0]);
    char pid[16];
    snprintf(pid, sizeof pid, "%d", (int) getpid());
    NSString *name = [[NSBundle mainBundle] objectForInfoDictionaryKey: @"CFBundleName"];
    if ([name length] == 0)
        name = [[NSProcessInfo processInfo] processName];
    char *const argv[] = { (char *) BRIDGE, pid, (char *) [name UTF8String], NULL };
    /* die Brücke läuft mit PDs Frameworks, nicht mit Darlings */
    NSMutableArray *envs = [NSMutableArray array];
    for (char **e = environ; *e; e++)
        if (strncmp(*e, "DYLD_", 5) != 0)
            [envs addObject: [NSString stringWithUTF8String: *e]];
    char **env = calloc([envs count] + 1, sizeof(char *));
    for (NSUInteger i = 0; i < [envs count]; i++)
        env[i] = (char *) [[envs objectAtIndex: i] UTF8String];
    pid_t child;
    int rc = posix_spawn(&child, BRIDGE, &fa, NULL, argv, env);
    free(env);
    posix_spawn_file_actions_destroy(&fa);
    close(up[0]);
    close(down[1]);
    if (rc != 0) {
        close(up[1]);
        close(down[0]);
        return NO;
    }
    fcntl(up[1], F_SETFD, FD_CLOEXEC);
    fcntl(down[0], F_SETFD, FD_CLOEXEC);
    signal(SIGPIPE, SIG_IGN);
    toBridge = up[1];
    fromBridge = [[NSFileHandle alloc] initWithFileDescriptor: down[0] closeOnDealloc: YES];
    [[NSNotificationCenter defaultCenter] addObserver: [WSMenuBridge class] selector: @selector(readable:)
                                                 name: NSFileHandleReadCompletionNotification object: fromBridge];
    [fromBridge readInBackgroundAndNotifyForModes: modes()];
    return YES;
}

@implementation WSDisplay (ClokeMenu)

+ (void) load {
    const char *env = getenv("CLOKE_MENU_IM_FENSTER");
    if (env != NULL && *env && strcmp(env, "0") != 0)
        return;
    inbuf = [[NSMutableData alloc] init];
    sentWindows = [[NSMutableSet alloc] init];
    if (!startBridge())
        return;   /* ohne Brücke bleibt das Menü im Fenster */

    Method m = class_getClassMethod([NSWindow class], @selector(hasMainMenuForStyleMask:));
    if (m != NULL)
        method_setImplementation(m, (IMP) noMenuInWindow);

    Method f = class_getInstanceMethod([WSWindow class], @selector(serverFocus:));
    if (f != NULL)
        origServerFocus = (void (*)(id, SEL, BOOL)) method_setImplementation(f, (IMP) focusChanged);

    CFRunLoopRef main = CFRunLoopGetMain();
    CFRunLoopObserverRef obs = CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, 0, observer, NULL);
    retryTimer = CFRunLoopTimerCreate(NULL, 1e12, 1e12, 0, 0, timerFired, NULL);
    CFRunLoopAddObserver(main, obs, kCFRunLoopCommonModes);
    CFRunLoopAddTimer(main, retryTimer, kCFRunLoopCommonModes);
    for (NSString *mode in @[ NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode ]) {
        CFRunLoopAddObserver(main, obs, (CFStringRef) mode);
        CFRunLoopAddTimer(main, retryTimer, (CFStringRef) mode);
    }
}

@end
