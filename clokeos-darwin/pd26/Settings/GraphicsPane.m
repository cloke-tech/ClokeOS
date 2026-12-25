// GraphicsPane.m - was die Seite „Grafik“ liest und auslöst, über das Werkzeug cloke-graphics (pd26/drivers)

#import "GraphicsPane.h"
#import "CLGlass.h"
#import "RunTool.h"
#include <unistd.h>

NSString *const CKGraphicsChangedNotification = @"CKGraphicsChangedNotification";

#define SHEET_W 660
#define SHEET_H 560
#define TEXT_TOP 92
#define TEXT_BOTTOM 60
#define LINE_H 15

static NSColor *grey(int light, int dark, CGFloat alpha)
{
    return [NSColor colorWithCalibratedWhite:([[NSAppearance currentDrawingAppearance] _isDark] ? dark : light) / 255.0 alpha:alpha];
}

static NSDictionary *text(NSString *face, CGFloat size, NSColor *colour)
{
    return @{ NSFontAttributeName: [NSFont fontWithName:face size:size] ?: [NSFont systemFontOfSize:size], NSForegroundColorAttributeName: colour };
}

// Das Werkzeug ändert Systemdateien, deshalb läuft es für angemeldete Verwalter über sudo. CLOKEOS_GRAPHICS_TOOL ersetzt es beim Testen.
static void runTool(NSArray *arguments, BOOL root, void (^line)(NSString *), void (^done)(int))
{
    const char *other = getenv("CLOKEOS_GRAPHICS_TOOL");
    NSArray *tool = @[ other != NULL ? [NSString stringWithUTF8String:other] : @"/usr/bin/cloke-graphics" ];

    if (root && other == NULL && getuid() != 0)
        tool = [@[ @"/usr/bin/sudo", @"-n" ] arrayByAddingObjectsFromArray:tool];
    CKRunTool([tool arrayByAddingObjectsFromArray:arguments], line, done);
}

// NVIDIAs Lizenz aus dem geladenen Paket, zum Lesen und Zustimmen
@interface CKLicenceView : NSView {
@public
    NSArray *_lines;
    NSColor *_accent;
    NSRect _accept, _decline;
    CGFloat _scroll;
    void (^_accepted)(void);
}
@end

@implementation CKLicenceView

- (void)dealloc
{
    [_lines release];
    [_accent release];
    [_accepted release];
    [super dealloc];
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (NSRect)textRect
{
    return NSMakeRect(22, TEXT_TOP, NSWidth([self bounds]) - 44, NSHeight([self bounds]) - TEXT_TOP - TEXT_BOTTOM);
}

- (void)scrollTo:(CGFloat)y
{
    CGFloat most = [_lines count] * LINE_H + 16 - NSHeight([self textRect]);

    _scroll = MAX(0, MIN(y, most));
    [self setNeedsDisplay:YES];
}

- (void)button:(NSRect)r title:(NSString *)title primary:(BOOL)primary
{
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.5, 0.5) xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2];
    NSDictionary *a = text(@"Inter-Medium", 12.5, primary ? [NSColor whiteColor] : grey(0x1b, 0xee, 1));
    NSSize s = [title sizeWithAttributes:a];

    [(primary ? _accent : grey(0xff, 0xff, [[NSAppearance currentDrawingAppearance] _isDark] ? 0.14 : 0.9)) setFill];
    [p fill];
    if (!primary) {
        [grey(0, 0xff, 0.18) setStroke];
        [p setLineWidth:0.75];
        [p stroke];
    }
    [title drawAtPoint:NSMakePoint(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2) withAttributes:a];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds], t = [self textRect];
    NSDictionary *mono = text(@"SourceCodePro-Regular", 11, grey(0x3a, 0xd0, 1));
    CGFloat total = [_lines count] * LINE_H + 16;

    [grey(0xf4, 0x26, 1) setFill];
    NSRectFill(b);
    [NSLocalizedString(@"NVIDIA’s licence", @"") drawAtPoint:NSMakePoint(22, 34) withAttributes:text(@"Inter-SemiBold", 15, grey(0x1b, 0xee, 1))];
    [NSLocalizedString(@"The driver comes from NVIDIA and is not part of ClokeOS. It is installed once you accept NVIDIA’s terms.", @"")
        drawInRect:NSMakeRect(22, 56, NSWidth(b) - 44, 32) withAttributes:text(@"Inter-Regular", 12, grey(0x6e, 0xa0, 1))];

    [grey(0xff, 0x1c, 1) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:t xRadius:8 yRadius:8] fill];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSInsetRect(t, 0, 4));
    for (NSInteger i = MAX(0, (NSInteger)((_scroll - 8) / LINE_H)); i < (NSInteger)[_lines count]; i++) {
        CGFloat y = NSMinY(t) + 8 + i * LINE_H - _scroll;

        if (y > NSMaxY(t))
            break;
        [_lines[i] drawAtPoint:NSMakePoint(NSMinX(t) + 12, y) withAttributes:mono];
    }
    [NSGraphicsContext restoreGraphicsState];
    if (total > NSHeight(t)) {
        CGFloat room = NSHeight(t) - 12, h = MAX(30, room * NSHeight(t) / total);
        CGFloat y = NSMinY(t) + 6 + (room - h) * _scroll / (total - NSHeight(t));

        [grey(0, 0xff, 0.25) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMaxX(t) - 9, y, 5, h) xRadius:2.5 yRadius:2.5] fill];
    }
    _accept = NSMakeRect(NSMaxX(b) - 22 - 120, NSMaxY(b) - 44, 120, 28);
    _decline = NSMakeRect(NSMinX(_accept) - 10 - 110, NSMaxY(b) - 44, 110, 28);
    [self button:_accept title:NSLocalizedString(@"Accept", @"") primary:YES];
    [self button:_decline title:NSLocalizedString(@"Decline", @"") primary:NO];
}

