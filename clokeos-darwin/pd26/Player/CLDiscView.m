// CLDiscView.m - ClokeOS: siehe CLDiscView.h
#import "CLDiscView.h"
#import "CLGlass.h"
#import "CLSymbols.h"

#define ROW 32
#define L(s) NSLocalizedString(s, @"")

static NSColor *light(CGFloat alpha) { return [NSColor colorWithCalibratedWhite:1 alpha:alpha]; }

@implementation CLDiscView

+ (BOOL)isDisc:(NSString *)path
{
    BOOL folder = NO;

    if ([path hasPrefix:@"/dev/"])
        return YES;
    [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&folder];
    return folder || [@[ @"iso", @"img", @"cue", @"ifo", @"bdmv", @"mpls" ] containsObject:[[path pathExtension] lowercaseString]];
}

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]))
        _row = -1;
    return self;
}
- (void)dealloc
{
    [_face release];
    [super dealloc];
}

- (const struct cl_disc *)disc { return &_disc; }
- (BOOL)inDrive { return [_path hasPrefix:@"/dev/"]; }
- (BOOL)isCD { return _disc.kind == CL_CD; }
- (BOOL)barStays { return [self isCD] && !_disc.error[0]; }
- (NSSize)box { return [self bounds].size; }

- (NSString *)title
{
    static NSString *const kinds[] = { nil, nil, @"DVD", @"Blu-ray", @"HD DVD" };
    NSString *s = _disc.name[0] ? [NSString stringWithUTF8String:_disc.name] : nil;

    return s ?: [self isCD] ? L(@"Audio CD") : _disc.kind ? kinds[_disc.kind] : [self inDrive] ? L(@"Disc") : [[_path lastPathComponent] stringByDeletingPathExtension];
}

- (NSSize)wantedSize
{
    return [self isCD] ? NSMakeSize(420, MIN(680, 330 + 92 + ROW * MAX(4, _disc.titles))) : [self pictureSize];
}

- (void)opened
{
    memset(&_disc, 0, sizeof(_disc));
    _count = _markCount = 0;
    _row = -1;
    _scroll = 0;
    _began = [NSDate timeIntervalSinceReferenceDate];
    _poke = _began + 1;
}

// der Nutzer hat etwas getan: die Disc antwortet gleich, auch in der Pause
- (void)poke
{
    _poke = [NSDate timeIntervalSinceReferenceDate] + 1;
    [self pace];
}

- (double)rhythm
{
    BOOL playing = [self isPlaying];

    if (_media == NULL || _disc.error[0])
        return 0;
    if (_poke > [NSDate timeIntervalSinceReferenceDate] || _disc.reading)
        return 1 / 30.;
    return [self isCD] ? (playing ? .25 : 0) : !playing ? 0 : _disc.still ? 1 / 20. : 1 / 60.;
}

- (void)tick:(NSTimer *)timer
{
    struct cl_disc was = _disc;
    NSSize size = [self pictureSize];

    [super tick:timer];
    cl_disc(_media, &_disc);
    if (_disc.reading)
        [self setNeedsDisplay:YES];
    if ([self isCD] && _count != _disc.titles)
        _count = cl_titles(_media, _list, 100);
    if (_disc.kind != CL_CD)
        _markCount = _disc.menu ? 0 : cl_chapters(_media, _marks, 200);
    if (memcmp(&was, &_disc, sizeof(was)) == 0 && NSEqualSizes(size, [self pictureSize]))
        return;
    if (was.kind != _disc.kind)
        [self keepAwake];               // jetzt steht fest, ob es etwas zu sehen gibt
    if (_disc.lacks[0] && !was.lacks[0])
        _lackAt = [NSDate timeIntervalSinceReferenceDate];
    if (was.hot != _disc.hot)
        [_disc.hot ? [NSCursor pointingHandCursor] : [NSCursor arrowCursor] set];
    if (was.title != _disc.title)
        [self reveal];
    [self faded:nil];
    [self setNeedsDisplay:YES];
    [self tell];
    [self pace];
}

