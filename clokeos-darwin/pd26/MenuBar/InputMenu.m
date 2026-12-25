// InputMenu.m - ClokeOS: die benutzten Tastaturen zum Umschalten, darunter der Weg in die Einstellungen (siehe InputMenu.h)

#import "InputMenu.h"
#import "CLGlass.h"
#import "CLRegion.h"
#import "CLSymbols.h"
#import "PDWiFiUI.h"
#import "MenuBarView.h"

#define Inset 5
#define GlassR 14
#define RowH 26
#define SepH 11

@interface NSWindow (PDBlur)
- (void)_setBackgroundBlurInset:(CGFloat)inset radius:(CGFloat)radius;
@end

@interface InputMenuView : NSView {
@public
    NSArray *_layouts, *_names;
    NSString *_current;
    NSInteger _hover;       // Zeile, die letzte ist "Tastatureinstellungen …"
}
@end

@interface InputMenu () {
    NSPanel *_panel;
    InputMenuView *_view;
}
- (void)close;
@end

static BOOL dark(void)
{
    return [CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication)) isEqual:@"Dark"];
}

static NSDictionary *look(CGFloat size, BOOL bold, NSColor *color)
{
    return @{ NSFontAttributeName: [NSFont fontWithName:bold ? @"Inter-SemiBold" : @"Inter-Regular" size:size] ?: [NSFont systemFontOfSize:size],
              NSForegroundColorAttributeName: color };
}

@implementation InputMenuView

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (NSRect)rowRect:(NSInteger)i
{
    return NSMakeRect(Inset, Inset + i * RowH + (i == (NSInteger)[_layouts count] ? SepH : 0), NSWidth([self bounds]) - 2 * Inset, RowH);
}

- (NSInteger)rowAt:(NSPoint)p
{
    for (NSInteger i = 0; i <= (NSInteger)[_layouts count]; i++)
        if (NSPointInRect(p, [self rowRect:i]))
            return i;
    return -1;
}

- (void)drawRect:(NSRect)dirty
{
    NSColor *ink = dark() ? [NSColor colorWithCalibratedWhite:.96 alpha:1] : [NSColor colorWithCalibratedWhite:.1 alpha:1];
    NSInteger count = [_layouts count];

    CLDrawPanel([self bounds], GlassR, nil, dark() ? .62 : .60, dark() ? CLDark : 0);
    for (NSInteger i = 0; i <= count; i++) {
        NSRect r = [self rowRect:i];
        BOOL hot = i == _hover;
        NSColor *fg = hot ? [NSColor whiteColor] : ink;

        if (hot) {
            [PDSystemAccent() setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:GlassR - Inset yRadius:GlassR - Inset] fill];
        }
        if (i == count) {
            [[ink colorWithAlphaComponent:.13] setFill];
            [[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(r) + 3, NSMinY(r) - SepH / 2 - 1, NSWidth(r) - 6, 1)] fill];
            [NSLocalizedString(@"Keyboard Settings…", @"") drawAtPoint:NSMakePoint(NSMinX(r) + 8, NSMidY(r) - 8) withAttributes:look(13, NO, fg)];
            break;
        }
        if ([_layouts[i] isEqualToString:_current])
            CLDrawSymbol(@"check", NSMakeRect(NSMinX(r) + 6, NSMidY(r) - 6, 12, 12), fg, CLSymbolLine, 2.6);
        CLDrawKeyboardMark(CLKeyboardMark(_layouts[i]), NSMakeRect(NSMinX(r) + 25, NSMidY(r) - 7, 22, 14), fg);
        [_names[i] drawAtPoint:NSMakePoint(NSMinX(r) + 56, NSMidY(r) - 8) withAttributes:look(13, NO, fg)];
    }
}

- (void)mouseMoved:(NSEvent *)event
{
    NSInteger now = [self rowAt:[self convertPoint:[event locationInWindow] fromView:nil]];

    if (now == _hover)
        return;
    _hover = now;
    [self setNeedsDisplay:YES];
}

- (void)choose:(NSInteger)i
{
    if (i < 0)
        return;
    [[InputMenu shared] close];
    if (i < (NSInteger)[_layouts count]) {
        CLKeyboardSet(_layouts, _layouts[i]);
        return;
    }
    CFPreferencesSetAppValue(CFSTR("OpenPane"), CFSTR("keyboard"), CFSTR("org.puredarwin.Settings"));
    CFPreferencesAppSynchronize(CFSTR("org.puredarwin.Settings"));
    [[NSWorkspace sharedWorkspace] launchApplication:@"/Applications/Settings.app"];
}

- (void)mouseDown:(NSEvent *)event
{
    [self choose:[self rowAt:[self convertPoint:[event locationInWindow] fromView:nil]]];
}

- (void)keyDown:(NSEvent *)event
{
    unichar c = [[event characters] length] ? [[event characters] characterAtIndex:0] : 0;
    NSInteger rows = [_layouts count] + 1;

    if (c == 27)
        [[InputMenu shared] close];
    else if (c == '\r' || c == 3)
        [self choose:_hover];
    else if (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey) {
        _hover = _hover < 0 ? (c == NSUpArrowFunctionKey ? rows - 1 : 0) : (_hover + (c == NSUpArrowFunctionKey ? rows - 1 : 1)) % rows;
        [self setNeedsDisplay:YES];
    }
}

@end

@implementation InputMenu

+ (InputMenu *)shared
{
    static InputMenu *shared;

    if (shared == nil)
        shared = [[InputMenu alloc] init];
    return shared;
}

- (BOOL)isOpen { return [_panel isVisible]; }

- (void)toggleAtX:(CGFloat)x
{
    NSRect screen = [[NSScreen mainScreen] frame];
    NSMutableArray *names = [NSMutableArray array];
    CGFloat w = 0, h;

    if ([self isOpen]) {
        [self close];
        return;
    }
    if (_panel == nil) {
        _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
        [_panel setLevel:NSModalPanelWindowLevel];
        [_panel setOpaque:NO];
        [_panel setBackgroundColor:[NSColor clearColor]];
        [_panel setAcceptsMouseMovedEvents:YES];
        _view = [[InputMenuView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [_panel setContentView:_view];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(close) name:NSWindowDidResignKeyNotification object:_panel];
    }
    _view->_layouts = CLKeyboardLayouts();
    _view->_current = CLKeyboardCurrent();
    _view->_hover = -1;
    for (NSString *ident in _view->_layouts) {
        NSString *name = CLKeyboardName(ident, [[NSLocale preferredLanguages] firstObject]);
        [names addObject:name];
        w = MAX(w, [name sizeWithAttributes:look(13, NO, [NSColor blackColor])].width);
    }
    _view->_names = names;
    w = ceil(MAX(MAX(w + 56, [NSLocalizedString(@"Keyboard Settings…", @"") sizeWithAttributes:look(13, NO, [NSColor blackColor])].width + 8) + 14 + 2 * Inset, 200));
    h = 2 * Inset + ([names count] + 1) * RowH + SepH;
    [_panel setFrame:NSMakeRect(MIN(x, NSMaxX(screen) - w - 6), NSMaxY(screen) - MenuBarHeight - 2 - h, w, h) display:NO];
    [_view setFrame:NSMakeRect(0, 0, w, h)];
    if ([_panel respondsToSelector:@selector(_setBackgroundBlurInset:radius:)])
        [(id)_panel _setBackgroundBlurInset:0 radius:GlassR];
    [_view setNeedsDisplay:YES];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_view];
}

- (void)close
{
    [_panel orderOut:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:CLKeyboardChanged object:nil];    // die Leiste nimmt die Markierung weg
}

@end
