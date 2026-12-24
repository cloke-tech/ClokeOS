/* Neuere Fensterfunktionen, die Darlings AppKit fehlen: Blätter mit Abschlussblock (-[NSWindow beginSheet:completionHandler:]),
 * Koordinatenumrechnung, NSPopover, Blätter/Popover/Fenster aus NSViewController, Kontextmenüs an einer Stelle, Ereigniswächter
 * (addLocalMonitorForEventsMatchingMask:handler:) und NSAnimationContext.
 * Blätter stehen wie ab macOS 11 mittig über ihrem Fenster (am Mac gemessen). Animationen laufen nicht, Abschlussblöcke schon. */
#import <AppKit/AppKit.h>
#import <AppKit/NSPopover.h>
#import <objc/runtime.h>

NSNotificationName const NSPopoverDidCloseNotification = @"NSPopoverDidCloseNotification";
NSNotificationName const NSPopoverWillCloseNotification = @"NSPopoverWillCloseNotification";
NSNotificationName const NSPopoverWillShowNotification = @"NSPopoverWillShowNotification";
NSNotificationName const NSPopoverDidShowNotification = @"NSPopoverDidShowNotification";

typedef NSInteger ClkResponse;
enum { ClkStop = -1000 };

@interface NSWindow (ClkSheetPrivate)
- (id) _sheetContext;
- (void) _setSheetContext: (id) c;
- (void) _attachSheetContextOrderFrontAndAnimate: (id) c;
- (void) _detachSheetContextAnimateAndOrderOut;
- (NSWindow *) attachedSheet;
- (NSWindow *) sheetParent;
- (void) beginSheet: (NSWindow *) sheet completionHandler: (void (^)(ClkResponse)) handler;
- (void) endSheet: (NSWindow *) sheet;
- (void) endSheet: (NSWindow *) sheet returnCode: (ClkResponse) code;
- (NSPoint) convertPointToScreen: (NSPoint) p;
- (NSRect) convertRectToScreen: (NSRect) r;
- (void) addChildWindow: (NSWindow *) w ordered: (NSInteger) o;
@end
@interface NSEvent (ClkMonitors)
+ (id) addLocalMonitorForEventsMatchingMask: (NSEventMask) mask handler: (NSEvent *(^)(NSEvent *)) block;
+ (void) removeMonitor: (id) m;
@end
@interface NSView (ClkFitting)
- (NSSize) fittingSize;
@end
@interface NSViewController (ClkSizes)
- (NSSize) preferredContentSize;
- (void) viewWillAppear;
- (void) viewDidAppear;
- (void) viewWillDisappear;
- (void) viewDidDisappear;
@end

#pragma mark Blätter

@interface ClkSheetEnd : NSObject {
@public
    void (^_handler)(ClkResponse);
    NSWindow *_parent;
}
@end
@implementation ClkSheetEnd
- (void) sheetDidEnd: (NSWindow *) sheet returnCode: (NSInteger) code contextInfo: (void *) info {
    NSWindow *parent = [[_parent retain] autorelease];
    static char queueKey;
    objc_setAssociatedObject(sheet, "clkSheetParent", nil, OBJC_ASSOCIATION_ASSIGN);
    [sheet orderOut: nil];
    if ([parent isVisible]) [parent makeKeyAndOrderFront: nil];
    void (^h)(ClkResponse) = [[_handler retain] autorelease];
    [self autorelease];
    if (h) h(code);
    (void) queueKey;
    /* das nächste wartende Blatt */
    NSMutableArray *q = objc_getAssociatedObject(parent, @selector(beginSheet:completionHandler:));
    if ([q count] && [parent attachedSheet] == nil) {
        void (^next)(void) = [[q[0] retain] autorelease];
        [q removeObjectAtIndex: 0];
        next();
    }
}
- (void) dealloc {
    [_handler release];
    [_parent release];
    [super dealloc];
}
@end

