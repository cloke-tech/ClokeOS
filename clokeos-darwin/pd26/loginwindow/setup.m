// setup.m - ClokeOS: Einrichtungsassistent (siehe setup.h), gezeichnet wie das Anmeldefenster, ohne Steuerelemente
// von AppKit, damit Tastatur und Fokus genauso laufen wie beim Passwortfeld.

#import "setup.h"
#import "CLSymbols.h"
#import "l10n.h"
#include "pdaccounts.h"
#include <math.h>
#include <pwd.h>

enum { PageHello, PageLanguage, PageRegion, PageZone, PageKeyboard, PageAccount, PageLook, PageCount };
enum { FieldFull, FieldName, FieldPassword, FieldVerify, FieldCount };
// Bedienelemente für Zeiger und Tastatur; Zeilen, Bilder und Felder zählen ab ihrem Anfang weiter
enum { CtlNone, CtlGo, CtlBack, CtlNext, CtlLook = 200, CtlField = 300, CtlRow = 1000 };

#define CARD_W 780
#define CARD_H 560
#define CARD_R 30
#define ROW_H 30
#define N_(text) (text)      // für l10n.py: übersetzt wird beim Zeichnen
#define HELLO_SIZE 118

static const struct { NSString *hello, *go; } greetings[] = {
    { @"hello", @"Get Started" }, { @"hallo", @"Los geht's" }, { @"bonjour", @"Commencer" },
    { @"hola", @"Empezar" }, { @"ciao", @"Inizia" }, { @"olá", @"Começar" },
    { @"hej", @"Kom igång" }, { @"привет", @"Начать" }, { @"こんにちは", @"はじめる" },
    { @"你好", @"开始使用" }, { @"cześć", @"Zaczynamy" }, { @"merhaba", @"Başlayın" },
};
#define HELLO_COUNT (int)(sizeof(greetings) / sizeof(greetings[0]))

static NSFont *sfont(int weight, CGFloat size);

// Breite des Knopfs für die Beschriftung i: Platz für den Pfeil und die runden Enden
static CGFloat goWidth(int i)
{
    static CGFloat w[HELLO_COUNT];

    if (w[i] == 0)
        w[i] = ceil([greetings[i].go sizeWithAttributes:@{ NSFontAttributeName: sfont(600, 16) }].width) + 96;
    return w[i];
}

static NSColor *rgb(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSFont *sfont(int weight, CGFloat size)
{
    return CLFont(size, weight);
}

// die Akzentfarbe von ClokeOS
static NSColor *accent(CGFloat a)
{
    return rgb(0x7c, 0x5c, 0xff, a);
}

// PDs Textsystem bricht mitten im Wort um und schneidet ab: Zeilen selbst an Wortgrenzen bilden
static CGFloat drawWrapped(NSString *text, NSRect r, NSDictionary *attrs, BOOL center)
{
    NSArray *words = [text componentsSeparatedByString:@" "];
    NSMutableString *line = [NSMutableString string];
    __block CGFloat y = NSMinY(r);
    CGFloat lh = ceil([@"Ag" sizeWithAttributes:attrs].height) + 2;
    void (^flush)(void) = ^{
        NSSize s = [line sizeWithAttributes:attrs];
        CGFloat x = center ? floor(NSMidX(r) - s.width / 2) : NSMinX(r);
        [line drawAtPoint:NSMakePoint(x, y) withAttributes:attrs];
    };

    for (NSString *w in words) {
        NSString *candidate = [line length] ? [NSString stringWithFormat:@"%@ %@", line, w] : w;
        if ([line length] && [candidate sizeWithAttributes:attrs].width > NSWidth(r)) {
            flush();
            y += lh;
            [line setString:w];
        } else {
            [line setString:candidate];
        }
    }
    if ([line length])
        flush();
    return y + lh;
}

@implementation SetupView {
    NSString *_announced;       // Tastatur, die der Compositor gerade benutzt
    CLBackdrop *_backdrop;
    NSImage *_logo, *_shots[2];
    int _page, _focus;               // _focus: Feld der Account-Seite
    NSArray *_names, *_values;       // Liste der Seite (Sprachen, Regionen, Zeitzonen, Tastaturen)
    int _picked;                     // gewählte Zeile, -1 keine
    CGFloat _scroll;
    NSRect _list;
    NSMutableString *_typed;         // Anfangsbuchstaben, die zur Zeile springen
    NSTimeInterval _typedAt;
    int _hover, _down, _key;         // Element unter dem Zeiger, gedrückt, mit Tab erreicht
    BOOL _inside, _nameEdited;
    NSDate *_start;
    NSTimer *_timer;
    int _word;
    CGFloat _alpha, _wide;
    NSRect _go, _back, _next, _fieldRects[FieldCount], _looks[3], _helloRect;
    int _drawnPage;
}

- (instancetype)initWithFrame:(NSRect)frame backdrop:(CLBackdrop *)backdrop
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _backdrop = [backdrop retain];
    _logo = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/CoreServices/MenuBar.app/Contents/Resources/beak-large.png"];
    _shots[0] = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/Desktop Pictures/ClokeOS Light.jpg"];
    _shots[1] = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/Desktop Pictures/ClokeOS Dark.jpg"];
    // vorgewählt ist immer Englisch, die eigene Sprache kommt auf der nächsten Seite
    language = [@"en" copy];
    CLSetLanguage(language);
    region = [CLLanguageRegion(language) copy];
    _typed = [[NSMutableString alloc] init];
    _picked = -1;
    for (int i = 0; i < FieldCount; i++)
        fields[i] = [[NSMutableString alloc] init];
    _start = [[NSDate date] retain];
    CLSetAccent(accent(1));
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    return self;
}

