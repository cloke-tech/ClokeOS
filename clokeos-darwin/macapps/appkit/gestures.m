/* Gestenerkenner (Klick, Ziehen, langes Drücken) und NSSwitch; Darlings Fassungen sind Platzhalter. Die Ereignisse kommen aus -[NSWindow sendEvent:]
 * (sheets.m ruft ClkGestureEvent). Vergrößern und Drehen gibt es ohne Trackpad-Ereignisse nur als Klassen. Vorgabewerte am Mac gemessen. */
#import <AppKit/AppKit.h>
#import <AppKit/NSGestureRecognizer.h>
#import <AppKit/NSClickGestureRecognizer.h>
#import <AppKit/NSPanGestureRecognizer.h>
#import <AppKit/NSPressGestureRecognizer.h>
#import <objc/runtime.h>

enum { Possible, Began, Changed, Ended, Cancelled, Failed };

@interface NSObject (ClkGestureDelegate)
- (BOOL) gestureRecognizerShouldBegin: (id) g;
- (BOOL) gestureRecognizer: (id) g shouldAttemptToRecognizeWithEvent: (NSEvent *) e;
- (BOOL) gestureRecognizer: (id) g shouldRecognizeSimultaneouslyWithGestureRecognizer: (id) o;
- (BOOL) gestureRecognizer: (id) g shouldRequireFailureOfGestureRecognizer: (id) o;
@end

@interface NSGestureRecognizer () {
@public
    id _clkTarget, _clkDelegate;
    SEL _clkAction;
    NSView *_clkView;
    NSInteger _clkState;
    BOOL _clkDisabled, _clkDelays[3];
    NSPoint _clkLocation;
    NSUInteger _clkFlags;
    NSString *_clkName;
}
- (id) initWithTarget: (id) t action: (SEL) a;
- (NSInteger) state;
- (void) setState: (NSInteger) s;
- (NSView *) view;
- (void) reset;
- (NSPoint) locationInView: (NSView *) v;
@end

static NSMutableArray *active;     /* Erkenner der laufenden Mausfolge */
static NSMutableArray *held;       /* zurückgehaltene Ereignisse */
static BOOL claimed;               /* ein Erkenner hat die Folge übernommen */

