#include <dlfcn.h>
/* Ein NSWindow ohne Titelleiste, dessen Pixel UIKit selbst malt (ios/QuartzCore). Die Ampel liegt über dem Statusleistenstreifen.
 * Der WS-Backend-Puffer ist BGRA vormultipliziert, oben zuerst: gemalt wird ohne Umweg hinein. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include "clkhost.h"
#include <execinfo.h>
#include <signal.h>
#include <unistd.h>

/* Abstürze ins Protokoll des Programms (~/Library/Logs/ClokeOS): Signal und Aufrufkette, dann der normale Tod */
static void crashed(int s, siginfo_t *i, void *u) {
    char b[96]; int n = snprintf(b, sizeof b, "[clokeos-uikit] Signal %d, Adresse %p\n", s, i ? i->si_addr : NULL); write(2, b, (size_t)n);
    void *f[64]; ucontext_t *c = u; (void)c; int k = 0;
#ifdef __arm64__
    f[k++] = (void *)c->uc_mcontext->__ss.__pc; f[k++] = (void *)c->uc_mcontext->__ss.__lr; void **fp = (void **)c->uc_mcontext->__ss.__fp;
#else
    f[k++] = (void *)c->uc_mcontext->__ss.__rip; void **fp = (void **)c->uc_mcontext->__ss.__rbp;
#endif
    for (void **o = NULL; fp && fp > o && !((uintptr_t)fp & 7) && k < 64; o = fp, fp = (void **)fp[0]) f[k++] = fp[1];
    backtrace_symbols_fd(f, k, 2); signal(s, SIG_DFL); raise(s);
}
static void catch_crashes(void) {
    static char st[64 * 1024]; stack_t a = {.ss_sp = st, .ss_size = sizeof st}; sigaltstack(&a, NULL); struct sigaction x = {.sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESETHAND}; x.sa_sigaction = crashed;
    for (int i = 0; i < 5; i++) { int s = (int[]){SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE}[i]; struct sigaction o; if (!sigaction(s, NULL, &o) && o.sa_handler == SIG_DFL) sigaction(s, &x, NULL); }
}

static clkhost_callbacks cb;
static NSWindow *g_win;
static BOOL g_dark, g_inFrame;

@interface NSObject (CLKHostPrivate)
- (void)clokeBeginMove;
- (id)platformWindow;
@end

@interface CLKHostView : NSView { BOOL _touching; } @end
@implementation CLKHostView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSPoint)at:(NSEvent *)e { NSPoint p = [e locationInWindow]; p.y = self.bounds.size.height - p.y; return p; }
- (void)drawRect:(NSRect)r { clkhost_present(); }
- (void)send:(int)phase event:(NSEvent *)e second:(BOOL)s { NSPoint p = [self at:e]; cb.touch(phase, p.x, p.y, [NSProcessInfo processInfo].systemUptime, (int)e.clickCount, e.modifierFlags, s); }
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self at:e];
    if (cb.drags_window(p.x, p.y)) {
        id w = [g_win respondsToSelector:@selector(platformWindow)] ? [(id)g_win platformWindow] : nil;
        if (e.clickCount == 2) [g_win performZoom:nil];
        else if ([w respondsToSelector:@selector(clokeBeginMove)]) [w clokeBeginMove];
        else if ([g_win respondsToSelector:@selector(performWindowDragWithEvent:)]) [g_win performWindowDragWithEvent:e];
        return;
    }
    _touching = YES;
    [self send:CLK_BEGAN event:e second:NO];
}
- (void)mouseDragged:(NSEvent *)e { if (_touching) [self send:CLK_MOVED event:e second:NO]; }
- (void)mouseUp:(NSEvent *)e { if (_touching) { _touching = NO; [self send:CLK_ENDED event:e second:NO]; } }
- (void)rightMouseDown:(NSEvent *)e { [self send:CLK_BEGAN event:e second:YES]; }
- (void)rightMouseUp:(NSEvent *)e { [self send:CLK_ENDED event:e second:YES]; }
- (void)mouseMoved:(NSEvent *)e { NSPoint p = [self at:e]; cb.hover(p.x, p.y); }
- (void)scrollWheel:(NSEvent *)e {
    NSPoint p = [self at:e]; double dx = e.deltaX, dy = e.deltaY;
    if ([e respondsToSelector:@selector(hasPreciseScrollingDeltas)] && e.hasPreciseScrollingDeltas) { dx = e.scrollingDeltaX; dy = e.scrollingDeltaY; }
    else { dx *= 10; dy *= 10; }
    cb.scroll(p.x, p.y, dx, dy);
}
- (void)keyDown:(NSEvent *)e { cb.key(true, e.keyCode, (__bridge CFStringRef)e.characters, (__bridge CFStringRef)e.charactersIgnoringModifiers, e.modifierFlags, e.isARepeat); }
- (void)keyUp:(NSEvent *)e { cb.key(false, e.keyCode, (__bridge CFStringRef)e.characters, (__bridge CFStringRef)e.charactersIgnoringModifiers, e.modifierFlags, false); }
- (void)resetCursorRects {}
@end

