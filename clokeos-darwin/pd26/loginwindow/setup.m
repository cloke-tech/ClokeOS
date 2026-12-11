// setup.m - ClokeOS: Einrichtungsassistent (siehe setup.h), gezeichnet wie das Anmeldefenster, ohne Steuerelemente
// von AppKit, damit Tastatur und Fokus genauso laufen wie beim Passwortfeld.

#import "setup.h"
#import "l10n.h"
#include "pdaccounts.h"
#include <math.h>
#include <pwd.h>

enum { PageHello, PageLanguage, PageRegion, PageAccount, PageLook, PageCount };
enum { FieldFull, FieldName, FieldPassword, FieldVerify, FieldCount };

#define CARD_W 760
#define CARD_H 540
#define ROW_H 28

// Länder und Regionen mit ihrer Zeitzone in /usr/share/zoneinfo (build.sh bringt die Zonen vom Mac mit)
static const struct { NSString *name, *zone; } regions[] = {
    { @"United States (Eastern)", @"America/New_York" }, { @"United States (Central)", @"America/Chicago" },
    { @"United States (Pacific)", @"America/Los_Angeles" }, { @"United Kingdom", @"Europe/London" },
    { @"Germany", @"Europe/Berlin" }, { @"Austria", @"Europe/Vienna" }, { @"Switzerland", @"Europe/Zurich" },
    { @"France", @"Europe/Paris" }, { @"Spain", @"Europe/Madrid" }, { @"Italy", @"Europe/Rome" },
    { @"Netherlands", @"Europe/Amsterdam" }, { @"Japan", @"Asia/Tokyo" },
};
#define REGION_COUNT (int)(sizeof(regions) / sizeof(regions[0]))

static NSString *const hello[] = { @"hello", @"hallo", @"bonjour", @"hola", @"ciao", @"olá", @"hej", @"привет", @"こんにちは", @"你好" };
#define HELLO_COUNT (int)(sizeof(hello) / sizeof(hello[0]))

