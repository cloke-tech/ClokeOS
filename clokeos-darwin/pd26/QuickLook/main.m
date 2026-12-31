// main.m - ClokeOS QuickLook: das Vorschaufenster der Leertaste. Fundus und die Öffnen-Dialoge starten es und sagen, was es zeigt
// (preview/clquick.h). Die Tastatur bleibt bei ihnen: der Name des Fensters sagt dem Compositor, dass es keinen Fokus nimmt.
// Nach fünf Minuten ohne Arbeit beendet es sich.
#import <AppKit/AppKit.h>
#import "CLShowView.h"
#import "PDUtility.h"
#include "clquick.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "1";

#define IDLE 300.

@interface QuickView : NSView {
@public
    CLShowView *show;
    CLFloat *top;
    PDToolButton *_back, *_next, *_open, *_full;
    int number, count;
}
- (void)sync;                           // Name und Knöpfe passend zum Gezeigten
@end

@interface Client : NSObject {          // eine Verbindung: ein Fundus-Fenster oder ein Öffnen-Dialog
@public
    int fd;
    dispatch_source_t source;
    NSMutableData *data;
}
- (void)say:(NSString *)line;
@end

@interface Quick : NSObject <NSApplicationDelegate, NSWindowDelegate> {
    NSWindow *_window;
    QuickView *_view;
    NSMutableArray *_clients;
    Client *_owner;                     // für den das Fenster gerade offen ist
    dispatch_source_t _listen;
    NSRect _asker;
    NSPoint _middle;
    BOOL _shown;
    BOOL _fitted;                       // für das Gezeigte hat das Fenster schon seine Größe
}
- (void)client:(Client *)c line:(char *)line;
- (void)gone:(Client *)c;
- (void)tell:(NSString *)line;
- (void)hide;
@end
static Quick *quick;

@implementation Client
- (void)dealloc
{
    if (source) {
        dispatch_source_cancel(source);
        dispatch_release(source);
    }
    [data release];
    [super dealloc];
}
- (void)say:(NSString *)line
{
    const char *s = [[line stringByAppendingString:@"\n"] UTF8String];

    if (write(fd, s, strlen(s)) < 0)
        return;                         // das Ende meldet das Lesen
}
- (void)read
{
    char b[4096], *end;
    ssize_t n = read(fd, b, sizeof b);

    if (n < 0 && (errno == EINTR || errno == EAGAIN))
        return;
    if (n <= 0 || [data length] > 65536) {
        [quick gone:self];
        return;
    }
    [data appendBytes:b length:(NSUInteger)n];
    [self retain];
    while ((end = memchr([data bytes], '\n', [data length]))) {
        NSUInteger k = (NSUInteger)(end - (char *)[data bytes]);
        char *line = strndup([data bytes], k);

        [data replaceBytesInRange:NSMakeRange(0, k + 1) withBytes:NULL length:0];
        if (line)
            [quick client:self line:line];
        free(line);
    }
    [self release];
}
@end

@implementation QuickView
- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _back = [[PDToolButton buttonWithGlyph:@"chevron-left" label:nil target:self action:@selector(back:)] retain];
    _next = [[PDToolButton buttonWithGlyph:@"chevron-right" label:nil target:self action:@selector(next:)] retain];
    _full = [[PDToolButton buttonWithGlyph:@"maximize-2" label:nil target:self action:@selector(full:)] retain];
    _open = [[PDToolButton buttonWithGlyph:@"external-link" label:NSLocalizedString(@"Open", @"") target:self action:@selector(open:)] retain];
    show = [[CLShowView alloc] initWithFrame:[self bounds]];
    show.drags = show.plays = YES;
    [show setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [self addSubview:show];
    top = [[CLFloat alloc] initWithFrame:NSZeroRect];
    top.buttons = @[ _back, _next, _full, _open ];
    top.fixed = YES;
    [self addSubview:top];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }         // sonst zeichnet AppKit nur uns neu und die Ampel darüber fehlt
- (BOOL)isCovered { return [top shown] > 0; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    [self sync];                        // auch ins Vollbild und zurück
}
- (void)sync
{
    BOOL full = ([[self window] styleMask] & NSWindowStyleMaskFullScreen) != 0;
    NSString *detail = [show detail], *path = [show path];

    if (count > 1)
        detail = [detail length] ? [NSString stringWithFormat:NSLocalizedString(@"%d of %d   %@", @""), number, count, detail] : [NSString stringWithFormat:NSLocalizedString(@"%d of %d", @""), number, count];
    _back->hidden = _next->hidden = count < 2;
    [_full->glyph release];
    _full->glyph = [full ? @"minimize-2" : @"maximize-2" copy];
    top.title = path ? [[NSFileManager defaultManager] displayNameAtPath:path] : nil;
    top.detail = detail;
    top.film = [show onDark];
    top.alone = [show what] == CLShowMovie;     // die Bedienung des Films enthält den Weg zurück
    [top refresh];
}
- (void)back:(id)s { [quick tell:@"step -1"]; }
- (void)next:(id)s { [quick tell:@"step 1"]; }
- (void)open:(id)s
{
    [quick tell:@"open"];
    [quick hide];
}
- (void)full:(id)s { [[self window] toggleFullScreen:nil]; }
- (void)mouseDown:(NSEvent *)e { [[self window] performWindowDragWithEvent:e]; }
@end

@implementation Quick

- (void)idle { [NSApp terminate:nil]; }
- (void)rest                            // von jetzt an zählt die Zeit ohne Arbeit
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(idle) object:nil];
    if (!_shown)
        [self performSelector:@selector(idle) withObject:nil afterDelay:IDLE];
}
- (void)tell:(NSString *)line { [_owner say:line]; }
- (void)hide
{
    _owner = nil;
    if (_shown) {
        _shown = NO;
        if ([_window styleMask] & NSWindowStyleMaskFullScreen)
            [_window toggleFullScreen:nil];
        [_window orderOut:nil];
    }
    [_view->top rest];
    [_view->show close];
    [self rest];
}

