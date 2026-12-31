// CLFloat.m - ClokeOS: siehe CLFloat.h
#import "CLFloat.h"
#import "PDUtility.h"
#import "CLGlass.h"

#define REST 2.5            // so lange nach der letzten Bewegung noch zu sehen
#define EDGE 9              // Abstand der Kapseln vom Rand, rundum gleich: das rote Licht liegt genau in ihrer Rundung
#define PILL (PD_TOOLBAR_H - 2 * EDGE)
#define LIGHT 14
#define STEP 22

NSString *const CLFloatChanged = @"CLFloatChanged";

void CLFloatGlass(NSRect r, CGFloat radius, BOOL film, CGFloat alpha)
{
    if (!film) {                // ohne Unschärfe dahinter muss die Fläche selbst für lesbare Schrift sorgen
        CLDrawPanel(r, radius, nil, .95 * alpha, (PDDark() ? CLDark : 0) | CLFlat);
        return;
    }
    // durchsichtig, aber dunkel genug für weiße Schrift auf jedem Film
    [[NSColor colorWithCalibratedRed:.10 green:.09 blue:.13 alpha:.62 * alpha] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
    [[NSColor colorWithCalibratedWhite:1 alpha:.16 * alpha] setStroke];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:radius - .5 yRadius:radius - .5] stroke];
}

@implementation CLFloat
@synthesize title, detail, buttons, film, alone, fixed, held;

+ (CLFloat *)in:(NSWindow *)window
{
    for (NSView *v in [[window contentView] subviews])
        if ([v isKindOfClass:self])
            return (CLFloat *)v;
    return nil;
}

- (void)dealloc
{
    if (_watch)
        [NSEvent removeMonitor:_watch];
    [title release];
    [detail release];
    [buttons release];
    [_row release];
    [super dealloc];
}
- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (CGFloat)shown { return [self isHidden] ? 0 : _shown; }
- (BOOL)inside { return _in; }
- (BOOL)full { return ([[self window] styleMask] & NSFullScreenWindowMask) != 0; }
- (BOOL)empty { return alone && [self full]; }

// ---- Platz ----

- (void)place                           // immer oben über die ganze Breite
{
    NSRect b = [[self superview] bounds];

    if ([self superview])
        [self setFrame:NSMakeRect(0, [[self superview] isFlipped] ? 0 : NSHeight(b) - PD_TOOLBAR_H, NSWidth(b), PD_TOOLBAR_H)];
}
- (void)viewDidMoveToSuperview { [self place]; }
- (void)resizeWithOldSuperviewSize:(NSSize)old
{
    [self place];
    _over = NO;                         // worauf sie jetzt liegt, sagt die nächste Bewegung
    if (_shown == 0)
        _in = NO;                       // das Fenster ändert sich unter der ruhenden Maus: das ist keine Bewegung
    else if (_timer == nil)
        [self step:nil];
}

// die Ampel zeichnet sonst AppKit, in einer eigenen Ansicht über dem Inhalt
- (void)systemLights:(BOOL)on
{
    for (NSView *v in [[[[self window] contentView] superview] subviews])
        if ([NSStringFromClass([v class]) isEqualToString:@"NSThemeFrameControls"] && [v isHidden] == on)
            [v setHidden:!on];
}
- (void)setHidden:(BOOL)yes
{
    if (yes == [self isHidden])
        return;
    [self rest];
    [super setHidden:yes];
    [self systemLights:yes];
}

// ---- wann ----

