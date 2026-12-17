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
#import "clokemacapp.h"
#include <unistd.h>

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

#define ICON 76
#define GAP 18
#define CELL_MIN 130
#define GRID_MAX 900

// ClokeOS NT-Modus: mit --start ist Launchpad das Startmenü wie in Windows 11 (über der Taskleiste, mittig)
static BOOL startMode;
#define SM_W 640
#define SM_H 700
#define SM_COLS 6
#define SM_TASKBAR 52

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
    if (!ClokeOpenMacApp(a.path, nil)) [[NSWorkspace sharedWorkspace] launchApplication:a.path];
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
            // PDs drawInRect: setzt zentrierten Text auf arm64 nach rechts versetzt; selbst zentrieren und kürzen
            NSDictionary *plain = @{ NSFontAttributeName: label[NSFontAttributeName], NSForegroundColorAttributeName: [NSColor whiteColor], NSShadowAttributeName: sh };
            NSString *nm = a.name;
            CGFloat maxw = cell + 16, w = [nm sizeWithAttributes:plain].width;
            while (w > maxw && [nm length] > 1) {
                nm = [nm substringToIndex:[nm length] - 1];
                w = [[nm stringByAppendingString:@"…"] sizeWithAttributes:plain].width;
            }
            if (![nm isEqualToString:a.name]) nm = [nm stringByAppendingString:@"…"];
            [nm drawAtPoint:NSMakePoint(cx - w / 2, y + ICON + 8) withAttributes:plain];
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

// ---------- Startmenü (Windows 11) ----------

static NSColor *rgba(int r, int g, int b, CGFloat a) { return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a]; }
static NSFont *inter(NSString *n, CGFloat s) { return [NSFont fontWithName:n size:s] ?: [NSFont systemFontOfSize:s]; }

// zuletzt geänderte Dateien aus Schreibtisch, Dokumente und Downloads, für „Empfohlen“
static NSArray *recentFiles(NSUInteger max)
{
    NSMutableArray *all = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in @[ @"~/Desktop", @"~/Documents", @"~/Downloads" ]) {
        NSString *dir = [d stringByExpandingTildeInPath];
        for (NSString *e in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if ([e hasPrefix:@"."]) continue;
            NSString *p = [dir stringByAppendingPathComponent:e];
            NSDictionary *at = [fm attributesOfItemAtPath:p error:NULL];
            if (at[NSFileModificationDate]) [all addObject:@{ @"path": p, @"date": at[NSFileModificationDate] }];
        }
    }
    [all sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"date"] compare:a[@"date"]]; }];
    return [all subarrayWithRange:NSMakeRange(0, MIN(max, [all count]))];
}

@interface SMView : NSView <NSTextFieldDelegate>
@property (strong) NSArray *apps, *shown, *recent;
@property (strong) NSTextField *search;
@property BOOL allApps, power;
@property CGFloat scroll;
@property NSInteger hover;
@end

@implementation SMView

- (BOOL)isFlipped { return YES; }
- (BOOL)dark
{
    return [[NSApp effectiveAppearance] bestMatchFromAppearancesWithNames:@[ NSAppearanceNameDarkAqua, NSAppearanceNameAqua ]] == NSAppearanceNameDarkAqua;
}
- (NSColor *)ink { return [self dark] ? rgba(0xf6, 0xf3, 0xfa, 1) : rgba(0x1a, 0x17, 0x22, 1); }
- (NSColor *)sub { return [self dark] ? rgba(0xf6, 0xf3, 0xfa, .72) : rgba(0x1a, 0x17, 0x22, .68); }

