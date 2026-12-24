// tux-menubar: Linux-Programme in der ClokeOS-Menüleiste (Mac-Seite; tux-session startet es einmal je Anmeldung).
// Menüs und Fokus der GTK-Programme kommen von tux-appmenu, das hier als Kind unter tux läuft (Zeilenformat siehe dort). Für die Leiste
// (PDMenuServer, Distributed Objects) ist jedes Programm ein eigener Client mit seiner Prozessnummer im Namen; endet es, räumt sie auf.
// Linux-Programme ohne Menü (Firefox, xterm) bekommen beim Fokus wenigstens ihren Namen mit "Beenden", sonst bliebe das Menü des vorigen
// Programms stehen. Welches Programm vorn ist, meldet der Compositor (com.clokeos.focus.pid), der auch das Beenden übernimmt:
// com.clokeos.app.close schließt die Fenster des Programms wie der rote Knopf, es kann also nach dem Sichern fragen.
//   tux-menubar <linux-wurzel>        TUX_MENUBAR_TRACE=1 zeigt, was ankommt
#import <Foundation/Foundation.h>
#import "PDMenuServer.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <notify.h>
#include <signal.h>
#include <spawn.h>
#include <sys/file.h>
#include <unistd.h>

extern char **environ;
static BOOL trace;
static int toLinux = -1;

@interface LinuxApp : NSObject <PDMenuClient> {
@public
    pid_t _pid;
    NSString *_client, *_title;
    NSConnection *_connection;
    NSMutableDictionary *_menus;     // fenster -> Menübaum für die Leiste; 0 = nur der Programmname
    NSMutableDictionary *_numbers;   // fenster -> pfad ("1.0.3") -> nummer
    NSNumber *_front;
}
@end

static NSMutableDictionary *apps;   // pid -> LinuxApp

static id<PDMenuServer> server(void)
{
    @try {
        id s = [NSConnection rootProxyForConnectionWithRegisteredName:PDMenuServerName host:nil];
        [s setProtocolForProxy:@protocol(PDMenuServer)];
        return s;
    } @catch (NSException *e) {
        return nil;
    }
}

static BOOL german(void)
{
    NSArray *l = [[NSUserDefaults standardUserDefaults] objectForKey:@"AppleLanguages"];
    const char *env = getenv("LANG");
    return [l count] ? [[l objectAtIndex:0] hasPrefix:@"de"] : env && !strncmp(env, "de", 2);
}

// "Ctrl+Shift+n" mit GDK-Tastennamen -> Taste und Umschaltmaske; Strg wird ⌘, denn ⌘ kommt in Linux-Fenstern als Strg an
static NSString *parseKey(NSString *key, NSUInteger *mask)
{
    static NSDictionary *named;
    NSUInteger m = 0;
    *mask = 0;
    if ([key length] == 0) return @"";
    if (!named) named = @{ @"Return": @"\r", @"KP_Enter": @"\003", @"BackSpace": @"\b", @"Delete": @"\uF728", @"Escape": @"\033", @"Tab": @"\t", @"space": @" ",
        @"Up": @"\uF700", @"Down": @"\uF701", @"Left": @"\uF702", @"Right": @"\uF703", @"Home": @"\uF729", @"End": @"\uF72B", @"Page_Up": @"\uF72C",
        @"Page_Down": @"\uF72D", @"plus": @"+", @"minus": @"-", @"equal": @"=", @"comma": @",", @"period": @".", @"slash": @"/", @"backslash": @"\\",
        @"question": @"?", @"KP_Add": @"+", @"KP_Subtract": @"-", @"KP_0": @"0" };
    for (;;) {
        if ([key hasPrefix:@"Ctrl+"]) m |= 1 << 20, key = [key substringFromIndex:5];
        else if ([key hasPrefix:@"Shift+"]) m |= 1 << 17, key = [key substringFromIndex:6];
        else if ([key hasPrefix:@"Alt+"]) m |= 1 << 19, key = [key substringFromIndex:4];
        else if ([key hasPrefix:@"Super+"]) return @"";
        else break;
    }
    NSString *k = [named objectForKey:key];
    if (!k && [key length] == 1) k = [key lowercaseString];
    if (!k && [key hasPrefix:@"F"] && [key intValue] == 0) {
        int n = [[key substringFromIndex:1] intValue];
        if (n >= 1 && n <= 24) k = [NSString stringWithFormat:@"%C", (unichar)(0xF704 + n - 1)];
    }
    if (k) *mask = m;
    return k ?: @"";
}