@interface CLKHostWindow : NSWindow @end
@implementation CLKHostWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

@interface CLKHostDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate> @end
@implementation CLKHostDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)n { cb.launched(); }
- (void)applicationDidBecomeActive:(NSNotification *)n { cb.active(true); }
- (void)applicationDidResignActive:(NSNotification *)n { cb.active(false); }
- (void)applicationWillTerminate:(NSNotification *)n { cb.terminate(); }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
- (BOOL)application:(NSApplication *)a openFile:(NSString *)f { cb.open((__bridge CFStringRef)[NSURL fileURLWithPath:f].absoluteString); return YES; }
- (void)application:(NSApplication *)a openURLs:(NSArray<NSURL *> *)u { for (NSURL *x in u) cb.open((__bridge CFStringRef)x.absoluteString); }
- (void)windowDidResize:(NSNotification *)n { NSSize s = g_win.contentView.frame.size; cb.resized(s.width, s.height); clkhost_present(); }
- (void)windowWillClose:(NSNotification *)n { [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0]; }
- (void)clkEdit:(NSMenuItem *)m { cb.command([@[@"undo", @"redo", @"cut", @"copy", @"paste", @"selectAll"][(NSUInteger)m.tag] UTF8String]); }
- (void)poll:(NSTimer *)t { BOOL d = clkhost_dark(); if (d != g_dark) { g_dark = d; cb.dark(d); } }
@end

/* AppleInterfaceStyle wie die Systemeinstellung; NSUserDefaults merkt sich den Wert, darum die Datei, sobald sie sich ändert */
bool clkhost_dark(void) {
    static NSDate *stamp; static BOOL dark, known;
    const char *h = getenv("CLOKEOS_HOME");   // echter Benutzerordner; NSHomeDirectory() ist der Datenordner des Programms
    NSString *f = [(h ? @(h) : NSHomeDirectory()) stringByAppendingPathComponent:@"Library/Preferences/.GlobalPreferences.plist"];
    NSDate *m = [[NSFileManager defaultManager] attributesOfItemAtPath:f error:NULL][NSFileModificationDate];
    if (!known || !(m == stamp || [m isEqualToDate:stamp])) {
        stamp = m; known = YES;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:f];
        dark = [d[@"AppleInterfaceStyle"] isEqual:@"Dark"];
        if (!d) { const char *e = getenv("CLOKEOS_DARK"); dark = e && *e == '1'; }
    }
    return dark;
}

