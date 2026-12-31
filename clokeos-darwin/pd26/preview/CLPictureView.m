// CLPictureView.m - ClokeOS: siehe CLPictureView.h
#import "CLPictureView.h"
#import "CLCover.h"
#import "PDUtility.h"
#include "clpipe.h"
#include <time.h>

static void drop(void *info, const void *data, size_t size) { free((void *)data); }

void CLPremultiply(uint8_t *px, int w, int h)
{
    for (uint8_t *p = px, *end = px + (size_t)w * (size_t)h * 4; p < end; p += 4) {
        unsigned a = p[3];

        if (a == 255)
            continue;
        p[0] = (uint8_t)((p[0] * a + 127) / 255);
        p[1] = (uint8_t)((p[1] * a + 127) / 255);
        p[2] = (uint8_t)((p[2] * a + 127) / 255);
    }
}
CGImageRef CLImageFromReady(uint8_t *px, int w, int h)
{
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef data;
    BOOL clear = NO;
    size_t n = (size_t)w * (size_t)h * 4;

    for (size_t i = 3; i < n && !clear; i += 4)
        clear = px[i] != 255;
    data = CGDataProviderCreateWithData(NULL, px, n, drop);
    CGImageRef i = CGImageCreate(w, h, 8, 32, (size_t)w * 4, rgb, (clear ? kCGImageAlphaPremultipliedFirst : kCGImageAlphaNoneSkipFirst) | kCGBitmapByteOrder32Little, data, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(data);
    CGColorSpaceRelease(rgb);
    return i;
}
CGImageRef CLImageFromPixels(uint8_t *px, int w, int h)
{
    CLPremultiply(px, w, h);            // CoreGraphics rechnet mit vormultiplizierten Farben am schnellsten
    return CLImageFromReady(px, w, h);
}

static uint8_t *readVector(NSString *path, int most, int *w, int *h)
{
    char side[16];
    const char *argv[] = { "/usr/bin/rsvg-convert", "-a", "-w", side, "-h", side, [path fileSystemRepresentation], NULL };
    cl_pipe p = { 0 };
    NSMutableData *d = [NSMutableData data];
    char buffer[65536];
    size_t n;

    snprintf(side, sizeof side, "%d", MAX(16, MIN(most, 8192)));
    if (!cl_pipe_open(&p, argv))
        return NULL;
    while ((n = fread(buffer, 1, sizeof buffer, p.from)) > 0)
        [d appendBytes:buffer length:n];
    cl_pipe_close(&p);
    return [d length] ? cl_still_data([d bytes], [d length], 16384, w, h) : NULL;
}
uint8_t *CLReadPicture(NSString *path, int most, int *w, int *h)
{
    NSString *e = [[path pathExtension] lowercaseString];
    BOOL vector = [e isEqualToString:@"svg"] || [e isEqualToString:@"svgz"];

    if (most <= 0)                      // so groß, wie es ist
        most = vector ? 2048 : 30000;
    return vector ? readVector(path, most, w, h) : cl_still([path fileSystemRepresentation], most, w, h);
}

@implementation CLPictureView
@synthesize changed, top, bottom, side, paper, drags;

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]))
        [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    return self;
}
- (void)close
{
    _round++;
    [_timer invalidate];
    _timer = nil;
    _px = NULL;
    if (_moving)
        cl_close(_moving);
    _moving = NULL;
    CGImageRelease(_image);
    _image = NULL;
    [_path release];
    _path = nil;
    _size = NSZeroSize;
    _have = _asked = _turn = 0;
    _failed = _vector = NO;
    _scale = 0;
    _shift = NSZeroPoint;
}
- (void)dealloc
{
    [self close];
    [changed release];
    [paper release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
CL_COVERED
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)failed { return _failed; }
- (int)turn { return _turn; }
- (NSSize)pictureSize { return _turn & 1 ? NSMakeSize(_size.height, _size.width) : _size; }
- (void)say
{
    if (changed)
        changed();
}

// ---- lesen ----

- (void)read:(int)most
{
    NSString *path = [[_path retain] autorelease];
    int round = _round;

    if (most <= _asked)
        return;
    _asked = most;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        int w = 0, h = 0;
        uint8_t *px = CLReadPicture(path, most, &w, &h);
        CGImageRef i = px ? CLImageFromPixels(px, w, h) : NULL;

        dispatch_async(dispatch_get_main_queue(), ^{
            if (round != _round || (i && MAX(w, h) <= _have) || (!i && _image)) {
                CGImageRelease(i);
                return;
            }
            if (i == NULL) {
                _failed = YES;
            } else {
                CGImageRelease(_image);
                _image = i;
                _have = MAX(w, h);
                if (_vector) {
                    if (_size.width == 0) {             // SVG hat keine Bildpunkte: so groß, dass es ein mittleres Fenster füllt
                        CGFloat k = 1024. / MAX(w, h);

                        _size = NSMakeSize(round_(w * k), round_(h * k));
                    }
                } else if (_have < most || _size.width == 0)
                    _size = NSMakeSize(w, h);
                // kleiner als bestellt: das ist die volle Größe; sonst ist die wahre noch unbekannt und kommt mit dem großen Bild
                if (!_vector && _have >= most)
                    [self read:32768];
            }
            [self setNeedsDisplay:YES];
            [self say];
        });
        [pool release];
    });
}
static CGFloat round_(CGFloat v) { return MAX(1, floor(v + .5)); }

