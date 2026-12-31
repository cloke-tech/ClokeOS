// PVParts.m - ClokeOS: siehe PVParts.h
#import "PVParts.h"
#import "CLGlass.h"
#import "PDUtility.h"
#include <dlfcn.h>
#include <objc/runtime.h>

static NSDictionary *textLook(CGFloat size, NSColor *color, BOOL strong) { return PDText(PDFont(strong ? @"Inter-SemiBold" : @"Inter-Regular", size), color); }
void PVTextAt(NSString *s, NSPoint at, CGFloat size, NSColor *color, BOOL strong) { [s drawAtPoint:at withAttributes:textLook(size, color, strong)]; }
CGFloat PVTextWidth(NSString *s, CGFloat size, BOOL strong) { return [s sizeWithAttributes:textLook(size, PDInk(), strong)].width; }

NSArray *PVRunPanel(NSDictionary *options)
{
    static BOOL tried;
    static NSString *last;
    Class panel;

    if (!tried) {
        tried = YES;
        dlopen("/Library/ClokeOS/MacFrameworks/FundusKit.framework/Versions/A/FundusKit", RTLD_NOW | RTLD_GLOBAL);
    }
    if ((panel = objc_getClass("FKPanel")) != nil) {
        NSMutableDictionary *o = [[options mutableCopy] autorelease];

        if (![o[@"directory"] length] || (last != nil && [o[@"near"] boolValue]))       // dort weiter, wo zuletzt gewählt wurde
            o[@"directory"] = last ?: @"";
        NSArray *a = [panel performSelector:NSSelectorFromString(@"fk_runPanelWithOptions:") withObject:o];
        if ([a count]) {
            [last release];
            last = [[a[0] stringByDeletingLastPathComponent] copy];
        }
        return a;
    }
    if ([options[@"purpose"] isEqualToString:@"save"]) {
        NSSavePanel *p = [NSSavePanel savePanel];

        [p setNameFieldStringValue:options[@"name"] ?: @""];
        return [p runModal] == NSOKButton ? @[ [[p URL] path] ] : nil;
    }
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p setAllowsMultipleSelection:[options[@"multiple"] boolValue]];
    [p setAllowedFileTypes:options[@"types"]];
    if ([p runModal] != NSOKButton)
        return nil;
    NSMutableArray *all = [NSMutableArray array];
    for (NSURL *u in [p URLs])
        [all addObject:[u path]];
    return all;
}

// ---- Regler ----

@implementation PVSlider
@synthesize label, min, max, rest, value, changed, shown;

