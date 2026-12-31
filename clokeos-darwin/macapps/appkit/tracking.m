/* Mausverfolgung in Zellen und Steuerelementen, am Mac nachgemessen (Test trk):
 *  - Die Zelle schaltet selbst um (setNextState) und schickt die Aktion, NSControl hebt nur hervor und wiederholt, bis losgelassen wird. Cocotron
 *    machte beides in NSControl: Zellen mit eigenem trackMouse: (Logic Pros MAKitButtonCell) schalteten zweimal um und schickten doppelt.
 *  - startTrackingAt:, continueTracking:, stopTracking: bekommen Punkte der Ansicht, nicht des Fensters. startTrackingAt: = NO heißt nur, dass
 *    continueTracking: und stopTracking: ausbleiben; der Klick zählt trotzdem.
 *  - Wann die Aktion kommt, sagt die Maske von sendActionOn: (Vorgabe Loslassen, Regler Drücken+Ziehen+Loslassen, stetige Zellen dazu im Takt);
 *    nur mit Drücken oder Loslassen wird umgeschaltet.
 *  - Segmente: gewählt wird das Segment unter dem Loslassen, im Tastermodus nur, wenn auch dort gedrückt wurde; daneben keine Aktion. */
#import <AppKit/AppKit.h>
#import <AppKit/NSMatrix.h>
#import <AppKit/NSSegmentedCell.h>
#import <AppKit/NSSliderCell.h>
#import <AppKit/NSTableView.h>
#include <objc/runtime.h>

static char k_mask, k_flags, k_track;
enum { DOWN = NSLeftMouseDownMask, UP = NSLeftMouseUpMask, DRAG = NSLeftMouseDraggedMask, PERIODIC = NSPeriodicMask };

void ClkCopyCellMask(NSCell *from, NSCell *to) {   /* für copyWithZone: (NSCopyObject nimmt sie nicht mit) */
    objc_setAssociatedObject(to, &k_mask, objc_getAssociatedObject(from, &k_mask), OBJC_ASSOCIATION_RETAIN);
}

@interface NSCell (ClkTracking)
- (NSUInteger) _clkMask;
- (void) _sendActionFrom: (id) v;
@end

@implementation NSCell (ClkTracking)
- (NSUInteger) _clkMask {
    NSNumber *n = objc_getAssociatedObject(self, &k_mask);
    if (n) return [n unsignedIntegerValue];
    if ([self isKindOfClass: [NSSliderCell class]]) return _isContinuous ? UP | DOWN | DRAG : UP;
    return _isContinuous ? UP | PERIODIC : UP;
}
- (NSInteger) sendActionOn: (NSInteger) mask {
    NSUInteger old = [self _clkMask];
    mask &= DOWN | UP | DRAG | PERIODIC;
    _isContinuous = (mask & ([self isKindOfClass: [NSSliderCell class]] ? DRAG : PERIODIC)) != 0;
    objc_setAssociatedObject(self, &k_mask, [NSNumber numberWithUnsignedInteger: mask], OBJC_ASSOCIATION_RETAIN);
    return old;
}
- (void) setContinuous: (BOOL) on {
    NSUInteger m = [self _clkMask], bits = [self isKindOfClass: [NSSliderCell class]] ? DOWN | DRAG : PERIODIC;
    BOOL own = objc_getAssociatedObject(self, &k_mask) != nil;
    _isContinuous = on;
    if (own) objc_setAssociatedObject(self, &k_mask, [NSNumber numberWithUnsignedInteger: on ? m | bits : m & ~bits], OBJC_ASSOCIATION_RETAIN);
}

- (void) _setMouseDownFlags: (NSUInteger) f {
    objc_setAssociatedObject(self, &k_flags, [NSNumber numberWithUnsignedInteger: f], OBJC_ASSOCIATION_RETAIN);
}
- (NSInteger) mouseDownFlags { return [objc_getAssociatedObject(self, &k_flags) unsignedIntegerValue]; }

