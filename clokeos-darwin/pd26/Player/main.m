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

    if (![view openPath:path error:&why]) {
        CLAsk(nil, [NSString stringWithFormat:NSLocalizedString(@"“%@” could not be opened.", @""), [path lastPathComponent]], why ?: @"", @[ NSLocalizedString(@"OK", @"") ], NULL);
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
    NSMenu *window, *main = PDStandardMenus(NSLocalizedString(@"Player", @""), &window), *m = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"File", @"")] autorelease];
    NSArray *play = @[ @[ @"Play or Pause", @"play:", @" " ], @[ @"Back 10 Seconds", @"back:", @"" ], @[ @"Forward 10 Seconds", @"forward:", @"" ], @[ @"Mute", @"mute:", @"" ] ];
    NSMenuItem *item;

    // Ablage gleich hinter dem Programmmenü, danach Wiedergabe
    item = [[[NSMenuItem alloc] initWithTitle:[m title] action:NULL keyEquivalent:@""] autorelease];
    [item setSubmenu:m];
    [main insertItem:item atIndex:1];
    [PDAddItem(m, NSLocalizedString(@"Open…", @""), @selector(openDocument:), @"o", NSCommandKeyMask) setTarget:self];
    PDAddItem(m, NSLocalizedString(@"Close", @""), @selector(performClose:), @"w", NSCommandKeyMask);
    m = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"Playback", @"")] autorelease];
    item = [[[NSMenuItem alloc] initWithTitle:[m title] action:NULL keyEquivalent:@""] autorelease];
    [item setSubmenu:m];
    [main insertItem:item atIndex:2];
    (void)@[ NSLocalizedString(@"Play or Pause", @""), NSLocalizedString(@"Back 10 Seconds", @""), NSLocalizedString(@"Forward 10 Seconds", @""), NSLocalizedString(@"Mute", @"") ];
    for (NSArray *p in play)
        [PDAddItem(m, NSLocalizedString(p[0], @""), NSSelectorFromString(p[1]), p[2], 0) setTarget:self];
    [m addItem:[NSMenuItem separatorItem]];
    item = PDAddItem(m, NSLocalizedString(@"Audio and Subtitles", @""), NULL, @"", 0);
    [item setSubmenu:[[[NSMenu alloc] initWithTitle:@""] autorelease]];
    [[item submenu] setDelegate:(id)self];
    [m addItem:[NSMenuItem separatorItem]];
    [PDAddItem(m, NSLocalizedString(@"Enter Full Screen", @""), @selector(full:), @"f", NSCommandKeyMask | NSControlKeyMask) setTarget:self];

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
