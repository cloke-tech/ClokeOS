// CLMediaView.m - ClokeOS: siehe CLMediaView.h
#import "CLMediaView.h"
#import "CLCover.h"
#import "CLGlass.h"
#import "CLSymbols.h"
#include "clokeawake.h"
#include <notify.h>

NSString *const CLMediaChanged = @"CLMediaChanged";

#define BAR_W 468
#define BAR_H 72
enum { None, Play, Back, Forward, Mute, Volume, Time, Tracks, Full, Parts };

static CLMediaView *active;    // hat in diesem Programm zuletzt gespielt
static int ownerToken = -1;    // Zustand: das Programm, das zuletzt gespielt hat; nur dieses setzt fort, wenn Kopfhörer "weiter" sagen

static NSString *clockText(double t, BOOL hours)
{
    int s = (int)(t + .001);

    return hours ? [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60] : [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60];
}

static void say(NSString *text, NSRect r, CGFloat size, int weight, NSColor *color, NSTextAlignment align)
{
    NSMutableParagraphStyle *p = [[[NSMutableParagraphStyle alloc] init] autorelease];

    [p setAlignment:align];
    [p setLineBreakMode:NSLineBreakByTruncatingTail];
    [text drawInRect:r withAttributes:@{ NSFontAttributeName: CLFont(size, weight), NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: p }];
}

static void pill(NSRect r, NSColor *c)
{
    CGFloat k = MIN(NSWidth(r), NSHeight(r)) / 2;

    [c setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:k yRadius:k] fill];
}

@implementation CLMediaView

+ (BOOL)canPlay:(NSString *)path
{
    static NSSet *kinds;

    if (kinds == nil)
        kinds = [[NSSet alloc] initWithArray:[@"mp4 m4v mov mkv webm avi mpg mpeg ts m2ts mts vob ogv flv wmv 3gp mp3 m4a aac flac wav aif aiff ogg oga opus wma alac ac3 dts mka m4b caf" componentsSeparatedByString:@" "]];
    return [kinds containsObject:[[path pathExtension] lowercaseString]];
}

+ (void)listen
{
    static BOOL done;
    int t;

    if (done)
        return;
    done = YES;
    notify_register_check("org.clokeos.media.owner", &ownerToken);
    // Kopfhörer: ein Stück Haut am Bügel, herausgenommen, wieder eingesetzt; beim Sprechen leiser
    for (NSString *what in @[ @"play", @"pause", @"duck", @"unduck" ])
        notify_register_dispatch([[@"org.clokeos.media." stringByAppendingString:what] UTF8String], &t, dispatch_get_main_queue(), ^(int token) {
            uint64_t owner = 0;

            notify_get_state(ownerToken, &owner);
            if (active == nil || (int)owner != getpid())
                return;
            if ([what isEqualToString:@"play"] ? ![active isPlaying] : [what isEqualToString:@"pause"] && [active isPlaying])
                [active togglePlay:nil];
            else if ([what hasSuffix:@"duck"] && [active media] != NULL)
                cl_volume([active media], active->_muted ? 0 : active->_volume * ([what isEqualToString:@"duck"] ? .25 : 1));
        });
}

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    NSNumber *v = [[NSUserDefaults standardUserDefaults] objectForKey:@"Volume"];

    _volume = v ? [v floatValue] : 1;
    _color = -1;
    _room = 1;
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [CLMediaView listen];
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self close];
    [super dealloc];
}

- (BOOL)isOpaque { return YES; }
CL_COVERED
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (cl_media *)media { return _media; }
- (NSString *)path { return _path; }
- (BOOL)isPlaying { return _media != NULL && cl_playing(_media); }

- (NSString *)title
{
    const struct cl_info *i = _media ? cl_info(_media) : NULL;

    return i && i->title[0] && !i->video ? [NSString stringWithUTF8String:i->title] ?: [_path lastPathComponent] : [[_path lastPathComponent] stringByDeletingPathExtension];
}