- (void) _sendActionFrom: (id) v {
    if ([v isKindOfClass: [NSTableView class]]) return;   /* die Tabelle meldet den neuen Wert ihrer Datenquelle und schickt danach selbst */
    if ([v isKindOfClass: [NSMatrix class]]) [v sendAction];
    else if ([v respondsToSelector: @selector(sendAction:to:)]) [v sendAction: [self action] to: [self target]];
}

- (BOOL) startTrackingAt: (NSPoint) p inView: (NSView *) v { return ([self _clkMask] & (DRAG | PERIODIC)) != 0; }
- (BOOL) continueTracking: (NSPoint) a at: (NSPoint) b inView: (NSView *) v { return ([self _clkMask] & (DRAG | PERIODIC)) != 0; }

- (BOOL) trackMouse: (NSEvent *) e inRect: (NSRect) r ofView: (NSView *) v untilMouseUp: (BOOL) until {
    NSUInteger mask = [self _clkMask];
    NSWindow *w = [v window];
    NSPoint last = [v convertPoint: [e locationInWindow] fromView: nil], p;
    BOOL result = NO, periodic = NO, on;
    [[self retain] autorelease];
    [[v retain] autorelease];
    [self _setMouseDownFlags: [e modifierFlags]];
    on = [self startTrackingAt: last inView: v];
    if (mask & DOWN) {
        [self setNextState];
        [self _sendActionFrom: v];
        if ([[NSApp currentEvent] type] == NSLeftMouseUp) {   /* die Aktion hat das Loslassen selbst geholt (Menü, eigene Schleife) */
            [self stopTracking: last at: last inView: v mouseIsUp: YES];
            return YES;
        }
    }
    if (on && (mask & PERIODIC)) {
        float delay = .4, interval = .075;
        if ([self respondsToSelector: @selector(getPeriodicDelay:interval:)]) [(NSButtonCell *) self getPeriodicDelay: &delay interval: &interval];
        [NSEvent stopPeriodicEvents];   /* NSMatrix hat schon einen Takt laufen; zweimal starten wirft */
        [NSEvent startPeriodicEventsAfterDelay: delay withPeriod: interval > 0 ? interval : .075];
        periodic = YES;
    }
    for (;;) {
        @autoreleasepool {
            e = [w nextEventMatchingMask: UP | DRAG | (periodic ? PERIODIC : 0)];
            if (!e) break;
            if ([e type] == NSPeriodic) {
                [self _sendActionFrom: v];
                if ([[NSApp currentEvent] type] != NSLeftMouseUp) continue;
                e = [NSApp currentEvent];
            }
            p = [v convertPoint: [e locationInWindow] fromView: nil];
            BOOL in = until || NSMouseInRect(p, r, [v isFlipped]);
            if ([e type] == NSLeftMouseUp) {
                if (periodic) [NSEvent stopPeriodicEvents];
                periodic = NO;
                if (on) [self stopTracking: p at: p inView: v mouseIsUp: YES];
                if (in && (mask & UP)) {
                    [self setNextState];
                    [v setNeedsDisplay: YES];
                    [self _sendActionFrom: v];
                }
                result = in;
                break;
            }
            if (!in) {
                if (on) [self stopTracking: p at: p inView: v mouseIsUp: NO];
                break;
            }
            if (on && ![self continueTracking: last at: p inView: v]) break;
            if (mask & DRAG) [self _sendActionFrom: v];
            last = p;
        }
    }
    if (periodic) [NSEvent stopPeriodicEvents];
    return result;
}
@end

