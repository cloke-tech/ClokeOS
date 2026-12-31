/* Verbindung zum System, ohne AppKit: Menüs in der Leiste oben (Distributed Objects, wie das AppKit und tux-menubar), "Beenden" aus Dock
 * und Sitzungsende, Hell/Dunkel mit Akzentfarbe und die Übersetzungen.
 * Distributed Objects braucht eine Ereignisschleife von Foundation, GTK hat seine eigene. Die Menüs laufen deshalb in einem eigenen
 * Faden; was dort ankommt, geht mit g_idle_add zurück zu GTK. Nichts fragt regelmäßig nach. */
#import <Foundation/Foundation.h>
#import "../include/PDMenuServer.h"
#include "../include/clokespawn.h"
#include "web.h"
#include <glib-unix.h>
#include <notify.h>
#include <spawn.h>
#include <unistd.h>

extern char **environ;

/* Kennung der ClokeOS-Programme: ohne sie würde Web als fremdes Mac-Programm mit dessen Frameworks gestartet */
__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "ClokeOS";

const char *tr(const char *text)
{
    static GHashTable *known;
    char *out;

    if (!known)
        known = g_hash_table_new(g_str_hash, g_str_equal);
    out = g_hash_table_lookup(known, text);
    if (!out) {
        @autoreleasepool {
            NSString *key = [NSString stringWithUTF8String:text];
            out = g_strdup([[[NSBundle mainBundle] localizedStringForKey:key value:key table:nil] UTF8String]);
        }
        g_hash_table_insert(known, g_strdup(text), out);
    }
    return out;
}

static id preference(NSString *key)
{
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, kCFPreferencesAnyApplication));
}

gboolean system_dark(void)
{
    @autoreleasepool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
        return [[preference(@"AppleInterfaceStyle") description] isEqualToString:@"Dark"];
    }
}

/* dieselben Farben wie CLAccent() in glass/CLGlass.m */
void system_accent(GdkRGBA *color)
{
    static const struct { int value, r, g, b; } known[] = {
        { 4, 0x2f, 0x6f, 0xdb }, { 5, 0x7c, 0x5c, 0xff }, { 6, 0xe0, 0x45, 0x7b }, { 0, 0xe5, 0x48, 0x3f },
        { 1, 0xf0, 0x8a, 0x24 }, { 2, 0xf2, 0xc2, 0x30 }, { 3, 0x4c, 0xae, 0x4f }, { -1, 0x8c, 0x8c, 0x8c },
    };
    @autoreleasepool {
        id v = preference(@"AppleAccentColor");
        int k = [v respondsToSelector:@selector(intValue)] ? [v intValue] : 5;

        *color = (GdkRGBA){ 0x7c / 255.0, 0x5c / 255.0, 1, 1 };
        for (unsigned i = 0; i < sizeof(known) / sizeof(known[0]); i++)
            if (known[i].value == k)
                *color = (GdkRGBA){ known[i].r / 255.0, known[i].g / 255.0, known[i].b / 255.0, 1 };
    }
}

char **system_languages(void)
{
    GPtrArray *out = g_ptr_array_new();

    @autoreleasepool {
        for (NSString *l in [preference(@"AppleLanguages") isKindOfClass:[NSArray class]] ? preference(@"AppleLanguages") : @[ @"en" ])
            g_ptr_array_add(out, g_strdup([[l description] UTF8String]));
    }
    g_ptr_array_add(out, NULL);
    return (char **)g_ptr_array_free(out, FALSE);
}

void system_run(const char *const *argv)
{
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attributes;
    pid_t pid;

    ClokeSpawnFiles(&files);
    ClokeSpawnAttr(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (posix_spawn(&pid, argv[0], &files, &attributes, (char *const *)argv, environ) == 0)
        g_child_watch_add(pid, (GChildWatchFunc)(void (*)(void))g_spawn_close_pid, NULL);
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attributes);
}

/* Menüleiste */

