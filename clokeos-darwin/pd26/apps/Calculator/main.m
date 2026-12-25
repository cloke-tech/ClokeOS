/*
 * main.m - Calculator: the basic four-function calculator, laid out as macOS's dark keypad.
 *
 * Copyright (c) 2026 The PureDarwin Project
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#import <AppKit/AppKit.h>
#include <math.h>

#import "CLGlass.h"

#define TITLE_H 34
#define DISPLAY_H 78
#define KEY_H 54
#define GAP 9
#define EDGE 14
#define CALC_W (2 * EDGE + 4 * KEY_H + 3 * GAP)
#define MAX_DIGITS 9

static NSColor *rgb(int r, int g, int b)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
}

static NSFont *font(NSString *name, CGFloat size)
{
    return [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
}

// the keypad row by row, kind is what colours the key
typedef enum { KeyDigit, KeyFunction, KeyOperator } KeyKind;

static const struct { NSString *label; KeyKind kind; int span; } keys[] = {
    { @"AC", KeyFunction, 1 }, { @"±", KeyFunction, 1 }, { @"%", KeyFunction, 1 }, { @"÷", KeyOperator, 1 },
    { @"7", KeyDigit, 1 }, { @"8", KeyDigit, 1 }, { @"9", KeyDigit, 1 }, { @"×", KeyOperator, 1 },
    { @"4", KeyDigit, 1 }, { @"5", KeyDigit, 1 }, { @"6", KeyDigit, 1 }, { @"−", KeyOperator, 1 },
    { @"1", KeyDigit, 1 }, { @"2", KeyDigit, 1 }, { @"3", KeyDigit, 1 }, { @"+", KeyOperator, 1 },
    { @"0", KeyDigit, 2 }, { @".", KeyDigit, 1 }, { @"=", KeyOperator, 1 },
};
#define KEY_COUNT (sizeof(keys) / sizeof(keys[0]))

@interface CalculatorView : NSView {
    NSString *_current;
    double _accumulator;
    BOOL _haveAccumulator;
    NSString *_operator;
    BOOL _fresh;
    NSInteger _pressed;
}
- (void)press:(NSString *)key;
- (NSString *)displayValue;
- (void)setDisplayValue:(NSString *)value;
@end

@implementation CalculatorView

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _current = @"0";
    _fresh = YES;
    _pressed = -1;
    return self;
}

- (void)dealloc
{
    [_current release];
    [_operator release];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (NSRect)rectOfKey:(NSUInteger)index
{
    CGFloat w = KEY_H, top = TITLE_H + DISPLAY_H + GAP;
    NSUInteger column = 0, row = 0;

    for (NSUInteger i = 0; i < index; i++) {
        column += keys[i].span;
        if (column >= 4)
            column = 0, row++;
    }
    return NSMakeRect(EDGE + column * (w + GAP), top + row * (KEY_H + GAP),
                      ceil(keys[index].span * w + (keys[index].span - 1) * GAP), KEY_H);
}

// gerechnet wird mit Punkt, gezeigt mit dem Zeichen der Region
static NSString *comma(void)
{
    static NSString *mark;

    if (mark == nil)
        mark = [([[NSLocale currentLocale] objectForKey:NSLocaleDecimalSeparator] ?: @".") copy];
    return mark;
}

- (NSString *)labelOfKey:(NSUInteger)index
{
    if ([keys[index].label isEqualToString:@"."])
        return comma();
    // AC clears everything until something is typed, then it only clears the entry
    if (index == 0)
        return [_current isEqualToString:@"0"] && _fresh ? @"AC" : @"C";
    return keys[index].label;
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSColor *ink = [NSColor colorWithCalibratedWhite:1 alpha:.96];
    NSDictionary *digit = @{ NSFontAttributeName: CLFont(23, 400), NSForegroundColorAttributeName: ink };
    NSDictionary *function = @{ NSFontAttributeName: CLFont(19, 500), NSForegroundColorAttributeName: ink };
    NSDictionary *op = @{ NSFontAttributeName: CLFont(27, 400), NSForegroundColorAttributeName: ink };
    NSDictionary *opOn = @{ NSFontAttributeName: CLFont(27, 500), NSForegroundColorAttributeName: CLAccent() };
    CGFloat size = [_current length] > 7 ? MAX(28, 52 - ([_current length] - 7) * 6) : 52;
    NSDictionary *display = @{ NSFontAttributeName: font(@"Inter-Light", size), NSForegroundColorAttributeName: ink };
    NSString *shown = [self displayValue];
    NSSize ds = [shown sizeWithAttributes:display];

    [rgb(0x1d, 0x1b, 0x22) setFill];
    NSRectFill(b);
    [shown drawAtPoint:NSMakePoint(CALC_W - EDGE - 6 - ds.width, TITLE_H + DISPLAY_H - 2 - ds.height) withAttributes:display];

    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        NSRect r = [self rectOfKey:i];
        NSString *label = [self labelOfKey:i];
        KeyKind kind = keys[i].kind;
        BOOL on = kind == KeyOperator && _fresh && [_operator isEqualToString:label];
        NSDictionary *attrs = kind == KeyOperator ? (on ? opOn : op) : kind == KeyFunction ? function : digit;
        unsigned state = CLDark | CLFlat | ((NSInteger)i == _pressed ? CLPressed : 0);
        NSSize ls = [label sizeWithAttributes:attrs];

        // Rechenzeichen in der Akzentfarbe, das gewählte umgekehrt; die obere Reihe etwas heller als die Ziffern
        if (on)
            CLDrawGlass(r, -1, CLGlassProminent, [NSColor whiteColor], state, nil);
        else
            CLDrawGlass(r, -1, kind == KeyOperator ? CLGlassProminent : CLGlassRegular, nil,
                        state | (kind == KeyFunction ? CLHover : 0), nil);
        // the wide zero keeps its label at the left like the others in its column
        [label drawAtPoint:NSMakePoint(keys[i].span > 1 ? NSMinX(r) + KEY_H / 2 - floor(ls.width / 2) : floor(NSMidX(r) - ls.width / 2),
                                       floor(NSMidY(r) - ls.height / 2)) withAttributes:attrs];
    }
}

- (NSString *)format:(double)value
{
    NSString *text;

    if (!isfinite(value))
        return NSLocalizedString(@"Error", @"");
    text = [NSString stringWithFormat:@"%.*g", MAX_DIGITS, value];
    if ([text length] > MAX_DIGITS)
        text = [NSString stringWithFormat:@"%.3e", value];
    return text;
}

- (void)setCurrent:(NSString *)value
{
    [_current release];
    _current = [value copy];
}

- (void)apply
{
    double a = _accumulator, b = [_current doubleValue], r;

    if (_operator == nil || !_haveAccumulator)
        return;
    if ([_operator isEqualToString:@"÷"])
        r = a / b;
    else if ([_operator isEqualToString:@"×"])
        r = a * b;
    else if ([_operator isEqualToString:@"−"])
        r = a - b;
    else
        r = a + b;
    [self setCurrent:[self format:r]];
}

- (void)press:(NSString *)key
{
    if ([key isEqualToString:comma()])
        key = @".";
    unichar c = [key length] == 1 ? [key characterAtIndex:0] : 0;

    if (c >= '0' && c <= '9') {
        if (_fresh || [_current isEqualToString:@"0"])
            [self setCurrent:key];
        else if ([[_current stringByReplacingOccurrencesOfString:@"-" withString:@""] length] < MAX_DIGITS)
            [self setCurrent:[_current stringByAppendingString:key]];
        _fresh = NO;
    } else if ([key isEqualToString:@"."]) {
        if (_fresh)
            [self setCurrent:@"0"], _fresh = NO;
        if ([_current rangeOfString:@"."].location == NSNotFound)
            [self setCurrent:[_current stringByAppendingString:@"."]];
    } else if ([key isEqualToString:@"AC"]) {
        [self setCurrent:@"0"];
        _haveAccumulator = NO;
        [_operator release];
        _operator = nil;
        _fresh = YES;
    } else if ([key isEqualToString:@"C"]) {
        [self setCurrent:@"0"];
        _fresh = YES;
    } else if ([key isEqualToString:@"±"]) {
        if ([_current hasPrefix:@"-"])
            [self setCurrent:[_current substringFromIndex:1]];
        else if (![_current isEqualToString:@"0"])
            [self setCurrent:[@"-" stringByAppendingString:_current]];
    } else if ([key isEqualToString:@"%"]) {
        [self setCurrent:[self format:[_current doubleValue] / 100]];
    } else if ([@[ @"÷", @"×", @"−", @"+" ] containsObject:key]) {
        if (!_fresh)
            [self apply];
        _accumulator = [_current doubleValue];
        _haveAccumulator = YES;
        [_operator release];
        _operator = [key copy];
        _fresh = YES;
    } else if ([key isEqualToString:@"="]) {
        [self apply];
        _haveAccumulator = NO;
        [_operator release];
        _operator = nil;
        _fresh = YES;
    }
    [self setNeedsDisplay:YES];
}

- (NSString *)displayValue
{
    return [_current stringByReplacingOccurrencesOfString:@"." withString:comma()];
}

- (void)setDisplayValue:(NSString *)value
{
    // "1.234,56" und "1,234.56": das letzte der beiden Zeichen trennt die Nachkommastellen; eines allein gilt wie in der Region
    NSRange dot = [value rangeOfString:@"." options:NSBackwardsSearch], sign = [value rangeOfString:@"," options:NSBackwardsSearch];
    BOOL byComma = sign.location != NSNotFound && (dot.location == NSNotFound ? [comma() isEqualToString:@","] : sign.location > dot.location);

    value = [value stringByReplacingOccurrencesOfString:byComma ? @"." : @"," withString:@""];
    if (byComma)
        value = [value stringByReplacingOccurrencesOfString:@"," withString:@"."];
    double v = [value doubleValue];

    if ([[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0)
        return;
    [self setCurrent:[self format:v]];
    _fresh = NO;
    [self setNeedsDisplay:YES];
}

- (NSInteger)keyAtPoint:(NSPoint)p
{
    for (NSUInteger i = 0; i < KEY_COUNT; i++) {
        if (NSPointInRect(p, [self rectOfKey:i]))
            return (NSInteger)i;
    }
    return -1;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    // the display and the title strip move the window, the title bar is see-through
    if (p.y < TITLE_H + DISPLAY_H) {
        [[self window] performWindowDragWithEvent:event];
        return;
    }
    _pressed = [self keyAtPoint:p];
    [self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event
{
    NSInteger key = [self keyAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];

    if (key >= 0 && key == _pressed)
        [self press:[self labelOfKey:key]];
    _pressed = -1;
    [self setNeedsDisplay:YES];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *chars = [event characters];
    NSDictionary *map = @{ @"/": @"÷", @"*": @"×", @"x": @"×", @"-": @"−", @"+": @"+", @"=": @"=", @"\r": @"=",
                           @"%": @"%", @".": @".", @",": @"." };
    unichar c = [chars length] ? [chars characterAtIndex:0] : 0;

    if (c >= '0' && c <= '9')
        [self press:chars];
    else if (c == 27)
        [self press:[_current isEqualToString:@"0"] && _fresh ? @"AC" : @"C"];
    else if (c == 127 || c == 8)
        [self press:@"C"];
    else if (map[chars] != nil)
        [self press:map[chars]];
    else
        [super keyDown:event];
}

@end

@interface CalculatorController : NSObject {
    NSWindow *_window;
    CalculatorView *_view;
}
@end

@implementation CalculatorController

// the app quits with its last window, which macOS asks the delegate for
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

static NSMenuItem *addItem(NSMenu *menu, NSString *title, SEL action, NSString *key)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];

    [menu addItem:item];
    [item release];
    return item;
}

static NSMenu *addMenu(NSMenu *mainMenu, NSString *title)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];

    [addItem(mainMenu, title, NULL, @"") setSubmenu:menu];
    [menu release];
    return menu;
}

- (void)buildMenu
{
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenu *app = addMenu(mainMenu, NSLocalizedString(@"Calculator", @""));
    NSMenu *edit = addMenu(mainMenu, NSLocalizedString(@"Edit", @""));
    NSMenu *view = addMenu(mainMenu, NSLocalizedString(@"View", @""));
    NSMenu *window = addMenu(mainMenu, NSLocalizedString(@"Window", @""));
    NSMenu *help = addMenu(mainMenu, NSLocalizedString(@"Help", @""));

    [addItem(app, NSLocalizedString(@"About Calculator", @""), NULL, @"") setEnabled:NO];
    [app addItem:[NSMenuItem separatorItem]];
    addItem(app, NSLocalizedString(@"Quit Calculator", @""), @selector(terminate:), @"q");
    [addItem(edit, NSLocalizedString(@"Copy", @""), @selector(copy:), @"c") setTarget:self];
    [addItem(edit, NSLocalizedString(@"Paste", @""), @selector(paste:), @"v") setTarget:self];
    [addItem(edit, NSLocalizedString(@"All Clear", @""), @selector(allClear:), @"") setTarget:self];
    [addItem(view, NSLocalizedString(@"Basic", @""), NULL, @"1") setState:NSOnState];
    addItem(window, NSLocalizedString(@"Minimize", @""), @selector(performMiniaturize:), @"m");
    [addItem(help, NSLocalizedString(@"Calculator Help", @""), NULL, @"") setEnabled:NO];
    [NSApp setMainMenu:mainMenu];
    [mainMenu release];
}

- (void)copy:(id)sender
{
    NSPasteboard *pb = [NSPasteboard generalPasteboard];

    [pb declareTypes:@[ NSStringPboardType ] owner:nil];
    [pb setString:[_view displayValue] forType:NSStringPboardType];
}

- (void)paste:(id)sender
{
    NSString *text = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];

    if (text != nil)
        [_view setDisplayValue:text];
}

- (void)allClear:(id)sender
{
    [_view press:@"AC"];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
    NSRect screen = [[NSScreen mainScreen] visibleFrame];
    CGFloat h = TITLE_H + DISPLAY_H + GAP + 5 * KEY_H + 4 * GAP + EDGE;
    NSRect frame = NSMakeRect(NSMaxX(screen) - CALC_W - 120, NSMaxY(screen) - h - 64, CALC_W, h);

    [self buildMenu];
    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask |
                                                    NSFullSizeContentViewWindowMask
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    [_window setTitle:@"Calculator"];
    [_window setTitlebarAppearsTransparent:YES];
    [_window setTitleVisibility:NSWindowTitleHidden];
    [_window setBackgroundColor:rgb(0x1d, 0x1b, 0x22)];
    [_window setDelegate:self];
    _view = [[CalculatorView alloc] initWithFrame:NSMakeRect(0, 0, CALC_W, h)];
    [_window setContentView:_view];
    [_window makeFirstResponder:_view];
    [_window makeKeyAndOrderFront:nil];
}

- (void)windowWillClose:(NSNotification *)note
{
    [NSApp terminate:self];
}

@end

int main(int argc, const char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];
    CalculatorController *controller = [[CalculatorController alloc] init];

    [app setDelegate:controller];
    [app run];
    [controller release];
    [pool release];
    return 0;
}
