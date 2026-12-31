// CLPagesView.m - ClokeOS: siehe CLPagesView.h
#import "CLPagesView.h"
#import "CLCover.h"
#import "CLGlass.h"
#import "PDUtility.h"

#define TILE 1024               // Bildpunkte: so groß sind die Stücke, in denen Seiten gezeichnet werden
#define GAP 14                  // zwischen den Seiten
#define SIDE 18                 // links und rechts mindestens
#define KEEP (220 << 20)        // so viel Speicher dürfen gezeichnete Seiten belegen
#define GRIP 9

@implementation CLDocObject
- (void)dealloc
{
    [kind release];
    [text release];
    [face release];
    [choices release];
    [color release];
    [super dealloc];
}
@end

static NSColor *hexColor(NSString *s)
{
    unsigned v = 0;

    [[NSScanner scannerWithString:s] scanHexInt:&v];
    return [NSColor colorWithCalibratedRed:(v >> 16 & 255) / 255. green:(v >> 8 & 255) / 255. blue:(v & 255) / 255. alpha:1];
}
static NSString *hexOf(NSColor *c)
{
    CGFloat r = 0, g = 0, b = 0, a = 1;

    [[c colorUsingColorSpaceName:NSCalibratedRGBColorSpace] getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"%02x%02x%02x", (int)lrint(r * 255), (int)lrint(g * 255), (int)lrint(b * 255)];
}
static NSRect span(NSPoint a, NSPoint b) { return NSMakeRect(MIN(a.x, b.x), MIN(a.y, b.y), fabs(a.x - b.x), fabs(a.y - b.y)); }
static NSString *plain(NSString *s)     // \n, \t und \\ aus der Antwort zurück
{
    NSMutableString *o = [NSMutableString string];

    for (NSUInteger i = 0; i < [s length]; i++) {
        unichar c = [s characterAtIndex:i];

        if (c == '\\' && i + 1 < [s length]) {
            c = [s characterAtIndex:++i];
            c = c == 'n' ? '\n' : c == 't' ? '\t' : c;
        }
        [o appendFormat:@"%C", c];
    }
    return o;
}

// Schreibfeld ohne Grund: Was darunter liegt, bleibt zu sehen. Die Schreibmarke des Systems löscht sich sonst mit einer Farbe.
@interface CLWriter : NSTextView {
    BOOL _drawing;
}
@end
@implementation CLWriter
- (void)drawRect:(NSRect)r
{
    _drawing = YES;
    [super drawRect:r];
    _drawing = NO;
}
- (void)drawInsertionPointInRect:(NSRect)r color:(NSColor *)c turnedOn:(BOOL)on
{
    if ([self drawsBackground])
        [super drawInsertionPointInRect:r color:c turnedOn:on];
    else if (on) {
        [c setFill];
        NSRectFill(r);
    } else if (!_drawing)
        [self setNeedsDisplayInRect:NSInsetRect(r, -1, -1)];
}
@end

@implementation CLPagesView
@synthesize delegate, top, bottom, editable, tool, lineWidth, fontSize, paper;

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    _tiles = [[NSMutableDictionary alloc] init];
    _objects = [[NSMutableDictionary alloc] init];
    _links = [[NSMutableDictionary alloc] init];
    _picked = [[NSMutableDictionary alloc] init];
    _versions = [[NSMutableDictionary alloc] init];
    _scale = 1;
    _fit = 1;
    _hit = -1;
    _grip = -1;
    _said = -1;
    self.lineWidth = 2;
    self.fontSize = 14;
    _colors = [[NSMutableDictionary alloc] init];
    for (int t = CLToolSelect; t <= CLToolRedact; t++)
        _colors[@(t)] = hexColor(t == CLToolHighlight || t == CLToolNote ? @"ffd60a" : t == CLToolText || t == CLToolPlace ? @"1c1c1e" : @"ff3b30");
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    return self;
}
- (void)stop
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_doc want:nil for:self first:NO];
    [_doc release];
    _doc = nil;
    delegate = nil;
}
- (void)dealloc
{
    [self stop];
    free(_sum);
    [_tiles release];
    [_objects release];
    [_links release];
    [_picked release];
    [_versions release];
    [_needle release];
    [_hits release];
    [_chosen release];
    [_stroke release];
    [_edited release];
    [_editScroll release];
    [_placing release];
    [_ink release];
    [_colors release];
    [paper release];
    [super dealloc];
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
CL_COVERED
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)viewDidMoveToWindow { [[self window] setAcceptsMouseMovedEvents:YES]; }
- (CLDoc *)doc { return _doc; }
- (CGFloat)scale { return _scale; }
- (int)fit { return _fit; }
- (CLDocObject *)chosen { return _chosen; }
- (NSColor *)color { return _chosen ? _chosen->color : _colors[@(tool)]; }
- (void)setColor:(NSColor *)c
{
    if (_chosen)
        [self change:@"color" to:hexOf(c)];
    else if (c)
        _colors[@(tool)] = c;
    [self say];
}
- (NSInteger)hits { return (NSInteger)[_hits count]; }
- (NSInteger)hit { return _hit + 1; }

- (void)setDoc:(CLDoc *)doc
{
    [_doc want:nil for:self first:NO];
    [doc retain];
    [_doc release];
    _doc = doc;
    [_tiles removeAllObjects];
    [_objects removeAllObjects];
    [_links removeAllObjects];
    [_picked removeAllObjects];
    [_versions removeAllObjects];
    _n = 0;
    _off = NSZeroPoint;
    [self setNeedsDisplay:YES];
}
- (void)say
{
    if ([delegate respondsToSelector:@selector(pagesChanged:)])
        [delegate pagesChanged:self];
}

// ---- Lage der Seiten ----

- (void)reload
{
    int n = [_doc pages];

    free(_sum);
    _sum = calloc((size_t)n + 1, sizeof *_sum);
    _widest = 1;
    for (int i = 0; i < n; i++) {
        NSSize s = [_doc sizeOfPage:i];

        _sum[i + 1] = _sum[i] + s.height;
        _widest = MAX(_widest, s.width);
    }
    if (_n == 0 && n > 0) {             // ein Bild, eine Folie oder eine einzelne Seite: ganz zeigen
        NSSize s = [_doc sizeOfPage:0];

        _fit = n == 1 || s.width > s.height ? 2 : 1;
    }
    _n = n;
    [self layout];
}
- (NSRect)room
{
    NSRect b = [self bounds];

    return NSMakeRect(0, top, NSWidth(b), MAX(40, NSHeight(b) - top - bottom));
}
- (CGFloat)height { return _n ? _sum[_n] * _scale + (_n + 1) * GAP : 0; }
- (void)clampOffset
{
    NSRect r = [self room];

    _off.y = MAX(0, MIN(_off.y, [self height] - NSHeight(r)));
    CGFloat spare = MAX(0, (_widest * _scale + 2 * SIDE - NSWidth(r)) / 2);
    _off.x = MAX(-spare, MIN(_off.x, spare));
}
- (CGFloat)scaleFor:(int)fit
{
    NSRect r = [self room];
    CGFloat w = (NSWidth(r) - 2 * SIDE) / _widest, h = w;

    if (fit == 2 && _n) {
        int p = MAX(0, MIN(_n - 1, [self currentPage]));

        h = (NSHeight(r) - 2 * GAP) / MAX(1, [_doc sizeOfPage:p].height);
    }
    return MAX(.05, MIN(MIN(w, h), 12));
}
- (void)layout
{
    if (_n && _fit) {
        int p = [self currentPage];
        CGFloat old = _scale, in = _off.y - (_sum[p] * old + p * GAP);

        _scale = [self scaleFor:_fit];
        _off.y = _sum[p] * _scale + p * GAP + (old > 0 ? in * _scale / old : 0);
    }
    [self clampOffset];
    [self setNeedsDisplay:YES];
    [self say];
}
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    if (_n)
        [self layout];
}
- (NSRect)rectOf:(int)i
{
    NSRect r = [self room];
    NSSize s = [_doc sizeOfPage:i];
    CGFloat back = [[self window] backingScaleFactor] ?: 1, all = [self height], y = top + GAP + _sum[i] * _scale + i * GAP - _off.y;

    if (all < NSHeight(r))
        y += (NSHeight(r) - all) / 2;
    return NSMakeRect(round((NSMidX(r) - s.width * _scale / 2 - _off.x) * back) / back, round(y * back) / back, round(s.width * _scale * back) / back, round(s.height * _scale * back) / back);
}
- (int)pageNear:(CGFloat)y              // die Seite in dieser Höhe oder die nächste
{
    int a = 0, b = _n - 1;

    while (a < b) {
        int m = (a + b) / 2;

        if (NSMaxY([self rectOf:m]) + GAP / 2. < y)
            a = m + 1;
        else
            b = m;
    }
    return a;
}
- (int)currentPage
{
    NSRect r = [self room];

    return _n ? [self pageNear:NSMinY(r) + NSHeight(r) * .4] : 0;
}
- (NSRect)rectOfPage:(int)page { return [self rectOf:page]; }
- (NSPoint)point:(NSPoint)p on:(int)page
{
    NSRect r = [self rectOf:page];

    return NSMakePoint((p.x - NSMinX(r)) / _scale, (p.y - NSMinY(r)) / _scale);
}
- (NSRect)rect:(NSRect)q on:(int)page
{
    NSRect r = [self rectOf:page];

    return NSMakeRect(NSMinX(r) + NSMinX(q) * _scale, NSMinY(r) + NSMinY(q) * _scale, NSWidth(q) * _scale, NSHeight(q) * _scale);
}

