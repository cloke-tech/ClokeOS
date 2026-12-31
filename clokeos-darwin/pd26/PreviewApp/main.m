// main.m - ClokeOS Vorschau: Bilder, PDF, Bücher, Office-Dateien und 3D-Teile ansehen; Bilder und PDF auch bearbeiten (ohne ARC)
//
// Ein Fenster je Datei (PVWindow). Gerechnet wird in eigenen Prozessen, /Library/ClokeOS/Preview/clokeos-pdf und …/Media/cmedia.
#import "PVActions.h"
#include "clthumb.h"

__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "1";

@interface PVApp : NSObject <NSApplicationDelegate, PVOwner> {
    NSMutableArray *_windows;
    BOOL _asked, _leaving;
}
@end

@implementation PVApp

- (PVWindow *)front
{
    NSWindow *k = [NSApp keyWindow] ?: [NSApp mainWindow];

    for (PVWindow *w in _windows)
        if (w->window == k)
            return w;
    return [_windows count] == 1 ? _windows[0] : nil;
}
- (PVWindow *)make
{
    PVWindow *w = [[[PVWindow alloc] initWithOwner:self offset:22 * ([_windows count] % 6)] autorelease];

    [_windows addObject:w];
    return w;
}

// ---- öffnen ----

- (void)openFiles:(NSArray *)paths
{
    NSMutableArray *pictures = [NSMutableArray array], *rest = [NSMutableArray array];

    for (NSString *p in paths) {
        cl_show k = cl_show_kind([p fileSystemRepresentation]);
        BOOL known = NO;

        for (PVWindow *w in _windows)   // schon offen: nach vorn
            if (w->path && [w->path isEqualToString:p]) {
                [w->window makeKeyAndOrderFront:nil];
                known = YES;
            }
        if (!known)
            [k == CL_SHOW_PICTURE || k == CL_SHOW_VECTOR ? pictures : rest addObject:p];
    }
    if ([pictures count] > 1) {         // mehrere Bilder auf einmal: ein Fenster, sie stehen in der Seitenleiste
        [[self make] openAll:pictures];
        [pictures removeAllObjects];
    }
    [rest addObjectsFromArray:pictures];
    for (NSString *p in rest)
        [[self make] open:p];
    for (NSString *p in paths)
        [[NSDocumentController sharedDocumentController] noteNewRecentDocumentURL:[NSURL fileURLWithPath:p]];
}
- (BOOL)application:(NSApplication *)app openFile:(NSString *)path
{
    _asked = YES;
    [self openFiles:@[ path ]];
    return YES;
}
- (void)application:(NSApplication *)app openFiles:(NSArray *)paths
{
    _asked = YES;
    [self openFiles:paths];
    [app replyToOpenOrPrint:NSApplicationDelegateReplySuccess];
}
- (void)openDocument:(id)sender
{
    PVWindow *w = [self front];
    NSArray *a = PVRunPanel(@{ @"purpose": @"open", @"files": @YES, @"multiple": @YES, @"title": NSLocalizedString(@"Open", @""), @"directory": [w ? w->path : nil stringByDeletingLastPathComponent] ?: @"" });

    if ([a count])
        [self openFiles:a];
    else if ([_windows count] == 0)
        [NSApp terminate:nil];
}
- (void)openRecent:(NSMenuItem *)i { [self openFiles:@[ [i representedObject] ]]; }
- (void)clearRecent:(id)sender { [[NSDocumentController sharedDocumentController] clearRecentDocuments:sender]; }
- (void)newFromClipboard:(id)sender
{
    NSString *f = PVClipboardPicture();
    int w = 0, h = 0;
    uint8_t *px = f ? CLReadPicture(f, 0, &w, &h) : NULL;

    if (px == NULL) {
        NSBeep();
        return;
    }
    CLPremultiply(px, w, h);
    [[self make] openPicture:[[[PVPicture alloc] initWithPixels:(pv_image){ px, w, h }] autorelease]];
}
- (void)closed:(PVWindow *)w
{
    [[w retain] autorelease];
    [_windows removeObject:w];
}

// ---- Menüs ----

