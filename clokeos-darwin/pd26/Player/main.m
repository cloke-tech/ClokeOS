// main.m - ClokeOS Player: Filme, Musik und Discs, ein Fenster je Datei, das Bild füllt das ganze Fenster (Kern: pd26/media)
#import <AppKit/AppKit.h>
#import <DiskArbitration/DiskArbitration.h>
#import "PDUtility.h"
#import "clokediscs.h"
#import "clokespawn.h"
#import "CLDiscView.h"
#import "CLAsk.h"
#import <crt_externs.h>
#import <sys/wait.h>

__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "1";

@interface PlayerController : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate> {
    DASessionRef _drives;
    NSMutableArray *_windows;
    NSMenu *_titles, *_chapters, *_angles;
    BOOL _asked;
}
- (void)openPath:(NSString *)path;
- (NSSize)fitting:(NSSize)film;            // so groß wird ein Fenster für ein Bild dieser Größe
- (void)closeDisk:(DADiskRef)disk;
- (void)dropped:(id<NSDraggingInfo>)info;
@end

@interface DropView : CLMediaView
@end
@implementation DropView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info { [(PlayerController *)[NSApp delegate] dropped:info]; return YES; }
@end

@interface DiscView : CLDiscView {
@public
    NSSize shape;                   // dafür ist das Fenster gemacht
}
@end
@implementation DiscView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return NSDragOperationCopy; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info { [(PlayerController *)[NSApp delegate] dropped:info]; return YES; }
@end

// Vor dem Auswerfen lässt der Player die Disc los. Ist sie weg, schließt sich ihr Fenster
static DADissenterRef leaving(DADiskRef disk, void *player) { [(PlayerController *)player closeDisk:disk]; cl_settle(5); return NULL; }
static void gone(DADiskRef disk, void *player) { [(PlayerController *)player closeDisk:disk]; }

// Der Helfer bekommt keine unserer offenen Dateien mit, sonst hielte er die Disc selbst fest
static void throwOut(const char *device)
{
    char *argv[] = { "/usr/bin/open", "--eject", (char *)device, NULL };
    posix_spawn_file_actions_t files;
    posix_spawnattr_t how;
    pid_t pid;

    ClokeSpawnFiles(&files);
    ClokeSpawnAttr(&how, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (posix_spawn(&pid, argv[0], &files, &how, argv, *_NSGetEnviron()) == 0)
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ int s; waitpid(pid, &s, 0); });
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&how);
}

@implementation PlayerController

- (void)watchDrives
{
    if (_drives != NULL || (_drives = DASessionCreate(NULL)) == NULL)
        return;
    DARegisterDiskEjectApprovalCallback(_drives, NULL, leaving, self);
    DARegisterDiskDisappearedCallback(_drives, NULL, gone, self);
    DASessionScheduleWithRunLoop(_drives, CFRunLoopGetMain(), kCFRunLoopCommonModes);
}

- (void)closeDisk:(DADiskRef)disk
{
    NSString *device = [NSString stringWithFormat:@"/dev/r%s", DADiskGetBSDName(disk) ?: ""];

    for (NSWindow *w in [[_windows copy] autorelease])
        if ([[(CLMediaView *)[w contentView] path] isEqualToString:device])
            [w close];
}

// die erste Disc in einem Laufwerk, die noch nicht offen ist
- (NSString *)discToPlay
{
    for (NSDictionary *d in ClokeDiscs()) {
        BOOL open = [d[@"kind"] isEqualToString:@"data"];

        for (NSWindow *w in _windows)
            open |= [[(CLMediaView *)[w contentView] path] isEqualToString:d[@"device"]];
        if (!open)
            return d[@"device"];
    }
    return nil;
}

- (void)openDisc:(id)sender
{
    NSString *device = [self discToPlay];

    if (device != nil)
        [self openPath:device];
}

- (CLMediaView *)front
{
    NSWindow *w = [NSApp keyWindow] ?: [_windows lastObject];

    return [[w contentView] isKindOfClass:[CLMediaView class]] ? (CLMediaView *)[w contentView] : nil;
}

- (DiscView *)disc { return [[self front] isKindOfClass:[DiscView class]] ? (DiscView *)[self front] : nil; }

- (void)dropped:(id<NSDraggingInfo>)info
{
    for (NSString *p in [[info draggingPasteboard] propertyListForType:NSFilenamesPboardType])
        [self openPath:p];
}