- (void)viewDidMoveToWindow
{
    [[self window] setAcceptsMouseMovedEvents:YES];
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

// die Begrüßung blendet von Sprache zu Sprache; neu gezeichnet wird nur, solange sich etwas ändert, und nur ihr Streifen
- (void)tick:(NSTimer *)t
{
    NSTimeInterval now = -[_start timeIntervalSinceNow], per = 2.6;
    int word = (int)(now / per) % HELLO_COUNT;
    CGFloat f = fmod(now, per) / per, a = f < .16 ? f / .16 : f > .86 ? (1 - f) / .14 : 1;

    if (_page != PageHello || (word == _word && a == _alpha))
        return;
    _word = word;
    _alpha = a;
    // der Knopf ist so breit wie sein Wort; die Breite läuft weich mit, während die Beschriftung aus- und wieder einblendet
    int from = f < .16 ? (word + HELLO_COUNT - 1) % HELLO_COUNT : word, to = f > .86 ? (word + 1) % HELLO_COUNT : word;
    CGFloat u = f > .86 ? (f - .86) / .30 : f < .16 ? (f + .14) / .30 : 1;
    if (now < per * .16)
        from = to;      // vor dem ersten Wort war keins
    u = u * u * (3 - 2 * u);
    _wide = 2 * round((goWidth(from) + (goWidth(to) - goWidth(from)) * u) / 2);
    [self setNeedsDisplayInRect:_helloRect];
    [self setNeedsDisplayInRect:NSInsetRect(_go, -60, -20)];
}

// nur die Karte neu zeichnen, solange die Seite eine Karte ist; der Hintergrund bleibt (spart unter Emulation viel)
- (void)redraw
{
    // der volle Name in der gewählten Tastatur, Accountname und Passwort mit lateinischen Buchstaben
    if (_page == PageAccount && keyboard != nil) {
        NSString *now = _focus == FieldFull ? keyboard : CLKeyboardLatin(keyboard);
        if (![now isEqualToString:_announced]) {
            [_announced release];
            _announced = [now copy];
            CLKeyboardAnnounce(now, NO);
        }
    }
    if (_page == PageHello || _drawnPage == PageHello)
        [self setNeedsDisplay:YES];
    else
        [self setNeedsDisplayInRect:NSInsetRect([self card], -2, -2)];
}

- (NSRect)card
{
    NSRect b = [self bounds];
    CGFloat w = MIN(CARD_W, NSWidth(b) - 40), h = MIN(CARD_H, NSHeight(b) - 40);

    return NSMakeRect(floor(NSMidX(b) - w / 2), floor(NSMidY(b) - h / 2), w, h);
}

- (void)centered:(NSString *)s x:(CGFloat)x y:(CGFloat)y attrs:(NSDictionary *)a
{
    NSSize size = [s sizeWithAttributes:a];

    [s drawAtPoint:NSMakePoint(floor(x - size.width / 2), y) withAttributes:a];
}

#pragma mark Elemente

- (int)controlAt:(NSPoint)p
{
    if (_page == PageHello)
        return NSPointInRect(p, _go) ? CtlGo : CtlNone;
    if (NSPointInRect(p, _next))
        return CtlNext;
    if (NSPointInRect(p, _back))
        return CtlBack;
    if ([self hasList] && NSPointInRect(p, NSInsetRect(_list, 5, 5))) {
        int i = (int)floor((p.y - NSMinY(_list) - 5 + _scroll) / ROW_H);
        return i >= 0 && i < (int)[_names count] ? CtlRow + i : CtlNone;
    }
    for (int i = 0; _page == PageLook && i < 3; i++) {
        if (NSPointInRect(p, _looks[i]))
            return CtlLook + i;
    }
    for (int f = 0; _page == PageAccount && f < FieldCount; f++) {
        if (NSPointInRect(p, _fieldRects[f]))
            return CtlField + f;
    }
    return CtlNone;
}

- (BOOL)hasList
{
    return _page == PageLanguage || _page == PageRegion || _page == PageZone || _page == PageKeyboard;
}

- (NSRect)rowRect:(int)i
{
    return NSMakeRect(NSMinX(_list) + 5, NSMinY(_list) + 5 + i * ROW_H - _scroll, NSWidth(_list) - 10, ROW_H);
}

- (void)scrollTo:(CGFloat)y
{
    CGFloat most = MAX(0, [_names count] * ROW_H + 10 - NSHeight(_list));

    _scroll = round(MAX(0, MIN(most, y)));
    [self setNeedsDisplayInRect:NSInsetRect(_list, -2, -2)];
}

- (void)scrollWheel:(NSEvent *)event
{
    CGFloat by = CLScrollDelta(event);

    if ([self hasList] && by != 0)
        [self scrollTo:_scroll - by * ROW_H];
}

- (NSRect)rectOf:(int)ctl
{
    if (ctl >= CtlRow)
        return [self hasList] ? NSIntersectionRect([self rowRect:ctl - CtlRow], _list) : NSZeroRect;
    if (ctl >= CtlField)
        return ctl - CtlField < FieldCount ? _fieldRects[ctl - CtlField] : NSZeroRect;
    if (ctl >= CtlLook)
        return ctl - CtlLook < 3 ? NSInsetRect(_looks[ctl - CtlLook], -8, -8) : NSZeroRect;
    return ctl == CtlGo ? _go : ctl == CtlBack ? _back : ctl == CtlNext ? _next : NSZeroRect;
}

- (void)refresh:(int)ctl
{
    if (ctl != CtlNone)
        [self setNeedsDisplayInRect:NSInsetRect([self rectOf:ctl], -18, -18)];
}

- (unsigned)stateOf:(int)ctl
{
    return (_down == ctl && _inside ? CLPressed : _hover == ctl && (_down == CtlNone || _down == ctl) ? CLHover : 0) | (_key == ctl ? CLFocused : 0);
}

#pragma mark Zeichnen

- (void)drawHello
{
    NSRect b = [self bounds];
    NSDictionary *big = @{ NSFontAttributeName: sfont(600, HELLO_SIZE), NSForegroundColorAttributeName: [NSColor whiteColor],
                           NSKernAttributeName: @(-.025 * HELLO_SIZE) };
    NSDictionary *label = @{ NSFontAttributeName: sfont(600, 16), NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:_alpha] };
    CGFloat bw = _wide > 0 ? _wide : goWidth(_word), top = floor(NSHeight(b) * .40);
    NSString *hi = greetings[_word].hello, *go = greetings[_word].go;
    NSSize hs = [hi sizeWithAttributes:big], gs = [go sizeWithAttributes:label];

    if (_logo != nil)
        [_logo drawInRect:NSMakeRect(floor(NSMidX(b) - 48), floor(NSHeight(b) * .20), 96, 96) fromRect:NSZeroRect
                operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    _helloRect = NSMakeRect(0, top - 30, NSWidth(b), HELLO_SIZE * 1.3 + 60);
    if (_alpha > .01)
        CLDrawGlassText(hi, NSMakePoint(floor(NSMidX(b) - hs.width / 2), top), big, _backdrop, 0, _alpha);

    // die eine Hauptaktion, groß und getönt, mit Pfeil; ihre Beschriftung blendet mit der Begrüßung um
    _go = NSMakeRect(floor(NSMidX(b) - bw / 2), floor(NSHeight(b) * .74), bw, 52);
    CLDrawGlass(_go, -1, CLGlassProminent, nil, [self stateOf:CtlGo], _backdrop);
    [go drawAtPoint:NSMakePoint(floor(NSMidX(_go) - 14 - gs.width / 2), floor(NSMidY(_go) - gs.height / 2)) withAttributes:label];
    CLDrawArrow(NSMakePoint(NSMaxX(_go) - 34 + (_hover == CtlGo ? 3 : 0), NSMidY(_go)), 7, YES, [NSColor whiteColor], 2.2);
}

// die Symbole der Seiten in der Akzentfarbe
- (void)drawIcon:(int)page at:(NSPoint)c
{
    NSBezierPath *p = [NSBezierPath bezierPath];

    [accent(1) set];
    [p setLineWidth:2.5];
    [p setLineCapStyle:NSRoundLineCapStyle];
    switch (page) {
    case PageLanguage: {   // Globus
        CGFloat r = 26;
        [p appendBezierPathWithOvalInRect:NSMakeRect(c.x - r, c.y - r, 2 * r, 2 * r)];
        [p appendBezierPathWithOvalInRect:NSMakeRect(c.x - r * .45, c.y - r, r * .9, 2 * r)];
        [p moveToPoint:NSMakePoint(c.x - r, c.y)];
        [p lineToPoint:NSMakePoint(c.x + r, c.y)];
        [p moveToPoint:NSMakePoint(c.x - r * .86, c.y - r * .5)];
        [p lineToPoint:NSMakePoint(c.x + r * .86, c.y - r * .5)];
        [p moveToPoint:NSMakePoint(c.x - r * .86, c.y + r * .5)];
        [p lineToPoint:NSMakePoint(c.x + r * .86, c.y + r * .5)];
        [p stroke];
        break;
    }
    case PageZone:
    case PageKeyboard:
        CLDrawSymbol(page == PageZone ? @"clock" : @"keyboard", NSMakeRect(c.x - 27, c.y - 27, 54, 54), accent(1), CLSymbolLine, 1.2);
        break;
    case PageRegion: {     // Stecknadel
        CGFloat r = 16;
        [p appendBezierPathWithArcWithCenter:NSMakePoint(c.x, c.y - 6) radius:r startAngle:150 endAngle:30 clockwise:NO];
        [p lineToPoint:NSMakePoint(c.x, c.y + 26)];
        [p closePath];
        [p stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - 6, c.y - 12, 12, 12)] fill];
        break;
    }
    case PageAccount: {    // Person
        [p appendBezierPathWithOvalInRect:NSMakeRect(c.x - 11, c.y - 26, 22, 22)];
        [p moveToPoint:NSMakePoint(c.x - 24, c.y + 26)];
        [p curveToPoint:NSMakePoint(c.x + 24, c.y + 26) controlPoint1:NSMakePoint(c.x - 22, c.y - 2) controlPoint2:NSMakePoint(c.x + 22, c.y - 2)];
        [p stroke];
        break;
    }
    case PageLook: {       // halb gefüllter Kreis
        CGFloat r = 24;
        [p appendBezierPathWithOvalInRect:NSMakeRect(c.x - r, c.y - r, 2 * r, 2 * r)];
        [p stroke];
        NSBezierPath *half = [NSBezierPath bezierPath];
        [half appendBezierPathWithArcWithCenter:c radius:r startAngle:90 endAngle:270 clockwise:NO];
        [half closePath];
        [half fill];
        break;
    }
    }
}