- (void)openPath:(NSString *)path
{
    NSString *e = [[path pathExtension] lowercaseString];

    [self close];
    _path = [path copy];
    _vector = [e isEqualToString:@"svg"] || [e isEqualToString:@"svgz"];
    [self read:_vector ? 1600 : 2048];
    if ([@[ @"gif", @"webp", @"png", @"apng", @"avif" ] containsObject:e]) {        // bewegt?
        int round = _round;

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            char why[160];
            BOOL png = [e isEqualToString:@"png"];
            cl_media *m = png && !CLAnimatedPNG(path) ? NULL : cl_open([path fileSystemRepresentation], why, sizeof why);
            BOOL more = m && cl_info(m)->video && cl_info(m)->duration > .15;

            dispatch_async(dispatch_get_main_queue(), ^{
                if (!more || round != _round) {
                    if (m)
                        cl_close(m);
                    return;
                }
                _moving = m;
                cl_play(m);
                _timer = [NSTimer timerWithTimeInterval:1 / 60. target:self selector:@selector(tick:) userInfo:nil repeats:YES];
                [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
            });
        });
    }
    [self setNeedsDisplay:YES];
}
- (void)showImage:(CGImageRef)image as:(NSSize)s
{
    _round++;                           // was noch gelesen wird, gilt nicht mehr
    [_timer invalidate];
    _timer = nil;
    _px = NULL;
    if (_moving)
        cl_close(_moving);
    _moving = NULL;
    CGImageRetain(image);
    CGImageRelease(_image);
    _image = image;
    _have = _asked = 1 << 30;
    _vector = _failed = NO;
    if (_turn || !NSEqualSizes(s, _size)) {
        _turn = 0;
        _size = s;
        _scale = 0;
        _shift = NSZeroPoint;
    }
    [self setNeedsDisplay:YES];
    [self say];
}
// acTL vor IDAT: ein PNG mit mehreren Bildern
static BOOL CLAnimatedPNG(NSString *path)
{
    uint8_t b[4096];
    FILE *f = fopen([path fileSystemRepresentation], "rb");
    size_t n = f ? fread(b, 1, sizeof b, f) : 0;

    if (f)
        fclose(f);
    return n > 16 && memmem(b, n, "acTL", 4) != NULL;
}
- (void)tick:(NSTimer *)t
{
    if (cl_picture(_moving, &_px, &_pw, &_ph, &_ps))
        [self setNeedsDisplay:YES];
    if (cl_ended(_moving)) {
        cl_seek(_moving, 0);
        cl_play(_moving);
    }
}

// ---- Lage ----

- (NSRect)room
{
    NSRect b = [self bounds];

    return NSMakeRect(side, top, MAX(20, NSWidth(b) - 2 * side), MAX(20, NSHeight(b) - top - bottom));
}
- (CGFloat)fitScale
{
    NSRect r = [self room];
    NSSize s = [self pictureSize];
    CGFloat back = [[self window] backingScaleFactor] ?: 1;

    if (s.width < 1)
        return 1;
    return MIN(_vector ? 100 : 1 / back, MIN(NSWidth(r) / s.width, NSHeight(r) / s.height));
}
- (BOOL)fits { return _scale == 0; }
- (CGFloat)scale { return _scale ?: [self fitScale]; }
- (NSRect)place
{
    NSRect r = [self room];
    NSSize s = [self pictureSize];
    CGFloat k = [self scale], w = round_(s.width * k), h = round_(s.height * k);

    return NSMakeRect(floor(NSMidX(r) - w / 2 + (_scale ? _shift.x : 0)), floor(NSMidY(r) - h / 2 + (_scale ? _shift.y : 0)), w, h);
}
- (void)clampShift
{
    NSRect r = [self room];
    NSSize s = [self pictureSize];
    CGFloat x = MAX(0, (s.width * [self scale] - NSWidth(r)) / 2), y = MAX(0, (s.height * [self scale] - NSHeight(r)) / 2);

    _shift = NSMakePoint(MAX(-x, MIN(x, _shift.x)), MAX(-y, MIN(y, _shift.y)));
}
- (void)zoomTo:(CGFloat)scale at:(NSPoint)p
{
    NSRect was = [self place], r = [self room];
    CGFloat old = [self scale], fit = [self fitScale];

    if (_size.width < 1)
        return;
    scale = MAX(MIN(fit, .05), MIN(scale, MAX(32, fit)));
    CGFloat u = (p.x - NSMinX(was)) / old, v = (p.y - NSMinY(was)) / old;
    _scale = fabs(scale - fit) < fit * .004 ? 0 : scale;
    NSSize s = [self pictureSize];
    _shift = NSMakePoint(p.x - u * scale - (NSMidX(r) - s.width * scale / 2), p.y - v * scale - (NSMidY(r) - s.height * scale / 2));
    [self clampShift];
    if (_vector && scale * 1024 * ([[self window] backingScaleFactor] ?: 1) > _have * 1.15)
        [self read:MIN(8192, (int)(scale * 1024 * 1.5 * ([[self window] backingScaleFactor] ?: 1)))];
    [self setNeedsDisplay:YES];
    [self say];
}
- (NSPoint)middle { NSRect r = [self room]; return NSMakePoint(NSMidX(r), NSMidY(r)); }
- (IBAction)zoomIn:(id)sender { [self zoomTo:[self scale] * 1.25 at:[self middle]]; }
- (IBAction)zoomOut:(id)sender { [self zoomTo:[self scale] * .8 at:[self middle]]; }
- (IBAction)zoomToFit:(id)sender
{
    _scale = 0;
    _shift = NSZeroPoint;
    [self setNeedsDisplay:YES];
    [self say];
}
- (IBAction)actualSize:(id)sender { [self zoomTo:1 / ([[self window] backingScaleFactor] ?: 1) at:[self middle]]; }
- (void)turnBy:(int)quarters
{
    _turn = ((_turn + quarters) % 4 + 4) % 4;
    [self clampShift];
    [self setNeedsDisplay:YES];
    [self say];
}
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    [self clampShift];
    [self setNeedsDisplay:YES];
}