@implementation LinuxApp

- (void)publish:(NSNumber *)window
{
    NSDictionary *menu = [_menus objectForKey:window];
    if (!menu) return;
    @try { [server() updateMenuForWindow:window menuData:menu clientName:_client]; } @catch (NSException *e) {}
}

- (void)activate
{
    if (trace) NSLog(@"tux-menubar: vorn %d (%@), Fenster %@", _pid, _title, _front);
    @try { [server() activateClient:_client forWindow:_front]; } @catch (NSException *e) {}
}

// das erste Menü trägt den Namen des Programms, wie auf dem Mac
- (NSMutableArray *)barWithNumbers:(NSMutableDictionary *)numbers
{
    NSString *quit = german() ? [_title stringByAppendingString:@" beenden"] : [@"Quit " stringByAppendingString:_title];
    [numbers setObject:@(-1) forKey:@"0.0"];
    return [NSMutableArray arrayWithObject:@{ @"title": _title, @"enabled": @YES, @"submenu": @{ @"title": _title, @"items": @[
        @{ @"title": quit, @"enabled": @YES, @"keyEquivalent": @"", @"keyEquivalentModifierMask": @0 } ] } }];
}

- (void)setText:(NSString *)text window:(NSNumber *)window
{
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    NSMutableArray *top = [self barWithNumbers:numbers];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:top], *path = [NSMutableArray array];

    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@"\t"];
        if ([f count] < 6) continue;
        NSUInteger depth = (NSUInteger)[[f objectAtIndex:0] integerValue], mask;
        NSString *kind = [f objectAtIndex:1], *flags = [f objectAtIndex:3], *label = [f objectAtIndex:4];
        while ([stack count] > depth + 1) { [stack removeLastObject]; [path removeLastObject]; }
        if ([stack count] < depth + 1) continue;
        NSMutableArray *items = [stack lastObject];
        if ([kind isEqualToString:@"s"]) {
            if (depth > 0) [items addObject:@{ @"title": @"", @"isSeparator": @YES }];
            continue;
        }
        NSString *index = [NSString stringWithFormat:@"%lu", (unsigned long)[items count]];
        NSString *key = parseKey([f objectAtIndex:5], &mask);
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:@{ @"title": label,
            @"enabled": @([flags rangeOfString:@"d"].location == NSNotFound), @"state": @([flags rangeOfString:@"c"].location != NSNotFound ? 1 : 0),
            @"keyEquivalent": key, @"keyEquivalentModifierMask": @(mask) }];
        [items addObject:item];
        if ([kind isEqualToString:@"m"]) {
            NSMutableArray *sub = [NSMutableArray array];
            [item setObject:@{ @"title": label, @"items": sub } forKey:@"submenu"];
            [stack addObject:sub];
            [path addObject:index];
        } else {
            [numbers setObject:@([[f objectAtIndex:2] integerValue]) forKey:[[path arrayByAddingObject:index] componentsJoinedByString:@"."]];
        }
    }
    [_numbers setObject:numbers forKey:window];
    [_menus setObject:@{ @"title": _title, @"items": top } forKey:window];
}

- (oneway void)activateMenuItemAtPath:(NSArray *)indexPath forWindow:(NSNumber *)windowId
{
    // die Leiste kennt je Programm nur ein Menü und nennt manchmal noch das Fenster von vorher
    NSNumber *window = _front ?: windowId;
    NSNumber *number = [[_numbers objectForKey:window] objectForKey:[indexPath componentsJoinedByString:@"."]];
    if (trace) NSLog(@"tux-menubar: %@ Fenster %@ Eintrag %@ -> %@", _title, window, [indexPath componentsJoinedByString:@"."], number);
    if (number == nil) return;
    if ([number integerValue] < 0) {
        int token;
        if (notify_register_check("com.clokeos.app.close", &token) != NOTIFY_STATUS_OK) return;
        notify_set_state(token, (uint64_t)_pid);
        notify_post("com.clokeos.app.close");
        notify_cancel(token);
    } else {
        dprintf(toLinux, "C %d %lld %ld\n", _pid, [window longLongValue], (long)[number integerValue]);
    }
}