- (NSSize)pictureSize
{
    const struct cl_info *i = _media ? cl_info(_media) : NULL;

    return i && i->video ? NSMakeSize(i->width, i->height) : NSZeroSize;
}

- (void)close
{
    if (active == self)
        active = nil;
    [_timer invalidate];
    _timer = nil;
    cloke_awake_release(_awake);
    _awake[0] = 0;
    _pixels = NULL;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(askAgain) object:nil];
    if (_color >= 0)
        close(_color);
    _color = -1;
    _room = 1;
    memset(&_told, 0, sizeof(_told));
    cl_close(_media);
    _media = NULL;
    [_cover release];
    _cover = nil;
    [_path release];
    _path = nil;
    [_caption release];
    _caption = nil;
}

- (BOOL)openPath:(NSString *)path error:(NSString **)why
{
    char error[200] = "";
    cl_media *m = cl_open([path fileSystemRepresentation], error, sizeof(error));

    if (m == NULL) {
        if (why)
            *why = [NSString stringWithUTF8String:error];
        return NO;
    }
    [self close];
    _media = m;
    _path = [path copy];
    cl_volume(m, _muted ? 0 : _volume);
    if (cl_info(m)->video) {
        // Untertitel mit demselben Namen neben dem Film
        for (NSString *kind in @[ @"srt", @"ass", @"vtt" ]) {
            NSString *s = [[path stringByDeletingPathExtension] stringByAppendingPathExtension:kind];

            if ([[NSFileManager defaultManager] fileExistsAtPath:s] && cl_attach(m, [s fileSystemRepresentation]))
                break;
        }
    } else {
        int w, h;
        uint8_t *px = cl_still([path fileSystemRepresentation], 720, &w, &h);

        if (px != NULL) {
            NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                                                isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32] autorelease];
            uint8_t *to = [rep bitmapData];

            for (int i = 0; to && i < w * h; i++)
                to[4 * i] = px[4 * i + 2], to[4 * i + 1] = px[4 * i + 1], to[4 * i + 2] = px[4 * i], to[4 * i + 3] = 255;
            _cover = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
            [_cover addRepresentation:rep];
            free(px);
        }
    }
    _waiting = YES;
    [self faded:nil];
    [self pace];
    [self setNeedsDisplay:YES];
    [self tell];
    return YES;
}

- (void)tell { [[NSNotificationCenter defaultCenter] postNotificationName:CLMediaChanged object:self]; }