@implementation NSWindow (ClkSheets)
- (void) beginSheet: (NSWindow *) sheet completionHandler: (void (^)(ClkResponse)) handler {
    if (sheet == nil) return;
    if ([self attachedSheet] != nil) {
        NSMutableArray *q = objc_getAssociatedObject(self, @selector(beginSheet:completionHandler:));
        if (q == nil) {
            q = [NSMutableArray array];
            objc_setAssociatedObject(self, @selector(beginSheet:completionHandler:), q, OBJC_ASSOCIATION_RETAIN);
        }
        handler = [[handler copy] autorelease];
        [q addObject: [[^{ [self beginSheet: sheet completionHandler: handler]; } copy] autorelease]];
        return;
    }
    ClkSheetEnd *end = [ClkSheetEnd new];   /* gibt sich in sheetDidEnd: selbst frei */
    end->_handler = [handler copy];
    end->_parent = [self retain];
    objc_setAssociatedObject(sheet, "clkSheetParent", self, OBJC_ASSOCIATION_ASSIGN);
    [NSApp beginSheet: sheet modalForWindow: self modalDelegate: end didEndSelector: @selector(sheetDidEnd:returnCode:contextInfo:) contextInfo: NULL];
}
/* ersetzen Darlings _attachSheetContextOrderFrontAndAnimate: und _detachSheetContextAnimateAndOrderOut (für beide Fassungen von beginSheet) */
- (void) clkAttachSheet: (id) context {
    NSWindow *sheet = [context performSelector: @selector(sheet)];
    [self _setSheetContext: context];
    if (!([sheet styleMask] & NSDocModalWindowMask)) {
        /* ein Blatt hat keine Titelleiste: der Rahmen schrumpft auf den Inhalt */
        NSRect content = [sheet contentRectForFrameRect: [sheet frame]];
        [sheet setStyleMask: NSDocModalWindowMask];
        [sheet setFrame: content display: NO];
    }
    [self clkCenterSheet];
    [sheet makeKeyAndOrderFront: nil];
    [self flushWindow];   /* jetzt abgedunkelt (WSWindow presentNow) */
}
- (void) clkCenterSheet {
    NSWindow *sheet = [self attachedSheet];
    NSRect f = [self frame], s = [sheet frame];
    [sheet setFrameOrigin: NSMakePoint(floor(NSMidX(f) - s.size.width / 2), floor(NSMidY(f) - s.size.height / 2))];
}
- (void) clkDetachSheet {
    [[self attachedSheet] orderOut: nil];
    [self _setSheetContext: nil];
    [self flushWindow];
}
- (void) beginCriticalSheet: (NSWindow *) sheet completionHandler: (void (^)(ClkResponse)) handler { [self beginSheet: sheet completionHandler: handler]; }
- (void) endSheet: (NSWindow *) sheet { [self endSheet: sheet returnCode: ClkStop]; }
- (void) endSheet: (NSWindow *) sheet returnCode: (ClkResponse) code { if (sheet) [NSApp endSheet: sheet returnCode: code]; }
- (NSWindow *) sheetParent { return objc_getAssociatedObject(self, "clkSheetParent"); }
- (NSArray *) sheets { NSWindow *s = [self attachedSheet]; return s ? @[s] : @[]; }

#pragma mark Fenster
- (NSPoint) convertPointToScreen: (NSPoint) p { return [self convertBaseToScreen: p]; }
- (NSPoint) convertPointFromScreen: (NSPoint) p { return [self convertScreenToBase: p]; }
- (NSRect) convertRectToScreen: (NSRect) r { r.origin = [self convertBaseToScreen: r.origin]; return r; }
- (NSRect) convertRectFromScreen: (NSRect) r { r.origin = [self convertScreenToBase: r.origin]; return r; }
- (void) performWindowDragWithEvent: (NSEvent *) event {
    NSPoint start = [self convertBaseToScreen: [event locationInWindow]], origin = [self frame].origin;
    for (;;) {
        NSEvent *e = [NSApp nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask untilDate: [NSDate distantFuture] inMode: NSEventTrackingRunLoopMode dequeue: YES];
        if (e == nil || [e type] == NSLeftMouseUp) break;
        NSPoint p = [self convertBaseToScreen: [e locationInWindow]];
        [self setFrameOrigin: NSMakePoint(origin.x + p.x - start.x, origin.y + p.y - start.y)];
    }
}
- (BOOL) isModalPanel { return [NSApp modalWindow] == self; }
- (void) cancelOperation: (id) sender { if ([self isSheet] || [self isKindOfClass: [NSPanel class]]) [self performClose: sender]; }
@end

#pragma mark NSPopover