@implementation NSGestureRecognizer
- (id) init { return [self initWithTarget: nil action: NULL]; }
- (id) initWithTarget: (id) t action: (SEL) a {
    if ((self = [super init])) { _clkTarget = t; _clkAction = a; }
    return self;
}
- (id) initWithCoder: (NSCoder *) c { return [self initWithTarget: nil action: NULL]; }
- (void) encodeWithCoder: (NSCoder *) c {}
- (void) dealloc { [_clkName release]; [super dealloc]; }
- (id) target { return _clkTarget; }
- (void) setTarget: (id) t { _clkTarget = t; }
- (SEL) action { return _clkAction; }
- (void) setAction: (SEL) a { _clkAction = a; }
- (id) delegate { return _clkDelegate; }
- (void) setDelegate: (id) d { _clkDelegate = d; }
- (NSView *) view { return _clkView; }
- (void) clkSetView: (NSView *) v { _clkView = v; }
- (BOOL) isEnabled { return !_clkDisabled; }
- (void) setEnabled: (BOOL) f { _clkDisabled = !f; if (_clkDisabled && (_clkState == Began || _clkState == Changed)) [self setState: Cancelled]; }
- (NSString *) name { return _clkName; }
- (void) setName: (NSString *) n { [_clkName autorelease]; _clkName = [n copy]; }
- (BOOL) delaysPrimaryMouseButtonEvents { return _clkDelays[0]; }
- (void) setDelaysPrimaryMouseButtonEvents: (BOOL) f { _clkDelays[0] = f; }
- (BOOL) delaysSecondaryMouseButtonEvents { return _clkDelays[1]; }
- (void) setDelaysSecondaryMouseButtonEvents: (BOOL) f { _clkDelays[1] = f; }
- (BOOL) delaysOtherMouseButtonEvents { return _clkDelays[2]; }
- (void) setDelaysOtherMouseButtonEvents: (BOOL) f { _clkDelays[2] = f; }
- (NSUInteger) modifierFlags { return _clkFlags; }
- (NSPoint) locationInView: (NSView *) v { return v ? [v convertPoint: _clkLocation fromView: nil] : _clkLocation; }
- (BOOL) canPreventGestureRecognizer: (id) o { return YES; }
- (BOOL) canBePreventedByGestureRecognizer: (id) o { return YES; }
- (NSInteger) state { return _clkState; }
- (void) setState: (NSInteger) s {
    if ((s == Began || s == Ended) && _clkState == Possible) {
        BOOL ok = ![_clkDelegate respondsToSelector: @selector(gestureRecognizerShouldBegin:)] || [_clkDelegate gestureRecognizerShouldBegin: self];
        if (ok && [_clkView respondsToSelector: @selector(gestureRecognizerShouldBegin:)]) ok = [(id) _clkView gestureRecognizerShouldBegin: self];
        if (!ok) { _clkState = Failed; return; }
        _clkState = s;
        claimed = YES;
        for (NSGestureRecognizer *o in [[active copy] autorelease]) {
            if (o == self || o->_clkState >= Ended) continue;
            BOOL both = ([_clkDelegate respondsToSelector: @selector(gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:)] &&
                         [_clkDelegate gestureRecognizer: self shouldRecognizeSimultaneouslyWithGestureRecognizer: o]) ||
                        ([o->_clkDelegate respondsToSelector: @selector(gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:)] &&
                         [o->_clkDelegate gestureRecognizer: o shouldRecognizeSimultaneouslyWithGestureRecognizer: self]);
            if (!both && [self canPreventGestureRecognizer: o]) [o setState: o->_clkState == Possible ? Failed : Cancelled];
        }
    } else {
        BOOL silent = _clkState == Possible && s >= Cancelled;
        _clkState = s;
        if (silent) return;
    }
    if (s != Failed && s != Possible && _clkAction) [NSApp sendAction: _clkAction to: _clkTarget from: self];
}
- (void) reset {}
- (void) mouseDown: (NSEvent *) e {}
- (void) mouseDragged: (NSEvent *) e {}
- (void) mouseUp: (NSEvent *) e {}
- (void) rightMouseDown: (NSEvent *) e {}
- (void) rightMouseDragged: (NSEvent *) e {}
- (void) rightMouseUp: (NSEvent *) e {}
- (void) otherMouseDown: (NSEvent *) e {}
- (void) otherMouseDragged: (NSEvent *) e {}
- (void) otherMouseUp: (NSEvent *) e {}
- (void) keyDown: (NSEvent *) e {}
- (void) keyUp: (NSEvent *) e {}
- (void) flagsChanged: (NSEvent *) e {}
@end

/* gemeinsamer Teil: die Tasten laufen je nach buttonMask in down/drag/up zusammen */
#define BUTTONS                                                                                      \
    -(NSUInteger) buttonMask { return _mask; }                                                       \
    -(void) setButtonMask: (NSUInteger) m { _mask = m; }                                             \
    -(void) mouseDown: (NSEvent *) e { if (_mask & 1) [self down: e]; else [self setState: Failed]; }        \
    -(void) mouseDragged: (NSEvent *) e { if (_mask & 1) [self drag: e]; }                           \
    -(void) mouseUp: (NSEvent *) e { if (_mask & 1) [self up: e]; }                                  \
    -(void) rightMouseDown: (NSEvent *) e { if (_mask & 2) [self down: e]; else [self setState: Failed]; }   \
    -(void) rightMouseDragged: (NSEvent *) e { if (_mask & 2) [self drag: e]; }                      \
    -(void) rightMouseUp: (NSEvent *) e { if (_mask & 2) [self up: e]; }                             \
    -(void) otherMouseDown: (NSEvent *) e { if (_mask & 4) [self down: e]; else [self setState: Failed]; }   \
    -(void) otherMouseDragged: (NSEvent *) e { if (_mask & 4) [self drag: e]; }                      \
    -(void) otherMouseUp: (NSEvent *) e { if (_mask & 4) [self up: e]; }

static BOOL moved(NSPoint a, NSPoint b) { return hypot(a.x - b.x, a.y - b.y) > 4; }

