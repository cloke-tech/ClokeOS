// CLAsk.m - siehe CLAsk.h
#import "CLAsk.h"
#import "CLField.h"
#import "CLGlass.h"
#import "CLSymbols.h"

#define W 360
#define TEXT_X 82
#define EDGE 22

static BOOL darkNow(void)
{
    return CLGlobalPref(@"AppleInterfaceStyle") != nil;
}

// in Zeilen zerlegt; PDs AppKit misst mehrzeiligen Text nicht zuverlässig
static NSArray *lines(NSString *text, NSDictionary *look, CGFloat width)
{
    NSMutableArray *out = [NSMutableArray array];
    NSString *line = @"";

    for (NSString *word in [text ?: @"" componentsSeparatedByString:@" "]) {
        NSString *longer = [line length] > 0 ? [NSString stringWithFormat:@"%@ %@", line, word] : word;

        if ([line length] > 0 && [longer sizeWithAttributes:look].width > width) {
            [out addObject:line];
            line = word;
        } else {
            line = longer;
        }
    }
    if ([line length] > 0)
        [out addObject:line];
    return out;
}

void CLDialogGone(NSWindow *dialog)
{
    NSWindow *m = [NSApp mainWindow];

    if (m != nil && m != dialog && [m isVisible] && ![m isKeyWindow])
        [m makeKeyWindow];
}

@implementation CLAsk {
    NSString *_question, *_message, *_symbol, *_go, *_cancel;
    NSColor *_color;
    BOOL _destructive, _closed;
    NSRect _goRect, _cancelRect;
    void (^_done)(BOOL);
}

- (void)dealloc
{
    [_question release]; [_message release]; [_symbol release]; [_go release]; [_cancel release]; [_color release]; [_done release];
    [super dealloc];
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (NSDictionary *)questionLook
{
    return @{ NSFontAttributeName: CLFont(13, 600), NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:darkNow() ? .94 : .1 alpha:1] };
}

- (NSDictionary *)messageLook
{
    return @{ NSFontAttributeName: CLFont(12, 400), NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:darkNow() ? .66 : .38 alpha:1] };
}

- (CGFloat)textHeight
{
    CGFloat width = W - TEXT_X - EDGE;

    return 17 * [lines(_question, [self questionLook], width) count] + 6 + 16 * [lines(_message, [self messageLook], width) count];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    CGFloat y = 28, by = NSHeight(b) - 28 - 20, width = W - TEXT_X - EDGE;

    CLDrawSheet(b);
    CLDrawTile(NSMakeRect(EDGE, 26, 46, 46), _color, _symbol, darkNow() ? CLDark : 0);
    for (NSString *line in lines(_question, [self questionLook], width)) {
        [line drawAtPoint:NSMakePoint(TEXT_X, y) withAttributes:[self questionLook]];
        y += 17;
    }
    y += 6;
    for (NSString *line in lines(_message, [self messageLook], width)) {
        [line drawAtPoint:NSMakePoint(TEXT_X, y) withAttributes:[self messageLook]];
        y += 16;
    }
    _goRect = CLDrawSheetButton(_go, NSWidth(b) - EDGE, by, YES,
                                _destructive ? [NSColor colorWithCalibratedRed:.88 green:.27 blue:.24 alpha:1] : nil, YES);
    _cancelRect = _cancel != nil ? CLDrawSheetButton(_cancel, NSMinX(_goRect) - 10, by, NO, nil, YES) : NSZeroRect;
}

- (void)setMessage:(NSString *)message
{
    if ([_message isEqualToString:message])
        return;
    [_message release];
    _message = [message copy];
    [self setNeedsDisplay:YES];
}

- (void)dismiss
{
    NSWindow *w = [[self window] retain];

    if (_closed) {
        [w release];
        return;
    }
    _closed = YES;
    [_done release];
    _done = nil;
    [w close];          // nicht nur ausblenden: Sonst erbt das nächste Fenster an derselben Speicherstelle Größe und Bild von diesem
    CLDialogGone(w);
    [w autorelease];
    [w autorelease];    // die Referenz aus ask:
}

- (void)answer:(BOOL)yes
{
    void (^done)(BOOL) = [_done retain];

    if (done == nil)
        return;
    [[self retain] autorelease];
    [self dismiss];
    done(yes);
    [done release];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    if (NSPointInRect(p, _goRect))
        [self answer:YES];
    else if (NSPointInRect(p, _cancelRect))
        [self answer:NO];
}

- (void)keyDown:(NSEvent *)event
{
    unichar c = [[event characters] length] > 0 ? [[event characters] characterAtIndex:0] : 0;

    if (c == '\r' || c == 3)
        [self answer:YES];
    else if (c == 27)
        [self answer:NO];
}

+ (CLAsk *)ask:(NSString *)question message:(NSString *)message symbol:(NSString *)symbol color:(NSString *)color
            go:(NSString *)go destructive:(BOOL)destructive cancel:(NSString *)cancel done:(void (^)(BOOL))done
{
    CLAsk *v = [[[CLAsk alloc] initWithFrame:NSMakeRect(0, 0, W, 160)] autorelease];
    NSRect screen = [[NSScreen mainScreen] visibleFrame], frame;
    CGFloat h;
    NSWindow *w;

    v->_question = [question copy];
    v->_message = [message copy];
    v->_symbol = [symbol copy];
    v->_color = [CLTileColor(color) retain];
    v->_go = [go copy];
    v->_cancel = [cancel copy];
    v->_destructive = destructive;
    v->_done = [done copy];
    h = MAX(28 + [v textHeight], 72) + 24 + 28 + 20;
    frame = NSMakeRect(floor(NSMidX(screen) - W / 2), floor(NSMaxY(screen) - NSHeight(screen) * .24 - h), W, h);
    w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSTitledWindowMask | NSFullSizeContentViewWindowMask
                                      backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setTitle:question];
    [w setTitlebarAppearsTransparent:YES];
    [w setTitleVisibility:NSWindowTitleHidden];
    [w setLevel:NSFloatingWindowLevel];
    [w setFrame:frame display:NO];
    [w setContentView:v];
    [v setFrame:NSMakeRect(0, 0, W, h)];
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:v];
    return v;
}

@end
