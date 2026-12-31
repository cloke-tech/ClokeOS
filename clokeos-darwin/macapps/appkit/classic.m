/* Programme, die gegen ein SDK vor macOS 26 gebaut sind oder UIDesignRequiresCompatibility setzen (mit SDK 26; ab 27 gilt der Schlüssel nicht mehr), bekommen
 * auf dem Mac die alten Maße: ein Popup ist 20 statt 24 hoch und sitzt mit Rand für den Schatten in einem 25 hohen Rahmen. Nibs mit festen Rahmen und
 * Auto Layout sind darauf abgestimmt (Logic Pros Einstellungen standen auf ClokeOS zu weit auseinander). Gezeichnet wird weiter Glas, nur in diesen Maßen.
 * Alle Zahlen am Mac gemessen (compat-Tests kpm, kpw, kpt). Größen: 0 regular, 1 small, 2 mini, 3 large. */
#import "clkclassic.h"
#import <objc/runtime.h>
#include <stdint.h>

uint32_t dyld_get_program_sdk_version(void);
BOOL ClkClassic(void) {
    static int known = -1;
    if (known < 0) {
        uint32_t sdk = dyld_get_program_sdk_version();
        known = sdk && (sdk < 0x001a0000 || (sdk < 0x001b0000 && [[[NSBundle mainBundle] objectForInfoDictionaryKey: @"UIDesignRequiresCompatibility"] boolValue]));
    }
    return known;
}

static int sz(int s) { return s < 0 ? 0 : s > 3 ? 3 : s; }
static NSEdgeInsets edges(ClkIn i) { return NSEdgeInsetsMake(i.t, i.l, i.b, i.r); }

static int seg_group(int style) {   /* 0 abgerundet, 1 texturiert abgerundet, 2 abgerundetes Rechteck und eckig texturiert, 3 getrennt, 4 kleine Quadrate */
    return style == 6 ? 4 : style == 3 ? 1 : style == 4 || style == 5 ? 2 : style == 8 ? 3 : 0;
}
CGFloat ClkClassicSegmentPad(int style, int size) {
    static const float p[5][4] = {{12, 10, 8, 15}, {14, 10, 6, 14}, {10, 8, 6, 13}, {10, 8, 6, 16}, {16, 12, 8, 16}};
    return p[seg_group(style)][sz(size)];
}
CGFloat ClkClassicHeight(ClkClassicKind k, int size, int style) {
    static const short h[][4] = {
        [CLS_POPUP] = {20, 16, 13, 28}, [CLS_COMBO] = {20, 16, 13, 20}, [CLS_SLIDER] = {20, 16, 13, 20}, [CLS_DIAL] = {24, 18, 24, 24}, [CLS_STEPPER] = {20, 16, 13, 20},
        [CLS_WELL] = {24, 20, 17, 32}, [CLS_FIELD] = {21, 19, 15, 21}, [CLS_SEARCH] = {22, 19, 17, 30}, [CLS_CHECK] = {16, 14, 11, 16}, [CLS_RADIO] = {16, 14, 11, 16}};
    static const short s[5][4] = {{22, 18, 15, 30}, {18, 16, 14, 18}, {20, 16, 13, 20}, {20, 16, 13, 28}, {21, 19, 17, 21}};
    return k == CLS_SEGMENT ? s[seg_group(style)][sz(size)] : h[k][sz(size)];
}
NSEdgeInsets ClkClassicInsets(ClkClassicKind k, int size, int style) {
    static const ClkIn in[][4] = {
        [CLS_POPUP] = {{1, 3, 4, 4}, {2, 4, 4, 4}, {1, 2, 2, 3}, {6, 5, 6, 5}}, [CLS_COMBO] = {{1, 1, 2, 3}, {1, 1, 2, 2}, {1, 1, 1, 3}, {1, 1, 2, 3}},
        [CLS_SLIDER] = {{2, 2, 6, 2}, {2, 2, 2, 2}, {2, 2, 2, 2}, {2, 2, 6, 2}}, [CLS_DIAL] = {{3, 2, 3, 2}, {1, 0, 1, 0}, {3, 2, 3, 2}, {3, 2, 3, 2}},
        [CLS_STEPPER] = {{4, 3, 4, 3}, {2, 2, 4, 2}, {2, 2, 3, 2}, {4, 3, 4, 3}}, [CLS_WELL] = {{2, 3, 2, 3}, {2, 3, 2, 3}, {2, 3, 2, 3}, {2, 3, 2, 3}},
        [CLS_FIELD] = {{0}}, [CLS_SEARCH] = {{0}}, [CLS_CHECK] = {{1, 2, 1, 0}, {1, 1, 1, 0}, {0}, {3, 3, 3, 0}}, [CLS_RADIO] = {{1, 2, 1, 0}, {1, 1, 0, 0}, {0}, {3, 3, 3, 0}}};
    static const ClkIn s[5][4] = {{{1, 2, 1, 2}, {1, 2, 2, 2}, {0, 1, 1, 1}, {5, 5, 5, 5}}, {{1, 1, 1, 1}, {1, 1, 1, 1}, {1, 1, 1, 1}, {1, 1, 1, 1}},
                                  {{1, 1, 2, 1}, {1, 1, 2, 1}, {1, 1, 2, 1}, {1, 1, 2, 1}}, {{2, 3, 2, 3}, {2, 3, 3, 3}, {1, 2, 2, 2}, {6, 6, 6, 6}}, {{1, 0, 1, 0}, {1, 0, 1, 0}, {1, 0, 1, 0}, {1, 0, 1, 0}}};
    return edges(k == CLS_SEGMENT ? s[seg_group(style)][sz(size)] : in[k][sz(size)]);
}
CGFloat ClkClassicBaseline(ClkClassicKind k, int size) {
    static const short b[][4] = {[CLS_POPUP] = {14, 12, 10, 18}, [CLS_COMBO] = {15, 12, 11, 15}, [CLS_SLIDER] = {14, 12, 10, 14}, [CLS_DIAL] = {0}, [CLS_STEPPER] = {14, 12, 9, 14},
                                 [CLS_WELL] = {16, 13, 11, 20}, [CLS_SEGMENT] = {15, 13, 11, 19}, [CLS_FIELD] = {15, 14, 12, 15}, [CLS_SEARCH] = {16, 14, 13, 20},
                                 [CLS_CHECK] = {13, 11, 9, 13}, [CLS_RADIO] = {13, 11, 9, 13}};
    return b[k][sz(size)];
}

