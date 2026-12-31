// main.m - ClokeOS Player: Filme und Musik, ein Fenster je Datei, das Bild füllt das ganze Fenster (Kern: pd26/media)
#import <AppKit/AppKit.h>
#import "PDUtility.h"
#import "CLMediaView.h"
#import "CLAsk.h"

__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "1";

@interface PlayerController : NSObject <NSApplicationDelegate, NSWindowDelegate> {
    NSMutableArray *_windows;
    BOOL _asked;
}
- (void)openPath:(NSString *)path;
@end

@interface DropView : CLMediaView
@end
@implementation DropView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info
{
    for (NSString *p in [[info draggingPasteboard] propertyListForType:NSFilenamesPboardType])
        [(PlayerController *)[NSApp delegate] openPath:p];
    return YES;
}
@end

@implementation PlayerController

- (CLMediaView *)front
{
    NSWindow *w = [NSApp keyWindow] ?: [_windows lastObject];

    return [[w contentView] isKindOfClass:[CLMediaView class]] ? (CLMediaView *)[w contentView] : nil;
}

- (void)openPath:(NSString *)path
{
    CLMediaView *view = [[[DropView alloc] initWithFrame:NSMakeRect(0, 0, 640, 360)] autorelease];
    NSString *why = nil;
    NSSize s, screen = [[NSScreen mainScreen] visibleFrame].size;
    NSWindow *w;
    CLFloat *top;

    if (![view openPath:path error:&why]) {
        [CLAsk ask:[NSString stringWithFormat:NSLocalizedString(@"“%@” could not be opened.", @""), [path lastPathComponent]] message:why ?: @"" symbol:@"film" color:@"purple"
                go:NSLocalizedString(@"OK", @"") destructive:NO cancel:nil done:^(BOOL yes) {
            if ([_windows count] == 0)
                [NSApp terminate:nil];
        }];
        return;
    }
    s = [view pictureSize];
    if (s.width > 0) {
        CGFloat k = MIN(1, MIN(screen.width * .8 / s.width, screen.height * .8 / s.height));

        k = MAX(k, MIN(1.5, 420 / s.width));
        s = NSMakeSize(round(s.width * k), round(s.height * k));
    } else {
        s = NSMakeSize(420, 520);
    }
    top = [[[CLFloat alloc] initWithFrame:NSZeroRect] autorelease];
    top.film = top.alone = YES;
    top.title = [view pictureSize].width > 0 ? [view title] : nil;      // bei Musik steht der Titel schon da
    [view addSubview:top];
    w = PDMakeWindow(s, NSMakeSize(360, 220), 22 * ([_windows count] % 6), self);
    [w setContentView:view];
    [w setTitle:[view title]];
    [w setBackgroundColor:[NSColor blackColor]];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    [_windows addObject:w];
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:view];
    [[NSDocumentController sharedDocumentController] noteNewRecentDocumentURL:[NSURL fileURLWithPath:path]];
    [view togglePlay:nil];
}

- (IBAction)openDocument:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setAllowsMultipleSelection:YES];
    if ([panel runModal] == NSModalResponseOK)
        for (NSURL *u in [panel URLs])
            [self openPath:[u path]];
}

- (void)windowWillClose:(NSNotification *)note
{
    NSWindow *w = [note object];

    if ([[w contentView] isKindOfClass:[CLMediaView class]])
        [(CLMediaView *)[w contentView] close];
    [[w retain] autorelease];
    [_windows removeObject:w];
}

- (BOOL)application:(NSApplication *)app openFile:(NSString *)path
{
    _asked = YES;
    [self openPath:path];
    return YES;
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    [menu removeAllItems];
    [[self front] addTracksTo:menu];
    if ([menu numberOfItems] == 0)
        [[menu addItemWithTitle:NSLocalizedString(@"None", @"") action:NULL keyEquivalent:@""] setEnabled:NO];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item { return [item action] == @selector(openDocument:) || [self front] != nil; }
- (void)play:(id)s { [[self front] togglePlay:s]; }
- (void)back:(id)s { [[self front] skipBack:s]; }
- (void)forward:(id)s { [[self front] skipForward:s]; }
- (void)mute:(id)s { [[self front] toggleMute:s]; }
- (void)full:(id)s { [[self front] toggleFullScreen:s]; }

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSArray *args = [[NSProcessInfo processInfo] arguments];
    NSMenu *window, *main = PDStandardMenus(NSLocalizedString(@"Player", @""), &window), *file = PDAddMenu(main, NSLocalizedString(@"File", @"")), *play = PDAddMenu(main, NSLocalizedString(@"Playback", @""));
    NSMenu *view = PDAddMenu(main, NSLocalizedString(@"View", @"")), *tracks = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    [PDAddItem(file, NSLocalizedString(@"Open…", @""), @selector(openDocument:), @"o", 0) setTarget:self];
    PDAddItem(file, NSLocalizedString(@"Close", @""), @selector(performClose:), @"w", 0);
    [PDAddItem(play, NSLocalizedString(@"Play or Pause", @""), @selector(play:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Back 10 Seconds", @""), @selector(back:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Forward 10 Seconds", @""), @selector(forward:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Mute", @""), @selector(mute:), @"", 0) setTarget:self];
    [play addItem:[NSMenuItem separatorItem]];
    [tracks setDelegate:(id)self];
    [PDAddItem(play, NSLocalizedString(@"Audio and Subtitles", @""), NULL, @"", 0) setSubmenu:tracks];
    [PDAddItem(view, NSLocalizedString(@"Enter Full Screen", @""), @selector(full:), @"f", NSControlKeyMask) setTarget:self];
    [PDAddItem(main, NSLocalizedString(@"Window", @""), NULL, @"", 0) setSubmenu:window];
    [NSApp setMainMenu:main];
    _windows = [[NSMutableArray alloc] init];
    for (NSUInteger i = 1; i < [args count]; i++)
        if (![args[i] hasPrefix:@"-"])
            [self application:NSApp openFile:args[i]];
    if (!_asked && [_windows count] == 0)
        [self performSelector:@selector(openDocument:) withObject:nil afterDelay:.3];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }

@end

int main(int argc, const char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];
    PlayerController *c = [[PlayerController alloc] init];

    [app setDelegate:c];
    [app run];
    [pool release];
    return 0;
}