- (void)mouseUp:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    BOOL accept = NSPointInRect(p, _accept);

    if (accept || NSPointInRect(p, _decline)) {
        void (^accepted)(void) = [[_accepted retain] autorelease];

        [[self window] close];
        if (accept)
            accepted();
    }
}

- (void)scrollWheel:(NSEvent *)event
{
    [self scrollTo:_scroll - CLScrollDelta(event) * ([event hasPreciseScrollingDeltas] ? 1 : 3 * LINE_H)];
}

// Tasten blättern nur: Zustimmen soll niemand aus Versehen
- (void)keyDown:(NSEvent *)event
{
    unichar c = [[event charactersIgnoringModifiers] length] > 0 ? [[event charactersIgnoringModifiers] characterAtIndex:0] : 0;
    CGFloat page = NSHeight([self textRect]) - 2 * LINE_H;

    if (c == 27)
        [[self window] close];
    else if (c == NSPageDownFunctionKey || c == ' ')
        [self scrollTo:_scroll + page];
    else if (c == NSPageUpFunctionKey)
        [self scrollTo:_scroll - page];
    else if (c == NSDownArrowFunctionKey)
        [self scrollTo:_scroll + LINE_H];
    else if (c == NSUpArrowFunctionKey)
        [self scrollTo:_scroll - LINE_H];
    else if (c == NSHomeFunctionKey)
        [self scrollTo:0];
    else if (c == NSEndFunctionKey)
        [self scrollTo:CGFLOAT_MAX];
}

@end

// eine Zeile an Leerzeichen so umbrechen, dass sie in die Breite passt
static void wrap(NSString *line, NSUInteger columns, NSMutableArray *into)
{
    while ([line length] > columns) {
        NSRange space = [line rangeOfString:@" " options:NSBackwardsSearch range:NSMakeRange(0, columns)];
        NSUInteger at = space.location != NSNotFound && space.location > 0 ? space.location : columns;

        [into addObject:[line substringToIndex:at]];
        line = [line substringFromIndex:space.location != NSNotFound && space.location > 0 ? at + 1 : at];
    }
    [into addObject:line];
}

@implementation CKGraphics

+ (CKGraphics *)shared
{
    static CKGraphics *one;

    if (one == nil)
        one = [[CKGraphics alloc] init];
    return one;
}

- (NSDictionary *)status { return _status; }
- (NSArray *)gpus { return _gpus; }
- (NSString *)job { return _job; }
- (double)progress { return _progress; }
- (NSString *)message { return _message; }
- (BOOL)needsRestart { return _needsRestart; }

- (void)changed
{
    [[NSNotificationCenter defaultCenter] postNotificationName:CKGraphicsChangedNotification object:self];
}

- (void)setJob:(NSString *)job
{
    [_job autorelease];
    _job = [job copy];
}

- (void)setMessage:(NSString *)message
{
    [_message autorelease];
    _message = [message copy];
}

- (void)takeStatus:(NSDictionary *)d
{
    [_status autorelease];
    _status = [d retain];
    [_gpus autorelease];
    _gpus = [d[@"gpus"] retain];
}

// für den Stand des nächsten Starts braucht es Verwalterrechte, ohne sie kommt der Rest trotzdem
- (void)refreshAsRoot:(BOOL)root
{
    runTool(@[ @"status", @"--json" ], root, ^(NSString *line) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];

        if ([d isKindOfClass:[NSDictionary class]])
            [self takeStatus:d];
    }, ^(int status) {
        if (status != 0 && root) {
            [self refreshAsRoot:NO];
            return;
        }
        if (status != 0 && _status == nil)
            [self setMessage:NSLocalizedString(@"The graphics tool did not answer.", @"")];
        [self changed];
    });
}

- (void)refresh
{
    [self refreshAsRoot:YES];
}