BOOL ClkClassicButton(NSButtonCell *c, NSSize *body, NSEdgeInsets *in) {
    static const ClkIn push[4] = {{5, 7, 7, 7}, {4, 6, 7, 6}, {1, 2, 2, 2}, {6, 6, 6, 6}}, square[4] = {{3, 3, 4, 3}, {3, 3, 4, 3}, {2, 2, 2, 2}, {3, 3, 4, 3}},
                       help[4] = {{1, 3, 4, 2}, {1, 1, 2, 1}, {2, 1, 2, 2}, {1, 4, 8, 5}}, fold[4] = {{3, 4, 3, 4}, {2, 4, 3, 4}, {1, 3, 2, 3}, {3, 3, 3, 3}};
    static const short H[4] = {20, 16, 13, 28}, helpH[4] = {20, 16, 13, 26}, foldH[4] = {20, 16, 13, 24}, rectH[4] = {18, 16, 14, 18}, pad[4] = {16, 12, 10, 16};
    int style = (int) [c bezelStyle], z = sz((int) [c controlSize]), pos = (int) [c imagePosition];
    ClkIn i = {0};
    NSSize s;
    if (style == 7) i = (ClkIn) {3, 3, 3, 3}, s = NSMakeSize(H[z], H[z]);
    else if (style == 9) i = help[z], s = NSMakeSize(helpH[z], helpH[z]);
    else if (style == 14) i = fold[z], s = NSMakeSize(foldH[z], foldH[z]);
    else if (style == 1 || style == 2 || style == 12 || style == 13 || style == 15) {
        if (body) {
            NSAttributedString *t = pos == NSImageOnly || ![[c title] length] ? nil : style == 15
                ? [[[NSAttributedString alloc] initWithString: [c title] attributes: @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 11]}] autorelease] : [c attributedTitle];
            NSSize ts = t ? [t size] : NSZeroSize, im = [c image] && pos != NSNoImage ? [[c image] size] : NSZeroSize;
            CGFloat tw = t ? ceil(ts.width - .001) + 4 : 0, th = t ? floor(ts.height + .5) : 0, w = MAX(tw, im.width), h = MAX(th, im.height);
            if (t && im.width > 0 && pos != NSImageOverlaps) {
                if (pos == NSImageAbove || pos == NSImageBelow) h = th + 2 + im.height;
                else w = tw + im.width + (style > 2 ? 6 : 2);
            }
            s = style == 1 ? NSMakeSize(w + pad[z], H[z]) : style == 2 ? NSMakeSize(MAX(w, z == 2 ? 3 : 1) + pad[z], MAX(z == 2 ? 14 : H[z], h + (z == 3 ? 4 : 2)))
              : style == 15 ? NSMakeSize(MAX(w + 6, 18), h + 4) : NSMakeSize(MAX(w + 10, z == 1 ? 16 : 18), style == 13 && z == 3 ? 28 : rectH[z]);
        } else s = NSMakeSize(0, style == 1 || style == 2 ? H[z] : rectH[z]);
        if (style == 1) i = push[z]; else if (style == 2) i = square[z]; else if (style != 15) i.b = 1;
    } else return NO;
    if (body) *body = s;
    if (in) *in = edges(i);
    return YES;
}