- (void)scrollTo:(NSPoint)off
{
    NSPoint was = _off;

    _off = off;
    [self clampOffset];
    if (NSEqualPoints(was, _off))
        return;
    [self placeEditor];
    [self setNeedsDisplay:YES];
    if ([self currentPage] != _said) {
        _said = [self currentPage];
        [self say];
    }
}
- (void)goToPage:(int)page
{
    if (page >= 0 && page < _n)
        [self scrollTo:NSMakePoint(_off.x, _sum[page] * _scale + page * GAP)];
}
- (void)goToPage:(int)page rect:(NSRect)q
{
    if (page < 0 || page >= _n)
        return;
    NSRect r = [self rect:q on:page], room = NSInsetRect([self room], 0, 40);

    if (!NSContainsRect(room, r))
        [self scrollTo:NSMakePoint(_off.x + (NSMinX(r) < 0 || NSMaxX(r) > NSWidth(room) ? NSMidX(r) - NSMidX(room) : 0), _off.y + NSMidY(r) - NSMidY(room))];
}

// ---- Vergrößern ----

- (void)zoomTo:(CGFloat)scale at:(NSPoint)p
{
    if (!_n)
        return;
    int page = [self pageNear:p.y];
    NSPoint on = [self point:p on:page];

    _scale = MAX(MIN(.1, [self scaleFor:2]), MIN(scale, 16));
    _fit = 0;
    NSRect r = [self rectOf:page];
    _off.x += NSMinX(r) + on.x * _scale - p.x;
    _off.y += NSMinY(r) + on.y * _scale - p.y;
    [self clampOffset];
    [self placeEditor];
    [self setNeedsDisplay:YES];
    [self say];
}
- (NSArray *)spot { return @[ @(_fit), @(_scale), @(_off.x), @(_off.y) ]; }
- (void)goToSpot:(NSArray *)a
{
    if ([a count] < 4 || !_n)
        return;
    _scale = [a[1] doubleValue];
    _off = NSMakePoint([a[2] doubleValue], [a[3] doubleValue]);
    [self clampOffset];
    _fit = [a[0] intValue];
    [self layout];
}
- (NSPoint)middle { NSRect r = [self room]; return NSMakePoint(NSMidX(r), NSMidY(r)); }
- (IBAction)zoomIn:(id)sender { [self zoomTo:_scale * 1.25 at:[self middle]]; }
- (IBAction)zoomOut:(id)sender { [self zoomTo:_scale * .8 at:[self middle]]; }
- (IBAction)zoomToFit:(id)sender { _fit = 2; [self layout]; }
- (IBAction)zoomToWidth:(id)sender { _fit = 1; [self layout]; }
- (IBAction)actualSize:(id)sender { [self zoomTo:1 at:[self middle]]; }
- (void)magnifyWithEvent:(NSEvent *)e { [self zoomTo:_scale * (1 + [e magnification]) at:[self convertPoint:[e locationInWindow] fromView:nil]]; }
- (void)scrollWheel:(NSEvent *)e
{
    if ([e modifierFlags] & (NSCommandKeyMask | NSControlKeyMask)) {
        [self zoomTo:_scale * pow(1.004, CLScrollPoints(e)) at:[self convertPoint:[e locationInWindow] fromView:nil]];
        return;
    }
    CGFloat dx = [e scrollingDeltaX] * ([e hasPreciseScrollingDeltas] ? 1 : 24), dy = CLScrollPoints(e);

    if ([e modifierFlags] & NSShiftKeyMask && dx == 0)
        dx = dy, dy = 0;
    [self scrollTo:NSMakePoint(_off.x - dx, _off.y - dy)];
}

// ---- gezeichnete Stücke ----

