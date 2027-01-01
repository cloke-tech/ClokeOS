/* WSDisplay: NSDisplay über PureDarwins libWindowServer (WSDisplay.h).
 *
 * Farben (colorWithName:) und Schriftsuche über fontconfig sind aus Darlings X11Display.m übernommen
 * (darling-cocotron, Copyright (c) 2008 Johannes Fortmann, MIT-Lizenz); sie hängen nicht an X11. */
#import <AppKit/AppKit.h>
#import <AppKit/NSToolTipWindow.h>
#import <AppKit/NSDisplay.h>
#import <AppKit/NSFontTypeface.h>
#import <AppKit/NSScreen.h>
#import <AppKit/NSRaise.h>
#import <Onyx2D/O2Font_freetype.h>
#import <WindowServer/rpc.h>
#import <fontconfig/fontconfig.h>
#include <pthread.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/socket.h>

#import "NSEvent_mouse.h"
#import "WSDisplay.h"
#import "WSWindow.h"

void NSColorSetCatalogColor(NSColorListName catalogName, NSColorName colorName, NSColor *color);
CGRect ClokePDDisplayBounds(void);

@interface NSScreen (WSPrivate)
- (void) setCgDirectDisplayID: (CGDirectDisplayID) displayID;
@end

/* --- Warteschlange zwischen dem Empfangsfaden und dem Hauptfaden ----------------------------------------------------------- */

#define WS_QUEUE 1024
static struct mach_event wsQueue[WS_QUEUE];
static unsigned wsHead, wsTail;
static pthread_mutex_t wsLock = PTHREAD_MUTEX_INITIALIZER;
static int wsWakeWrite = -1;

static void *wsReceiveThread(void *unused) {
    PortMessage *msg = malloc(sizeof(PortMessage));
    while (msg && _windowServerReceiveMessage(msg)) {
        if (msg->header.msgh_id != MSG_ID_INLINE || msg->code != CODE_INPUT_EVENT || msg->len != sizeof(struct mach_event))
            continue;
        pthread_mutex_lock(&wsLock);
        unsigned next = (wsTail + 1) % WS_QUEUE;
        if (next != wsHead) {   /* voll: das Ereignis fällt weg, der Hauptfaden hängt */
            memcpy(&wsQueue[wsTail], msg->data, sizeof(struct mach_event));
            wsTail = next;
        }
        pthread_mutex_unlock(&wsLock);
        char b = 1;
        write(wsWakeWrite, &b, 1);
    }
    free(msg);
    return NULL;
}

/* Darlings CoreFoundation hat kein CFFileDescriptor: ein Socket-Paar mit CFSocket wie X11Display */
static void wsWakeCallback(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) {
    char buf[256];
    while (read(CFSocketGetNative(s), buf, sizeof(buf)) > 0) {}
    [(WSDisplay *)info processPendingEvents];
}

/* --- Mauszeiger ------------------------------------------------------------------------------------------------------------ */

@interface WSCursor : NSObject {
@public
    NSString *_name;
    uint32_t *_argb;
    int _w, _h, _hx, _hy;
}
@end

@implementation WSCursor
- (void) dealloc {
    [_name release];
    free(_argb);
    [super dealloc];
}
- (void) apply {
    if (_argb) _windowServerSetCursorImage(_argb, _w, _h, _hx, _hy);
    else _windowServerSetCursorNamed([_name UTF8String] ?: "left_ptr");
}
@end

/* Am Mac gemessen: Funktionstasten (Zeichen ab U+F700) tragen NSFunctionKeyMask, Pfeile und Ziffernblock NSNumericPadKeyMask. Logic Pro
 * unterscheidet daran Ziffernblock und Ziffernreihe. */
static NSUInteger key_flags(unsigned int code, NSString *chars) {
    unichar c = [chars length] ? [chars characterAtIndex: 0] : 0;
    NSUInteger f = c >= 0xF700 && c <= 0xF8FF ? NSFunctionKeyMask : 0;
    if ((c >= NSUpArrowFunctionKey && c <= NSRightArrowFunctionKey) || (code >= 65 && code <= 92 && code != 72 && code != 73 && code != 74 && code != 79 && code != 80 && code != 90))
        f |= NSNumericPadKeyMask;
    return f;
}

@implementation WSDisplay

