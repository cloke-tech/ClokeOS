// CLModelView.m - ClokeOS: siehe CLModelView.h
#import "CLModelView.h"
#import "CLCover.h"
#import "CLPictureView.h"
#import "PDUtility.h"

static uint8_t *texture(const uint8_t *data, size_t n, int *w, int *h)
{
    uint8_t *px = cl_still_data(data, n, 4096, w, h);

    for (size_t i = 0; px && i < (size_t)*w * (size_t)*h * 4; i += 4) {
        uint8_t b = px[i];

        px[i] = px[i + 2];
        px[i + 2] = b;
    }
    return px;
}

@implementation CLModelView
@synthesize changed, top, bottom, paper;

- (instancetype)initWithFrame:(NSRect)frame
{
    if ((self = [super initWithFrame:frame]) == nil)
        return nil;
    cl_model_picture = texture;
    _queue = dispatch_queue_create("com.clokeos.model", NULL);
    [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    return self;
}
- (void)close
{
    cl_model *m = _model;

    _round++;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    _model = NULL;
    if (m)                              // zuletzt gezeichnet wird vielleicht noch
        dispatch_async(_queue, ^{ cl_model_close(m); });
    CGImageRelease(_image);
    _image = NULL;
    [_error release];
    _error = nil;
    _loaded = NO;
}
- (void)dealloc
{
    [self close];
    dispatch_release(_queue);
    [changed release];
    [paper release];
    [super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
CL_COVERED
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSString *)error { return _error; }
- (const struct cl_model_info *)info { return _model ? cl_model_info(_model) : NULL; }
- (cl_camera)camera { return _camera; }

- (void)openPath:(NSString *)path
{
    [self close];
    int round = _round;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        char why[64] = "";
        cl_model *m = cl_model_open([path fileSystemRepresentation], why, sizeof why);
        NSString *w = [[NSString alloc] initWithUTF8String:why];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (round != _round) {
                cl_model_close(m);
                [w release];
                return;
            }
            _model = m;
            _loaded = YES;
            [_error release];
            _error = m ? nil : [w copy];
            [w release];
            if (m) {
                _camera = cl_model_camera(m);
                _untouched = YES;
                [self fit];
            }
            if (changed)
                changed();
            [self redraw];
        });
        [pool release];
    });
    [self setNeedsDisplay:YES];
}

// ---- rechnen ----