@interface NSPopover : NSResponder {
    id _delegate;
    NSViewController *_controller;
    NSWindow *_window;
    NSView *_anchor;
    NSRect _anchorRect;
    NSSize _size;
    NSInteger _behavior;
    BOOL _animates, _shown, _closing;
    id _monitor, _appearance;
}
@property(assign) id delegate;
@property(retain) NSViewController *contentViewController;
@property(retain) id appearance;
@property NSInteger behavior;
@property BOOL animates;
@property NSSize contentSize;
@property NSRect positioningRect;
- (BOOL) isShown;
- (void) close;
- (void) performClose: (id) sender;
@end

@interface NSObject (ClkPopoverDelegate)
- (BOOL) popoverShouldClose: (id) p;
- (void) popoverWillShow: (id) n;
- (void) popoverDidShow: (id) n;
- (void) popoverWillClose: (id) n;
- (void) popoverDidClose: (id) n;
@end

@interface ClkPopoverWindow : NSPanel
@end
@implementation ClkPopoverWindow
- (BOOL) canBecomeKeyWindow { return YES; }
- (BOOL) canBecomeMainWindow { return NO; }
@end

#define ARROW 9.0
#define RADIUS 9.0
/* Hintergrund: abgerundetes Feld mit Pfeil zur Bezugsstelle */
@interface ClkPopoverFrame : NSView {
@public
    NSRectEdge _edge;     /* Seite des Felds, an der der Pfeil sitzt */
    CGFloat _tip;         /* Lage der Pfeilspitze längs dieser Seite */
}
@end
@implementation ClkPopoverFrame
- (BOOL) isOpaque { return NO; }
- (void) drawRect: (NSRect) dirty {
    [[NSColor clearColor] set];
    NSRectFillUsingOperation([self bounds], NSCompositeCopy);
    NSRect b = NSInsetRect([self bounds], ARROW + .5, ARROW + .5);
    CGFloat l = NSMinX(b), r = NSMaxX(b), u = NSMinY(b), o = NSMaxY(b), t = _tip, a = ARROW;
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint: NSMakePoint(l + RADIUS, u)];
    if (_edge == NSMinYEdge) { [p lineToPoint: NSMakePoint(t - a, u)]; [p lineToPoint: NSMakePoint(t, u - a)]; [p lineToPoint: NSMakePoint(t + a, u)]; }
    [p lineToPoint: NSMakePoint(r - RADIUS, u)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(r, u) toPoint: NSMakePoint(r, u + RADIUS) radius: RADIUS];
    if (_edge == NSMaxXEdge) { [p lineToPoint: NSMakePoint(r, t - a)]; [p lineToPoint: NSMakePoint(r + a, t)]; [p lineToPoint: NSMakePoint(r, t + a)]; }
    [p lineToPoint: NSMakePoint(r, o - RADIUS)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(r, o) toPoint: NSMakePoint(r - RADIUS, o) radius: RADIUS];
    if (_edge == NSMaxYEdge) { [p lineToPoint: NSMakePoint(t + a, o)]; [p lineToPoint: NSMakePoint(t, o + a)]; [p lineToPoint: NSMakePoint(t - a, o)]; }
    [p lineToPoint: NSMakePoint(l + RADIUS, o)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(l, o) toPoint: NSMakePoint(l, o - RADIUS) radius: RADIUS];
    if (_edge == NSMinXEdge) { [p lineToPoint: NSMakePoint(l, t + a)]; [p lineToPoint: NSMakePoint(l - a, t)]; [p lineToPoint: NSMakePoint(l, t - a)]; }
    [p lineToPoint: NSMakePoint(l, u + RADIUS)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(l, u) toPoint: NSMakePoint(l + RADIUS, u) radius: RADIUS];
    [p closePath];
    [[NSColor windowBackgroundColor] setFill];
    [p fill];
    [[[NSColor labelColor] colorWithAlphaComponent: .25] setStroke];
    [p stroke];
}
@end