- (oneway void)requestMenuUpdateForWindow:(NSNumber *)windowId { [self publish:_front ?: windowId]; }
- (bycopy id)validateMenuStateForWindow:(NSNumber *)windowId { return [_menus objectForKey:_front ?: windowId]; }
- (oneway void)activateApplicationFromDock {}   // macht der Compositor (org.puredarwin.appkit.reopen)

@end

// Bündel des Linux-Programms, in dem der Prozess läuft (tux-app legt sie an), sonst nil
static NSString *linuxBundle(pid_t pid)
{
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (pid <= 0 || proc_pidpath(pid, path, sizeof path) <= 0) return nil;
    char *end = strstr(path, ".app/Contents/MacOS/");
    if (!end) return nil;
    end[4] = 0;
    NSString *bundle = [NSString stringWithUTF8String:path];
    return access([[bundle stringByAppendingString:@"/Contents/Resources/tux-command"] fileSystemRepresentation], F_OK) == 0 ? bundle : nil;
}

static LinuxApp *appFor(pid_t pid)
{
    LinuxApp *a = [apps objectForKey:@(pid)];
    if (a) return a;
    a = [LinuxApp new];
    a->_pid = pid;
    NSString *bundle = linuxBundle(pid);
    a->_title = [[NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingString:@"/Contents/Info.plist"]] objectForKey:@"CFBundleName"]
        ?: [[bundle lastPathComponent] stringByDeletingPathExtension] ?: @"Linux";
    a->_client = [NSString stringWithFormat:PDMenuClientNameFormat, pid];
    a->_menus = [NSMutableDictionary dictionary];
    a->_numbers = [NSMutableDictionary dictionary];
    a->_connection = [NSConnection new];
    [a->_connection setRootObject:a];
    if (![a->_connection registerName:a->_client]) NSLog(@"tux-menubar: Name %@ nicht frei", a->_client);
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    [a->_menus setObject:@{ @"title": a->_title, @"items": [a barWithNumbers:numbers] } forKey:@0];
    [a->_numbers setObject:numbers forKey:@0];
    [apps setObject:a forKey:@(pid)];
    // endet das Programm, geht sein Name mit
    dispatch_source_t gone = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(gone, ^{
        LinuxApp *old = [apps objectForKey:@(pid)];
        [old->_connection invalidate];
        [apps removeObjectForKey:@(pid)];
        dispatch_source_cancel(gone);
    });
    dispatch_resume(gone);
    return a;
}

// der Compositor meldet den Prozess des Fensters mit der Tastatur. GTK-Programme nennen danach ihr Fenster selbst (Zeile A); für einen Dialog
// ohne Menü bleibt das des zuletzt benutzten Fensters. X11-Fenster gehören alle xwayland-satellite, da gilt nur Zeile A.
static void focusChanged(int token)
{
    static uint64_t last;
    uint64_t pid = 0;
    if (notify_get_state(token, &pid) != NOTIFY_STATUS_OK || pid == last) return;
    last = pid;
    if (trace) NSLog(@"tux-menubar: Fokus %llu %@", pid, linuxBundle((pid_t)pid));
    LinuxApp *a = [apps objectForKey:@((pid_t)pid)];
    if (!a && linuxBundle((pid_t)pid)) a = appFor((pid_t)pid);
    if (!a) return;
    if (!a->_front) a->_front = @0;
    [a publish:a->_front];
    [a activate];
}