- (void)drawList:(NSRect)r
{
    NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:r xRadius:16 yRadius:16];
    int count = (int)[_names count];
    BOOL first = NSIsEmptyRect(_list);

    _list = r;
    if (first && _picked >= 0)      // die Vorauswahl steht in der Mitte
        _scroll = round(MAX(0, MIN(MAX(0, count * ROW_H + 10 - NSHeight(r)), _picked * ROW_H - NSHeight(r) / 2 + ROW_H)));
    [rgb(30, 10, 60, .045) setFill];
    [box fill];
    [NSGraphicsContext saveGraphicsState];
    [box addClip];
    for (int i = MAX(0, (int)((_scroll - 5) / ROW_H)); i < count; i++) {
        NSRect row = [self rowRect:i];
        BOOL on = i == _picked;
        unsigned state = [self stateOf:CtlRow + i];
        NSDictionary *a = @{ NSFontAttributeName: sfont(on ? 600 : 400, 13.5),
                             NSForegroundColorAttributeName: on ? [NSColor whiteColor] : rgb(0x1d, 0x1a, 0x24, 1) };

        if (NSMinY(row) >= NSMaxY(r))
            break;
        if (on) {
            CLDrawGlass(NSInsetRect(row, 1, 1), 11, CLGlassProminent, nil, (state & ~CLFocused) | CLFlat, nil);
        } else if (state & (CLHover | CLPressed)) {
            [accent(state & CLPressed ? .20 : .10) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(row, 1, 1) xRadius:11 yRadius:11] fill];
        }
        NSSize s = [_names[i] sizeWithAttributes:a];
        [_names[i] drawAtPoint:NSMakePoint(NSMinX(row) + 14, floor(NSMidY(row) - s.height / 2)) withAttributes:a];
        if (on) {   // Haken wie in den Listen von macOS
            NSBezierPath *tick = [NSBezierPath bezierPath];
            CGFloat tx = NSMaxX(row) - 22, ty = NSMidY(row);
            [tick moveToPoint:NSMakePoint(tx - 5, ty)];
            [tick lineToPoint:NSMakePoint(tx - 1.5, ty + 4)];
            [tick lineToPoint:NSMakePoint(tx + 5, ty - 4)];
            [tick setLineWidth:2];
            [tick setLineCapStyle:NSRoundLineCapStyle];
            [tick setLineJoinStyle:NSRoundLineJoinStyle];
            [[NSColor whiteColor] setStroke];
            [tick stroke];
        }
    }
    [NSGraphicsContext restoreGraphicsState];
    if (count * ROW_H + 10 > NSHeight(r)) {     // schmaler Rollbalken wie bei macOS
        CGFloat all = count * ROW_H + 10, h = MAX(28, NSHeight(r) * NSHeight(r) / all), y = (NSHeight(r) - h - 12) * _scroll / (all - NSHeight(r));
        [rgb(0, 0, 0, .28) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMaxX(r) - 9, NSMinY(r) + 6 + y, 5, h) xRadius:2.5 yRadius:2.5] fill];
    }
}