- (void)menuNeedsUpdate:(NSMenu *)menu  // zuletzt geöffnet
{
    [menu removeAllItems];
    for (NSURL *u in [[NSDocumentController sharedDocumentController] recentDocumentURLs]) {
        if (![u isFileURL] || ![[NSFileManager defaultManager] fileExistsAtPath:[u path]])
            continue;
        NSMenuItem *i = [menu addItemWithTitle:[[u path] lastPathComponent] action:@selector(openRecent:) keyEquivalent:@""];
        [i setTarget:self];
        [i setRepresentedObject:[u path]];
        if ([menu numberOfItems] >= 12)
            break;
    }
    if ([menu numberOfItems]) {
        [menu addItem:[NSMenuItem separatorItem]];
        [[menu addItemWithTitle:NSLocalizedString(@"Clear Menu", @"") action:@selector(clearRecent:) keyEquivalent:@""] setTarget:self];
    } else
        [[menu addItemWithTitle:NSLocalizedString(@"None", @"") action:NULL keyEquivalent:@""] setEnabled:NO];
}
static BOOL own(SEL a) { return a == @selector(openDocument:) || a == @selector(openRecent:) || a == @selector(clearRecent:) || a == @selector(newFromClipboard:); }
- (id)typing                            // ein Textfeld, in dem gerade geschrieben wird, bekommt die Befehle der Zwischenablage zuerst
{
    id r = [[NSApp keyWindow] firstResponder];

    return [r isKindOfClass:[NSText class]] ? r : nil;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    PVWindow *w = [self front];
    id t = [self typing];

    if (t && [t respondsToSelector:[item action]])
        return ![t respondsToSelector:@selector(validateMenuItem:)] || [t validateMenuItem:item];
    if ([NSApp modalWindow])            // erst den offenen Dateidialog beantworten
        return NO;
    if (own([item action]))
        return YES;
    return w && [w can:[item action] item:item];
}
- (void)act:(SEL)a with:(id)sender
{
    id t = [self typing];

    if (t && [t respondsToSelector:a])
        [t performSelector:a withObject:sender];
    else if ([NSApp modalWindow] == nil)
        [[self front] performSelector:a withObject:sender];
}
// alles Übrige tut das vordere Fenster
#define PASS(name) - (void)name:(id)sender { [self act:@selector(name:) with:sender]; }
PASS(closeWindow) PASS(saveDocument) PASS(saveAs) PASS(exportAs) PASS(showInFundus) PASS(showInfo)
PASS(undo) PASS(redo) PASS(cut) PASS(copy) PASS(paste) PASS(delete) PASS(selectAll) PASS(focusFind) PASS(findNext) PASS(findPrevious)
PASS(toggleSide) PASS(toggleMark) PASS(zoomIn) PASS(zoomOut) PASS(actualSize) PASS(zoomToFit) PASS(zoomToWidth) PASS(toggleWire)
PASS(previous) PASS(next) PASS(firstPage) PASS(lastPage) PASS(goToPage)
PASS(turnLeft) PASS(turnRight) PASS(flipAcross) PASS(flipDown) PASS(crop) PASS(uncrop) PASS(adjustColor) PASS(adjustSize) PASS(pickTool)
PASS(insertBlank) PASS(insertFile) PASS(extractPages) PASS(deletePages) PASS(setWallpaper)
- (void)full:(id)sender
{
    PVWindow *w = [self front];

    if (w)
        [w->window toggleFullScreen:sender];
}

