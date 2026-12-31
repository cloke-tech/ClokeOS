// AccountSheet.m - the small forms the Users & Groups pane opens: passwords, new users, pictures
// Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

// ClokeOS: echte Textfelder (glass/CLField), Glas-Knöpfe und das Zeichen der Seite; aussehen wie der WLAN-Dialog

#import "CLAsk.h"
#import "AccountSheet.h"
#import "CLField.h"
#import "CLGlass.h"
#import "CLSymbols.h"

#define SHEET_W 460
#define FIELD_X 170
#define PIC 52
#define PIC_GAP 12

static NSColor *rgba(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSDictionary *uiText(NSString *face, CGFloat size, NSColor *colour)
{
    return @{ NSFontAttributeName: [NSFont fontWithName:face size:size] ?: [NSFont systemFontOfSize:size], NSForegroundColorAttributeName: colour };
}

static BOOL uiDark(void)
{
    CFPropertyListRef style = CFPreferencesCopyAppValue(CFSTR("AppleInterfaceStyle"), kCFPreferencesAnyApplication);

    if (style == NULL)
        return NO;
    CFRelease(style);
    return YES;
}

// lines of text broken at spaces to fit a width
static NSArray *wrapped(NSString *text, NSDictionary *a, CGFloat width)
{
    NSMutableArray *lines = [NSMutableArray array];
    NSMutableString *line = [NSMutableString string];

    for (NSString *word in [text componentsSeparatedByString:@" "]) {
        NSString *next = [line length] ? [NSString stringWithFormat:@"%@ %@", line, word] : word;

        if ([line length] && [next sizeWithAttributes:a].width > width) {
            [lines addObject:[[line copy] autorelease]];
            [line setString:word];
        } else {
            [line setString:next];
        }
    }
    if ([line length])
        [lines addObject:line];
    return lines;
}

@interface AccountSheetView : NSView {
@public
    NSString *_title, *_message, *_check, *_button, *_error, *_picture;
    NSArray *_labels, *_choices, *_pictures;
    NSMutableArray *_values, *_secure, *_inputs, *_choiceRects, *_pictureRects;
    NSMutableDictionary *_images;
    NSColor *_accent;
    NSInteger _choice;
    NSString *_symbol, *_tile;
    BOOL _checked, _busy, _destructive;
    NSRect _checkRect, _okRect, _cancelRect;
    AccountSubmit _submit;
    void (^_done)(void);
}
- (CGFloat)layoutHeight;
@end

@implementation AccountSheetView

- (BOOL)isFlipped
{
    return YES;
}

// mit Feldern bleibt die Tastatur bei ihnen, auch nach einem Klick daneben
- (BOOL)acceptsFirstResponder
{
    return [_inputs count] == 0;
}

- (NSColor *)fg
{
    return uiDark() ? rgba(0xee, 0xee, 0xee, 1) : rgba(0x1b, 0x1b, 0x1b, 1);
}

- (NSColor *)muted
{
    return uiDark() ? rgba(0x9a, 0x93, 0x95, 1) : rgba(0x6e, 0x6e, 0x6e, 1);
}

- (NSArray *)messageLines
{
    return _message ? wrapped(_message, uiText(@"Inter-Regular", 12, [self muted]), SHEET_W - 82 - 22) : @[];
}

- (CGFloat)headerHeight
{
    return MAX(96, 34 + 20 + 16 * [[self messageLines] count] + 26);
}

- (NSUInteger)pictureColumns
{
    return (SHEET_W - 44 + PIC_GAP) / (PIC + PIC_GAP);
}

// everything the sheet draws, top to bottom, so the window can be sized before it shows
- (CGFloat)layoutHeight
{
    CGFloat h = [self headerHeight] + 36 * [_labels count];

    if (_pictures)
        h += ((([_pictures count] + [self pictureColumns] - 1) / [self pictureColumns]) * (PIC + PIC_GAP)) + 8;
    if (_choices)
        h += 26 * [_choices count] + 6;
    if (_check)
        h += 28;
    return h + 26 + 56;
}

- (NSImage *)imageAt:(NSString *)path
{
    NSImage *img = _images[path];

    if (img == nil) {
        img = [[[NSImage alloc] initWithContentsOfFile:path] autorelease];
        if (img != nil)
            _images[path] = img;
    }
    return img;
}

- (void)mark:(NSRect)box on:(BOOL)on round:(BOOL)round
{
    NSBezierPath *p = round ? [NSBezierPath bezierPathWithOvalInRect:box] : [NSBezierPath bezierPathWithRoundedRect:box xRadius:3.5 yRadius:3.5];

    [(on ? _accent : (uiDark() ? rgba(0xff, 0xff, 0xff, 0.10) : [NSColor whiteColor])) setFill];
    [p fill];
    if (!on) {
        [(uiDark() ? rgba(0xff, 0xff, 0xff, 0.38) : rgba(0, 0, 0, 0.28)) setStroke];
        [p stroke];
    } else if (round) {
        [[NSColor whiteColor] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(box, 4.5, 4.5)] fill];
    } else {
        NSBezierPath *m = [NSBezierPath bezierPath];

        [m moveToPoint:NSMakePoint(NSMinX(box) + 3.5, NSMinY(box) + 7.5)];
        [m lineToPoint:NSMakePoint(NSMinX(box) + 6, NSMinY(box) + 10)];
        [m lineToPoint:NSMakePoint(NSMinX(box) + 10.5, NSMinY(box) + 4)];
        [m setLineWidth:1.6];
        [[NSColor whiteColor] setStroke];
        [m stroke];
    }
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSDictionary *label = uiText(@"Inter-Regular", 12, [self fg]);
    CGFloat y = 34;

    CLDrawSheet(b);
    CLDrawTile(NSMakeRect(22, 32, 46, 46), CLTileColor(_tile), _symbol, uiDark() ? CLDark : 0);
    [_title drawAtPoint:NSMakePoint(82, y) withAttributes:uiText(@"Inter-SemiBold", 13, [self fg])];
    y += 20;
    for (NSString *line in [self messageLines]) {
        [line drawAtPoint:NSMakePoint(82, y) withAttributes:uiText(@"Inter-Regular", 12, [self muted])];
        y += 16;
    }
    y = [self headerHeight];

    for (NSString *name in _labels) {
        [name drawAtPoint:NSMakePoint(FIELD_X - 12 - [name sizeWithAttributes:label].width, y + 5) withAttributes:label];
        y += 36;
    }

    [_pictureRects removeAllObjects];
    if (_pictures) {
        NSUInteger cols = [self pictureColumns];

        for (NSUInteger i = 0; i < [_pictures count]; i++) {
            NSRect r = NSMakeRect(22 + (i % cols) * (PIC + PIC_GAP), y + (i / cols) * (PIC + PIC_GAP), PIC, PIC);
            NSImage *img = [self imageAt:_pictures[i]];

            if ([_picture isEqualToString:_pictures[i]]) {
                [_accent setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, -3.5, -3.5)] fill];
            }
            [NSGraphicsContext saveGraphicsState];
            [[NSBezierPath bezierPathWithOvalInRect:r] addClip];
            [rgba(0xc9, 0xc2, 0xbb, 1) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:r] fill];
            [img drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
            [NSGraphicsContext restoreGraphicsState];
            [_pictureRects addObject:[NSValue valueWithRect:r]];
        }
        y += ((([_pictures count] + cols - 1) / cols) * (PIC + PIC_GAP)) + 8;
    }

    [_choiceRects removeAllObjects];
    for (NSUInteger i = 0; i < [_choices count]; i++) {
        NSRect r = NSMakeRect(FIELD_X - 60, y, SHEET_W - FIELD_X + 38, 20);

        [self mark:NSMakeRect(NSMinX(r), NSMinY(r) + 2, 14, 14) on:(NSInteger)i == _choice round:YES];
        [_choices[i] drawAtPoint:NSMakePoint(NSMinX(r) + 22, NSMinY(r) + 1) withAttributes:label];
        [_choiceRects addObject:[NSValue valueWithRect:r]];
        y += 26;
    }
    if (_choices)
        y += 6;

    _checkRect = NSZeroRect;
    if (_check) {
        _checkRect = NSMakeRect(FIELD_X, y, SHEET_W - FIELD_X - 22, 20);
        [self mark:NSMakeRect(NSMinX(_checkRect), NSMinY(_checkRect) + 2, 14, 14) on:_checked round:NO];
        [_check drawAtPoint:NSMakePoint(NSMinX(_checkRect) + 22, NSMinY(_checkRect) + 1) withAttributes:label];
        y += 28;
    }
    if (_error)
        [_error drawAtPoint:NSMakePoint(22, y) withAttributes:uiText(@"Inter-Regular", 12, rgba(0xd9, 0x4f, 0x45, 1))];

    CGFloat by = NSHeight(b) - 46;
    _okRect = CLDrawSheetButton(_button, NSWidth(b) - 22, by, YES, _destructive ? rgba(0xe0, 0x45, 0x3c, 1) : nil, !_busy);
    _cancelRect = CLDrawSheetButton(NSLocalizedString(@"Cancel", @""), NSMinX(_okRect) - 10, by, NO, nil, !_busy);
    if (_busy)
        [NSLocalizedString(@"Working…", @"") drawAtPoint:NSMakePoint(22, by + 5) withAttributes:uiText(@"Inter-Regular", 12, [self muted])];
}