static NSColor *rgb(int r, int g, int b, CGFloat a)
{
    return [NSColor colorWithCalibratedRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}

static NSFont *sfont(NSString *name, CGFloat size)
{
    return [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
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
    NSImage *_wall, *_logo, *_shots[2];
    int _page, _region, _focus;
    BOOL _nameEdited;
    NSDate *_start;
    NSTimer *_timer;
    NSRect _go, _back, _next, _rows[16], _fieldRects[FieldCount], _looks[3];
    int _rowCount, _drawnPage;
}

- (instancetype)initWithFrame:(NSRect)frame wall:(NSImage *)wall
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _wall = [wall retain];
    _logo = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/CoreServices/MenuBar.app/Contents/Resources/beak-large.png"];
    _shots[0] = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/Desktop Pictures/ClokeOS Light.jpg"];
    _shots[1] = [[NSImage alloc] initWithContentsOfFile:@"/System/Library/Desktop Pictures/ClokeOS Dark.jpg"];
    language = [CLLanguage() copy];
    _region = -1;
    for (int i = 0; i < FieldCount; i++)
        fields[i] = [[NSMutableString alloc] init];
    _start = [[NSDate date] retain];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    return self;
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)tick:(NSTimer *)t
{
    if (_page == PageHello)
        [self setNeedsDisplay:YES];
}

// nur die Karte neu zeichnen, solange die Seite eine Karte ist; der Hintergrund bleibt (spart unter Emulation viel)
- (void)redraw
{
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

- (void)drawBackground
{
    NSRect b = [self bounds];

    [rgb(0x5b, 0x3f, 0xa8, 1) setFill];
    NSRectFill(b);
    if (_wall != nil)
        [_wall drawInRect:NSInsetRect(b, -20, -20) fromRect:NSZeroRect operation:NSCompositeCopy fraction:1 respectFlipped:YES hints:nil];
    [rgb(20, 10, 30, .18) setFill];
    NSRectFillUsingOperation(b, NSCompositeSourceOver);
}

- (void)drawHello
{
    NSRect b = [self bounds];
    NSTimeInterval t = -[_start timeIntervalSinceNow], per = 2.4;
    int k = (int)(t / per) % HELLO_COUNT;
    CGFloat f = fmod(t, per) / per, a = f < .2 ? f / .2 : f > .8 ? (1 - f) / .2 : 1;
    NSShadow *s = [[[NSShadow alloc] init] autorelease];
    NSString *go = NSLocalizedString(@"Get Started", @"");
    NSDictionary *goAttrs = @{ NSFontAttributeName: sfont(@"Inter-Medium", 15), NSForegroundColorAttributeName: [NSColor whiteColor] };
    CGFloat bw = ceil([go sizeWithAttributes:goAttrs].width) + 70, by = floor(NSHeight(b) * .72);

    if (_logo != nil)
        [_logo drawInRect:NSMakeRect(floor(NSMidX(b) - 48), floor(NSHeight(b) * .22), 96, 96) fromRect:NSZeroRect
                operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    [s setShadowOffset:NSMakeSize(0, -3)];
    [s setShadowBlurRadius:12];
    [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.18 * a]];
    [self centered:hello[k] x:NSMidX(b) y:floor(NSHeight(b) * .42)
             attrs:@{ NSFontAttributeName: sfont(@"Inter-SemiBold", 84), NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:a],
                      NSShadowAttributeName: s }];

    // Knopf „Get Started“ mit Pfeil, Glas wie die Knöpfe der Anmeldung
    _go = NSMakeRect(floor(NSMidX(b) - bw / 2), by, bw, 40);
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:_go xRadius:20 yRadius:20];
    [[NSColor colorWithCalibratedWhite:1 alpha:.22] setFill];
    [pill fill];
    [[NSColor colorWithCalibratedWhite:1 alpha:.45] setStroke];
    [pill setLineWidth:1];
    [pill stroke];
    NSSize gs = [go sizeWithAttributes:goAttrs];
    [go drawAtPoint:NSMakePoint(NSMinX(_go) + 24, floor(NSMidY(_go) - gs.height / 2)) withAttributes:goAttrs];
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    CGFloat ax = NSMaxX(_go) - 30, ay = NSMidY(_go);
    [arrow moveToPoint:NSMakePoint(ax - 6, ay)];
    [arrow lineToPoint:NSMakePoint(ax + 6, ay)];
    [arrow moveToPoint:NSMakePoint(ax + 1, ay - 5)];
    [arrow lineToPoint:NSMakePoint(ax + 6, ay)];
    [arrow lineToPoint:NSMakePoint(ax + 1, ay + 5)];
    [arrow setLineWidth:2];
    [arrow setLineCapStyle:NSRoundLineCapStyle];
    [arrow setLineJoinStyle:NSRoundLineJoinStyle];
    [[NSColor whiteColor] setStroke];
    [arrow stroke];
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

- (void)drawList:(NSArray *)names selected:(int)sel in:(NSRect)r
{
    NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10];

    [rgb(0, 0, 0, .04) setFill];
    [box fill];
    [rgb(0, 0, 0, .1) setStroke];
    [box setLineWidth:.5];
    [box stroke];
    _rowCount = (int)MIN([names count], 16);
    // passt die Liste nicht in die Höhe, kommt sie in zwei Spalten
    int perColumn = (int)((NSHeight(r) - 8) / ROW_H), columns = _rowCount > perColumn ? 2 : 1;
    if (columns == 2)
        perColumn = (_rowCount + 1) / 2;
    CGFloat colW = (NSWidth(r) - 8) / columns;
    for (int i = 0; i < _rowCount; i++) {
        NSRect row = NSMakeRect(NSMinX(r) + 4 + (i / perColumn) * colW, NSMinY(r) + 4 + (i % perColumn) * ROW_H, colW, ROW_H);
        BOOL on = i == sel;
        NSDictionary *a = @{ NSFontAttributeName: sfont(on ? @"Inter-Medium" : @"Inter-Regular", 13),
                             NSForegroundColorAttributeName: on ? [NSColor whiteColor] : rgb(0x1d, 0x1a, 0x24, 1) };

        _rows[i] = row;
        if (on) {
            [accent(1) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:row xRadius:7 yRadius:7] fill];
        }
        NSSize s = [names[i] sizeWithAttributes:a];
        [names[i] drawAtPoint:NSMakePoint(NSMinX(row) + 12, floor(NSMidY(row) - s.height / 2)) withAttributes:a];
    }
}