@implementation NSPopover
@synthesize delegate = _delegate, contentViewController = _controller, appearance = _appearance, behavior = _behavior, animates = _animates;
- (id) init {
    if ((self = [super init])) _animates = YES;
    return self;
}
- (id) initWithCoder: (NSCoder *) c { return [self init]; }
- (void) dealloc {
    [self close];
    [_controller release];
    [_appearance release];
    [super dealloc];
}
- (id) effectiveAppearance { return _appearance ?: [NSApp effectiveAppearance]; }
- (BOOL) isShown { return _shown; }
- (NSView *) positioningView { return _anchor; }
- (void) setPositioningView: (NSView *) v { if (v != _anchor) { [_anchor release]; _anchor = [v retain]; } }
- (NSRect) positioningRect { return _anchorRect; }
- (void) setPositioningRect: (NSRect) r { _anchorRect = r; if (_shown) [self clkPlace: -1]; }
- (NSSize) contentSize { return _size; }
- (void) setContentSize: (NSSize) s { _size = s; if (_shown) [self clkPlace: -1]; }
- (void) post: (NSString *) name selector: (SEL) sel {
    NSNotification *n = [NSNotification notificationWithName: name object: self];
    if ([_delegate respondsToSelector: sel]) [_delegate performSelector: sel withObject: n];
    [[NSNotificationCenter defaultCenter] postNotification: n];
}
- (NSSize) clkSize {
    if (_size.width > 0 && _size.height > 0) return _size;
    NSSize s = NSZeroSize;
    if ([_controller respondsToSelector: @selector(preferredContentSize)]) s = [_controller preferredContentSize];
    if (s.width > 0 && s.height > 0) return s;
    NSView *v = [_controller view];
    NSSize f = [v fittingSize], own = [v frame].size;
    return NSMakeSize(MAX(f.width, own.width), f.height > 0 ? f.height : own.height);
}
/* Feld an die Bezugsstelle legen; edge <0: Seite beibehalten */
- (void) clkPlace: (NSInteger) edge {
    static NSRectEdge lastEdge;
    if (edge >= 0) lastEdge = (NSRectEdge) edge;
    NSRectEdge want = lastEdge;
    if ([_anchor isFlipped]) want = want == NSMinYEdge ? NSMaxYEdge : want == NSMaxYEdge ? NSMinYEdge : want;
    NSRect r = NSIsEmptyRect(_anchorRect) ? [_anchor bounds] : _anchorRect;
    r = [[_anchor window] convertRectToScreen: [_anchor convertRect: r toView: nil]];
    NSRect screen = [([[_anchor window] screen] ?: [NSScreen mainScreen]) visibleFrame];
    NSSize c = [self clkSize], full = NSMakeSize(c.width + 2 * ARROW, c.height + 2 * ARROW);
    if (want == NSMinYEdge && NSMinY(r) - full.height < NSMinY(screen) && NSMaxY(r) + full.height <= NSMaxY(screen)) want = NSMaxYEdge;
    else if (want == NSMaxYEdge && NSMaxY(r) + full.height > NSMaxY(screen) && NSMinY(r) - full.height >= NSMinY(screen)) want = NSMinYEdge;
    else if (want == NSMaxXEdge && NSMaxX(r) + full.width > NSMaxX(screen) && NSMinX(r) - full.width >= NSMinX(screen)) want = NSMinXEdge;
    else if (want == NSMinXEdge && NSMinX(r) - full.width < NSMinX(screen) && NSMaxX(r) + full.width <= NSMaxX(screen)) want = NSMaxXEdge;
    NSRect f = {NSZeroPoint, full};
    f.origin.x = want == NSMinXEdge ? NSMinX(r) - full.width : want == NSMaxXEdge ? NSMaxX(r) : NSMidX(r) - full.width / 2;
    f.origin.y = want == NSMinYEdge ? NSMinY(r) - full.height : want == NSMaxYEdge ? NSMaxY(r) : NSMidY(r) - full.height / 2;
    f.origin.x = floor(MAX(NSMinX(screen), MIN(f.origin.x, NSMaxX(screen) - full.width)));
    f.origin.y = floor(MAX(NSMinY(screen), MIN(f.origin.y, NSMaxY(screen) - full.height)));
    ClkPopoverFrame *frame = (ClkPopoverFrame *) [_window contentView];
    BOOL vertical = want == NSMinYEdge || want == NSMaxYEdge;
    frame->_edge = want == NSMinYEdge ? NSMaxYEdge : want == NSMaxYEdge ? NSMinYEdge : want == NSMinXEdge ? NSMaxXEdge : NSMinXEdge;
    CGFloat t = vertical ? NSMidX(r) - f.origin.x : NSMidY(r) - f.origin.y, len = vertical ? full.width : full.height, lo = 2 * ARROW + RADIUS;
    frame->_tip = MAX(lo, MIN(t, len - lo));
    [_window setFrame: f display: NO];
    [[_controller view] setFrame: NSMakeRect(ARROW, ARROW, c.width, c.height)];
    [frame setNeedsDisplay: YES];
}
- (void) showRelativeToRect: (NSRect) rect ofView: (NSView *) view preferredEdge: (NSRectEdge) edge {
    if (_controller == nil || [view window] == nil) return;
    [self setPositioningView: view];
    _anchorRect = rect;
    if (_shown) { [self clkPlace: edge]; return; }
    NSView *content = [_controller view];
    _window = [[ClkPopoverWindow alloc] initWithContentRect: NSMakeRect(0, 0, 100, 100) styleMask: NSBorderlessWindowMask backing: NSBackingStoreBuffered defer: NO];
    [_window setReleasedWhenClosed: NO];
    [_window setOpaque: NO];
    [_window setBackgroundColor: [NSColor clearColor]];
    [_window setHidesOnDeactivate: NO];
    [_window setLevel: MAX([[view window] level], NSFloatingWindowLevel)];
    [_window setContentView: [[[ClkPopoverFrame alloc] initWithFrame: NSMakeRect(0, 0, 100, 100)] autorelease]];
    [content setAutoresizingMask: 0];
    [[_window contentView] addSubview: content];
    [self clkPlace: edge];
    [self post: @"NSPopoverWillShowNotification" selector: @selector(popoverWillShow:)];
    _shown = YES;
    [self retain];   /* bis zum Schließen, wie auf macOS */
    [_window makeKeyAndOrderFront: nil];
    if (_behavior != 0) {   /* NSPopoverBehaviorTransient/Semitransient: Klick daneben schließt */
        NSPopover *me = self;
        _monitor = [[NSEvent addLocalMonitorForEventsMatchingMask: NSLeftMouseDownMask | NSRightMouseDownMask handler: ^NSEvent *(NSEvent *e) {
            NSWindow *w = [e window];
            while (w && w != me->_window) w = [w parentWindow];
            if (w == nil && [[e window] level] < NSPopUpMenuWindowLevel) [me performClose: nil];
            return e;
        }] retain];
    }
    [self post: @"NSPopoverDidShowNotification" selector: @selector(popoverDidShow:)];
}
- (void) performClose: (id) sender {
    if ([_delegate respondsToSelector: @selector(popoverShouldClose:)] && ![_delegate popoverShouldClose: self]) return;
    [self close];
}
- (void) cancel: (id) sender { [self performClose: sender]; }
- (void) cancelOperation: (id) sender { [self performClose: sender]; }
- (void) detach {}
- (void) close {
    if (!_shown || _closing) return;
    _closing = YES;
    [self post: @"NSPopoverWillCloseNotification" selector: @selector(popoverWillClose:)];
    if (_monitor) { [NSEvent removeMonitor: _monitor]; [_monitor release]; _monitor = nil; }
    NSWindow *back = [[[_anchor window] retain] autorelease];
    [_window orderOut: nil];
    [[_controller view] removeFromSuperview];
    [_window autorelease];
    _window = nil;
    _shown = _closing = NO;
    if ([back isVisible] && [back canBecomeKeyWindow]) [back makeKeyWindow];
    [self post: @"NSPopoverDidCloseNotification" selector: @selector(popoverDidClose:)];
    [self autorelease];
}
@end