- (void)close
{
    [[self window] close];      // ausblenden genügt nicht, siehe CLAsk
    CLDialogGone([self window]);
    [[self window] autorelease];
}

- (void)enable:(BOOL)on
{
    for (CLField *f in _inputs)
        [f setEnabled:on];
}

- (void)go
{
    NSArray *values = [[_values copy] autorelease];
    BOOL checked = _checked;
    NSInteger choice = _choice;
    NSString *picture = [[_picture copy] autorelease];
    AccountSubmit submit = _submit;

    if (_busy)
        return;
    for (NSUInteger i = 0; i < [_inputs count]; i++)
        [_values[i] setString:[(CLField *)_inputs[i] text]];
    _busy = YES;
    [self enable:NO];
    [_error release];
    _error = nil;
    [self setNeedsDisplay:YES];
    [self retain];
    // the daemon hashes passwords and makes a wrong one wait, so the window keeps drawing meanwhile
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSString *error = [submit(values, checked, choice, picture) copy];

        dispatch_async(dispatch_get_main_queue(), ^{
            _busy = NO;
            if (error == nil) {
                if (_done)
                    _done();
                [self close];
            } else {
                _error = error;
                CLField *first = nil;

                [self enable:YES];
                // a refused password is typed again
                for (NSUInteger i = 0; i < [_inputs count]; i++) {
                    if ([_secure[i] boolValue]) {
                        [_inputs[i] setText:@""];
                        first = first ?: _inputs[i];
                    }
                }
                [first ?: [_inputs firstObject] focus];
                [self setNeedsDisplay:YES];
            }
            [self release];
        });
        [pool release];
    });
}

- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    if (_busy)
        return;
    if (NSPointInRect(p, _cancelRect)) {
        [self close];
        return;
    }
    if (NSPointInRect(p, _okRect)) {
        [self go];
        return;
    }
    for (NSUInteger i = 0; i < [_choiceRects count]; i++) {
        if (NSPointInRect(p, [_choiceRects[i] rectValue]))
            _choice = i;
    }
    for (NSUInteger i = 0; i < [_pictureRects count]; i++) {
        if (NSPointInRect(p, NSInsetRect([_pictureRects[i] rectValue], -4, -4))) {
            [_picture release];
            _picture = [_pictures[i] copy];
        }
    }
    if (NSPointInRect(p, _checkRect))
        _checked = !_checked;
    [self setNeedsDisplay:YES];
}

// ohne Felder: Eingabetaste und Esc für die beiden Knöpfe
- (void)keyDown:(NSEvent *)e
{
    NSString *k = [e characters];
    unichar c = [k length] ? [k characterAtIndex:0] : 0;

    if (_busy)
        return;
    if (c == '\r' || c == '\n' || c == 3)
        [self go];
    else if (c == 27)
        [self close];
}

- (void)dealloc
{
    // what was typed may be a password, so it's wiped before it goes
    for (NSMutableString *v in _values)
        [v setString:@""];
    [_title release];
    [_message release];
    [_check release];
    [_button release];
    [_error release];
    [_picture release];
    [_labels release];
    [_choices release];
    [_pictures release];
    [_values release];
    [_secure release];
    [_inputs release];
    [_symbol release];
    [_tile release];
    [_choiceRects release];
    [_pictureRects release];
    [_images release];
    [_accent release];
    [_submit release];
    [_done release];
    [super dealloc];
}

@end

@implementation AccountSheet

static NSString *nextSymbol, *nextTile;

+ (void)symbol:(NSString *)symbol tile:(NSString *)colour
{
    nextSymbol = symbol;
    nextTile = colour;
}

