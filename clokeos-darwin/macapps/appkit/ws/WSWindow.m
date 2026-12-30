/* WSWindow: Fenster über PureDarwins libWindowServer (WSWindow.h). */
#import <objc/message.h>
#import <AppKit/AppKit.h>
#import <AppKit/NSDisplay.h>
#import <AppKit/NSMenuWindow.h>
#include <dlfcn.h>
#import <AppKit/NSPopUpWindow.h>
#import <Onyx2D/O2Context_builtin_FT.h>
#import <Onyx2D/O2Surface.h>
#import <WindowServer/rpc.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#import "WSDisplay.h"
#import "WSWindow.h"

void ClokeTitlebarPublish(NSWindow *w);

#define WS_CK_FULLSIZE 0x8000 /* NSWindowStyleMaskFullSizeContentView */

CGFloat WSTitlebarHeightForStyle(NSUInteger m) {
    /* Inhalt bis an die Oberkante: das Programm zeichnet die Fläche selbst, WSWindow legt nur die Ampel darüber */
    return (m & NSTitledWindowMask) && !(m & WS_CK_FULLSIZE) ? WS_TITLEBAR_H : 0;
}

static int nextWindowID = 1;

/* Werte für kWSWindowCreate/kWSWindowModifyState */
static void wsFill(struct wsRPCWindow *d, int code, int windowID, O2Rect f, NSUInteger style, int state, NSString *title, int level) {
    memset(d, 0, sizeof(*d));
    d->base.code = code;
    d->base.len = sizeof(*d) - sizeof(struct wsRPCBase);
    d->windowID = windowID;
    d->x = f.origin.x;
    d->y = f.origin.y;
    d->w = f.size.width;
    d->h = f.size.height;
    d->style = (unsigned)style;
    d->state = state;
    if (title) strlcpy(d->title, [title UTF8String] ?: "", sizeof(d->title));
    d->level = level;
}

@interface WSWindow (Bildtakt)
- (void) cancelFlushTimer;
- (void) scheduleFlushAfter: (double) delay;
@end

static BOOL ClkMenuWindow(NSWindow *w) {   /* AppKit und dieses Bündel werden getrennt gebunden */
    static BOOL (*f)(NSWindow *);
    if (!f) f = dlsym(RTLD_DEFAULT, "ClkMenuWindow");
    return f && f(w);
}

@implementation WSWindow

- (instancetype) initWithDelegate: (NSWindow *) delegate {
    if (!(self = [super init])) return nil;
    _delegate = delegate;
    _level = (int)[delegate level];
    _styleMask = [delegate styleMask];
    _frame = [delegate frame];
    if (_frame.size.width < 1) _frame.size.width = 1;
    if (_frame.size.height < 1) _frame.size.height = 1;
    _windowID = nextWindowID++;
    /* Menüs und Aufklappmenüs ohne Fensterknöpfe, als Ebene über allem (libWindowServer: layer shell) */
    if ([delegate isKindOfClass: [NSMenuWindow class]] || [delegate isKindOfClass: [NSPopUpWindow class]])
        if (_level < NSPopUpMenuWindowLevel) _level = NSPopUpMenuWindowLevel;

    struct wsRPCWindow d;
    wsFill(&d, kWSWindowCreate, _windowID, _frame, _styleMask, HIDDEN, nil, _level);
    struct wsRPCSimple reply = {0};
    int len = sizeof(reply);
    if (_windowServerRPC(&d, sizeof(d), &reply, &len) != KERN_SUCCESS) {
        [self release];
        return nil;
    }
    _created = YES;
    [(WSDisplay *)[NSDisplay currentDisplay] setWindow: self forID: _windowID];
    return self;
}

- (void) dealloc {
    [self invalidate];
    [_title release];
    [super dealloc];
}

- (int) windowID { return _windowID; }
- (NSWindow *) delegate { return _delegate; }
- (void) setDelegate: delegate { _delegate = delegate; }
- (NSUInteger) styleMask { return _styleMask; }
- (O2Rect) frame { return _frame; }