- (NSString *)fieldLabel:(int)f
{
    NSString *labels[] = { @"Full Name", @"Account Name", @"Password", @"Verify" };
    return NSLocalizedString(labels[f], @"");
}

- (void)drawFields:(NSRect)card
{
    CGFloat fx = NSMinX(card) + 296, fw = MIN(320, NSMaxX(card) - fx - 40), y = NSMinY(card) + 204;
    NSDictionary *label = @{ NSFontAttributeName: sfont(500, 13), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };

    for (int f = 0; f < FieldCount; f++, y += 48) {
        NSRect r = NSMakeRect(fx, y, fw, 34);
        NSString *text = f >= FieldPassword ? [@"" stringByPaddingToLength:[fields[f] length] withString:@"•" startingAtIndex:0] : fields[f];
        NSDictionary *ta = @{ NSFontAttributeName: sfont(400, 13.5), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };
        NSSize ls = [[self fieldLabel:f] sizeWithAttributes:label], ts = [text sizeWithAttributes:ta];
        BOOL active = f == _focus && _key != CtlBack && _key != CtlNext;

        _fieldRects[f] = r;
        [[self fieldLabel:f] drawAtPoint:NSMakePoint(fx - 16 - ls.width, floor(NSMidY(r) - ls.height / 2)) withAttributes:label];
        CLDrawGlass(r, 11, CLGlassField, nil, active ? CLFocused : 0, nil);
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSInsetRect(r, 8, 0));
        CGFloat tx = MIN(NSMinX(r) + 13, NSMaxX(r) - 14 - ts.width);
        [text drawAtPoint:NSMakePoint(tx, floor(NSMidY(r) - ts.height / 2)) withAttributes:ta];
        if (active) {   // Schreibmarke
            [accent(1) setFill];
            NSRectFill(NSMakeRect(tx + ts.width + 1, NSMinY(r) + 8, 1.5, 18));
        }
        [NSGraphicsContext restoreGraphicsState];
    }
    NSString *note = error ?: NSLocalizedString(@"The account name is the name of your home folder and cannot be changed later.", @"");
    NSDictionary *na = @{ NSFontAttributeName: sfont(error ? 500 : 400, 11.5),
                          NSForegroundColorAttributeName: error ? rgb(0xd0, 0x2f, 0x3a, 1) : rgb(0x6b, 0x66, 0x75, 1) };
    drawWrapped(note, NSMakeRect(fx, y, fw, 40), na, NO);
}