@interface NSClickGestureRecognizer () {
    NSUInteger _mask;
    NSInteger _clicks;
    NSPoint _start;
}
@end
@implementation NSClickGestureRecognizer
- (id) initWithTarget: (id) t action: (SEL) a {
    if ((self = [super initWithTarget: t action: a])) { _mask = 1; _clicks = 1; _clkDelays[0] = YES; }
    return self;
}
- (NSInteger) numberOfClicksRequired { return _clicks; }
- (void) setNumberOfClicksRequired: (NSInteger) n { _clicks = MAX(1, n); }
- (NSInteger) numberOfTouchesRequired { return 1; }
- (void) setNumberOfTouchesRequired: (NSInteger) n {}
- (void) down: (NSEvent *) e { _start = [e locationInWindow]; }
- (void) drag: (NSEvent *) e { if (moved(_start, [e locationInWindow])) [self setState: Failed]; }
- (void) up: (NSEvent *) e {
    if (_clkState == Possible) [self setState: [e clickCount] >= _clicks && ([e clickCount] - _clicks) % _clicks == 0 ? Ended : Failed];
}
BUTTONS
@end

@interface NSPanGestureRecognizer () {
    NSUInteger _mask;
    NSPoint _start, _last;
    NSTimeInterval _time;
    NSPoint _speed;
}
@end
@implementation NSPanGestureRecognizer
- (id) initWithTarget: (id) t action: (SEL) a {
    if ((self = [super initWithTarget: t action: a])) { _mask = 1; _clkDelays[0] = YES; }
    return self;
}
- (NSInteger) numberOfTouchesRequired { return 1; }
- (void) setNumberOfTouchesRequired: (NSInteger) n {}
static NSPoint delta(NSPoint d, NSView *v) { return NSMakePoint(d.x, [v isFlipped] ? -d.y : d.y); }
- (NSPoint) translationInView: (NSView *) v { return delta(NSMakePoint(_clkLocation.x - _start.x, _clkLocation.y - _start.y), v); }
- (void) setTranslation: (NSPoint) t inView: (NSView *) v { t = delta(t, v); _start = NSMakePoint(_clkLocation.x - t.x, _clkLocation.y - t.y); }
- (NSPoint) velocityInView: (NSView *) v { return delta(_speed, v); }
- (void) down: (NSEvent *) e { _start = _last = [e locationInWindow]; _time = [e timestamp]; _speed = NSZeroPoint; }
- (void) drag: (NSEvent *) e {
    NSPoint p = [e locationInWindow];
    NSTimeInterval dt = [e timestamp] - _time;
    if (dt > 0) _speed = NSMakePoint((p.x - _last.x) / dt, (p.y - _last.y) / dt);
    _last = p;
    _time = [e timestamp];
    if (_clkState == Possible) { if (moved(_start, p)) [self setState: Began]; }
    else if (_clkState < Ended) [self setState: Changed];
}
- (void) up: (NSEvent *) e { [self setState: _clkState == Possible ? Failed : Ended]; }
BUTTONS
@end

@interface NSPressGestureRecognizer () {
    NSUInteger _mask;
    NSTimeInterval _duration;
    CGFloat _slack;
    NSPoint _start;
}
@end
@implementation NSPressGestureRecognizer
- (id) initWithTarget: (id) t action: (SEL) a {
    if ((self = [super initWithTarget: t action: a])) { _mask = 1; _clkDelays[0] = YES; _duration = .25; _slack = 4; }
    return self;
}
- (NSTimeInterval) minimumPressDuration { return _duration; }
- (void) setMinimumPressDuration: (NSTimeInterval) d { _duration = d; }
- (CGFloat) allowableMovement { return _slack; }
- (void) setAllowableMovement: (CGFloat) f { _slack = f; }
- (NSInteger) numberOfTouchesRequired { return 1; }
- (void) setNumberOfTouchesRequired: (NSInteger) n {}
- (void) clkPressed { if (_clkState == Possible) { [self setState: Began]; if (claimed) [held removeAllObjects]; } }
- (void) reset { [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(clkPressed) object: nil]; }
- (void) down: (NSEvent *) e { _start = [e locationInWindow]; [self performSelector: @selector(clkPressed) withObject: nil afterDelay: _duration]; }
- (void) drag: (NSEvent *) e {
    NSPoint p = [e locationInWindow];
    if (_clkState == Possible) { if (hypot(p.x - _start.x, p.y - _start.y) > _slack) [self setState: Failed]; }
    else if (_clkState < Ended) [self setState: Changed];
}
- (void) up: (NSEvent *) e { [self setState: _clkState == Possible ? Failed : Ended]; }
BUTTONS
@end

@interface NSMagnificationGestureRecognizer : NSGestureRecognizer
@property CGFloat magnification;
@end
@implementation NSMagnificationGestureRecognizer
@end
@interface NSRotationGestureRecognizer : NSGestureRecognizer
@property CGFloat rotation;
@end
@implementation NSRotationGestureRecognizer
@end

