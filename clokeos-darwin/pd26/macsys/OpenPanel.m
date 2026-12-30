// OpenPanel.m - siehe OpenPanel.h; aussehen wie glass/CLAsk
#import "OpenPanel.h"
#import "CLAsk.h"
#import "CLField.h"
#import "CLGlass.h"
#import "CLSymbols.h"
#include <crt_externs.h>
#include <fcntl.h>
#include <sys/wait.h>
#include "clokespawn.h"

#define W 360
#define TEXT_X 82
#define EDGE 22

static BOOL darkNow(void) { return CLGlobalPref(@"AppleInterfaceStyle") != nil; }

@interface OpenPanel : NSView
@property (copy) NSString *title, *message, *symbol, *go, *cancel;
@property (strong) NSColor *color;
@property (strong) CLField *field;
@property (copy) void (^answer)(BOOL yes);
@property (strong) NSWindow *shown;      // hält das Fenster: ohne Besitzer gibt ARC es frei, es bleibt sichtbar, bekommt aber keine Klicks mehr
@property double value;
@end

@implementation OpenPanel {
    NSRect _goRect, _cancelRect;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (NSDictionary *)look:(BOOL)strong
{
    CGFloat white = darkNow() ? (strong ? .94 : .66) : (strong ? .1 : .38);
    return @{ NSFontAttributeName : CLFont(strong ? 13 : 12, strong ? 600 : 400), NSForegroundColorAttributeName : [NSColor colorWithCalibratedWhite:white alpha:1] };
}

// in Zeilen zerlegt; PDs AppKit misst mehrzeiligen Text nicht zuverlässig
static NSArray *lines(NSString *text, NSDictionary *look)
{
    NSMutableArray *out = [NSMutableArray array];
    NSString *line = @"";
    for (NSString *word in [text ?: @"" componentsSeparatedByString:@" "]) {
        NSString *longer = line.length ? [NSString stringWithFormat:@"%@ %@", line, word] : word;
        if (line.length && [longer sizeWithAttributes:look].width > W - TEXT_X - EDGE) {
            [out addObject:line];
            line = word;
        } else {
            line = longer;
        }
    }
    if (line.length) [out addObject:line];
    return out;
}

- (CGFloat)height
{
    CGFloat text = 28 + 17 * lines(self.title, [self look:YES]).count + (self.message ? 6 + 16 * lines(self.message, [self look:NO]).count : 0);
    return MAX(text + (self.field ? 12 + 26 : 12 + 6), 72) + (self.go || self.cancel ? 22 + 28 : 0) + 20;
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = self.bounds;
    CGFloat y = 28, by = NSHeight(b) - 28 - 20;
    CLDrawSheet(b);
    CLDrawTile(NSMakeRect(EDGE, 26, 46, 46), self.color, self.symbol, darkNow() ? CLDark : 0);
    for (NSString *l in lines(self.title, [self look:YES])) {
        [l drawAtPoint:NSMakePoint(TEXT_X, y) withAttributes:[self look:YES]];
        y += 17;
    }
    if (self.message) y += 6;
    for (NSString *l in lines(self.message, [self look:NO])) {
        [l drawAtPoint:NSMakePoint(TEXT_X, y) withAttributes:[self look:NO]];
        y += 16;
    }
    if (!self.field) {
        NSRect bar = NSMakeRect(TEXT_X, y + 12, W - TEXT_X - EDGE, 6);
        [[NSColor colorWithCalibratedWhite:darkNow() ? 1 : 0 alpha:.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3] fill];
        bar.size.width = MAX(6, NSWidth(bar) * MIN(1, self.value));
        [CLAccent() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3] fill];
    }
    _goRect = self.go ? CLDrawSheetButton(self.go, NSWidth(b) - EDGE, by, YES, nil, YES) : NSZeroRect;
    _cancelRect = self.cancel ? CLDrawSheetButton(self.cancel, self.go ? NSMinX(_goRect) - 10 : NSWidth(b) - EDGE, by, NO, nil, YES) : NSZeroRect;
}

- (void)reply:(BOOL)yes
{
    void (^answer)(BOOL) = self.answer;
    self.answer = nil;
    if (answer) answer(yes);
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    if (NSPointInRect(p, _goRect)) [self reply:YES];
    else if (NSPointInRect(p, _cancelRect)) [self reply:NO];
}

- (void)keyDown:(NSEvent *)e
{
    unichar c = e.characters.length ? [e.characters characterAtIndex:0] : 0;
    if (c == 27 && self.cancel) [self reply:NO];
    else if ((c == '\r' || c == 3) && self.go) [self reply:YES];
}