/* Zustand und Rahmen an libWindowServer; ein neues Format legt dort einen neuen Puffer an */
- (void) sendStateWithTitle: (BOOL) withTitle {
    if (!_created) return;
    int state = _miniaturized ? MINIMIZED : (_visible && !_transparent ? NORMAL : HIDDEN);
    struct wsRPCWindow d;
    wsFill(&d, kWSWindowModifyState, _windowID, _frame, _styleMask, state, withTitle ? _title : nil, _level);
    struct wsRPCWindow reply;
    int len = sizeof(reply);
    _windowServerRPC(&d, sizeof(d), &reply, &len);
    if (state == NORMAL && ClkMenuWindow(_delegate)) {   /* Glas: unscharf hinter der Fläche, ohne den Schattenrand (menus.m) */
        struct wsRPCSimple b = {{kWSWindowSetBlur, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, _windowID, 1, 16, 13};
        _windowServerRPC(&b, sizeof(b), NULL, NULL);
    }
}

- (void) unmapPixels {
    if (_pixels) munmap(_pixels, _pixelsSize);
    _pixels = NULL;
    _pixelsSize = 0;
}

- (void) invalidate {
    [self cancelFlushTimer];
    [_context release];
    _context = nil;
    [self unmapPixels];
    [_delegate platformWindowDidInvalidateCGContext: self];
    _delegate = nil;
    if (_created) {
        struct wsRPCWindow d;
        wsFill(&d, kWSWindowDestroy, _windowID, _frame, _styleMask, HIDDEN, nil, _level);
        _windowServerRPC(&d, sizeof(d), NULL, NULL);
        [(WSDisplay *)[NSDisplay currentDisplay] setWindow: nil forID: _windowID];
        _created = NO;
    }
}

/* den Puffer von libWindowServer einblenden; er entsteht mit dem Fenster und bei jeder Größenänderung neu */
- (BOOL) mapPixels {
    int w = (int)_frame.size.width, h = (int)_frame.size.height;
    if (_pixels && _pixelsW == w && _pixelsH == h) return YES;
    [self unmapPixels];
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    char path[64];
    wsWindowShmPath(bid ? [bid UTF8String] : [[NSString stringWithFormat: @"unix.%u", (unsigned)getpid()] UTF8String],
                    (unsigned)getpid(), (unsigned)_windowID, path, sizeof(path));
    int fd = shm_open(path, O_RDWR, 0600);
    if (fd < 0) {
        NSLog(@"WSWindow: shm_open(%s) fehlgeschlagen", path);
        return NO;
    }
    size_t size = (size_t)w * 4 * (size_t)h;
    void *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (p == MAP_FAILED) return NO;
    _pixels = p;
    _pixelsSize = size;
    _pixelsW = w;
    _pixelsH = h;
    return YES;
}

- (O2Context *) createCGContextIfNeeded {
    if (_context == nil && [self mapPixels]) {
        O2ColorSpaceRef cs = O2ColorSpaceCreateDeviceRGB();
        O2Surface *surface = [[O2Surface alloc] initWithBytes: _pixels
                                                        width: _pixelsW
                                                       height: _pixelsH
                                             bitsPerComponent: 8
                                                  bytesPerRow: 4 * _pixelsW
                                                   colorSpace: cs
                                                   bitmapInfo: kO2BitmapByteOrder32Little | kO2ImageAlphaPremultipliedFirst];
        O2ColorSpaceRelease(cs);
        _context = [[O2Context_builtin_FT alloc] initWithSurface: surface flipped: NO];
        [surface release];
    }
    return _context;
}

- (O2Context *) cgContext {
    return [self createCGContextIfNeeded];
}

- (CGLContextObj) cglContext { return NULL; }

/* neue Größe: libWindowServer legt den Puffer neu an, also neu einblenden und AppKit neu zeichnen lassen */
- (void) applyFrame: (O2Rect) frame {
    if (frame.size.width < 1) frame.size.width = 1;
    if (frame.size.height < 1) frame.size.height = 1;
    BOOL sized = !NSEqualSizes(frame.size, _frame.size);
    _frame = frame;
    [self sendStateWithTitle: NO];
    if (sized) {
        [_context release];
        _context = nil;
        [self unmapPixels];
        [_delegate platformWindowDidInvalidateCGContext: self];
    }
}

- (void) setFrame: (O2Rect) frame {
    [self applyFrame: frame];
}

- (void) setTitle: (NSString *) title {
    [_title release];
    _title = [title copy];
    [self sendStateWithTitle: YES];
}

- (void) setLevel: (int) value {
    if (ClkMenuWindow(_delegate)) value = MAX(value, NSPopUpMenuWindowLevel);   /* Cocotron setzt Untermenüs auf die Ebene abgerissener Menüs */
    if (_level == value) return;
    _level = value;
    [self sendStateWithTitle: NO];
}

- (void) setStyleMask: (NSUInteger) mask {
    _styleMask = mask;
    [self sendStateWithTitle: NO];
}

- (void) setOpaque: (BOOL) value {}
/* Der Compositor kennt keine Deckkraft je Fenster. Ein ganz durchsichtiges Fenster (Ende eines Ausblendens) darf aber nicht stehen bleiben. */
- (void) setAlphaValue: (CGFloat) value {
    BOOL t = value < 0.01;
    if (t == _transparent) return;
    _transparent = t;
    [self sendStateWithTitle: NO];
    if (!t && _visible) { _flushEnd = 0; [self flushBuffer]; }
}
- (void) setHasShadow: (BOOL) value {}
- (void) syncDelegateProperties {}
- (void) captureEvents {}
- (void) makeMain {}
- (void) addEntriesToDeviceDictionary: (NSDictionary *) entries {}
/* in CGWindow abstrakt; eine Ausnahme daraus verschluckt NSApp, und das Fenster käme nie (StuffIt, Logic Pro) */
- (void) flashWindow {}
- (void) sendEvent: (CGEvent *) event {}
- (CGSubWindow *) createSubWindowWithFrame: (CGRect) frame { return nil; }

/* Rahmenloses Fenster, dessen ganzer Inhalt eine SwiftUI-Ansicht ist: SwiftUI gibt es hier nur als leere Hülle (swift/overlay/SwiftUIFuncs.swift).
 * Zu sehen wäre nur der Schatten, das Fenster finge aber Klicks ab (Logic Pros "Recommended Download" über dem Projektdialog). */
- (BOOL) showsNothing {
    if (_styleMask & NSTitledWindowMask) return NO;
    NSView *v = [_delegate contentView];
    return v && strstr(object_getClassName(v), "SwiftUI13NSHostingView") && ![[v subviews] count];
}

- (void) showWindowWithoutActivation {
    if (_visible && !_miniaturized) return;
    if ([self showsNothing]) return;
    _visible = YES;
    _miniaturized = NO;
    ClokeTitlebarPublish(_delegate);
    [self sendStateWithTitle: YES];
    /* libWindowServer zeigt das Fenster erst mit dem nächsten Bild */
    _flushEnd = 0;
    if (_context) [self flushBuffer];
}

- (void) showWindowForAppActivation: (O2Rect) frame { [self showWindowWithoutActivation]; }
- (void) hideWindowForAppDeactivation: (O2Rect) frame {}

- (void) hideWindow {
    _visible = NO;
    [self sendStateWithTitle: NO];
}

- (void) placeAboveWindow: (NSInteger) other { [self showWindowWithoutActivation]; }
- (void) placeBelowWindow: (NSInteger) other { [self showWindowWithoutActivation]; }

/* Meldet der Compositor den Fokus, ruft AppKit becomeKeyWindow und damit wieder makeKey auf. Ein erneutes Aktivieren würde den Fokus noch einmal
 * anfordern; mit zwei wartenden Meldungen holten sich Hauptfenster und modales Panel den Fokus endlos zurück (Logic Pro, Sichern-Dialog). */
static WSWindow *wsFocusEcho;

- (void) makeKey {
    if (_visible && wsFocusEcho != self) _windowServerActivateWindow(_windowID);
}

- (void) sheetOrderFrontFromFrame: (NSRect) frame aboveWindow: (CGWindow *) aboveWindow {
    [self applyFrame: frame];
    [self showWindowWithoutActivation];
}

- (void) sheetOrderOutToFrame: (NSRect) frame { [self hideWindow]; }

- (void) miniaturize {
    _miniaturized = YES;
    [self sendStateWithTitle: NO];
    [_delegate platformWindowMiniaturized: self];
}

- (void) deminiaturize {
    _miniaturized = NO;
    [self sendStateWithTitle: NO];
    [_delegate platformWindowDeminiaturized: self];
}

- (BOOL) isMiniaturized { return _miniaturized; }

/* --- Titelleiste ---------------------------------------------------------------------------------------------------------- */

- (void) clokeSetTitlebar: (const long *) v {
    memcpy(_titlebar, v, sizeof(_titlebar));
    _hasTitlebarValues = YES;
}

- (int) clokeOwnTitlebarHeight { return (int)WSTitlebarHeightForStyle(_styleMask); }

- (void) clokeBeginMove {
    struct wsRPCSimple d = {{kWSWindowMove, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, _windowID, 0, 0, 0};
    _windowServerRPC(&d, sizeof(d), NULL, NULL);
}

/* Höhe der Fläche oben, in der die Ampel senkrecht mittig steht, und Mitte des ersten Knopfs */
- (CGFloat) buttonsAreaHeight {
    CGFloat own = WSTitlebarHeightForStyle(_styleMask);
    if (own > 0) return own;
    return _hasTitlebarValues && _titlebar[1] > 0 ? _titlebar[1] : WS_TITLEBAR_H;
}

- (NSPoint) buttonCenter: (int) i {
    CGFloat area = [self buttonsAreaHeight];
    CGFloat x0 = _hasTitlebarValues && _titlebar[3] > 0 ? _titlebar[3] : 16;
    CGFloat fromTop = _hasTitlebarValues && _titlebar[5] > 0 ? _titlebar[5] : area / 2;
    return NSMakePoint(x0 + 23 * i, _frame.size.height - fromTop);
}

- (BOOL) drawsButtons {
    if (!(_styleMask & NSTitledWindowMask)) return NO;
    return !(_hasTitlebarValues && _titlebar[0] == 2);   /* NSAlert: keine Ampel */
}

static void wsSetRGB(CGContextRef c, int rgb, CGFloat a) {
    CGContextSetRGBFillColor(c, ((rgb >> 16) & 255) / 255.0, ((rgb >> 8) & 255) / 255.0, (rgb & 255) / 255.0, a);
}

/* dunkle Darstellung dieses Fensters (macapps/appkit/appearance.m) */
NSImage *ClkIconForFile(NSString *path);   /* AppKit, appkit/docicon.m */
static BOOL wsDark(NSWindow *w) {
    id a = [w respondsToSelector: @selector(effectiveAppearance)] ? [w effectiveAppearance] : nil;
    SEL s = sel_registerName("_isDark");
    return [a respondsToSelector: s] && ((BOOL (*)(id, SEL)) objc_msgSend)(a, s);
}

- (int) titlebarSignature: (uint32_t *) sig {
    int n = 0;
    BOOL key = [_delegate isKeyWindow];
    BOOL dark = wsDark(_delegate);
    NSString *title = [_delegate title];
    sig[n++] = (uint32_t) [title hash] ^ (uint32_t) ([[_delegate representedFilename] hash] * 31) ^ (key ? 0x9e3779b9u : 0) ^ (dark ? 0x5bd1e995u : 0) ^ (uint32_t) _styleMask;
    sig[n++] = (uint32_t) _frame.size.width ^ ((uint32_t) _frame.size.height << 16);
    sig[n++] = _hasTitlebarValues ? (uint32_t) (_titlebar[2] ^ (_titlebar[4] << 8) ^ (_titlebar[1] << 16)) : 0xffffffffu;
    sig[n++] = (uint32_t) [self sidebarWidth];   /* die Leiste beginnt rechts der Seitenleiste, deren Breite das Layout später noch ändert */
    if (_pixels && _pixelsW > 8 && _pixelsH > 8) {
        const uint32_t *px = (const uint32_t *) _pixels;
        CGFloat sc = _frame.size.width > 0 ? (CGFloat) _pixelsW / _frame.size.width : 1;
        CGFloat own = WSTitlebarHeightForStyle(_styleMask);
        int row = (int) ((own > 0 ? own : [self buttonsAreaHeight]) * sc / 2); if (row >= _pixelsH) row = _pixelsH - 1;
        for (int i = 0; i < 3; i++) {
            NSPoint p = [self buttonCenter: i];
            int x = (int) (p.x * sc); if (x < 0) x = 0; if (x >= _pixelsW) x = _pixelsW - 1;
            /* Höhe der Knopfmitte: ohne eigene Leiste (Inhalt bis oben) läge die Probe sonst in Zeile 0, übermalte Knöpfe fielen nicht auf */
            int y = (int) ((_frame.size.height - p.y) * sc); if (y < 0) y = 0; if (y >= _pixelsH) y = _pixelsH - 1;
            sig[n++] = px[(size_t) y * _pixelsW + x];
        }
        sig[n++] = px[(size_t) row * _pixelsW + _pixelsW / 2];
        sig[n++] = px[(size_t) row * _pixelsW + _pixelsW / 3];
        sig[n++] = px[(size_t) (own * sc + 2 < _pixelsH ? own * sc + 2 : _pixelsH - 1) * _pixelsW + 4];
    }
    return n;
}

/* Breite der Seitenleiste: linke Spalte einer senkrecht geteilten Ansicht, die bis an die Oberkante reicht; sonst 0 */
static NSSplitView *wsSplit(NSView *v, int depth) {
    if ([v isKindOfClass: [NSSplitView class]] && [(NSSplitView *) v isVertical] && [[v subviews] count] > 1) return (NSSplitView *) v;
    if (depth > 0)
        for (NSView *s in [v subviews]) {
            NSSplitView *r = wsSplit(s, depth - 1);
            if (r) return r;
        }
    return nil;
}
- (CGFloat) sidebarWidth {
    NSSplitView *sp = wsSplit([_delegate contentView], 3);
    if (!sp) return 0;
    NSRect all = [sp convertRect: [sp bounds] toView: nil], first = [sp convertRect: [[[sp subviews] objectAtIndex: 0] frame] toView: nil];
    if (all.origin.x > 1 || NSMaxY(all) < _frame.size.height - 1 || first.size.width > _frame.size.width / 2) return 0;
    return ceil(NSMaxX(first)) + [sp dividerThickness];
}

- (void) drawTitlebar {
    CGContextRef c = (CGContextRef)_context;
    CGFloat W = _frame.size.width, H = _frame.size.height, own = WSTitlebarHeightForStyle(_styleMask);
    BOOL key = [_delegate isKeyWindow];
    BOOL dark = wsDark(_delegate);   /* gilt für Leiste, Titel und graue Knöpfe */
    CGContextSaveGState(c);
    /* Grundzustand: Einheitsmatrix, ganze Fläche (AppKit lässt hier seinen Zustand zurück) */
    CGAffineTransform t = CGContextGetCTM(c);
    CGContextConcatCTM(c, CGAffineTransformInvert(t));
    CGContextClipToRect(c, CGRectMake(0, 0, W, H));
    if (own > 0) {
        /* Durchsichtige/vereinheitlichte Titelleiste (Flag 2 oder 16 von _CLOKE_TITLEBAR, z. B. Logic Pros Projektfenster): wie unter macOS
         * eine Fläche mit der Leiste darunter – die Titelzeile bekommt die Farbe der obersten Inhaltszeile, ohne Trennlinie, Titel mittig.
         * Der Puffer liegt von oben nach unten (Zeile 0 = Oberkante). */
        BOOL unified = _hasTitlebarValues && (_titlebar[2] & 18) && _pixels && _pixelsH > (int)own + 3 && _pixelsW > 8;
        if (unified) {
            const uint32_t px = ((const uint32_t *)_pixels)[(size_t)(own + 2) * _pixelsW + 4];
            CGContextSetRGBFillColor(c, ((px >> 16) & 255) / 255.0, ((px >> 8) & 255) / 255.0, (px & 255) / 255.0, 1);
            CGContextFillRect(c, CGRectMake(0, H - own, W, own));
            /* Schrift nach der Helligkeit der Fläche: Logic Pros Projektfenster ist auch im Dunkelmodus hell */
            dark = ((px >> 16) & 255) * 0.299 + ((px >> 8) & 255) * 0.587 + (px & 255) * 0.114 < 100;
        } else {
            wsSetRGB(c, dark ? 0x323232 : key ? 0xE8E8E8 : 0xF4F4F4, 1);
            CGContextFillRect(c, CGRectMake(0, H - own, W, own));
            wsSetRGB(c, dark ? 0x1E1E1E : 0xC8C8C8, 1);
            CGContextFillRect(c, CGRectMake(0, H - own, W, 1));
        }
        NSString *title = [_delegate title];
        if ([title length] && !(_hasTitlebarValues && (_titlebar[2] & 4))) {
            NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithGraphicsPort: c flipped: NO];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext: g];
            NSDictionary *attr = @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 13],
                                   NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite: dark ? (key ? 0.88 : 0.55) : (key ? 0.15 : 0.55) alpha: 1]};   /* Mac: Titel in der Leiste fett, 13 pt */
            NSSize s = [title sizeWithAttributes: attr];
            /* Dokumentfenster: 16-Punkt-Symbol vor dem Titel, beides zusammen mittig */
            NSString *file = [_delegate representedFilename];
            NSImage *icon = [file length] ? ClkIconForFile(file) : nil;
            CGFloat iw = icon ? 21 : 0;
            CGFloat x = floor((W - s.width - iw) / 2);
            if (x < 80 && !unified) x = 80;
            if (x < 70) x = 70;   /* nicht unter die Ampel */
            if (icon) {
                [icon drawInRect: NSMakeRect(x, floor(H - own + (own - 16) / 2), 16, 16) fromRect: NSZeroRect operation: NSCompositeSourceOver
                        fraction: key ? 1 : 0.5];
                x += iw;
            }
            [title drawAtPoint: NSMakePoint(x, floor(H - own + (own - s.height) / 2)) withAttributes: attr];
            [NSGraphicsContext restoreGraphicsState];
        }
    }
    /* Inhalt bis an die Oberkante, aber sichtbarer Titel (Logic Pros "Choose a Project"): eine eigene Leiste rechts der Seitenleiste, der Titel in deren
     * Mitte; über der Seitenleiste bleibt der Inhalt stehen */
    if (own <= 0 && _hasTitlebarValues && (_titlebar[2] & 1) && !(_titlebar[2] & (2 | 4 | 8)) && [[_delegate title] length] && [self drawsButtons]) {
        CGFloat h = [self buttonsAreaHeight], left = [self sidebarWidth];
        wsSetRGB(c, dark ? 0x323232 : key ? 0xE8E8E8 : 0xF4F4F4, 1);
        CGContextFillRect(c, CGRectMake(left, H - h, W - left, h));
        wsSetRGB(c, dark ? 0x141414 : 0xC8C8C8, 1);
        CGContextFillRect(c, CGRectMake(left, H - h, W - left, 1));
        NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithGraphicsPort: c flipped: NO];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext: g];
        NSDictionary *attr = @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 13],
                               NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite: dark ? (key ? 0.88 : 0.55) : (key ? 0.15 : 0.55) alpha: 1]};
        NSSize s = [[_delegate title] sizeWithAttributes: attr];
        CGFloat x = floor(left + (W - left - s.width) / 2);
        [[_delegate title] drawAtPoint: NSMakePoint(left > 0 ? x : MAX(x, 80), floor(H - h + (h - s.height) / 2)) withAttributes: attr];
        [NSGraphicsContext restoreGraphicsState];
    }
    if ([self drawsButtons]) {
        static const int colors[3] = {0xFF5F57, 0xFEBC2E, 0x28C840}, rims[3] = {0xE14640, 0xDEA123, 0x1AAB29};
        long hide = _hasTitlebarValues ? _titlebar[4] : 0;
        NSUInteger m = _styleMask;
        if (!(m & NSClosableWindowMask)) hide |= 8;
        if (!(m & NSMiniaturizableWindowMask)) hide |= 16;
        if (!(m & NSResizableWindowMask)) hide |= 32;
        for (int i = 0; i < 3; i++) {
            if (hide & (1 << i)) continue;
            NSPoint p = [self buttonCenter: i];
            BOOL grey = !key || (hide & (8 << i));
            wsSetRGB(c, grey ? (dark ? 0x4A4A4A : 0xC9C9C9) : rims[i], 1);
            CGContextFillEllipseInRect(c, CGRectMake(p.x - 7, p.y - 7, 14, 14));
            wsSetRGB(c, grey ? (dark ? 0x5A5A5A : 0xDCDCDC) : colors[i], 1);
            CGContextFillEllipseInRect(c, CGRectMake(p.x - 6.5, p.y - 6.5, 13, 13));
        }
    }
    CGContextRestoreGState(c);
}

