// CLField.m - siehe CLField.h
#import "CLField.h"
#import "CLGlass.h"

#define LINE 15     // Zeilenhöhe der Schrift im Feld
#define RING 4      // so weit reicht der Fokusring über das Feld hinaus

static BOOL darkNow(void)
{
    return CLGlobalPref(@"AppleInterfaceStyle") != nil;
}

static NSColor *ink(CGFloat alpha)
{
    return [NSColor colorWithCalibratedWhite:darkNow() ? .94 : .1 alpha:alpha];
}

// Die Eingabe selbst; sie meldet dem Rand, wenn sie die Tastatur bekommt oder abgibt
#define INPUT(name, base) \
@interface name : base \
@end \
@implementation name \
- (BOOL)becomeFirstResponder \
{ \
    BOOL ok = [super becomeFirstResponder]; \
    id editor = [self currentEditor]; \
    if ([editor respondsToSelector:@selector(setInsertionPointColor:)])     /* sonst schwarz, auch auf dunklem Grund */ \
        [editor setInsertionPointColor:ink(1)]; \
    [[[self superview] superview] setNeedsDisplay:YES]; \
    return ok; \
} \
- (void)textDidEndEditing:(NSNotification *)note \
{ \
    [super textDidEndEditing:note]; \
    [[[self superview] superview] setNeedsDisplay:YES]; \
} \
@end

INPUT(CLFieldText, NSTextField)
INPUT(CLFieldSecret, NSSecureTextField)

@interface CLField () <NSTextFieldDelegate>
@end

@implementation CLField {
    NSTextField *_input;
    NSString *_placeholder;
    BOOL _secure, _dark, _off;
}

- (instancetype)initWithFrame:(NSRect)r secure:(BOOL)secure
{
    if ((self = [super initWithFrame:NSInsetRect(r, -RING, -RING)]) == nil)
        return nil;
    [self makeInput:secure];
    return self;
}