+ (void)showTitle:(NSString *)title message:(NSString *)message fields:(NSArray *)fields
            check:(NSString *)check choices:(NSArray *)choices pictures:(NSArray *)pictures selected:(NSString *)selected
           button:(NSString *)button destructive:(BOOL)destructive accent:(NSColor *)accent
           submit:(AccountSubmit)submit done:(void (^)(void))done
{
    AccountSheetView *v = [[AccountSheetView alloc] initWithFrame:NSMakeRect(0, 0, SHEET_W, 200)];
    NSMutableArray *labels = [NSMutableArray array];
    NSRect screen = [[NSScreen mainScreen] visibleFrame], frame, over;
    NSWindow *w;
    CGFloat h;

    v->_values = [[NSMutableArray alloc] init];
    v->_secure = [[NSMutableArray alloc] init];
    for (NSArray *f in fields) {
        [labels addObject:f[0]];
        [v->_secure addObject:f[1]];
        [v->_values addObject:[NSMutableString stringWithString:[f count] > 2 ? f[2] : @""]];
    }
    v->_labels = [labels copy];
    v->_title = [title copy];
    v->_message = [message copy];
    v->_check = [check copy];
    v->_choices = [choices copy];
    v->_pictures = [pictures copy];
    v->_picture = [selected copy];
    v->_button = [button copy];
    v->_destructive = destructive;
    v->_accent = [accent retain];
    v->_submit = [submit copy];
    v->_done = [done copy];
    v->_inputs = [[NSMutableArray alloc] init];
    v->_symbol = [nextSymbol ?: @"users" retain];
    v->_tile = [nextTile ?: @"blue" retain];
    nextSymbol = nextTile = nil;
    v->_choiceRects = [[NSMutableArray alloc] init];
    v->_pictureRects = [[NSMutableArray alloc] init];
    v->_images = [[NSMutableDictionary alloc] init];
    __block AccountSheetView *sheet = v;     // die Felder gehören dem Dialog, nicht umgekehrt
    CGFloat y = [v headerHeight];

    for (NSUInteger i = 0; i < [v->_values count]; i++) {
        CLField *f = [[CLField alloc] initWithFrame:NSMakeRect(FIELD_X, y + 36 * i, SHEET_W - FIELD_X - 22, 26) secure:[v->_secure[i] boolValue]];

        [f setText:v->_values[i]];
        [f setLimit:128];
        [f setSubmit:^{ [sheet go]; }];
        [f setCancel:^{ [sheet close]; }];
        [v->_inputs addObject:f];
        [v addSubview:f];
        [f release];
    }
    for (NSUInteger i = 0; i < [v->_inputs count]; i++)
        [v->_inputs[i] setNext:v->_inputs[(i + 1) % [v->_inputs count]]];
    h = [v layoutHeight];
    // über dem Fenster, das ihn öffnet, und ganz im Bild
    over = [NSApp mainWindow] != nil ? [[NSApp mainWindow] frame] : screen;
    frame = NSMakeRect(NSMidX(over) - SHEET_W / 2, NSMaxY(over) - NSHeight(over) * 0.14 - h, SHEET_W, h);
    frame.origin.x = MAX(NSMinX(screen), MIN(NSMinX(frame), NSMaxX(screen) - SHEET_W));
    frame.origin.y = MAX(NSMinY(screen), NSMinY(frame));
    w = [[NSWindow alloc] initWithContentRect:frame styleMask:NSTitledWindowMask | NSFullSizeContentViewWindowMask
                                      backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setTitle:title];
    [w setTitlebarAppearsTransparent:YES];
    [w setTitleVisibility:NSWindowTitleHidden];
    [w setLevel:NSFloatingWindowLevel];
    // a full-size content view covers the title bar, so the frame is h and the lights sit on the sheet
    frame = [w frame];
    frame.origin.y += NSHeight(frame) - h;
    frame.size.height = h;
    [w setFrame:frame display:NO];
    [w setContentView:v];
    [v setFrame:NSMakeRect(0, 0, SHEET_W, h)];
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:v];
    // the first empty field takes the typing
    for (CLField *f in v->_inputs) {
        if ([[f text] length] == 0) {
            [f focus];
            break;
        }
    }
    if ([w firstResponder] == v || [w firstResponder] == w)
        [[v->_inputs firstObject] focus];
    [v release];
}

@end