- init {
    /* ohne Compositor (Konsole, ssh) gibt es kein WS-Backend */
    if (!_windowServerConnect()) {
        [self release];
        return nil;
    }
    if (!(self = [super init])) return nil;
    _windowsByID = [NSMutableDictionary new];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, _wakePipe) != 0) {
        [self release];
        return nil;
    }
    fcntl(_wakePipe[0], F_SETFL, O_NONBLOCK);
    fcntl(_wakePipe[0], F_SETFD, FD_CLOEXEC);
    fcntl(_wakePipe[1], F_SETFD, FD_CLOEXEC);
    wsWakeWrite = _wakePipe[1];
    CFSocketContext ctx = {0, self, NULL, NULL, NULL};
    _wakeFD = CFSocketCreateWithNative(kCFAllocatorDefault, _wakePipe[0], kCFSocketReadCallBack, wsWakeCallback, &ctx);
    _wakeSource = CFSocketCreateRunLoopSource(kCFAllocatorDefault, _wakeFD, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), _wakeSource, kCFRunLoopCommonModes);
    pthread_t t;
    pthread_create(&t, NULL, wsReceiveThread, NULL);
    pthread_detach(t);
    return self;
}

- (CGWindow *) newWindowWithDelegate: (NSWindow *) delegate {
    return [[WSWindow alloc] initWithDelegate: delegate];
}

- (void) setWindow: (WSWindow *) window forID: (int) windowID {
    NSNumber *k = [NSNumber numberWithInt: windowID];
    /* nicht gehalten: NSWindow hält sein WSWindow, das sich in -invalidate hier austrägt */
    if (window) [_windowsByID setObject: [NSValue valueWithNonretainedObject: window] forKey: k];
    else [_windowsByID removeObjectForKey: k];
}

- (WSWindow *) windowForID: (int) windowID {
    return [[_windowsByID objectForKey: [NSNumber numberWithInt: windowID]] nonretainedObjectValue];
}

/* --- Bildschirm -------------------------------------------------------------------------------------------------------------- */

- (CGFloat) screenHeight {
    CGRect b = ClokePDDisplayBounds();
    return b.size.height > 0 ? b.size.height : 768;
}