- (void)add:(NSMenu *)m title:(NSString *)title action:(SEL)a key:(NSString *)key mods:(NSUInteger)mods { [PDAddItem(m, title, a, key, mods ? mods | NSCommandKeyMask : 0) setTarget:self]; }
- (void)buildMenus
{
    static const struct { int tool; const char *name; } tools[] = { { CLToolHighlight, N_("Highlight") }, { CLToolUnderline, N_("Underline") }, { CLToolStrikeout, N_("Strikethrough") }, { CLToolInk, N_("Draw") },
        { CLToolRect, N_("Rectangle") }, { CLToolOval, N_("Oval") }, { CLToolLine, N_("Line") }, { CLToolArrow, N_("Arrow") }, { CLToolText, N_("Text") }, { CLToolNote, N_("Note") }, { CLToolWords, N_("Edit Text") },
        { CLToolRedact, N_("Redact") } };
    NSUInteger shift = NSShiftKeyMask, alt = NSAlternateKeyMask, ctrl = NSControlKeyMask;
    NSMenu *window, *main = PDStandardMenus(NSLocalizedString(@"Preview", @""), &window), *file = PDAddMenu(main, NSLocalizedString(@"File", @"")), *edit = PDAddMenu(main, NSLocalizedString(@"Edit", @""));
    NSMenu *view = PDAddMenu(main, NSLocalizedString(@"View", @"")), *go = PDAddMenu(main, NSLocalizedString(@"Go", @"")), *work = PDAddMenu(main, NSLocalizedString(@"Tools", @""));
    NSMenu *recent = [[[NSMenu alloc] initWithTitle:@""] autorelease], *mark = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    NSString *left = [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey], *right = [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey];

    [self add:file title:NSLocalizedString(@"Open…", @"") action:@selector(openDocument:) key:@"o" mods:0];
    [recent setDelegate:(id)self];
    [PDAddItem(file, NSLocalizedString(@"Open Recent", @""), NULL, @"", 0) setSubmenu:recent];
    [self add:file title:NSLocalizedString(@"New from Clipboard", @"") action:@selector(newFromClipboard:) key:@"n" mods:0];
    [file addItem:[NSMenuItem separatorItem]];
    [self add:file title:NSLocalizedString(@"Close", @"") action:@selector(closeWindow:) key:@"w" mods:0];
    [self add:file title:NSLocalizedString(@"Save", @"") action:@selector(saveDocument:) key:@"s" mods:0];
    [self add:file title:NSLocalizedString(@"Save As…", @"") action:@selector(saveAs:) key:@"s" mods:shift];
    [self add:file title:NSLocalizedString(@"Export…", @"") action:@selector(exportAs:) key:@"e" mods:0];
    [file addItem:[NSMenuItem separatorItem]];
    [self add:file title:NSLocalizedString(@"Show in Fundus", @"") action:@selector(showInFundus:) key:@"" mods:0];
    [self add:file title:NSLocalizedString(@"Info", @"") action:@selector(showInfo:) key:@"i" mods:0];

    [self add:edit title:NSLocalizedString(@"Undo", @"") action:@selector(undo:) key:@"z" mods:0];
    [self add:edit title:NSLocalizedString(@"Redo", @"") action:@selector(redo:) key:@"z" mods:shift];
    [edit addItem:[NSMenuItem separatorItem]];
    [self add:edit title:NSLocalizedString(@"Cut", @"") action:@selector(cut:) key:@"x" mods:0];
    [self add:edit title:NSLocalizedString(@"Copy", @"") action:@selector(copy:) key:@"c" mods:0];
    [self add:edit title:NSLocalizedString(@"Paste", @"") action:@selector(paste:) key:@"v" mods:0];
    [self add:edit title:NSLocalizedString(@"Delete", @"") action:@selector(delete:) key:@"" mods:0];
    [self add:edit title:NSLocalizedString(@"Select All", @"") action:@selector(selectAll:) key:@"a" mods:0];
    [edit addItem:[NSMenuItem separatorItem]];
    [self add:edit title:NSLocalizedString(@"Find…", @"") action:@selector(focusFind:) key:@"f" mods:0];
    [self add:edit title:NSLocalizedString(@"Find Next", @"") action:@selector(findNext:) key:@"g" mods:0];
    [self add:edit title:NSLocalizedString(@"Find Previous", @"") action:@selector(findPrevious:) key:@"g" mods:shift];

    [self add:view title:NSLocalizedString(@"Show Sidebar", @"") action:@selector(toggleSide:) key:@"s" mods:alt];
    [self add:view title:NSLocalizedString(@"Show Markup Toolbar", @"") action:@selector(toggleMark:) key:@"a" mods:shift];
    [view addItem:[NSMenuItem separatorItem]];
    [self add:view title:NSLocalizedString(@"Zoom In", @"") action:@selector(zoomIn:) key:@"+" mods:0];
    [self add:view title:NSLocalizedString(@"Zoom Out", @"") action:@selector(zoomOut:) key:@"-" mods:0];
    [self add:view title:NSLocalizedString(@"Actual Size", @"") action:@selector(actualSize:) key:@"0" mods:0];
    [self add:view title:NSLocalizedString(@"Zoom to Fit", @"") action:@selector(zoomToFit:) key:@"9" mods:0];
    [self add:view title:NSLocalizedString(@"Page Width", @"") action:@selector(zoomToWidth:) key:@"8" mods:0];
    [view addItem:[NSMenuItem separatorItem]];
    [self add:view title:NSLocalizedString(@"Wireframe", @"") action:@selector(toggleWire:) key:@"" mods:0];
    [self add:view title:NSLocalizedString(@"Enter Full Screen", @"") action:@selector(full:) key:@"f" mods:ctrl];

    [self add:go title:NSLocalizedString(@"Previous", @"") action:@selector(previous:) key:left mods:0];
    [self add:go title:NSLocalizedString(@"Next", @"") action:@selector(next:) key:right mods:0];
    [self add:go title:NSLocalizedString(@"First Page", @"") action:@selector(firstPage:) key:left mods:alt];
    [self add:go title:NSLocalizedString(@"Last Page", @"") action:@selector(lastPage:) key:right mods:alt];
    [go addItem:[NSMenuItem separatorItem]];
    [self add:go title:NSLocalizedString(@"Go to Page…", @"") action:@selector(goToPage:) key:@"g" mods:alt];

    for (size_t i = 0; i < sizeof tools / sizeof tools[0]; i++) {
        NSMenuItem *t = PDAddItem(mark, NSLocalizedString([NSString stringWithUTF8String:tools[i].name], @""), @selector(pickTool:), @"", 0);

        [t setTarget:self];
        [t setTag:tools[i].tool];
    }
    [PDAddItem(work, NSLocalizedString(@"Markup", @""), NULL, @"", 0) setSubmenu:mark];
    [work addItem:[NSMenuItem separatorItem]];
    [self add:work title:NSLocalizedString(@"Rotate Left", @"") action:@selector(turnLeft:) key:@"l" mods:0];
    [self add:work title:NSLocalizedString(@"Rotate Right", @"") action:@selector(turnRight:) key:@"r" mods:0];
    [self add:work title:NSLocalizedString(@"Flip Horizontal", @"") action:@selector(flipAcross:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Flip Vertical", @"") action:@selector(flipDown:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Crop", @"") action:@selector(crop:) key:@"k" mods:0];
    [self add:work title:NSLocalizedString(@"Remove Crop", @"") action:@selector(uncrop:) key:@"" mods:0];
    [work addItem:[NSMenuItem separatorItem]];
    [self add:work title:NSLocalizedString(@"Adjust Color…", @"") action:@selector(adjustColor:) key:@"c" mods:alt];
    [self add:work title:NSLocalizedString(@"Adjust Size…", @"") action:@selector(adjustSize:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Set as Wallpaper", @"") action:@selector(setWallpaper:) key:@"" mods:0];
    [work addItem:[NSMenuItem separatorItem]];
    [self add:work title:NSLocalizedString(@"Insert Blank Page", @"") action:@selector(insertBlank:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Insert from File…", @"") action:@selector(insertFile:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Save Pages as New Document…", @"") action:@selector(extractPages:) key:@"" mods:0];
    [self add:work title:NSLocalizedString(@"Delete Page", @"") action:@selector(deletePages:) key:@"" mods:0];
    [PDAddItem(main, NSLocalizedString(@"Window", @""), NULL, @"", 0) setSubmenu:window];
    [NSApp setMainMenu:main];
}

// ---- Anfang und Ende ----

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSArray *args = [[NSProcessInfo processInfo] arguments];
    NSMutableArray *files = [NSMutableArray array];
    char here[4096];

    [self buildMenus];
    _windows = _windows ?: [[NSMutableArray alloc] init];
    for (NSUInteger i = 1; i < [args count]; i++)
        if (![args[i] hasPrefix:@"-"] && !_asked)
            [files addObject:[args[i] isAbsolutePath] || !getcwd(here, sizeof here) ? args[i] : [[NSString stringWithUTF8String:here] stringByAppendingPathComponent:args[i]]];
    if ([files count])
        [self application:NSApp openFiles:files];
    [NSApp activateIgnoringOtherApps:YES];
    [self performSelector:@selector(ask) withObject:nil afterDelay:.4];
}
- (void)applicationWillFinishLaunching:(NSNotification *)note { _windows = _windows ?: [[NSMutableArray alloc] init]; }
- (void)ask
{
    if (!_asked && [_windows count] == 0)
        [self openDocument:nil];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app
{
    for (PVWindow *w in _windows)
        if ([w dirty]) {                // eins nach dem anderen fragen, danach noch einmal beenden
            if (_leaving)
                return NSTerminateCancel;
            _leaving = YES;
            [w leave:^(BOOL go) {
                _leaving = NO;
                if (!go)
                    return;
                [w->window close];
                [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
            }];
            return NSTerminateCancel;
        }
    return NSTerminateNow;
}
@end

int main(int argc, const char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];

    [app setDelegate:[[PVApp alloc] init]];
    [app run];
    [pool release];
    return 0;
}
