/*
 * main.m - Launchpad: alle Programme als Raster über dem unscharfen Hintergrund (ClokeOS auf PureDarwin 26.5).
 *
 * Wie CloakServers Launchpad in ClokeOS 3 (cloakserver.c, #launchpad in clokeos.html): oben ein Suchfeld, darunter die
 * Programme alphabetisch, Symbole 76 Punkte, weiße Namen mit Schatten. Tippen sucht, Eingabe startet das erste,
 * Esc oder ein Klick neben die Symbole schließt. Das Dock bleibt sichtbar. Die Unschärfe macht der Compositor.
 *
 * Copyright (c) 2026 cloke-tech, MIT
 */
#import <AppKit/AppKit.h>
#include <unistd.h>

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

#define ICON 76
#define GAP 18
#define CELL_MIN 130
#define GRID_MAX 900

// Programme, die nicht in Launchpad gehören: der Desktop selbst und was ClokeOS ersetzt
static NSSet *hiddenApps(void)
{
    return [NSSet setWithObjects:@"Launchpad", @"Dock", @"MenuBar", @"loginwindow", @"pddecor", @"Finder", nil];
}

// -terminate: beendet auf PureDarwin 26.5 nicht zuverlässig (das Raster blieb nach dem Start stehen): direkt aussteigen
// exit() blieb in Aufräumfunktionen hängen: Fenster weg, dann _exit (gestartete Programme laufen weiter)
static void lpQuit(void)
{
    for (NSWindow *w in [NSApp windows]) [w orderOut:nil];
    [[NSApp windows].firstObject displayIfNeeded];
    _exit(0);
}

@interface LPApp : NSObject
@property (copy) NSString *name, *path;
@property (strong) NSImage *icon;
@property NSRect frame;
@end
@implementation LPApp
@end

// Squircle mit Verlauf, Glanzkante und Anfangsbuchstaben, wie die übrigen Liquid-Glass-Symbole
static NSImage *placeholderIcon(NSString *name)
{
    return [NSImage imageWithSize:NSMakeSize(256, 256) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSRect sq = NSInsetRect(r, 26, 26);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:sq xRadius:46 yRadius:46];
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:.62 green:.60 blue:.70 alpha:1]
                                                      endingColor:[NSColor colorWithCalibratedRed:.33 green:.31 blue:.40 alpha:1]];
        [g drawInBezierPath:p angle:-90];
        [[NSColor colorWithCalibratedWhite:1 alpha:.45] setStroke];
        [p setLineWidth:2];
        [p stroke];
        NSString *c = [name length] ? [[name substringToIndex:1] uppercaseString] : @"?";
        NSDictionary *at = @{ NSFontAttributeName: [NSFont boldSystemFontOfSize:110], NSForegroundColorAttributeName: [NSColor whiteColor] };
        NSSize sz = [c sizeWithAttributes:at];
        [c drawAtPoint:NSMakePoint(NSMidX(r) - sz.width / 2, NSMidY(r) - sz.height / 2) withAttributes:at];
        return YES;
    }];
}