static NSMenuItem *item(NSString *t, SEL s, NSString *k, id target, int tag) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:t action:s keyEquivalent:k]; i.target = target; i.tag = tag; return i;
}
static NSMenu *menu(NSString *name, id d) {
    BOOL de = [[NSLocale preferredLanguages].firstObject hasPrefix:@"de"];
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""], *app = [[NSMenu alloc] initWithTitle:name], *ed = [[NSMenu alloc] initWithTitle:de ? @"Bearbeiten" : @"Edit"],
           *win = [[NSMenu alloc] initWithTitle:de ? @"Fenster" : @"Window"];
    [app addItem:item([NSString stringWithFormat:de ? @"Über %@" : @"About %@", name], @selector(orderFrontStandardAboutPanel:), @"", nil, 0)];
    [app addItem:[NSMenuItem separatorItem]];
    [app addItem:item([NSString stringWithFormat:de ? @"%@ ausblenden" : @"Hide %@", name], @selector(hide:), @"h", nil, 0)];
    [app addItem:item([NSString stringWithFormat:de ? @"%@ beenden" : @"Quit %@", name], @selector(terminate:), @"q", nil, 0)];
    NSArray *t = de ? @[@"Widerrufen", @"Wiederholen", @"Ausschneiden", @"Kopieren", @"Einsetzen", @"Alles auswählen"] : @[@"Undo", @"Redo", @"Cut", @"Copy", @"Paste", @"Select All"];
    NSArray *k = @[@"z", @"Z", @"x", @"c", @"v", @"a"];
    for (int i = 0; i < 6; i++) { if (i == 2) [ed addItem:[NSMenuItem separatorItem]]; [ed addItem:item(t[i], @selector(clkEdit:), k[i], d, i)]; }
    [win addItem:item(de ? @"Im Dock ablegen" : @"Minimize", @selector(performMiniaturize:), @"m", nil, 0)];
    [win addItem:item(de ? @"Schließen" : @"Close", @selector(performClose:), @"w", nil, 0)];
    for (NSMenu *m in @[app, ed, win]) { NSMenuItem *i = item(m.title, NULL, @"", nil, 0); i.submenu = m; [bar addItem:i]; }
    return bar;
}

/* AppKit meldet Ausnahmen aus Ereignissen nur und läuft weiter; ein iOS-Programm endet dann */
static void report(id self, SEL s, NSException *e) {
    fprintf(stderr, "*** Terminating app due to uncaught exception '%s', reason: '%s'\n", e.name.UTF8String, e.reason.UTF8String);
    for (NSString *l in e.callStackSymbols) fprintf(stderr, "    %s\n", l.UTF8String); abort();
}
/* AppKits Menüleiste nennt CFBundleName; iOS zeigt überall CFBundleDisplayName. Nur AppKit bekommt hier den Anzeigenamen,
   die App selbst liest weiter ihren eigenen Wert. */
static id (*bundle_info)(id, SEL, NSString *);
static id shown_name(id self, SEL s, NSString *key) {
    Dl_info i;
    if ([key isEqual:@"CFBundleName"] && self == [NSBundle mainBundle] && dladdr(__builtin_return_address(0), &i) && i.dli_fname &&
        strstr(i.dli_fname, "/AppKit.framework/")) {
        id d = bundle_info(self, s, @"CFBundleDisplayName");
        if ([d isKindOfClass:[NSString class]] && [d length]) return d;
    }
    return bundle_info(self, s, key);
}
int clkhost_run(const clkhost_callbacks *c, CFStringRef name) { catch_crashes();
    class_replaceMethod([NSApplication class], @selector(reportException:), (IMP)report, "v@:@");
    cb = *c;
    static CLKHostDelegate *d;
    Method m = class_getInstanceMethod([NSBundle class], @selector(objectForInfoDictionaryKey:));
    if (m) { bundle_info = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)shown_name); }
    NSApplication *app = [NSApplication sharedApplication];
    d = [CLKHostDelegate new];
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];
    app.delegate = d;
    app.mainMenu = menu((__bridge NSString *)name, d);
    g_dark = clkhost_dark();
    [NSTimer scheduledTimerWithTimeInterval:1 target:d selector:@selector(poll:) userInfo:nil repeats:YES];
    [app run];
    return 0;
}