// ---- Bedienung ----

- (IBAction)togglePlay:(id)sender
{
    [super togglePlay:sender];
    [self poke];
}

- (void)key:(int)k
{
    if (_media == NULL)
        return;
    cl_key(_media, k);
    [self keepAwake];
    [self poke];
}

- (void)jump:(double)to
{
    if (_disc.menu || cl_info(_media)->duration <= 0)
        return;
    [super jump:to];
    [self poke];
}

- (IBAction)skipBack:(id)sender { sender ? [super skipBack:sender] : [self key:CL_PREVIOUS]; }          // aus dem Bedienfeld: nil
- (IBAction)skipForward:(id)sender { sender ? [super skipForward:sender] : [self key:CL_NEXT]; }
- (IBAction)topMenu:(id)sender { [self key:CL_MENU]; }
- (IBAction)discMenu:(id)sender { [self key:_disc.kind == CL_DVD || _disc.popup ? CL_POPUP : CL_MENU]; }
- (IBAction)goAngle:(id)sender { cl_angle(_media, (int)[sender tag]); [self poke]; }

- (void)go:(int)title chapter:(int)chapter
{
    cl_go(_media, title, chapter);
    [self keepAwake];
    [self poke];
    [self tell];
}
- (IBAction)goTitle:(id)sender { [self go:(int)[sender tag] chapter:0]; }
- (IBAction)goChapter:(id)sender { [self go:0 chapter:(int)[sender tag]]; }

- (IBAction)selectTrack:(id)sender
{
    [super selectTrack:sender];
    [self poke];
}

- (NSMenuItem *)add:(NSString *)name to:(NSMenu *)menu tag:(int)tag on:(BOOL)on action:(SEL)action
{
    NSMenuItem *i = [menu addItemWithTitle:name action:action keyEquivalent:@""];

    [i setTarget:self];
    [i setTag:tag];
    [i setState:on ? NSOnState : NSOffState];
    return i;
}

- (NSString *)nameOf:(const struct cl_title *)t
{
    return t->name[0] ? [NSString stringWithUTF8String:t->name] ?: @"?" : [NSString stringWithFormat:[self isCD] ? L(@"Track %d") : L(@"Title %d"), t->id];
}

- (void)addTitlesTo:(NSMenu *)menu
{
    struct cl_title t[100];
    int n = _media ? cl_titles(_media, t, 100) : 0;

    for (int i = 0; i < n; i++)
        [self add:t[i].duration > 0 ? [NSString stringWithFormat:@"%@ · %@", [self nameOf:&t[i]], CLClock(t[i].duration, t[i].duration >= 3600)] : [self nameOf:&t[i]]
               to:menu tag:t[i].id on:t[i].id == _disc.title action:@selector(goTitle:)];
}

- (void)addChaptersTo:(NSMenu *)menu
{
    for (int i = 0; _media && i < _markCount; i++)
        [self add:[NSString stringWithFormat:@"%@ · %@", [NSString stringWithFormat:L(@"Chapter %d"), i + 1], CLClock(_marks[i], cl_info(_media)->duration >= 3600)]
               to:menu tag:i + 1 on:i + 1 == _disc.chapter action:@selector(goChapter:)];
}

- (void)addAnglesTo:(NSMenu *)menu
{
    for (int i = 1; _disc.angles > 1 && i <= _disc.angles; i++)
        [self add:[NSString stringWithFormat:L(@"Angle %d"), i] to:menu tag:i on:i == _disc.angle action:@selector(goAngle:)];
}

- (void)sub:(NSString *)name of:(NSMenu *)menu fill:(SEL)fill atLeast:(int)min
{
    NSMenu *m = [[[NSMenu alloc] initWithTitle:name] autorelease];

    [self performSelector:fill withObject:m];
    if ([m numberOfItems] < min)
        return;
    [[menu addItemWithTitle:name action:NULL keyEquivalent:@""] setSubmenu:m];
}