- (void)dealloc
{
    [_input setDelegate:nil];
    [_input setStringValue:@""];        // es kann ein Kennwort gewesen sein
    [_input release];
    [_placeholder release];
    [_changed release];
    [_submit release];
    [_cancel release];
    [_arrow release];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (NSRect)inputRect
{
    NSRect b = NSInsetRect([self bounds], RING, RING);

    // Schrift und Eingabemarke stehen oben im Eingabefeld und sind LINE hoch; in der Mitte muss diese Zeile sitzen, nicht das Feld
    return NSMakeRect(NSMinX(b) + (_plain ? 0 : 6), floor(NSMidY(b) - LINE / 2. + .5), NSWidth(b) - (_plain ? 0 : 12), 20);
}

- (void)colour
{
    _dark = darkNow();
    [_input setTextColor:ink(_off ? .45 : 1)];
    [[_input cell] setPlaceholderAttributedString:_placeholder == nil ? nil : [[[NSAttributedString alloc] initWithString:_placeholder
        attributes:@{ NSForegroundColorAttributeName: ink(.45), NSFontAttributeName: CLFont(12.5, 400) }] autorelease]];
}

- (void)makeInput:(BOOL)secure
{
    NSString *text = [[[self text] copy] autorelease];
    BOOL focused = [self focused];

    if (focused)
        [[self window] makeFirstResponder:nil];
    [_input setDelegate:nil];
    [_input removeFromSuperview];
    [_input release];
    _secure = secure;
    _input = [[(secure ? [CLFieldSecret class] : [CLFieldText class]) alloc] initWithFrame:[self inputRect]];
    [_input setBezeled:NO];
    [_input setBordered:NO];
    [_input setDrawsBackground:NO];
    [_input setFocusRingType:NSFocusRingTypeNone];
    [_input setFont:CLFont(12.5, 400)];
    [[_input cell] setScrollable:YES];
    [_input setStringValue:text];
    [_input setDelegate:self];
    [_input setEnabled:!_off];
    [self colour];
    [self addSubview:_input];
    if (focused)
        [self focus];
}

- (void)setSecure:(BOOL)secure
{
    NSRange at = NSMakeRange([[self text] length], 0);
    NSText *editor;

    if (secure == _secure)
        return;
    if ([self focused])
        at = [[_input currentEditor] selectedRange];
    [self makeInput:secure];
    // der Klick auf "Passwort anzeigen" kann dem Feld die Tastatur genommen haben, und ein neues Feld markiert seinen ganzen Text:
    // weitertippen soll anhängen, nicht ersetzen
    [self focus];
    editor = [_input currentEditor];
    if (editor != nil && NSMaxRange(at) <= [[editor string] length])
        [editor setSelectedRange:at];
}

- (void)setPlain:(BOOL)plain
{
    _plain = plain;
    [_input setFrame:[self inputRect]];
}

- (void)setPlaceholder:(NSString *)text
{
    [_placeholder autorelease];
    _placeholder = [text copy];
    [self colour];
}

- (void)setEnabled:(BOOL)enabled
{
    if (_off == !enabled)
        return;
    if (!enabled && [self focused])
        [[self window] makeFirstResponder:nil];
    _off = !enabled;
    [_input setEnabled:enabled];
    [self colour];
    [self setNeedsDisplay:YES];
}

- (void)place:(NSRect)r
{
    r = NSInsetRect(r, -RING, -RING);
    if (NSEqualRects(r, [self frame]))
        return;
    [self setFrame:r];
    [_input setFrame:[self inputRect]];
}

- (NSString *)text
{
    return [_input stringValue] ?: @"";
}

- (void)setText:(NSString *)text
{
    NSText *editor = [self focused] ? [_input currentEditor] : nil;

    if ([[self text] isEqualToString:text ?: @""])
        return;
    [_input setStringValue:text ?: @""];
    if (editor != nil && ![[editor string] isEqualToString:text ?: @""])
        [editor setString:text ?: @""];
    [self setNeedsDisplay:YES];
}

- (BOOL)focused
{
    id first = [[self window] firstResponder];

    return _input != nil && (first == (id)_input || ([first isKindOfClass:[NSText class]] && [first delegate] == (id)_input));
}

- (void)focus
{
    if (![self focused])
        [[self window] makeFirstResponder:_input];
}

- (void)mouseDown:(NSEvent *)event
{
    if (!_off)
        [self focus];
}

- (void)drawRect:(NSRect)dirty
{
    if (_dark != darkNow())
        [self colour];
    if (!_plain)
        CLDrawGlass(NSInsetRect([self bounds], RING, RING), 7, CLGlassField, nil,
                    ([self focused] ? CLFocused : 0) | (_off ? CLDisabled : 0) | (_dark ? CLDark : 0), nil);
}

- (void)controlTextDidChange:(NSNotification *)note
{
    if (_limit > 0 && [[self text] length] > _limit)
        [self setText:[[self text] substringToIndex:_limit]];
    [[self retain] autorelease];
    if (_changed != nil)
        _changed();
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)what
{
    CLField *to = nil;

    [[self retain] autorelease];        // der Aufgerufene darf das Fenster schließen
    if (what == @selector(insertNewline:) && _submit != nil)
        return _submit(), YES;
    if (what == @selector(cancelOperation:) && _cancel != nil)
        return _cancel(), YES;
    if ((what == @selector(moveUp:) || what == @selector(moveDown:)) && _arrow != nil)
        return _arrow(what == @selector(moveUp:) ? -1 : 1);
    if (what != @selector(insertTab:) && what != @selector(insertBacktab:))
        return NO;
    to = _next;
    if (what == @selector(insertBacktab:))
        while (to != nil && to != self && to->_next != self)
            to = to->_next;
    if (to != nil && to != self)
        [to focus];
    else if (_plain)
        [[self window] makeFirstResponder:[self superview]];
    return YES;
}

@end

void CLDrawSheet(NSRect r)
{
    [(darkNow() ? [NSColor colorWithCalibratedRed:.155 green:.155 blue:.17 alpha:1] : [NSColor colorWithCalibratedRed:.965 green:.965 blue:.975 alpha:1]) setFill];
    NSRectFill(r);
}

NSRect CLDrawSheetButton(NSString *title, CGFloat right, CGFloat y, BOOL primary, NSColor *tint, BOOL enabled)
{
    CGFloat w = MAX(80, ceil(CLButtonWidth(title, 28)));
    NSRect r = NSMakeRect(right - w, y, w, 28);
    unsigned state = (enabled ? 0 : CLDisabled) | (darkNow() ? CLDark : 0);
    NSDictionary *a;
    NSSize s;

    if (!primary || tint == nil) {
        CLDrawButton(r, title, primary ? CLGlassProminent : CLGlassRegular, state, nil);
        return r;
    }
    a = @{ NSFontAttributeName: CLFont(13, 500), NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:enabled ? 1 : .6] };
    s = [title sizeWithAttributes:a];
    CLDrawGlass(r, -1, CLGlassProminent, tint, state, nil);
    [title drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(NSMidY(r) - s.height / 2)) withAttributes:a];
    return r;
}