- (NSString *)fieldLabel:(int)f
{
    NSString *labels[] = { @"Full Name", @"Account Name", @"Password", @"Verify" };
    return NSLocalizedString(labels[f], @"");
}

- (void)drawFields:(NSRect)card
{
    CGFloat fx = NSMinX(card) + 300, fw = MIN(300, NSMaxX(card) - fx - 40), y = NSMinY(card) + 200;
    NSDictionary *label = @{ NSFontAttributeName: sfont(@"Inter-Medium", 13), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };

    for (int f = 0; f < FieldCount; f++, y += 46) {
        NSRect r = NSMakeRect(fx, y, fw, 30);
        NSString *text = f >= FieldPassword ? [@"" stringByPaddingToLength:[fields[f] length] withString:@"•" startingAtIndex:0] : fields[f];
        NSDictionary *ta = @{ NSFontAttributeName: sfont(@"Inter-Regular", 13), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };
        NSSize ls = [[self fieldLabel:f] sizeWithAttributes:label], ts = [text sizeWithAttributes:ta];
        NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7];

        _fieldRects[f] = r;
        [[self fieldLabel:f] drawAtPoint:NSMakePoint(fx - 16 - ls.width, floor(NSMidY(r) - ls.height / 2)) withAttributes:label];
        [[NSColor whiteColor] setFill];
        [box fill];
        if (f == _focus) {
            NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, -1.5, -1.5) xRadius:8.5 yRadius:8.5];
            [accent(.6) setStroke];
            [ring setLineWidth:3];
            [ring stroke];
        } else {
            [rgb(0, 0, 0, .18) setStroke];
            [box setLineWidth:1];
            [box stroke];
        }
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSInsetRect(r, 8, 0));
        CGFloat tx = MIN(NSMinX(r) + 10, NSMaxX(r) - 12 - ts.width);
        [text drawAtPoint:NSMakePoint(tx, floor(NSMidY(r) - ts.height / 2)) withAttributes:ta];
        if (f == _focus) {   // Schreibmarke
            [accent(1) setFill];
            NSRectFill(NSMakeRect(tx + ts.width + 1, NSMinY(r) + 7, 1.5, 16));
        }
        [NSGraphicsContext restoreGraphicsState];
    }
    NSString *note = error ?: NSLocalizedString(@"The account name is the name of your home folder and cannot be changed later.", @"");
    NSDictionary *na = @{ NSFontAttributeName: sfont(@"Inter-Regular", 11.5),
                          NSForegroundColorAttributeName: error ? rgb(0xdb, 0x3d, 0x42, 1) : rgb(0x6b, 0x66, 0x75, 1) };
    drawWrapped(note, NSMakeRect(fx, y + 2, fw, 40), na, NO);
}

- (void)drawLooks:(NSRect)card
{
    NSArray *names = @[ NSLocalizedString(@"Light", @""), NSLocalizedString(@"Dark", @""), NSLocalizedString(@"Auto", @"") ];
    CGFloat w = 160, h = 106, gap = 30, x0 = floor(NSMidX(card) - (3 * w + 2 * gap) / 2), y = NSMinY(card) + 205;

    for (int i = 0; i < 3; i++) {
        NSRect r = NSMakeRect(x0 + i * (w + gap), y, w, h);
        NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10];
        NSDictionary *a = @{ NSFontAttributeName: sfont(i == look ? @"Inter-SemiBold" : @"Inter-Regular", 13),
                             NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };

        _looks[i] = NSUnionRect(r, NSOffsetRect(r, 0, 30));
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
        // Menüleiste und Dock als Andeutung
        [[NSColor colorWithCalibratedWhite:i == 1 ? 0 : 1 alpha:.5] setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(r), NSMinY(r), w, 8), NSCompositeSourceOver);
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMidX(r) - 40, NSMaxY(r) - 16, 80, 10) xRadius:4 yRadius:4] fill];
        [NSGraphicsContext restoreGraphicsState];
        if (i == look) {
            NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, -5, -5) xRadius:14 yRadius:14];
            [accent(1) setStroke];
            [ring setLineWidth:3];
            [ring stroke];
        }
        [self centered:names[i] x:NSMidX(r) y:NSMaxY(r) + 14 attrs:a];
    }
}