- (void)addTracksTo:(NSMenu *)menu
{
    [super addTracksTo:menu];
    if ([self isCD])
        return;
    if ([menu numberOfItems])
        [menu addItem:[NSMenuItem separatorItem]];
    [self sub:L(@"Chapters") of:menu fill:@selector(addChaptersTo:) atLeast:2];
    [self sub:L(@"Titles") of:menu fill:@selector(addTitlesTo:) atLeast:2];
    [self sub:L(@"Angles") of:menu fill:@selector(addAnglesTo:) atLeast:2];
    if ([menu numberOfItems] && [[[menu itemArray] lastObject] isSeparatorItem])
        [menu removeItemAtIndex:[menu numberOfItems] - 1];
}

- (NSString *)symbolFor:(int)part
{
    switch (part) {
    case BarBack: return @"skip-back";
    case BarForward: return @"skip-forward";
    case BarMenu: return _disc.kind > CL_CD ? @"menu" : nil;
    case BarTracks: return [self isCD] ? nil : @"captions";
    }
    return [super symbolFor:part];
}

// ---- Maus und Tasten ----

- (NSRect)listRect
{
    NSRect b = [self bounds], bar = [self bar];
    CGFloat w = MIN(NSWidth(b) - 40, 560), low = NSMaxY(bar) + 12;

    return NSMakeRect(floor(NSMidX(b) - w / 2), low, w, MAX(0, NSHeight(b) - 262 - low));
}
- (NSRect)rowRect:(int)i
{
    NSRect r = [self listRect];

    return NSMakeRect(NSMinX(r), NSMaxY(r) - (i + 1) * ROW + _scroll, NSWidth(r), ROW);
}
- (int)rowAt:(NSPoint)p
{
    for (int i = 0; [self isCD] && NSPointInRect(p, [self listRect]) && i < _count; i++)
        if (NSPointInRect(p, [self rowRect:i]))
            return i;
    return -1;
}
- (void)scrollTo:(CGFloat)y
{
    CGFloat to = MAX(0, MIN(y, _count * ROW - NSHeight([self listRect])));

    if (to == _scroll)
        return;
    _scroll = to;
    [self setNeedsDisplay:YES];
}
- (void)reveal                              // der laufende Titel bleibt zu sehen
{
    CGFloat high = NSHeight([self listRect]);

    for (int i = 0; [self isCD] && i < _count; i++)
        if (_list[i].id == _disc.title)
            [self scrollTo:MAX(MIN(_scroll, i * ROW), (i + 1) * ROW - high)];
}
- (void)setFrameSize:(NSSize)size
{
    [super setFrameSize:size];
    [self scrollTo:_scroll];
}

// wo die Maus im Bild steht, von oben links, 0 bis 1
- (NSPoint)onDisc:(NSPoint)p
{
    NSRect f = [self filmRect];

    return NSWidth(f) > 0 ? NSMakePoint((p.x - NSMinX(f)) / NSWidth(f), (NSMaxY(f) - p.y) / NSHeight(f)) : NSMakePoint(-1, -1);
}

- (BOOL)takesMouse:(NSPoint)inWindow
{
    NSPoint p = [self convertPoint:inWindow fromView:nil], q;
    NSRect b = [self bounds];
    int row = [self rowAt:p];

    if (row != _row) {
        _row = row;
        [self setNeedsDisplay:YES];
    }
    if (!_disc.menu)
        return NO;
    // Im Menü gehört die Maus der Disc. Ampel und Bedienfeld kommen erst am oberen und unteren Rand, sonst lägen sie auf ihren Knöpfen
    if (p.y > NSMaxY(b) - (_alpha > 0 ? 52 : 24) || p.y < NSMinY(b) + 24 || (_alpha > 0 && NSPointInRect(p, NSInsetRect([self bar], -14, -20))))
        return NO;
    q = [self onDisc:p];
    cl_point(_media, q.x, q.y, false);
    [self poke];
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil], q = [self onDisc:p];
    int row = [self rowAt:p];

    if (_media != NULL && !(_alpha > .5 && NSPointInRect(p, [self bar]))) {
        if (_disc.menu) {
            cl_point(_media, q.x, q.y, true);
            [self keepAwake];
            [self poke];
            if (_disc.hot)
                return;
        } else if (row >= 0) {
            [self go:_list[row].id chapter:0];
            return;
        }
    }
    [super mouseDown:event];
}