- (CGFloat)back { return [[self window] backingScaleFactor] ?: 1; }
- (void)fit                             // zwischen die Leisten
{
    NSRect b = [self bounds];
    CGFloat w = MAX(20, NSWidth(b)), h = MAX(20, NSHeight(b)), free = MAX(20, h - top - bottom);

    if (!_model)
        return;
    cl_model_fit(_model, &_camera, (int)w, (int)free);
    _camera.zoom *= (float)(MIN(w, free) / MIN(w, h));
    _camera.y += (float)((top - bottom) / 2 / w);
}
- (void)redraw
{
    _want++;
    [self render];
}
- (void)render
{
    int w = (int)(NSWidth([self bounds]) * [self back]), h = (int)(NSHeight([self bounds]) * [self back]), want = _want, round = _round;
    BOOL still = [NSDate timeIntervalSinceReferenceDate] - _touched > .16;
    cl_model *m = _model;
    __block cl_camera c = _camera;

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(redraw) object:nil];
    if (!still)
        [self performSelector:@selector(redraw) withObject:nil afterDelay:.18 inModes:@[ NSRunLoopCommonModes ]];
    if (_busy || !m || w < 2 || h < 2 || w > 16384 || h > 16384)
        return;
    _busy = YES;
    c.fine = still ? 2 : 1;
    dispatch_async(_queue, ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        uint8_t *px = malloc((size_t)w * (size_t)h * 4);
        CGImageRef i = NULL;

        if (px) {
            cl_model_draw(m, &c, px, w, h, w * 4);
            CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
            CFDataRef d = CFDataCreateWithBytesNoCopy(NULL, px, (CFIndex)w * h * 4, kCFAllocatorMalloc);
            CGDataProviderRef p = CGDataProviderCreateWithCFData(d);

            i = CGImageCreate(w, h, 8, 32, (size_t)w * 4, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, p, NULL, true, kCGRenderingIntentDefault);
            CGDataProviderRelease(p);
            CFRelease(d);
            CGColorSpaceRelease(rgb);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            _busy = NO;
            if (round != _round) {
                CGImageRelease(i);
                [self render];
                return;
            }
            CGImageRelease(_image);
            _image = i;
            [self setNeedsDisplay:YES];
            if (_want != want)          // inzwischen weiter gedreht
                [self render];
        });
        [pool release];
    });
}
- (CGImageRef)copyPictureWidth:(int)w height:(int)h
{
    __block CGImageRef i = NULL;
    __block cl_camera c = _camera;
    cl_model *m = _model;

    c.fine = 2;
    if (m)
        dispatch_sync(_queue, ^{
            uint8_t *px = malloc((size_t)w * (size_t)h * 4);

            if (px == NULL)
                return;
            cl_model_draw(m, &c, px, w, h, w * 4);
            for (size_t k = 0; k < (size_t)w * (size_t)h * 4; k += 4)      // CLImageFromPixels erwartet Farben ohne Deckkraft
                for (int q = 0; q < 3 && px[k + 3] && px[k + 3] < 255; q++)
                    px[k + (size_t)q] = (uint8_t)MIN(255, px[k + (size_t)q] * 255 / px[k + 3]);
            i = CLImageFromPixels(px, w, h);
        });
    return i;
}
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    if (_untouched)
        [self fit];
    [self redraw];
}
- (void)viewDidMoveToWindow { [self redraw]; }

// ---- zeichnen ----

- (NSString *)measures
{
    const struct cl_model_info *i = [self info];
    NSNumberFormatter *f = [[[NSNumberFormatter alloc] init] autorelease];

    if (i == NULL)
        return @"";
    [f setNumberStyle:NSNumberFormatterDecimalStyle];
    [f setMaximumFractionDigits:MAX(i->size[0], MAX(i->size[1], i->size[2])) < 10 ? 2 : 1];
    return [NSString stringWithFormat:@"%@ × %@ × %@%@", [f stringFromNumber:@(i->size[0])], [f stringFromNumber:@(i->size[1])], [f stringFromNumber:@(i->size[2])], i->millimeters ? @" mm" : @""];
}
- (void)drawRect:(NSRect)dirty
{
    NSRect b = [self bounds];
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];

    if (paper) {
        [paper setFill];
        NSRectFill(dirty);
    } else                              // ein Hintergrund wie im Fotostudio
        [[[[NSGradient alloc] initWithStartingColor:PDColor(0xfbfafd, 0x34323c) endingColor:PDColor(0xd9d6e2, 0x17161b)] autorelease] drawInRect:b angle:90];
    if (_image) {
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, 0, NSHeight(b));
        CGContextScaleCTM(c, 1, -1);
        CGContextDrawImage(c, CGRectMake(0, 0, NSWidth(b), NSHeight(b)), _image);
        CGContextRestoreGState(c);
    }
}

// ---- Maus ----