- (void)openPath:(NSString *)path
{
    BOOL disc = [CLDiscView isDisc:path];
    CLMediaView *view = [[[(disc ? [DiscView class] : [DropView class]) alloc] initWithFrame:NSMakeRect(0, 0, 640, 360)] autorelease];
    NSString *why = nil;
    NSSize s;
    NSWindow *w;
    CLFloat *top;

    for (NSWindow *o in _windows)       // dieselbe Disc nicht zweimal
        if (disc && [[(CLMediaView *)[o contentView] path] isEqualToString:path]) {
            [o makeKeyAndOrderFront:nil];
            return;
        }
    if (![view openPath:path error:&why]) {
        [CLAsk ask:[NSString stringWithFormat:NSLocalizedString(@"“%@” could not be opened.", @""), [path lastPathComponent]] message:why ?: @"" symbol:@"film" color:@"purple"
                go:NSLocalizedString(@"OK", @"") destructive:NO cancel:nil done:^(BOOL yes) {
            if ([_windows count] == 0)
                [NSApp terminate:nil];
        }];
        return;
    }
    s = [view pictureSize];
    if (s.width > 0)
        s = [self fitting:s];
    else
        s = disc ? [self fitting:NSMakeSize(1024, 576)] : NSMakeSize(420, 520);
    top = [[[CLFloat alloc] initWithFrame:NSZeroRect] autorelease];
    top.film = top.alone = YES;
    top.title = disc || [view pictureSize].width > 0 ? [view title] : nil;      // bei Musik steht der Titel schon da
    if (disc && [(CLDiscView *)view inDrive])
        top.buttons = @[ [PDToolButton buttonWithGlyph:@"eject" label:nil target:self action:@selector(eject:)] ];
    [view addSubview:top];
    w = PDMakeWindow(s, NSMakeSize(360, 220), 22 * ([_windows count] % 6), self);
    [w setContentView:view];
    [w setTitle:[view title]];
    [w setBackgroundColor:[NSColor blackColor]];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    [_windows addObject:w];
    if (disc && [(CLDiscView *)view inDrive])
        [self watchDrives];
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:view];
    if (![path hasPrefix:@"/dev/"])
        [[NSDocumentController sharedDocumentController] noteNewRecentDocumentURL:[NSURL fileURLWithPath:path]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged:) name:CLMediaChanged object:view];
    [view togglePlay:nil];
}

- (NSSize)fitting:(NSSize)film
{
    NSSize screen = [[NSScreen mainScreen] visibleFrame].size;
    CGFloat k = MAX(MIN(1, MIN(screen.width * .8 / film.width, screen.height * .8 / film.height)), MIN(1.5, 420 / film.width));

    return NSMakeSize(round(film.width * k), round(film.height * k));
}

// ---- Discs ----

// Was auf der Disc ist, zeigt sich erst beim Lesen, und Menüs haben oft ein anderes Seitenverhältnis als der Film: das Fenster geht mit,
// um seine Mitte herum und so hoch, wie es war
- (void)discChanged:(DiscView *)v
{
    NSWindow *w = [v window];
    CLFloat *top = [CLFloat in:w];
    NSSize want = [v wantedSize], was = v->shape, s;
    NSRect f = [w frame], screen = [[w screen] ?: [NSScreen mainScreen] visibleFrame];

    if (![[v title] isEqualToString:[w title]]) {
        [w setTitle:[v title]];
        top.title = [v title];
        [top refresh];
    }
    if (w == nil || want.width <= 0 || ([w styleMask] & NSFullScreenWindowMask))
        return;
    if (was.width > 0 && fabs(want.width / want.height - was.width / was.height) < .02)
        return;
    v->shape = want;
    if ([v disc]->kind == CL_CD)
        s = NSMakeSize(want.width, MIN(want.height, NSHeight(screen) * .9));
    else {
        CGFloat h = was.width > 0 ? MIN(NSHeight(f), NSWidth(screen) * .9 * want.height / want.width) : [self fitting:want].height;

        s = NSMakeSize(round(h * want.width / want.height), h);
    }
    f = NSMakeRect(round(NSMidX(f) - s.width / 2), round(NSMidY(f) - s.height / 2), s.width, s.height);
    if (was.width <= 0 && [v disc]->kind != CL_CD && [v inDrive] && CFPreferencesGetAppBooleanValue(CFSTR("FullScreen"), CFSTR("org.clokeos.discs"), NULL))
        [v performSelector:@selector(toggleFullScreen:) withObject:nil afterDelay:.1];
    f.origin.x = MAX(NSMinX(screen), MIN(NSMinX(f), NSMaxX(screen) - NSWidth(f)));
    f.origin.y = MAX(NSMinY(screen), MIN(NSMinY(f), NSMaxY(screen) - NSHeight(f)));
    [w setFrame:f display:YES];
}
- (void)windowDidExitFullScreen:(NSNotification *)note
{
    if ([[[note object] contentView] isKindOfClass:[DiscView class]])
        [self discChanged:(DiscView *)[[note object] contentView]];
}