- (instancetype)initWithFrame:(NSRect)f
{
    if ((self = [super initWithFrame:f])) {
        _apps = allApps();
        _shown = _apps;
        _recent = recentFiles(6);
        _hover = -1;
        _search = [[NSTextField alloc] initWithFrame:NSMakeRect(66, 30, NSWidth(f) - 100, 20)];
        [_search setBezeled:NO];
        [_search setBordered:NO];
        [_search setDrawsBackground:NO];
        [_search setFocusRingType:NSFocusRingTypeNone];
        [_search setTextColor:[self ink]];
        [_search setFont:inter(@"Inter-Regular", 13)];
        [_search setDelegate:self];
        [[_search cell] setPlaceholderAttributedString:[[NSAttributedString alloc]
            initWithString:NSLocalizedString(@"Search for apps, settings and documents", @"")
                attributes:@{ NSForegroundColorAttributeName: [self sub], NSFontAttributeName: inter(@"Inter-Regular", 13) }]];
        [self addSubview:_search];
        [self addTrackingRect:[self bounds] owner:self userData:NULL assumeInside:NO];
    }
    return self;
}

- (void)controlTextDidChange:(NSNotification *)n
{
    NSString *q = [_search stringValue];
    _shown = [q length] ? [_apps filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@", q]] : _apps;
    _scroll = 0;
    [self setNeedsDisplay:YES];
}

- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel
{
    if (sel == @selector(insertNewline:)) {
        if ([_shown count]) [self launchPath:((LPApp *)_shown[0]).path];
        return YES;
    }
    if (sel == @selector(cancelOperation:)) {
        if ([[_search stringValue] length]) { [_search setStringValue:@""]; [self controlTextDidChange:nil]; }
        else if (_allApps) { _allApps = NO; [self setNeedsDisplay:YES]; }
        else lpQuit();
        return YES;
    }
    return NO;
}

- (void)launchPath:(NSString *)path
{
    if ([[path pathExtension] isEqualToString:@"app"]) { if (!ClokeOpenMacApp(path, nil)) [[NSWorkspace sharedWorkspace] launchApplication:path]; }
    else [[NSWorkspace sharedWorkspace] openFile:path];
    lpQuit();
}

// Bereiche (oben links, Ansicht gespiegelt)
- (NSRect)searchRect { return NSMakeRect(32, 24, NSWidth([self bounds]) - 64, 34); }
- (NSRect)allButton { return NSMakeRect(NSWidth([self bounds]) - 32 - 84, 80, 84, 24); }
- (NSRect)footer { return NSMakeRect(0, NSHeight([self bounds]) - 64, NSWidth([self bounds]), 64); }
- (NSRect)powerRect { NSRect f = [self footer]; return NSMakeRect(NSMaxX(f) - 32 - 36, NSMinY(f) + 14, 36, 36); }
- (NSRect)restartRect { NSRect p = [self powerRect]; return NSMakeRect(NSMinX(p) - 190, NSMinY(p) + 4, 86, 28); }
- (NSRect)haltRect { NSRect p = [self powerRect]; return NSMakeRect(NSMinX(p) - 98, NSMinY(p) + 4, 92, 28); }

- (NSArray *)listed { return [[_search stringValue] length] || _allApps ? _shown : [_shown subarrayWithRange:NSMakeRange(0, MIN(18, [_shown count]))]; }
- (BOOL)listMode { return _allApps || [[_search stringValue] length]; }
// so viele Reihen wie angeheftete Programme (höchstens 3), „Empfohlen“ rückt nach
- (NSInteger)pinnedRows { return MAX(1, MIN(3, ((NSInteger)[_shown count] + SM_COLS - 1) / SM_COLS)); }

- (void)layoutItems
{
    NSArray *items = [self listed];
    CGFloat w = NSWidth([self bounds]);
    if ([self listMode]) {
        for (NSUInteger i = 0; i < [items count]; i++)
            ((LPApp *)items[i]).frame = NSMakeRect(32, 116 + i * 48 - _scroll, w - 64, 46);
        return;
    }
    CGFloat cw = (w - 64) / SM_COLS;
    for (NSUInteger i = 0; i < [items count]; i++)
        ((LPApp *)items[i]).frame = NSMakeRect(32 + (i % SM_COLS) * cw, 112 + (i / SM_COLS) * 100, cw, 96);
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    BOOL dark = [self dark];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setAlignment:NSTextAlignmentCenter];
    [ps setLineBreakMode:NSLineBreakByTruncatingTail];
    NSMutableParagraphStyle *pl = [[NSMutableParagraphStyle alloc] init];
    [pl setLineBreakMode:NSLineBreakByTruncatingTail];

    [[NSColor clearColor] setFill];
    NSRectFill(b);
    // Glasfläche, Ecken 8 wie Windows 11, darüber feine Kante
    NSBezierPath *panel = [NSBezierPath bezierPathWithRoundedRect:b xRadius:8 yRadius:8];
    [(dark ? rgba(0x20, 0x1c, 0x28, .62) : rgba(0xf6, 0xf4, 0xfa, .58)) setFill];
    [panel fill];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.14] : [NSColor colorWithCalibratedWhite:1 alpha:.75]) setStroke];
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, .5, .5) xRadius:7.5 yRadius:7.5];
    [rim setLineWidth:1];
    [rim stroke];

    // Suchfeld als Pille, Lupe links
    NSRect sr = [self searchRect];
    NSBezierPath *sp = [NSBezierPath bezierPathWithRoundedRect:sr xRadius:17 yRadius:17];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.7]) setFill];
    [sp fill];
    [rgba(0x7c, 0x5c, 0xff, 1) setFill];
    NSRectFill(NSMakeRect(NSMinX(sr) + 16, NSMaxY(sr) - 2, NSWidth(sr) - 32, 2));   // Akzentlinie wie Windows 11
    NSBezierPath *lens = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(sr) + 14, NSMidY(sr) - 7, 11, 11)];
    [lens moveToPoint:NSMakePoint(NSMinX(sr) + 23, NSMidY(sr) + 2)];
    [lens lineToPoint:NSMakePoint(NSMinX(sr) + 28, NSMidY(sr) + 7)];
    [lens setLineWidth:1.5];
    [[self sub] setStroke];
    [lens stroke];
    [_search setFrame:NSMakeRect(NSMinX(sr) + 38, NSMidY(sr) - 9, NSWidth(sr) - 54, 18)];

    NSDictionary *head = @{ NSFontAttributeName: inter(@"Inter-SemiBold", 13), NSForegroundColorAttributeName: [self ink] };
    NSDictionary *name = @{ NSFontAttributeName: inter(@"Inter-Regular", 11.5), NSForegroundColorAttributeName: [self ink], NSParagraphStyleAttributeName: ps };
    NSDictionary *row = @{ NSFontAttributeName: inter(@"Inter-Regular", 13), NSForegroundColorAttributeName: [self ink], NSParagraphStyleAttributeName: pl };
    NSDictionary *small = @{ NSFontAttributeName: inter(@"Inter-Regular", 11), NSForegroundColorAttributeName: [self sub], NSParagraphStyleAttributeName: pl };

    BOOL list = [self listMode];
    NSString *title = [[_search stringValue] length] ? NSLocalizedString(@"Best match", @"") : _allApps ? NSLocalizedString(@"All apps", @"") : NSLocalizedString(@"Pinned", @"");
    [title drawAtPoint:NSMakePoint(48, 82) withAttributes:head];
    // Knopf „Alle Apps ›“ bzw. „‹ Zurück“
    NSRect ab = [self allButton];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.75]) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:ab xRadius:4 yRadius:4] fill];
    NSString *abt = _allApps ? NSLocalizedString(@"‹  Back", @"") : NSLocalizedString(@"All apps  ›", @"");
    [abt drawInRect:NSMakeRect(NSMinX(ab), NSMinY(ab) + 4, NSWidth(ab), 16)
     withAttributes:@{ NSFontAttributeName: inter(@"Inter-Regular", 11.5), NSForegroundColorAttributeName: [self ink], NSParagraphStyleAttributeName: ps }];

    [self layoutItems];
    NSArray *items = [self listed];
    CGFloat listBottom = list ? NSMinY([self footer]) - 8 : 112 + [self pinnedRows] * 100;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(0, 108, NSWidth(b), listBottom - 108));
    for (NSUInteger i = 0; i < [items count]; i++) {
        LPApp *a = items[i];
        if (NSMaxY(a.frame) < 108 || NSMinY(a.frame) > listBottom) continue;
        if ((NSInteger)i == _hover) {
            [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.6]) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(a.frame, 4, 2) xRadius:5 yRadius:5] fill];
        }
        @try {
            if (!a.icon) a.icon = appIcon(a.path);
            if (list) {
                [a.icon drawInRect:NSMakeRect(NSMinX(a.frame) + 12, NSMidY(a.frame) - 16, 32, 32) fromRect:NSZeroRect
                         operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
                [a.name drawInRect:NSMakeRect(NSMinX(a.frame) + 56, NSMidY(a.frame) - 8, NSWidth(a.frame) - 60, 18) withAttributes:row];
            } else {
                [a.icon drawInRect:NSMakeRect(NSMidX(a.frame) - 24, NSMinY(a.frame) + 10, 48, 48) fromRect:NSZeroRect
                         operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
                [a.name drawInRect:NSMakeRect(NSMinX(a.frame) + 4, NSMinY(a.frame) + 66, NSWidth(a.frame) - 8, 16) withAttributes:name];
            }
        } @catch (NSException *ex) {
            NSLog(@"Startmenü: %@: %@", a.path, ex);
        }
    }
    [NSGraphicsContext restoreGraphicsState];
    if (![items count])
        [NSLocalizedString(@"No Results", @"") drawInRect:NSMakeRect(0, 150, NSWidth(b), 20)
                                            withAttributes:@{ NSFontAttributeName: inter(@"Inter-Regular", 13), NSForegroundColorAttributeName: [self sub], NSParagraphStyleAttributeName: ps }];

    // Empfohlen: zuletzt geänderte Dateien in zwei Spalten
    if (!list) {
        CGFloat y = 112 + [self pinnedRows] * 100 + 14;
        [NSLocalizedString(@"Recommended", @"") drawAtPoint:NSMakePoint(48, y) withAttributes:head];
        y += 30;
        CGFloat cw = (NSWidth(b) - 64) / 2;
        if (![_recent count])
            [NSLocalizedString(@"Files you open or save will show up here.", @"") drawAtPoint:NSMakePoint(48, y + 8) withAttributes:small];
        for (NSUInteger i = 0; i < [_recent count]; i++) {
            NSDictionary *r = _recent[i];
            NSRect cell = NSMakeRect(32 + (i % 2) * cw, y + (i / 2) * 50, cw - 8, 46);
            if ((NSInteger)(1000 + i) == _hover) {
                [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.6]) setFill];
                [[NSBezierPath bezierPathWithRoundedRect:cell xRadius:5 yRadius:5] fill];
            }
            NSImage *ic = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/CoreServices/Dock.app/Contents/Resources/texteditor.png"];
            [ic drawInRect:NSMakeRect(NSMinX(cell) + 10, NSMinY(cell) + 6, 34, 34) fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
            [[r[@"path"] lastPathComponent] drawInRect:NSMakeRect(NSMinX(cell) + 50, NSMinY(cell) + 7, NSWidth(cell) - 58, 17) withAttributes:row];
            NSDateFormatter *df = [[NSDateFormatter alloc] init];
            [df setDateStyle:NSDateFormatterMediumStyle];
            [df setTimeStyle:NSDateFormatterShortStyle];
            [[df stringFromDate:r[@"date"]] drawInRect:NSMakeRect(NSMinX(cell) + 50, NSMinY(cell) + 25, NSWidth(cell) - 58, 15) withAttributes:small];
        }
    }

    // Fußleiste: Benutzer links, Ein/Aus rechts, etwas dunkler abgesetzt
    NSRect f = [self footer];
    [NSGraphicsContext saveGraphicsState];
    [panel addClip];
    [(dark ? [NSColor colorWithCalibratedWhite:0 alpha:.18] : [NSColor colorWithCalibratedWhite:0 alpha:.04]) setFill];
    NSRectFillUsingOperation(f, NSCompositingOperationSourceOver);
    [NSGraphicsContext restoreGraphicsState];
    [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:0 alpha:.08]) setFill];
    NSRectFillUsingOperation(NSMakeRect(0, NSMinY(f), NSWidth(b), 1), NSCompositingOperationSourceOver);
    NSString *user = NSFullUserName().length ? NSFullUserName() : NSUserName();
    NSRect av = NSMakeRect(48, NSMinY(f) + 16, 32, 32);
    NSGradient *ag = [[NSGradient alloc] initWithStartingColor:rgba(0x9a, 0x7c, 0xff, 1) endingColor:rgba(0x5b, 0x3c, 0xe6, 1)];
    [ag drawInBezierPath:[NSBezierPath bezierPathWithOvalInRect:av] angle:-45];
    NSString *ini = [user length] ? [[user substringToIndex:1] uppercaseString] : @"?";
    [ini drawInRect:NSMakeRect(NSMinX(av), NSMinY(av) + 8, 32, 18)
     withAttributes:@{ NSFontAttributeName: inter(@"Inter-SemiBold", 13), NSForegroundColorAttributeName: [NSColor whiteColor], NSParagraphStyleAttributeName: ps }];
    [user drawAtPoint:NSMakePoint(NSMaxX(av) + 12, NSMidY(av) - 9) withAttributes:row];

    NSRect pr = [self powerRect];
    if (_power || _hover == 2000) {
        [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.08] : [NSColor colorWithCalibratedWhite:1 alpha:.7]) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pr xRadius:5 yRadius:5] fill];
    }
    NSBezierPath *pw = [NSBezierPath bezierPath];
    [pw appendBezierPathWithArcWithCenter:NSMakePoint(NSMidX(pr), NSMidY(pr) + 1) radius:7 startAngle:300 endAngle:240 clockwise:NO];
    [pw moveToPoint:NSMakePoint(NSMidX(pr), NSMidY(pr) - 9)];
    [pw lineToPoint:NSMakePoint(NSMidX(pr), NSMidY(pr) - 1)];
    [pw setLineWidth:1.6];
    [pw setLineCapStyle:NSRoundLineCapStyle];
    [[self ink] setStroke];
    [pw stroke];
    if (_power) {
        for (int i = 0; i < 2; i++) {
            NSRect r = i ? [self haltRect] : [self restartRect];
            [(dark ? [NSColor colorWithCalibratedWhite:1 alpha:.1] : [NSColor colorWithCalibratedWhite:1 alpha:.8]) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:4 yRadius:4] fill];
            [(i ? NSLocalizedString(@"Shut down", @"") : NSLocalizedString(@"Restart", @"")) drawInRect:NSMakeRect(NSMinX(r), NSMinY(r) + 6, NSWidth(r), 17)
                withAttributes:@{ NSFontAttributeName: inter(@"Inter-Regular", 12), NSForegroundColorAttributeName: [self ink], NSParagraphStyleAttributeName: ps }];
        }
    }
}