NSRect ClkClassicBody(NSRect f, BOOL flipped, NSEdgeInsets in, CGFloat h) {
    CGFloat H = NSHeight(f), top = in.top + floor((H - h - in.top - in.bottom) / 2);
    if (h > H) h = H;
    top = MAX(0, MIN(top, H - h));
    return NSMakeRect(NSMinX(f) + in.left, NSMinY(f) + (flipped ? top : H - top - h), MAX(0, NSWidth(f) - in.left - in.right), h);
}

#pragma mark Einhängen

@interface NSView (ClkClassicPriv)
- (NSSize) intrinsicContentSize;
- (NSEdgeInsets) alignmentRectInsets;
@end
@interface NSSegmentedCell (ClkClassicPriv)
- (BOOL) isMenuIndicatorShownForSegment: (NSInteger) i;
- (NSInteger) segmentStyle;
@end
@implementation NSSegmentedCell (ClkClassic)
/* Unterklassen mit eigener Zeichnung (Logic Pros MASegmentedCell) sind am Mac breiter; für sie gilt das Maß aus NSSegmentedCell.m.sed */
- (BOOL) _clkClassic { return ClkClassic() && [self isMemberOfClass: [NSSegmentedCell class]]; }
- (CGFloat) _clkClassicWidthOfSegment: (NSInteger) i {
    int z = sz((int) [self controlSize]);
    CGFloat pad = ClkClassicSegmentPad((int) [self segmentStyle], z);
    NSString *t = [self labelForSegment: i];
    NSImage *im = [self imageForSegment: i];
    CGFloat w = pad + (im ? [im size].width : 0);
    if ([t length]) w += ceil([t sizeWithAttributes: @{NSFontAttributeName: [self font] ?: [NSFont systemFontOfSize: 13]}].width - .001) + (im ? 4 : 0);
    else if (!im) w += 7;
    static const short arrow[] = {11, 10, 9, 11};
    return [self isMenuIndicatorShownForSegment: i] ? w + arrow[z] : w;
}
@end