- (void)drawLooks:(NSRect)card
{
    NSArray *names = @[ NSLocalizedString(@"Light", @""), NSLocalizedString(@"Dark", @""), NSLocalizedString(@"Auto", @"") ];
    CGFloat w = 176, h = 116, gap = 32, x0 = floor(NSMidX(card) - (3 * w + 2 * gap) / 2), y = NSMinY(card) + 214;

    for (int i = 0; i < 3; i++) {
        NSRect r = NSMakeRect(x0 + i * (w + gap), y, w, h);
        NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:r xRadius:16 yRadius:16];
        NSDictionary *a = @{ NSFontAttributeName: sfont(i == look ? 600 : 400, 13.5),
                             NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };
        unsigned state = [self stateOf:CtlLook + i];

        _looks[i] = NSUnionRect(r, NSOffsetRect(r, 0, 32));
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow = [[[NSShadow alloc] init] autorelease];
        [shadow setShadowOffset:NSMakeSize(0, -4)];
        [shadow setShadowBlurRadius:state & CLHover ? 18 : 10];
        [shadow setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:state & CLHover ? .28 : .18]];
        [shadow set];
        [[NSColor whiteColor] setFill];
        [shape fill];
        [NSGraphicsContext restoreGraphicsState];
        [NSGraphicsContext saveGraphicsState];
        [shape addClip];
        if (i < 2)
            [_shots[i] drawInRect:r fromRect:NSZeroRect operation:NSCompositeCopy fraction:1 respectFlipped:YES hints:nil];
        else {   // automatisch: links hell, rechts dunkel
            NSRect left = r, right = r;
            left.size.width = right.size.width = w / 2;
            right.origin.x += w / 2;
            NSSize s = [_shots[0] size];
            [_shots[0] drawInRect:left fromRect:NSMakeRect(0, 0, s.width / 2, s.height) operation:NSCompositeCopy fraction:1 respectFlipped:YES hints:nil];
            s = [_shots[1] size];
            [_shots[1] drawInRect:right fromRect:NSMakeRect(s.width / 2, 0, s.width / 2, s.height) operation:NSCompositeCopy fraction:1 respectFlipped:YES hints:nil];
        }
        // ein Fenster mit Ampel und Seitenleiste und das Dock als Andeutung
        for (int part = 0; part < 2; part++) {
            BOOL dark = i == 1 || (i == 2 && part == 1);
            NSRect win = NSMakeRect(NSMinX(r) + 26, NSMinY(r) + 18, w - 52, 66), dock = NSMakeRect(NSMidX(r) - 44, NSMaxY(r) - 20, 88, 13);

            if (i == 2 ? NO : part == 1)
                break;
            [NSGraphicsContext saveGraphicsState];
            if (i == 2)
                NSRectClip(NSMakeRect(part ? NSMidX(r) : NSMinX(r), NSMinY(r), w / 2, h));
            [(dark ? rgb(0x24, 0x20, 0x2b, .92) : rgb(0xff, 0xff, 0xff, .92)) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:win xRadius:7 yRadius:7] fill];
            [(dark ? rgb(0xff, 0xff, 0xff, .07) : rgb(0, 0, 0, .05)) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(win), NSMinY(win), 34, 66) xRadius:7 yRadius:7] fill];
            int dots[3][3] = { { 0xff, 0x5f, 0x57 }, { 0xfe, 0xbc, 0x2e }, { 0x28, 0xc8, 0x40 } };
            for (int k = 0; k < 3; k++) {
                [rgb(dots[k][0], dots[k][1], dots[k][2], 1) setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(win) + 5 + k * 7, NSMinY(win) + 5, 4.5, 4.5)] fill];
            }
            [accent(1) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(win) + 4, NSMinY(win) + 16, 26, 7) xRadius:3 yRadius:3] fill];
            [(dark ? rgb(0xff, 0xff, 0xff, .22) : rgb(0, 0, 0, .14)) setFill];
            for (int k = 0; k < 3; k++)
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(win) + 42, NSMinY(win) + 16 + k * 14, k == 2 ? 44 : 70, 6) xRadius:3 yRadius:3] fill];
            [(dark ? rgb(0x18, 0x14, 0x20, .55) : rgb(0xff, 0xff, 0xff, .55)) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:dock xRadius:5 yRadius:5] fill];
            [NSGraphicsContext restoreGraphicsState];
        }
        [NSGraphicsContext restoreGraphicsState];
        [rgb(0, 0, 0, .10) setStroke];
        [shape setLineWidth:.5];
        [shape stroke];
        if (i == look) {
            NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, -5, -5) xRadius:21 yRadius:21];
            [accent(1) setStroke];
            [ring setLineWidth:3];
            [ring stroke];
        }
        [self centered:names[i] x:NSMidX(r) y:NSMaxY(r) + 15 attrs:a];
    }
}

- (BOOL)canContinue
{
    if ([self hasList])
        return _picked >= 0;
    if (_page == PageAccount)
        return [fields[FieldFull] length] > 0 && [fields[FieldName] length] > 0;
    return YES;
}