+ (PVSlider *)sliderIn:(NSView *)v at:(NSRect)r label:(NSString *)label from:(CGFloat)min to:(CGFloat)max rest:(CGFloat)rest value:(CGFloat)value changed:(void (^)(BOOL))changed
{
    PVSlider *s = [[[PVSlider alloc] initWithFrame:r] autorelease];

    s.label = label;
    s.min = min;
    s.max = max;
    s.rest = rest;
    s.value = value;
    s.changed = changed;
    [v addSubview:s];
    return s;
}
- (void)dealloc
{
    [label release];
    [changed release];
    [shown release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)setValue:(CGFloat)v
{
    value = MAX(min, MIN(max, v));
    [self setNeedsDisplay:YES];
}
- (NSRect)track { NSRect b = [self bounds]; return NSMakeRect(9, NSHeight(b) - 13, NSWidth(b) - 18, 4); }
- (CGFloat)xOf:(CGFloat)v { NSRect t = [self track]; return NSMinX(t) + (max > min ? (v - min) / (max - min) : 0) * NSWidth(t); }
- (void)drawRect:(NSRect)dirty
{
    NSRect t = [self track];
    CGFloat x = [self xOf:value], from = [self xOf:rest];
    NSString *s = shown ? shown(value) : [NSString stringWithFormat:@"%+d", (int)lrint(value * 100)];

    if (!shown && fabs(value) < .005)
        s = @"0";
    PVTextAt(label ?: @"", NSMakePoint(2, 0), 12, PDInk(), NO);
    PVTextAt(s, NSMakePoint(NSWidth([self bounds]) - 2 - PVTextWidth(s, 12, NO), 0), 12, PDFaint(), NO);
    PDFillRounded(t, 2, PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .2 : .13));
    if (fabs(x - from) > .5)
        PDFillRounded(NSMakeRect(MIN(x, from), NSMinY(t), fabs(x - from), 4), 2, CLAccent());
    if (rest > min && rest < max)
        PDFillRounded(NSMakeRect(from - 1, NSMinY(t) - 2, 2, 8), 1, PDAlpha(PDColor(0x000000, 0xffffff), .3));
    NSRect k = NSMakeRect(x - 8, NSMidY(t) - 8, 16, 16);
    PDFillRounded(NSOffsetRect(NSInsetRect(k, -.75, -.75), 0, .75), 8.75, [NSColor colorWithCalibratedWhite:0 alpha:.22]);
    PDFillRounded(k, 8, [NSColor whiteColor]);
}
- (void)move:(NSEvent *)e done:(BOOL)done
{
    NSRect t = [self track];
    CGFloat x = [self convertPoint:[e locationInWindow] fromView:nil].x, v = min + (x - NSMinX(t)) / NSWidth(t) * (max - min);

    if (rest > min && rest < max && fabs([self xOf:v] - [self xOf:rest]) < 4)       // die Ruhelage zieht ein wenig an
        v = rest;
    self.value = v;
    if (changed)
        changed(done);
}
- (void)mouseDown:(NSEvent *)e
{
    if ([e clickCount] == 2) {
        self.value = rest;
        if (changed)
            changed(YES);
    } else
        [self move:e done:NO];
}
- (void)mouseDragged:(NSEvent *)e { [self move:e done:NO]; }
- (void)mouseUp:(NSEvent *)e
{
    if ([e clickCount] < 2)
        [self move:e done:YES];
}
@end

@implementation PVChoice
@synthesize labels, selected, changed;
+ (PVChoice *)choiceIn:(NSView *)v at:(NSRect)r labels:(NSArray *)labels selected:(NSInteger)i changed:(void (^)(void))changed
{
    PVChoice *c = [[[PVChoice alloc] initWithFrame:r] autorelease];

    c.labels = labels;
    c.selected = i;
    c.changed = changed;
    [v addSubview:c];
    return c;
}
- (void)dealloc
{
    [labels release];
    [changed release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (NSRect)part:(NSUInteger)n            // jedes Feld bekommt die Breite seines Worts und einen gleichen Teil vom Rest
{
    CGFloat all = 0, x = 3, w = 0, room = NSWidth([self bounds]) - 6;

    for (NSString *s in labels)
        all += PVTextWidth(s, 12, YES);
    for (NSUInteger i = 0; i <= n && i < [labels count]; i++) {
        x += w;
        w = PVTextWidth(labels[i], 12, YES);
        w = all < room ? w + (room - all) / [labels count] : w * room / all;
    }
    return NSMakeRect(x, 3, w, NSHeight([self bounds]) - 6);
}
- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];

    PDFillRounded(b, NSHeight(b) / 2, PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .13 : .07));
    for (NSUInteger i = 0; i < [labels count]; i++) {
        NSRect r = [self part:i];
        BOOL on = (NSInteger)i == selected;
        NSDictionary *look = textLook(12, on ? [NSColor whiteColor] : PDInk(), on);
        NSString *s = PDFitted(labels[i], look, NSWidth(r) - 4);

        if (on)
            PDFillRounded(r, NSHeight(r) / 2, CLAccent());
        NSSize z = [s sizeWithAttributes:look];
        [s drawAtPoint:NSMakePoint(floor(NSMidX(r) - z.width / 2), floor(NSMidY(r) - z.height / 2)) withAttributes:look];
    }
}
- (void)mouseDown:(NSEvent *)e
{
    CGFloat x = [self convertPoint:[e locationInWindow] fromView:nil].x;

    for (selected = 0; selected < (NSInteger)[labels count] - 1 && x >= NSMaxX([self part:selected]); selected++)
        ;
    [self setNeedsDisplay:YES];
    if (changed)
        changed();
}
@end