@implementation NSControl (ClkTracking)
- (void) _clkHighlight: (BOOL) on {
    [self lockFocus];
    [_cell highlight: on withFrame: [self bounds] inView: self];
    [self unlockFocus];
    [self setNeedsDisplay: YES];
}
- (void) mouseDown: (NSEvent *) e {
    if (![self isEnabled]) return;
    [[self retain] autorelease];
    do {
        if (NSMouseInRect([self convertPoint: [e locationInWindow] fromView: nil], [self bounds], [self isFlipped])) {
            [self _clkHighlight: YES];
            BOOL done = [_cell trackMouse: e inRect: [self bounds] ofView: self untilMouseUp: [[_cell class] prefersTrackingUntilMouseUp]];
            if ([self window]) [self _clkHighlight: NO];   /* die Aktion darf das Fenster schließen */
            else [_cell setHighlighted: NO];
            if (done) return;
            if ([[NSApp currentEvent] type] == NSLeftMouseUp) return;
        }
        e = [[self window] nextEventMatchingMask: UP | DRAG];
    } while (e && [e type] != NSLeftMouseUp);
}
@end

@interface NSSegmentedCell (ClkRects)
- (NSRect) _rectForSegment: (NSInteger) segment inFrame: (NSRect) frame;
@end

/* gedrücktes Segment: { erstes, augenblickliches, Aktion schicken } */
typedef struct { NSInteger first, now; BOOL send; } SegTrack;

@implementation NSSegmentedCell (ClkTracking)
+ (BOOL) prefersTrackingUntilMouseUp { return YES; }
- (BOOL) trackMouse: (NSEvent *) e inRect: (NSRect) r ofView: (NSView *) v untilMouseUp: (BOOL) until {
    _lastDrawRect = r;
    NSInteger i = [self _clkSegmentAt: [v convertPoint: [e locationInWindow] fromView: nil] in: v];
    if (i >= 0 && [self menuForSegment: i]) {
        if (_trackingMode != NSSegmentSwitchTrackingMomentary) [self setSelectedSegment: i];
        [NSMenu popUpContextMenu: [self menuForSegment: i] withEvent: e forView: v];
        return YES;
    }
    return [super trackMouse: e inRect: r ofView: v untilMouseUp: until];
}
- (SegTrack) _clkTrack {
    SegTrack t = { -1, -1, NO };
    [(NSValue *) objc_getAssociatedObject(self, &k_track) getValue: &t];
    return t;
}
- (void) _clkSetTrack: (SegTrack) t {
    objc_setAssociatedObject(self, &k_track, [NSValue valueWithBytes: &t objCType: @encode(SegTrack)], OBJC_ASSOCIATION_RETAIN);
}
- (NSInteger) _clkSegmentAt: (NSPoint) p in: (NSView *) v {
    NSRect r = _lastDrawRect;
    if (p.y < NSMinY(r) || p.y > NSMaxY(r)) return -1;
    for (NSInteger i = 0; i < [self segmentCount]; i++) {
        NSRect s = [self _rectForSegment: i inFrame: r];
        if (p.x >= NSMinX(s) && p.x < NSMaxX(s)) return [self isEnabledForSegment: i] ? i : -1;
    }
    return -1;
}
- (BOOL) startTrackingAt: (NSPoint) p inView: (NSView *) v {
    NSInteger i = [self _clkSegmentAt: p in: v];
    [self _clkSetTrack: (SegTrack) { i, i, NO }];
    return YES;
}
- (BOOL) continueTracking: (NSPoint) a at: (NSPoint) p inView: (NSView *) v {
    SegTrack t = [self _clkTrack];
    NSInteger i = [self _clkSegmentAt: p in: v];
    if (i != t.now) {
        t.now = i;
        [self _clkSetTrack: t];
        [v setNeedsDisplay: YES];
    }
    return YES;
}
- (void) stopTracking: (NSPoint) a at: (NSPoint) p inView: (NSView *) v mouseIsUp: (BOOL) up {
    SegTrack t = [self _clkTrack];
    NSInteger i = [self _clkSegmentAt: p in: v];
    t.send = up && i >= 0 && t.first >= 0 && (_trackingMode != NSSegmentSwitchTrackingMomentary || i == t.first);
    if (t.send) {
        [self willChangeValueForKey: @"selectedSegment"];
        if (_trackingMode == NSSegmentSwitchTrackingSelectAny) [self setSelected: ![self isSelectedForSegment: i] forSegment: i];
        else if (_trackingMode == NSSegmentSwitchTrackingSelectOne)
            for (NSInteger k = 0; k < [self segmentCount]; k++) [self setSelected: k == i forSegment: k];
        _selectedSegment = i;
        [self didChangeValueForKey: @"selectedSegment"];
    }
    t.now = t.first = -1;
    [self _clkSetTrack: t];
    [v setNeedsDisplay: YES];
}
- (void) _sendActionFrom: (id) v {
    SegTrack t = [self _clkTrack];
    if (!t.send) return;
    [super _sendActionFrom: v];
    t.send = NO;
    [self _clkSetTrack: t];
    if (_trackingMode == NSSegmentSwitchTrackingMomentary) _selectedSegment = -1;
}
@end