void clkhost_open_window(double w, double h, double minw, double minh, bool resizable, CFStringRef title) {
    NSRect v = [NSScreen mainScreen].visibleFrame;
    h = fmin(h, v.size.height); w = fmin(w, v.size.width);
    NSRect r = NSMakeRect(round(NSMidX(v) - w / 2), round(NSMidY(v) - h / 2), w, h);
    NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView |
                       (resizable ? NSWindowStyleMaskResizable : 0);
    g_win = [[CLKHostWindow alloc] initWithContentRect:r styleMask:style backing:NSBackingStoreBuffered defer:NO];
    g_win.titlebarAppearsTransparent = YES;
    g_win.titleVisibility = NSWindowTitleHidden;
    g_win.title = (__bridge NSString *)title;
    g_win.releasedWhenClosed = NO;
    g_win.contentMinSize = NSMakeSize(minw, minh);
    CLKHostView *view = [[CLKHostView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    g_win.contentView = view;
    g_win.acceptsMouseMovedEvents = YES;
    g_win.delegate = (id)NSApp.delegate;
    [g_win setFrame:r display:NO];
    [g_win makeKeyAndOrderFront:nil];
    [g_win makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    NSSize s = view.frame.size;
    if (s.width != w || s.height != h) cb.resized(s.width, s.height);
}
void clkhost_set_title(CFStringRef t) { g_win.title = (__bridge NSString *)t; }

void clkhost_present(void) {
    if (!g_win || g_inFrame) return;
    CGContextRef c = (CGContextRef)[[g_win graphicsContext] graphicsPort];
    uint32_t *px = c ? CGBitmapContextGetData(c) : NULL;
    if (!px) return;
    g_inFrame = YES;
    int w = (int)CGBitmapContextGetWidth(c), h = (int)CGBitmapContextGetHeight(c);
    CGContextFlush(c);
    cb.render(px, w, h, (int)(CGBitmapContextGetBytesPerRow(c) / 4), clkhost_scale());
    [g_win flushWindow];
    g_inFrame = NO;
}
double clkhost_scale(void) { double s = g_win ? g_win.backingScaleFactor : 1; return s > 0 ? s : 1; }
void clkhost_screen(double *w, double *h) { NSRect v = [NSScreen mainScreen].visibleFrame; *w = v.size.width; *h = v.size.height; }
void clkhost_dark_window(bool dark) { g_win.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]; }
bool clkhost_open_url(CFStringRef u) {
    NSString *s = (__bridge NSString *)u;
    [NSTask launchedTaskWithLaunchPath:@"/usr/bin/open" arguments:@[s]];
    return true;
}
void clkhost_cursor(int kind) { static int now = -1; if (kind == now) return; now = kind; [(kind == 1 ? [NSCursor IBeamCursor] : kind == 2 ? [NSCursor pointingHandCursor] : [NSCursor arrowCursor]) set]; }
CFTypeRef clkhost_paste_copy(CFStringRef type) {
    NSPasteboard *p = [NSPasteboard generalPasteboard]; NSString *t = (__bridge NSString *)type;
    id v = [t isEqualToString:@"text"] ? (id)[p stringForType:NSPasteboardTypeString] : (id)[p dataForType:[t isEqualToString:@"png"] ? NSPasteboardTypePNG : t];
    return v ? CFBridgingRetain(v) : NULL;
}
void clkhost_paste_set(CFStringRef type, CFTypeRef value, bool clear) {
    NSPasteboard *p = [NSPasteboard generalPasteboard]; NSString *t = (__bridge NSString *)type;
    NSString *pt = !t ? nil : [t isEqualToString:@"text"] ? NSPasteboardTypeString : [t isEqualToString:@"png"] ? NSPasteboardTypePNG : t;
    if (clear) [p declareTypes:pt ? @[pt] : @[] owner:nil];
    else if (pt) [p addTypes:@[pt] owner:nil];
    if ([(__bridge id)value isKindOfClass:[NSString class]]) [p setString:(__bridge NSString *)value forType:pt];
    else if (value) [p setData:(__bridge NSData *)value forType:pt];
}
long clkhost_paste_count(void) { return [NSPasteboard generalPasteboard].changeCount; }
void clkhost_beep(void) { NSBeep(); }
CFArrayRef clkhost_choose_files(bool folders, bool multiple) {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.canChooseDirectories = folders; p.canChooseFiles = !folders; p.allowsMultipleSelection = multiple;
    if ([p runModal] != NSModalResponseOK) return NULL;
    return (CFArrayRef)CFBridgingRetain([p.URLs copy]);
}
CFURLRef clkhost_save_file(CFStringRef name) {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = (__bridge NSString *)name;
    return [p runModal] == NSModalResponseOK ? (CFURLRef)CFBridgingRetain(p.URL) : NULL;
}
