// CLBluetooth.m - siehe CLBluetooth.h. Ohne ARC.
//
// Der Dienst schickt über /var/run/clokeos-bluetooth bei jeder Änderung eine Zeile JSON mit dem ganzen Zustand; hier wird nichts abgefragt.
#import "CLBluetooth.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <notify.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define T(key) NSLocalizedString(key, @"")

NSString *const CLBluetoothChanged = @"CLBluetoothChanged";
static int line = -1;
static dispatch_source_t source;
static NSMutableData *pending;
static NSDictionary *state;

static void announce(void)
{
    [[NSNotificationCenter defaultCenter] postNotificationName:CLBluetoothChanged object:nil];
}

static void lost(void)
{
    dispatch_source_cancel(source);     // schließt auch die Verbindung
    dispatch_release(source);
    source = NULL;
    line = -1;
    [state release];
    state = nil;
    [pending setLength:0];
    announce();
}

static void readable(void)
{
    char b[16384];
    ssize_t n;

    while ((n = read(line, b, sizeof(b))) > 0)
        [pending appendBytes:b length:(NSUInteger)n];
    if (n == 0 || (errno != EAGAIN && errno != EINTR)) {
        lost();
        return;
    }
    // von mehreren Zeilen zählt nur die letzte ganze
    const char *p = [pending bytes];
    NSUInteger end = [pending length], from;
    while (end > 0 && p[end - 1] != '\n')
        end--;
    if (end == 0)
        return;
    for (from = end - 1; from > 0 && p[from - 1] != '\n'; from--)
        ;
    id v = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:p + from length:end - 1 - from] options:0 error:NULL];
    [pending replaceBytesInRange:NSMakeRange(0, end) withBytes:NULL length:0];
    if (![v isKindOfClass:[NSDictionary class]])
        return;
    [state release];
    state = [v retain];
    announce();
}

static void attach(void)
{
    struct sockaddr_un a = { .sun_family = AF_UNIX, .sun_path = "/var/run/clokeos-bluetooth" };
    int s, one = 1;

    if (line >= 0 || (s = socket(AF_UNIX, SOCK_STREAM, 0)) < 0)
        return;
    if (connect(s, (struct sockaddr *)&a, sizeof(a)) != 0) {
        close(s);
        return;
    }
    fcntl(s, F_SETFD, FD_CLOEXEC);
    fcntl(s, F_SETFL, O_NONBLOCK);
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    if (pending == nil)
        pending = [[NSMutableData alloc] init];
    line = s;
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)s, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{ @autoreleasepool { readable(); } });
    dispatch_source_set_cancel_handler(source, ^{ close(s); });
    dispatch_resume(source);
}

void CLBluetoothStart(void)
{
    static int token = -1;

    if (token == -1)
        notify_register_dispatch("org.clokeos.bluetooth", &token, dispatch_get_main_queue(), ^(int t) { @autoreleasepool { attach(); } });
    attach();
}

void CLBluetoothSend(NSString *command)
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ CLBluetoothSend(command); });
        return;
    }
    const char *s = [[command stringByAppendingString:@"\n"] UTF8String];

    if (line >= 0)
        (void)write(line, s, strlen(s));
}

NSDictionary *CLBluetoothState(void) { return state ?: @{}; }
BOOL CLBluetoothUsable(void) { return [state[@"controller"] boolValue]; }
BOOL CLBluetoothPower(void) { return CLBluetoothUsable() && [state[@"power"] boolValue]; }

static int rank(NSDictionary *d)
{
    return [d[@"connected"] boolValue] ? 0 : [d[@"paired"] boolValue] ? 1 : 2;
}

NSArray *CLBluetoothDevices(void)
{
    return [state[@"devices"] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        int x = rank(a), y = rank(b);

        return x != y ? (x < y ? NSOrderedAscending : NSOrderedDescending) : [CLBluetoothName(a) compare:CLBluetoothName(b)];
    }] ?: @[];
}

NSDictionary *CLBluetoothDevice(NSString *ident)
{
    for (NSDictionary *d in state[@"devices"])
        if ([d[@"id"] isEqualToString:ident])
            return d;
    return nil;
}

NSString *CLBluetoothName(NSDictionary *d)
{
    NSString *name = d[@"name"];

    if ([name length] > 0 && ![name isEqualToString:d[@"id"]])
        return name;
    return [d[@"kind"] isEqualToString:@"input"] ? T(@"Keyboard or Mouse") : [[d[@"id"] componentsSeparatedByString:@"/"][0] uppercaseString] ?: @"Bluetooth";
}

NSString *CLBluetoothSymbol(NSDictionary *d)
{
    return @{ @"airpods": @"earbuds", @"airpodsmax": @"headphones", @"headphones": @"headphones", @"speaker": @"speaker", @"headset": @"headset",
              @"car": @"speaker", @"computer": @"laptop", @"phone": @"smartphone", @"input": @"keyboard" }[d[@"kind"] ?: @""] ?: @"bluetooth";
}

int CLBluetoothLevel(NSDictionary *d)
{
    NSDictionary *b = d[@"battery"];
    int low = -1;

    for (NSString *k in @[ @"left", @"right", @"single" ])
        if (b[k] != nil && (low < 0 || [b[k] intValue] < low))
            low = [b[k] intValue];
    return low;
}

NSString *CLBluetoothStatus(NSDictionary *d)
{
    NSString *s = d[@"state"], *e = d[@"error"];
    int level = CLBluetoothLevel(d);

    if ([d[@"connected"] boolValue])
        return level < 0 ? T(@"Connected") : [NSString stringWithFormat:T(@"Connected · %d %%"), level];
    if ([d[@"pairing"] boolValue] || [s isEqualToString:@"connecting"])
        return T(@"Connecting…");
    if ([e isEqualToString:@"pair again"])
        return T(@"The device no longer knows this computer. Remove it and connect again.");
    if ([e isEqualToString:@"unreachable"])
        return T(@"Not reachable. Is it switched on and nearby?");
    if ([e isEqualToString:@"weak encryption refused"])
        return T(@"Refused: the connection would not be encrypted well enough.");
    if ([e length] > 0)
        return T(@"The connection failed.");
    return [d[@"paired"] boolValue] ? T(@"Not Connected") : nil;
}

NSArray *CLBluetoothModes(NSDictionary *d)
{
    int can = [d[@"modes"] intValue];
    NSMutableArray *out = [NSMutableArray array];

    if (![d[@"connected"] boolValue])
        return out;
    for (NSArray *m in @[ @[ @1, T(@"Off"), @"circle-off" ], @[ @3, T(@"Transparency"), @"transparency" ], @[ @4, T(@"Adaptive"), @"sparkles" ],
                          @[ @2, T(@"Noise Cancellation"), @"noise-cancel" ] ])
        if (can & 1 << ([m[0] intValue] - 1))
            [out addObject:m];
    return [out count] > 1 ? out : @[];
}

NSArray *CLBluetoothSpatial(NSDictionary *d)
{
    NSArray *all = @[ @[ @0, T(@"Off"), @"headphones" ], @[ @1, T(@"Fixed"), @"spatial-audio" ], @[ @2, T(@"Head Tracked"), @"orbit" ] ];

    if (![d[@"audio"] boolValue] || [d[@"kind"] isEqualToString:@"speaker"])
        return @[];
    return [d[@"tracks"] boolValue] ? all : [all subarrayWithRange:NSMakeRange(0, 2)];
}