@implementation NSView (ClkGestures)
static char listKey;
- (NSArray *) gestureRecognizers { return [[objc_getAssociatedObject(self, &listKey) copy] autorelease] ?: @[]; }
- (void) addGestureRecognizer: (NSGestureRecognizer *) g {
    if (g == nil) return;
    NSMutableArray *a = objc_getAssociatedObject(self, &listKey);
    if (a == nil) {
        a = [NSMutableArray array];
        objc_setAssociatedObject(self, &listKey, a, OBJC_ASSOCIATION_RETAIN);
    }
    if ([a indexOfObjectIdenticalTo: g] != NSNotFound) return;
    if (g->_clkView) [(id) g->_clkView removeGestureRecognizer: g];
    [a addObject: g];
    [(id) g clkSetView: self];
}
- (void) removeGestureRecognizer: (NSGestureRecognizer *) g {
    if (g->_clkView != self) return;
    [(id) g clkSetView: nil];
    [objc_getAssociatedObject(self, &listKey) removeObjectIdenticalTo: g];
}
- (void) setGestureRecognizers: (NSArray *) l {
    for (id g in [self gestureRecognizers]) [self removeGestureRecognizer: g];
    for (id g in l) [self addGestureRecognizer: g];
}
@end

static void finish(void) {
    for (NSGestureRecognizer *g in [[active copy] autorelease]) {
        if (g->_clkState == Began || g->_clkState == Changed) [g setState: Cancelled];
        [g reset];
        g->_clkState = Possible;
    }
    [active removeAllObjects];
    claimed = NO;
}

/* YES: das Ereignis ist verbraucht oder zurückgehalten; sonst stellt der Aufrufer es wie gewohnt zu */
BOOL ClkGestureEvent(NSWindow *w, NSEvent *e, void (*deliver)(id, SEL, NSEvent *)) {
    int button, kind;   /* Taste 0…2, 0 = gedrückt, 1 = gezogen, 2 = losgelassen */
    switch ((int) [e type]) {
    case NSLeftMouseDown: button = 0; kind = 0; break;
    case NSRightMouseDown: button = 1; kind = 0; break;
    case NSOtherMouseDown: button = 2; kind = 0; break;
    case NSLeftMouseDragged: button = 0; kind = 1; break;
    case NSRightMouseDragged: button = 1; kind = 1; break;
    case 27: button = 2; kind = 1; break;
    case NSLeftMouseUp: button = 0; kind = 2; break;
    case NSRightMouseUp: button = 1; kind = 2; break;
    case NSOtherMouseUp: button = 2; kind = 2; break;
    default: return NO;
    }
    if (active == nil) { active = [NSMutableArray new]; held = [NSMutableArray new]; }
    if (kind == 0) {
        finish();
        [held removeAllObjects];
        NSView *top = [w contentView];
        while ([top superview]) top = [top superview];
        for (NSView *v = [top hitTest: [e locationInWindow]]; v; v = [v superview])
            for (NSGestureRecognizer *g in (NSArray *) objc_getAssociatedObject(v, &listKey)) {
                if (g->_clkDisabled) continue;
                if ([g->_clkDelegate respondsToSelector: @selector(gestureRecognizer:shouldAttemptToRecognizeWithEvent:)] &&
                    ![g->_clkDelegate gestureRecognizer: g shouldAttemptToRecognizeWithEvent: e]) continue;
                [active addObject: g];
            }
    }
    if ([active count] == 0) return NO;
    static SEL sels[3][3];
    if (sels[0][0] == NULL) {
        const char *n[3][3] = {{"mouseDown:", "mouseDragged:", "mouseUp:"}, {"rightMouseDown:", "rightMouseDragged:", "rightMouseUp:"}, {"otherMouseDown:", "otherMouseDragged:", "otherMouseUp:"}};
        for (int b = 0; b < 3; b++) for (int k = 0; k < 3; k++) sels[b][k] = sel_registerName(n[b][k]);
    }
    BOOL wasHolding = [held count] > 0;
    for (NSGestureRecognizer *g in [[active copy] autorelease]) {
        if (g->_clkState >= Ended) continue;
        g->_clkLocation = [e locationInWindow];
        g->_clkFlags = [e modifierFlags];
        [g performSelector: sels[button][kind] withObject: e];
    }
    BOOL waits = NO;
    for (NSGestureRecognizer *g in active) waits |= g->_clkState == Possible && g->_clkDelays[button];
    BOOL eat;
    if (claimed) {
        [held removeAllObjects];
        eat = YES;
    } else if (waits && (kind == 0 || wasHolding)) {
        [held addObject: e];
        eat = YES;
    } else if (wasHolding) {
        /* kein Erkenner hat zugegriffen: Zurückgehaltenes nachliefern. Der Rest kommt über die Warteschlange, damit Mausschleifen der Ansicht ihn sehen */
        [held addObject: e];
        NSArray *all = [[held copy] autorelease];
        [held removeAllObjects];
        finish();
        for (NSInteger i = [all count] - 1; i > 0; i--) [NSApp postEvent: all[i] atStart: YES];
        deliver(w, @selector(sendEvent:), all[0]);
        return YES;
    } else eat = NO;
    if (kind == 2) finish();
    return eat;
}