- (void)poll:(NSTimer *)timer
{
    if (_polling || _job != nil || [_gpus count] == 0)
        return;
    _polling = YES;
    runTool(@[ @"perf", @"--json" ], NO, ^(NSString *line) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];

        if ([d isKindOfClass:[NSDictionary class]] && [d[@"gpus"] count] > 0) {
            [_gpus autorelease];
            _gpus = [d[@"gpus"] retain];
        }
    }, ^(int status) {
        _polling = NO;
        [self changed];
    });
}

- (void)watch:(BOOL)on
{
    [_timer invalidate];
    _timer = on ? [NSTimer scheduledTimerWithTimeInterval:4 target:self selector:@selector(poll:) userInfo:nil repeats:YES] : nil;
}

// eine Änderung nach der anderen; ist sie durch, wird der Stand neu gelesen
- (void)run:(NSArray *)arguments job:(NSString *)job restart:(BOOL)restart then:(void (^)(void))next
{
    __block NSString *error = nil;

    if (_job != nil)
        return;
    [self setJob:job];
    [self setMessage:nil];
    _progress = 0;
    [self changed];
    runTool(arguments, YES, ^(NSString *line) {
        NSArray *w = [line componentsSeparatedByString:@" "];

        if ([w count] == 4 && [w[0] isEqualToString:@"progress"]) {
            [self setJob:w[3]];
            _progress = [w[2] doubleValue] > 0 ? MIN(1, [w[1] doubleValue] / [w[2] doubleValue]) : 0;
            [self changed];
        } else if ([line hasPrefix:@"error "]) {
            [error release];
            error = [[line substringFromIndex:6] retain];
        }
    }, ^(int status) {
        [self setJob:nil];
        if (status == 0)
            _needsRestart |= restart;
        else
            [self setMessage:error != nil ? NSLocalizedString(error, @"") : NSLocalizedString(@"Only an administrator can change drivers.", @"")];
        [error release];
        [self changed];
        if (status == 0 && next != nil)
            next();
        else
            [self refresh];
    });
}

- (void)choose:(NSString *)driver
{
    [self run:@[ @"use", driver ] job:@"change" restart:YES then:nil];
}

- (void)download
{
    [self run:@[ @"nvidia", @"download" ] job:@"download" restart:NO then:nil];
}

- (void)showLicenceWithAccent:(NSColor *)accent
{
    NSMutableArray *lines = [NSMutableArray array];

    runTool(@[ @"nvidia", @"licence" ], NO, ^(NSString *line) {
        wrap(line, 88, lines);
    }, ^(int status) {
        NSRect screen = [[NSScreen mainScreen] visibleFrame], frame;
        CGFloat h = MIN(SHEET_H, NSHeight(screen) - 40);
        CKLicenceView *v;
        NSWindow *w;

        if (status != 0 || [lines count] < 10) {
            [self setMessage:NSLocalizedString(@"The licence could not be read.", @"")];
            [self changed];
            return;
        }
        v = [[[CKLicenceView alloc] initWithFrame:NSMakeRect(0, 0, SHEET_W, h)] autorelease];
        v->_lines = [lines copy];
        v->_accent = [accent retain];
        v->_accepted = [^{
            [self run:@[ @"nvidia", @"install", @"--accept-licence" ] job:@"install" restart:NO then:^{
                [self choose:@"nvidia"];
            }];
        } copy];
        frame = NSMakeRect(NSMidX(screen) - SHEET_W / 2, NSMidY(screen) - h / 2, SHEET_W, h);
        w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSTitledWindowMask | NSFullSizeContentViewWindowMask
                                          backing:NSBackingStoreBuffered defer:NO];
        [w setTitle:NSLocalizedString(@"NVIDIA’s licence", @"")];
        [w setTitlebarAppearsTransparent:YES];
        [w setTitleVisibility:NSWindowTitleHidden];
        [w setLevel:NSFloatingWindowLevel];
        // die Ansicht reicht unter die Titelleiste, der Rahmen ist deshalb genau h hoch (wie AccountSheet)
        frame.origin.y += NSHeight([w frame]) - h;
        [w setFrame:frame display:NO];
        [w setContentView:v];
        [v setFrame:NSMakeRect(0, 0, SHEET_W, h)];
        [w makeFirstResponder:v];
        [w makeKeyAndOrderFront:nil];
    });
}

- (void)removeDriver
{
    [self run:@[ @"nvidia", @"remove" ] job:@"change" restart:[_status[@"installed"] boolValue] then:nil];
}

- (void)retry
{
    [self run:@[ @"retry" ] job:@"change" restart:YES then:nil];
}

- (void)setExtraDrivers:(BOOL)on
{
    [self run:@[ @"extra", on ? @"on" : @"off" ] job:@"change" restart:YES then:nil];
}

- (void)setPerformance:(BOOL)on
{
    [self run:@[ @"perf", on ? @"performance" : @"standard" ] job:@"change" restart:NO then:nil];
}

@end
