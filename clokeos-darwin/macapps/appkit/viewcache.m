/* Ansichten in ein Bitmap oder einen fremden Kontext zeichnen; Cocotron hatte dafür nur NSUnimplementedMethod.
 * Gezeichnet wird die Ansicht mit allen sichtbaren Unteransichten, unabhängig vom Fenster (es muss keins geben). Wie bei Apple liegt die
 * untere linke Ecke des Rechtecks (bei gespiegelten Ansichten: die auf dem Schirm untere) im Nullpunkt des Kontexts. */
#import <AppKit/AppKit.h>
#import <objc/message.h>

@interface NSView (ClkIntern)
- (CGAffineTransform) transformToWindow;
- (CGAffineTransform) transformFromWindow;
- (void) setUpGState;
@end
@interface NSWindow (ClkIntern)
- (CGFloat) backingScaleFactor;
@end

id ClkAppearancePush(NSView *v);
void ClkAppearancePop(id old);
CGFloat ClkViewAlpha(NSView *v);   /* viewalpha.m */

static void draw_tree(NSView *v, NSView *root, NSRect rect, NSGraphicsContext *ctx, CGAffineTransform base) {
    CGFloat alpha = v == root ? 1 : ClkViewAlpha(v);
    if (v != root && ([v isHidden] || alpha <= 0)) return;
    /* der sichtbare Teil: Rechteck des Aufrufers geschnitten mit den eigenen Grenzen */
    rect = NSIntersectionRect(rect, [v bounds]);
    if (NSIsEmptyRect(rect)) return;
    CGContextRef c = [ctx graphicsPort];
    CGContextSaveGState(c);
    if (alpha < 1) {   /* mit Unteransichten als Gruppe */
        CGContextSetAlpha(c, alpha);
        CGContextBeginTransparencyLayer(c, NULL);
    }
    /* Beschneidung im Elternkontext bleibt für die Unteransichten bestehen, die Koordinaten der Ansicht gelten nur für sie selbst */
    CGAffineTransform t = CGAffineTransformConcat(CGAffineTransformConcat([v transformToWindow], [root transformFromWindow]), base);
    CGContextSaveGState(c);
    CGContextConcatCTM(c, t);
    CGContextClipToRect(c, rect);
    [[ctx focusStack] addObject: v];
    [v setUpGState];
    id look = ClkAppearancePush(v);
    if ([v layer] != nil && [v respondsToSelector: @selector(_clkDrawLayerBackedRect:)])
        ((void (*)(id, SEL, NSRect)) objc_msgSend)(v, @selector(_clkDrawLayerBackedRect:), rect);
    else
        [v drawRect: rect];
    ClkAppearancePop(look);
    [[ctx focusStack] removeLastObject];
    CGContextRestoreGState(c);
    for (NSView *s in [[[v subviews] copy] autorelease]) draw_tree(s, root, [v convertRect: rect toView: s], ctx, base);
    if (alpha < 1) CGContextEndTransparencyLayer(c);
    CGContextRestoreGState(c);
}

@implementation NSView (ClkViewCache)

- (void) displayRectIgnoringOpacity: (NSRect) rect inContext: (NSGraphicsContext *) context {
    if (context == nil) return;
    NSRect b = [self bounds];
    [self viewWillDraw];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext: context];
    draw_tree(self, self, rect, context, [self isFlipped] ? CGAffineTransformMake(1, 0, 0, -1, -b.origin.x, NSMaxY(b))
                                                          : CGAffineTransformMakeTranslation(-b.origin.x, -b.origin.y));
    [NSGraphicsContext restoreGraphicsState];
}

- (NSBitmapImageRep *) bitmapImageRepForCachingDisplayInRect: (NSRect) rect {
    CGFloat s = [self window] ? [[self window] backingScaleFactor] : 1;
    NSInteger w = ceil(rect.size.width * s), h = ceil(rect.size.height * s);
    if (w <= 0 || h <= 0) return nil;
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: w pixelsHigh: h bitsPerSample: 8
                             samplesPerPixel: 4 hasAlpha: YES isPlanar: NO colorSpaceName: NSDeviceRGBColorSpace bytesPerRow: 0 bitsPerPixel: 0];
    [r setSize: rect.size];
    return [r autorelease];
}

- (void) cacheDisplayInRect: (NSRect) rect toBitmapImageRep: (NSBitmapImageRep *) rep {
    if (rep == nil || NSIsEmptyRect(rect)) return;
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep: rep];
    if (ctx == nil) return;
    CGFloat sx = [rep pixelsWide] / rect.size.width, sy = [rep pixelsHigh] / rect.size.height;
    CGAffineTransform t = [self isFlipped] ? CGAffineTransformMake(1, 0, 0, -1, -rect.origin.x, NSMaxY(rect))
                                           : CGAffineTransformMakeTranslation(-rect.origin.x, -rect.origin.y);
    [self viewWillDraw];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext: ctx];
    draw_tree(self, self, rect, ctx, CGAffineTransformConcat(t, CGAffineTransformMakeScale(sx, sy)));
    CGContextFlush([ctx graphicsPort]);
    [NSGraphicsContext restoreGraphicsState];
}

@end