- (BOOL)canContinue
{
    if (_page == PageRegion)
        return _region >= 0;
    if (_page == PageAccount)
        return [fields[FieldFull] length] > 0 && [fields[FieldName] length] > 0;
    return YES;
}

- (void)drawButton:(NSRect)r title:(NSString *)title primary:(BOOL)primary enabled:(BOOL)enabled
{
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:8 yRadius:8];
    NSDictionary *a = @{ NSFontAttributeName: sfont(@"Inter-Medium", 13),
                         NSForegroundColorAttributeName: primary ? [NSColor colorWithCalibratedWhite:1 alpha:enabled ? 1 : .7]
                                                                 : rgb(0x1d, 0x1a, 0x24, 1) };

    [(primary ? accent(enabled ? 1 : .45) : rgb(0, 0, 0, .07)) setFill];
    [p fill];
    NSSize s = [title sizeWithAttributes:a];
    [title drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(NSMidY(r) - s.height / 2)) withAttributes:a];
}

- (void)drawCard
{
    NSRect c = [self card];
    NSShadow *s = [[[NSShadow alloc] init] autorelease];
    NSPoint icon = NSMakePoint(NSMidX(c), NSMinY(c) + 62);
    NSString *title = @"", *sub = @"";
    NSDictionary *ta = @{ NSFontAttributeName: sfont(@"Inter-SemiBold", 22), NSForegroundColorAttributeName: rgb(0x1d, 0x1a, 0x24, 1) };
    NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];

    [NSGraphicsContext saveGraphicsState];
    [s setShadowOffset:NSMakeSize(0, -10)];
    [s setShadowBlurRadius:40];
    [s setShadowColor:[NSColor colorWithCalibratedWhite:0 alpha:.28]];
    [s set];
    [rgb(0xfb, 0xfa, 0xfd, .97) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:c xRadius:18 yRadius:18] fill];
    [NSGraphicsContext restoreGraphicsState];

    switch (_page) {
    case PageLanguage:
        title = @"Select Your Language";
        sub = @"ClokeOS, the login window and the apps use this language. You can change it later in System Settings.";
        break;
    case PageRegion:
        title = @"Select Your Country or Region";
        sub = @"Sets the time zone of this computer.";
        break;
    case PageAccount:
        title = @"Create a Computer Account";
        sub = @"Fill out the following information to create your computer account. Without a password, pressing Return logs you in.";
        break;
    case PageLook:
        title = @"Choose Your Look";
        sub = @"Select an appearance. You can change it later in System Settings or in Control Center.";
        break;
    }
    [self drawIcon:_page at:icon];
    [self centered:NSLocalizedString(title, @"") x:NSMidX(c) y:NSMinY(c) + 108 attrs:ta];
    (void)ps;
    drawWrapped(NSLocalizedString(sub, @""), NSMakeRect(NSMinX(c) + 90, NSMinY(c) + 142, NSWidth(c) - 180, 44),
                @{ NSFontAttributeName: sfont(@"Inter-Regular", 12.5), NSForegroundColorAttributeName: rgb(0x5d, 0x58, 0x66, 1) }, YES);

    NSRect list = NSMakeRect(NSMidX(c) - 180, NSMinY(c) + 196, 360, 0);
    _rowCount = 0;
    switch (_page) {
    case PageLanguage: {
        list.size.height = 2 * ROW_H + 8;
        [self drawList:@[ @"English", @"Deutsch" ] selected:[language isEqualToString:@"de"] ? 1 : 0 in:list];
        break;
    }
    case PageRegion: {
        NSMutableArray *names = [NSMutableArray array];
        for (int i = 0; i < REGION_COUNT; i++)
            [names addObject:NSLocalizedString(regions[i].name, @"")];
        list = NSMakeRect(NSMidX(c) - 240, NSMinY(c) + 190, 480, 0);
        list.size.height = MIN(REGION_COUNT * ROW_H + 8, NSMaxY(c) - 76 - NSMinY(list));
        if (REGION_COUNT * ROW_H + 8 > NSHeight(list))
            list.size.height = ((REGION_COUNT + 1) / 2) * ROW_H + 8;
        [self drawList:names selected:_region in:list];
        break;
    }
    case PageAccount:
        [self drawFields:c];
        break;
    case PageLook:
        [self drawLooks:c];
        break;
    }

    // Zurück und Weiter unten rechts wie bei macOS, Seitenpunkte in der Mitte
    _next = NSMakeRect(NSMaxX(c) - 30 - 150, NSMaxY(c) - 30 - 32, 150, 32);
    _back = NSMakeRect(NSMinX(_next) - 12 - 100, NSMinY(_next), 100, 32);
    [self drawButton:_back title:NSLocalizedString(@"Back", @"") primary:NO enabled:YES];
    [self drawButton:_next title:NSLocalizedString(_page == PageLook ? @"Start Using ClokeOS" : @"Continue", @"")
             primary:YES enabled:[self canContinue]];
    for (int i = PageLanguage; i < PageCount; i++) {
        CGFloat x = NSMinX(c) + 40 + (i - PageLanguage) * 14;
        [(i == _page ? accent(1) : rgb(0, 0, 0, .18)) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, NSMidY(_next) - 3.5, 7, 7)] fill];
    }
}