- (void)fit                             // Neues ist da: Fenster passend zum Inhalt, die Mitte bleibt, wo sie war
{
    NSRect screen = [[_window screen] ?: [NSScreen mainScreen] visibleFrame], f;
    NSSize s;

    if (_owner == nil || [_window styleMask] & NSWindowStyleMaskFullScreen) {
        [_view sync];
        [_view setNeedsDisplay:YES];
        return;
    }
    s = [_view->show wishIn:NSMakeSize(floor(NSWidth(screen) * .8), floor(NSHeight(screen) * .82))];
    if (_shown)
        _middle = NSMakePoint(NSMidX([_window frame]), NSMidY([_window frame]));
    f = NSMakeRect(floor(_middle.x - s.width / 2), floor(_middle.y - s.height / 2), s.width, s.height);
    f.origin.x = MAX(NSMinX(screen) + 8, MIN(NSMinX(f), NSMaxX(screen) - NSWidth(f) - 8));
    f.origin.y = MAX(NSMinY(screen) + 8, MIN(NSMinY(f), NSMaxY(screen) - NSHeight(f) - 8));
    [_window setFrame:f display:_shown];
    [_view sync];
    [_window setBackgroundColor:[_view->show onDark] ? [NSColor blackColor] : PDContent()];
    if (!_shown) {
        _shown = YES;
        [_window orderFront:nil];
    }
    [_view setNeedsDisplay:YES];
}
- (void)client:(Client *)c line:(char *)line
{
    char *what = cl_quick_field(&line), *f[7] = { 0 };

    if (!strcmp(what, "hide")) {
        if (c == _owner)
            [self hide];
        return;
    }
    if (strcmp(what, "show"))
        return;
    for (int i = 0; i < 7; i++)
        if ((f[i] = cl_quick_field(&line)) == NULL)
            return;
    NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:f[0] length:strlen(f[0])];
    if (_owner && _owner != c)
        [_owner say:@"closed"];
    _owner = c;
    [self rest];
    _asker = NSMakeRect(atof(f[1]), atof(f[2]), atof(f[3]), atof(f[4]));
    if (!_shown) {
        NSRect screen = [[NSScreen mainScreen] visibleFrame];

        _middle = NSMakePoint(NSMidX(screen), NSMidY(screen));
    }
    _view->number = atoi(f[5]);
    _view->count = atoi(f[6]);
    _fitted = NO;
    [_view->show openPath:path];
    [_view sync];
}
- (void)gone:(Client *)c
{
    if (c == _owner)
        [self hide];
    [_clients removeObject:c];
}

- (BOOL)windowShouldClose:(NSWindow *)w
{
    [self tell:@"closed"];
    [self hide];
    return NO;
}

- (BOOL)serve
{
    struct sockaddr_un a = { .sun_family = AF_UNIX };
    int fd, probe;

    if (!cl_quick_place(a.sun_path, sizeof a.sun_path, true) || (fd = socket(AF_UNIX, SOCK_STREAM, 0)) < 0)
        return NO;
    if ((probe = socket(AF_UNIX, SOCK_STREAM, 0)) >= 0) {       // läuft schon eins? Dann ist dieses überflüssig
        BOOL there = connect(probe, (struct sockaddr *)&a, sizeof a) == 0;

        close(probe);
        if (there) {
            close(fd);
            return NO;
        }
    }
    unlink(a.sun_path);
    if (bind(fd, (struct sockaddr *)&a, sizeof a) || listen(fd, 8)) {
        close(fd);
        return NO;
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    _listen = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_listen, ^{
        int n = accept(fd, NULL, NULL), on = 1;
        Client *c;

        if (n < 0)
            return;
        fcntl(n, F_SETFD, FD_CLOEXEC);
        fcntl(n, F_SETFL, O_NONBLOCK);
        setsockopt(n, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
        c = [[[Client alloc] init] autorelease];
        c->fd = n;
        c->data = [[NSMutableData alloc] init];
        c->source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)n, 0, dispatch_get_main_queue());
        __block Client *plain = c;      // behalten nur in _clients
        dispatch_source_set_event_handler(c->source, ^{ [plain read]; });
        dispatch_source_set_cancel_handler(c->source, ^{ close(n); });
        [_clients addObject:c];
        dispatch_resume(c->source);
    });
    dispatch_resume(_listen);
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    __block Quick *me = self;

    _clients = [[NSMutableArray alloc] init];
    _window = [PDMakeWindow(NSMakeSize(640, 480), NSMakeSize(420, 220), 0, self) retain];
    [_window setTitle:@"com.clokeos.nofocus.quicklook"];
    [_window setLevel:NSFloatingWindowLevel];
    _view = [[QuickView alloc] initWithFrame:[[_window contentView] bounds]];
    _view->show.changed = ^{
        BOOL ready = [me->_view->show ready];

        if (!me->_shown || (ready && !me->_fitted)) {
            me->_fitted = ready;
            [me fit];
        } else
            [me->_view sync];
    };
    [_window setContentView:_view];
    PDStandardMenus(NSLocalizedString(@"Quick Look", @""), NULL);
    if (![self serve]) {
        [NSApp terminate:nil];
        return;
    }
    [self rest];
}
@end

int main(void)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];

    signal(SIGPIPE, SIG_IGN);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    quick = [[Quick alloc] init];
    [NSApp setDelegate:quick];
    [NSApp run];
    [pool release];
    return 0;
}