- (int)versionOf:(int)page { return [_versions[@(page)] intValue]; }
- (void)refresh:(int)page
{
    for (int i = page < 0 ? 0 : page; i < (page < 0 ? _n : page + 1); i++) {
        _versions[@(i)] = @([self versionOf:i] + 1);
        [_objects removeObjectForKey:@(i)];
        [_links removeObjectForKey:@(i)];
    }
    [self setNeedsDisplay:YES];
}
- (void)tileDrawn:(CLDocTile *)t
{
    NSMutableArray *list = _tiles[@(t->page)];
    size_t all = 0;

    if (t->image == NULL || t->page >= _n)
        return;
    if (list == nil)
        _tiles[@(t->page)] = list = [NSMutableArray array];
    [list addObject:t];
    // sind alle sichtbaren Stücke von jetzt da, können die alten weg
    CGFloat back = [[self window] backingScaleFactor] ?: 1;
    NSRect r = [self rectOf:t->page], b = [self bounds];
    int W = (int)lrint(NSWidth(r) * back), H = (int)lrint(NSHeight(r) * back), v = [self versionOf:t->page];
    BOOL whole = t->w == W && t->h == H && t->version == v;
    for (int y = 0; whole && y < H; y += TILE)
        for (int x = 0; whole && x < W; x += TILE)
            if (NSIntersectsRect(NSMakeRect(NSMinX(r) + x / back, NSMinY(r) + y / back, MIN(TILE, W - x) / back, MIN(TILE, H - y) / back), b))
                whole = [self have:t->page w:W h:H x:x y:y version:v];
    if (whole)
        for (NSUInteger i = [list count]; i-- > 0;) {
            CLDocTile *o = list[i];

            if (o->w != W || o->h != H || o->version != v)
                [list removeObjectAtIndex:i];
        }
    for (NSNumber *k in _tiles)
        for (CLDocTile *o in _tiles[k])
            all += (size_t)o->tw * (size_t)o->th * 4;
    while (all > KEEP && [_tiles count] > 1) {              // die entferntesten Seiten zuerst
        int here = [self currentPage], far = here;

        for (NSNumber *k in _tiles)
            if (abs([k intValue] - here) > abs(far - here))
                far = [k intValue];
        if (abs(far - here) < 2)
            break;
        for (CLDocTile *o in _tiles[@(far)])
            all -= (size_t)o->tw * (size_t)o->th * 4;
        [_tiles removeObjectForKey:@(far)];
    }
    [self setNeedsDisplayInRect:NSInsetRect(r, -8, -8)];
}
- (BOOL)have:(int)page w:(int)W h:(int)H x:(int)x y:(int)y version:(int)v
{
    for (CLDocTile *o in _tiles[@(page)])
        if (o->w == W && o->h == H && o->x == x && o->y == y && o->version == v)
            return YES;
    return NO;
}
- (void)request
{
    NSMutableArray *now = [NSMutableArray array], *later = [NSMutableArray array];
    CGFloat back = [[self window] backingScaleFactor] ?: 1;
    NSRect b = [self bounds];

    if (!_n)
        return;
    int first = [self pageNear:0], last = [self pageNear:NSHeight(b)];
    for (int i = MAX(0, first - 1); i <= MIN(_n - 1, last + 1); i++) {
        NSRect r = [self rectOf:i];
        int W = (int)lrint(NSWidth(r) * back), H = (int)lrint(NSHeight(r) * back), v = [self versionOf:i];
        BOOL near = i < first || i > last;

        if (near && (W > 2600 || H > 2600))
            continue;
        for (int y = 0; y < H; y += TILE)
            for (int x = 0; x < W; x += TILE) {
                NSRect q = NSMakeRect(NSMinX(r) + x / back, NSMinY(r) + y / back, MIN(TILE, W - x) / back, MIN(TILE, H - y) / back);
                BOOL seen = NSIntersectsRect(q, b);

                if ((!seen && !near && !NSIntersectsRect(q, NSInsetRect(b, 0, -400))) || [self have:i w:W h:H x:x y:y version:v])
                    continue;
                CLDocTile *t = [[[CLDocTile alloc] init] autorelease];
                t->page = i, t->w = W, t->h = H, t->x = x, t->y = y, t->tw = MIN(TILE, W - x), t->th = MIN(TILE, H - y), t->version = v;
                [seen ? now : later addObject:t];
            }
        if (_links[@(i)] == nil && !near)
            [self fetch:i];
    }
    [now addObjectsFromArray:later];
    [_doc want:now for:self first:YES];
}
- (void)fetch:(int)page                 // Links und, beim Bearbeiten, alles Eingefügte
{
    int v = [self versionOf:page];

    _links[@(page)] = @[];
    [_doc ask:@[ @"links", @(page) ] done:^(NSArray *lines, NSString *answer) {
        NSMutableArray *a = [NSMutableArray array];

        for (NSString *l in lines) {
            NSArray *f = [l componentsSeparatedByString:@"\t"];

            if ([f count] >= 6)
                [a addObject:@{ @"r": [NSValue valueWithRect:span(NSMakePoint([f[0] doubleValue], [f[1] doubleValue]), NSMakePoint([f[2] doubleValue], [f[3] doubleValue]))], @"k": f[4], @"to": plain(f[5]) }];
        }
        if ([self versionOf:page] == v && _links[@(page)] != nil)
            _links[@(page)] = a;
    }];
    if (![_doc isPDF])
        return;
    [_doc ask:@[ @"objects", @(page) ] done:^(NSArray *lines, NSString *answer) {
        NSMutableArray *a = [NSMutableArray array];

        if ([self versionOf:page] != v)
            return;
        for (NSString *l in lines) {
            NSArray *f = [l componentsSeparatedByString:@"\t"];

            if ([f count] < 10)
                continue;
            CLDocObject *o = [[[CLDocObject alloc] init] autorelease];
            o->page = page;
            o->number = [f[0] intValue];
            o->kind = [f[1] copy];
            o->rect = span(NSMakePoint([f[2] doubleValue], [f[3] doubleValue]), NSMakePoint([f[4] doubleValue], [f[5] doubleValue]));
            o->color = [hexColor(f[6]) retain];
            o->width = [f[7] doubleValue];
            o->flags = [f[8] intValue];
            o->text = [plain(f[9]) copy];
            NSMutableArray *c = [NSMutableArray array];
            for (NSUInteger i = 10; i < [f count]; i++)
                [c addObject:plain(f[i])];
            o->choices = [c copy];
            [a addObject:o];
            if (_chosen && _chosen->page == page && _chosen->number == o->number) {
                [_chosen release];
                _chosen = [o retain];
                if (_grip < 0)
                    _ghost = o->rect;
            }
        }
        _objects[@(page)] = a;
        [self setNeedsDisplay:YES];
        [self say];
    }];
}

// ---- zeichnen ----

- (void)drawPage:(int)i dirty:(NSRect)dirty
{
    NSRect r = [self rectOf:i];
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    BOOL dark = PDDark();

    for (int k = 4; k > 0; k--) {                       // Schatten, in jedem Erscheinungsbild gleich billig
        [[NSColor colorWithCalibratedWhite:0 alpha:dark ? .10 : .035] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(NSInsetRect(r, -k, -k), 0, 1) xRadius:k + 1 yRadius:k + 1] fill];
    }
    [[NSColor whiteColor] setFill];
    NSRectFill(r);
    CGContextSaveGState(c);
    CGContextClipToRect(c, NSRectToCGRect(r));
    for (CLDocTile *t in _tiles[@(i)]) {
        CGFloat kx = NSWidth(r) / t->w, ky = NSHeight(r) / t->h;
        NSRect q = NSMakeRect(NSMinX(r) + t->x * kx, NSMinY(r) + t->y * ky, t->tw * kx, t->th * ky);

        if (!NSIntersectsRect(q, dirty))
            continue;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, 0, NSMaxY(q));
        CGContextScaleCTM(c, 1, -1);
        CGContextDrawImage(c, CGRectMake(NSMinX(q), 0, NSWidth(q), NSHeight(q)), t->image);
        CGContextRestoreGState(c);
    }
    // Treffer und Auswahl: wie mit dem Textmarker, die Schrift bleibt lesbar
    CGContextSetBlendMode(c, kCGBlendModeMultiply);
    for (NSUInteger k = 0; k < [_hits count]; k++)
        if ([_hits[k][@"p"] intValue] == i) {
            [((NSInteger)k == _hit ? hexColor(@"ffb340") : hexColor(@"ffee99")) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect([self rect:[_hits[k][@"r"] rectValue] on:i], -1.5, -1) xRadius:3 yRadius:3] fill];
        }
    [[CLAccent() blendedColorWithFraction:.62 ofColor:[NSColor whiteColor]] setFill];
    for (NSValue *v in _picked[@(i)][@"q"])
        [[NSBezierPath bezierPathWithRect:[self rect:[v rectValue] on:i]] fill];
    CGContextRestoreGState(c);
}
static NSRect gripRect(NSRect r, int g)         // 1 bis 8, von links oben im Uhrzeigersinn
{
    CGFloat x = g == 1 || g == 8 || g == 7 ? NSMinX(r) : g == 2 || g == 6 ? NSMidX(r) : NSMaxX(r);
    CGFloat y = g <= 3 ? NSMinY(r) : g == 4 || g == 8 ? NSMidY(r) : NSMaxY(r);

    return NSMakeRect(x - GRIP / 2., y - GRIP / 2., GRIP, GRIP);
}
- (BOOL)fixed:(CLDocObject *)o          // Textmarkierungen hängen am Text, Notizen haben keine Größe
{
    return [@[ @"highlight", @"underline", @"strikeout", @"squiggly" ] containsObject:o->kind];
}
- (void)drawChosen
{
    NSRect r = NSInsetRect([self rect:_grip >= 0 ? _ghost : _chosen->rect on:_chosen->page], -3, -3);
    NSBezierPath *p = [NSBezierPath bezierPathWithRect:r];
    CGFloat dash[2] = { 4, 3 };

    [p setLineWidth:1.2];
    if (_grip >= 0)
        [p setLineDash:dash count:2 phase:0];
    [CLAccent() setStroke];
    [p stroke];
    if ([self fixed:_chosen] || [_chosen->kind isEqualToString:@"note"] || _grip >= 0)
        return;
    for (int g = 1; g <= 8; g++) {
        NSBezierPath *o = [NSBezierPath bezierPathWithOvalInRect:gripRect(r, g)];

        [[NSColor whiteColor] setFill];
        [o fill];
        [o setLineWidth:1.6];
        [CLAccent() setStroke];
        [o stroke];
    }
}
- (void)drawStroke                      // was gerade entsteht
{
    NSPoint a = _down, b = _last;
    NSRect r = span(a, b);
    NSBezierPath *p = [NSBezierPath bezierPath];

    [p setLineWidth:MAX(1, lineWidth * _scale)];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [p setLineJoinStyle:NSRoundLineJoinStyle];
    [_colors[@(tool)] setStroke];
    switch (tool) {
    case CLToolInk:
        for (NSUInteger i = 0; i < [_stroke count]; i++)
            i ? [p lineToPoint:[_stroke[i] pointValue]] : [p moveToPoint:[_stroke[0] pointValue]];
        break;
    case CLToolRect: [p appendBezierPathWithRect:r]; break;
    case CLToolOval: [p appendBezierPathWithOvalInRect:r]; break;
    case CLToolLine: case CLToolArrow:
        [p moveToPoint:a];
        [p lineToPoint:b];
        if (tool == CLToolArrow) {
            CGFloat w = atan2(b.y - a.y, b.x - a.x), l = 6 + 3 * lineWidth * _scale;

            [p moveToPoint:NSMakePoint(b.x - l * cos(w - .5), b.y - l * sin(w - .5))];
            [p lineToPoint:b];
            [p lineToPoint:NSMakePoint(b.x - l * cos(w + .5), b.y - l * sin(w + .5))];
        }
        break;
    case CLToolText:
        [p setLineWidth:1];
        [p appendBezierPathWithRect:r];
        break;
    case CLToolRedact:
        [[NSColor colorWithCalibratedWhite:0 alpha:.72] setFill];
        [NSBezierPath fillRect:r];
        return;
    default: return;
    }
    [p stroke];
}
- (NSRect)scroller                      // der schwebende Balken rechts, leer: alles passt
{
    NSRect r = [self room];
    CGFloat all = [self height], h;

    if (all <= NSHeight(r) + 1)
        return NSZeroRect;
    h = MAX(36, (NSHeight(r) - 8) * NSHeight(r) / all);
    return NSMakeRect(NSMaxX(r) - 11, NSMinY(r) + 4 + (NSHeight(r) - 8 - h) * _off.y / (all - NSHeight(r)), 7, h);
}
- (void)drawRect:(NSRect)dirty
{
    BOOL dark = PDDark();

    [paper ?: (dark ? hexColor(@"1b1a1f") : hexColor(@"e7e5ec")) setFill];
    NSRectFill(dirty);
    if (!_n)
        return;
    for (int i = [self pageNear:NSMinY(dirty) - GAP]; i < _n && NSMinY([self rectOf:i]) < NSMaxY(dirty) + GAP; i++)
        [self drawPage:i dirty:dirty];
    if (_chosen != nil && _editScroll == nil)
        [self drawChosen];
    if (_stroke != nil)
        [self drawStroke];
    if (_editScroll != nil) {           // Rahmen um das, worin man gerade schreibt
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect([_editScroll frame], -2, -2) xRadius:4 yRadius:4];

        [[CLAccent() colorWithAlphaComponent:.85] setStroke];
        [p setLineWidth:2];
        [p stroke];
    }
    NSRect s = [self scroller];
    if (NSHeight(s) > 0) {
        [[NSColor colorWithCalibratedWhite:dark ? 1 : 0 alpha:_bar ? .5 : .28] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:s xRadius:3.5 yRadius:3.5] fill];
    }
    [self request];
}

