/* Zeichen aus mehreren 16-Bit-Werten (appkit/clusters.m) */
#import <Foundation/Foundation.h>
@class NSFont;
BOOL ClkShapeGlyphs(NSString *s, NSRange r, NSUInteger *glyphs, NSFont *font);
int ClkFixCluster(NSMutableAttributedString *m, NSUInteger i, NSFont *font);
NSUInteger ClkStep(NSString *s, NSUInteger i, BOOL forward);
NSUInteger ClkDeleteStart(NSString *s, NSUInteger i);
NSRange ClkSnapRange(NSString *s, NSRange r);
