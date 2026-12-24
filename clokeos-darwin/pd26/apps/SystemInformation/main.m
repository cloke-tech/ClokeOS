/*
 * main.m - System Information: the hardware and software report behind About PureDarwin's More Info.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import <AppKit/AppKit.h>
#import "CLGlass.h"
#import "PDUtility.h"
#import "CLSymbols.h"

@interface NSWindow (PDTitlebarBand)
- (void)_pdSetTitlebarBandHeight:(CGFloat)height;
@end
#import "Report.h"

#define SIDE_W 200
#define SIDE_TOP 60
#define TB_H 52
#define ROW_H 28
#define LINE_H 17
#define KEY_W 170
#define PAD 20
#define LINE_SCROLL 24

// greys follow the appearance, light value to dark value after the demo's dark windows
static NSColor *grey(int v)
{
    static const int dark[][2] = {
        { 0x1b, 0xe6 }, { 0x4a, 0xc8 }, { 0x6e, 0xa0 }, { 0x8a, 0x96 }, { 0xec, 0x26 }, { 0xc4, 0x55 },
        { 0xfa, 0x3a }, { 0xe2, 0x14 }, { 0xd6, 0x14 },
    };
    int night = v;

    for (unsigned i = 0; i < sizeof(dark) / sizeof(dark[0]); i++)
        if (dark[i][0] == v)
            night = dark[i][1];
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        return [NSColor colorWithCalibratedWhite:([a _isDark] ? night : v) / 255.0 alpha:1];
    }];
}

static BOOL darkNow(void)
{
    return [[NSAppearance currentDrawingAppearance] _isDark];
}

static NSFont *font(NSString *name, CGFloat size)
{
    NSFont *f = [NSFont fontWithName:name size:size];

    return f != nil ? f : [NSFont systemFontOfSize:size];
}

@interface ReportView : NSView {
    NSArray *_report;
    NSMutableDictionary *_built;
    NSUInteger _current;
    CGFloat _scroll;
    CGFloat _contentHeight;
}
- (void)reload;
@end

// das Zeichen eines Abschnitts auf farbigem Grund, wie in den Einstellungen
static void drawSectionIcon(NSUInteger i, NSRect r)
{
    static NSString *const look[][2] = { { @"laptop", @"purple" }, { @"monitor", @"pink" }, { @"memory-stick", @"teal" }, { @"circuit-board", @"orange" },
                                         { @"usb", @"blue" }, { @"hard-drive", @"gray" }, { @"network", @"green" }, { @"layers", @"indigo" }, { @"puzzle", @"brown" } };

    CLDrawTile(r, CLTileColor(look[i % 9][1]), look[i % 9][0], PDGlass());
}

@implementation ReportView

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [self reload];
    return self;
}

- (void)dealloc
{
    [_report release];
    [_built release];
    [super dealloc];
}

- (void)reload
{
    [_report release];
    _report = [PDReportSections() retain];
    [_built release];
    _built = [[NSMutableDictionary alloc] init];
    [self setNeedsDisplay:YES];
}

// a section's groups, gathered the first time it is shown and kept until Refresh
- (NSArray *)groupsAt:(NSUInteger)i
{
    NSString *name = _report[i][@"name"];
    NSArray *groups = _built[name];

    if (groups == nil) {
        groups = ((PDReportBuilder)_report[i][@"build"])();
        _built[name] = groups ?: @[];
    }
    return groups;
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (NSRect)mainRect
{
    NSRect b = [self bounds];

    return NSMakeRect(SIDE_W + 1, TB_H + 1, NSWidth(b) - SIDE_W - 1, NSHeight(b) - TB_H - 1);
}

- (void)drawSidebar
{
    NSDictionary *head = @{ NSFontAttributeName: font(@"Inter-SemiBold", 11), NSForegroundColorAttributeName: grey(0x8a) };
    NSDictionary *row = @{ NSFontAttributeName: font(@"Inter-Regular", 13), NSForegroundColorAttributeName: grey(0x1b) };
    CGFloat y = SIDE_TOP;
    NSUInteger i;

    PDDrawSidebar(NSMakeRect(0, 0, SIDE_W, NSHeight([self bounds])));
    [NSLocalizedString(@"Report", @"") drawAtPoint:NSMakePoint(18, y) withAttributes:head];
    y += 18;
    for (i = 0; i < [_report count]; i++) {
        NSRect r = NSMakeRect(10, y, SIDE_W - 20, ROW_H);

        if (i == _current) {
            PDDrawSelection(r, NO);
        }
        drawSectionIcon(i, NSMakeRect(NSMinX(r) + 7, NSMinY(r) + 4, 20, 20));
        [_report[i][@"name"] drawAtPoint:NSMakePoint(NSMinX(r) + 35, NSMinY(r) + 6) withAttributes:row];
        y += ROW_H;
    }
}

- (void)drawToolbar
{
    NSRect b = [self bounds];

    [PDContent() setFill];
    NSRectFill(NSMakeRect(SIDE_W + 1, 0, NSWidth(b) - SIDE_W - 1, TB_H + 1));
    [PDLine() setFill];
    NSRectFillUsingOperation(NSMakeRect(SIDE_W + 1, TB_H, NSWidth(b) - SIDE_W - 1, 1), NSCompositeSourceOver);
    PDDrawTitle(_report[_current][@"heading"], nil, NSMakePoint(SIDE_W + 1 + PAD, TB_H / 2), NSWidth(b) - SIDE_W - 2 * PAD, NO);
}

// lines a value needs at the given width, long kernel strings wrap instead of running off
- (int)linesFor:(NSString *)text width:(CGFloat)width attributes:(NSDictionary *)attrs
{
    CGFloat w = [text sizeWithAttributes:attrs].width;

    return MAX(1, MIN(6, (int)ceil(w / MAX(40, width))));
}

- (void)drawReport
{
    NSRect main = [self mainRect];
    NSDictionary *groupTitle = @{ NSFontAttributeName: font(@"Inter-SemiBold", 13), NSForegroundColorAttributeName: grey(0x1b) };
    NSDictionary *key = @{ NSFontAttributeName: font(@"Inter-Regular", 12), NSForegroundColorAttributeName: grey(0x6e) };
    NSDictionary *value = @{ NSFontAttributeName: font(@"Inter-Regular", 12), NSForegroundColorAttributeName: grey(0x1b) };
    NSDictionary *empty = @{ NSFontAttributeName: font(@"Inter-Regular", 12), NSForegroundColorAttributeName: grey(0x8a) };
    NSArray *groups = [self groupsAt:_current];
    CGFloat x = NSMinX(main) + PAD, y = NSMinY(main) + 16 - _scroll;
    CGFloat valueX = x + KEY_W + 12, valueW = NSMaxX(main) - PAD - valueX;

    [PDContent() setFill];
    NSRectFill(main);
    [NSGraphicsContext saveGraphicsState];
    [NSBezierPath clipRect:main];
    if ([groups count] == 0)
        [NSLocalizedString(@"Nothing found.", @"") drawAtPoint:NSMakePoint(x, y) withAttributes:empty];
    for (NSDictionary *g in groups) {
        if (g[@"title"] != nil) {
            [g[@"title"] drawAtPoint:NSMakePoint(x, y) withAttributes:groupTitle];
            y += 22;
        }
        for (NSArray *row in g[@"rows"]) {
            int lines = [self linesFor:row[1] width:valueW attributes:value];
            NSSize size = [row[0] sizeWithAttributes:key];

            [[row[0] stringByAppendingString:@":"] drawAtPoint:NSMakePoint(x + KEY_W - size.width - 4, y) withAttributes:key];
            [row[1] drawInRect:NSMakeRect(valueX, y, valueW, lines * LINE_H) withAttributes:value];
            y += lines * LINE_H;
        }
        y += 14;
    }
    _contentHeight = y + _scroll - NSMinY(main) + 10;
    if (_contentHeight > NSHeight(main)) {
        CGFloat h = MAX(24, NSHeight(main) * NSHeight(main) / _contentHeight);
        CGFloat top = NSMinY(main) + (NSHeight(main) - h) * _scroll / (_contentHeight - NSHeight(main));

        [[NSColor colorWithCalibratedWhite:darkNow() ? 1 : 0 alpha:0.28] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMaxX(main) - 8, top + 2, 5, h - 4) xRadius:2.5 yRadius:2.5] fill];
    }
    [NSGraphicsContext restoreGraphicsState];
}

- (void)drawRect:(NSRect)dirty
{
    [self drawSidebar];
    [self drawToolbar];
    [self drawReport];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger i;

    if (p.x < SIDE_W && p.y >= SIDE_TOP + 18) {
        i = (NSInteger)((p.y - SIDE_TOP - 18) / ROW_H);
        if (i >= 0 && i < (NSInteger)[_report count] && (NSUInteger)i != _current) {
            _current = i;
            _scroll = 0;
            [self setNeedsDisplay:YES];
        }
        return;
    }
    if (p.y < TB_H || (p.x < SIDE_W && p.y < SIDE_TOP))
        [[self window] performWindowDragWithEvent:event];
}

- (void)scrollWheel:(NSEvent *)event
{
    CGFloat max = MAX(0, _contentHeight - NSHeight([self mainRect]));

    _scroll = MIN(MAX(_scroll - CLScrollDelta(event) * LINE_SCROLL, 0), max);
    [self setNeedsDisplay:YES];
}

- (void)keyDown:(NSEvent *)event
{
    unichar c = [[event charactersIgnoringModifiers] length] > 0 ? [[event charactersIgnoringModifiers] characterAtIndex:0] : 0;

    if (c == NSUpArrowFunctionKey && _current > 0)
        _current--;
    else if (c == NSDownArrowFunctionKey && _current + 1 < [_report count])
        _current++;
    else {
        [super keyDown:event];
        return;
    }
    _scroll = 0;
    [self setNeedsDisplay:YES];
}

- (IBAction)refresh:(id)sender
{
    [self reload];
}

@end

@interface InfoController : NSObject {
    NSWindow *_window;
}
@end

@implementation InfoController

// the app quits with its last window, which macOS asks the delegate for
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

static NSMenuItem *addItem(NSMenu *menu, NSString *title, SEL action, NSString *key)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];

    [menu addItem:item];
    [item release];
    return item;
}

static NSMenu *addMenu(NSMenu *mainMenu, NSString *title)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];

    [addItem(mainMenu, title, NULL, @"") setSubmenu:menu];
    [menu release];
    return menu;
}

- (void)buildMenu
{
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenu *app = addMenu(mainMenu, NSLocalizedString(@"System Information", @""));
    NSMenu *file = addMenu(mainMenu, NSLocalizedString(@"File", @""));
    NSMenu *view = addMenu(mainMenu, NSLocalizedString(@"View", @""));
    NSMenu *window = addMenu(mainMenu, NSLocalizedString(@"Window", @""));

    addItem(app, NSLocalizedString(@"Quit System Information", @""), @selector(terminate:), @"q");
    addItem(file, NSLocalizedString(@"Close", @""), @selector(performClose:), @"w");
    addItem(view, NSLocalizedString(@"Refresh", @""), @selector(refresh:), @"r");
    addItem(window, NSLocalizedString(@"Minimize", @""), @selector(performMiniaturize:), @"m");
    addItem(window, NSLocalizedString(@"Zoom", @""), @selector(performZoom:), @"");
    [NSApp setMainMenu:mainMenu];
    [mainMenu release];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect frame = NSMakeRect(0, 0, 780, 520);
    ReportView *view;

    [self buildMenu];
    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask |
                                                    NSResizableWindowMask | NSFullSizeContentViewWindowMask
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    [_window setTitle:@"System Information"];
    [_window setTitlebarAppearsTransparent:YES];
    [_window setTitleVisibility:NSWindowTitleHidden];
    [_window setToolbarStyle:NSWindowToolbarStyleUnified];
    if ([_window respondsToSelector:@selector(_pdSetTitlebarBandHeight:)])
        [_window _pdSetTitlebarBandHeight:TB_H];
    [_window setMinSize:NSMakeSize(520, 320)];
    [_window setDelegate:self];
    view = [[ReportView alloc] initWithFrame:frame];
    [_window setContentView:view];
    [_window makeFirstResponder:view];
    [view release];
    // made at the origin, which is the bottom-left corner under the Dock
    [_window center];
    [_window makeKeyAndOrderFront:nil];
}

- (void)windowWillClose:(NSNotification *)note
{
    [NSApp terminate:self];
}

@end

int main(int argc, const char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];
    InfoController *controller = [[InfoController alloc] init];

    [app setDelegate:controller];
    [app run];
    [controller release];
    [pool release];
    return 0;
}