static NSImage *appIcon(NSString *path)
{
    // zuerst die Liquid-Glass-Symbole des Docks (Fundus = files, Text Editor = texteditor, ...)
    NSString *key = [[[[path lastPathComponent] stringByDeletingPathExtension] lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    if ([key isEqualToString:@"fundus"]) key = @"files";
    NSString *dockPNG = [NSString stringWithFormat:@"/System/Library/CoreServices/Dock.app/Contents/Resources/%@.png", key];
    NSImage *dock = [[NSImage alloc] initWithContentsOfFile:dockPNG];
    if (dock) return dock;

    NSBundle *b = [NSBundle bundleWithPath:path];
    NSString *file = [b objectForInfoDictionaryKey:@"CFBundleIconFile"];
    NSString *res = [b resourcePath];
    NSMutableArray *candidates = [NSMutableArray array];

    if ([file length]) {
        [candidates addObject:[res stringByAppendingPathComponent:file]];
        if (![file pathExtension].length) {
            [candidates addObject:[[res stringByAppendingPathComponent:file] stringByAppendingPathExtension:@"icns"]];
            [candidates addObject:[[res stringByAppendingPathComponent:file] stringByAppendingPathExtension:@"png"]];
        }
    }
    // ClokeOS-Programme bringen AppIcon.png mit (render.swift --apps)
    [candidates addObject:[res stringByAppendingPathComponent:@"AppIcon.png"]];
    [candidates addObject:[res stringByAppendingPathComponent:@"AppIcon.icns"]];
    for (NSString *c in candidates) {
        NSImage *img = [[NSImage alloc] initWithContentsOfFile:c];
        if (img) return img;
    }
    // ohne eigenes Symbol: Ersatzsymbol (iconForFile hängt auf PureDarwin 26.5)
    return placeholderIcon([[path lastPathComponent] stringByDeletingPathExtension]);
}

static NSArray *allApps(void)
{
    NSMutableDictionary *byName = [NSMutableDictionary dictionary];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *roots = @[ @"/Applications", @"/Applications/Utilities", @"/System/Applications", @"/System/Applications/Utilities",
                        @"/System/Library/CoreServices" ];

    for (NSString *root in roots) {
        for (NSString *entry in [fm contentsOfDirectoryAtPath:root error:NULL]) {
            if (![[entry pathExtension] isEqualToString:@"app"]) continue;
            NSString *path = [root stringByAppendingPathComponent:entry];
            NSBundle *b = [NSBundle bundleWithPath:path];
            NSString *name = [b objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [b objectForInfoDictionaryKey:@"CFBundleName"]
                             ?: [entry stringByDeletingPathExtension];
            if ([hiddenApps() containsObject:[entry stringByDeletingPathExtension]] || byName[name]) continue;
            // aus CoreServices nur Fundus (der Finder von ClokeOS)
            if ([root hasSuffix:@"CoreServices"] && ![entry isEqualToString:@"Fundus.app"]) continue;
            LPApp *a = [[LPApp alloc] init];
            a.name = name, a.path = path;
            byName[name] = a;
        }
    }
    return [[byName allValues] sortedArrayUsingComparator:^NSComparisonResult(LPApp *x, LPApp *y) {
        return [x.name localizedCaseInsensitiveCompare:y.name];
    }];
}

@interface LPView : NSView <NSTextFieldDelegate>
@property (strong) NSArray *apps, *shown;
@property (strong) NSTextField *search;
@end

@implementation LPView

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)f
{
    if ((self = [super initWithFrame:f])) {
        _apps = allApps();
        _shown = _apps;
        _search = [[NSTextField alloc] initWithFrame:NSMakeRect((NSWidth(f) - 220) / 2, 52, 220, 20)];
        [_search setBezeled:NO];
        [_search setBordered:NO];
        [_search setDrawsBackground:NO];
        [_search setFocusRingType:NSFocusRingTypeNone];
        [_search setTextColor:[NSColor whiteColor]];
        [_search setFont:[NSFont systemFontOfSize:13]];
        [_search setAlignment:NSTextAlignmentCenter];
        [_search setDelegate:self];
        [[_search cell] setPlaceholderAttributedString:[[NSAttributedString alloc] initWithString:NSLocalizedString(@"Search", @"")
            attributes:@{ NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:.7], NSFontAttributeName: [NSFont systemFontOfSize:13] }]];
        [self addSubview:_search];
    }
    return self;
}

- (void)controlTextDidChange:(NSNotification *)n
{
    NSString *q = [_search stringValue];
    _shown = [q length] ? [_apps filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", q]] : _apps;
    [self setNeedsDisplay:YES];
}

- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel
{
    if (sel == @selector(insertNewline:)) {
        if ([_shown count]) [self launch:_shown[0]];
        return YES;
    }
    if (sel == @selector(cancelOperation:)) {
        if ([[_search stringValue] length]) { [_search setStringValue:@""]; [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:_search]]; }
        else lpQuit();
        return YES;
    }
    return NO;
}

- (void)launch:(LPApp *)a
{
    [[NSWorkspace sharedWorkspace] launchApplication:a.path];
    lpQuit();
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    BOOL dark = [[NSApp effectiveAppearance] bestMatchFromAppearancesWithNames:@[ NSAppearanceNameDarkAqua, NSAppearanceNameAqua ]] == NSAppearanceNameDarkAqua;

    [[NSColor clearColor] setFill];
    NSRectFill(b);
    // Tönung über dem unscharfen Bild wie ClokeOS 3 (20, 12, 36)
    [[NSColor colorWithCalibratedRed:20 / 255.0 green:12 / 255.0 blue:36 / 255.0 alpha:dark ? .35 : .22] setFill];
    NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);

    // Suchfeld: Glasfeld 240 x 28
    NSRect field = NSMakeRect(floor((NSWidth(b) - 240) / 2), 48, 240, 28);
    NSBezierPath *fp = [NSBezierPath bezierPathWithRoundedRect:field xRadius:8 yRadius:8];
    [[NSColor colorWithCalibratedWhite:1 alpha:.2] setFill];
    [fp fill];
    [[NSColor colorWithCalibratedWhite:1 alpha:.35] setStroke];
    [fp setLineWidth:1];
    [fp stroke];

    CGFloat gw = MIN(NSWidth(b) - 32, GRID_MAX);
    NSInteger cols = MAX(1, (NSInteger)((gw + GAP) / (CELL_MIN + GAP)));
    CGFloat cell = (gw - (cols - 1) * GAP) / cols, x0 = (NSWidth(b) - gw) / 2, y0 = NSMaxY(field) + 44;
    NSShadow *sh = [[NSShadow alloc] init];
    [sh setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.35]];
    [sh setShadowOffset:NSMakeSize(0, -1)];
    [sh setShadowBlurRadius:2];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setAlignment:NSTextAlignmentCenter];
    [ps setLineBreakMode:NSLineBreakByTruncatingTail];
    NSDictionary *label = @{ NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: [NSColor whiteColor],
                             NSShadowAttributeName: sh, NSParagraphStyleAttributeName: ps };

    for (NSUInteger j = 0; j < [_shown count]; j++) {
        LPApp *a = _shown[j];
        CGFloat cx = x0 + (j % cols) * (cell + GAP) + cell / 2, y = y0 + (j / cols) * (ICON + 8 + 16 + 28);
        a.frame = NSMakeRect(cx - cell / 2, y - 4, cell, ICON + 34);
        // ein kaputtes Symbol darf nicht das ganze Raster abbrechen
        @try {
            if (!a.icon) a.icon = appIcon(a.path);
            [a.icon drawInRect:NSMakeRect(cx - ICON / 2, y, ICON, ICON) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                      fraction:1 respectFlipped:YES hints:nil];
        } @catch (NSException *ex) {
            NSLog(@"Launchpad: Symbol von %@: %@", a.path, ex);
        }
        @try {
            [a.name drawInRect:NSMakeRect(cx - (cell + 16) / 2, y + ICON + 8, cell + 16, 18) withAttributes:label];
        } @catch (NSException *ex) {
            NSLog(@"Launchpad: Name von %@: %@", a.path, ex);
        }
    }
    if (![_shown count])
        [NSLocalizedString(@"No Results", @"") drawInRect:NSMakeRect(0, y0 + 30, NSWidth(b), 20)
                                            withAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:15], NSForegroundColorAttributeName:
                                                                  [NSColor colorWithCalibratedWhite:1 alpha:.8], NSParagraphStyleAttributeName: ps }];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    for (LPApp *a in _shown)
        if (NSPointInRect(p, a.frame)) { [self launch:a]; return; }
    if (NSPointInRect(p, NSMakeRect((NSWidth([self bounds]) - 240) / 2, 48, 240, 28))) return;
    lpQuit();
}

@end

@interface LPDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSWindow *window;
@end

@implementation LPDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NSRect screen = [[NSScreen mainScreen] frame];
    _window = [[NSWindow alloc] initWithContentRect:screen styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    [_window setOpaque:NO];
    [_window setBackgroundColor:[NSColor clearColor]];
    // über den Programmen, unter dem Dock: das Dock bleibt sichtbar
    [_window setLevel:NSDockWindowLevel - 1];
    if ([_window respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_window _setBackgroundBlurInset:0 radius:0];
    LPView *v = [[LPView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(screen), NSHeight(screen))];
    [_window setContentView:v];
    [_window makeKeyAndOrderFront:nil];
    [_window makeFirstResponder:v.search];
    [NSApp activateIgnoringOtherApps:YES];
}

@end

int main(int argc, const char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];   // kein Menü in der Leiste, wie macOS' Launchpad
        LPDelegate *d = [[LPDelegate alloc] init];
        [NSApp setDelegate:d];
        [NSApp run];
    }
    return 0;
}
