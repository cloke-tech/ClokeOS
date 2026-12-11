// raven-menubar: bringt die Menüs der Windows-Fenster von Raven in die ClokeOS-Menüleiste (PD 26.5 MenuBar, Distributed Objects).
// raven-runtime startet das Programm mit zwei Rohren und schreibt auf seine Standardeingabe:
//   "M <fenster> <bytes>\n" und danach <bytes> Menütext (Zeilen "<tiefe>\t<art>\t<nummer>\t<flags>\t<text>\t<taste>", wie _CLOKE_MENU)
//   "A <fenster>\n"   das Fenster hat den Tastaturfokus bekommen
//   "N <name>\n"      der Name des Programms für das fett gezeigte erste Menü
// Auf die Standardausgabe kommt "C <fenster> <nummer>\n" für einen gewählten Eintrag, "Q <fenster>\n" für Beenden und "F <fenster>\n",
// wenn das Dock das Programm nach vorn holen will. Als Client meldet es sich unter dem Namen mit der PID von raven-runtime an,
// so räumt die Leiste die Menüs ab, wenn Raven endet.
#import <Foundation/Foundation.h>
#import "PDMenuServer.h"
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <dispatch/dispatch.h>
#include <notify.h>

@interface RavenMenuClient : NSObject <PDMenuClient> {
@public
    NSString *_name, *_app;
    NSMutableDictionary *_paths;   // fenster -> pfad (als String "0.3.1") -> nummer
    NSMutableDictionary *_published;
    NSNumber *_focus;
    NSMutableData *_buffer;
}
@end

static void say(NSString *line)
{
    const char *s = [[line stringByAppendingString:@"\n"] UTF8String];
    size_t n = strlen(s);
    while (n > 0) {
        ssize_t w = write(1, s, n);
        if (w <= 0) exit(0);
        s += w, n -= (size_t)w;
    }
}

// "Strg+S", "Ctrl+Shift+N", "F3" -> Taste und Umschaltmaske (Strg wird zu ⌘ wie bei Mac-Programmen)
static void parseKey(NSString *key, NSString **equivalent, NSUInteger *mask)
{
    *equivalent = @"", *mask = 0;
    if ([key length] == 0) return;
    NSArray *parts = [key componentsSeparatedByString:@"+"];
    NSUInteger m = 0;
    for (NSUInteger i = 0; i + 1 < [parts count]; i++) {
        NSString *p = [[parts objectAtIndex:i] lowercaseString];
        if ([p isEqualToString:@"ctrl"] || [p isEqualToString:@"strg"]) m |= 1 << 20;
        else if ([p isEqualToString:@"shift"] || [p isEqualToString:@"umschalt"]) m |= 1 << 17;
        else if ([p isEqualToString:@"alt"]) m |= 1 << 19;
    }
    NSString *last = [parts lastObject];
    if ([last length] == 1) {
        *equivalent = [last lowercaseString];
        *mask = m;
    }
}

@implementation RavenMenuClient

- (id<PDMenuServer>)server
{
    id server = nil;
    @try {
        server = [NSConnection rootProxyForConnectionWithRegisteredName:PDMenuServerName host:nil];
        [server setProtocolForProxy:@protocol(PDMenuServer)];
    } @catch (NSException *e) {
        server = nil;
    }
    return server;
}