#pragma mark NSViewController als Blatt, Popover, Fenster

@implementation NSViewController (ClkPresent)
- (NSViewController *) presentingViewController { return objc_getAssociatedObject(self, @selector(presentingViewController)); }
- (void) clkSetPresenter: (NSViewController *) p with: (id) holder {
    objc_setAssociatedObject(self, @selector(presentingViewController), p, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(self, @selector(clkSetPresenter:with:), holder, OBJC_ASSOCIATION_RETAIN);
}
- (NSWindow *) clkWindowFor: (NSViewController *) c {
    NSView *v = [c view];
    NSSize s = [c respondsToSelector: @selector(preferredContentSize)] ? [c preferredContentSize] : NSZeroSize;
    if (s.width <= 0 || s.height <= 0) s = [v frame].size;
    NSWindow *w = [[[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, s.width, s.height) styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                backing: NSBackingStoreBuffered defer: NO] autorelease];
    [w setReleasedWhenClosed: NO];
    [w setTitle: [c title] ?: @""];
    [w setContentView: v];
    return w;
}
- (void) presentViewControllerAsSheet: (NSViewController *) c {
    NSWindow *w = [self clkWindowFor: c];
    [c clkSetPresenter: self with: w];
    [[[self view] window] beginSheet: w completionHandler: nil];
}
- (void) presentViewControllerAsModalWindow: (NSViewController *) c {
    NSWindow *w = [self clkWindowFor: c];
    [c clkSetPresenter: self with: w];
    [w center];
    [NSApp runModalForWindow: w];
    [w orderOut: nil];
}
- (void) presentViewController: (NSViewController *) c asPopoverRelativeToRect: (NSRect) r ofView: (NSView *) v preferredEdge: (NSRectEdge) e behavior: (NSInteger) b {
    NSPopover *p = [[NSPopover new] autorelease];
    [p setContentViewController: c];
    [p setBehavior: b];
    [c clkSetPresenter: self with: p];
    [p showRelativeToRect: r ofView: v preferredEdge: e];
}
- (void) dismissViewController: (NSViewController *) c {
    id h = [[objc_getAssociatedObject(c, @selector(clkSetPresenter:with:)) retain] autorelease];
    if (h == nil) return;
    if ([h isKindOfClass: [NSPopover class]]) [h close];
    else if ([h sheetParent]) [[h sheetParent] endSheet: h];
    else if ([NSApp modalWindow] == h) [NSApp stopModal];
    else [h orderOut: nil];
    [c clkSetPresenter: nil with: nil];
}
- (void) dismissController: (id) sender {
    NSViewController *p = [self presentingViewController];
    if (p) [p dismissViewController: self];
    else [[[self view] window] performClose: sender];
}
@end

#pragma mark Kontextmenüs

@implementation NSMenu (ClkPopUp)
/* location in den Koordinaten von view (nil: Bildschirm); item liegt an dieser Stelle, sonst die linke obere Ecke */
- (BOOL) popUpMenuPositioningItem: (NSMenuItem *) item atLocation: (NSPoint) location inView: (NSView *) view {
    if ([self delegate] && [[self delegate] respondsToSelector: @selector(menuNeedsUpdate:)]) [[self delegate] menuNeedsUpdate: self];
    if ([self numberOfItems] == 0) return NO;
    NSWindow *w = [view window] ?: [NSApp keyWindow] ?: [NSApp mainWindow];
    if (w == nil) return NO;
    NSPoint p = view ? [view convertPoint: location toView: nil] : [w convertScreenToBase: location];
    if (item) {   /* der Eintrag liegt mit der linken oberen Ecke am Punkt (Maße aus menus.m) */
        p.y += 5;
        for (NSMenuItem *i in [self itemArray]) {
            if (i == item) break;
            if (![i isHidden]) p.y += [i isSeparatorItem] ? 11 : [i view] ? NSHeight([[i view] frame]) : 24;
        }
    }
    NSEvent *e = [NSEvent mouseEventWithType: NSLeftMouseUp location: p modifierFlags: 0 timestamp: [NSDate timeIntervalSinceReferenceDate] windowNumber: [w windowNumber]
                                     context: nil eventNumber: 0 clickCount: 1 pressure: 0];
    [NSMenu popUpContextMenu: self withEvent: e forView: view];
    return YES;
}
- (void) performActionForItemAtIndex: (NSInteger) i {
    NSMenuItem *item = [self itemAtIndex: i];
    if ([item isEnabled]) [NSApp sendAction: [item action] to: [item target] from: item];
}
- (void) cancelTracking {}
@end
@implementation NSMenuItem (ClkParent)
- (NSMenuItem *) parentItem {
    NSMenu *sup = [[self menu] supermenu];
    for (NSMenuItem *i in [sup itemArray])
        if ([i submenu] == [self menu]) return i;
    return nil;
}
- (BOOL) isHiddenOrHasHiddenAncestor {
    for (NSMenuItem *i = self; i; i = [i parentItem])
        if ([i isHidden]) return YES;
    return NO;
}
+ (id) sectionHeaderWithTitle: (NSString *) title {
    NSMenuItem *i = [[[NSMenuItem alloc] initWithTitle: title action: NULL keyEquivalent: @""] autorelease];
    [i setEnabled: NO];
    return i;
}
@end

#pragma mark Ereigniswächter und Tastenzustand

@interface ClkMonitor : NSObject {
@public
    NSEventMask _mask;
    NSEvent *(^_block)(NSEvent *);
}
@end
@implementation ClkMonitor
- (void) dealloc { [_block release]; [super dealloc]; }
@end

static NSMutableArray *clkMonitors;
static NSUInteger clkButtons;

@implementation NSEvent (ClkModern)
+ (id) clkAddMonitor: (NSEventMask) mask handler: (NSEvent *(^)(NSEvent *)) block {
    ClkMonitor *m = [[ClkMonitor new] autorelease];
    m->_mask = mask;
    m->_block = [block copy];
    if (clkMonitors == nil) clkMonitors = [NSMutableArray new];
    [clkMonitors addObject: m];
    return m;
}
+ (void) clkRemoveMonitor: (id) m { if (m) [clkMonitors removeObjectIdenticalTo: m]; }
/* Ereignisse fremder Programme sieht ein Wayland-Programm nicht: der Wächter gilt als eingerichtet und meldet nichts */
+ (id) addGlobalMonitorForEventsMatchingMask: (NSEventMask) mask handler: (void (^)(NSEvent *)) block { return [[NSObject new] autorelease]; }
+ (NSUInteger) pressedMouseButtons { return clkButtons; }
+ (NSTimeInterval) doubleClickInterval { return .5; }
+ (NSTimeInterval) keyRepeatDelay { return .5; }
+ (NSTimeInterval) keyRepeatInterval { return 1 / 12.; }
- (CGFloat) scrollingDeltaX { return [self type] == NSScrollWheel ? [self deltaX] : 0; }
- (CGFloat) scrollingDeltaY { return [self type] == NSScrollWheel ? [self deltaY] : 0; }
- (BOOL) hasPreciseScrollingDeltas { return NO; }
- (BOOL) isDirectionInvertedFromDevice { return NO; }
- (NSUInteger) phase { return 0; }
- (NSUInteger) momentumPhase { return 0; }
- (CGFloat) magnification { return 0; }
- (float) rotation { return 0; }
- (CGFloat) velocity { return 0; }
- (NSInteger) stage { return [self type] == NSLeftMouseDown || [self type] == NSLeftMouseDragged; }
- (NSInteger) eventNumber { return 0; }
- (NSUInteger) buttonMask { return clkButtons; }
- (id) copyWithZone: (NSZone *) z { return [self retain]; }
@end

extern BOOL ClkGestureEvent(NSWindow *w, NSEvent *e, void (*deliver)(id, SEL, NSEvent *));   /* gestures.m */
static void (*orig_app)(id, SEL, NSEvent *);
static void (*orig_win)(id, SEL, NSEvent *);
static NSEvent *(*orig_next)(id, SEL, NSUInteger, NSDate *, NSString *, BOOL);

static void clkNote(NSEvent *e) {
    switch ([e type]) {
    case NSLeftMouseDown: clkButtons |= 1; break;
    case NSLeftMouseUp: clkButtons &= ~1ul; break;
    case NSRightMouseDown: clkButtons |= 2; break;
    case NSRightMouseUp: clkButtons &= ~2ul; break;
    case NSOtherMouseDown: clkButtons |= 4; break;
    case NSOtherMouseUp: clkButtons &= ~4ul; break;
    default: break;
    }
}
static NSEvent *clk_next(id s, SEL c, NSUInteger mask, NSDate *until, NSString *mode, BOOL dequeue) {
    NSEvent *e = orig_next(s, c, mask, until, mode, dequeue);
    if (e && dequeue) clkNote(e);
    return e;
}
static void clk_app(id s, SEL c, NSEvent *e) {
    if ([clkMonitors count]) {
        for (ClkMonitor *m in [[clkMonitors copy] autorelease])
            if (e && (m->_mask & (1ull << [e type]))) e = m->_block(e);
        if (e == nil) return;
    }
    orig_app(s, c, e);
}
static void clk_win(NSWindow *s, SEL c, NSEvent *e) {
    NSEventType t = [e type];
    BOOL input = (t >= NSLeftMouseDown && t <= NSMouseMoved) || t == NSLeftMouseDragged || t == NSRightMouseDragged || t == NSKeyDown || t == NSScrollWheel ||
                 t == NSOtherMouseDown || t == NSOtherMouseUp || t == 27;
    NSWindow *sheet = input ? [s attachedSheet] : nil;
    if (sheet && [sheet isVisible] && ![[s toolbar] customizationPaletteIsRunning]) {
        /* das Fenster unter einem Blatt nimmt keine Eingaben an */
        if (t == NSLeftMouseDown) [sheet makeKeyAndOrderFront: nil];
        else if (t == NSKeyDown) [sheet sendEvent: e];
        return;
    }
    if (!ClkGestureEvent(s, e, orig_win)) orig_win(s, c, e);
}
static IMP hook(Class c, SEL s, IMP imp) { Method m = class_getInstanceMethod(c, s); return m ? method_setImplementation(m, imp) : NULL; }

@interface ClkModernSetup : NSObject
@end
@implementation ClkModernSetup
+ (void) load {
    orig_app = (void *) hook([NSApplication class], @selector(sendEvent:), (IMP) clk_app);
    orig_win = (void *) hook([NSWindow class], @selector(sendEvent:), (IMP) clk_win);
    orig_next = (void *) hook([NSApplication class], @selector(nextEventMatchingMask:untilDate:inMode:dequeue:), (IMP) clk_next);
    hook([NSWindow class], @selector(_attachSheetContextOrderFrontAndAnimate:), class_getMethodImplementation([NSWindow class], @selector(clkAttachSheet:)));
    hook([NSWindow class], @selector(_detachSheetContextAnimateAndOrderOut), class_getMethodImplementation([NSWindow class], @selector(clkDetachSheet)));
    Class meta = object_getClass([NSEvent class]);
    hook(meta, @selector(addLocalMonitorForEventsMatchingMask:handler:), method_getImplementation(class_getClassMethod([NSEvent class], @selector(clkAddMonitor:handler:))));
    hook(meta, @selector(removeMonitor:), method_getImplementation(class_getClassMethod([NSEvent class], @selector(clkRemoveMonitor:))));
}
@end

#pragma mark NSAnimationContext

@interface NSAnimationContext : NSObject {
    NSTimeInterval _duration;
    BOOL _implicit;
    id _timing;
    void (^_completion)(void);
}
@property NSTimeInterval duration;
@property BOOL allowsImplicitAnimation;
@property(retain) id timingFunction;
@property(copy) void (^completionHandler)(void);
@end
static NSMutableArray *clkContexts(void) {
    NSMutableDictionary *d = [[NSThread currentThread] threadDictionary];
    NSMutableArray *a = d[@"ClkAnimationContexts"];
    if (a == nil) {
        a = [NSMutableArray arrayWithObject: [[NSAnimationContext new] autorelease]];
        d[@"ClkAnimationContexts"] = a;
    }
    return a;
}
@implementation NSAnimationContext
@synthesize duration = _duration, allowsImplicitAnimation = _implicit, timingFunction = _timing, completionHandler = _completion;
- (id) init { if ((self = [super init])) _duration = .25; return self; }
- (void) dealloc { [_timing release]; [_completion release]; [super dealloc]; }
+ (NSAnimationContext *) currentContext { return [clkContexts() lastObject]; }
+ (void) beginGrouping {
    NSAnimationContext *n = [[NSAnimationContext new] autorelease];
    n->_duration = [self currentContext]->_duration;
    [clkContexts() addObject: n];
}
+ (void) endGrouping {
    NSMutableArray *a = clkContexts();
    if ([a count] < 2) return;
    NSAnimationContext *c = [[[a lastObject] retain] autorelease];
    [a removeLastObject];
    /* die Werte stehen sofort; der Abschlussblock kommt wie auf macOS nach der Dauer */
    if (c->_completion) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t) (MAX(0, MIN(c->_duration, 1)) * NSEC_PER_SEC)), dispatch_get_main_queue(), c->_completion);
}
+ (void) runAnimationGroup: (void (^)(NSAnimationContext *)) changes completionHandler: (void (^)(void)) done {
    [self beginGrouping];
    if (done) [[self currentContext] setCompletionHandler: done];
    if (changes) changes([self currentContext]);
    [self endGrouping];
}
+ (void) runAnimationGroup: (void (^)(NSAnimationContext *)) changes { [self runAnimationGroup: changes completionHandler: nil]; }
+ (void) flush {}
- (BOOL) isActive { return self != clkContexts()[0]; }
@end