- (void)scrollWheel:(NSEvent *)event
{
    if ([self isCD] && _count * ROW > NSHeight([self listRect]))
        [self scrollTo:_scroll - [event deltaY] * ROW];
    else
        [super scrollWheel:event];
}

- (void)keyDown:(NSEvent *)event
{
    NSString *s = [event charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;

    if (_disc.kind > CL_CD && c >= NSF1FunctionKey && c <= NSF1FunctionKey + 3)
        [self key:CL_RED + c - NSF1FunctionKey];
    else if (!_disc.menu)
        [super keyDown:event];
    else if (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey)
        [self key:c == NSUpArrowFunctionKey ? CL_UP : CL_DOWN];
    else if (c == NSLeftArrowFunctionKey || c == NSRightArrowFunctionKey)
        [self key:c == NSLeftArrowFunctionKey ? CL_LEFT : CL_RIGHT];
    else if (c == '\r' || c == 3)
        [self key:CL_ENTER];
    else if (c == 127 || c == 8)
        [self key:CL_BACK];
    else if (c >= '0' && c <= '9')
        [self key:CL_DIGIT + c - '0'];
    else
        [super keyDown:event];
}

// ---- zeichnen ----

// die Unterseite einer Disc: silbern, mit den Regenbogenfarben der Rillen. Einmal gemalt, dann nur noch gedreht
- (NSImage *)face
{
    int n = 360;
    NSBitmapImageRep *rep;
    uint8_t *p;

    if (_face)
        return _face;
    rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                               colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:n * 4 bitsPerPixel:32] autorelease];
    p = [rep bitmapData];
    for (int y = 0; p && y < n; y++)
        for (int x = 0; x < n; x++, p += 4) {
            double dx = (x + .5) / n * 2 - 1, dy = (y + .5) / n * 2 - 1, r = hypot(dx, dy), a = atan2(dy, dx), edge = MIN(1, MAX(0, (1 - r) * n / 2)), hole = MIN(1, MAX(0, (r - .13) * n / 2));
            double shine = pow(fabs(cos(a - .7)), 6), hue = r * 1.5 + a * .32, k = r > .39 ? .34 + .3 * shine : .05, v = r < .37 ? .80 + .06 * shine : .74 + .24 * shine, c = edge * hole;
            double ring = r > .355 && r < .39 ? .80 : 1;

            if (r < .37)                    // der Rand um das Loch ist durchsichtig
                c *= .55;
            for (int i = 0; i < 3; i++)
                p[i] = (uint8_t)(255 * c * ring * v * (1 - k + k * (.62 + .38 * cos(2 * M_PI * (hue + i / 3.)))) + .5);
            p[3] = (uint8_t)(255 * c + .5);
        }
    _face = [[NSImage alloc] initWithSize:NSMakeSize(n / 2, n / 2)];
    [_face addRepresentation:rep];
    return _face;
}

- (void)drawFace:(NSRect)r turn:(CGFloat)turn
{
    NSAffineTransform *t = [NSAffineTransform transform];

    [NSGraphicsContext saveGraphicsState];
    [t translateXBy:NSMidX(r) yBy:NSMidY(r)];
    [t rotateByRadians:turn];
    [t concat];
    [[self face] drawInRect:NSMakeRect(-NSWidth(r) / 2, -NSHeight(r) / 2, NSWidth(r), NSHeight(r)) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
}

- (void)drawGround
{
    [[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:.10 green:.09 blue:.13 alpha:1]
                                    endingColor:[NSColor colorWithCalibratedRed:.23 green:.18 blue:.38 alpha:1]] autorelease] drawInRect:[self bounds] angle:90];
}