// ---- zeichnen ----

- (void)drawRect:(NSRect)dirty
{
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    NSRect r = [self place];
    CGImageRef image = _image, now = NULL;

    [paper ?: PDColor(0xf1f0f5, 0x1b1a1f) setFill];
    NSRectFill(dirty);
    if (_px != NULL) {
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef data = CGDataProviderCreateWithData(NULL, _px, (size_t)_ps * (size_t)_ph, NULL);

        image = now = CGImageCreate(_pw, _ph, 8, 32, _ps, rgb, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, data, NULL, true, kCGRenderingIntentDefault);
        CGDataProviderRelease(data);
        CGColorSpaceRelease(rgb);
    }
    if (image != NULL && _size.width > 0) {
        CGFloat w = _turn & 1 ? NSHeight(r) : NSWidth(r), h = _turn & 1 ? NSWidth(r) : NSHeight(r);

        CGContextSaveGState(c);
        CGContextClipToRect(c, NSRectToCGRect(NSIntersectionRect(dirty, [self bounds])));
        // stark vergrößert will man die einzelnen Bildpunkte sehen
        CGContextSetInterpolationQuality(c, NSWidth(r) > CGImageGetWidth(image) * 5. ? kCGInterpolationNone : kCGInterpolationHigh);
        CGContextTranslateCTM(c, NSMidX(r), NSMidY(r));
        CGContextRotateCTM(c, _turn * M_PI_2);
        CGContextScaleCTM(c, 1, -1);
        CGContextDrawImage(c, CGRectMake(-w / 2, -h / 2, w, h), image);
        CGContextRestoreGState(c);
    }
    CGImageRelease(now);
}

// ---- Maus ----

- (BOOL)larger { NSRect r = [self room], p = [self place]; return NSWidth(p) > NSWidth(r) + 1 || NSHeight(p) > NSHeight(r) + 1; }
- (void)magnifyWithEvent:(NSEvent *)e { [self zoomTo:[self scale] * (1 + [e magnification]) at:[self convertPoint:[e locationInWindow] fromView:nil]]; }
- (void)scrollWheel:(NSEvent *)e
{
    if ([e modifierFlags] & (NSCommandKeyMask | NSControlKeyMask) || ![e hasPreciseScrollingDeltas]) {      // ein Mausrad vergrößert, ein Touchpad schiebt
        [self zoomTo:[self scale] * pow(1.12, CLScrollDelta(e)) at:[self convertPoint:[e locationInWindow] fromView:nil]];
        return;
    }
    if (![self larger])
        return;
    _shift.x += [e scrollingDeltaX];
    _shift.y += [e scrollingDeltaY];
    [self clampShift];
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)e
{
    if ([e clickCount] == 2) {
        _scale ? [self zoomToFit:nil] : [self zoomTo:1 / ([[self window] backingScaleFactor] ?: 1) * (fabs([self fitScale] - 1 / ([[self window] backingScaleFactor] ?: 1)) < .01 ? 2 : 1) at:[self convertPoint:[e locationInWindow] fromView:nil]];
        return;
    }
    _last = [e locationInWindow];
    if (![self larger] && drags)
        [super mouseDown:e];
}
- (void)mouseDragged:(NSEvent *)e
{
    NSPoint p = [e locationInWindow];

    if ([self larger]) {
        _shift.x += p.x - _last.x;
        _shift.y -= p.y - _last.y;
        [self clampShift];
        [self setNeedsDisplay:YES];
    } else if (drags)
        [super mouseDragged:e];
    _last = p;
}
@end
