/*
 * main.m - MenuBar: the system menu bar, showing the menus of the app in front.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#include <dispatch/dispatch.h>
#include <pthread.h>
#import "CLRegion.h"
#include "cl_keyboards.h"
#include "clokespawn.h"
#import "CLGlass.h"
#import <AppKit/AppKit.h>
#import "PDMenuServer.h"
#import "MenuBarView.h"
#import "ControlCenter.h"
#import "InputMenu.h"
#import "SoundMenu.h"
#import "WiFiMenu.h"
#import "LevelHUD.h"
#import "EndSession.h"
#include <dlfcn.h>
#include <errno.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdint.h>
#if __has_include(<notify.h>)
#include <notify.h>
#include <libproc.h>
#else
// libSystem exports notify(3) but this sdk does not ship its header
#define NOTIFY_STATUS_OK 0
uint32_t notify_post(const char *name);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_register_file_descriptor(const char *name, int *notify_fd, int flags, int *out_token);
uint32_t notify_set_state(int token, uint64_t state64);
uint32_t notify_get_state(int token, uint64_t *state64);
uint32_t notify_cancel(int token);
#endif
#include <execinfo.h>
#include <errno.h>
#include <signal.h>
#include <stdlib.h>
#include <crt_externs.h>
#include <spawn.h>
#include <sys/ucontext.h>
#include <sys/wait.h>
#include <unistd.h>

@interface NSMenu (PDCancelTracking)
+ (void)_pdCancelTracking;
@end

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

// the server keeps each client's published menu and shows the one whose window has focus
@interface MenuBarServer : NSObject <PDMenuServer, MenuBarViewDelegate, NSApplicationDelegate> {
    NSConnection *_connection;
    NSMutableDictionary *_menus;
    NSMutableDictionary *_windows;
    NSString *_active;
    NSNumber *_activeWindow;
    NSWindow *_window;
    MenuBarView *_view;
    NSTimer *_follow;
    NSMutableDictionary *_ends;     // Programm -> meldet sein Ende
    // ClokeOS NT-Modus: Menüleiste am aktiven Fenster statt oben
    NSWindow *_ntWindow;
    MenuBarView *_ntView;
    BOOL _nt;
    NSRect _lastFrame;
}
@end

#define SCREENSHOT @"/Applications/Utilities/Screenshot"

// das Bildschirmfoto-Programm ohne seine Leiste: es fotografiert gleich und beendet sich
static void photographScreen(void)
{
    char *argv[] = { "/Applications/Utilities/Screenshot.app/Contents/MacOS/Screenshot", "-screen", NULL };
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attr;
    pid_t pid;

    ClokeSpawnFiles(&files);
    ClokeSpawnAttr(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (posix_spawn(&pid, argv[0], &files, &attr, argv, *_NSGetEnviron()) == 0)
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ waitpid(pid, NULL, 0); });
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attr);
}

@implementation MenuBarServer

// spans the top of the main screen, retried until the compositor has reported its size
- (void)placeBar:(NSTimer *)timer
{
    NSRect screen = [[NSScreen mainScreen] frame];

    if (NSWidth(screen) < 100) {
        [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(placeBar:) userInfo:nil repeats:NO];
        return;
    }
    NSLog(@"MenuBar: screen %@", NSStringFromRect(screen));
    [_window setFrame:NSMakeRect(NSMinX(screen), NSMaxY(screen) - MenuBarHeight, NSWidth(screen), MenuBarHeight) display:YES];
    if (!_nt) [_window orderFront:nil];
    // ClokeOS: keine Unschärfe unter der Leiste, nur der Schleier (wie CloakServer)
}

// das Glas im Compositor richtet sich nach Hell oder Dunkel
- (void)themeChanged:(NSNotification *)n
{
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CLPushWindowStyle();
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect frame = NSMakeRect(0, 0, 1024, MenuBarHeight);

    // the compositor starts with rounded, shadowed windows, a login applies the saved choice
    CLPushWindowStyle();
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                            name:@"AppleInterfaceThemeChangedNotification" object:nil];

    // a display mode change moves the screen edges
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(placeBar:)
                                                 name:NSApplicationDidChangeScreenParametersNotification object:nil];
    _menus = [[NSMutableDictionary alloc] init];
    _windows = [[NSMutableDictionary alloc] init];

    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSBorderlessWindowMask
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    [_window setLevel:NSMainMenuWindowLevel];
    // translucent over a blurred desktop, as in the demo
    [_window setOpaque:NO];
    [_window setBackgroundColor:[NSColor clearColor]];
    _view = [[MenuBarView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), MenuBarHeight)];
    [_view setDelegate:self];
    [_view setAutoresizingMask:NSViewWidthSizable];
    [_window setContentView:_view];
    [self placeBar:nil];

    _connection = [[NSConnection alloc] init];
    [_connection setRootObject:self];
    if (![_connection registerName:PDMenuServerName])
        NSLog(@"MenuBar: could not register %@", PDMenuServerName);
    else {
        NSLog(@"MenuBar: serving %@", PDMenuServerName);
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:PDMenuServerStartedNotification
                                                                       object:nil userInfo:nil deliverImmediately:YES];
    }

    [_view tick:nil];   // stellt sich von da an selbst
    // was die Leiste startet (Einstellungen, Bildschirmfoto), sind ihre Kinder: wie im Dock abholen, nicht SIG_IGN
    static dispatch_source_t ended;
    ended = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGCHLD, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(ended, ^{
        while (waitpid(-1, NULL, WNOHANG) > 0)
            ;
    });
    dispatch_resume(ended);
    // der Bildschirm ist wieder an (cloke-powerd): die Uhr stand so lange
    int powerNotify;
    notify_register_dispatch("org.clokeos.powerstate", &powerNotify, dispatch_get_main_queue(), ^(int t) {
        uint64_t s = 1;

        if (notify_get_state(t, &s) == NOTIFY_STATUS_OK && s == 0) {
            [_view tick:nil];
            [_view setNeedsDisplay:YES];
        }
    });

    [LevelHUD start];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(desktopClicked:)
                                                            name:@"com.clokeos.desktop.clicked" object:nil];
    // ClokeOS: andere Programme (Tastenkürzel, Dock) öffnen das Kontrollzentrum über eine verteilte Mitteilung;
    // CLOKEOS_CC_OPEN=1 öffnet es gleich nach dem Start (Test in der VM ohne genaue Maus)
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(toggleControlCenter:)
                                                            name:@"com.clokeos.ControlCenter.toggle" object:nil];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(modeChanged:)
                                                            name:@"com.clokeos.InterfaceModeChanged" object:nil];
    // der Compositor postet bei jeder Bewegung des fokussierten Fensters; der Takt fängt verpasste Meldungen
    int geometryNotify;
    notify_register_dispatch("com.clokeos.focus.geometry", &geometryNotify, dispatch_get_main_queue(), ^(int t) {
        [self followWindow:nil];
    });
    // Cmd+Leertaste (am PC Windows+Leertaste): der Compositor nimmt die Taste an und meldet sie hierher
    int lookoutNotify;
    notify_register_dispatch("org.puredarwin.lookout.toggle", &lookoutNotify, dispatch_get_main_queue(), ^(int t) {
        [_view toggleLookout];
    });
    int inputNotify;
    notify_register_dispatch(CL_KEYBOARD_NEXT, &inputNotify, dispatch_get_main_queue(), ^(int t) {
        CLKeyboardNext();
    });
    // Umschalt+Cmd+3 fotografiert den ganzen Bildschirm, 4 und 5 öffnen das Bildschirmfoto-Programm
    int shotNotify, wholeNotify;
    notify_register_dispatch("org.clokeos.screenshot", &shotNotify, dispatch_get_main_queue(), ^(int t) {
        [[NSWorkspace sharedWorkspace] launchApplication:SCREENSHOT ".app"];
    });
    notify_register_dispatch("org.clokeos.screenshot.screen", &wholeNotify, dispatch_get_main_queue(), ^(int t) {
        photographScreen();
    });
    // die Sitzung lebt so lange wie die Leiste, darum öffnet sie die Anmeldeobjekte genau einmal
    __weak typeof(self) me = self;
    [EndSession shared].programs = ^NSArray *{ return [me runningPrograms]; };
    [[EndSession shared] listen];
    [self performSelector:@selector(openLoginItems) withObject:nil afterDelay:3];
    if (ntModeWanted())
        [self modeChanged:nil];
    if (getenv("CLOKEOS_CC_OPEN"))
        [self performSelector:@selector(toggleControlCenter:) withObject:nil afterDelay:2];
}

// wer Menüs hat, wird vor dem Ende der Sitzung gebeten zu gehen; Fundus bleibt wie der Finder bis zuletzt
- (NSArray *)runningPrograms
{
    NSString *prefix = [PDMenuClientNameFormat stringByReplacingOccurrencesOfString:@"%d" withString:@""];
    NSMutableArray *out = [NSMutableArray array];

    for (NSString *client in [_menus allKeys]) {
        pid_t pid = [client hasPrefix:prefix] ? (pid_t)[[client substringFromIndex:[prefix length]] intValue] : 0;
        char path[PROC_PIDPATHINFO_MAXSIZE];
        NSString *exe, *app, *title;

        if (pid <= 0 || pid == getpid() || proc_pidpath(pid, path, sizeof(path)) <= 0)
            continue;
        exe = [NSString stringWithUTF8String:path];
        app = [[[exe stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        if ([[app lastPathComponent] isEqualToString:@"Fundus.app"])
            continue;
        title = [[[_menus[client] objectForKey:@"items"] firstObject] objectForKey:@"title"];
        [out addObject:@{ @"pid": @(pid), @"name": [title length] > 0 ? title : [exe lastPathComponent],
                          @"linux": @([exe rangeOfString:@"/tux"].location != NSNotFound ||
                                      access([[app stringByAppendingString:@"/Contents/Resources/tux-command"] fileSystemRepresentation], F_OK) == 0) }];
    }
    return out;
}

// Einstellungen > Allgemein > Anmeldeobjekte
- (void)openLoginItems
{
    NSArray *items = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Items"), CFSTR("org.clokeos.loginitems")));

    if (![items isKindOfClass:[NSArray class]])
        return;
    for (NSString *path in items)
        if ([path isKindOfClass:[NSString class]] && access([path fileSystemRepresentation], F_OK) == 0)
            [[NSWorkspace sharedWorkspace] launchApplication:path];
}

// ein Klick auf den Schreibtisch schließt, was aus der Leiste offen ist (Dock/main.m)
- (void)desktopClicked:(id)unused
{
    [[ControlCenter shared] close];
    [[SoundMenu shared] close];
    [[WiFiMenu shared] close];
    [[InputMenu shared] close];
    [_view closeLookout];
}

- (void)toggleControlCenter:(id)unused
{
    [[ControlCenter shared] toggle];
}

// an app that exits without a word, killed or crashed, takes its menus with it
// ClokeOS: der Kernel meldet das Ende, statt alle drei Sekunden nachzusehen; so gelten auch Zombies nicht mehr als lebendig
- (void)watchClient:(NSString *)client
{
    NSString *prefix = [PDMenuClientNameFormat stringByReplacingOccurrencesOfString:@"%d" withString:@""];
    pid_t pid = [client hasPrefix:prefix] ? (pid_t)[[client substringFromIndex:[prefix length]] intValue] : 0;
    dispatch_source_t end;

    if (pid <= 0 || _ends[client] != nil)
        return;
    end = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    if (end == nil)
        return;
    if (_ends == nil)
        _ends = [[NSMutableDictionary alloc] init];
    _ends[client] = end;
    dispatch_source_set_event_handler(end, ^{ [self dropClient:client]; });
    dispatch_resume(end);
    // schon vorbei, bevor jemand hinsah
    if (kill(pid, 0) != 0 && errno == ESRCH)
        dispatch_async(dispatch_get_main_queue(), ^{ [self dropClient:client]; });
}

- (void)dropClient:(NSString *)client
{
    if (_ends[client] != nil)
        dispatch_source_cancel(_ends[client]);
    [_ends removeObjectForKey:client];
    [_menus removeObjectForKey:client];
    [_windows removeObjectsForKeys:[_windows allKeysForObject:client]];
    if ([_active isEqualToString:client]) {
        _active = nil;
        _activeWindow = nil;
        [self showActive];
    }
}

- (void)showActive
{
    [_view setMenuData:_active ? [_menus objectForKey:_active] : nil];
    [_ntView setMenuData:_active ? [_menus objectForKey:_active] : nil];
    [self followWindow:nil];
}

static BOOL ntFrameSource(void);

// NT-Modus aus den globalen Einstellungen: ClokeInterfaceMode = "NT"
static BOOL ntModeWanted(void)
{
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("ClokeInterfaceMode"), kCFPreferencesAnyApplication);
    BOOL nt = v && CFGetTypeID(v) == CFStringGetTypeID() && CFStringCompare(v, CFSTR("NT"), kCFCompareCaseInsensitive) == kCFCompareEqualTo;
    if (v) CFRelease(v);
    return nt || getenv("CLOKEOS_NT") != NULL;
}

- (void)modeChanged:(id)unused
{
    _nt = ntModeWanted() && ntFrameSource();
    if (ntModeWanted() && !ntFrameSource())
        NSLog(@"MenuBar: NT-Modus gewünscht, aber der Compositor meldet keine Fensterpositionen: Leiste bleibt oben");
    NSLog(@"MenuBar: %@", _nt ? @"NT-Modus, Menüs am Fenster" : @"Leiste oben");
    [_follow invalidate];
    _follow = _nt ? [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(followWindow:) userInfo:nil repeats:YES] : nil;
    if (_nt) {
        [_window orderOut:nil];
        if (!_ntWindow) {
            _ntWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 28) styleMask:NSBorderlessWindowMask
                                                      backing:NSBackingStoreBuffered defer:NO];
            [_ntWindow setLevel:NSFloatingWindowLevel];
            // der Compositor erkennt die Leiste am Titel und gibt ihr keinen Fokus (pdwm no_focus)
            [_ntWindow setTitle:@"com.clokeos.ntstrip"];
            [_ntWindow setOpaque:NO];
            [_ntWindow setBackgroundColor:[NSColor clearColor]];
            _ntView = [[MenuBarView alloc] initWithFrame:NSMakeRect(0, 0, 400, 28)];
            [_ntView setNTStrip:YES];
            [_ntView setDelegate:self];
            [_ntView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
            [_ntWindow setContentView:_ntView];
        }
        [_ntView setMenuData:_active ? [_menus objectForKey:_active] : nil];
        [self followWindow:nil];
    } else {
        [_ntWindow orderOut:nil];
        [self placeBar:nil];
    }
}

// der Rahmen des aktiven Fensters, vom Compositor gemeldet (ClokeOS' pdwm, notify(3)):
// com.clokeos.focus.geometry = x, y, Breite, Höhe zu je 16 Bit (oben links), com.clokeos.focus.pid = Prozess.
// Nicht beim Programm über Distributed Objects erfragen: -windowWithWindowNumber: und -frame über DO warfen
// im Programm eine nicht abgefangene NSException (Fundus und Terminal stürzten ab).
static int focusGeometryToken = -1, focusPidToken = -1;

static BOOL ntFrameSource(void)
{
    if (focusGeometryToken < 0 && notify_register_check("com.clokeos.focus.geometry", &focusGeometryToken) != NOTIFY_STATUS_OK)
        focusGeometryToken = -1;
    if (focusPidToken < 0 && notify_register_check("com.clokeos.focus.pid", &focusPidToken) != NOTIFY_STATUS_OK)
        focusPidToken = -1;
    // nur ClokeOS' Compositor setzt com.clokeos.compositor; PDs eigener meldet nichts, dann bleibt die Leiste oben
    static int compositorToken = -1;
    uint64_t ours = 0;
    if (compositorToken < 0 && notify_register_check("com.clokeos.compositor", &compositorToken) != NOTIFY_STATUS_OK)
        compositorToken = -1;
    if (compositorToken >= 0) notify_get_state(compositorToken, &ours);
    return focusGeometryToken >= 0 && focusPidToken >= 0 && ours != 0;
}

- (NSRect)activeWindowFrame
{
    uint64_t g = 0, pid = 0;
    if (!ntFrameSource() || _active == nil) return NSZeroRect;
    notify_get_state(focusGeometryToken, &g);
    notify_get_state(focusPidToken, &pid);
    // nur wenn das fokussierte Fenster dem Programm gehört, dessen Menüs die Leiste hat (Name endet auf die PID)
    NSString *prefix = [PDMenuClientNameFormat stringByReplacingOccurrencesOfString:@"%d" withString:@""];
    pid_t client = [_active hasPrefix:prefix] ? (pid_t)[[_active substringFromIndex:[prefix length]] intValue] : 0;
    static uint64_t loggedG, loggedPid;
    if ((g != loggedG || pid != loggedPid) && getenv("CLOKEOS_NT_DEBUG")) {
        loggedG = g, loggedPid = pid;
        NSLog(@"MenuBar: NT Fokus pid %llu (Leiste: %@), Fenster %d,%d %ux%u", pid, _active, (int16_t)(g >> 48), (int16_t)(g >> 32),
              (unsigned)(uint16_t)(g >> 16), (unsigned)(uint16_t)g);
    }
    if ((pid_t)pid == getpid()) return _lastFrame;   // die eigene Leiste hat den Fokus: Stelle halten
    // PDs libwayland liefert keine Client-Credentials (pid 0): dann gilt das Programm, dem die Leiste gehört
    if (client == 0 || (pid != 0 && (pid_t)pid != client)) return NSZeroRect;
    CGFloat x = (int16_t)(g >> 48), y = (int16_t)(g >> 32), w = (uint16_t)(g >> 16), h = (uint16_t)g;
    // ein eigenes Fenster (Kontrollzentrum, Suche, Über-Fenster) hat den Fokus: Stelle halten
    NSRect screenFrame = [[NSScreen mainScreen] frame];
    for (NSWindow *win in [NSApp windows]) {
        NSRect wf = [win frame];
        if ([win isVisible] && win != _ntWindow && (int)NSMinX(wf) == (int)x && (int)(NSMaxY(screenFrame) - NSMaxY(wf)) == (int)y &&
            (int)NSWidth(wf) == (int)w)
            return _lastFrame;
    }
    // hat doch die eigene Leiste den Fokus (ohne pid nicht zu unterscheiden), wäre das ihre eigene Lage: Stelle halten
    if ([_ntWindow isVisible] && h == NSHeight([_ntWindow frame]) && w == NSWidth([_ntWindow frame]) && x == NSMinX([_ntWindow frame]))
        return _lastFrame;
    NSRect screen = [[NSScreen mainScreen] frame];
    _lastFrame = NSMakeRect(x, NSMaxY(screen) - y - h, w, h);
    return _lastFrame;
}

// die Leiste sitzt direkt über dem Fenster und folgt ihm (alle 0,2 s), ohne Programmmenüs bleibt sie weg
- (void)followWindow:(NSTimer *)t
{
    if (!_nt) return;
    NSRect f = [self activeWindowFrame];
    NSUInteger items = [[[_menus objectForKey:_active] objectForKey:@"items"] count];
    if (NSIsEmptyRect(f) || items < 2) { [_ntWindow orderOut:nil]; return; }
    // in der Titelleiste (32 hoch): ab 76 Punkten (hinter der Ampel), rechts 10 frei für die runde Ecke, unten die Trennlinie frei
    if (NSWidth(f) < 200 || NSHeight(f) < 40) { [_ntWindow orderOut:nil]; return; }
    NSRect want = NSMakeRect(NSMinX(f) + 76, NSMaxY(f) - 31, NSWidth(f) - 86, 30);
    if (!NSEqualRects([_ntWindow frame], want) || ![_ntWindow isVisible]) {
        [_ntWindow setFrame:want display:YES];
        [_ntWindow orderFront:nil];
    }
}

// distributed objects calls arrive on the connection's queue, the bar draws on the main thread,
// so the menus change there. Swapping them mid-draw indexed a shorter array (CFArray HALT)
- (oneway void)updateMenuForWindow:(bycopy NSNumber *)windowId
                          menuData:(bycopy NSDictionary *)menuData
                        clientName:(bycopy NSString *)clientName
{
    // the connection delivers on its own thread, the menus and the bar belong to the main one
    if (!pthread_main_np()) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateMenuForWindow:windowId menuData:menuData clientName:clientName]; });
        return;
    }
    if (clientName == nil || menuData == nil)
        return;
    NSLog(@"MenuBar: %@ published %lu menus", clientName, (unsigned long)[[menuData objectForKey:@"items"] count]);
    [_menus setObject:menuData forKey:clientName];
    [self watchClient:clientName];
    [_windows setObject:clientName forKey:windowId];

    // the first app to publish owns the bar until something takes focus
    if (_active == nil) {
        _active = [clientName copy];
        _activeWindow = windowId;
    }
    if ([_active isEqualToString:clientName])
        [self showActive];
}

- (oneway void)activateClient:(bycopy NSString *)clientName forWindow:(bycopy NSNumber *)windowId
{
    if (!pthread_main_np()) {
        // the open menu's tracking loop polls this flag, so it closes without waiting for the main queue
        [NSMenu _pdCancelTracking];
        dispatch_async(dispatch_get_main_queue(), ^{ [self activateClient:clientName forWindow:windowId]; });
        return;
    }
    // a click in another app's window ends any open menu, as on macOS
    [NSMenu _pdCancelTracking];
    if (clientName != nil && [_active isEqualToString:clientName]) {
        _activeWindow = windowId;   // ClokeOS: anderes Fenster desselben Programms (NT-Modus folgt ihm)
        [self followWindow:nil];
        return;
    }
    if (clientName == nil)
        return;
    _active = [clientName copy];
    _activeWindow = windowId;
    [self showActive];
}

// the clicked item is sent back to its app, which runs the action itself
- (void)menuBarView:(MenuBarView *)view pickedPath:(NSArray *)path
{
    id client;

    if (_active == nil)
        return;
    NS_DURING
        client = [NSConnection rootProxyForConnectionWithRegisteredName:_active host:nil];
        [client setProtocolForProxy:@protocol(PDMenuClient)];
        [(id<PDMenuClient>)client activateMenuItemAtPath:path forWindow:_activeWindow];
    NS_HANDLER
        // the app has gone, so drop its menus
        [_menus removeObjectForKey:_active];
        _active = nil;
        [self showActive];
    NS_ENDHANDLER
}

@end

// a crash prints where it happened, the kernel alone only reports the signal
static void crashed(int sig, siginfo_t *info, void *context)
{
    void *frames[48];
    int count = backtrace(frames, 48);

    ucontext_t *uc = context;
    // glibc keeps the registers in an array, Darwin in the thread state
#if defined(__linux__)
    void *pc = (void *)uc->uc_mcontext.gregs[REG_RIP];
#elif defined(__x86_64__)
    void *pc = (void *)uc->uc_mcontext->__ss.__rip;
#else
    // arm64 names them pc and fp
    void *pc = (void *)uc->uc_mcontext->__ss.__pc;
#endif
    Dl_info at;

    fprintf(stderr, "MenuBar: signal %d at %p\n", sig, info->si_addr);
    // the faulting instruction first, the backtrace below may not survive a corrupted stack
    if (dladdr(pc, &at) && at.dli_sname != NULL)
        fprintf(stderr, "  pc %s + %ld (%s)\n", at.dli_sname, (long)((char *)pc - (char *)at.dli_saddr), at.dli_fname);
    else
        fprintf(stderr, "  pc %p\n", pc);
    // callers from the saved frame pointers
#if defined(__linux__)
    void **fp = (void **)uc->uc_mcontext.gregs[REG_RBP];
#elif defined(__x86_64__)
    void **fp = (void **)uc->uc_mcontext->__ss.__rbp;
#else
    void **fp = (void **)uc->uc_mcontext->__ss.__fp;
#endif

    for (int i = 0; i < 16 && fp != NULL && ((uintptr_t)fp & 7) == 0; i++) {
        void *ret = fp[1];

        if (dladdr(ret, &at) && at.dli_sname != NULL)
            fprintf(stderr, "  fp%-2d %s + %ld\n", i, at.dli_sname, (long)((char *)ret - (char *)at.dli_saddr));
        else
            fprintf(stderr, "  fp%-2d %p\n", i, ret);
        if ((void **)fp[0] <= fp)
            break;
        fp = (void **)fp[0];
    }
    fflush(stderr);
    for (int i = 0; i < count; i++) {
        Dl_info where;

        if (dladdr(frames[i], &where) && where.dli_sname != NULL)
            fprintf(stderr, "  %2d %s + %ld (%s)\n", i, where.dli_sname, (long)((char *)frames[i] - (char *)where.dli_saddr),
                    where.dli_fname ? where.dli_fname : "?");
        else
            fprintf(stderr, "  %2d %p\n", i, frames[i]);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

int main(int argc, const char *argv[])
{
    struct sigaction action = { 0 };
    // its own stack, so a stack overflow can still be reported
    stack_t altstack = { .ss_sp = malloc(1 << 16), .ss_size = 1 << 16 };

    sigaltstack(&altstack, NULL);
    action.sa_sigaction = crashed;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &action, NULL);
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGABRT, &action, NULL);
    // CF's HALT and __builtin_trap raise SIGILL, they were the crashes that went unreported
    sigaction(SIGILL, &action, NULL);
    sigaction(SIGTRAP, &action, NULL);
    sigaction(SIGFPE, &action, NULL);
    @autoreleasepool {
        [NSApplication sharedApplication];
        CLQuietAgent();
        // NSApp hält seinen Delegaten nur schwach: der Server lebt so lange wie main
        MenuBarServer *server = [[MenuBarServer alloc] init];
        [NSApp setDelegate:server];
        [NSApp run];
    }
    return 0;
}