// so oft nachsehen wie nötig: 60 Mal für einen laufenden Film, viermal für Musik, in der Pause gar nicht
- (void)pace
{
    BOOL video = _media != NULL && cl_info(_media)->video, playing = [self isPlaying];
    double every = _media == NULL ? 0 : video && (playing || _waiting) ? 1 / 60.0 : playing ? .25 : 0;

    if (_timer != nil && every > 0 && fabs([_timer timeInterval] - every) < .001)
        return;
    [_timer invalidate];
    _timer = nil;
    if (every > 0) {
        _timer = [NSTimer timerWithTimeInterval:every target:self selector:@selector(tick:) userInfo:nil repeats:YES];
        [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    }
}

- (void)tick:(NSTimer *)timer
{
    static NSTimeInterval bar;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL playing = [self isPlaying], video = cl_info(_media)->video;

    if (video && cl_picture(_media, &_pixels, &_w, &_h, &_stride)) {
        const char *c = cl_caption(_media);

        [_caption release];
        _caption = c ? [[NSString alloc] initWithUTF8String:c] : nil;
        _waiting = NO;
        [self setNeedsDisplay:YES];
    }
    if (playing && cl_ended(_media))
        [self stopped];
    if (_alpha > 0 && playing && now - bar > .2) {
        bar = now;
        [self setNeedsDisplayInRect:[self bar]];
    }
    [self pace];
}

- (CLFloat *)top { return [CLFloat in:[self window]]; }
- (void)faded:(NSNotification *)note
{
    CGFloat was = _alpha;

    _alpha = _media == NULL || cl_info(_media)->video ? [[self top] shown] : 1;
    if (_alpha == was)
        return;
    [self setNeedsDisplayInRect:NSInsetRect([self bar], -4, -4)];
    if (_caption && (_alpha > .5) != (was > .5))
        [self setNeedsDisplay:YES];     // die Untertitel weichen dem Bedienfeld aus
    if (_alpha == 0 && [self isPlaying] && [[self top] inside])
        [NSCursor setHiddenUntilMouseMoves:YES];
}
- (BOOL)holdsFloat:(NSPoint)inWindow { return _held != None || NSPointInRect([self convertPoint:inWindow fromView:nil], [self bar]); }

- (void)stopped
{
    cloke_awake_release(_awake);
    _awake[0] = 0;
    [self setNeedsDisplay:YES];
    [self tell];
    [[self window] displayIfNeeded];     // danach steht die Uhr: ohne das nächste Ereignis zeichnete AppKit nicht mehr
}

// ---- Bedienung ----

- (IBAction)togglePlay:(id)sender
{
    if (_media == NULL)
        return;
    if (cl_playing(_media)) {
        cl_pause(_media);
        [self stopped];
    } else {
        active = self;
        notify_set_state(ownerToken, getpid());
        notify_post("org.clokeos.media.owner");
        cl_play(_media);
        if (_awake[0] == 0)
            cloke_awake_hold(_awake, sizeof(_awake), cl_info(_media)->video ? 'd' : 's', "Player");
        [self setNeedsDisplay:YES];
        [self tell];
    }
    [self pace];
}

- (void)jump:(double)to
{
    if (_media == NULL)
        return;
    cl_seek(_media, to);
    _waiting = YES;
    [[self top] wake];
    [self setNeedsDisplayInRect:[self bar]];
    [self pace];
}

- (IBAction)skipBack:(id)sender { [self jump:cl_time(_media) - 10]; }
- (IBAction)skipForward:(id)sender { [self jump:cl_time(_media) + 10]; }

- (void)setLoud:(float)v
{
    _volume = MAX(0, MIN(1, v));
    _muted = NO;
    [[NSUserDefaults standardUserDefaults] setFloat:_volume forKey:@"Volume"];
    if (_media)
        cl_volume(_media, _volume);
    [[self top] wake];
    [self setNeedsDisplayInRect:[self bar]];
}

- (IBAction)toggleMute:(id)sender
{
    _muted = !_muted;
    if (_media)
        cl_volume(_media, _muted ? 0 : _volume);
    [self setNeedsDisplayInRect:[self bar]];
}

- (IBAction)toggleFullScreen:(id)sender { [[self window] toggleFullScreen:sender]; }

- (IBAction)selectTrack:(id)sender
{
    cl_select(_media, [[sender representedObject] intValue], (int)[sender tag]);
    _waiting = YES;
    [self pace];
}

static NSString *trackName(const char *name)
{
    NSString *s = [NSString stringWithUTF8String:name] ?: @"?";
    NSArray *parts = [s componentsSeparatedByString:@" · "];
    NSString *code = parts[0], *full = [code length] == 3 || [code length] == 2 ? [[NSLocale currentLocale] displayNameForKey:NSLocaleLanguageCode value:code] : nil;

    return full == nil ? s : [parts count] > 1 ? [NSString stringWithFormat:@"%@ · %@", full, parts[1]] : full;
}

- (void)addTracksTo:(NSMenu *)menu
{
    struct cl_track t[24];
    int n;

    if (_media == NULL)
        return;
    for (int kind = CL_AUDIO; kind <= CL_SUBTITLE; kind++) {
        n = cl_tracks(_media, kind, t, 24);
        if (n < (kind == CL_AUDIO ? 2 : 1))
            continue;
        if ([menu numberOfItems])
            [menu addItem:[NSMenuItem separatorItem]];
        [[menu addItemWithTitle:kind == CL_AUDIO ? NSLocalizedString(@"Audio Track", @"") : NSLocalizedString(@"Subtitles", @"") action:NULL keyEquivalent:@""] setEnabled:NO];
        for (int i = kind == CL_AUDIO ? 0 : -1; i < n; i++) {
            NSMenuItem *item = [menu addItemWithTitle:i < 0 ? NSLocalizedString(@"Off", @"") : trackName(t[i].name) action:@selector(selectTrack:) keyEquivalent:@""];
            BOOL on = i >= 0 && t[i].on;

            if (i < 0) {
                on = YES;
                for (int k = 0; k < n; k++)
                    on = on && !t[k].on;
            }
            [item setTarget:self];
            [item setTag:i < 0 ? -1 : t[i].id];
            [item setRepresentedObject:@(kind)];
            [item setState:on ? NSOnState : NSOffState];
        }
    }
}

// ---- zeichnen ----

- (NSRect)bar
{
    NSRect b = [self bounds];
    CGFloat w = MIN(BAR_W, NSWidth(b) - 32);

    return NSMakeRect(floor(NSMidX(b) - w / 2), 20, w, BAR_H);
}

- (NSRect)part:(int)p
{
    NSRect b = [self bar];
    CGFloat top = NSMinY(b) + 34, mid = NSMidX(b);

    switch (p) {
    case Play: return NSMakeRect(mid - 16, top, 32, 32);
    case Back: return NSMakeRect(mid - 58, top + 2, 28, 28);
    case Forward: return NSMakeRect(mid + 30, top + 2, 28, 28);
    case Mute: return NSMakeRect(NSMinX(b) + 14, top + 5, 22, 22);
    case Volume: return NSMakeRect(NSMinX(b) + 40, top + 6, MIN(84, mid - 66 - NSMinX(b) - 40), 20);
    case Time: return NSMakeRect(NSMinX(b) + 62, NSMinY(b) + 10, NSWidth(b) - 124, 20);
    case Tracks: return NSMakeRect(NSMaxX(b) - 68, top + 5, 22, 22);
    case Full: return NSMakeRect(NSMaxX(b) - 36, top + 5, 22, 22);
    }
    return NSZeroRect;
}

- (void)slider:(NSRect)r at:(double)v
{
    CGFloat y = NSMidY(r), x = NSMinX(r) + 6 + (NSWidth(r) - 12) * MAX(0, MIN(1, v));

    pill(NSMakeRect(NSMinX(r), y - 2, NSWidth(r), 4), [NSColor colorWithCalibratedWhite:1 alpha:.26 * _alpha]);
    pill(NSMakeRect(NSMinX(r), y - 2, x - NSMinX(r), 4), [NSColor colorWithCalibratedWhite:1 alpha:.92 * _alpha]);
    pill(NSMakeRect(x - 6, y - 6, 12, 12), [NSColor colorWithCalibratedWhite:1 alpha:_alpha]);
}

- (void)drawBar
{
    NSRect b = [self bar];
    NSColor *ink = [NSColor colorWithCalibratedWhite:1 alpha:.95 * _alpha], *soft = [NSColor colorWithCalibratedWhite:1 alpha:.75 * _alpha];
    double total = cl_info(_media)->duration, t = cl_time(_media);
    BOOL hours = total >= 3600;
    struct cl_track one[2];

    CLFloatGlass(b, 22, YES, _alpha);
    CLDrawSymbol([self isPlaying] ? @"pause" : @"play", [self part:Play], ink, CLSymbolFill, 0);
    CLDrawSymbol(@"rotate-ccw", [self part:Back], ink, CLSymbolLine, 1.7);
    CLDrawSymbol(@"rotate-cw", [self part:Forward], ink, CLSymbolLine, 1.7);
    say(@"10", NSOffsetRect([self part:Back], 0, -8.500), 8, 700, ink, NSTextAlignmentCenter);
    say(@"10", NSOffsetRect([self part:Forward], 0, -8.500), 8, 700, ink, NSTextAlignmentCenter);
    if (cl_info(_media)->audio) {
        CLDrawSymbol(_muted || _volume == 0 ? @"volume-x" : _volume < .5 ? @"volume-1" : @"volume-2", [self part:Mute], ink, CLSymbolLine, 0);
        [self slider:[self part:Volume] at:_muted ? 0 : _volume];
    }
    if (cl_tracks(_media, CL_SUBTITLE, one, 2) > 0 || cl_tracks(_media, CL_AUDIO, one, 2) > 1)
        CLDrawSymbol(@"captions", [self part:Tracks], ink, CLSymbolLine, 0);
    if (cl_info(_media)->video)
        CLDrawSymbol(([[self window] styleMask] & NSFullScreenWindowMask) ? @"minimize-2" : @"maximize-2", [self part:Full], ink, CLSymbolLine, 0);
    [self slider:[self part:Time] at:total > 0 ? t / total : 0];
    say(clockText(t, hours), NSMakeRect(NSMinX(b) + 8, NSMinY(b) + 12, 48, 15), 10.5, 500, soft, NSTextAlignmentRight);
    if (total > 0)
        say([@"-" stringByAppendingString:clockText(MAX(0, total - t), hours)], NSMakeRect(NSMaxX(b) - 56, NSMinY(b) + 12, 48, 15), 10.5, 500, soft, NSTextAlignmentLeft);
}

- (void)drawMusic
{
    NSRect b = [self bounds];
    const struct cl_info *i = cl_info(_media);
    CGFloat low = 20 + BAR_H + 62, side = MAX(80, MIN(NSWidth(b) - 64, NSHeight(b) - low - 44));
    NSRect c = NSMakeRect(floor(NSMidX(b) - side / 2), low, side, side);
    NSString *artist = [NSString stringWithUTF8String:i->artist] ?: @"", *album = [NSString stringWithUTF8String:i->album] ?: @"";
    NSString *who = [artist length] && [album length] ? [NSString stringWithFormat:@"%@ — %@", artist, album] : [artist stringByAppendingString:album];

    [[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:.10 green:.09 blue:.13 alpha:1]
                                    endingColor:[NSColor colorWithCalibratedRed:.23 green:.18 blue:.38 alpha:1]] autorelease] drawInRect:b angle:90];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:c xRadius:14 yRadius:14] addClip];
    if (_cover != nil) {
        NSSize s = [_cover size];
        CGFloat k = MAX(side / s.width, side / s.height);

        [_cover drawInRect:NSMakeRect(NSMidX(c) - s.width * k / 2, NSMidY(c) - s.height * k / 2, s.width * k, s.height * k) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    } else {
        [[NSColor colorWithCalibratedWhite:1 alpha:.08] setFill];
        [NSBezierPath fillRect:c];
        CLDrawSymbol(@"music", NSInsetRect(c, side * .3, side * .3), [NSColor colorWithCalibratedWhite:1 alpha:.5], CLSymbolLine, 1.4);
    }
    [NSGraphicsContext restoreGraphicsState];
    say([self title], NSMakeRect(24, low - 34, NSWidth(b) - 48, 22), 16, 600, [NSColor colorWithCalibratedWhite:1 alpha:.96], NSTextAlignmentCenter);
    say(who, NSMakeRect(24, low - 53, NSWidth(b) - 48, 17), 12, 500, [NSColor colorWithCalibratedWhite:1 alpha:.66], NSTextAlignmentCenter);
}