static gboolean run_action(gpointer number)
{
    web_action(GPOINTER_TO_INT(number));
    return G_SOURCE_REMOVE;
}

static gboolean look_changed(gpointer unused)
{
    (void)unused;
    web_look_changed();
    return G_SOURCE_REMOVE;
}

@interface WebMenus : NSObject <PDMenuClient> {
    NSString *_client, *_name;
    NSConnection *_connection;
    NSDictionary *_menus, *_numbers;
    BOOL _front;
}
- (id)initWithName:(NSString *)name;
- (void)setText:(NSString *)text;
- (void)activate;
@end

static WebMenus *menus;
static CFRunLoopRef loop;           /* Ereignisschleife des Menü-Fadens */
static dispatch_semaphore_t ready;

/* PDs Foundation hat performSelector:onThread: nicht */
static void on_menus(void (^block)(void))
{
    CFRunLoopPerformBlock(loop, kCFRunLoopDefaultMode, block);
    CFRunLoopWakeUp(loop);
}

@implementation WebMenus

- (id)initWithName:(NSString *)name
{
    if ((self = [super init]) != nil) {
        _name = [name copy];
        _client = [NSString stringWithFormat:PDMenuClientNameFormat, getpid()];
    }
    return self;
}

- (id<PDMenuServer>)server
{
    @try {
        id s = [NSConnection rootProxyForConnectionWithRegisteredName:PDMenuServerName host:nil];
        [s setProtocolForProxy:@protocol(PDMenuServer)];
        return s;
    } @catch (NSException *e) {
        return nil;
    }
}

- (void)run
{
    loop = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent());
    dispatch_semaphore_signal(ready);
    @autoreleasepool {
        NSDistributedNotificationCenter *nc = [NSDistributedNotificationCenter defaultCenter];

        _connection = [NSConnection new];
        [_connection setRootObject:self];
        [_connection registerName:_client];
        [nc addObserver:self selector:@selector(again:) name:PDMenuServerStartedNotification object:nil];
        [nc addObserver:self selector:@selector(look:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
        [nc addObserver:self selector:@selector(look:) name:@"org.clokeos.LookChanged" object:nil];
        // der Anschluss hält die Schleife wach und muss leben bleiben: PDs NSPort meldet beim Freigeben sein Ende mit sich selbst als
        // Objekt, und das Leeren des Pools greift dann auf freigegebenen Speicher zu (Web stürzte so manchmal beim Start ab)
        static NSPort *awake;
        awake = [NSPort port];
        [[NSRunLoop currentRunLoop] addPort:awake forMode:NSDefaultRunLoopMode];
    }
    for (;;)
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
        }
}

- (void)again:(NSNotification *)note
{
    [self publish];
    if (_front)
        [self activate];
}

- (void)look:(NSNotification *)note
{
    // die neuen Werte stehen erst kurz nach der Mitteilung überall bereit
    g_timeout_add(60, look_changed, NULL);
}

/* "shift+cmd+t": Taste und Umschalter der Leiste */
static NSString *key(NSString *text, NSUInteger *mask)
{
    NSArray *part = [text componentsSeparatedByString:@"+"];
    NSString *last = [part lastObject];

    *mask = 0;
    for (NSUInteger i = 0; i + 1 < [part count]; i++) {
        NSString *p = part[i];
        *mask |= [p isEqualToString:@"cmd"] ? 1 << 20 : [p isEqualToString:@"alt"] ? 1 << 19 : [p isEqualToString:@"ctrl"] ? 1 << 18
                 : [p isEqualToString:@"shift"] ? 1 << 17 : 0;
    }
    if ([last isEqualToString:@"plus"])
        return @"+";
    if ([last isEqualToString:@"tab"])
        return @"\t";
    return last ?: @"";
}