- (void)open
{
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat h = [self height];
    NSRect frame = NSMakeRect(floor(NSMidX(screen) - W / 2), floor(NSMaxY(screen) - NSHeight(screen) * .24 - h), W, h);
    NSWindow *w = self.shown = [[NSWindow alloc] initWithContentRect:frame styleMask:NSTitledWindowMask | NSFullSizeContentViewWindowMask
                                                backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.title = self.title;
    w.titlebarAppearsTransparent = YES;
    w.titleVisibility = NSWindowTitleHidden;
    w.level = NSFloatingWindowLevel;
    [w setFrame:frame display:NO];
    w.contentView = self;
    self.frame = NSMakeRect(0, 0, W, h);
    if (self.field) {
        [self.field place:NSMakeRect(TEXT_X, h - 20 - 28 - 22 - 26, W - TEXT_X - EDGE, 26)];
        [self addSubview:self.field];
    }
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:self];
    [self.field focus];
}

- (void)shut
{
    [self.shown close];
    self.shown = nil;
}
@end

static void onMain(void (^block)(void)) { dispatch_async(dispatch_get_main_queue(), block); }

BOOL OpenAsk(NSString *question, NSString *message, NSString *symbol, NSString *color, NSString *go, NSString *cancel)
{
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    __block BOOL answer = NO;
    onMain(^{
        [CLAsk ask:question message:message symbol:symbol color:color go:go destructive:NO cancel:cancel done:^(BOOL yes) {
            answer = yes;
            dispatch_semaphore_signal(answered);
        }];
    });
    dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
    return answer;
}

NSString *OpenPassword(NSString *question, NSString *message, NSString *go, NSString *cancel)
{
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    __block NSString *text = nil;
    __block OpenPanel *panel;       // hält das Fenster bis zur Antwort
    onMain(^{
        OpenPanel *p = panel = [[OpenPanel alloc] initWithFrame:NSMakeRect(0, 0, W, 160)];
        p.title = question;
        p.message = message;
        p.symbol = @"lock";
        p.color = CLTileColor(@"graphite");
        p.go = go;
        p.cancel = cancel;
        p.field = [[CLField alloc] initWithFrame:NSMakeRect(0, 0, 200, 26) secure:YES];
        __weak OpenPanel *weak = p;
        p.field.submit = ^{ [weak reply:YES]; };
        p.field.cancel = ^{ [weak reply:NO]; };
        p.answer = ^(BOOL yes) {
            text = yes ? [weak.field.text copy] : nil;
            [weak shut];
            dispatch_semaphore_signal(answered);
        };
        [p open];
    });
    dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
    dispatch_sync(dispatch_get_main_queue(), ^{ panel = nil; });
    return text;
}

NSArray<NSString *> *OpenWork(NSString *title, NSString *symbol, NSString *color, NSString *cancel,
                              NSString *tool, NSArray<NSString *> *arguments, NSString *input)
{
    NSMutableArray *rest = [NSMutableArray array];
    const char *argv[arguments.count + 2];
    int in[2], out[2];
    pid_t pid = 0;
    argv[0] = tool.fileSystemRepresentation;
    for (NSUInteger i = 0; i < arguments.count; i++) argv[i + 1] = arguments[i].UTF8String;
    argv[arguments.count + 1] = NULL;
    if (pipe(in) != 0) return rest;
    if (pipe(out) != 0) { close(in[0]); close(in[1]); return rest; }
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attr;
    posix_spawn_file_actions_init(&files);
    ClokeSpawnAttr(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);       // sonst endet das Lesen unten nicht, siehe include/clokerun.h
    posix_spawn_file_actions_adddup2(&files, in[0], 0);
    posix_spawn_file_actions_adddup2(&files, out[1], 1);
    posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
    int error = posix_spawn(&pid, argv[0], &files, &attr, (char *const *)argv, *_NSGetEnviron());
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attr);
    close(in[0]);
    close(out[1]);
    fcntl(in[1], F_SETNOSIGPIPE, 1);
    if (!error && input) dprintf(in[1], "%s\n", input.UTF8String);
    close(in[1]);
    if (error) { close(out[0]); return rest; }

    __block OpenPanel *panel = nil;
    __block BOOL over = NO;
    __block double value = 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 6 / 10), dispatch_get_main_queue(), ^{
        if (over) return;
        panel = [[OpenPanel alloc] initWithFrame:NSMakeRect(0, 0, W, 120)];
        panel.title = title;
        panel.symbol = symbol;
        panel.color = CLTileColor(color);
        panel.cancel = cancel;
        panel.value = value;
        panel.answer = ^(BOOL yes) { kill(pid, SIGTERM); };
        [panel open];
    });
    FILE *f = fdopen(out[0], "r");
    char *line = NULL;
    size_t room = 0;
    ssize_t n;
    while (f && (n = getline(&line, &room, f)) > 0) {
        int part;
        if (line[n - 1] == '\n') line[n - 1] = 0;
        if (sscanf(line, "PROGRESS %d", &part) == 1)
            onMain(^{ value = part / 1000.0; panel.value = value; [panel setNeedsDisplay:YES]; });
        else if (line[0])
            [rest addObject:[NSString stringWithUTF8String:line] ?: @""];
    }
    free(line);
    if (f) fclose(f);
    int status;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    dispatch_sync(dispatch_get_main_queue(), ^{ over = YES; [panel shut]; panel = nil; });
    return rest;
}