/* sizeToFit: Cocotron nahm bei Reglern NSCells 10000 × 10000. Linear bleibt die Länge, quer gilt die Eigenhöhe samt Rand; Popups nach dem längsten Eintrag */
static void fit_view(NSView *self) {
    NSSize i = [self intrinsicContentSize], s = [self frame].size;
    NSEdgeInsets in = [self alignmentRectInsets];
    if (i.width > 0) s.width = i.width + in.left + in.right;
    if (i.height > 0) s.height = i.height + in.top + in.bottom;
    [self setFrameSize: s];
}
@implementation NSSlider (ClkSizeToFit)
- (void) sizeToFit { fit_view(self); }
@end
@implementation NSProgressIndicator (ClkSizeToFit)
- (void) sizeToFit { fit_view(self); }
@end
@implementation NSLevelIndicator (ClkSizeToFit)
- (void) sizeToFit { fit_view(self); }
@end
@implementation NSColorWell (ClkSizeToFit)
- (void) sizeToFit { fit_view(self); }
@end
/* Cocotron fragte die Zelle nach _stepUpImage, das es nicht gibt */
@implementation NSStepper (ClkSizeToFit)
- (void) sizeToFit { fit_view(self); }
@end
@implementation NSComboBox (ClkSizeToFit)
- (void) sizeToFit {
    CGFloat w = 0;
    NSDictionary *a = @{NSFontAttributeName: [self font] ?: [NSFont systemFontOfSize: 13]};
    for (NSUInteger i = 0; i < [self numberOfItems]; i++) w = MAX(w, [[[self itemObjectValueAtIndex: i] description] sizeWithAttributes: a].width);
    w = MAX(w, [[self stringValue] sizeWithAttributes: a].width);
    NSEdgeInsets in = [self alignmentRectInsets];
    [self setFrameSize: NSMakeSize(ceil(w) + ([[self cell] controlSize] == 0 ? 15 : 12), [self intrinsicContentSize].height + in.top + in.bottom)];
}
@end

/* ohne gesetzte Schrift gilt am Mac 13 (compat-Test csf) */
@implementation NSSegmentedCell (ClkFont)
- (NSFont *) font { return [super font] ?: [NSFont systemFontOfSize: 13]; }
@end
@implementation NSDatePickerCell (ClkFont)
- (NSFont *) font { return [super font] ?: [NSFont systemFontOfSize: 13]; }
@end

/* text: Cocotrons Maß mit 6 Rand; mehrzeilige Felder bleiben höher */
NSSize ClkFieldSize(NSTextFieldCell *c, NSSize text) {
    static const short modern[] = {24, 22, 19, 24};
    int z = sz((int) [c controlSize]);
    CGFloat h = ClkClassic() ? ClkClassicHeight([c isKindOfClass: [NSSearchFieldCell class]] ? CLS_SEARCH : CLS_FIELD, z, 0) : modern[z], w = text.width - 6;
    return NSMakeSize(ClkClassic() ? ceil(w - .001) + 8 : ceil(w * 2 - .001) / 2 + 12, text.height > h + 6 ? text.height : h);
}
@implementation NSTextField (ClkBezelStyle)
- (NSTextFieldBezelStyle) bezelStyle { return [(NSTextFieldCell *) [self cell] bezelStyle]; }
- (void) setBezelStyle: (NSTextFieldBezelStyle) s { [(NSTextFieldCell *) [self cell] setBezelStyle: s]; [self setNeedsDisplay: YES]; }
@end

/* Regler und Stufenwähler ohne eigene Unterklasse: gezeichnet und gezogen wird im Körper */
static IMP slider_draw, stepper_draw;
static void draw_slider(NSSliderCell *self, SEL c, NSRect f, NSView *v) {
    if (ClkClassic() && [self isMemberOfClass: [NSSliderCell class]] && NSWidth(f) >= NSHeight(f) && [self sliderType] != NSCircularSlider) {
        int z = (int) [self controlSize];
        f = ClkClassicBody(f, [v isFlipped], ClkClassicInsets(CLS_SLIDER, z, 0), ClkClassicHeight(CLS_SLIDER, z, 0));
    }
    ((void (*)(id, SEL, NSRect, id)) slider_draw)(self, c, f, v);
}
static void draw_stepper(NSStepperCell *self, SEL c, NSRect f, NSView *v) {
    if (ClkClassic() && [self isMemberOfClass: [NSStepperCell class]]) {
        int z = (int) [self controlSize];
        f = ClkClassicBody(f, [v isFlipped], ClkClassicInsets(CLS_STEPPER, z, 0), ClkClassicHeight(CLS_STEPPER, z, 0));
    }
    ((void (*)(id, SEL, NSRect, id)) stepper_draw)(self, c, f, v);
}
__attribute__((constructor)) static void hook(void) {
    SEL s = @selector(drawWithFrame:inView:);
    slider_draw = method_setImplementation(class_getInstanceMethod([NSSliderCell class], s), (IMP) draw_slider);
    stepper_draw = method_setImplementation(class_getInstanceMethod([NSStepperCell class], s), (IMP) draw_stepper);
}
