/* Privates Innenleben von ClokeOS' QuartzCore für iOS-Apps (CLKLayer.m) und die Schnittstelle zu UIKit und zum Fenster (ios/host). */
#import <QuartzCore/QuartzCore.h>
#include "clkdraw.h"

@interface CLKPixels : NSObject { @public uint32_t *px; int w, h; }   /* BGRA vormultipliziert, oben zuerst */
- (instancetype)initWithWidth:(int)w height:(int)h;
- (CGContextRef)newContext CF_RETURNS_RETAINED;   /* Ursprung unten links wie bei Quartz üblich */
@end

typedef struct {
    CGPoint position, anchorPoint; CGFloat zPosition, anchorPointZ;
    CGRect bounds, contentsRect, contentsCenter;
    CATransform3D transform, sublayerTransform;
    CGFloat opacity, cornerRadius, borderWidth, shadowOpacity, shadowRadius;
    CGSize shadowOffset;
    BOOL hidden, masksToBounds, doubleSided, geometryFlipped;
    __strong id backgroundColor, borderColor, shadowColor, shadowPath, contents;
} CLKProps;

@interface CALayer () {
@public
    CLKProps _p;
    __unsafe_unretained CALayer *_clkSuper;
    __unsafe_unretained id _clkDelegate;
    NSMutableArray<CALayer *> *_clkSubs;
    NSMutableDictionary *_clkExtra;
    NSMutableDictionary<NSString *, CAAnimation *> *_clkAnims;
    NSMutableArray<NSString *> *_clkAnimOrder;
    CLKPixels *_clkStore;          /* gezeichneter Inhalt (drawInContext:) */
    CGFloat _clkStoreScale; CGPoint _clkStoreOrigin;
    CALayer *_clkMask; __unsafe_unretained CALayer *_clkMaskOwner;
    CLKPixels *_clkShadow; CGSize _clkShadowSize; CGFloat _clkShadowRad, _clkShadowCorner;
    BOOL _clkNeedsLayout, _clkNeedsDisplay, _clkInLayout;
}
@end

/* Unschärfe hinter der Ebene (UIVisualEffectView, Leisten): blurRadius, saturation; die Tönung ist backgroundColor */
@interface CLKBackdropLayer : CALayer
@property CGFloat blurRadius, saturation;
@end

@protocol CLKLayerDelegate
- (BOOL)clkWantsDrawing;       /* NO: kein Zeichenpuffer nötig (UIView ohne eigenes drawRect:) */
@end

CLKPixels *clk_image_pixels(id cgimage);             /* zwischengespeichert am CGImage */
void clk_color(id cgcolor, double out[4]);           /* RGBA, nicht vormultipliziert */
void clk_set_dirty(void);                            /* beim nächsten Takt neu zeichnen */
void clk_set_frame_handler(void (*fn)(double now));  /* Fenster: einen Takt malen (nach Layout und Zeichnen) */
void clk_flush(void);                                /* sofort: Layout, Zeichnen, malen */
void clk_layout_and_display(CALayer *root);
/* malt den Baum; scale: Gerätepixel je Punkt. true: Animationen laufen */
void clk_render(CALayer *root, uint32_t *px, int w, int h, int stride, double scale);
extern int clk_frames, clk_live_animations;