// ---- Text auswählen ----

- (void)clearPick
{
    [_picked removeAllObjects];
    [self setNeedsDisplay:YES];
}
- (void)pick                            // von _from auf _fromPage bis _to auf _toPage; immer nur eine Anfrage unterwegs, die letzte zählt
{
    int a = _fromPage, b = _toPage;
    NSPoint p = _from, q = _to;

    if (_picking) {
        _again = YES;
        return;
    }
    if (a > b || (a == b && p.y > q.y && _mode == 0)) {
        int t = a;
        NSPoint s = p;

        a = b, b = t, p = q, q = s;
    }
    a = MAX(a, b - 60);
    NSMutableDictionary *new = [NSMutableDictionary dictionary];
    _picking = YES;
    for (int i = a; i <= b; i++) {
        NSSize s = [_doc sizeOfPage:i];
        NSPoint u = i == a ? p : NSZeroPoint, v = i == b ? q : NSMakePoint(s.width, s.height);

        [_doc ask:@[ @"select", @(i), @(u.x), @(u.y), @(v.x), @(v.y), @(_mode) ] done:^(NSArray *lines, NSString *answer) {
            NSMutableArray *quads = [NSMutableArray array];

            for (NSString *l in lines) {
                NSArray *f = [l componentsSeparatedByString:@" "];

                if ([f count] >= 4)
                    [quads addObject:[NSValue valueWithRect:span(NSMakePoint([f[0] doubleValue], [f[1] doubleValue]), NSMakePoint([f[2] doubleValue], [f[3] doubleValue]))]];
            }
            if ([quads count])
                new[@(i)] = @{ @"q": quads, @"t": [answer hasPrefix:@"text\t"] ? plain([answer substringFromIndex:5]) : @"" };
            if (i < b)
                return;
            _picking = NO;
            if (_again) {
                _again = NO;
                [self pick];
            }
            [_picked setDictionary:new];
            [self setNeedsDisplay:YES];
            if (tool >= CLToolHighlight && tool <= CLToolStrikeout && !_picking && _down.x < 0)
                [self markPicked];
            [self say];
        }];
    }
}
- (NSString *)selectedText
{
    NSMutableArray *a = [NSMutableArray array];

    for (NSNumber *k in [[_picked allKeys] sortedArrayUsingSelector:@selector(compare:)])
        [a addObject:_picked[k][@"t"]];
    return [a componentsJoinedByString:@"\n"];
}
- (IBAction)copy:(id)sender
{
    NSString *s = [self selectedText];

    if (![s length] && _chosen)
        s = _chosen->text;
    if (![s length]) {
        NSBeep();
        return;
    }
    [[NSPasteboard generalPasteboard] declareTypes:@[ NSStringPboardType ] owner:nil];
    [[NSPasteboard generalPasteboard] setString:s forType:NSStringPboardType];
}
- (IBAction)selectAll:(id)sender
{
    if (!_n)
        return;
    NSSize s = [_doc sizeOfPage:_n - 1];

    _mode = 0;
    _fromPage = 0;
    _from = NSZeroPoint;
    _toPage = _n - 1;
    _to = NSMakePoint(s.width, s.height);
    [self pick];
}

// ---- Suche ----

- (void)find:(NSString *)text
{
    [_needle release];
    _needle = [text copy];
    _hit = -1;
    [_hits release];
    _hits = nil;
    [self setNeedsDisplay:YES];
    if (![text length]) {
        [self say];
        return;
    }
    [_doc ask:@[ @"search", text ] done:^(NSArray *lines, NSString *answer) {
        NSMutableArray *a = [NSMutableArray array];
        int here = [self currentPage];

        if (![text isEqualToString:_needle])
            return;
        for (NSString *l in lines) {
            NSArray *f = [l componentsSeparatedByString:@" "];

            if ([f count] >= 5)
                [a addObject:@{ @"p": @([f[0] intValue]), @"r": [NSValue valueWithRect:span(NSMakePoint([f[1] doubleValue], [f[2] doubleValue]), NSMakePoint([f[3] doubleValue], [f[4] doubleValue]))] }];
        }
        [_hits release];
        _hits = [a copy];
        for (NSUInteger i = [a count]; i-- > 0;)
            if ([a[i][@"p"] intValue] >= here)
                _hit = (NSInteger)i - 1;
        [self findNext:1];
    }];
}
- (void)findNext:(int)step
{
    NSInteger n = (NSInteger)[_hits count];

    if (n) {
        _hit = ((_hit + step) % n + n) % n;
        [self goToPage:[_hits[_hit][@"p"] intValue] rect:[_hits[_hit][@"r"] rectValue]];
    }
    [self setNeedsDisplay:YES];
    [self say];
}