- (void)mediaChanged:(NSNotification *)note
{
    if ([[note object] isKindOfClass:[DiscView class]])
        [self discChanged:[note object]];
    [self menusChanged];
}

// PDs AppKit prüft die Menüs nur, solange Ereignisse kommen. Steht danach alles still, bliebe in der Menüleiste der alte Stand
- (void)menusChanged
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateMenus) object:nil];
    for (int i = 0; i < 2; i++)
        [self performSelector:@selector(updateMenus) withObject:nil afterDelay:.3 + .6 * i];
}
- (void)updateMenus { [[NSApp mainMenu] update]; }
- (void)windowDidBecomeKey:(NSNotification *)note { [self menusChanged]; }

- (void)discMenu:(id)s { [[self disc] discMenu:s]; }
- (void)topMenu:(id)s { [[self disc] topMenu:s]; }
- (void)nextPart:(id)s { [[self disc] skipForward:nil]; }
- (void)previousPart:(id)s { [[self disc] skipBack:nil]; }

- (void)eject:(id)sender
{
    CLMediaView *v = [sender isKindOfClass:[NSMenuItem class]] ? [self front] : nil;
    NSString *path;

    for (NSWindow *w in _windows)       // der Knopf im Fenster
        if (v == nil && [[(CLMediaView *)[w contentView] path] hasPrefix:@"/dev/"])
            v = (CLMediaView *)[w contentView];
    path = [[[v path] retain] autorelease];
    if (![path hasPrefix:@"/dev/"])
        return;
    [[v window] close];                 // dann liest niemand mehr
    throwOut([path fileSystemRepresentation]);
}

- (IBAction)openDocument:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];

    [panel setAllowsMultipleSelection:YES];
    [panel setCanChooseDirectories:YES];        // eine DVD oder Blu-ray als Ordner
    if ([panel runModal] == NSModalResponseOK)
        for (NSURL *u in [panel URLs])
            [self openPath:[u path]];
}

- (void)windowWillClose:(NSNotification *)note
{
    NSWindow *w = [note object];

    [[NSNotificationCenter defaultCenter] removeObserver:self name:CLMediaChanged object:[w contentView]];
    if ([[w contentView] isKindOfClass:[CLMediaView class]])
        [(CLMediaView *)[w contentView] close];
    [[w retain] autorelease];
    [_windows removeObject:w];
    [self menusChanged];
    [self performSelector:@selector(quitWhenDone) withObject:nil afterDelay:.1];
}

// AppKit sieht erst beim nächsten Ereignis nach, und nach einer entnommenen Disc kommt keins mehr
- (void)quitWhenDone
{
    if ([_windows count] == 0)
        [NSApp terminate:nil];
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
    if (menu == _titles)
        [[self disc] addTitlesTo:menu];
    else if (menu == _chapters)
        [[self disc] addChaptersTo:menu];
    else if (menu == _angles)
        [[self disc] addAnglesTo:menu];
    else
        [[self front] addTracksTo:menu];
    if ([menu numberOfItems] == 0)
        [[menu addItemWithTitle:NSLocalizedString(@"None", @"") action:NULL keyEquivalent:@""] setEnabled:NO];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    SEL a = [item action];
    int kind = [self disc] ? [[self disc] disc]->kind : 0;

    if (a == @selector(discMenu:) || a == @selector(topMenu:))
        return kind > CL_CD;
    if (a == @selector(nextPart:) || a == @selector(previousPart:)) {
        [item setTitle:a == @selector(nextPart:) ? (kind == CL_CD ? NSLocalizedString(@"Next Track", @"") : NSLocalizedString(@"Next Chapter", @""))
                                                 : (kind == CL_CD ? NSLocalizedString(@"Previous Track", @"") : NSLocalizedString(@"Previous Chapter", @""))];
        return kind > 0;
    }
    if (a == @selector(eject:))
        return [[[self front] path] hasPrefix:@"/dev/"];
    if (a == @selector(openDisc:))
        return [self discToPlay] != nil;
    return a == @selector(openDocument:) || [self front] != nil;
}