- (void)drawNotice:(NSString *)head text:(NSString *)text spinning:(BOOL)spins
{
    NSRect b = [self bounds];
    CGFloat side = 150, y = floor(NSMidY(b) + 6);

    [self drawGround];
    [self drawFace:NSMakeRect(floor(NSMidX(b) - side / 2), y, side, side) turn:spins ? -([NSDate timeIntervalSinceReferenceDate] - _began) * 2.6 : 0];
    CLSay(head, NSMakeRect(24, y - 50, NSWidth(b) - 48, 24), 17, 600, light(.96), NSTextAlignmentCenter);
    if (text == nil)
        return;

    CGFloat w = MIN(NSWidth(b) - 64, 540);
    NSMutableParagraphStyle *p = [[[NSMutableParagraphStyle alloc] init] autorelease];

    [p setAlignment:NSTextAlignmentCenter];
    [text drawInRect:NSMakeRect(floor(NSMidX(b) - w / 2), y - 130, w, 80) withAttributes:@{ NSFontAttributeName: CLFont(12.5, 500), NSForegroundColorAttributeName: light(.7), NSParagraphStyleAttributeName: p }];
}

- (void)drawError
{
    NSString *e = [NSString stringWithUTF8String:_disc.error] ?: @"";

    if ([e hasPrefix:@"encrypted:"])
        [self drawNotice:L(@"This disc is copy-protected") text:[NSString stringWithFormat:L(@"ClokeOS does not come with software that unlocks protected discs. It would need “%@”, which you would have to install yourself."), [e substringFromIndex:10]] spinning:NO];
    else if ([e isEqualToString:@"no disc"])
        [self drawNotice:L(@"Nothing to play here") text:L(@"This is neither an audio CD nor a DVD, Blu-ray or HD DVD with a film.") spinning:NO];
    else
        [self drawNotice:L(@"The disc cannot be read") text:![self inDrive] ? L(@"The disc image seems to be damaged or incomplete.") : L(@"It may be dirty or scratched. Clean it from the center outward and insert it again.") spinning:NO];
}

- (void)drawList
{
    NSRect b = [self bounds], r = [self listRect];
    CGFloat side = 132, y = NSMaxY(b) - 48 - side, high = NSHeight(r), all = _count * ROW;
    NSString *who = [NSString stringWithFormat:L(@"Audio CD · %d tracks"), _count];

    [self drawGround];
    [self drawFace:NSMakeRect(floor(NSMidX(b) - side / 2), y, side, side) turn:0];
    CLSay([self title], NSMakeRect(24, y - 36, NSWidth(b) - 48, 22), 16, 600, light(.96), NSTextAlignmentCenter);
    if (_disc.name[0])
        CLSay(who, NSMakeRect(24, y - 55, NSWidth(b) - 48, 17), 12, 500, light(.66), NSTextAlignmentCenter);
    [NSGraphicsContext saveGraphicsState];
    [NSBezierPath clipRect:r];
    for (int i = 0; i < _count; i++) {
        NSRect q = [self rowRect:i];
        BOOL on = _list[i].id == _disc.title;
        NSString *artist = [NSString stringWithUTF8String:_list[i].artist] ?: @"";
        CGFloat x = NSMinX(q) + 38, w = NSWidth(q) - 38 - 56;

        if (!NSIntersectsRect(q, r))
            continue;
        if (on || i == _row) {
            [light(on ? .13 : .06) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(q, 0, 1) xRadius:9 yRadius:9] fill];
        }
        if (on)
            CLDrawSymbol([self isPlaying] ? @"volume-2" : @"pause", NSMakeRect(NSMinX(q) + 11, NSMinY(q) + 8, 16, 16), light(.95), CLSymbolLine, 0);
        else
            CLSay([NSString stringWithFormat:@"%d", _list[i].id], NSMakeRect(NSMinX(q) + 4, NSMinY(q) + 8, 24, 16), 12, 500, light(.55), NSTextAlignmentRight);
        CLSay([artist length] ? [NSString stringWithFormat:@"%@ — %@", [self nameOf:&_list[i]], artist] : [self nameOf:&_list[i]], NSMakeRect(x, NSMinY(q) + 7, w, 18), 13, on ? 600 : 500, light(on ? .98 : .86), NSTextAlignmentLeft);
        CLSay(CLClock(_list[i].duration, NO), NSMakeRect(NSMaxX(q) - 58, NSMinY(q) + 8, 48, 16), 12, 500, light(.55), NSTextAlignmentRight);
    }
    [NSGraphicsContext restoreGraphicsState];
    if (all > high && high > 0) {           // wie weit gescrollt ist
        CGFloat bar = MAX(24, high * high / all);

        CLPill(NSMakeRect(NSMaxX(r) + 5, NSMaxY(r) - bar - (high - bar) * _scroll / (all - high), 4, bar), light(.28));
    }
}

