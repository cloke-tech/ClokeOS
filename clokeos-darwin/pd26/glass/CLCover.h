// CLCover.h - Liegt etwas über einer Ansicht (Karte, Rahmen, Abfrage), darf sie sich nicht allein neu zeichnen: AppKit malte sie sonst
// darüber. Der Fensterinhalt sagt mit -isCovered, dass es so ist, und zeichnet den Bereich dann als Ganzes.
#import <Cocoa/Cocoa.h>
@interface NSObject (CLCover)
- (BOOL)isCovered;
@end
static inline BOOL CLCovered(NSView *v, NSRect r)
{
    NSView *c = [[v window] contentView];

    if (c == nil || c == v || ![c respondsToSelector:@selector(isCovered)] || ![c isCovered])
        return NO;
    [c setNeedsDisplayInRect:[v convertRect:NSIntersectionRect(r, [v bounds]) toView:c]];
    return YES;
}
#define CL_COVERED \
- (void)setNeedsDisplay:(BOOL)yes { if (!yes || !CLCovered(self, [self bounds])) [super setNeedsDisplay:yes]; } \
- (void)setNeedsDisplayInRect:(NSRect)r { if (!CLCovered(self, r)) [super setNeedsDisplayInRect:r]; }