// der Menütext eines Fensters als Baum, wie ihn die Leiste liest; die Nummern merkt sich das Programm je Pfad
- (NSDictionary *)menuFromText:(NSString *)text window:(NSNumber *)window
{
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    NSMutableArray *stack = [NSMutableArray array];   // offene Untermenüs (NSMutableArray der Einträge)
    NSMutableArray *pathStack = [NSMutableArray array];
    NSMutableArray *top = [NSMutableArray array];
    [stack addObject:top];

    // das erste Menü trägt den Namen des Programms, wie auf dem Mac: darin nur Beenden
    NSString *quit = [NSString stringWithFormat:@"%@ beenden", _app];
    [top addObject:@{ @"title": _app, @"enabled": @YES, @"submenu": @{ @"title": _app, @"items": @[
        @{ @"title": quit, @"enabled": @YES, @"keyEquivalent": @"q", @"keyEquivalentModifierMask": @(1 << 20) } ] } }];
    [numbers setObject:@(-1) forKey:@"0.0"];

    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@"\t"];
        if ([f count] < 6) continue;
        NSUInteger depth = (NSUInteger)[[f objectAtIndex:0] integerValue];
        NSString *kind = [f objectAtIndex:1], *flags = [f objectAtIndex:3], *label = [f objectAtIndex:4], *key = [f objectAtIndex:5];
        while ([stack count] > depth + 1) { [stack removeLastObject]; [pathStack removeLastObject]; }
        if ([stack count] < depth + 1) continue;
        NSMutableArray *items = [stack lastObject];
        NSString *index = [NSString stringWithFormat:@"%lu", (unsigned long)[items count]];
        NSString *path = [[pathStack arrayByAddingObject:index] componentsJoinedByString:@"."];
        if ([kind isEqualToString:@"s"]) {
            [items addObject:@{ @"title": @"", @"isSeparator": @YES }];
            continue;
        }
        NSString *equivalent; NSUInteger mask;
        parseKey(key, &equivalent, &mask);
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithDictionary:@{
            @"title": label, @"enabled": @([flags rangeOfString:@"d"].location == NSNotFound),
            @"state": @([flags rangeOfString:@"c"].location != NSNotFound ? 1 : 0),
            @"keyEquivalent": equivalent, @"keyEquivalentModifierMask": @(mask) }];
        if ([kind isEqualToString:@"m"]) {
            NSMutableArray *sub = [NSMutableArray array];
            [item setObject:[NSMutableDictionary dictionaryWithDictionary:@{ @"title": label, @"items": sub }] forKey:@"submenu"];
            [items addObject:item];
            [stack addObject:sub];
            [pathStack addObject:index];
        } else {
            [items addObject:item];
            [numbers setObject:@([[f objectAtIndex:2] integerValue]) forKey:path];
        }
    }
    [_paths setObject:numbers forKey:window];
    return @{ @"title": _app, @"items": top };
}

- (void)publish:(NSNumber *)window text:(NSString *)text
{
    NSDictionary *menu = [self menuFromText:text window:window];
    [_published setObject:menu forKey:window];
    @try {
        [[self server] updateMenuForWindow:window menuData:menu clientName:_name];
    } @catch (NSException *e) {
    }
}

- (void)activate:(NSNumber *)window
{
    if (getenv("RAVEN_MENUBAR_TRACE")) NSLog(@"raven-menubar: Fokus %@ (%s)", window, [_published objectForKey:window] ? "mit Menü" : "ohne Menü");
    _focus = window;
    if ([_published objectForKey:window] == nil) return;
    @try {
        [[self server] activateClient:_name forWindow:window];
    } @catch (NSException *e) {
    }
}

// die Leiste ist (neu) gestartet: alles noch einmal zeigen
- (void)serverStarted:(NSNotification *)note
{
    for (NSNumber *window in _published)
        @try { [[self server] updateMenuForWindow:window menuData:[_published objectForKey:window] clientName:_name]; } @catch (NSException *e) {}
    if (_focus) [self activate:_focus];
}

- (oneway void)activateMenuItemAtPath:(NSArray *)indexPath forWindow:(NSNumber *)windowId
{
    NSString *path = [indexPath componentsJoinedByString:@"."];
    NSNumber *number = [[_paths objectForKey:windowId] objectForKey:path];
    if (getenv("RAVEN_MENUBAR_TRACE")) NSLog(@"raven-menubar: Eintrag %@ in Fenster %@ -> %@", path, windowId, number);
    if (number == nil) return;
    if ([number integerValue] < 0) say([NSString stringWithFormat:@"Q %@", windowId]);
    else say([NSString stringWithFormat:@"C %@ %@", windowId, number]);
}

- (oneway void)requestMenuUpdateForWindow:(NSNumber *)windowId
{
    NSDictionary *menu = [_published objectForKey:windowId];
    if (menu) @try { [[self server] updateMenuForWindow:windowId menuData:menu clientName:_name]; } @catch (NSException *e) {}
}

- (bycopy id)validateMenuStateForWindow:(NSNumber *)windowId
{
    return [_published objectForKey:windowId];
}

- (oneway void)activateApplicationFromDock
{
    say([NSString stringWithFormat:@"F %@", _focus ?: @0]);
}