@implementation NSSliderCell (ClkTracking)
- (BOOL) trackMouse: (NSEvent *) e inRect: (NSRect) r ofView: (NSView *) v untilMouseUp: (BOOL) until {
    _lastRect = r;   /* auch vor dem ersten Zeichnen */
    if (_type != NSCircularSlider) _isVertical = r.size.height > r.size.width;
    return [super trackMouse: e inRect: r ofView: v untilMouseUp: until];
}
@end

#pragma mark Pfeiltasten in einer NSMatrix

/* Am Mac gemessen (Test brk): Pfeile und Bild auf/ab bewegen die Tastaturzelle, in Radio- und Listenmatrizen auch die Auswahl, und schicken dann
 * die Aktion. Links und rechts gehen bei nur einer Spalte weiter, ebenso alle anderen Tasten. NO: nicht unsere Taste. */
BOOL ClkMatrixKey(NSMatrix *m, NSEvent *e) {
    NSString *s = [e charactersIgnoringModifiers];
    unichar u = [s length] ? [s characterAtIndex: 0] : 0;
    NSInteger rows = [m numberOfRows], cols = [m numberOfColumns], r = 0, c = 0, dr = 0, dc = 0;
    if (rows < 1 || cols < 1) return NO;
    [m getRow: &r column: &c ofCell: [m keyCell]];
    if (r < 0 || r >= rows || c < 0 || c >= cols) r = c = 0;
    switch (u) {
    case NSUpArrowFunctionKey: dr = -1; break;
    case NSDownArrowFunctionKey: dr = 1; break;
    case NSLeftArrowFunctionKey: if (cols < 2) return NO; dc = -1; break;
    case NSRightArrowFunctionKey: if (cols < 2) return NO; dc = 1; break;
    case NSPageUpFunctionKey: r = -1; dr = 1; break;
    case NSPageDownFunctionKey: r = rows; dr = -1; break;
    default: return NO;
    }
    do { r += dr; c += dc; } while (r >= 0 && r < rows && c >= 0 && c < cols && ![[m cellAtRow: r column: c] isEnabled]);
    if (r < 0 || r >= rows || c < 0 || c >= cols) return YES;
    if ([m mode] == NSRadioModeMatrix || [m mode] == NSListModeMatrix) {
        [m selectCellAtRow: r column: c];
        [m setKeyCell: [m cellAtRow: r column: c]];
        [m scrollCellToVisibleAtRow: r column: c];
        [m sendAction];
    } else [m setKeyCell: [m cellAtRow: r column: c]];
    [m setNeedsDisplay: YES];
    return YES;
}

/* Druck wie an einer gewöhnlichen Maus: 1 bei gedrückter Taste, sonst 0 */
@implementation NSEvent (ClkPressure)
- (float) pressure {
    switch ([self type]) {
        case NSLeftMouseDown: case NSRightMouseDown: case NSOtherMouseDown:
        case NSLeftMouseDragged: case NSRightMouseDragged: case 27: return 1;
        default: return 0;
    }
}
@end