// Kapitelanfänge auf der Zeitleiste; im Menü gibt es keine Zeit, dort steht, was läuft
- (void)drawTime:(NSRect)bar
{
    NSRect r = [self part:BarTime];
    double total = cl_info(_media)->duration;

    if (_disc.menu || total <= 0) {
        CLSay([self title], NSMakeRect(NSMinX(bar) + 20, NSMinY(bar) + 11, NSWidth(bar) - 40, 16), 11.5, 500, light(.75 * _alpha), NSTextAlignmentCenter);
        return;
    }
    [super drawTime:bar];
    [[NSColor colorWithCalibratedWhite:0 alpha:.55 * _alpha] setFill];
    for (int i = 0; i < _markCount; i++)
        if (_marks[i] > 1 && _marks[i] < total - 1 && fabs(cl_time(_media) - _marks[i]) / total * NSWidth(r) > 7)
            [NSBezierPath fillRect:NSMakeRect(round(NSMinX(r) + 6 + (NSWidth(r) - 12) * _marks[i] / total) - 1, NSMidY(r) - 2, 2, 4)];
}

// Die Menüs der Disc sind Java-Programme, und es ist kein Java da
- (void)drawLack
{
    NSRect b = [self bounds];
    NSString *s = L(@"The menus of this disc need Java. The film plays without them.");
    double since = [NSDate timeIntervalSinceReferenceDate] - _lackAt, seen = MAX(0, MIN(1, MIN(since * 4, (9 - since) * 2)));
    CGFloat w = MIN(NSWidth(b) - 40, ceil([s sizeWithAttributes:@{ NSFontAttributeName: CLFont(13, 500) }].width) + 40);
    NSRect r = NSMakeRect(floor(NSMidX(b) - w / 2), NSMaxY(b) - 86, w, 34);

    if (!_disc.lacks[0] || seen <= 0)
        return;
    CLPill(r, [NSColor colorWithCalibratedWhite:.08 alpha:.78 * seen]);
    CLSay(s, NSInsetRect(r, 16, 8), 13, 500, light(.95 * seen), NSTextAlignmentCenter);
}

- (void)drawRect:(NSRect)dirty
{
    if (_media != NULL && _disc.error[0])
        [self drawError];
    else if ([self isCD]) {
        [self drawList];
        [self drawBar];
    } else if ([self pictureSize].width <= 0)
        [self drawNotice:_disc.kind ? [self title] : L(@"Reading the disc…") text:_disc.kind ? L(@"Reading the disc…") : nil spinning:YES];
    else {
        [super drawRect:dirty];
        [self drawLack];
    }
}
@end