/* Linksklick (Fensterkoordinaten): Ampel, Ränder zum Ziehen der Größe */
- (BOOL) handleTitlebarMouseDown: (NSPoint) p clickCount: (NSInteger) clicks {
    if (!(_styleMask & NSTitledWindowMask)) return NO;
    if ([self drawsButtons]) {
        long hide = _hasTitlebarValues ? _titlebar[4] : 0;
        for (int i = 0; i < 3; i++) {
            NSPoint c = [self buttonCenter: i];
            if ((hide & (1 << i)) || (p.x - c.x) * (p.x - c.x) + (p.y - c.y) * (p.y - c.y) > 64) continue;
            if (i == 0 && (_styleMask & NSClosableWindowMask)) [_delegate performClose: nil];
            if (i == 1 && (_styleMask & NSMiniaturizableWindowMask)) [_delegate performMiniaturize: nil];
            if (i == 2 && (_styleMask & NSResizableWindowMask)) [_delegate performZoom: nil];
            return YES;
        }
    }
    if (_styleMask & NSResizableWindowMask) {
        const CGFloat b = 5;
        int edges = 0;
        if (p.y >= _frame.size.height - b) edges |= kWSResizeTop;
        if (p.y < b) edges |= kWSResizeBottom;
        if (p.x < b) edges |= kWSResizeLeft;
        if (p.x >= _frame.size.width - b) edges |= kWSResizeRight;
        if (edges) {
            struct wsRPCSimple d = {{kWSWindowResize, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, _windowID, edges, 0, 0};
            _windowServerRPC(&d, sizeof(d), NULL, NULL);
            return YES;
        }
    }
    return NO;
}

/* --- Bild ----------------------------------------------------------------------------------------------------------------- */

/* Wie der WindowServer von macOS fasst flushBuffer Bilder zusammen: höchstens etwa 60 pro Sekunde, der Rest kommt gesammelt über einen Zeitgeber.
 * Logic Pro flusht das ganze Fenster viel öfter, als der Compositor zeichnen kann. libWindowServer hat drei Puffer; sind alle unterwegs, wartet es bis
 * zu 100 ms und verwirft das Bild dann stillschweigend. Ohne Bremse stand der Hauptthread damit nur noch in windowFreeFrame.
 * Der Abstand wächst mit den Kosten des letzten Bildes, und ein vermutlich verworfenes Bild wird nachgeholt. */
#define WS_FRAME_GAP (1.0 / 60)
#define WS_FRAME_GAP_MAX 0.5
#define WS_FRAME_DROPPED 0.095

static double wsNow(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static void wsFlushTimer(CFRunLoopTimerRef timer, void *info) {
    WSWindow *w = [(WSWindow *)info retain];
    [w cancelFlushTimer];
    [w presentNow];
    [w release];
}

- (void) cancelFlushTimer {
    CFRunLoopTimerRef t = _flushTimer;
    _flushTimer = NULL;
    if (t) { CFRunLoopTimerInvalidate(t); CFRelease(t); }
}

- (void) scheduleFlushAfter: (double) delay {
    if (_flushTimer) return;
    CFRunLoopTimerContext c = {0, self, NULL, NULL, NULL};
    _flushTimer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0, wsFlushTimer, &c);
    CFRunLoopRef rl = CFRunLoopGetMain();
    CFRunLoopAddTimer(rl, _flushTimer, kCFRunLoopCommonModes);
    CFRunLoopAddTimer(rl, _flushTimer, kCFRunLoopDefaultMode);
    CFRunLoopAddTimer(rl, _flushTimer, (CFStringRef)NSModalPanelRunLoopMode);
    CFRunLoopAddTimer(rl, _flushTimer, (CFStringRef)NSEventTrackingRunLoopMode);
}

- (void) flushBuffer {
    if (_context == nil || !_visible) return;
    double wait = _flushEnd + _flushGap - wsNow();
    if (wait > 0) {
        [self scheduleFlushAfter: wait];
        return;
    }
    [self cancelFlushTimer];
    [self presentNow];
}

/* Fenster mit Titel und deckender Hintergrundfarbe haben unter macOS keine Löcher: jede Ansicht zeichnet in eine eigene Ebene darüber. Hier zeichnen alle
 * in einen Puffer; NSRectFill mit durchscheinender Farbe ersetzt dort auch die Deckkraft, und das Fenster dahinter schien durch (Logic Pro, Feld "End"
 * im Bounce-Dialog). Solche Bildpunkte bekommen die Fensterfarbe unterlegt. Der Puffer ist vormultipliziert (BGRA). */
- (void) fillHoles {
    if (!(_styleMask & NSTitledWindowMask) || _pixels == NULL || ![_delegate isOpaque]) return;
    __block NSColor *bg = nil;
    id ap = [_delegate effectiveAppearance];
    void (^resolve)(void) = ^{ bg = [[_delegate backgroundColor] colorUsingColorSpaceName: NSDeviceRGBColorSpace]; };
    if (ap) ((void (*)(id, SEL, id)) objc_msgSend)(ap, sel_registerName("performAsCurrentDrawingAppearance:"), resolve); else resolve();
    if (bg == nil || [bg alphaComponent] < 1) return;
    const uint32_t r = [bg redComponent] * 255 + 0.5, g = [bg greenComponent] * 255 + 0.5, b = [bg blueComponent] * 255 + 0.5;
    uint32_t *px = _pixels;
    for (size_t i = 0, n = (size_t)_pixelsW * _pixelsH; i < n; i++) {
        const uint32_t p = px[i], k = 255 - (p >> 24);
        if (k == 0) continue;
        px[i] = 0xff000000u | MIN(255, ((p >> 16) & 255) + (r * k + 127) / 255) << 16 | MIN(255, ((p >> 8) & 255) + (g * k + 127) / 255) << 8
              | MIN(255, (p & 255) + (b * k + 127) / 255);
    }
}

- (void) presentNow {
    if (_context == nil || !_visible || _transparent) return;
    double start = wsNow();
    O2ContextFlush(_context);
    [self fillHoles];
    if (_styleMask & NSTitledWindowMask) {
        /* Die Titelleiste (fetter Titel, sechs Ellipsen) ist teuer und wurde bei jedem Flush neu gemalt, bei Logic Pros Bounce-Anzeige also pro Bild.
         * Neu gezeichnet wird nur noch, wenn sich Zustand oder Stichprobenpixel (Ampel, Titelmitte, Leistenfarbe) gegenüber dem letzten Zeichnen
         * geändert haben – der Puffer bleibt zwischen Flushes erhalten, überschreibt der Inhalt die Leiste, weichen die Pixel ab. */
        uint32_t sig[12]; int ns = [self titlebarSignature: sig];
        if (!_tbSigValid || ns != _tbSigN || memcmp(sig, _tbSig, ns * sizeof(uint32_t)) != 0) {
            [self drawTitlebar];
            O2ContextFlush(_context);
            _tbSigN = [self titlebarSignature: _tbSig];
            _tbSigValid = YES;
        }
    }
    if (getenv("CLOKE_WS_TRACE") && _pixels) {
        const uint32_t *px = _pixels;
        size_t n = (size_t)_pixelsW * _pixelsH, set = 0, opaque = 0;
        for (size_t i = 0; i < n; i++) { if (px[i]) set++; if ((px[i] >> 24) == 0xff) opaque++; }
        fprintf(stderr, "[clokeos-ws] Fenster %d %dx%d style 0x%lx opaque=%d: %zu/%zu Pixel gesetzt, %zu deckend, Mitte 0x%08x\n", _windowID,
                _pixelsW, _pixelsH, (unsigned long)_styleMask, [_delegate isOpaque], set, n, opaque, px[n / 2 + _pixelsW / 2]);
    }
    struct wsRPCWindow d;
    wsFill(&d, kWSWindowFlush, _windowID, _frame, _styleMask, NORMAL, nil, _level);
    /* Hinter einem Blatt ist das Fenster wie auf dem Mac abgedunkelt. libWindowServer kopiert den Puffer beim Flush: für die Dauer des Aufrufs
     * dunkel, danach steht das Original wieder da, und AppKit merkt nichts davon. */
    uint32_t *bright = _pixels && [_delegate attachedSheet] ? malloc(_pixelsSize) : NULL;
    if (bright) {
        memcpy(bright, _pixels, _pixelsSize);
        uint32_t *px = _pixels;
        for (size_t i = 0, n = _pixelsSize / 4; i < n; i++) {
            uint32_t v = px[i];
            px[i] = (v & 0xff000000u) | ((((v & 0xff00ff) * 120) >> 8) & 0xff00ff) | ((((v & 0x00ff00) * 120) >> 8) & 0x00ff00);
        }
    }
    double rpc = wsNow();
    _windowServerRPC(&d, sizeof(d), NULL, NULL);
    _flushEnd = wsNow();
    if (bright) {
        memcpy(_pixels, bright, _pixelsSize);
        free(bright);
    }
    _flushGap = MIN(MAX(WS_FRAME_GAP, 2 * (_flushEnd - start)), WS_FRAME_GAP_MAX);
    if (_flushEnd - rpc >= WS_FRAME_DROPPED) [self scheduleFlushAfter: _flushGap];
}

/* --- Ereignisse des Compositors ------------------------------------------------------------------------------------------- */

- (void) serverConfiguredSize: (NSSize) size {
    O2Rect f = _frame;
    f.origin.y += f.size.height - size.height;   /* Oberkante bleibt */
    f.size = size;
    [self applyFrame: f];
    [_delegate platformWindow: self frameChanged: _frame didSize: YES];
    [_delegate displayIfNeeded];
}

- (void) serverMovedToTopLeft: (NSPoint) p {
    CGFloat screenH = [(WSDisplay *)[NSDisplay currentDisplay] screenHeight];
    _frame.origin = NSMakePoint(p.x, screenH - p.y - _frame.size.height);
    [_delegate platformWindow: self frameChanged: _frame didSize: NO];
}

- (void) serverFocus: (BOOL) gained {
    if (gained) {
        if ([_delegate attachedSheet]) {
            [[_delegate attachedSheet] makeKeyAndOrderFront: _delegate];
            return;
        }
        WSWindow *before = wsFocusEcho;
        wsFocusEcho = self;
        @try {
            [_delegate platformWindowActivated: self displayIfNeeded: YES];
        } @finally {
            wsFocusEcho = before;
        }
    } else {
        [_delegate platformWindowDeactivated: self checkForAppDeactivation: NO];
    }
    /* Ampel grau oder farbig */
    if (_styleMask & NSTitledWindowMask) [self flushBuffer];
}

- (void) setLastKnownCursorPosition: (CGPoint) point { _lastMotionPos = point; }
- (NSPoint) mouseLocationOutsideOfEventStream { return _lastMotionPos; }

@end