// Ein HDR-Film leuchtet auf einem HDR-Bildschirm heller als das Weiß der Fenster. Der Compositor muss dafür wissen, wo im Fenster er
// liegt, und sagt, wie viel heller es dort geht; einmal in der Sekunde, denn der Schalter in den Einstellungen gilt sofort
// Ein stehender Film zeichnet nicht von selbst. HDR kann trotzdem an- und ausgehen, und beim ersten Zeichnen kennt der Compositor
// das Fenster noch gar nicht
- (void)askAgain
{
    if (_media != NULL && [self window] != nil)
        [self tellPlace:_film];
}

- (void)tellPlace:(NSRect)film
{
    NSWindow *w = [self window];
    CGFloat k = [w backingScaleFactor] ?: 1;
    NSRect r = [self convertRect:film toView:nil];
    NSSize s = [w frame].size;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    struct cloke_glow g;
    float room;

    if (w == nil || !cl_info(_media)->hdr)
        return;
    _film = film;
    memset(&g, 0, sizeof(g));
    g.x = lrint(NSMinX(r) * k);
    g.y = lrint((s.height - NSMaxY(r)) * k);
    g.width = lrint(NSWidth(r) * k);
    g.height = lrint(NSHeight(r) * k);
    g.window_width = lrint(s.width * k);
    g.window_height = lrint(s.height * k);
    strlcpy(g.title, [[w title] UTF8String] ?: "", sizeof(g.title));
    if (now < _again && memcmp(&g, &_told, sizeof(g)) == 0)
        return;
    _told = g;
    room = ClokeColorGlow(&_color, &g);
    _again = now + (room == 0 ? .1 : 1);
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(askAgain) object:nil];
    [self performSelector:@selector(askAgain) withObject:nil afterDelay:room == 0 ? .15 : 1.5];
    room = MAX(room, 1);
    if (room == _room)
        return;
    _room = room;
    cl_room(_media, room);
    if (![self isPlaying]) {     // das stehende Bild neu rechnen
        cl_seek(_media, cl_time(_media));
        _waiting = YES;
        [self pace];
    }
}

- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    NSSize s = [self pictureSize];

    if (_media == NULL) {
        [[NSColor blackColor] setFill];
        [NSBezierPath fillRect:b];
        return;
    }
    if (s.width <= 0) {
        [self drawMusic];
    } else {
        CGFloat k = MIN(NSWidth(b) / s.width, NSHeight(b) / s.height), scale = [[self window] backingScaleFactor] ?: 1;
        NSRect r = NSMakeRect(floor(NSMidX(b) - s.width * k / 2), floor(NSMidY(b) - s.height * k / 2), round(s.width * k), round(s.height * k));

        cl_size(_media, (int)(NSWidth(r) * scale), (int)(NSHeight(r) * scale));
        [self tellPlace:r];
        if (!NSContainsRect(r, dirty)) {
            [[NSColor blackColor] setFill];
            [NSBezierPath fillRect:b];
        }
        if (_pixels != NULL) {
            CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
            CGDataProviderRef data = CGDataProviderCreateWithData(NULL, _pixels, (size_t)_stride * _h, NULL);
            BOOL glows = cl_glows(_media);
            CGImageRef image = CGImageCreate(_w, _h, 8, 32, _stride, rgb, (glows ? kCGImageAlphaPremultipliedFirst : kCGImageAlphaNoneSkipFirst) | kCGBitmapByteOrder32Little, data, NULL, false, kCGRenderingIntentDefault);
            CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];

            CGContextSaveGState(c);
            if (glows)          // in der Deckkraft steht die Helligkeit, sie muss unverändert ins Fenster
                CGContextSetBlendMode(c, kCGBlendModeCopy);
            CGContextDrawImage(c, NSRectToCGRect(r), image);
            CGContextRestoreGState(c);
            CGImageRelease(image);
            CGDataProviderRelease(data);
            CGColorSpaceRelease(rgb);
        }
        if (_caption != nil) {
            CGFloat size = MAX(15, NSHeight(r) / 22), h = size * 1.35 * [[_caption componentsSeparatedByString:@"\n"] count], y = _alpha > .5 && NSMinY(r) + NSHeight(r) * .06 < 20 + BAR_H + 12 ? 20 + BAR_H + 12 : NSMinY(r) + NSHeight(r) * .06;
            NSRect t = NSMakeRect(NSMinX(r) + 20, floor(y), NSWidth(r) - 40, h + 4);

            for (int i = 0; i < 8; i++)
                say(_caption, NSOffsetRect(t, 1.4 * cos(i * M_PI / 4), 1.4 * sin(i * M_PI / 4)), size, 600, [NSColor colorWithCalibratedWhite:0 alpha:.75], NSTextAlignmentCenter);
            say(_caption, t, size, 600, [NSColor whiteColor], NSTextAlignmentCenter);
        }
    }
    if (_alpha > 0)
        [self drawBar];
}