#pragma mark NSSwitch

@interface NSSwitch : NSControl {
    NSInteger _state;
    id _swTarget;
    SEL _swAction;
    BOOL _swOff;
}
@end
@implementation NSSwitch
+ (Class) cellClass { return nil; }
- (id) initWithCoder: (NSCoder *) c {
    if ((self = [super initWithCoder: c]) && [c allowsKeyedCoding]) {
        if ([c containsValueForKey: @"NSControlState"]) _state = [c decodeIntegerForKey: @"NSControlState"];
        if ([c containsValueForKey: @"NSEnabled"]) _swOff = ![c decodeBoolForKey: @"NSEnabled"];
    }
    return self;
}
- (NSInteger) state { return _state; }
- (void) setState: (NSInteger) s { if (s != _state) { _state = s; [self setNeedsDisplay: YES]; } }
- (NSInteger) integerValue { return _state; }
- (int) intValue { return (int) _state; }
- (void) setIntegerValue: (NSInteger) v { [self setState: v]; }
- (void) setIntValue: (int) v { [self setState: v]; }
- (id) objectValue { return @(_state); }
- (void) setObjectValue: (id) v { [self setState: [v integerValue]]; }
- (id) target { return _swTarget; }
- (void) setTarget: (id) t { _swTarget = t; }
- (SEL) action { return _swAction; }
- (void) setAction: (SEL) a { _swAction = a; }
- (BOOL) isEnabled { return !_swOff; }
- (void) setEnabled: (BOOL) f { _swOff = !f; [self setNeedsDisplay: YES]; }
- (NSSize) intrinsicContentSize { return NSMakeSize(54, 24); }
- (NSSize) fittingSize { return NSMakeSize(54, 24); }
- (void) sizeToFit { [self setFrameSize: NSMakeSize(54, 24)]; }
- (BOOL) acceptsFirstMouse: (NSEvent *) e { return YES; }
- (void) performClick: (id) sender {
    if (_swOff) return;
    [self setState: !_state];
    [self sendAction: _swAction to: _swTarget];
}
- (void) mouseDown: (NSEvent *) e {
    if (_swOff) return;
    NSEvent *u = [[self window] nextEventMatchingMask: NSLeftMouseUpMask];
    if (u && NSMouseInRect([self convertPoint: [u locationInWindow] fromView: nil], [self bounds], [self isFlipped])) [self performClick: nil];
}
- (void) moveLeft: (id) sender { if (_state) [self performClick: sender]; }
- (void) moveRight: (id) sender { if (!_state) [self performClick: sender]; }
- (void) drawRect: (NSRect) dirty {
    NSRect b = [self bounds], r = NSMakeRect(NSMidX(b) - MIN(54, b.size.width) / 2, NSMidY(b) - MIN(24, b.size.height) / 2, MIN(54, b.size.width), MIN(24, b.size.height));
    CGFloat h = r.size.height, a = _swOff ? .4 : 1;
    [(_state ? [[NSColor controlAccentColor] colorWithAlphaComponent: a] : [[NSColor labelColor] colorWithAlphaComponent: .2 * a]) setFill];
    [[NSBezierPath bezierPathWithRoundedRect: r xRadius: h / 2 yRadius: h / 2] fill];
    NSRect k = NSInsetRect(r, 2, 2);
    k.size.width = k.size.height * 1.5;
    if (_state) k.origin.x = NSMaxX(r) - 2 - k.size.width;
    [[NSColor colorWithCalibratedWhite: 1 alpha: _swOff ? .6 : 1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect: k xRadius: k.size.height / 2 yRadius: k.size.height / 2] fill];
}
@end