@implementation PVFlipped
@synthesize draw, mouse;
- (void)dealloc
{
    [draw release];
    [mouse release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty
{
    if (draw)
        draw(NSInsetRect([self bounds], -NSMinX([self bounds]), -NSMinY([self bounds])));     // ohne den Rand der Karte
}
- (void)tell:(NSEvent *)e
{
    if (mouse)
        mouse(e, [self convertPoint:[e locationInWindow] fromView:nil]);
}
- (void)mouseDown:(NSEvent *)e { [self tell:e]; }
- (void)mouseDragged:(NSEvent *)e { [self tell:e]; }
- (void)mouseUp:(NSEvent *)e { [self tell:e]; }
@end

// ---- Karte ----

#define EDGE 20
#define RIM 5                           // so viel ist um den Inhalt noch zu sehen: der Fokusring eines Felds am Rand

@interface PVClip : NSView
@end
@implementation PVClip
- (BOOL)isFlipped { return YES; }
- (void)scrollWheel:(NSEvent *)e
{
    NSView *b = [[self subviews] lastObject];
    NSPoint o = [b frame].origin;

    o.y = MAX(MIN(0, NSHeight([self bounds]) - NSHeight([b frame])), MIN(0, o.y + CLScrollPoints(e)));
    [b setFrameOrigin:o];
    [[self superview] setNeedsDisplay:YES];
}
@end

static CGFloat buttonWidth(NSString *title) { return MAX(76, CLButtonWidth(title, 30)); }

@implementation PVPanel
@synthesize body, done, able;

+ (PVPanel *)showIn:(NSView *)host right:(BOOL)right title:(NSString *)title message:(NSString *)message size:(NSSize)size buttons:(NSArray *)buttons done:(BOOL (^)(NSInteger))done
{
    CGFloat row = -8;

    // Überschrift und Knöpfe sind je nach Sprache verschieden lang: die Karte wird mindestens so breit wie sie
    for (NSString *t in buttons)
        row += buttonWidth(t) + 8;
    size.width = ceil(MAX(size.width, MAX(row, PVTextWidth(title, 14, YES) + 2)));
    PVPanel *p = [[[PVPanel alloc] initWithFrame:[host bounds]] autorelease];
    PVFlipped *b = [[[PVFlipped alloc] initWithFrame:NSMakeRect(0, 0, size.width + 2 * RIM, size.height + 2 * RIM)] autorelease];

    p->_title = [title copy];
    p->_message = [message copy];
    p->_buttons = [buttons copy];
    p->_rects = [[NSMutableArray alloc] init];
    p->_right = right;
    [b setBoundsOrigin:NSMakePoint(-RIM, -RIM)];
    p.body = b;
    p.done = done;
    [p setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    p->_clip = [[[PVClip alloc] initWithFrame:[b frame]] autorelease];
    [p->_clip addSubview:b];
    [p addSubview:p->_clip];
    [host addSubview:p];
    [p->_clip setFrame:NSInsetRect([p bodyRect], -RIM, -RIM)];
    p->_before = [[[host window] firstResponder] retain];
    [[host window] makeFirstResponder:p];
    return p;
}
- (void)dealloc
{
    [_title release];
    [_message release];
    [_buttons release];
    [_rects release];
    [_before release];
    [body release];
    [done release];
    [able release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (NSSize)inner { return NSMakeSize(NSWidth([body frame]) - 2 * RIM, NSHeight([body frame]) - 2 * RIM); }
- (CGFloat)headHeight
{
    CGFloat h = [_title length] ? 20 + 14 : 0;

    if ([_message length])
        h += ceil(NSHeight([_message boundingRectWithSize:NSMakeSize([self inner].width, 1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:textLook(12, PDInk(), NO)])) + 8;
    return h;
}
- (CGFloat)around { return EDGE + [self headHeight] + ([_buttons count] ? 18 + 30 : 0) + EDGE - 4; }
- (NSRect)card
{
    NSRect b = [self bounds];
    CGFloat w = [self inner].width + 2 * EDGE, h = [self around] + [self inner].height;

    if (_right)
        return NSMakeRect(NSMaxX(b) - w - 14, PD_TOOLBAR_H + 14, w, MAX([self around] + 60, MIN(h, NSHeight(b) - PD_TOOLBAR_H - 28)));
    return NSMakeRect(floor(NSMidX(b) - w / 2), MAX(8, floor(MIN(PD_TOOLBAR_H + 40, (NSHeight(b) - h) / 2))), w, h);
}
- (NSRect)bodyRect
{
    NSRect c = [self card];

    return NSMakeRect(NSMinX(c) + EDGE, NSMinY(c) + EDGE + [self headHeight], [self inner].width, NSHeight(c) - [self around]);
}
- (void)resizeWithOldSuperviewSize:(NSSize)old
{
    [super resizeWithOldSuperviewSize:old];
    [_clip setFrame:NSInsetRect([self bodyRect], -RIM, -RIM)];
    [body setFrameOrigin:NSMakePoint(0, MAX(MIN(0, NSHeight([_clip frame]) - NSHeight([body frame])), NSMinY([body frame])))];
}
- (void)fit:(CGFloat)height
{
    [body setFrameSize:NSMakeSize(NSWidth([body frame]), height + 2 * RIM)];
    [body setBoundsOrigin:NSMakePoint(-RIM, -RIM)];
    [body setFrameOrigin:NSZeroPoint];
    [_clip setFrame:NSInsetRect([self bodyRect], -RIM, -RIM)];
    [self setNeedsDisplay:YES];
}
- (NSRect)cross { return _right && ![_buttons count] ? NSMakeRect(NSMaxX([self card]) - EDGE - 18, NSMinY([self card]) + EDGE - 2, 20, 20) : NSZeroRect; }
- (NSView *)hitTest:(NSPoint)p          // rechts: neben der Karte geht der Klick an das, was darunter liegt
{
    NSPoint in = [self convertPoint:p fromView:[self superview]];

    return _right && !NSPointInRect(in, [self card]) ? nil : [super hitTest:p];
}
- (void)drawRect:(NSRect)dirty
{
    NSRect c = [self card];
    CGFloat x = NSMaxX(c) - EDGE, y = NSMinY(c) + EDGE;

    if (!_right) {
        [PDAlpha([NSColor blackColor], PDDark() ? .34 : .18) setFill];
        NSRectFillUsingOperation([self bounds], NSCompositeSourceOver);
    }
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [[[NSShadow alloc] init] autorelease];
    [shadow setShadowBlurRadius:26];
    [shadow setShadowOffset:NSMakeSize(0, -9)];
    [shadow setShadowColor:PDAlpha([NSColor blackColor], .32)];
    [shadow set];
    PDFillRounded(c, 20, PDColor(0xfaf9fc, 0x302e35));
    [NSGraphicsContext restoreGraphicsState];
    [PDAlpha([NSColor whiteColor], PDDark() ? .13 : .9) setStroke];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(c, .5, .5) xRadius:19.5 yRadius:19.5] stroke];
    if ([_title length]) {
        PVTextAt(_title, NSMakePoint(NSMinX(c) + EDGE, y), 14, PDInk(), YES);
        y += 24;
    }
    if ([_message length])
        [_message drawInRect:NSMakeRect(NSMinX(c) + EDGE, y, NSWidth(c) - 2 * EDGE, 400) withAttributes:textLook(12, PDColor(0x5f5b67, 0xb0acb8), NO)];
    if (NSWidth([self cross]) > 0) {
        PDFillRounded([self cross], 10, PDAlpha(PDColor(0x000000, 0xffffff), .1));
        PDDrawGlyph(@"x", NSInsetRect([self cross], 4, 4), PDInk());
    }
    CGFloat seen = NSHeight([self bodyRect]), all = [self inner].height;
    if (seen < all - 1) {               // so weit ist der Inhalt geschoben
        CGFloat l = MAX(24, seen * seen / all);

        PDFillRounded(NSMakeRect(NSMaxX(c) - 9, NSMinY([self bodyRect]) + (seen - l) * -NSMinY([body frame]) / (all - seen), 4, l), 2, PDAlpha(PDColor(0x000000, 0xffffff), .28));
    }
    [_rects removeAllObjects];
    for (NSInteger i = [_buttons count] - 1; i >= 0; i--) {
        CGFloat w = buttonWidth(_buttons[i]);
        BOOL last = i == (NSInteger)[_buttons count] - 1;
        NSRect r = NSMakeRect(x - w, NSMaxY(c) - EDGE - 28, w, 30);

        CLDrawButton(r, _buttons[i], last ? CLGlassProminent : CLGlassRegular, PDGlass() | (last && able && !able() ? CLDisabled : 0), nil);
        [_rects insertObject:[NSValue valueWithRect:r] atIndex:0];
        x = NSMinX(r) - 8;
    }
}
- (void)finish:(NSInteger)i
{
    BOOL (^d)(NSInteger) = [[done retain] autorelease];     // der Aufruf kann die Karte schon selbst schließen, dann wäre er mitten im Lauf frei

    [[self retain] autorelease];
    if (i == (NSInteger)[_buttons count] - 1 && able && !able()) {
        NSBeep();
        return;
    }
    if (d == nil || d(i))
        [self dismiss];
}
- (void)dismiss
{
    NSWindow *w = [self window];

    self.done = nil;
    [self removeFromSuperview];
    if ([_before isKindOfClass:[NSView class]] && [(NSView *)_before window] == w)
        [w makeFirstResponder:_before];
    else
        [w makeFirstResponder:[w contentView]];
}
- (void)cancelOperation:(id)sender
{
    NSUInteger i = [_buttons indexOfObject:NSLocalizedString(@"Cancel", @"")];

    [self finish:i == NSNotFound ? 0 : (NSInteger)i];
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    if (NSPointInRect(p, NSInsetRect([self cross], -4, -4))) {
        [self finish:0];
        return;
    }
    for (NSUInteger i = 0; i < [_rects count]; i++)
        if (NSPointInRect(p, [_rects[i] rectValue])) {
            [self finish:(NSInteger)i];
            return;
        }
}
- (void)keyDown:(NSEvent *)e
{
    unichar c = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex:0] : 0;

    if (c == 27)
        [self cancelOperation:nil];
    else if (c == '\r' || c == 3)
        [self finish:[_buttons count] - 1];
}
- (void)scrollWheel:(NSEvent *)e {}
@end

// ---- Beschneiden ----

@interface PVCrop () {
    NSRect _sel;                // Anteile
    int _grip, _ratio;          // Griff wie in CLPagesView: 0 verschieben, 1 bis 8 im Uhrzeigersinn von links oben, -1 nichts
    NSPoint _from;
    NSRect _was, _take, _stop, _shape;
}
@end
@implementation PVCrop
@synthesize area, real, done;

- (instancetype)initWithFrame:(NSRect)r
{
    if ((self = [super initWithFrame:r])) {
        _sel = NSMakeRect(0, 0, 1, 1);
        _grip = -1;
        [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    }
    return self;
}
- (void)dealloc
{
    [done release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)setArea:(NSRect)r
{
    area = r;
    [self setNeedsDisplay:YES];
}
- (NSRect)frameOf:(NSRect)part { return NSMakeRect(NSMinX(area) + NSMinX(part) * NSWidth(area), NSMinY(area) + NSMinY(part) * NSHeight(area), NSWidth(part) * NSWidth(area), NSHeight(part) * NSHeight(area)); }
static NSArray *shapes(void)
{
    return @[ NSLocalizedString(@"Free", @""), NSLocalizedString(@"Original", @""), @"1 : 1", @"4 : 3", @"3 : 2", @"16 : 9", @"3 : 4", @"2 : 3", @"9 : 16" ];
}
- (CGFloat)wanted                       // Breite durch Höhe, 0: frei
{
    static const CGFloat v[] = { 0, 0, 1, 4 / 3., 1.5, 16 / 9., .75, 2 / 3., 9 / 16. };

    return _ratio == 1 && real.height > 0 ? real.width / real.height : v[_ratio];
}
- (void)drawRect:(NSRect)dirty
{
    NSRect s = [self frameOf:_sel], a = NSIntersectionRect(area, [self bounds]), n = NSIntegralRect(s);
    NSString *size = [NSString stringWithFormat:@"%d × %d", (int)lrint(NSWidth(_sel) * real.width), (int)lrint(NSHeight(_sel) * real.height)];
    CGFloat w = PVTextWidth(size, 12, YES) + 18;

    [[NSColor colorWithCalibratedWhite:0 alpha:.52] setFill];
    NSRectFillUsingOperation(NSMakeRect(NSMinX(a), NSMinY(a), NSWidth(a), NSMinY(n) - NSMinY(a)), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(NSMinX(a), NSMaxY(n), NSWidth(a), NSMaxY(a) - NSMaxY(n)), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(NSMinX(a), NSMinY(n), NSMinX(n) - NSMinX(a), NSHeight(n)), NSCompositeSourceOver);
    NSRectFillUsingOperation(NSMakeRect(NSMaxX(n), NSMinY(n), NSMaxX(a) - NSMaxX(n), NSHeight(n)), NSCompositeSourceOver);
    [[NSColor colorWithCalibratedWhite:1 alpha:_grip >= 0 ? .5 : .22] setFill];
    for (int i = 1; i < 3; i++) {
        NSRectFillUsingOperation(NSMakeRect(floor(NSMinX(n) + NSWidth(n) * i / 3), NSMinY(n), 1, NSHeight(n)), NSCompositeSourceOver);
        NSRectFillUsingOperation(NSMakeRect(NSMinX(n), floor(NSMinY(n) + NSHeight(n) * i / 3), NSWidth(n), 1), NSCompositeSourceOver);
    }
    [[NSColor colorWithCalibratedWhite:0 alpha:.35] setStroke];
    [NSBezierPath strokeRect:NSInsetRect(n, -.5, -.5)];
    [[NSColor whiteColor] setStroke];
    [NSBezierPath strokeRect:NSInsetRect(n, .5, .5)];
    [[NSColor whiteColor] setFill];
    CGFloat l = MIN(20, MIN(NSWidth(n), NSHeight(n)) / 3);
    for (int i = 0; i < 4; i++) {                       // kräftige Ecken
        CGFloat x = i & 1 ? NSMaxX(n) - 3 : NSMinX(n), y = i & 2 ? NSMaxY(n) - 3 : NSMinY(n);

        NSRectFill(NSMakeRect(i & 1 ? NSMaxX(n) - l : NSMinX(n), y, l, 3));
        NSRectFill(NSMakeRect(x, i & 2 ? NSMaxY(n) - l : NSMinY(n), 3, l));
    }
    for (int i = 0; i < 2; i++) {
        NSRectFill(NSMakeRect(floor(NSMidX(n) - l / 2), i ? NSMaxY(n) - 3 : NSMinY(n), l, 3));
        NSRectFill(NSMakeRect(i ? NSMaxX(n) - 3 : NSMinX(n), floor(NSMidY(n) - l / 2), 3, l));
    }
    NSRect tag = NSMakeRect(floor(NSMidX(n) - w / 2), MAX(NSMinY([self bounds]) + 8, NSMinY(n) + 10), w, 22);
    PDFillRounded(tag, 11, [NSColor colorWithCalibratedWhite:0 alpha:.6]);
    PVTextAt(size, NSMakePoint(NSMinX(tag) + 9, NSMinY(tag) + 3), 12, [NSColor whiteColor], YES);

    // Leiste unten: Form, Abbrechen, Beschneiden
    NSString *shape = [NSString stringWithFormat:@"%@  ⌄", shapes()[_ratio]], *stop = NSLocalizedString(@"Cancel", @""), *take = NSLocalizedString(@"Crop", @"");
    CGFloat a1 = CLButtonWidth(shape, 30), a2 = CLButtonWidth(stop, 30), a3 = CLButtonWidth(take, 30), all = a1 + a2 + a3 + 32, x = floor(NSMidX([self bounds]) - all / 2), y = NSMaxY([self bounds]) - 60;
    NSRect bar = NSMakeRect(x, y, all, 46);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [[[NSShadow alloc] init] autorelease];
    [shadow setShadowBlurRadius:16];
    [shadow setShadowOffset:NSMakeSize(0, -4)];
    [shadow setShadowColor:PDAlpha([NSColor blackColor], .35)];
    [shadow set];
    PDFillRounded(bar, 23, PDColor(0xfaf9fc, 0x302e35));
    [NSGraphicsContext restoreGraphicsState];
    _shape = NSMakeRect(x + 8, y + 8, a1, 30);
    _stop = NSMakeRect(NSMaxX(_shape) + 8, y + 8, a2, 30);
    _take = NSMakeRect(NSMaxX(_stop) + 8, y + 8, a3, 30);
    CLDrawButton(_shape, shape, CLGlassRegular, PDGlass(), nil);
    CLDrawButton(_stop, stop, CLGlassRegular, PDGlass(), nil);
    CLDrawButton(_take, take, CLGlassProminent, PDGlass(), nil);
}
- (void)finish:(BOOL)take
{
    void (^d)(BOOL, NSRect) = [[done retain] autorelease];
    NSRect part = _sel;
    NSWindow *w = [self window];

    [[self retain] autorelease];
    [self removeFromSuperview];
    [w makeFirstResponder:[w contentView]];
    if (d)
        d(take && (NSWidth(part) < .9999 || NSHeight(part) < .9999), part);
}
- (void)shape:(NSMenuItem *)item
{
    _ratio = (int)[item tag];
    CGFloat want = [self wanted];
    if (want > 0 && real.height > 0) {                  // größter Ausschnitt dieser Form um die jetzige Mitte
        CGFloat k = want * real.height / real.width, w = 1, h = 1;

        k > 1 ? (h = 1 / k) : (w = k);
        _sel = NSMakeRect(MAX(0, MIN(1 - w, NSMidX(_sel) - w / 2)), MAX(0, MIN(1 - h, NSMidY(_sel) - h / 2)), w, h);
    }
    [self setNeedsDisplay:YES];
}
- (int)gripAt:(NSPoint)p
{
    NSRect s = [self frameOf:_sel];
    CGFloat near = 12;
    BOOL l = fabs(p.x - NSMinX(s)) < near, r = fabs(p.x - NSMaxX(s)) < near, t = fabs(p.y - NSMinY(s)) < near, b = fabs(p.y - NSMaxY(s)) < near;

    if (!NSPointInRect(p, NSInsetRect(s, -near, -near)))
        return -1;
    if (l && t) return 1;
    if (r && t) return 3;
    if (r && b) return 5;
    if (l && b) return 7;
    return t ? 2 : r ? 4 : b ? 6 : l ? 8 : 0;
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    [[self window] makeFirstResponder:self];
    _grip = -1;
    if (NSPointInRect(p, _take) || NSPointInRect(p, _stop)) {
        [self finish:NSPointInRect(p, _take)];
        return;
    }
    if (NSPointInRect(p, _shape)) {
        NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];

        for (NSUInteger i = 0; i < [shapes() count]; i++) {
            NSMenuItem *it = [m addItemWithTitle:shapes()[i] action:@selector(shape:) keyEquivalent:@""];

            [it setTarget:self];
            [it setTag:(NSInteger)i];
            [it setState:(int)i == _ratio];
        }
        [NSMenu popUpContextMenu:m withEvent:e forView:self];
        return;
    }
    if ((_grip = [self gripAt:p]) < 0 && NSPointInRect(p, area)) {          // daneben: neuer Ausschnitt ab hier
        _sel = NSMakeRect((p.x - NSMinX(area)) / NSWidth(area), (p.y - NSMinY(area)) / NSHeight(area), 0, 0);
        _grip = 5;
    }
    _from = p;
    _was = _sel;
    [self setNeedsDisplay:YES];
}
- (void)mouseDragged:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    CGFloat dx = (p.x - _from.x) / NSWidth(area), dy = (p.y - _from.y) / NSHeight(area), least = 8 / MAX(NSWidth(area), 1), low = 8 / MAX(NSHeight(area), 1);
    CGFloat x0 = NSMinX(_was), y0 = NSMinY(_was), x1 = NSMaxX(_was), y1 = NSMaxY(_was), want = [self wanted], k = want > 0 && real.height > 0 ? want * real.height / real.width : 0;

    if (_grip < 0)
        return;
    if (_grip == 0) {
        _sel.origin = NSMakePoint(MAX(0, MIN(1 - NSWidth(_was), x0 + dx)), MAX(0, MIN(1 - NSHeight(_was), y0 + dy)));
        [self setNeedsDisplay:YES];
        return;
    }
    if (_grip == 1 || _grip == 8 || _grip == 7) x0 = MAX(0, MIN(x0 + dx, x1 - least));
    if (_grip >= 3 && _grip <= 5) x1 = MIN(1, MAX(x1 + dx, x0 + least));
    if (_grip <= 3) y0 = MAX(0, MIN(y0 + dy, y1 - low));
    if (_grip >= 5 && _grip <= 7) y1 = MIN(1, MAX(y1 + dy, y0 + low));
    if (k > 0) {                                        // Form halten; was über den Rand ginge, begrenzt beides
        CGFloat w = x1 - x0, h = y1 - y0;

        if (_grip == 2 || _grip == 6) {
            w = MIN(h * k, 1);
            h = w / k;
        } else {
            h = w / k;
            CGFloat room = _grip <= 3 ? y1 : _grip == 4 || _grip == 8 ? 1 : 1 - y0;
            if (h > room)
                h = room, w = h * k;
        }
        if (_grip == 1 || _grip == 7 || _grip == 8) x0 = x1 - w; else if (_grip == 2 || _grip == 6) x0 = MAX(0, MIN(1 - w, (x0 + x1 - w) / 2));
        if (_grip <= 3) y0 = y1 - h; else if (_grip == 4 || _grip == 8) y0 = MAX(0, MIN(1 - h, (y0 + y1 - h) / 2));
        x1 = x0 + w;
        y1 = y0 + h;
    }
    _sel = NSMakeRect(x0, y0, x1 - x0, y1 - y0);
    [self setNeedsDisplay:YES];
}
- (void)mouseUp:(NSEvent *)e
{
    if (NSWidth(_sel) * NSWidth(area) < 8 || NSHeight(_sel) * NSHeight(area) < 8)       // nur geklickt
        _sel = NSMakeRect(0, 0, 1, 1);
    _grip = -1;
    [self setNeedsDisplay:YES];
}
- (void)scrollWheel:(NSEvent *)e {}
- (void)keyDown:(NSEvent *)e
{
    unichar c = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex:0] : 0;
    CGFloat step = [e modifierFlags] & NSShiftKeyMask ? 10 : 1, x = real.width > 0 ? step / real.width : 0, y = real.height > 0 ? step / real.height : 0;

    switch (c) {
    case 27: [self finish:NO]; return;
    case '\r': case 3: [self finish:YES]; return;
    case NSLeftArrowFunctionKey: _sel.origin.x = MAX(0, NSMinX(_sel) - x); break;
    case NSRightArrowFunctionKey: _sel.origin.x = MIN(1 - NSWidth(_sel), NSMinX(_sel) + x); break;
    case NSUpArrowFunctionKey: _sel.origin.y = MAX(0, NSMinY(_sel) - y); break;
    case NSDownArrowFunctionKey: _sel.origin.y = MIN(1 - NSHeight(_sel), NSMinY(_sel) + y); break;
    default: return;
    }
    [self setNeedsDisplay:YES];
}
@end