// ---- Maus und Tasten ----

- (int)partAt:(NSPoint)p
{
    for (int i = Play; i < Parts; i++)
        if (NSPointInRect(p, NSInsetRect([self part:i], -5, -5)) && (_alpha > .5))
            return i;
    return None;
}

- (void)slide:(NSPoint)p
{
    NSRect r = [self part:_held];
    double v = MAX(0, MIN(1, (p.x - NSMinX(r) - 6) / (NSWidth(r) - 12)));

    if (_held == Volume)
        [self setLoud:v];
    else if (_held == Time && cl_info(_media)->duration > 0)
        [self jump:v * cl_info(_media)->duration];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
    int part = _media ? [self partAt:p] : None;
    NSMenu *menu;

    switch (part) {
    case Play: [self togglePlay:nil]; return;
    case Back: [self skipBack:nil]; return;
    case Forward: [self skipForward:nil]; return;
    case Mute: [self toggleMute:nil]; return;
    case Full: [self toggleFullScreen:nil]; return;
    case Tracks:
        menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
        [self addTracksTo:menu];
        [self top].held = YES;
        if ([menu numberOfItems])
            [NSMenu popUpContextMenu:menu withEvent:event forView:self];
        [self top].held = NO;
        return;
    case Volume: case Time:
        _held = part;
        [self top].held = YES;
        [self slide:p];
        return;
    }
    if (NSPointInRect(p, [self bar]) && _alpha > .5)
        return;
    if ([event clickCount] == 2 && [self pictureSize].width > 0)
        [self toggleFullScreen:nil];
    else if (!([[self window] styleMask] & NSFullScreenWindowMask))
        [[self window] performWindowDragWithEvent:event];
}