- (void)input:(NSData *)data
{
    [_buffer appendData:data];
    for (;;) {
        const char *bytes = [_buffer bytes];
        const char *nl = memchr(bytes, '\n', [_buffer length]);
        if (!nl) break;
        NSString *head = [[NSString alloc] initWithBytes:bytes length:(NSUInteger)(nl - bytes) encoding:NSUTF8StringEncoding];
        NSArray *f = [head componentsSeparatedByString:@" "];
        NSUInteger used = (NSUInteger)(nl - bytes) + 1;
        if ([head hasPrefix:@"M "] && [f count] >= 3) {
            NSUInteger size = (NSUInteger)[[f objectAtIndex:2] integerValue];
            if ([_buffer length] < used + size) break;
            NSString *text = [[NSString alloc] initWithBytes:bytes + used length:size encoding:NSUTF8StringEncoding];
            used += size;
            [self publish:@([[f objectAtIndex:1] longLongValue]) text:text ?: @""];
        } else if ([head hasPrefix:@"A "] && [f count] >= 2) {
            [self activate:@([[f objectAtIndex:1] longLongValue])];
        } else if ([head hasPrefix:@"N "]) {
            _app = [head substringFromIndex:2];
        }
        [_buffer replaceBytesInRange:NSMakeRange(0, used) withBytes:NULL length:0];
    }
}

@end

int main(int argc, char **argv)
{
    @autoreleasepool {
        // Ohne Argument ist der Helfer die ausführbare Datei eines Raven-Bündels, gestartet vom Dock, Finder oder open:
        // dann startet er das Programm über das Startskript daneben.
        if (argc < 2) {
            NSString *me = [[NSBundle mainBundle] executablePath] ?: [NSString stringWithUTF8String:argv[0]];
            NSString *script = [[me stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"launch"];
            execl("/bin/sh", "sh", [script fileSystemRepresentation], (char *)NULL);
            perror("raven-menubar: launch");
            return 1;
        }
        signal(SIGPIPE, SIG_IGN);
        RavenMenuClient *client = [[RavenMenuClient alloc] init];
        pid_t owner = (pid_t)atoi(argv[1]);
        client->_name = [NSString stringWithFormat:PDMenuClientNameFormat, owner];
        client->_app = @"Windows";
        client->_paths = [NSMutableDictionary dictionary];
        client->_published = [NSMutableDictionary dictionary];
        client->_buffer = [NSMutableData data];
        NSConnection *connection = [NSConnection new];
        [connection setRootObject:client];
        if (![connection registerName:client->_name])
            NSLog(@"raven-menubar: Name %@ nicht frei", client->_name);
        [[NSDistributedNotificationCenter defaultCenter] addObserver:client selector:@selector(serverStarted:)
                                                                name:PDMenuServerStartedNotification object:nil];
        // die Standardeingabe in einem eigenen Thread lesen, verarbeitet wird im Hauptthread (PDs Foundation hat die
        // NSFileHandle-Benachrichtigungen nicht vollständig: NSFileHandleNotificationDataItem fehlt)
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            char chunk[4096];
            for (;;) {
                ssize_t got = read(0, chunk, sizeof chunk);
                if (got < 0 && errno == EINTR) continue;
                if (got <= 0) exit(0);   // raven-runtime ist weg
                NSData *data = [NSData dataWithBytes:chunk length:(NSUInteger)got];
                dispatch_async(dispatch_get_main_queue(), ^{ [client input:data]; });
            }
        });
        // Das Dock holt ein laufendes Programm mit "org.puredarwin.appkit.reopen" (Zustand = PID des Prozesses aus dem Bündel) nach vorn:
        // läuft der Helfer aus dem Bündel des Programms, ist das seine eigene PID.
        int token = 0;
        notify_register_dispatch("org.puredarwin.appkit.reopen", &token, dispatch_get_main_queue(), ^(int t) {
            uint64_t pid = 0;
            if (notify_get_state(t, &pid) == NOTIFY_STATUS_OK && (pid_t)pid == getpid()) {
                if (getenv("RAVEN_MENUBAR_TRACE")) NSLog(@"raven-menubar: Dock holt Fenster %@", client->_focus);
                say([NSString stringWithFormat:@"F %@", client->_focus ?: @0]);
            }
        });
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
