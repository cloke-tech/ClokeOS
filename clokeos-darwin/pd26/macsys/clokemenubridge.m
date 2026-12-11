// ClokeOS: Brücke zwischen Mac-Programmen (Darlings AppKit, WS-Backend) und PureDarwins Menüleiste.
//
//   clokemenubridge <pid> <Programmname>      gestartet von macapps/appkit/ws/WSMenu.m, stdin/stdout sind Pipes zum Programm
//
// PDs Menüleiste (pd26/MenuBar) spricht Distributed Objects (PDMenuServer/PDMenuClient, PDMenuServer.h aus PDs AppKit).
// Darlings Foundation kann mit PDs NSConnection nicht reden; diese Brücke läuft mit PDs Foundation, meldet sich unter
// "org.puredarwin.MenuClient.<pid des Programms>" an (so ordnet die Leiste Fenster und Dock dem Programm zu) und übersetzt:
//   stdin  {"windows":[id,…],"menu":{…}}  -> updateMenuForWindow:menuData:clientName: je Fenster
//          {"activate":id}                -> activateClient:forWindow:
//   stdout {"path":[…],"window":id}       <- activateMenuItemAtPath:forWindow:
//          {"refresh":1}                  <- requestMenuUpdateForWindow:, neu gestartete Leiste
//          {"dock":1}                     <- activateApplicationFromDock
// Ende von stdin (Programm beendet) beendet die Brücke.
#import <Foundation/Foundation.h>
#include <unistd.h>
#include <notify.h>
#include <sys/select.h>

#define PDMenuServerName @"org.puredarwin.MenuServer"
#define PDMenuClientNameFormat @"org.puredarwin.MenuClient.%d"
#define PDMenuServerStartedNotification @"org.puredarwin.MenuServer.started"

@protocol PDMenuServer
- (oneway void)updateMenuForWindow:(bycopy NSNumber *)windowId
                          menuData:(bycopy NSDictionary *)menuData
                        clientName:(bycopy NSString *)clientName;
- (oneway void)activateClient:(bycopy NSString *)clientName forWindow:(bycopy NSNumber *)windowId;
@end

@protocol PDMenuClient
- (oneway void)activateMenuItemAtPath:(NSArray *)indexPath forWindow:(NSNumber *)windowId;
- (oneway void)requestMenuUpdateForWindow:(NSNumber *)windowId;
- (bycopy id)validateMenuStateForWindow:(NSNumber *)windowId;
- (oneway void)activateApplicationFromDock;
@end

@interface Bridge : NSObject <PDMenuClient>
@end

@implementation Bridge {
    NSString *_clientName, *_appName;
    int _pid;
    NSConnection *_own;
    id _server;
    NSDictionary *_menu;          // zuletzt gemeldetes Menü, erstes Menü schon mit dem Programmnamen
    NSMutableSet *_windows;       // Fenster, für die es gilt
    NSNumber *_active;
    NSMutableData *_in;
}

- (instancetype)initWithPID:(int)pid name:(NSString *)name
{
    self = [super init];
    _pid = pid;
    _clientName = [NSString stringWithFormat:PDMenuClientNameFormat, pid];
    _appName = name;
    _windows = [NSMutableSet set];
    _in = [NSMutableData data];
    return self;
}

- (void)say:(NSDictionary *)msg
{
    NSData *d = [NSJSONSerialization dataWithJSONObject:msg options:0 error:NULL];
    if (!d) return;
    NSMutableData *line = [d mutableCopy];
    [line appendBytes:"\n" length:1];
    const char *p = line.bytes;
    size_t n = line.length;
    while (n > 0) {
        ssize_t w = write(1, p, n);
        if (w <= 0) exit(0);   // Programm weg
        p += w;
        n -= (size_t)w;
    }
}

- (BOOL)connect
{
    if (!_own) {
        _own = [NSConnection new];
        [_own setRootObject:self];
        if (![_own registerName:_clientName]) {
            _own = nil;
            return NO;
        }
    }
    if (!_server) {
        NSConnection *c = [NSConnection connectionWithRegisteredName:PDMenuServerName host:nil];
        if (!c || ![c isValid]) return NO;
        _server = [c rootProxy];
        [_server setProtocolForProxy:@protocol(PDMenuServer)];
    }
    return _server != nil;
}

- (void)publish
{
    if (!_menu || ![self connect]) return;
    @try {
        for (NSNumber *w in _windows)
            [(id<PDMenuServer>)_server updateMenuForWindow:w menuData:_menu clientName:_clientName];
        if (_active)
            [(id<PDMenuServer>)_server activateClient:_clientName forWindow:_active];
    } @catch (NSException *e) {
        _server = nil;
    }
}