- (NSArray *) screens {
    if (_screens) return [[_screens retain] autorelease];
    CGRect b = ClokePDDisplayBounds();
    if (b.size.width <= 0 || b.size.height <= 0) b = CGRectMake(0, 0, 1024, 768);
    NSRect visible = b;
    BOOL known = NO;
    struct wsRPCSimple q = {{kWSGetUsableArea, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, 0, 0, 0, 0}, r = {0};
    int len = sizeof(r);
    if (_windowServerRPC(&q, sizeof(q), &r, &len) == KERN_SUCCESS && r.val3 > 0 && r.val4 > 0)
        visible = NSMakeRect(r.val1, r.val2, r.val3, r.val4), known = YES;
    // PD 26.5s Compositor schickt usable_area nicht (getestet 2026-12-11): dann Menüleiste (26 px) und Dock (75 px) von PD abziehen,
    // sonst legt AppKit Dialoge unter das Dock
    if (!known) visible = NSMakeRect(b.origin.x, b.origin.y + 75, b.size.width, b.size.height - 75 - 26);
    NSScreen *s = [[[NSScreen alloc] initWithFrame: b visibleFrame: visible] autorelease];
    if ([s respondsToSelector: @selector(setCgDirectDisplayID:)]) [s setCgDirectDisplayID: 1];
    NSArray *a = [NSArray arrayWithObject: s];
    if (getenv("CLOKE_WS_TRACE"))
        fprintf(stderr, "[clokeos-ws] Bildschirm %.0fx%.0f, frei %.0f,%.0f %.0fx%.0f%s\n", b.size.width, b.size.height, visible.origin.x,
                visible.origin.y, visible.size.width, visible.size.height, known ? "" : " (geschätzt, Compositor meldet nichts)");
    // Den freien Bereich meldet der Compositor erst nach dem Verbinden; bis dahin jedes Mal neu fragen statt den ganzen Bildschirm zu merken
    if (known) _screens = [a retain];
    return a;
}

- (NSArray *) modesForScreen: (int) screenIndex { return [NSArray array]; }
- (NSDictionary *) currentModeForScreen: (int) screenIndex { return nil; }
- (BOOL) setMode: (NSDictionary *) mode forScreen: (int) screenIndex { return NO; }

- (NSPoint) mouseLocation {
    struct wsRPCSimple q = {{kCGGetMouseLocation, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, 0, 0, 0, 0}, r = {0};
    int len = sizeof(r);
    if (_windowServerRPC(&q, sizeof(q), &r, &len) != KERN_SUCCESS) return NSZeroPoint;
    return NSMakePoint(r.val1, r.val2);
}

- (NSUInteger) currentModifierFlags { return _modifiers; }

/* --- Tastatur ---------------------------------------------------------------------------------------------------------------- */

- (UCKeyboardLayout *) keyboardLayout: (uint32_t *) byteLength {
    if (byteLength) *byteLength = 0;
    return NULL;
}
- (int) keyboardLayoutId { return -1; }
- (void) keyboardLayoutName: (NSString **) name fullName: (NSString **) fullName {
    if (name) *name = @"?";
    if (fullName) *fullName = @"?";
}

/* --- Fensterrahmen: die Titelleiste, die WSWindow selbst zeichnet ---------------------------------------------------------- */

- (CGRect) insetRect: (CGRect) frame forNativeWindowBorderWithStyle: (NSUInteger) styleMask {
    frame.size.height -= WSTitlebarHeightForStyle(styleMask);
    return frame;
}

- (CGRect) outsetRect: (CGRect) frame forNativeWindowBorderWithStyle: (NSUInteger) styleMask {
    frame.size.height += WSTitlebarHeightForStyle(styleMask);
    return frame;
}

/* --- Zeiger ------------------------------------------------------------------------------------------------------------------ */

- (void) hideCursor { _windowServerSetCursorHidden(1); }
- (void) unhideCursor { _windowServerSetCursorHidden(0); }

- (id) cursorWithName: (NSString *) name {
    static NSDictionary *names;
    if (!names)
        names = [@{@"arrowCursor": @"left_ptr", @"closedHandCursor": @"grabbing", @"crosshairCursor": @"crosshair",
                   @"IBeamCursor": @"xterm", @"openHandCursor": @"grab", @"pointingHandCursor": @"hand2",
                   @"resizeDownCursor": @"bottom_side", @"resizeLeftCursor": @"left_side",
                   @"resizeLeftRightCursor": @"sb_h_double_arrow", @"resizeRightCursor": @"right_side",
                   @"resizeUpCursor": @"top_side", @"resizeUpDownCursor": @"sb_v_double_arrow",
                   @"operationNotAllowedCursor": @"not-allowed", @"dragCopyCursor": @"copy", @"dragLinkCursor": @"alias"} retain];
    WSCursor *c = [[WSCursor new] autorelease];
    c->_name = [[names objectForKey: name] ?: @"left_ptr" copy];
    return c;
}

- (id) cursorWithImage: (NSImage *) image hotSpot: (NSPoint) hotSpot {
    WSCursor *c = [[WSCursor new] autorelease];
    NSSize s = [image size];
    int w = (int)s.width, h = (int)s.height;
    if (w <= 0 || h <= 0 || w > 256 || h > 256) {
        c->_name = @"left_ptr";
        return c;
    }
    c->_argb = calloc((size_t)w * h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(c->_argb, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (ctx) {
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext: [NSGraphicsContext graphicsContextWithGraphicsPort: ctx flipped: NO]];
        [image drawInRect: NSMakeRect(0, 0, w, h) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(ctx);
    }
    c->_w = w;
    c->_h = h;
    c->_hx = (int)hotSpot.x;
    c->_hy = (int)hotSpot.y;
    return c;
}

- (void) setCursor: (id) cursor {
    if ([cursor isKindOfClass: [WSCursor class]]) [(WSCursor *)cursor apply];
}

- (void) beep {}
- (NSTimeInterval) textCaretBlinkInterval { return 0.5; }
- (CGFloat) scrollerWidth { return 15.0; }
- (CGFloat) doubleClickInterval { return 0.5; }
/* WSPasteboard.m */
extern NSPasteboard *WSPasteboardNamed(NSString *name);
extern NSDraggingManager *WSDragging(void);
extern void WSForeignDrag(int code, NSWindow *window, NSPoint loc);
- (NSPasteboard *) pasteboardWithName: (NSString *) name { return WSPasteboardNamed(name); }
- (NSDraggingManager *) draggingManager { return WSDragging(); }
/* Zeiger setzen (CGWarpMouseCursorPosition, Bildschirmpunkte von links oben) und vom Zeichen lösen
 * (CGAssociateMouseAndMouseCursorPosition): Logic Pro hält so den Zeiger beim Drehen seiner Regler fest (Test drg) */
- (void) warpMouse: (NSPoint) position {
    struct wsRPCSimple q = {{kCGWarpMouseCursorPosition, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, (int) lround(position.x), (int) lround(position.y), 0, 0};
    _windowServerRPC(&q, sizeof q, NULL, NULL);
}
- (void) grabMouse: (BOOL) connected {
    struct wsRPCSimple q = {{kCGAssociateMouseAndMouseCursorPosition, sizeof(struct wsRPCSimple) - sizeof(struct wsRPCBase)}, connected ? 1 : 0, 0, 0, 0};
    _windowServerRPC(&q, sizeof q, NULL, NULL);
}

- (NSArray *) orderedWindowNumbers {
    NSMutableArray *a = [NSMutableArray array];
    for (NSWindow *w in [NSApp windows]) [a addObject: @([w windowNumber])];
    return a;
}

- (int) runModalPageLayoutWithPrintInfo: (NSPrintInfo *) printInfo { return 0; }
- (int) runModalPrintPanelWithPrintInfoDictionary: (NSMutableDictionary *) attributes { return 0; }
- (O2Context *) graphicsPortForPrintOperationWithView: (NSView *) view printInfo: (NSPrintInfo *) printInfo pageRange: (NSRange) pageRange {
    return nil;
}
- (int) savePanel: (NSSavePanel *) savePanel runModalForDirectory: (NSString *) directory file: (NSString *) file { return 0; }
- (int) openPanel: (NSOpenPanel *) openPanel runModalForDirectory: (NSString *) directory file: (NSString *) file types: (NSArray *) types {
    return 0;
}

/* --- Ereignisse -------------------------------------------------------------------------------------------------------------- */

- (NSEvent *) nextEventMatchingMask: (NSEventMask) mask untilDate: (NSDate *) untilDate inMode: (NSRunLoopMode) mode dequeue: (BOOL) dequeue {
    [self processPendingEvents];
    return [super nextEventMatchingMask: mask untilDate: untilDate inMode: mode dequeue: dequeue];
}

- (NSInteger) clicksFor: (int) button {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    _clickCount[button] = now - _lastClickTime[button] < [self doubleClickInterval] ? _clickCount[button] + 1 : 1;
    _lastClickTime[button] = now;
    return _clickCount[button];
}

/* Klick und Taste nehmen den Hilfetext weg, auch einen noch wartenden */
static void wsHideToolTip(void) {
    NSWindow *tip = [NSToolTipWindow sharedToolTipWindow];
    [NSObject cancelPreviousPerformRequestsWithTarget: tip selector: @selector(orderFront:) object: nil];
    if ([tip isVisible]) [tip orderOut: nil];
}

- (void) postMachEvent: (const struct mach_event *) me {
    static BOOL swallowUp;
    WSWindow *pw = [self windowForID: me->windowID];
    NSWindow *window = [pw delegate];
    NSPoint loc = NSMakePoint(me->x, me->y);
    NSEvent *e = nil;

    switch (me->code) {
    case WS_EVENT_FOCUS_GAINED:
    case WS_EVENT_FOCUS_LOST:
        [pw serverFocus: me->code == WS_EVENT_FOCUS_GAINED];
        return;
    case WS_EVENT_CONFIGURE:
        [pw serverConfiguredSize: NSMakeSize(me->dx, me->dy)];
        return;
    case WS_EVENT_MOVED:
        [pw serverMovedToTopLeft: NSMakePoint(me->x, me->y)];
        return;
    case WS_EVENT_CLOSE:
        [window performClose: nil];
        return;
    case WS_EVENT_USABLE_AREA:
        [_screens release];
        _screens = nil;
        return;
    case WS_EVENT_DRAG_ENTER: case WS_EVENT_DRAG_MOTION: case WS_EVENT_DRAG_LEAVE: case WS_EVENT_DRAG_DROP:
        WSForeignDrag(me->code, window, loc);
        return;
    }

    // Umschalttasten: der Server meldet sie als gewöhnliche Tasten mit dem Zustand vor dem Ereignis; macOS meldet NSFlagsChanged
    // mit dem Zustand danach und nie NSKeyDown (Test fch)
    if ((me->code == NSKeyDown || me->code == NSKeyUp) && me->keycode >= 54 && me->keycode <= 63) {
        static const unsigned int bits[] = { NSCommandKeyMask, NSCommandKeyMask, NSShiftKeyMask, NSAlphaShiftKeyMask, NSAlternateKeyMask,
                                             NSControlKeyMask, NSShiftKeyMask, NSAlternateKeyMask, NSControlKeyMask, NSFunctionKeyMask };
        unsigned int bit = bits[me->keycode - 54];
        if (me->repeat || (me->keycode == 57 && me->code == NSKeyUp)) return; // die Feststelltaste schaltet beim Drücken um
        _modifiers = me->keycode == 57 ? me->mods ^ bit : me->code == NSKeyDown ? me->mods | bit : me->mods & ~bit;
        if (window == nil) return;
        [self postEvent: [NSEvent keyEventWithType: NSFlagsChanged location: loc modifierFlags: _modifiers
                                         timestamp: [NSDate timeIntervalSinceReferenceDate] windowNumber: [window windowNumber] context: nil
                                        characters: @"" charactersIgnoringModifiers: @"" isARepeat: NO keyCode: me->keycode] atStart: NO];
        return;
    }
    _modifiers = me->mods;
    if (me->code == NSLeftMouseDown || me->code == NSRightMouseDown || me->code == NSOtherMouseDown || me->code == NSKeyDown) wsHideToolTip();
    if (window == nil) return;

    switch (me->code) {
    case NSKeyDown:
    case NSKeyUp:
        e = [NSEvent keyEventWithType: me->code
                             location: loc
                        modifierFlags: me->mods | key_flags(me->keycode, [NSString stringWithUTF8String: me->charsIg])
                            timestamp: [NSDate timeIntervalSinceReferenceDate]
                         windowNumber: [window windowNumber]
                              context: nil
                           characters: [NSString stringWithUTF8String: me->chars] ?: @""
          charactersIgnoringModifiers: [NSString stringWithUTF8String: me->charsIg] ?: @""
                            isARepeat: me->repeat != 0
                              keyCode: me->keycode];
        break;
    case NSLeftMouseDown: {
        NSInteger clicks = [self clicksFor: 0];
        if ([pw handleTitlebarMouseDown: loc clickCount: clicks]) {
            swallowUp = YES;
            return;
        }
        e = [NSEvent mouseEventWithType: NSLeftMouseDown location: loc modifierFlags: me->mods window: window
                             clickCount: clicks deltaX: 0 deltaY: 0];
        break;
    }
    case NSLeftMouseUp:
        if (swallowUp) {
            swallowUp = NO;
            return;
        }
        e = [NSEvent mouseEventWithType: NSLeftMouseUp location: loc modifierFlags: me->mods window: window
                             clickCount: _clickCount[0] deltaX: 0 deltaY: 0];
        break;
    case NSRightMouseDown:
    case NSRightMouseUp:
        e = [NSEvent mouseEventWithType: me->code location: loc modifierFlags: me->mods window: window
                             clickCount: me->code == NSRightMouseDown ? [self clicksFor: 1] : _clickCount[1] deltaX: 0 deltaY: 0];
        break;
    case NSOtherMouseDown:
    case NSOtherMouseUp:
        e = [NSEvent mouseEventWithType: me->code location: loc modifierFlags: me->mods window: window
                             clickCount: me->code == NSOtherMouseDown ? [self clicksFor: 2] : _clickCount[2] deltaX: 0 deltaY: 0];
        [(NSEvent_mouse *)e _setButtonNumber: 2];
        break;
    case NSMouseMoved:
    case NSLeftMouseDragged:
    case NSRightMouseDragged:
    case 27:   /* NSOtherMouseDragged, in Cocotrons NSEvent.h nicht benannt */
        [pw setLastKnownCursorPosition: loc];
        if (me->code == NSMouseMoved && ![window acceptsMouseMovedEvents]) {
            [window platformWindowSetCursorEvent: pw];
            return;
        }
        /* wartende Ziehereignisse gehen in dem neuen auf, ihre Wegstrecke bleibt erhalten */
        CGFloat dx = me->dx, dy = me->dy;
        if (me->code == NSLeftMouseDragged) {
            NSEvent *old;
            while ((old = [_eventQueue lastObject]) && [old type] == NSLeftMouseDragged) {
                dx += [old deltaX]; dy += [old deltaY];
                [_eventQueue removeLastObject];
            }
        }
        e = [NSEvent mouseEventWithType: me->code location: loc modifierFlags: me->mods window: window
                             clickCount: 1 deltaX: dx deltaY: dy];
        [self postEvent: e atStart: NO];
        [window platformWindowSetCursorEvent: pw];
        return;
    case NSScrollWheel:
        e = [NSEvent mouseEventWithType: NSScrollWheel location: loc modifierFlags: me->mods window: window
                             clickCount: 0 deltaX: me->dx deltaY: me->dy];
        break;
    default:
        return;   /* Betreten/Verlassen: Cocotron führt die Zeigerbereiche selbst */
    }
    if (e) [self postEvent: e atStart: NO];
}

- (void) processPendingEvents {
    for (;;) {
        struct mach_event me;
        pthread_mutex_lock(&wsLock);
        if (wsHead == wsTail) {
            pthread_mutex_unlock(&wsLock);
            return;
        }
        me = wsQueue[wsHead];
        wsHead = (wsHead + 1) % WS_QUEUE;
        pthread_mutex_unlock(&wsLock);
        NSAutoreleasePool *pool = [NSAutoreleasePool new];
        @try {
            [self postMachEvent: &me];
        } @catch (NSException *x) {
            NSLog(@"WSDisplay: %@", x);
        }
        [pool release];
    }
}

/* --- Farben und Schriften (aus X11Display.m) --------------------------------------------------------------------------------- */

- (NSColor *) colorWithName: (NSString *) colorName {
    if ([colorName isEqual: @"controlColor"])
        return [NSColor colorWithCalibratedWhite: 0.93 alpha: 1.0];
    if ([colorName isEqual: @"disabledControlTextColor"])
        return [NSColor grayColor];
    if ([colorName isEqual: @"controlTextColor"])
        return [NSColor blackColor];
    if ([colorName isEqual: @"menuBackgroundColor"])
        return [NSColor colorWithCalibratedWhite: 0.9 alpha: 1.0];
    if ([colorName isEqual: @"mainMenuBarColor"])
        return [NSColor colorWithCalibratedWhite: 0.9 alpha: 1.0];
    if ([colorName isEqual: @"controlShadowColor"])
        return [NSColor darkGrayColor];
    if ([colorName isEqual: @"selectedControlColor"])
        return [NSColor blueColor];
    if ([colorName isEqual: @"controlBackgroundColor"])
        return [NSColor whiteColor];
    if ([colorName isEqual: @"controlLightHighlightColor"])
        return [NSColor lightGrayColor];
    if ([colorName isEqual: @"headerColor"])
        return [NSColor greenColor];
    if ([colorName isEqual: @"textBackgroundColor"])
        return [NSColor whiteColor];
    if ([colorName isEqual: @"textColor"])
        return [NSColor blackColor];
    if ([colorName isEqual: @"selectedTextColor"])
        return [NSColor whiteColor];
    if ([colorName isEqual: @"headerTextColor"])
        return [NSColor blackColor];
    if ([colorName isEqual: @"menuItemTextColor"])
        return [NSColor blackColor];
    if ([colorName isEqual: @"selectedMenuItemTextColor"])
        return [NSColor whiteColor];
    if ([colorName isEqual: @"selectedMenuItemColor"])
        return [NSColor blueColor];
    if ([colorName isEqual: @"selectedControlTextColor"])
        return [NSColor blackColor];
    if ([colorName isEqual: @"windowFrameColor"])
        return [NSColor lightGrayColor];
    if ([colorName isEqual: @"shadowColor"])
        return [NSColor colorWithGenericGamma22White: 0.0f alpha: 1.0f];
    if ([colorName isEqual: @"alternateSelectedControlTextColor"])
        return [NSColor colorWithGenericGamma22White: 1.0f alpha: 1.0f];
    if ([colorName isEqual: @"labelColor"])
        return [NSColor colorWithSRGBRed: 0.0f
                                   green: 0.0f
                                    blue: 0.0f
                                   alpha: 0.847059f];
    if ([colorName isEqual: @"linkColor"])
        return [NSColor colorWithSRGBRed: 0.0f
                                   green: 0.411765f
                                    blue: 0.850980f
                                   alpha: 1.0f];
    if ([colorName isEqual: @"unemphasizedSelectedTextColor"])
        return [NSColor
                colorWithGenericGamma22White: 0.0f /* 1.0f on dark mode */
                                               alpha: 1.0f];
    if ([colorName isEqual: @"selectedContentBackgroundColor"])
        return [NSColor colorWithSRGBRed: 0.0f
                                   green: 0.388235f /* 0.345098f on dark mode */
                                    blue: 0.882353f /* 0.815686f on dark mode */
                                   alpha: 1.0f];
    if ([colorName isEqual: @"unemphasizedSelectedContentBackgroundColor"])
        return [NSColor colorWithSRGBRed: 0.862745f /* 0.274510f on dark mode */
                                   green: 0.862745f /* 0.274510f on dark mode */
                                    blue: 0.862745f /* 0.274510f on dark mode */
                                   alpha: 1.0f];
    if ([colorName isEqual: @"alternatingContentBackgroundColor"])
        return [NSColor colorWithSRGBRed: 0.956863f
                                   green: 0.960784f
                                    blue: 0.960784f
                                   alpha: 1.0f];
    if ([colorName isEqual: @"selectedTextBackgroundColor"])
        return [NSColor colorWithCalibratedRed: 0.20f
                                         green: 0.55f
                                          blue: 1.00f
                                         alpha: 1.00f];
    if ([colorName isEqual: @"alternateSelectedControlColor"])
        return [NSColor colorWithSRGBRed: 0.0f
                                   green: 0.411765f
                                    blue: 0.850980f
                                    alpha: 1.0f];
    if ([colorName isEqual: @"controlDarkShadowColor"])
        return [NSColor colorWithCalibratedRed: 0.0f
                                         green: 0.0f
                                          blue: 0.0f
                                         alpha: 1.0f];
    if ([colorName isEqual: @"controlHighlightColor"])
        return [NSColor colorWithCalibratedRed: 0.890097f
                                         green: 0.890097f
                                          blue: 0.890097f
                                         alpha: 1.0f];
    if ([colorName isEqual: @"gridColor"])
        return [NSColor colorWithGenericGamma22White: 0.80f alpha: 1.0f];
    if ([colorName isEqual: @"highlightColor"])
        return [NSColor colorWithGenericGamma22White: 1.0f alpha: 1.0f];
    if ([colorName isEqual: @"keyboardFocusIndicatorColor"])
        return [NSColor colorWithSRGBRed: 0.231373f
                                   green: 0.60f
                                    blue: 0.988235f
                                    alpha: 1.0f];
    if ([colorName isEqual: @"knobColor"])
        return [NSColor colorWithSRGBRed: 0.60f
                                   green: 0.60f
                                    blue: 0.733333f
                                    alpha: 1.0f];
    if ([colorName isEqual: @"scrollBarColor"])
        return [NSColor colorWithSRGBRed: 0.666667f
                                   green: 0.666667f
                                    blue: 0.666667f
                                    alpha: 1.0f];
    if ([colorName isEqual: @"secondarySelectedControlColor"])
        return [NSColor colorWithSRGBRed: 0.862745f
                                   green: 0.862745f
                                    blue: 0.862745f
                                    alpha: 1.0f];
    if ([colorName isEqual: @"selectedKnobColor"])
        return [NSColor colorWithSRGBRed: 0.40f
                                   green: 0.40f
                                    blue: 0.60f
                                    alpha: 1.0f];

    NSLog(@"missing color for %@", colorName);
    return [NSColor redColor];
}

- (void) _addSystemColor: (NSColor *) result forName: (NSString *) colorName {
    NSColorSetCatalogColor(@"System", colorName, result);
}

- (NSSet *) allFontFamilyNames {
    FcPattern *pat = FcPatternCreate();
    FcObjectSet *props = FcObjectSetBuild(FC_FAMILY, NULL);

    FcFontSet *set = FcFontList(O2FontSharedFontConfig(), pat, props);
    NSMutableSet *ret = [NSMutableSet set];

    for (int i = 0; i < set->nfont; i++) {
        FcChar8 *family;
        if (FcPatternGetString(set->fonts[i], FC_FAMILY, 0, &family) ==
            FcResultMatch) {
            [ret addObject: [NSString stringWithUTF8String: (const char *)
                                                                    family]];
        }
    }

    FcPatternDestroy(pat);
    FcObjectSetDestroy(props);
    FcFontSetDestroy(set);
    return ret;
}

- (NSString *) substituteFamilyName: (NSString *) familyName {
    FcConfig *config = O2FontSharedFontConfig();

    FcPattern *pat = FcNameParse((FcChar8 *) [familyName UTF8String]);
    FcConfigSubstitute(config, pat, FcMatchPattern);
    FcDefaultSubstitute(pat);

    FcResult fcResult;
    FcPattern *match = FcFontMatch(config, pat, &fcResult);
    FcPatternDestroy(pat);
    if (match == NULL)
        return NULL;

    FcChar8 *rawRes = NULL;
    FcPatternGetString(match, FC_FAMILY, 0, &rawRes);

    NSString *res = nil;
    if (rawRes != NULL) {
        res = [NSString stringWithUTF8String: (char *) rawRes];
    }

    FcPatternDestroy(match);
    return res;
}

- (NSArray<NSFontTypeface *> *) fontTypefacesForFamilyName:
        (NSString *) familyName
{
    familyName = [self substituteFamilyName: familyName];
    if (familyName == nil) {
        return @[];
    }
    FcPattern *pat = FcPatternCreate();
    FcPatternAddString(pat, FC_FAMILY,
                       (unsigned char *) [familyName UTF8String]);
    FcObjectSet *props = FcObjectSetBuild(FC_FAMILY, FC_STYLE, FC_SLANT,
                                          FC_WIDTH, FC_WEIGHT, "postscriptname", NULL);

    FcFontSet *set = FcFontList(O2FontSharedFontConfig(), pat, props);
    NSMutableArray *ret = [NSMutableArray array];

    for (int i = 0; i < set->nfont; i++) {
        FcChar8 *typeface;
        FcPattern *p = set->fonts[i];
        if (FcPatternGetString(p, FC_STYLE, 0, &typeface) == FcResultMatch) {
            NSString *traitName =
                    [NSString stringWithUTF8String: (const char *) typeface];
            /* PostScript-Name wie auf dem Mac, wenn er eindeutig ist; Ausprägungen variabler Schriften teilen sich einen */
            FcChar8 *ps = NULL;
            NSString *name = nil;
            if (FcPatternGetString(p, "postscriptname", 0, &ps) == FcResultMatch && ps[0]) {
                int same = 0;
                FcChar8 *other;
                for (int j = 0; j < set->nfont; j++)
                    if (FcPatternGetString(set->fonts[j], "postscriptname", 0, &other) == FcResultMatch && strcmp((char *) other, (char *) ps) == 0) same++;
                if (same == 1) name = [NSString stringWithUTF8String: (const char *) ps];
            }
            if (name == nil) {
                FcPatternDel(p, "postscriptname");
                FcChar8 *pattern = FcNameUnparse(p);
                name = [NSString stringWithUTF8String: (const char *) pattern];
                FcStrFree(pattern);
            }

            NSFontTraitMask traits = 0;
            int slant, width, weight;
            FcPatternGetInteger(p, FC_SLANT, FC_SLANT_ROMAN, &slant);
            FcPatternGetInteger(p, FC_WIDTH, FC_WIDTH_NORMAL, &width);
            FcPatternGetInteger(p, FC_WEIGHT, FC_WEIGHT_REGULAR, &weight);

            switch (slant) {
            case FC_SLANT_OBLIQUE:
            case FC_SLANT_ITALIC:
                traits |= NSItalicFontMask;
                break;
            default:
                traits |= NSUnitalicFontMask;
                break;
            }

            if (weight <= FC_WEIGHT_LIGHT)
                traits |= NSUnboldFontMask;
            else if (weight >= FC_WEIGHT_SEMIBOLD)
                traits |= NSBoldFontMask;

            if (width <= FC_WIDTH_SEMICONDENSED)
                traits |= NSNarrowFontMask;
            else if (width >= FC_WIDTH_SEMIEXPANDED)
                traits |= NSExpandedFontMask;

            NSFontTypeface *face =
                    [[NSFontTypeface alloc] initWithName: name
                                               traitName: traitName
                                                  traits: traits];
            [ret addObject: face];
            [face release];
        }
    }

    FcPatternDestroy(pat);
    FcObjectSetDestroy(props);
    FcFontSetDestroy(set);
    return ret;
}

@end