- (void)drawRect:(NSRect)dirty
{
    _drawnPage = _page;
    [self drawBackground];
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
    switch (_page) {
    case PageHello:
        _page = PageLanguage;
        break;
    case PageLanguage:
        _page = PageRegion;
        if (_region < 0)   // Vorschlag aus der Sprache
            _region = [language isEqualToString:@"de"] ? 4 : 0;
        break;
    case PageRegion:
        [zone release];
        zone = [regions[_region].zone copy];
        _page = PageAccount;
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
        _page--;
    [self redraw];
}

- (void)pickRow:(int)i
{
    if (_page == PageLanguage) {
        [language release];
        language = [(i == 1 ? @"de" : @"en") copy];
        CLSetLanguage(language);
    } else if (_page == PageRegion) {
        _region = i;
    }
    [self redraw];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    if (_page == PageHello) {
        if (NSPointInRect(p, _go))
            [self next];
        return;
    }
    if (NSPointInRect(p, _next)) {
        [self next];
        return;
    }
    if (NSPointInRect(p, _back)) {
        [self back];
        return;
    }
    for (int i = 0; i < _rowCount; i++) {
        if (NSPointInRect(p, _rows[i]))
            [self pickRow:i];
    }
    if (_page == PageAccount) {
        for (int f = 0; f < FieldCount; f++) {
            if (NSPointInRect(p, _fieldRects[f]))
                _focus = f;
        }
    }
    if (_page == PageLook) {
        for (int i = 0; i < 3; i++) {
            if (NSPointInRect(p, _looks[i]))
                look = i;
        }
    }
    [self redraw];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *chars = [event characters];
    unichar c = [chars length] ? [chars characterAtIndex:0] : 0;
    int sel = _page == PageLanguage ? ([language isEqualToString:@"de"] ? 1 : 0) : _region;

    if (c == '\r' || c == 3) {
        [self next];
        return;
    }
    if (c == 27) {
        [self back];
        return;
    }
    if ((_page == PageLanguage || _page == PageRegion) && (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey)) {
        int n = _page == PageLanguage ? 2 : REGION_COUNT;
        sel = c == NSUpArrowFunctionKey ? MAX(0, sel - 1) : MIN(n - 1, sel + 1);
        [self pickRow:sel];
        return;
    }
    if (_page == PageLook && (c == NSLeftArrowFunctionKey || c == NSRightArrowFunctionKey)) {
        look = c == NSLeftArrowFunctionKey ? MAX(0, look - 1) : MIN(2, look + 1);
        [self redraw];
        return;
    }
    if (_page != PageAccount)
        return;
    if (c == '\t' || c == 25 || c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey) {
        BOOL backward = c == 25 || c == NSUpArrowFunctionKey || ([event modifierFlags] & NSShiftKeyMask);
        _focus = (_focus + (backward ? FieldCount - 1 : 1)) % FieldCount;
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
    if (_focus == FieldFull && !_nameEdited)
        [self deriveName];
    [error release];
    error = nil;
    [self redraw];
}

@end
