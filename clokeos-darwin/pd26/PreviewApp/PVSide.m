// PVSide.m - ClokeOS: siehe PVSide.h
#import "PVSide.h"
#import "CLCover.h"
#import "CLIcons.h"
#include "clthumb.h"
#include <sys/stat.h>

#define HEAD 44                 // Umschalter Seiten / Inhalt
#define ROW 27                  // Zeile im Inhaltsverzeichnis
#define PICTURE_H 92
#define KEEP 80                 // so viele Seitenbilder neben den sichtbaren bleiben im Speicher
static NSString *const Thumbs = @"PVThumbs";
static NSMutableDictionary *thumbs;             // Pfad -> CGImage oder NSNull (kein Bild möglich)

static void thumbDone(const char *path, int64_t mtime, uint8_t *px, int w, int h)
{
    NSString *key = [[NSString alloc] initWithUTF8String:path];

    dispatch_async(dispatch_get_main_queue(), ^{
        CGImageRef i = NULL;

        if (px) {
            CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
            CFDataRef d = CFDataCreate(NULL, px, (CFIndex)w * h * 4);
            CGDataProviderRef p = CGDataProviderCreateWithCFData(d);

            i = CGImageCreate(w, h, 8, 32, (size_t)w * 4, rgb, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big, p, NULL, true, kCGRenderingIntentDefault);
            CGDataProviderRelease(p);
            CFRelease(d);
            CGColorSpaceRelease(rgb);
            free(px);
        }
        if (key)
            thumbs[key] = i ? (id)i : [NSNull null];
        CGImageRelease(i);
        [[NSNotificationCenter defaultCenter] postNotificationName:Thumbs object:nil];
        [key release];
    });
}
static NSString *plain(NSString *s)
{
    s = [s stringByReplacingOccurrencesOfString:@"\\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\\t" withString:@" "];
    return [s stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
}

@implementation PVSide
@synthesize delegate, editable;

- (instancetype)initWithFrame:(NSRect)r
{
    if ((self = [super initWithFrame:r]) == nil)
        return nil;
    _tiles = [[NSMutableDictionary alloc] init];
    _picked = [[NSMutableIndexSet alloc] init];
    _switch = [[PDSegments alloc] init];
    _switch->labels = [@[ NSLocalizedString(@"Pages", @""), NSLocalizedString(@"Contents", @"") ] retain];
    _gap = _row = -1;
    if (thumbs == nil) {
        thumbs = [[NSMutableDictionary alloc] init];
        cl_thumb_setup(thumbDone);
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(thumb:) name:Thumbs object:nil];
    [self registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    return self;
}
- (void)dealloc
{
    [self stop];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_paths release];
    [_heads release];
    [_tiles release];
    [_picked release];
    [_asked release];
    [_switch release];
    free(_y);
    [super dealloc];
}
- (void)thumb:(NSNotification *)n
{
    if (_paths)
        [self setNeedsDisplay:YES];
}
CL_COVERED
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)stop
{
    [_doc want:nil for:self first:NO];
    [_doc release];
    _doc = nil;
    [_tiles removeAllObjects];
}

// ---- Inhalt und Lage ----