static void input(NSMutableData *buffer)
{
    for (;;) {
        const char *bytes = [buffer bytes], *nl = memchr(bytes, '\n', [buffer length]);
        int pid; long long window; unsigned long size = 0;
        if (!nl) return;
        NSUInteger used = (NSUInteger)(nl - bytes) + 1;
        NSString *head = [[NSString alloc] initWithBytes:bytes length:used encoding:NSUTF8StringEncoding];
        int n = sscanf([head UTF8String] ?: "", "%*c %d %lld %lu", &pid, &window, &size);
        if (n >= 2) {
            if ([head hasPrefix:@"M "] && n == 3) {
                if ([buffer length] < used + size) return;
                NSString *text = [[NSString alloc] initWithBytes:bytes + used length:size encoding:NSUTF8StringEncoding];
                used += size;
                LinuxApp *a = appFor(pid);
                if (trace) NSLog(@"tux-menubar: Menü %d/%lld, %lu Bytes", pid, window, size);
                [a setText:text ?: @"" window:@(window)];
                if ([a->_front isEqual:@(window)]) [a publish:@(window)];
            } else if ([head hasPrefix:@"A "]) {
                LinuxApp *a = appFor(pid);
                a->_front = @(window);
                [a publish:@(window)];   // beim ersten Mal ist das Menü noch unterwegs
                [a activate];
            } else if ([head hasPrefix:@"G "]) {
                LinuxApp *a = [apps objectForKey:@(pid)];
                if (a) {
                    [a->_menus removeObjectForKey:@(window)];
                    [a->_numbers removeObjectForKey:@(window)];
                    if ([a->_front isEqual:@(window)]) a->_front = [[a->_menus allKeys] sortedArrayUsingSelector:@selector(compare:)].lastObject;
                }
            }
        }
        [buffer replaceBytesInRange:NSMakeRange(0, used) withBytes:NULL length:0];
    }
}

// tux-appmenu starten; endet es (Sitzungsbus neu gestartet), nach 2 s noch einmal
static void startLinux(const char *root)
{
    int in[2], out[2], from;
    pid_t pid;
    if (pipe(in) || pipe(out)) return;
    for (int i = 0; i < 2; i++) fcntl(in[i], F_SETFD, FD_CLOEXEC), fcntl(out[i], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, in[0], 0);
    posix_spawn_file_actions_adddup2(&fa, out[1], 1);
    char *argv[] = { "tux", "-r", (char *)root, "/usr/lib/clokeos/tux-appmenu", NULL };
    int rc = posix_spawn(&pid, "/usr/bin/tux", &fa, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    close(in[0]); close(out[1]);
    if (rc) { close(in[1]); close(out[0]); exit(1); }
    if (toLinux >= 0) close(toLinux);
    toLinux = in[1];
    from = out[0];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableData *buffer = [NSMutableData data];
        char chunk[8192];
        for (;;) {
            ssize_t got = read(from, chunk, sizeof chunk);
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) break;
            NSData *data = [NSData dataWithBytes:chunk length:(NSUInteger)got];
            dispatch_async(dispatch_get_main_queue(), ^{ [buffer appendData:data]; input(buffer); });
        }
        close(from);
        int st; while (waitpid(pid, &st, 0) < 0 && errno == EINTR);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ startLinux(root); });
    });
}

@interface Restarted : NSObject
@end
@implementation Restarted
// die Leiste ist (neu) gestartet: alles noch einmal zeigen
- (void)serverStarted:(NSNotification *)note
{
    for (LinuxApp *a in [apps allValues]) if (a->_front) [a publish:a->_front];
}
@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *run = getenv("XDG_RUNTIME_DIR");
        const char *root = argc > 1 ? argv[1] : "/TUX";
        trace = getenv("TUX_MENUBAR_TRACE") != NULL;
        signal(SIGPIPE, SIG_IGN);
        // eines je Anmeldung; die Sperre fällt mit dem Prozess
        int lock = open([[NSString stringWithFormat:@"%s/tux-menubar.lock", run ?: "/tmp"] fileSystemRepresentation], O_CREAT | O_RDWR | O_CLOEXEC, 0600);
        if (lock >= 0) {
            if (flock(lock, LOCK_EX | LOCK_NB)) return 0;
            ftruncate(lock, 0);
            dprintf(lock, "%d\n", getpid());
        }
        apps = [NSMutableDictionary dictionary];
        Restarted *restarted = [Restarted new];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:restarted selector:@selector(serverStarted:) name:PDMenuServerStartedNotification object:nil];
        startLinux(root);
        int pidToken = -1, token;
        if (notify_register_check("com.clokeos.focus.pid", &pidToken) == NOTIFY_STATUS_OK) {
            notify_register_dispatch("com.clokeos.focus.geometry", &token, dispatch_get_main_queue(), ^(int t) { focusChanged(pidToken); });
            focusChanged(pidToken);
        }
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