- (void)mouseDragged:(NSEvent *)event
{
    if (_held != None)
        [self slide:[self convertPoint:[event locationInWindow] fromView:nil]];
    else
        [super mouseDragged:event];
}

- (void)mouseUp:(NSEvent *)event
{
    if (_held != None)
        [self top].held = NO;
    _held = None;
    [super mouseUp:event];
}

- (void)scrollWheel:(NSEvent *)event { [self setLoud:(_muted ? 0 : _volume) + [event deltaY] * .02]; }

- (void)keyDown:(NSEvent *)event
{
    NSString *s = [event charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;

    if (_media == NULL)
        [super keyDown:event];
    else if (c == ' ' || c == 'k')
        [self togglePlay:nil];
    else if (c == NSLeftArrowFunctionKey)
        [self jump:cl_time(_media) - 5];
    else if (c == NSRightArrowFunctionKey)
        [self jump:cl_time(_media) + 5];
    else if (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey)
        [self setLoud:_volume + (c == NSUpArrowFunctionKey ? .06 : -.06)];
    else if (c == NSHomeFunctionKey)
        [self jump:0];
    else if (c == 'm')
        [self toggleMute:nil];
    else if (c == 'f')
        [self toggleFullScreen:nil];
    else if (c == 27 && ([[self window] styleMask] & NSFullScreenWindowMask))
        [self toggleFullScreen:nil];
    else
        [super keyDown:event];
}

- (void)viewDidMoveToWindow
{
    NSNotificationCenter *n = [NSNotificationCenter defaultCenter];

    [n removeObserver:self name:CLFloatChanged object:nil];
    if ([self window])
        [n addObserver:self selector:@selector(faded:) name:CLFloatChanged object:[self window]];
    [self faded:nil];
}

@end