- (void)drawCard
{
    NSRect c = [self card];
    NSPoint icon = NSMakePoint(NSMidX(c), NSMinY(c) + 62);
    NSString *title = @"", *sub = N_(@"");
    NSDictionary *ta = @{ NSFontAttributeName: sfont(700, 25), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1), NSKernAttributeName: @-.35 };

    // die Karte: stark getöntes Glas, am Rand bricht es das Bild dahinter
    CLDrawGlass(c, CARD_R, CLGlassRegular, rgb(0xfb, 0xfa, 0xfd, .86), 0, _backdrop);

    switch (_page) {
    case PageLanguage:
        title = N_(@"Select Your Language");
        sub = N_(@"ClokeOS, the login window and the apps use this language. You can change it later in Settings.");
        break;
    case PageRegion:
        title = N_(@"Select Your Country or Region");
        sub = N_(@"Sets how dates, times and numbers look, and the time zone.");
        break;
    case PageZone:
        title = N_(@"Select Your Time Zone");
        sub = N_(@"Choose a city in your time zone.");
        break;
    case PageKeyboard:
        title = N_(@"Select Your Keyboard");
        sub = N_(@"Choose the layout printed on your keys. You can add more in Settings.");
        break;
    case PageAccount:
        title = N_(@"Create a Computer Account");
        sub = N_(@"Fill out the following information to create your computer account. Without a password, pressing Return logs you in.");
        break;
    case PageLook:
        title = N_(@"Choose Your Look");
        sub = N_(@"Select an appearance. You can change it later in Settings or in Control Center.");
        break;
    }
    [self drawIcon:_page at:icon];
    [self centered:NSLocalizedString(title, @"") x:NSMidX(c) y:NSMinY(c) + 106 attrs:ta];
    drawWrapped(NSLocalizedString(sub, @""), NSMakeRect(NSMinX(c) + 100, NSMinY(c) + 145, NSWidth(c) - 200, 44),
                @{ NSFontAttributeName: sfont(400, 13), NSForegroundColorAttributeName: rgb(0x4d, 0x48, 0x57, 1) }, YES);

    if ([self hasList]) {
        CGFloat top = NSMinY(c) + 204, room = NSMaxY(c) - 90 - top;
        [self drawList:NSMakeRect(NSMidX(c) - 180, top, 360, MIN(room, [_names count] * ROW_H + 10))];
    }
    switch (_page) {
    case PageAccount:
        [self drawFields:c];
        break;
    case PageLook:
        [self drawLooks:c];
        break;
    }

    // Zurück und Weiter unten rechts wie bei macOS: Kapseln, nur Weiter ist getönt; Seitenpunkte links
    NSString *forward = NSLocalizedString(_page == PageLook ? @"Start Using ClokeOS" : @"Continue", @""), *backward = NSLocalizedString(@"Back", @"");
    CGFloat fw = MAX(132, CLButtonWidth(forward, 40) + 8), bw = MAX(112, CLButtonWidth(backward, 40) + 8);
    _next = NSMakeRect(NSMaxX(c) - 26 - fw, NSMaxY(c) - 26 - 40, fw, 40);
    _back = NSMakeRect(NSMinX(_next) - 12 - bw, NSMinY(_next), bw, 40);
    CLDrawButton(_back, backward, CLGlassRegular, [self stateOf:CtlBack], nil);
    CLDrawButton(_next, forward, CLGlassProminent, [self canContinue] ? [self stateOf:CtlNext] : CLDisabled, nil);
    CGFloat px = NSMinX(c) + 34;
    for (int i = PageLanguage; i < PageCount; i++) {
        BOOL on = i == _page;
        [(on ? accent(1) : rgb(0, 0, 0, .16)) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(px, NSMidY(_next) - 3.5, on ? 20 : 7, 7) xRadius:3.5 yRadius:3.5] fill];
        px += on ? 28 : 15;
    }
}

- (void)drawRect:(NSRect)dirty
{
    _drawnPage = _page;
    if (_backdrop != nil) {
        [_backdrop drawRect:dirty];
    } else {
        [rgb(0x5b, 0x3f, 0xa8, 1) setFill];
        NSRectFill(dirty);
    }
    if (_page == PageHello)
        [self drawHello];
    else
        [self drawCard];
}

- (void)showAccountError:(NSString *)text
{
    [error release];
    error = [text copy];
    _page = PageAccount;
    _key = CtlNone;
    [self redraw];
}