- (void)handle:(NSDictionary *)msg
{
    NSDictionary *menu = msg[@"menu"];
    if ([menu isKindOfClass:[NSDictionary class]]) {
        // wie PDs AppKit: das erste Menü heißt wie das Programm, welchen Titel es auch hat
        NSMutableArray *items = [menu[@"items"] mutableCopy];
        if ([items count]) {
            NSMutableDictionary *first = [items[0] mutableCopy];
            first[@"title"] = _appName;
            items[0] = first;
        }
        _menu = @{ @"title" : menu[@"title"] ?: @"", @"items" : items ?: @[] };
        NSArray *ws = msg[@"windows"];
        if ([ws isKindOfClass:[NSArray class]]) [_windows addObjectsFromArray:ws];
        if (![self connect]) return;
        @try {
            for (NSNumber *w in ws)
                [(id<PDMenuServer>)_server updateMenuForWindow:w menuData:_menu clientName:_clientName];
        } @catch (NSException *e) {
            _server = nil;
        }
    }
    NSNumber *a = msg[@"activate"];
    if ([a isKindOfClass:[NSNumber class]]) {
        _active = a;
        if (![self connect]) return;
        @try {
            [(id<PDMenuServer>)_server activateClient:_clientName forWindow:a];
        } @catch (NSException *e) {
            _server = nil;
        }
    }
}

// stdin in einem eigenen Thread (PDs Foundation hat NSFileHandleReadCompletionNotification nicht), Zeilen an den Hauptthread
// Das Dock holt laufende Programme mit "org.puredarwin.appkit.reopen" (Zustand = pid) nach vorn; PDs AppKit hört darauf,
// Darlings nicht: die Brücke meldet es dem Programm als {"dock":1}.
- (void)readLoop
{
    char buf[4096];
    int nfd = -1, token = 0;
    if (notify_register_file_descriptor("org.puredarwin.appkit.reopen", &nfd, 0, &token) != NOTIFY_STATUS_OK) nfd = -1;
    for (;;) {
        fd_set rd;
        FD_ZERO(&rd);
        FD_SET(0, &rd);
        if (nfd >= 0) FD_SET(nfd, &rd);
        if (select((nfd > 0 ? nfd : 0) + 1, &rd, NULL, NULL, NULL) < 0) continue;
        if (nfd >= 0 && FD_ISSET(nfd, &rd)) {
            int t;
            uint64_t pid = 0;
            if (read(nfd, &t, sizeof t) == sizeof t && notify_get_state(token, &pid) == NOTIFY_STATUS_OK && (int)pid == _pid)
                [self performSelectorOnMainThread:@selector(dock) withObject:nil waitUntilDone:NO];
        }
        if (!FD_ISSET(0, &rd)) continue;
        ssize_t n = read(0, buf, sizeof buf);
        if (n <= 0) exit(0);   // Programm beendet
        NSData *d = [NSData dataWithBytes:buf length:(NSUInteger)n];
        [self performSelectorOnMainThread:@selector(gotData:) withObject:d waitUntilDone:NO];
    }
}

- (void)gotData:(NSData *)d
{
    [_in appendData:d];
    for (;;) {
        const char *b = _in.bytes;
        const char *nl = memchr(b, '\n', _in.length);
        if (!nl) break;
        NSUInteger len = (NSUInteger)(nl - b);
        NSData *line = [_in subdataWithRange:NSMakeRange(0, len)];
        [_in replaceBytesInRange:NSMakeRange(0, len + 1) withBytes:NULL length:0];
        id msg = [NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
        if ([msg isKindOfClass:[NSDictionary class]]) [self handle:msg];
    }
}

// Leiste fehlte beim Start oder wurde neu gestartet: nachreichen
- (void)retry:(NSTimer *)t
{
    if (_server || !_menu) return;
    if ([self connect]) [self publish];
}

- (void)serverStarted:(NSNotification *)n
{
    _server = nil;
    [self publish];
    [self say:@{ @"refresh" : @1 }];
}

// PDMenuClient
- (oneway void)activateMenuItemAtPath:(NSArray *)indexPath forWindow:(NSNumber *)windowId
{
    [self say:@{ @"path" : indexPath ?: @[], @"window" : windowId ?: @0 }];
}

- (oneway void)requestMenuUpdateForWindow:(NSNumber *)windowId
{
    [self say:@{ @"refresh" : @1 }];
}

- (bycopy id)validateMenuStateForWindow:(NSNumber *)windowId
{
    return _menu ?: @{ @"title" : @"", @"items" : @[] };
}

- (void)dock
{
    [self say:@{ @"dock" : @1 }];
}

- (oneway void)activateApplicationFromDock
{
    [self say:@{ @"dock" : @1 }];
}

@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        if (argc < 3) {
            fprintf(stderr, "usage: clokemenubridge <pid> <name>\n");
            return 64;
        }
        Bridge *b = [[Bridge alloc] initWithPID:atoi(argv[1]) name:@(argv[2])];
        [NSThread detachNewThreadSelector:@selector(readLoop) toTarget:b withObject:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:b selector:@selector(serverStarted:)
                                                                name:PDMenuServerStartedNotification object:nil];
        [NSTimer scheduledTimerWithTimeInterval:2 target:b selector:@selector(retry:) userInfo:nil repeats:YES];
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