- (void)touched
{
    _touched = [NSDate timeIntervalSinceReferenceDate];
    _untouched = NO;
    [self redraw];
}
- (void)setYaw:(CGFloat)yaw pitch:(CGFloat)pitch
{
    _camera.yaw = (float)yaw;
    _camera.pitch = (float)pitch;
    _untouched = YES;
    [self fit];
    [self redraw];
}
- (IBAction)zoomToFit:(id)sender
{
    cl_camera c = _model ? cl_model_camera(_model) : _camera;

    [self setYaw:c.yaw pitch:c.pitch];
}
- (void)setWire:(BOOL)on
{
    _camera.wire = on;
    [self redraw];
}
- (void)setPaint:(NSColor *)color
{
    CGFloat r = 0, g = 0, b = 0, a = 1;

    [[color colorUsingColorSpaceName:NSCalibratedRGBColorSpace] getRed:&r green:&g blue:&b alpha:&a];
    _camera.color = color ? (uint32_t)lrint(r * 255) << 16 | (uint32_t)lrint(g * 255) << 8 | (uint32_t)lrint(b * 255) | 0x01000000 : 0;
    [self redraw];
}
- (void)zoomBy:(CGFloat)k at:(NSPoint)p
{
    NSRect b = [self bounds];
    CGFloat to = MAX(.05, MIN(_camera.zoom * k, 60)), w = NSWidth(b), cx = w * (.5 + _camera.x), cy = NSHeight(b) * .5 + w * _camera.y;

    k = to / _camera.zoom;
    _camera.zoom = (float)to;
    _camera.x = (float)((p.x - (p.x - cx) * k) / w - .5);
    _camera.y = (float)((p.y - (p.y - cy) * k - NSHeight(b) * .5) / w);
    [self touched];
}
- (NSPoint)middle { NSRect b = [self bounds]; return NSMakePoint(NSMidX(b), NSMidY(b)); }
- (IBAction)zoomIn:(id)sender { [self zoomBy:1.25 at:[self middle]]; }
- (IBAction)zoomOut:(id)sender { [self zoomBy:.8 at:[self middle]]; }
- (void)magnifyWithEvent:(NSEvent *)e { [self zoomBy:1 + [e magnification] at:[self convertPoint:[e locationInWindow] fromView:nil]]; }
- (void)scrollWheel:(NSEvent *)e { [self zoomBy:pow([e hasPreciseScrollingDeltas] ? 1.02 : 1.12, CLScrollDelta(e)) at:[self convertPoint:[e locationInWindow] fromView:nil]]; }
- (void)mouseDown:(NSEvent *)e
{
    _last = [e locationInWindow];
    if ([e clickCount] == 2)
        [self zoomToFit:nil];
}
- (void)move:(NSEvent *)e turn:(BOOL)turn
{
    NSPoint p = [e locationInWindow];
    CGFloat dx = p.x - _last.x, dy = p.y - _last.y, w = MAX(1, NSWidth([self bounds]));

    if (turn) {
        _camera.yaw = (float)fmod(_camera.yaw - dx * .45, 360);
        _camera.pitch = (float)MAX(-90, MIN(90, _camera.pitch - dy * .45));
    } else {
        _camera.x += (float)(dx / w);
        _camera.y -= (float)(dy / w);
    }
    _last = p;
    [self touched];
}
- (void)mouseDragged:(NSEvent *)e { [self move:e turn:!([e modifierFlags] & (NSShiftKeyMask | NSAlternateKeyMask))]; }
- (void)rightMouseDown:(NSEvent *)e { _last = [e locationInWindow]; }
- (void)rightMouseDragged:(NSEvent *)e { [self move:e turn:NO]; }
- (void)otherMouseDown:(NSEvent *)e { _last = [e locationInWindow]; }
- (void)otherMouseDragged:(NSEvent *)e { [self move:e turn:NO]; }
- (void)keyDown:(NSEvent *)e
{
    NSString *s = [e charactersIgnoringModifiers];
    unichar c = [s length] ? [s characterAtIndex:0] : 0;
    CGFloat yaw = c == NSLeftArrowFunctionKey ? 10 : c == NSRightArrowFunctionKey ? -10 : 0, pitch = c == NSUpArrowFunctionKey ? 10 : c == NSDownArrowFunctionKey ? -10 : 0;

    if (yaw == 0 && pitch == 0) {
        [super keyDown:e];
        return;
    }
    _camera.yaw += (float)yaw;
    _camera.pitch = (float)MAX(-90, MIN(90, _camera.pitch + pitch));
    [self touched];
}
@end