- (BOOL)outline { return _contents && [_heads count]; }
- (CGFloat)head { return [_heads count] ? HEAD : 6; }
- (NSSize)thumbOf:(int)i
{
    CGFloat w = NSWidth([self bounds]) - 52;

    if (_paths)
        return NSMakeSize(w, PICTURE_H);
    NSSize s = [_doc sizeOfPage:i];
    CGFloat k = MIN(w / MAX(1, s.width), 158 / MAX(1, s.height));
    return NSMakeSize(MAX(12, floor(s.width * k)), MAX(12, floor(s.height * k)));
}
- (void)measure
{
    CGFloat y = 4;

    _n = [self outline] ? (int)[_heads count] : _paths ? (int)[_paths count] : [_doc pages];
    free(_y);
    _y = malloc((size_t)(_n + 1) * sizeof *_y);
    for (int i = 0; i < _n; i++) {
        _y[i] = y;
        y += [self outline] ? ROW : [self thumbOf:i].height + 32;
    }
    _y[_n] = y + 8;
    [self clamp];
}
- (void)clamp { _off = _y ? MAX(0, MIN(_off, _y[_n] - (NSHeight([self bounds]) - [self head]))) : 0; }
- (void)setFrameSize:(NSSize)s
{
    [super setFrameSize:s];
    [self measure];
}
- (void)setDoc:(CLDoc *)doc
{
    if (doc == _doc)
        return;
    [self stop];
    _doc = [doc retain];
    [_heads release];
    _heads = nil;
    [_picked removeAllIndexes];
    _contents = NO;
    _current = _anchor = 0;
    _row = -1;
    _off = 0;
    [self measure];
    [self setNeedsDisplay:YES];
    [doc ask:@[ @"outline" ] done:^(NSArray *lines, NSString *answer) {
        NSMutableArray *a = [NSMutableArray array];

        for (NSString *l in lines) {
            NSArray *f = [l componentsSeparatedByString:@"\t"];

            if ([f count] >= 4)
                [a addObject:@{ @"l": @(MIN([f[0] intValue], 6)), @"p": @([f[1] intValue]), @"y": @([f[2] doubleValue]), @"t": plain(f[3]) }];
        }
        if (_doc != doc || ![a count])
            return;
        _heads = [a copy];
        [self measure];
        [self setNeedsDisplay:YES];
    }];
}
- (void)setPaths:(NSArray *)paths
{
    if (paths == _paths || [paths isEqual:_paths])
        return;
    [_paths release];
    _paths = [paths copy];
    [self measure];
    [self setNeedsDisplay:YES];
}
- (void)sync
{
    int n = _n;
    CGFloat all = _y ? _y[_n] : 0, half = n > 1 ? _y[n / 2] : 0;

    if (_doc == nil || [self outline])
        return;
    [self measure];
    if (n == _n && all == _y[_n] && (n < 2 || half == _y[n / 2]))
        return;
    if (n != _n)
        [_picked removeAllIndexes];
    _current = MIN(_current, MAX(0, _n - 1));
    [self setNeedsDisplay:YES];
}
- (void)refresh
{
    _version++;
    if (_late)
        return;
    _late = YES;                        // beim Schreiben ändert sich die Seite oft: höchstens alle halbe Sekunde neu
    [self performSelector:@selector(later) withObject:nil afterDelay:.5];
}
- (void)later
{
    _late = NO;
    [self setNeedsDisplay:YES];
}
- (int)rowOfPage:(int)page              // die angeklickte Überschrift, sonst die erste auf dieser Seite, sonst die letzte davor
{
    int before = -1;

    if (_row >= 0 && _row < (int)[_heads count] && [_heads[_row][@"p"] intValue] == page)
        return _row;
    for (int i = 0; i < (int)[_heads count]; i++) {
        int p = [_heads[i][@"p"] intValue];

        if (p == page)
            return i;
        if (p >= 0 && p < page)
            before = i;
    }
    return before;
}
- (void)head:(int)row
{
    if (row < 0 || row >= (int)[_heads count] || [_heads[row][@"p"] intValue] < 0)
        return;
    _row = row;
    [delegate side:self goTo:[_heads[row][@"p"] intValue] at:[_heads[row][@"y"] doubleValue]];
    [self show:row];
    [self setNeedsDisplay:YES];
}
- (void)show:(int)i
{
    CGFloat h = NSHeight([self bounds]) - [self head];

    if (i < 0 || i >= _n)
        return;
    if (_y[i] < _off)
        _off = _y[i] - 8;
    else if (_y[i + 1] > _off + h)
        _off = _y[i + 1] - h;
    [self clamp];
}
- (void)setCurrent:(int)i
{
    if (i == _current && (_paths || [_picked count]))
        return;
    _current = i;
    if (!_paths && ![_picked containsIndex:(NSUInteger)MAX(0, i)]) {
        [_picked removeAllIndexes];
        [_picked addIndex:(NSUInteger)MAX(0, i)];
        _anchor = i;
    }
    if (_down.x <= 0)
        [self show:[self outline] ? [self rowOfPage:i] : i];
    [self setNeedsDisplay:YES];
}
- (void)pickPages:(NSRange)r
{
    [self sync];
    [_picked removeAllIndexes];
    [_picked addIndexesInRange:r];
    _current = _anchor = (int)r.location;
    if (![self outline])
        [self show:_current];
    [self setNeedsDisplay:YES];
}
- (NSIndexSet *)picked { return [_picked count] ? _picked : [NSIndexSet indexSetWithIndex:(NSUInteger)MAX(0, _current)]; }