// Accountname aus dem vollen Namen wie bei macOS: klein, ohne Leerzeichen, Umlaute ausgeschrieben
- (void)deriveName
{
    NSString *s = [[fields[FieldFull] lowercaseString] stringByReplacingOccurrencesOfString:@"ß" withString:@"ss"];
    NSMutableString *out = [NSMutableString string];

    s = [[[s stringByReplacingOccurrencesOfString:@"ä" withString:@"ae"] stringByReplacingOccurrencesOfString:@"ö" withString:@"oe"]
         stringByReplacingOccurrencesOfString:@"ü" withString:@"ue"];
    // PDs Foundation kennt -stringByFoldingWithOptions:locale: nicht: häufige Akzente selbst abbilden, Rest fällt weg
    NSDictionary *fold = @{ @"à": @"a", @"á": @"a", @"â": @"a", @"ã": @"a", @"å": @"a", @"ç": @"c", @"è": @"e", @"é": @"e",
                            @"ê": @"e", @"ë": @"e", @"ì": @"i", @"í": @"i", @"î": @"i", @"ï": @"i", @"ñ": @"n", @"ò": @"o",
                            @"ó": @"o", @"ô": @"o", @"õ": @"o", @"ø": @"o", @"ù": @"u", @"ú": @"u", @"û": @"u", @"ý": @"y" };
    for (NSString *k in fold)
        s = [s stringByReplacingOccurrencesOfString:k withString:fold[k]];
    for (NSUInteger i = 0; i < [s length] && [out length] < 31; i++) {
        unichar ch = [s characterAtIndex:i];
        if ((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9'))
            [out appendFormat:@"%C", ch];
    }
    [fields[FieldName] setString:out];
}

- (NSString *)accountProblem
{
    const char *name = [fields[FieldName] UTF8String];

    if (![fields[FieldPassword] isEqualToString:fields[FieldVerify]])
        return NSLocalizedString(@"The passwords don't match.", @"");
    for (const char *p = name; *p; p++) {
        if (!((*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9') || *p == '-' || *p == '_' || *p == '.'))
            return NSLocalizedString(@"The account name may contain only lowercase letters, digits, '-', '_' and '.'.", @"");
    }
    if (!pda_valid_name(name) || getpwnam(name) != NULL)
        return getpwnam(name) != NULL ? NSLocalizedString(@"This account name is already taken.", @"")
                                      : NSLocalizedString(@"The account name may contain only lowercase letters, digits, '-', '_' and '.'.", @"");
    CFMutableDictionaryRef rec = pda_copy_user(name);
    if (rec != NULL) {
        CFRelease(rec);
        return NSLocalizedString(@"This account name is already taken.", @"");
    }
    return nil;
}

- (void)next
{
    if (![self canContinue])
        return;
    _hover = _key = CtlNone;
    switch (_page) {
    case PageHello:
        [self show:PageLanguage];
        break;
    case PageLanguage:
        [self show:PageRegion];
        break;
    case PageRegion:
        // die Zeitzone fragt er nur, wo es mehrere gibt
        [zone release];
        zone = [[CLZones(region) firstObject] copy];
        [self show:[CLZones(region) count] > 1 ? PageZone : PageKeyboard];
        break;
    case PageZone:
        [self show:PageKeyboard];
        break;
    case PageKeyboard:
        [self show:PageAccount];
        _focus = FieldFull;
        break;
    case PageAccount: {
        NSString *problem = [self accountProblem];
        [error release];
        error = [problem copy];
        if (problem == nil)
            _page = PageLook;
        break;
    }
    case PageLook:
        [target performSelector:action withObject:self];
        break;
    }
    [self redraw];
}

- (void)back
{
    if (_page > PageHello)
        [self show:_page - (_page == PageKeyboard && [CLZones(region) count] < 2 ? 2 : 1)];
    _hover = _key = CtlNone;
    [self redraw];
}

// Seite wechseln und ihre Liste füllen, das Übliche für das bisher Gewählte ist vorgewählt
- (void)show:(int)page
{
    NSMutableArray *names = [NSMutableArray array], *values = [NSMutableArray array];
    NSString *wanted = nil;

    _page = page;
    if (page == PageLanguage) {
        for (NSString *l in CLLanguages()) {
            [values addObject:l];
            [names addObject:CLLanguageName(l)];
        }
        wanted = language;
    } else if (page == PageRegion) {
        for (NSArray *r in CLRegions(language)) {
            [values addObject:r[0]];
            [names addObject:r[1]];
        }
        wanted = region;
    } else if (page == PageZone) {
        for (NSString *z in CLZones(region)) {
            [values addObject:z];
            [names addObject:CLZoneCity(z)];
        }
        wanted = zone;
    } else if (page == PageKeyboard) {
        NSMutableArray *all = [NSMutableArray array];
        for (NSString *k in CLKeyboards())
            [all addObject:@[ k, CLKeyboardName(k, language) ]];
        [all sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            return [a[1] compare:b[1] options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
        }];
        for (NSArray *k in all) {
            [values addObject:k[0]];
            [names addObject:k[1]];
        }
        [keyboard release];
        keyboard = [CLKeyboardSuggestion(language, region) copy];
        wanted = keyboard;
    }
    [_names release];
    [_values release];
    _names = [names retain];
    _values = [values retain];
    _picked = [values containsObject:wanted] ? (int)[values indexOfObject:wanted] : [values count] ? 0 : -1;
    _scroll = 0;
    _list = NSZeroRect;
}

- (void)pickRow:(int)i
{
    NSString **slot = _page == PageLanguage ? &language : _page == PageRegion ? &region : _page == PageZone ? &zone : &keyboard;

    if (i < 0 || i >= (int)[_values count])
        return;
    _picked = i;
    [*slot release];
    *slot = [_values[i] copy];
    if (_page == PageLanguage) {
        CLSetLanguage(language);
        [region release];
        region = [CLLanguageRegion(language) copy];
    }
    NSRect row = [self rowRect:i];
    if (NSMinY(row) < NSMinY(_list) + 5)
        [self scrollTo:i * ROW_H];
    else if (NSMaxY(row) > NSMaxY(_list) - 5)
        [self scrollTo:(i + 1) * ROW_H + 10 - NSHeight(_list)];
    [self redraw];
}

// Buchstaben springen zur ersten Zeile, die so anfängt
- (void)jumpTo:(NSString *)letters at:(NSTimeInterval)now
{
    if (now - _typedAt > 1)
        [_typed setString:@""];
    _typedAt = now;
    [_typed appendString:letters];
    for (NSUInteger i = 0; i < [_names count]; i++)
        if ([_names[i] rangeOfString:_typed options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSAnchoredSearch].location == 0) {
            [self pickRow:(int)i];
            return;
        }
}

- (NSPoint)pointOf:(NSEvent *)event
{
    return [self convertPoint:[event locationInWindow] fromView:nil];
}

- (void)mouseMoved:(NSEvent *)event
{
    int now = [self controlAt:[self pointOf:event]];

    if (now == _hover)
        return;
    [self refresh:_hover];
    _hover = now;
    [self refresh:_hover];
}

// Knöpfe lösen wie bei macOS erst beim Loslassen aus, Zeilen, Bilder und Felder sofort
- (void)mouseDown:(NSEvent *)event
{
    int ctl = [self controlAt:[self pointOf:event]];

    if (ctl == CtlNone)
        return;
    _key = CtlNone;
    if (ctl == CtlGo || ctl == CtlBack || ctl == CtlNext) {
        _down = ctl;
        _inside = YES;
        [self refresh:ctl];
        return;
    }
    if (ctl >= CtlRow)
        [self pickRow:ctl - CtlRow];
    else if (ctl >= CtlField)
        _focus = ctl - CtlField;
    else
        look = ctl - CtlLook;
    if ([event clickCount] == 2 && (ctl >= CtlRow || ctl < CtlField))
        [self next];
    [self redraw];
}

- (void)mouseDragged:(NSEvent *)event
{
    BOOL inside = [self controlAt:[self pointOf:event]] == _down;

    if (_down == CtlNone || inside == _inside)
        return;
    _inside = inside;
    [self refresh:_down];
}

- (void)mouseUp:(NSEvent *)event
{
    int ctl = _down;

    if (ctl == CtlNone)
        return;
    _down = CtlNone;
    _hover = [self controlAt:[self pointOf:event]];
    [self refresh:ctl];
    if (!_inside || _hover != ctl)
        return;
    if (ctl == CtlBack)
        [self back];
    else
        [self next];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *chars = [event characters];
    unichar c = [chars length] ? [chars characterAtIndex:0] : 0;
    BOOL button = _key == CtlBack || _key == CtlNext || _key == CtlGo;

    if (c >= 0x20 && c < 0x7f && ([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask)))
        return;     // Kürzel tippen nichts ins Feld
    if (c == '\r' || c == 3 || (c == ' ' && button)) {
        if (_key == CtlBack)
            [self back];
        else
            [self next];
        return;
    }
    if (c == 27) {
        [self back];
        return;
    }
    // Tab geht über Felder und Knöpfe der Seite, Umschalt-Tab zurück
    if (c == '\t' || c == 25) {
        BOOL backward = c == 25 || ([event modifierFlags] & NSShiftKeyMask);
        int first = _page == PageAccount ? FieldCount : 1, n = _page == PageHello ? 1 : first + 2, at;

        at = _key == CtlBack ? first : _key == CtlNext ? first + 1 : _page == PageAccount ? _focus : _key == CtlGo ? 0 : _page == PageHello ? -1 : 0;
        at = (at + (backward ? n - 1 : 1)) % n;
        _key = _page == PageHello ? CtlGo : at == first ? CtlBack : at == first + 1 ? CtlNext : CtlNone;
        if (_page == PageAccount && at < first)
            _focus = at;
        [self redraw];
        return;
    }
    if ([self hasList]) {
        int shown = MAX(1, (int)(NSHeight(_list) / ROW_H) - 1), n = (int)[_names count];

        if (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey)
            [self pickRow:MAX(0, MIN(n - 1, _picked + (c == NSUpArrowFunctionKey ? -1 : 1)))];
        else if (c == NSPageUpFunctionKey || c == NSPageDownFunctionKey)
            [self pickRow:MAX(0, MIN(n - 1, _picked + (c == NSPageUpFunctionKey ? -shown : shown)))];
        else if (c >= 0x20 && c < 0xf700)
            [self jumpTo:chars at:[event timestamp]];
        return;
    }
    if (_page == PageLook && (c == NSLeftArrowFunctionKey || c == NSRightArrowFunctionKey)) {
        look = c == NSLeftArrowFunctionKey ? MAX(0, look - 1) : MIN(2, look + 1);
        [self redraw];
        return;
    }
    if (_page != PageAccount)
        return;
    if (c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey) {
        _focus = (_focus + (c == NSUpArrowFunctionKey ? FieldCount - 1 : 1)) % FieldCount;
    } else if (c == 127 || c == 8) {
        if ([fields[_focus] length])
            [fields[_focus] deleteCharactersInRange:NSMakeRange([fields[_focus] length] - 1, 1)];
        if (_focus == FieldName)
            _nameEdited = YES;
    } else if (c >= 0x20 && c < 0xf700 && [fields[_focus] length] < (_focus == FieldName ? 31 : 128)) {
        [fields[_focus] appendString:chars];
        if (_focus == FieldName)
            _nameEdited = YES;
    } else {
        return;
    }
    _key = CtlNone;
    if (_focus == FieldFull && !_nameEdited)
        [self deriveName];
    [error release];
    error = nil;
    [self redraw];
}

@end
