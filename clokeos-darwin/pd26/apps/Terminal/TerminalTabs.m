/*
 * TerminalTabs.m - a Terminal window's content: the tab bar and one terminal per tab.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import "TerminalTabs.h"

#import "CLGlass.h"

// the tab bar, shown only while a window has more than one tab
#define TOP_H TERMINAL_TOP_H
#define BAR_H 34
#define CLOSE_X 9
#define CLOSE_W 14
// Rand um das Terminal: die runden Fensterecken dürfen keine Zeichen abschneiden
#define PAD_X 10
#define PAD_B 8

NSColor *TerminalPaper(void)
{
    return [NSColor colorWithCalibratedRed:0x1d / 255.0 green:0x1f / 255.0 blue:0x21 / 255.0 alpha:1];
}

static NSColor *white(CGFloat alpha)
{
    return [NSColor colorWithCalibratedWhite:1 alpha:alpha];
}

static NSFont *tabFont(void)
{
    NSFont *f = [NSFont fontWithName:@"Inter-Regular" size:12];

    return f != nil ? f : [NSFont systemFontOfSize:12];
}

@implementation TerminalTabs

- (instancetype)initWithOwner:(id<TerminalTabsOwner>)owner
{
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 100, 100)]) == nil)
        return nil;
    _owner = owner;
    _terms = [[NSMutableArray alloc] init];
    _hoverClose = -1;
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    return self;
}

- (void)dealloc
{
    for (TerminalView *t in _terms)
        [t setDelegate:nil];
    [_terms release];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (CGFloat)barHeight
{
    return TOP_H + ([_terms count] > 1 ? BAR_H : 0);
}

- (TerminalView *)currentTerm
{
    return _current < [_terms count] ? _terms[_current] : nil;
}

// 80 by 24 like the first window Terminal opens, plus the bar when there is one
- (NSSize)preferredContentSize
{
    TerminalView *t = [self currentTerm];
    NSSize s = t != nil ? [t sizeForRows:24 cols:80] : NSMakeSize(640, 400);

    return NSMakeSize(s.width + 2 * PAD_X, s.height + [self barHeight] + PAD_B);
}

- (void)layoutTerms
{
    NSRect b = [self bounds];
    CGFloat bar = [self barHeight];

    [[self currentTerm] setFrame:NSMakeRect(PAD_X, bar, MAX(0, NSWidth(b) - 2 * PAD_X), MAX(0, NSHeight(b) - bar - PAD_B))];
    [self setNeedsDisplay:YES];
}

- (void)resizeSubviewsWithOldSize:(NSSize)old
{
    [self layoutTerms];
}

- (void)updateTitle
{
    NSString *title = [[self currentTerm] title];

    [[self window] setTitle:[title length] > 0 ? title : @"Terminal"];
    [self setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([self bounds]), TOP_H)];
}

- (void)selectTab:(NSUInteger)i
{
    TerminalView *old = [self currentTerm];

    if (i >= [_terms count])
        return;
    if (old != nil && old != _terms[i])
        [old removeFromSuperview];
    _current = i;
    if ([[self currentTerm] superview] != self)
        [self addSubview:[self currentTerm]];
    [self layoutTerms];
    [[self window] makeFirstResponder:[self currentTerm]];
    [self updateTitle];
}

// first responder and title wait for the window the tabs land in
- (void)viewDidMoveToWindow
{
    if ([self window] != nil && [_terms count] > 0)
        [self selectTab:_current];
}

- (BOOL)addTab
{
    TerminalView *t = [[[TerminalView alloc] initWithRows:24 cols:80] autorelease];

    [t setDelegate:self];
    if (![t startShell])
        return NO;
    [_terms addObject:t];
    [self selectTab:[_terms count] - 1];
    return YES;
}

- (void)removeTerm:(TerminalView *)t
{
    NSUInteger i = [_terms indexOfObject:t];

    if (i == NSNotFound)
        return;
    [[t retain] autorelease];
    [t setDelegate:nil];
    [t removeFromSuperview];
    [_terms removeObjectAtIndex:i];
    if ([_terms count] == 0) {
        [_owner terminalTabsDidClose:self];
        return;
    }
    // the tab to the left takes over, as in the demo
    _current = i > 0 ? i - 1 : 0;
    [self selectTab:_current];
}

- (NSRect)tabRect:(NSUInteger)i
{
    CGFloat w = (NSWidth([self bounds]) - 2 * PAD_X) / MAX(1, [_terms count]);

    return NSMakeRect(PAD_X + floor(i * w) + 2, TOP_H, floor((i + 1) * w) - floor(i * w) - 4, BAR_H - 6);
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSUInteger n = [_terms count], i;
    NSString *name = [[self window] title] ?: @"Terminal";
    NSDictionary *head = @{ NSFontAttributeName: CLFont(13, 600), NSForegroundColorAttributeName: white([[self window] isKeyWindow] ? .82 : .45) };

    [TerminalPaper() setFill];
    NSRectFill(dirty);
    if (NSMinY(dirty) >= [self barHeight])
        return;
    // der Titel steht mittig zwischen Ampel und Rand
    while ([name length] > 1 && [name sizeWithAttributes:head].width > NSWidth(b) - 200)
        name = [@"…" stringByAppendingString:[name substringFromIndex:2]];
    NSSize hs = [name sizeWithAttributes:head];
    [name drawAtPoint:NSMakePoint(floor(NSMidX(b) - hs.width / 2), floor((TOP_H - hs.height) / 2)) withAttributes:head];
    if (n < 2)
        return;
    for (i = 0; i < n; i++) {
        NSRect r = [self tabRect:i];
        BOOL active = i == _current;
        NSString *title = [_terms[i] title] ?: @"Terminal";
        NSDictionary *a = @{ NSFontAttributeName: tabFont(), NSForegroundColorAttributeName: white(active ? .95 : .60) };
        NSSize s;

        if (active)
            CLDrawGlass(r, -1, CLGlassRegular, nil, CLDark | CLFlat, nil);
        else {
            [white((NSInteger)i == _hoverClose ? .10 : .05) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2] fill];
        }
        // long titles keep their end, where the directory is
        while ([title length] > 1 && [title sizeWithAttributes:a].width > NSWidth(r) - 2 * (CLOSE_X + CLOSE_W)) {
            title = [@"…" stringByAppendingString:[title substringFromIndex:2]];
        }
        s = [title sizeWithAttributes:a];
        [title drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(NSMidY(r) - s.height / 2)) withAttributes:a];
        if ((NSInteger)i == _hoverClose) {
            NSBezierPath *x = [NSBezierPath bezierPath];
            NSPoint c = NSMakePoint(NSMinX(r) + CLOSE_X + CLOSE_W / 2, NSMidY(r));

            [x moveToPoint:NSMakePoint(c.x - 3.5, c.y - 3.5)];
            [x lineToPoint:NSMakePoint(c.x + 3.5, c.y + 3.5)];
            [x moveToPoint:NSMakePoint(c.x + 3.5, c.y - 3.5)];
            [x lineToPoint:NSMakePoint(c.x - 3.5, c.y + 3.5)];
            [x setLineWidth:1.5];
            [x setLineCapStyle:NSRoundLineCapStyle];
            [white(.75) setStroke];
            [x stroke];
        }
    }
}

- (NSInteger)tabAtPoint:(NSPoint)p
{
    NSUInteger n = [_terms count];

    if (n < 2 || p.y < TOP_H || p.y >= TOP_H + BAR_H)
        return -1;
    for (NSUInteger i = 0; i < n; i++) {
        if (NSPointInRect(p, NSInsetRect([self tabRect:i], -2, 0)))
            return i;
    }
    return -1;
}

- (void)mouseMoved:(NSEvent *)event
{
    NSInteger i = [self tabAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];

    if (i != _hoverClose) {
        _hoverClose = i;
        [self setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([self bounds]), [self barHeight])];
    }
}

- (void)mouseExited:(NSEvent *)event
{
    _hoverClose = -1;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    NSInteger i = [self tabAtPoint:p];
    CGFloat x;

    if (i < 0) {
        // das Band mit Ampel und Titel bewegt das Fenster
        if (p.y < TOP_H)
            [[self window] performWindowDragWithEvent:event];
        return;
    }
    x = p.x - NSMinX([self tabRect:i]);
    if (x >= CLOSE_X - 2 && x < CLOSE_X + CLOSE_W + 2) {
        TerminalView *t = _terms[i];

        [t hangUp];
        [self removeTerm:t];
        return;
    }
    [self selectTab:i];
}

- (void)terminalViewDidExit:(TerminalView *)view
{
    [self removeTerm:view];
}

- (void)terminalViewTitleChanged:(TerminalView *)view
{
    if (view == [self currentTerm])
        [self updateTitle];
    [self setNeedsDisplayInRect:NSMakeRect(0, 0, NSWidth([self bounds]), [self barHeight])];
}

- (void)terminalView:(TerminalView *)view wantsSize:(NSSize)size
{
    [[self window] setContentSize:NSMakeSize(size.width + 2 * PAD_X, size.height + [self barHeight] + PAD_B)];
}

// a new tab opens at the window's current size, so the first one appearing takes room from the terminal
- (IBAction)newTab:(id)sender
{
    [self addTab];
    [self layoutTerms];
}

- (IBAction)closeTab:(id)sender
{
    TerminalView *t = [self currentTerm];

    [t hangUp];
    [self removeTerm:t];
}

- (IBAction)closeWindow:(id)sender
{
    for (TerminalView *t in [[_terms copy] autorelease])
        [t hangUp];
    [_owner terminalTabsDidClose:self];
}

- (IBAction)newWindow:(id)sender
{
    [_owner newWindow:sender];
}

- (IBAction)selectNextTab:(id)sender
{
    if ([_terms count] > 1)
        [self selectTab:(_current + 1) % [_terms count]];
}

- (IBAction)selectPreviousTab:(id)sender
{
    if ([_terms count] > 1)
        [self selectTab:(_current + [_terms count] - 1) % [_terms count]];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if ([item action] == @selector(selectNextTab:) || [item action] == @selector(selectPreviousTab:))
        return [_terms count] > 1;
    return YES;
}

@end