// ---- zeichnen ----

- (void)tileDrawn:(CLDocTile *)t
{
    if (t->image)
        _tiles[@(t->page)] = t;
    [self setNeedsDisplay:YES];
}
- (int)rowAt:(CGFloat)y
{
    int a = 0, b = _n;

    y += _off - [self head];
    while (a + 1 < b) {
        int m = (a + b) / 2;

        _y[m] <= y ? (a = m) : (b = m);
    }
    return a;
}
- (NSRect)cell:(int)i { return NSMakeRect(8, [self head] + _y[i] - _off, NSWidth([self bounds]) - 16, _y[i + 1] - _y[i] - ([self outline] ? 0 : 6) - (i + 1 == _n ? 8 : 0)); }
- (void)drawRect:(NSRect)dirty
{
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    NSRect b = [self bounds];
    BOOL focus = [[self window] firstResponder] == self;
    CGFloat back = [[self window] backingScaleFactor] ?: 1;
    NSMutableArray *want = [NSMutableArray array];
    int first = _n ? [self rowAt:[self head]] : 0, last = first;

    [PDSide() setFill];
    NSRectFill(dirty);
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(0, [self head], NSWidth(b), NSHeight(b) - [self head]));
    for (int i = first; i < _n && NSMinY([self cell:i]) < NSMaxY(b); i++) {
        NSRect r = [self cell:i];

        last = i;
        if ([self outline]) {
            NSDictionary *h = _heads[i];
            BOOL here = i == [self rowOfPage:_current];
            CGFloat x = NSMinX(r) + 8 + 13 * [h[@"l"] intValue];
            NSString *page = [h[@"p"] intValue] >= 0 ? [NSString stringWithFormat:@"%d", [h[@"p"] intValue] + 1] : @"";
            NSDictionary *look = PDText(PDFont(here || [h[@"l"] intValue] == 0 ? @"Inter-Medium" : @"Inter-Regular", 12.5), PDInk()), *thin = PDText(PDFont(@"Inter-Regular", 11.5), PDFaint());
            CGFloat w = [page sizeWithAttributes:thin].width;

            if (here)
                PDDrawSelection(NSInsetRect(r, 0, 1), NO);
            [PDFitted(h[@"t"], look, NSMaxX(r) - x - w - 16) drawAtPoint:NSMakePoint(x, floor(NSMidY(r) - 8)) withAttributes:look];
            [page drawAtPoint:NSMakePoint(NSMaxX(r) - w - 7, floor(NSMidY(r) - 7)) withAttributes:thin];
            continue;
        }
        NSSize t = [self thumbOf:i];
        NSRect box = NSMakeRect(floor(NSMidX(r) - t.width / 2), NSMinY(r) + 7, t.width, t.height);
        BOOL on = _paths ? i == _current : [_picked containsIndex:(NSUInteger)i];
        CGImageRef image = NULL;
        NSString *name = nil;

        if (on)
            PDFillRounded(r, 11, focus && !_paths ? PDAlpha(CLAccent(), PDDark() ? .34 : .2) : PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .11 : .075));
        if (_paths) {
            NSString *path = _paths[i];
            id have = thumbs[path];
            struct stat st;

            name = [path lastPathComponent];
            if (have == nil && !stat([path fileSystemRepresentation], &st))
                cl_thumb_want([path fileSystemRepresentation], st.st_mtime, st.st_size);
            image = have && have != [NSNull null] ? (CGImageRef)have : NULL;
            if (image) {
                CGFloat k = MIN(1. * NSWidth(box) / CGImageGetWidth(image), NSHeight(box) / CGImageGetHeight(image)), w = floor(CGImageGetWidth(image) * k), h = floor(CGImageGetHeight(image) * k);

                box = NSMakeRect(floor(NSMidX(box) - w / 2), floor(NSMidY(box) - h / 2), w, h);
            } else if (have)
                CLDrawIcon(CLPathIcon(path), NSMakeRect(NSMidX(box) - 32, NSMidY(box) - 32, 64, 64), 1);
        } else {
            CLDocTile *tile = _tiles[@(i)];

            name = [NSString stringWithFormat:@"%d", i + 1];
            image = tile ? tile->image : NULL;
            if (tile == nil || (tile->version != _version && !_late)) {
                CLDocTile *n = [[[CLDocTile alloc] init] autorelease];

                n->page = i;
                n->w = n->tw = (int)(t.width * back);
                n->h = n->th = (int)(t.height * back);
                n->version = _version;
                [want addObject:n];
            }
            PDFillRounded(NSOffsetRect(NSInsetRect(box, -1, -1), 0, .5), 2, [NSColor colorWithCalibratedWhite:0 alpha:PDDark() ? .5 : .17]);
            [[NSColor whiteColor] setFill];
            NSRectFill(box);
        }
        if (image) {
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, NSMinX(box), NSMaxY(box));
            CGContextScaleCTM(c, 1, -1);
            CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
            CGContextDrawImage(c, CGRectMake(0, 0, NSWidth(box), NSHeight(box)), image);
            CGContextRestoreGState(c);
        }
        BOOL here = i == _current;
        NSDictionary *look = PDText(PDFont(here ? @"Inter-SemiBold" : @"Inter-Regular", 11), here ? [NSColor whiteColor] : PDFaint());
        name = PDFitted(name, look, NSWidth(r) - 18);
        NSSize s = [name sizeWithAttributes:look];
        CGFloat y = NSMaxY(r) - 18;
        if (here)
            PDFillRounded(NSMakeRect(floor(NSMidX(r) - s.width / 2) - 7, y - 1, s.width + 14, 16), 8, CLAccent());
        [name drawAtPoint:NSMakePoint(floor(NSMidX(r) - s.width / 2), floor(y + 7 - s.height / 2)) withAttributes:look];
    }
    if (_gap >= 0) {                    // hierhin käme das Gezogene
        CGFloat y = [self head] + _y[_gap] - _off - 3;

        PDFillRounded(NSMakeRect(14, y - 1.5, NSWidth(b) - 28, 3), 1.5, CLAccent());
        PDFillRounded(NSMakeRect(9, y - 4, 8, 8), 4, CLAccent());
    }
    if (_moving) {
        CLDocTile *tile = _tiles[@([_picked firstIndex])];
        NSRect g = NSMakeRect(_last.x - 30, _last.y - 20, 60, 78);
        NSString *n = [NSString stringWithFormat:@"%d", (int)[_picked count]];

        if (tile && tile->image) {
            CGFloat k = MIN(60. / tile->w, 78. / tile->h);

            CGContextSaveGState(c);
            CGContextSetAlpha(c, .8);
            CGContextTranslateCTM(c, NSMinX(g), NSMinY(g) + tile->h * k);
            CGContextScaleCTM(c, 1, -1);
            CGContextDrawImage(c, CGRectMake(0, 0, tile->w * k, tile->h * k), tile->image);
            CGContextRestoreGState(c);
        }
        if ([_picked count] > 1) {
            NSDictionary *look = PDText(PDFont(@"Inter-SemiBold", 11), [NSColor whiteColor]);
            CGFloat w = MAX(18, [n sizeWithAttributes:look].width + 10);

            PDFillRounded(NSMakeRect(NSMinX(g) - 8, NSMinY(g) - 8, w, 18), 9, PDFixed(0xe5383b));
            [n drawAtPoint:NSMakePoint(NSMinX(g) - 8 + (w - [n sizeWithAttributes:look].width) / 2, NSMinY(g) - 6) withAttributes:look];
        }
    }
    CGContextRestoreGState(c);
    if ([_heads count]) {
        _switch->selected = _contents;
        [_switch drawCenteredIn:NSMakeRect(0, 0, NSWidth(b), HEAD - 4)];
    }
    NSRect s = [self scroller];
    if (NSHeight(s) > 0) {
        [[NSColor colorWithCalibratedWhite:PDDark() ? 1 : 0 alpha:_bar ? .5 : .22] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:s xRadius:3 yRadius:3] fill];
    }
    if (_doc && ![self outline] && !_paths) {
        for (NSNumber *k in [_tiles allKeys])
            if ([k intValue] < first - KEEP || [k intValue] > last + KEEP)
                [_tiles removeObjectForKey:k];
        // bestellt wird, wenn andere Seiten zu sehen sind oder sie sich geändert haben; was schon unterwegs ist, kommt von selbst
        NSString *key = [NSString stringWithFormat:@"%d %d %d %g", first, last, _version, NSWidth(b)];
        if (!_late && ![key isEqual:_asked]) {
            [_asked release];
            _asked = [key copy];
            [_doc want:want for:self first:NO];
        }
    }
}
- (NSRect)scroller
{
    CGFloat h = NSHeight([self bounds]) - [self head] - 8, all = _y ? _y[_n] : 0, l;

    if (all <= h + 8 || h < 40)
        return NSZeroRect;
    l = MAX(28, h * h / all);
    return NSMakeRect(NSWidth([self bounds]) - 8, [self head] + 4 + (h - l) * _off / (all - h - 8), 6, l);
}