- (void)setText:(NSString *)text
{
    NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
    NSMutableArray *top = [NSMutableArray array], *stack = [NSMutableArray arrayWithObject:top], *path = [NSMutableArray array];

    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray *f = [line componentsSeparatedByString:@"\t"];
        NSUInteger depth, mask;

        if ([f count] < 6)
            continue;
        depth = (NSUInteger)[f[0] integerValue];
        while ([stack count] > depth + 1) {
            [stack removeLastObject];
            [path removeLastObject];
        }
        NSMutableArray *items = [stack lastObject];
        if ([f[1] isEqualToString:@"s"]) {
            [items addObject:@{ @"title": @"", @"isSeparator": @YES }];
            continue;
        }
        NSString *index = [NSString stringWithFormat:@"%lu", (unsigned long)[items count]], *k = key(f[5], &mask);
        NSMutableDictionary *item = [@{ @"title": f[4], @"enabled": @([f[3] rangeOfString:@"d"].location == NSNotFound),
                                        @"state": @([f[3] rangeOfString:@"c"].location != NSNotFound ? 1 : 0),
                                        @"keyEquivalent": k, @"keyEquivalentModifierMask": @(mask) } mutableCopy];
        [items addObject:item];
        if ([f[1] isEqualToString:@"m"]) {
            NSMutableArray *sub = [NSMutableArray array];
            item[@"submenu"] = @{ @"title": f[4], @"items": sub };
            [stack addObject:sub];
            [path addObject:index];
        } else {
            numbers[[[path arrayByAddingObject:index] componentsJoinedByString:@"."]] = @([f[2] integerValue]);
        }
    }
    _menus = @{ @"title": _name, @"items": top };
    _numbers = numbers;
    [self publish];
}

- (void)publish
{
    if (_menus == nil)
        return;
    @try {
        [[self server] updateMenuForWindow:@1 menuData:_menus clientName:_client];
    } @catch (NSException *e) {
    }
}

- (void)activate
{
    _front = YES;
    @try {
        [[self server] activateClient:_client forWindow:@1];
    } @catch (NSException *e) {
    }
}

- (oneway void)activateMenuItemAtPath:(NSArray *)path forWindow:(NSNumber *)window
{
    NSNumber *number = _numbers[[path componentsJoinedByString:@"."]];

    if ([number intValue] > 0)
        g_idle_add(run_action, GINT_TO_POINTER([number intValue]));
}

- (oneway void)requestMenuUpdateForWindow:(NSNumber *)window
{
    [self publish];
}

- (bycopy id)validateMenuStateForWindow:(NSNumber *)window
{
    return _menus;
}

- (oneway void)activateApplicationFromDock
{
    // macht der Compositor
}

@end

void system_publish(const char *text)
{
    @autoreleasepool {
        NSString *s = [NSString stringWithUTF8String:text];
        if (s != nil)
            on_menus(^{ [menus setText:s]; });
    }
}

void system_activate(void)
{
    on_menus(^{ [menus activate]; });
}

static gboolean quit_wanted(gint fd, GIOCondition condition, gpointer unused)
{
    int token;

    (void)condition;
    (void)unused;
    if (read(fd, &token, sizeof(token)) == (ssize_t)sizeof(token))
        web_action(ACT_QUIT);
    return G_SOURCE_CONTINUE;
}

void system_start(const char *name)
{
    char quit[64];
    int fd, token;

    @autoreleasepool {
        menus = [[WebMenus alloc] initWithName:[NSString stringWithUTF8String:name]];
        ready = dispatch_semaphore_create(0);
        [NSThread detachNewThreadSelector:@selector(run) toTarget:menus withObject:nil];
        dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    }
    // Dock, Neustart und Abmelden bitten jedes Programm unter seinem eigenen Namen zu gehen (pd26/MenuBar/EndSession.m)
    g_snprintf(quit, sizeof(quit), "org.clokeos.app.quit.%d", getpid());
    if (notify_register_file_descriptor(quit, &fd, 0, &token) == NOTIFY_STATUS_OK)
        g_unix_fd_add(fd, G_IO_IN, quit_wanted, NULL);
}