- (NSMenu *)list:(NSString *)name in:(NSMenu *)menu
{
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];

    [m setDelegate:self];
    [PDAddItem(menu, name, NULL, @"", 0) setSubmenu:m];
    return m;
}
- (void)play:(id)s { [[self front] togglePlay:s]; }
- (void)back:(id)s { [[self front] skipBack:s]; }
- (void)forward:(id)s { [[self front] skipForward:s]; }
- (void)mute:(id)s { [[self front] toggleMute:s]; }
- (void)full:(id)s { [[self front] toggleFullScreen:s]; }

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSArray *args = [[NSProcessInfo processInfo] arguments];
    NSMenu *window, *main = PDStandardMenus(NSLocalizedString(@"Player", @""), &window), *file = PDAddMenu(main, NSLocalizedString(@"File", @"")), *play = PDAddMenu(main, NSLocalizedString(@"Playback", @""));
    NSMenu *view = PDAddMenu(main, NSLocalizedString(@"View", @"")), *disc = PDAddMenu(main, NSLocalizedString(@"Disc", @"")), *tracks = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    [PDAddItem(file, NSLocalizedString(@"Open…", @""), @selector(openDocument:), @"o", 0) setTarget:self];
    [PDAddItem(file, NSLocalizedString(@"Open Disc", @""), @selector(openDisc:), @"o", NSShiftKeyMask | NSCommandKeyMask) setTarget:self];
    PDAddItem(file, NSLocalizedString(@"Close", @""), @selector(performClose:), @"w", 0);
    [file addItem:[NSMenuItem separatorItem]];
    [PDAddItem(file, NSLocalizedString(@"Eject Disc", @""), @selector(eject:), @"e", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Play or Pause", @""), @selector(play:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Back 10 Seconds", @""), @selector(back:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Forward 10 Seconds", @""), @selector(forward:), @"", 0) setTarget:self];
    [PDAddItem(play, NSLocalizedString(@"Mute", @""), @selector(mute:), @"", 0) setTarget:self];
    [play addItem:[NSMenuItem separatorItem]];
    [tracks setDelegate:(id)self];
    [PDAddItem(play, NSLocalizedString(@"Audio and Subtitles", @""), NULL, @"", 0) setSubmenu:tracks];
    [PDAddItem(view, NSLocalizedString(@"Enter Full Screen", @""), @selector(full:), @"f", NSControlKeyMask | NSCommandKeyMask) setTarget:self];
    [PDAddItem(disc, NSLocalizedString(@"Disc Menu", @""), @selector(discMenu:), @"d", 0) setTarget:self];
    [PDAddItem(disc, NSLocalizedString(@"Top Menu", @""), @selector(topMenu:), @"d", NSShiftKeyMask | NSCommandKeyMask) setTarget:self];
    [disc addItem:[NSMenuItem separatorItem]];
    [PDAddItem(disc, NSLocalizedString(@"Next Chapter", @""), @selector(nextPart:), [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey], 0) setTarget:self];
    [PDAddItem(disc, NSLocalizedString(@"Previous Chapter", @""), @selector(previousPart:), [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey], 0) setTarget:self];
    [disc addItem:[NSMenuItem separatorItem]];
    _titles = [self list:NSLocalizedString(@"Titles", @"") in:disc];
    _chapters = [self list:NSLocalizedString(@"Chapters", @"") in:disc];
    _angles = [self list:NSLocalizedString(@"Angles", @"") in:disc];
    [PDAddItem(main, NSLocalizedString(@"Window", @""), NULL, @"", 0) setSubmenu:window];
    [NSApp setMainMenu:main];
    _windows = [[NSMutableArray alloc] init];
    for (NSUInteger i = 1; i < [args count]; i++)
        if (![args[i] hasPrefix:@"-"])
            [self application:NSApp openFile:args[i]];
    if (!_asked)
        [self openDisc:nil];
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