// ---- Maus und Tasten ----

- (void)scrollWheel:(NSEvent *)e
{
    _off -= CLScrollPoints(e);
    [self clamp];
    [self setNeedsDisplay:YES];
}
- (int)gapAt:(CGFloat)y                 // vor welche Seite
{
    if (!_n)
        return 0;
    int i = [self rowAt:y];

    return y > NSMidY([self cell:i]) ? i + 1 : i;
}
- (void)pick:(int)i flags:(NSUInteger)f
{
    if (f & NSShiftKeyMask) {
        [_picked removeAllIndexes];
        [_picked addIndexesInRange:NSMakeRange((NSUInteger)MIN(i, _anchor), (NSUInteger)abs(i - _anchor) + 1)];
    } else if (f & NSCommandKeyMask) {
        if ([_picked containsIndex:(NSUInteger)i] && [_picked count] > 1)
            [_picked removeIndex:(NSUInteger)i];
        else
            [_picked addIndex:(NSUInteger)i];
        _anchor = i;
    } else {
        [_picked removeAllIndexes];
        [_picked addIndex:(NSUInteger)i];
        _anchor = i;
    }
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSRect s = NSInsetRect([self scroller], -4, 0);
    int i;

    [[self window] makeFirstResponder:self];
    _moving = NO;
    _down = NSZeroPoint;
    if (NSHeight(s) > 0 && p.x >= NSMinX(s) && p.y > [self head]) {
        _bar = YES;
        _barFrom = NSPointInRect(p, s) ? p.y - NSMinY(s) : NSHeight(s) / 2;
        [self mouseDragged:e];
        return;
    }
    if (p.y < [self head]) {
        NSInteger seg = [_heads count] ? [_switch segmentAt:p] : -1;

        if (seg >= 0 && seg != _contents) {
            _contents = seg == 1;
            _off = 0;
            [self measure];
            [self show:[self outline] ? [self rowOfPage:_current] : _current];
            [self setNeedsDisplay:YES];
        }
        return;
    }
    if (!_n || !NSPointInRect(p, [self cell:(i = [self rowAt:p.y])]))
        return;
    if ([self outline]) {
        [self head:i];
        return;
    }
    if (_paths) {
        [delegate side:self open:_paths[i]];
        return;
    }
    _down = _last = p;
    if (([e modifierFlags] & (NSShiftKeyMask | NSCommandKeyMask)) || ![_picked containsIndex:(NSUInteger)i])
        [self pick:i flags:[e modifierFlags]];
    if (!([e modifierFlags] & NSCommandKeyMask))
        [delegate side:self goTo:i at:0];
}
- (void)mouseDragged:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];

    if (_bar) {
        CGFloat h = NSHeight([self bounds]) - [self head] - 8, l = NSHeight([self scroller]);

        _off = (p.y - _barFrom - [self head] - 4) / MAX(1, h - l) * (_y[_n] - h - 8);
        [self clamp];
        [self setNeedsDisplay:YES];
        return;
    }
    if (_down.x <= 0 || _paths || !editable || (!_moving && hypot(p.x - _down.x, p.y - _down.y) < 6))
        return;
    _moving = YES;
    _last = p;
    if (p.y < [self head] + 24 || p.y > NSHeight([self bounds]) - 24) {
        _off += p.y < [self head] + 24 ? -12 : 12;
        [self clamp];
    }
    _gap = [self gapAt:p.y];
    [self setNeedsDisplay:YES];
}
- (void)mouseUp:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    int gap = _gap;
    BOOL moved = _moving;

    _gap = -1;
    _moving = _bar = NO;
    if (moved) {
        NSUInteger a = [_picked firstIndex], n = [_picked count];

        // an der eigenen Stelle abgelegt ändert nichts
        if (gap >= 0 && (![_picked containsIndexesInRange:NSMakeRange(a, n)] || gap < (int)a || gap > (int)(a + n)))
            [delegate side:self move:[[_picked copy] autorelease] before:gap];
    } else if (_down.x > 0 && !([e modifierFlags] & (NSShiftKeyMask | NSCommandKeyMask)) && [_picked count] > 1)
        [self pick:[self rowAt:p.y] flags:0];
    _down = NSZeroPoint;
    [self setNeedsDisplay:YES];
}
- (NSMenu *)menuForEvent:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    int i;

    if (_paths || [self outline] || !_n || p.y < [self head] || !NSPointInRect(p, [self cell:(i = [self rowAt:p.y])]))
        return nil;
    if (![_picked containsIndex:(NSUInteger)i])
        [self pick:i flags:0];
    return [delegate side:self menuFor:[self picked]];
}
- (void)keyDown:(NSEvent *)e
{
    unichar c = [[e charactersIgnoringModifiers] length] ? [[e charactersIgnoringModifiers] characterAtIndex:0] : 0;
    int to = _current + (c == NSUpArrowFunctionKey || c == NSLeftArrowFunctionKey ? -1 : c == NSDownArrowFunctionKey || c == NSRightArrowFunctionKey ? 1 : 0);

    if (to == _current) {
        [super keyDown:e];
        return;
    }
    if ([self outline]) {               // zur Seite der nächsten Überschrift
        [self head:[self rowOfPage:_current] + (to - _current)];
        return;
    }
    if (to < 0 || to >= _n)
        return;
    if (_paths) {
        [delegate side:self open:_paths[to]];
        return;
    }
    if ([e modifierFlags] & NSShiftKeyMask)
        [self pick:to flags:NSShiftKeyMask];
    else
        [self pick:to flags:0];
    [delegate side:self goTo:to at:0];
}

// ---- Dateien ablegen ----

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)i { return [self draggingUpdated:i]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)i
{
    if (!editable || _paths || [self outline])
        return NSDragOperationNone;
    _gap = [self gapAt:[self convertPoint:[i draggingLocation] fromView:nil].y];
    [self setNeedsDisplay:YES];
    return NSDragOperationCopy;
}
- (void)draggingExited:(id<NSDraggingInfo>)i
{
    _gap = -1;
    [self setNeedsDisplay:YES];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)i
{
    NSArray *files = [[i draggingPasteboard] propertyListForType:NSFilenamesPboardType];
    int gap = _gap;

    [self draggingExited:i];
    if (gap < 0 || ![files count])
        return NO;
    [delegate side:self dropped:files before:gap];
    return YES;
}
@end