// ---- bearbeiten ----

- (void)edit:(NSArray *)fields page:(int)page { [self edit:fields page:page then:nil]; }
- (void)edit:(NSArray *)fields page:(int)page then:(void (^)(NSString *answer))then
{
    int n = _n;

    [_doc ask:fields done:^(NSArray *lines, NSString *answer) {
        if (![answer hasPrefix:@"ok"]) {
            NSBeep();
            return;
        }
        if (then)
            then(answer);
        BOOL all = page < 0 || ([@[ @"undo", @"redo" ] containsObject:fields[0]]) || ([answer hasPrefix:@"ok "] && [@[ @"rotate", @"remove", @"move", @"insert", @"blank" ] containsObject:fields[0]] && [[answer substringFromIndex:3] intValue] != n);
        if (all) {
            [self choose:nil];
            [self clearPick];
            [_doc reloadPages];         // meldet sich mit changed, dann reload
            [self refresh:-1];
        } else
            [self refresh:page];
        if ([delegate respondsToSelector:@selector(pagesEdited:)])
            [delegate pagesEdited:self];
    }];
}
- (void)choose:(CLDocObject *)o
{
    if (o == _chosen)
        return;
    [_chosen release];
    _chosen = [o retain];
    _ghost = o ? o->rect : NSZeroRect;
    [self setNeedsDisplay:YES];
    [self say];
}
- (void)addKind:(NSString *)kind page:(int)page geometry:(NSString *)g text:(NSString *)text width:(CGFloat)w
{
    NSColor *c = _colors[@(tool)];

    [self edit:@[ @"add", @(page), kind, hexOf(c), @(w), @1, g, text ?: @"" ] page:page then:^(NSString *answer) {
        if (![answer hasPrefix:@"ok "] || [kind isEqualToString:@"highlight"] || [kind isEqualToString:@"underline"] || [kind isEqualToString:@"strikeout"] || tool == CLToolInk)
            return;
        // das Neue gleich gewählt, damit Farbe und Größe sich darauf beziehen
        CLDocObject *o = [[[CLDocObject alloc] init] autorelease];
        o->page = page;
        o->number = [[answer substringFromIndex:3] intValue];
        o->kind = [kind copy];
        o->color = [c retain];
        [self choose:o];
    }];
}
- (NSString *)geometry:(NSRect)r { return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", NSMinX(r), NSMinY(r), NSMaxX(r), NSMaxY(r)]; }
- (void)markPicked                      // die Auswahl hervorheben, unterstreichen, durchstreichen
{
    NSString *kind = tool == CLToolHighlight ? @"highlight" : tool == CLToolUnderline ? @"underline" : @"strikeout";

    for (NSNumber *k in _picked) {
        NSMutableArray *a = [NSMutableArray array];

        for (NSValue *v in _picked[k][@"q"])
            [a addObject:[self geometry:[v rectValue]]];
        if ([a count])
            [self addKind:kind page:[k intValue] geometry:[a componentsJoinedByString:@";"] text:nil width:0];
    }
    [self clearPick];
}
- (void)setTool:(CLTool)t
{
    [self endEditing];
    tool = t;
    [_stroke release];
    _stroke = nil;
    if (t != CLToolPlace) {
        [_placing release];
        _placing = nil;
        [_ink release];
        _ink = nil;
    }
    if (t != CLToolSelect)
        [self choose:nil];
    if (t >= CLToolHighlight && t <= CLToolStrikeout && [_picked count]) {      // erst ausgewählt, dann das Werkzeug: gilt sofort und nur einmal
        [self markPicked];
        tool = CLToolSelect;
    }
    [[self window] invalidateCursorRectsForView:self];
    [self say];
}
- (void)place:(NSString *)picture
{
    [_placing release];
    _placing = [picture copy];
    self.tool = CLToolPlace;
}
- (void)placeInk:(NSArray *)strokes
{
    [_ink release];
    _ink = [strokes copy];
    self.tool = CLToolPlace;
}
- (void)change:(NSString *)what to:(NSString *)value
{
    if (_chosen)
        [self edit:@[ @"change", @(_chosen->page), @(_chosen->number), what, value ] page:_chosen->page];
}
- (IBAction)delete:(id)sender
{
    if (_chosen == nil || [_chosen->kind hasPrefix:@"field"]) {
        NSBeep();
        return;
    }
    CLDocObject *o = [[_chosen retain] autorelease];

    [self choose:nil];
    [self edit:@[ @"delete", @(o->page), @(o->number) ] page:o->page];
}
- (CLDocObject *)objectAt:(NSPoint)p page:(int)page
{
    NSPoint on = [self point:p on:page];
    CGFloat slack = 4 / _scale;

    for (CLDocObject *o in [_objects[@(page)] reverseObjectEnumerator])
        if (NSPointInRect(on, NSInsetRect(o->rect, -slack, -slack)))
            return o;
    return nil;
}

// Schreiben auf der Seite: ein Textfeld genau dort, wo der Text hinkommt
- (void)placeEditor
{
    [_editScroll setFrame:[self editorFrame]];
}
- (NSRect)editorFrame                   // ein Zettel am Rand rückt so weit herein, dass man ihn ganz sieht
{
    NSRect r = NSInsetRect([self rect:_editRect on:_editPage], -3, -3), b = [self bounds];

    if (_editNote)
        r.origin = NSMakePoint(MAX(8, MIN(NSMinX(r), NSMaxX(b) - NSWidth(r) - 16)), MIN(NSMinY(r), MAX(top + 8, NSMaxY(b) - bottom - NSHeight(r) - 8)));
    return r;
}
- (void)beginEditing:(CLDocObject *)o page:(int)page rect:(NSRect)r
{
    BOOL field = o && [o->kind hasPrefix:@"field"], note = (o && [o->kind isEqualToString:@"note"]) || (!o && tool == CLToolNote);
    NSColor *ink = field || note ? [NSColor blackColor] : o ? o->color : _colors[@(tool)], *plain = [ink colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    BOOL light = plain && [plain redComponent] * .3 + [plain greenComponent] * .6 + [plain blueComponent] * .1 > .72;
    CGFloat size = field ? MAX(6, MIN(12, NSHeight(r) * .62)) : note ? 12 / _scale * 1.1 : o && o->width > 0 ? o->width : fontSize;

    CGFloat wide = NSWidth(r);          // so breit aufgezogen

    [self endEditing];
    _editPage = page;
    _edited = [o retain];
    if (note)
        r.size = NSMakeSize(210 / _scale, 96 / _scale);
    else if (!field) {
        r.size.width = MAX(NSWidth(r), 120 / MAX(_scale, .5));
        r.size.height = MAX(NSHeight(r), size * 1.6);
    }
    _drawnWide = o || note ? 0 : MAX(fontSize, wide);
    _editRect = r;
    _editNote = note;
    _editScroll = [[NSScrollView alloc] initWithFrame:[self editorFrame]];
    [_editScroll setBorderType:NSNoBorder];
    // neuer Text steht ohne Grund auf der Seite; sonst muss der alte Wortlaut darunter verschwinden
    [_editScroll setDrawsBackground:o || note];
    [[_editScroll contentView] setDrawsBackground:o || note];
    [_editScroll setBackgroundColor:note ? hexColor(@"fff3b0") : light ? hexColor(@"3a3a3c") : [NSColor whiteColor]];
    _editor = [[[CLWriter alloc] initWithFrame:[[_editScroll contentView] bounds]] autorelease];
    [_editor setDelegate:self];
    [_editor setRichText:NO];
    [_editor setAllowsUndo:YES];
    [_editor setFont:[NSFont fontWithName:o && o->face ? o->face : @"Helvetica" size:size * _scale] ?: [NSFont systemFontOfSize:size * _scale]];
    [_editor setTextColor:ink];
    [_editor setInsertionPointColor:ink ?: [NSColor blackColor]];
    [_editor setDrawsBackground:o || note];
    [_editor setBackgroundColor:[_editScroll backgroundColor]];
    [_editor setTextContainerInset:NSMakeSize(1, field ? MAX(0, (NSHeight(r) * _scale - size * _scale * 1.25) / 2) : 2)];
    [_editor setString:o ? o->text : @""];
    [_editScroll setDocumentView:_editor];
    [self addSubview:_editScroll];
    [self textDidChange:(id _Nonnull)nil];
    [[self window] makeFirstResponder:_editor];
    if (field)
        [_editor selectAll:nil];
    [self setNeedsDisplay:YES];
}
- (void)textDidChange:(NSNotification *)n        // das Schreibfeld wächst mit seinem Text, erst nach rechts, dann nach unten
{
    NSDictionary *look = _editor ? @{ NSFontAttributeName: [_editor font] } : nil;
    CGFloat size = fontSize, widest = 0, rows = 0, most;

    if (_editor == nil || (_edited && [_edited->kind hasPrefix:@"field"]) || _editNote)
        return;
    if (_edited && _edited->width > 0)
        size = _edited->width;
    most = MAX(40, [_doc sizeOfPage:_editPage].width - NSMinX(_editRect) - 6);
    for (NSString *l in [[_editor string] componentsSeparatedByString:@"\n"]) {
        CGFloat w = ([l sizeWithAttributes:look].width + 14) / _scale + size * .4;       // 14: die Ränder des Schreibfelds

        widest = MAX(widest, w);
        rows += MAX(1, ceil(w / most));
    }
    _editRect.size.width = MAX(NSWidth(_editRect), MIN(widest, most));
    _editRect.size.height = MAX(NSHeight(_editRect), rows * size * 1.35 + 6 / _scale);
    NSRect was = [_editScroll frame];

    [self placeEditor];
    [_editor setFrameSize:[[_editScroll contentView] bounds].size];
    if (!NSEqualRects(was, [_editScroll frame]))        // der Rahmen darum wächst mit
        [self setNeedsDisplayInRect:NSInsetRect(NSUnionRect(was, [_editScroll frame]), -5, -5)];
}
// eine Textzeile, die schon im Dokument steht: ihr Text kommt in dasselbe Schreibfeld, danach schreibt der Prozess sie neu
- (void)wordsAt:(NSPoint)at page:(int)page
{
    [_doc ask:@[ @"line", @(page), @(at.x), @(at.y) ] done:^(NSArray *lines, NSString *answer) {
        NSArray *f = [answer componentsSeparatedByString:@" "];

        if (tool != CLToolWords || _editScroll)
            return;
        if ([f count] < 10 || ![f[0] isEqualToString:@"line"]) {
            NSBeep();
            return;
        }
        CLDocObject *o = [[[CLDocObject alloc] init] autorelease];
        NSString *style = f[8];
        BOOL bold = [style rangeOfString:@"b"].length, italic = [style rangeOfString:@"i"].length, mono = [style rangeOfString:@"m"].length, serif = [style rangeOfString:@"s"].length;
        NSString *base = mono ? @"Courier" : serif ? @"Times" : @"Helvetica", *slant = mono || !serif ? @"Oblique" : @"Italic";

        o->page = page;
        o->kind = @"line";
        o->rect = span(NSMakePoint([f[1] doubleValue], [f[2] doubleValue]), NSMakePoint([f[3] doubleValue], [f[4] doubleValue]));
        o->width = [f[6] doubleValue];
        o->color = [hexColor(f[7]) retain];
        o->face = [(bold || italic ? [NSString stringWithFormat:@"%@-%@%@", base, bold ? @"Bold" : @"", italic ? slant : @""] : serif && !mono ? @"Times-Roman" : base) copy];
        o->text = [plain([[f subarrayWithRange:NSMakeRange(9, [f count] - 9)] componentsJoinedByString:@" "]) copy];
        _wordsAt = at;
        [self beginEditing:o page:page rect:NSOffsetRect(o->rect, 0, MIN(0, [f[5] doubleValue] - o->width * 1.02 - NSMinY(o->rect)))];
        [_editor selectAll:nil];
    }];
}
- (void)endEditing
{
    if (_editScroll == nil)
        return;
    NSString *s = [[[_editor string] copy] autorelease];
    CLDocObject *o = [_edited autorelease];
    NSScrollView *scroll = [_editScroll autorelease];
    BOOL had = [[self window] firstResponder] == (NSResponder *)_editor;
    int page = _editPage;
    NSRect r = _editRect;
    CLTool was = tool;

    _edited = nil;
    _editScroll = nil;
    [_editor setDelegate:nil];
    _editor = nil;
    [scroll removeFromSuperview];
    if (had)
        [[self window] makeFirstResponder:self];
    [self setNeedsDisplay:YES];
    if (o && [o->kind isEqualToString:@"line"]) {
        if (![s isEqualToString:o->text])
            [self edit:@[ @"retype", @(page), @(_wordsAt.x), @(_wordsAt.y), s ] page:page];
    } else if (o && [o->kind hasPrefix:@"field"]) {
        if (![s isEqualToString:o->text])
            [self edit:@[ @"field", @(page), @(o->number), s ] page:page];
    } else if (o) {
        if (![s isEqualToString:o->text])
            [self edit:@[ @"change", @(page), @(o->number), @"text", s ] page:page];
    } else if ([[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length]) {
        if (was == CLToolNote)
            [self addKind:@"note" page:page geometry:[self geometry:NSMakeRect(NSMinX(r), NSMinY(r), 20, 20)] text:s width:0];
        else                            // die Sitzung macht das Feld so groß wie nötig
            [self addKind:@"text" page:page geometry:[self geometry:NSMakeRect(NSMinX(r), NSMinY(r), _drawnWide, fontSize)] text:s width:fontSize];
        tool = CLToolSelect;
        [self say];
    }
}
- (BOOL)textView:(NSTextView *)v doCommandBySelector:(SEL)sel
{
    BOOL many = _edited == nil || !([_edited->kind hasPrefix:@"field"] || [_edited->kind isEqualToString:@"line"]) || _edited->flags & 2;

    if (sel == @selector(cancelOperation:)) {
        if (_edited)                    // zurück zum alten Wortlaut; ein neuer Text bleibt stehen
            [_editor setString:_edited->text];
        [self endEditing];
        return YES;
    }
    if (sel == @selector(insertNewline:) && !many) {
        [self endEditing];
        return YES;
    }
    if ((sel == @selector(insertTab:) || sel == @selector(insertBacktab:)) && _edited && [_edited->kind hasPrefix:@"field"]) {
        CLDocObject *was = [[_edited retain] autorelease], *next = nil;         // weiter ins nächste Feld
        NSArray *all = _objects[@(was->page)];
        NSInteger n = (NSInteger)[all count], step = sel == @selector(insertTab:) ? 1 : -1, at = 0;

        for (NSInteger i = 0; i < n; i++)
            if (((CLDocObject *)all[i])->number == was->number)
                at = i;
        for (NSInteger i = 1; i < n && !next; i++) {
            CLDocObject *o = all[((at + step * i) % n + n) % n];
            next = [o->kind isEqualToString:@"field-text"] && !(o->flags & 1) ? o : nil;
        }
        [next retain];
        [self endEditing];
        if (next)
            [self beginEditing:next page:next->page rect:next->rect];
        [next release];
        return YES;
    }
    return NO;
}
- (void)pickChoice:(NSMenuItem *)item
{
    CLDocObject *o = [item representedObject];

    [self edit:@[ @"field", @(o->page), @(o->number), [item title] ] page:o->page];
}
- (void)useField:(CLDocObject *)o event:(NSEvent *)e
{
    if (o->flags & 1) {
        NSBeep();
    } else if ([o->kind isEqualToString:@"field-text"]) {
        [self beginEditing:o page:o->page rect:o->rect];
    } else if ([o->kind isEqualToString:@"field-choice"]) {
        NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];

        for (NSString *s in o->choices) {
            NSMenuItem *i = [m addItemWithTitle:s action:@selector(pickChoice:) keyEquivalent:@""];

            [i setTarget:self];
            [i setRepresentedObject:o];
            [i setState:[s isEqualToString:o->text]];
        }
        if ([m numberOfItems])
            [NSMenu popUpContextMenu:m withEvent:e forView:self];
    } else
        [self edit:@[ @"field", @(o->page), @(o->number), @"" ] page:o->page];
}

// ---- Maus und Tasten ----

- (NSDictionary *)linkAt:(NSPoint)p
{
    int page = _n ? [self pageNear:p.y] : 0;

    for (NSDictionary *l in _n ? _links[@(page)] : nil)
        if (NSPointInRect(p, [self rect:[l[@"r"] rectValue] on:page]))
            return l;
    return nil;
}
// Rechtsklick: im Vorschaufenster der einzige Weg zu Kopieren, denn dort bleibt die Tastatur beim Dateimanager
- (NSMenu *)menuForEvent:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSMenu *m = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    int page = _n ? [self pageNear:p.y] : 0;

    if (!_n || p.y < top)
        return nil;
    [self endEditing];
    if (editable) {
        CLDocObject *o = [self objectAt:p page:page];

        if (o && ![o->kind hasPrefix:@"field"]) {
            [self clearPick];
            [self choose:o];
            if ([o->text length])
                [[m addItemWithTitle:NSLocalizedString(@"Copy", @"") action:@selector(copy:) keyEquivalent:@""] setTarget:self];
            [[m addItemWithTitle:NSLocalizedString(@"Delete", @"") action:@selector(delete:) keyEquivalent:@""] setTarget:self];
            return m;
        }
    }
    if (![_picked count] && NSPointInRect(p, [self rectOf:page])) {     // ohne Auswahl das Wort unter dem Zeiger
        _mode = 1;
        _fromPage = _toPage = page;
        _from = _to = [self point:p on:page];
        [self pick];
    }
    [[m addItemWithTitle:NSLocalizedString(@"Copy", @"") action:@selector(copy:) keyEquivalent:@""] setTarget:self];
    [[m addItemWithTitle:NSLocalizedString(@"Select All", @"") action:@selector(selectAll:) keyEquivalent:@""] setTarget:self];
    return m;
}
- (void)mouseMoved:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    if (!NSPointInRect(p, [self bounds]) || p.y < top)
        return;
    if (tool == CLToolSelect && [self linkAt:p])
        [[NSCursor pointingHandCursor] set];
    else if ((tool >= CLToolHighlight && tool <= CLToolStrikeout) || tool == CLToolWords)
        [[NSCursor IBeamCursor] set];
    else if (tool != CLToolSelect)
        [[NSCursor crosshairCursor] set];
    else
        [[NSCursor arrowCursor] set];
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSRect s = NSInsetRect([self scroller], -6, 0);

    [self endEditing];
    [[self window] makeFirstResponder:self];
    _moved = NO;
    _grip = -1;
    if (!_n)
        return;
    if (NSHeight(s) > 0 && p.x >= NSMinX(s)) {
        NSRect r = [self room];

        if (!NSPointInRect(p, s)) {             // Klick daneben: die Stelle dort
            _barFrom = NSHeight(s) / 2;
            [self scrollTo:NSMakePoint(_off.x, (p.y - NSMinY(r) - 4 - _barFrom) / MAX(1, NSHeight(r) - 8 - NSHeight(s)) * ([self height] - NSHeight(r)))];
        } else
            _barFrom = p.y - NSMinY(s);
        _bar = YES;
        [self setNeedsDisplay:YES];
        return;
    }
    int page = [self pageNear:p.y];
    BOOL on = NSPointInRect(p, [self rectOf:page]);
    _down = _last = p;
    _fromPage = _toPage = page;
    _from = _to = [self point:p on:page];
    if (!on && tool == CLToolSelect && _chosen == nil && [delegate respondsToSelector:@selector(pages:clicked:)]) {
        [self clearPick];
        [delegate pages:self clicked:e];
        return;
    }
    if (editable && tool == CLToolSelect) {
        if (_chosen && ![self fixed:_chosen]) {
            NSRect r = NSInsetRect([self rect:_chosen->rect on:_chosen->page], -3, -3);

            for (int g = 1; g <= 8 && ![_chosen->kind isEqualToString:@"note"]; g++)
                if (NSPointInRect(p, NSInsetRect(gripRect(r, g), -3, -3)))
                    _grip = g;
            if (_grip < 0 && NSPointInRect(p, r))
                _grip = 0;
            _ghost = _chosen->rect;
        }
        if (_grip < 0) {
            CLDocObject *o = [self objectAt:p page:page];

            if (o && [o->kind hasPrefix:@"field"]) {
                [self choose:nil];
                [self useField:o event:e];
                _down.x = -1;
                return;
            }
            [self choose:o];
            if (o && ![self fixed:o]) {
                _grip = 0;
                _ghost = o->rect;
            }
        }
        if (_chosen) {
            [self clearPick];
            if ([e clickCount] == 2 && ([_chosen->kind isEqualToString:@"text"] || [_chosen->kind isEqualToString:@"note"])) {
                _grip = -1;
                [self beginEditing:_chosen page:_chosen->page rect:_chosen->rect];
            }
            return;
        }
    }
    switch (tool) {
    case CLToolInk: case CLToolRect: case CLToolOval: case CLToolLine: case CLToolArrow: case CLToolText: case CLToolRedact:
        [_stroke release];
        _stroke = [[NSMutableArray alloc] initWithObjects:[NSValue valueWithPoint:p], nil];
        return;
    case CLToolNote:
        [self beginEditing:nil page:page rect:NSMakeRect(_from.x, _from.y, 0, 0)];
        return;
    case CLToolPlace: return;
    case CLToolWords:
        _down.x = -1;
        [self wordsAt:_from page:page];
        return;
    default: break;
    }
    _mode = [e clickCount] > 2 ? 2 : [e clickCount] == 2 ? 1 : 0;
    if (_mode)
        [self pick];
    else
        [self clearPick];
}
- (void)mouseDragged:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    if (_bar) {
        NSRect r = [self room], s = [self scroller];

        [self scrollTo:NSMakePoint(_off.x, (p.y - _barFrom - NSMinY(r) - 4) / MAX(1, NSHeight(r) - 8 - NSHeight(s)) * ([self height] - NSHeight(r)))];
        return;
    }
    if (!_n || _down.x < 0)
        return;
    if (hypot(p.x - _down.x, p.y - _down.y) > 3)
        _moved = YES;
    if (!_moved)
        return;
    _last = p;
    if (_grip >= 0 && _chosen) {
        CGFloat dx = (p.x - _down.x) / _scale, dy = (p.y - _down.y) / _scale;
        NSRect r = _chosen->rect;

        if (_grip == 0)
            r = NSOffsetRect(r, dx, dy);
        else {
            CGFloat x0 = NSMinX(r), y0 = NSMinY(r), x1 = NSMaxX(r), y1 = NSMaxY(r);

            if (_grip == 1 || _grip == 8 || _grip == 7) x0 = MIN(x0 + dx, x1 - 4);
            if (_grip >= 3 && _grip <= 5) x1 = MAX(x1 + dx, x0 + 4);
            if (_grip <= 3) y0 = MIN(y0 + dy, y1 - 4);
            if (_grip >= 5 && _grip <= 7) y1 = MAX(y1 + dy, y0 + 4);
            if ([_chosen->kind isEqualToString:@"image"] && _grip % 2 == 1) {   // Bilder an den Ecken behalten ihr Seitenverhältnis
                CGFloat k = MAX((x1 - x0) / NSWidth(r), (y1 - y0) / NSHeight(r));

                _grip == 1 || _grip == 7 ? (x0 = x1 - NSWidth(r) * k) : (x1 = x0 + NSWidth(r) * k);
                _grip == 1 || _grip == 3 ? (y0 = y1 - NSHeight(r) * k) : (y1 = y0 + NSHeight(r) * k);
            }
            r = NSMakeRect(x0, y0, x1 - x0, y1 - y0);
        }
        _ghost = r;
        [self setNeedsDisplay:YES];
        return;
    }
    if (_stroke) {
        [_stroke addObject:[NSValue valueWithPoint:p]];
        [self setNeedsDisplay:YES];
        return;
    }
    if (tool == CLToolPlace || tool == CLToolNote)
        return;
    _toPage = [self pageNear:p.y];
    _to = [self point:p on:_toPage];
    [self pick];
    if (p.y < top + 20 || p.y > NSHeight([self bounds]) - bottom - 20)
        [self scrollTo:NSMakePoint(_off.x, _off.y + (p.y < top + 20 ? -14 : 14))];
}
- (void)finishStroke
{
    NSArray *s = [[_stroke retain] autorelease];
    NSPoint a = [self point:_down on:_fromPage], b = [self point:_last on:_fromPage];
    NSRect r = span(a, b);
    BOOL big = hypot(_last.x - _down.x, _last.y - _down.y) > 4;

    [_stroke release];
    _stroke = nil;
    [self setNeedsDisplay:YES];
    if (tool == CLToolText) {
        [self beginEditing:nil page:_fromPage rect:big ? r : NSMakeRect(a.x, a.y - fontSize * .7, 0, 0)];
        return;
    }
    if (!big)
        return;
    if (tool == CLToolRedact) {                 // bleibt gewählt, meist ist es mehr als eine Stelle
        [self edit:@[ @"redact", @(_fromPage), [self geometry:r] ] page:_fromPage];
        return;
    }
    if (tool == CLToolInk) {
        NSMutableArray *g = [NSMutableArray array];
        NSPoint was = NSMakePoint(-1e9, 0);

        for (NSUInteger i = 0; i < [s count]; i++) {            // Punkte dichter als einen halben Punkt bringen nichts
            NSPoint p = [self point:[s[i] pointValue] on:_fromPage];

            if (hypot(p.x - was.x, p.y - was.y) < .6 && i + 1 < [s count])
                continue;
            [g addObject:[NSString stringWithFormat:@"%.2f,%.2f", p.x, p.y]];
            was = p;
        }
        [self addKind:@"ink" page:_fromPage geometry:[g componentsJoinedByString:@" "] text:nil width:lineWidth];
        return;
    }
    if (tool == CLToolLine || tool == CLToolArrow)
        [self addKind:tool == CLToolLine ? @"line" : @"arrow" page:_fromPage geometry:[NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", a.x, a.y, b.x, b.y] text:nil width:lineWidth];
    else
        [self addKind:tool == CLToolRect ? @"rect" : @"oval" page:_fromPage geometry:[self geometry:r] text:nil width:lineWidth];
    tool = CLToolSelect;
    [self say];
}
- (void)drop:(int)page at:(NSPoint)c
{
    NSSize s = [_doc sizeOfPage:page];

    if (_placing) {
        NSImage *i = [[[NSImage alloc] initWithContentsOfFile:_placing] autorelease];
        NSSize z = [i size];
        CGFloat w = MIN(s.width * .4, MAX(MAX(40, s.width * .12), z.width)), h = z.width > 0 ? w * z.height / z.width : w;

        if (h > s.height * .6)
            w *= s.height * .6 / h, h = s.height * .6;
        [self addKind:@"image" page:page geometry:[self geometry:NSMakeRect(c.x - w / 2, c.y - h / 2, w, h)] text:_placing width:0];
    } else if (_ink) {                          // Unterschrift: 0…1 breit, Höhe im selben Maß
        CGFloat w = s.width * .3, high = 0;
        NSMutableArray *lines = [NSMutableArray array];

        for (NSArray *l in _ink)
            for (NSValue *v in l)
                high = MAX(high, [v pointValue].y);
        for (NSArray *l in _ink) {
            NSMutableArray *g = [NSMutableArray array];

            for (NSValue *v in l)
                [g addObject:[NSString stringWithFormat:@"%.2f,%.2f", c.x + ([v pointValue].x - .5) * w, c.y + ([v pointValue].y - high / 2) * w]];
            [lines addObject:[g componentsJoinedByString:@" "]];
        }
        [self addKind:@"ink" page:page geometry:[lines componentsJoinedByString:@";"] text:nil width:w / 110];
    }
    self.tool = CLToolSelect;
}
- (void)mouseUp:(NSEvent *)e
{
    if (_bar) {
        _bar = NO;
        [self setNeedsDisplay:YES];
        return;
    }
    if (!_n || _down.x < 0)
        return;
    if (_grip >= 0 && _chosen) {
        if (_moved && !NSEqualRects(_ghost, _chosen->rect)) {
            NSRect r = _ghost;

            _chosen->rect = r;
            [self change:@"rect" to:[self geometry:r]];
        }
        _grip = -1;
        [self setNeedsDisplay:YES];
        return;
    }
    if (_stroke) {
        [self finishStroke];
        return;
    }
    if (tool == CLToolPlace) {
        [self drop:_fromPage at:_from];
        return;
    }
    if (!_moved && tool == CLToolSelect && [e clickCount] == 1) {
        NSDictionary *l = [self linkAt:_down];

        if ([l[@"k"] isEqualToString:@"page"])
            [self goToPage:[l[@"to"] intValue]];
        else if (l && ([l[@"to"] hasPrefix:@"http://"] || [l[@"to"] hasPrefix:@"https://"] || [l[@"to"] hasPrefix:@"mailto:"]))
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:l[@"to"]]];
    }
    _down.x = -1;
    if (tool >= CLToolHighlight && tool <= CLToolStrikeout && !_picking && [_picked count])
        [self markPicked];
}
- (void)keyDown:(NSEvent *)e
{
    NSString *s = [e charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;
    CGFloat page = NSHeight([self room]) - 40;
    BOOL single = _n > 1 && _fit == 2;          // ganze Seiten: blättern statt rollen

    switch (c) {
    case NSUpArrowFunctionKey: [self scrollTo:NSMakePoint(_off.x, _off.y - 48)]; return;
    case NSDownArrowFunctionKey: [self scrollTo:NSMakePoint(_off.x, _off.y + 48)]; return;
    case NSLeftArrowFunctionKey: [self goToPage:[self currentPage] - 1]; return;
    case NSRightArrowFunctionKey: [self goToPage:[self currentPage] + 1]; return;
    case NSPageUpFunctionKey: single ? [self goToPage:[self currentPage] - 1] : [self scrollTo:NSMakePoint(_off.x, _off.y - page)]; return;
    case NSPageDownFunctionKey: single ? [self goToPage:[self currentPage] + 1] : [self scrollTo:NSMakePoint(_off.x, _off.y + page)]; return;
    case ' ': [self scrollTo:NSMakePoint(_off.x, _off.y + ([e modifierFlags] & NSShiftKeyMask ? -page : page))]; return;
    case NSHomeFunctionKey: [self scrollTo:NSZeroPoint]; return;
    case NSEndFunctionKey: [self scrollTo:NSMakePoint(0, 1e9)]; return;
    case NSDeleteCharacter: case NSDeleteFunctionKey: case NSBackspaceCharacter:
        if (editable && _chosen) {
            [self delete:self];
            return;
        }
        break;
    case 27:
        if (tool != CLToolSelect || _chosen || [_picked count]) {
            self.tool = CLToolSelect;
            [self choose:nil];
            [self clearPick];
            return;
        }
        break;
    }
    [super keyDown:e];
}
@end