- (NSInteger)hitAt:(NSPoint)p
{
    if (NSPointInRect(p, [self powerRect])) return 2000;
    NSArray *items = [self listed];
    CGFloat listBottom = [self listMode] ? NSMinY([self footer]) - 8 : 112 + [self pinnedRows] * 100;
    if (p.y >= 108 && p.y < listBottom)
        for (NSUInteger i = 0; i < [items count]; i++)
            if (NSPointInRect(p, ((LPApp *)items[i]).frame)) return (NSInteger)i;
    if (![self listMode]) {
        CGFloat y = 112 + [self pinnedRows] * 100 + 44, cw = (NSWidth([self bounds]) - 64) / 2;
        for (NSUInteger i = 0; i < [_recent count]; i++)
            if (NSPointInRect(p, NSMakeRect(32 + (i % 2) * cw, y + (i / 2) * 50, cw - 8, 46))) return 1000 + (NSInteger)i;
    }
    return -1;
}

- (void)mouseMoved:(NSEvent *)e
{
    NSInteger h = [self hitAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    if (h != _hover) { _hover = h; [self setNeedsDisplay:YES]; }
}

- (void)scrollWheel:(NSEvent *)e
{
    if (![self listMode]) return;
    CGFloat max = MAX(0, [[self listed] count] * 48.0 - (NSMinY([self footer]) - 8 - 116));
    _scroll = MIN(max, MAX(0, _scroll - [e scrollingDeltaY] * ([e hasPreciseScrollingDeltas] ? 1 : 12)));
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    if (_power && NSPointInRect(p, [self restartRect])) { system("/sbin/shutdown -r now"); return; }
    if (_power && NSPointInRect(p, [self haltRect])) { system("/sbin/shutdown -h now"); return; }
    if (NSPointInRect(p, [self powerRect])) { _power = !_power; [self setNeedsDisplay:YES]; return; }
    _power = NO;
    if (NSPointInRect(p, [self allButton])) { _allApps = !_allApps; _scroll = 0; [self setNeedsDisplay:YES]; return; }
    NSInteger h = [self hitAt:p];
    if (h >= 1000 && h < 2000) { [self launchPath:_recent[h - 1000][@"path"]]; return; }
    if (h >= 0 && h < 1000) { [self launchPath:((LPApp *)[self listed][h]).path]; return; }
    [self setNeedsDisplay:YES];
}

@end

@interface LPDelegate : NSObject <NSApplicationDelegate>
@property (strong) NSWindow *window;
@end

@implementation LPDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NSRect screen = [[NSScreen mainScreen] frame];
    if (startMode) {
        // mittig über der Taskleiste, 12 Punkte Abstand; ein Klick daneben (Fokus weg) schließt
        NSRect r = NSMakeRect(floor(NSMidX(screen) - SM_W / 2), NSMinY(screen) + SM_TASKBAR + 12, SM_W, MIN(SM_H, NSHeight(screen) - SM_TASKBAR - 40));
        _window = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        [_window setOpaque:NO];
        [_window setBackgroundColor:[NSColor clearColor]];
        // nicht NSPopUpMenuWindowLevel: Fenster auf Popup-Ebene bekommen auf PureDarwin keine Tastatur
        [_window setLevel:NSDockWindowLevel - 1];
        [_window setAcceptsMouseMovedEvents:YES];
        if ([_window respondsToSelector:@selector(_setBackgroundBlurInset:radius:)]) [_window _setBackgroundBlurInset:0 radius:8];
        SMView *v = [[SMView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(r), NSHeight(r))];
        [_window setContentView:v];
        [_window makeKeyAndOrderFront:nil];
        [_window makeFirstResponder:v.search];
        [NSApp activateIgnoringOtherApps:YES];
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResignKeyNotification object:_window queue:nil
                                                      usingBlock:^(NSNotification *n) { lpQuit(); }];
        return;
    }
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
        for (int i = 1; i < argc; i++)
            if (strcmp(argv[i], "--start") == 0) startMode = YES;
        if (getenv("CLOKEOS_START_MENU")) startMode = YES;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];   // kein Menü in der Leiste, wie macOS' Launchpad
        LPDelegate *d = [[LPDelegate alloc] init];
        [NSApp setDelegate:d];
        [NSApp run];
    }
    return 0;
}