- (void)viewDidMoveToWindow
{
    __block CLFloat *me = self;

    if (_watch)
        [NSEvent removeMonitor:_watch];
    _watch = nil;
    if ([self window] == nil) {
        [_timer invalidate];
        _timer = nil;
        return;
    }
    [[self window] setAcceptsMouseMovedEvents:YES];
    _watch = [NSEvent addLocalMonitorForEventsMatchingMask:NSMouseMovedMask | NSMouseExitedMask handler:^(NSEvent *e) {
        if ([e window] == [me window] && ![me isHidden])
            [me pointer:e];
        return e;
    }];
}
- (void)pointer:(NSEvent *)e
{
    NSPoint w = [e locationInWindow], p = [self convertPoint:w fromView:nil];
    BOOL was = _hover;

    if ([e type] == NSMouseExited) {
        _in = _over = _hover = NO;
        _last = 0;
        [self step:nil];
    } else if (!_in) {                  // das erste Mal sagt nur, wo sie ist: auch ein Fenster, das unter ihr aufgeht, erfährt das
        _in = YES;
        _at = w;
        return;
    } else if ([[[self window] contentView] respondsToSelector:@selector(takesMouse:)] && [[[self window] contentView] takesMouse:w]) {
        _at = w;
        _over = _hover = NO;
        _last = 0;
        if (_shown > 0 && _timer == nil)
            [self step:nil];
    } else {
        if (_shown == 0 && hypot(w.x - _at.x, w.y - _at.y) < 2)
            return;
        NSView *below = [[[self window] contentView] hitTest:w];

        _at = w;
        _last = [NSDate timeIntervalSinceReferenceDate];
        _hover = _shown > 0 && NSPointInRect(p, NSInsetRect(_lights, -5, -6));
        _over = below == self || ([below respondsToSelector:@selector(holdsFloat:)] && [below holdsFloat:w]);
        if (_timer == nil)
            [self step:nil];
    }
    if (_hover != was)
        [self refresh];
}
- (void)wake
{
    _last = [NSDate timeIntervalSinceReferenceDate];
    if (_timer == nil)
        [self step:nil];
}
- (void)rest
{
    _in = _over = _hover = held = NO;
    _last = 0;
    [_timer invalidate];
    _timer = nil;
    [self show:0];
}
- (void)setHeld:(BOOL)yes
{
    held = yes;
    [self wake];
}
- (void)step:(NSTimer *)t
{
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate], left = _last + REST - now;
    BOOL want = held || _over || left > 0;
    CGFloat to = _shown;

    if (t != nil && _then > 0)
        to = want ? MIN(1, _shown + (now - _then) / .14) : MAX(0, _shown - (now - _then) / .28);
    [_timer invalidate];
    _timer = nil;
    _then = to == (want ? 1 : 0) ? 0 : now;
    if (_then > 0)
        [self in:1 / 60.];
    else if (want && !held && !_over)
        [self in:left + .01];
    [self show:to];
    if (_then == 0)
        [[self window] displayIfNeeded];    // danach steht die Uhr: ohne das nächste Ereignis zeichnete AppKit nicht mehr
}
- (void)in:(NSTimeInterval)seconds
{
    _timer = [NSTimer timerWithTimeInterval:seconds target:self selector:@selector(step:) userInfo:nil repeats:NO];
    [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)show:(CGFloat)alpha
{
    if (alpha == _shown)
        return;
    _shown = alpha;
    [self setNeedsDisplay:YES];
    [[NSNotificationCenter defaultCenter] postNotificationName:CLFloatChanged object:[self window]];
}

// ---- zeichnen ----

- (void)refresh
{
    [_row release];
    _row = nil;
    if (_shown > 0)
        [self setNeedsDisplay:YES];
}
- (void)paint
{
    NSDictionary *bold = PDText(PDFont(@"Inter-SemiBold", 13), film ? PDFixed(0xf6f5f8) : PDInk());
    NSDictionary *thin = PDText(PDFont(@"Inter-Regular", 10.5), film ? PDFixed(0xc9c6d0) : PDFaint());
    CGFloat right = NSWidth([self bounds]) - EDGE, w = 0, x;
    BOOL lights = ![self full];

    _lights = _name = _tools = NSZeroRect;
    for (PDToolButton *b in buttons)
        w += b->hidden ? 0 : [b width];
    if (w > 0) {
        _tools = NSMakeRect(right - w - 8, EDGE, w + 8, PILL);
        CLFloatGlass(_tools, PILL / 2., film, 1);
        x = NSMinX(_tools) + 4;
        for (PDToolButton *b in buttons)
            if (!b->hidden) {
                [b drawAt:NSMakePoint(x, EDGE) height:PILL onDark:film];
                x += [b width];
            }
        right = NSMinX(_tools) - 8;
    }
    x = lights ? EDGE + 10 + 2 * STEP + LIGHT + 12 : EDGE + 16;
    NSString *t = [title length] && right - x - 16 > 24 ? PDFitted(title, bold, right - x - 16) : nil, *d = t && [detail length] ? PDFitted(detail, thin, right - x - 16) : nil;
    NSSize ts = [t sizeWithAttributes:bold], ds = d ? [d sizeWithAttributes:thin] : NSZeroSize;

    if (t == nil && !lights)
        return;
    _name = NSMakeRect(EDGE, EDGE, (t ? x + ceil(MAX(ts.width, ds.width)) + 16 : x - 2) - EDGE, PILL);
    CLFloatGlass(_name, PILL / 2., film, 1);
    if (d) {
        [t drawAtPoint:NSMakePoint(x, PD_TOOLBAR_H / 2 - 2) withAttributes:bold];
        [d drawAtPoint:NSMakePoint(x, PD_TOOLBAR_H / 2 - 1 - ds.height) withAttributes:thin];
    } else
        [t drawAtPoint:NSMakePoint(x, floor((PD_TOOLBAR_H - ts.height) / 2)) withAttributes:bold];
    if (!lights)
        return;
    _lights = NSMakeRect(EDGE + 10, (PD_TOOLBAR_H - LIGHT) / 2, 2 * STEP + LIGHT, LIGHT);
    for (int i = 0; i < 3; i++)
        CLDrawLight(NSMakeRect(NSMinX(_lights) + i * STEP, NSMinY(_lights), LIGHT, LIGHT), i, _hover, i == 1 && fixed, film || PDDark());
}
- (NSImage *)row
{
    NSSize s = [self bounds].size;
    CGFloat k = [[self window] backingScaleFactor] ?: 1;
    unsigned look = 1 | film << 1 | [self full] << 2 | PDDark() << 3;
    NSBitmapImageRep *rep;

    if (_row != nil && _look == look && NSEqualSizes([_row size], s))
        return _row;
    [_row release];
    _row = nil;
    _look = look;
    rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)ceil(s.width * k) pixelsHigh:(NSInteger)ceil(s.height * k) bitsPerSample:8
                                              samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:32] autorelease];
    if (rep == nil)
        return nil;
    memset([rep bitmapData], 0, (size_t)([rep bytesPerRow] * [rep pixelsHigh]));
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    CGContextScaleCTM([[NSGraphicsContext currentContext] graphicsPort], k, k);
    [self paint];
    [NSGraphicsContext restoreGraphicsState];
    [rep setSize:s];
    _row = [[NSImage alloc] initWithSize:s];
    [_row addRepresentation:rep];
    return _row;
}
- (void)drawRect:(NSRect)dirty
{
    [self systemLights:NO];             // vor der Ansicht mit der Ampel an der Reihe, die kommt danach nicht mehr dran
    if (_shown > 0 && ![self empty])
        [[self row] drawInRect:[self bounds] fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:_shown];
}

// ---- Klicks ----

- (NSView *)hitTest:(NSPoint)p
{
    NSPoint q = [self convertPoint:p fromView:[self superview]];

    return ![self isHidden] && _shown > .3 && ![self empty] && (NSPointInRect(q, _name) || NSPointInRect(q, _tools)) ? self : nil;
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSWindow *w = [self window];

    [[self retain] autorelease];        // der Klick kann das Fenster schließen
    if (NSPointInRect(p, NSInsetRect(_lights, -4, -5)))
        switch ((int)((p.x - NSMinX(_lights) + (STEP - LIGHT) / 2) / STEP)) {
        case 0: [w performClose:nil]; return;
        case 1: fixed ? (void)0 : [w performMiniaturize:nil]; return;
        default: [w performZoom:nil]; return;
        }
    if (PDClickButtons(buttons, p))
        return;
    if ([e clickCount] == 2)
        [w performZoom:nil];
    else if (![self full])
        [w performWindowDragWithEvent:e];
}
@end
