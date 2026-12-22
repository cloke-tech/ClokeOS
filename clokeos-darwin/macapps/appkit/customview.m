/* NSCustomView -initWithCoder: wie in Darlings Cocotron, aber ohne Absturz, wenn die Klasse der Ansicht sich nicht anlegen lässt
 * (Logic Pro: Nibs mit Swift-/SwiftUI-Ansichten, +alloc/-initWithFrame: liefern nil; der Original-Code schreibt dann in newView->… und stürzt ab).
 * In dem Fall bleibt eine leere Ansicht stehen. */
#import <AppKit/NSView.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "NSCustomView.h"

/* Die Instanzvariablen von NSView sind geschützt: Zugriff über die ObjC-Laufzeit (Versatz einmal nachschlagen) */
static void *ck_ivar(id o, const char *name) {
    Ivar v = class_getInstanceVariable([NSView class], name);
    return v ? (char *)(__bridge void *)o + ivar_getOffset(v) : NULL;
}
#define CK_IV(o, T, n) (*(T *)ck_ivar((o), #n))

/* Auto Layout (appkit/autolayout.m): Bedingungen, translatesAutoresizingMaskIntoConstraints, Prioritäten. Diese Fassung ersetzt die aus
 * nib.subproj/NSCustomView.m samt deren Korrektur (NSCustomView.m.sed) und muss den Aufruf deshalb selbst enthalten. */
void CLKCustomViewDecoded(NSCoder *coder, id placeholder, NSView *view);

static id ck_customViewInitWithCoder(NSCustomView *self, SEL _cmd, NSCoder *coder) {
    if (![coder allowsKeyedCoding]) return self;
    NSString *className = [(NSKeyedUnarchiver *)coder decodeObjectForKey:@"NSClassName"];
    Class cls = className ? NSClassFromString(className) : nil;
    if (cls == nil) {
        NSLog(@"NSCustomView unknown class %@", className);
        return self;
    }
    NSRect frame = NSZeroRect;
    if ([coder containsValueForKey:@"NSFrame"]) frame = [coder decodeRectForKey:@"NSFrame"];
    else if ([coder containsValueForKey:@"NSFrameSize"]) frame.size = [coder decodeSizeForKey:@"NSFrameSize"];
    NSView *newView = [[cls alloc] initWithFrame:frame];
    if (newView == nil) {
        NSLog(@"NSCustomView: %@ liefert nil, leere Ansicht", className);
        return self;
    }
    if ([coder containsValueForKey:@"NSvFlags"]) {
        unsigned vFlags = [coder decodeIntForKey:@"NSvFlags"];
        CK_IV(newView, NSUInteger, _autoresizingMask) = vFlags & 0x3F;
        CK_IV(newView, BOOL, _autoresizesSubviews) = (vFlags & 0x100) ? YES : NO;
        CK_IV(newView, BOOL, _isHidden) = (vFlags & 0x80000000) ? YES : NO;
    }
    CK_IV(newView, BOOL, _autoresizesSubviews) = YES;
    if ([coder containsValueForKey:@"NSTag"]) CK_IV(newView, NSInteger, _tag) = [coder decodeIntForKey:@"NSTag"];
    NSArray *subviews = [coder decodeObjectForKey:@"NSSubviews"];
    NSEnumerator *rev = [subviews reverseObjectEnumerator];
    NSView *sub;
    while ((sub = [rev nextObject])) [CK_IV(newView, NSMutableArray *, _subviews) addObject:sub];
    [CK_IV(newView, NSMutableArray *, _subviews) makeObjectsPerformSelector:@selector(_setSuperview:) withObject:newView];
    [CK_IV(self, NSMutableArray *, _subviews) removeAllObjects];
    [newView setWantsLayer:[coder decodeBoolForKey:@"NSViewIsLayerTreeHost"]];
    [newView setLayerContentsRedrawPolicy:[coder decodeIntegerForKey:@"NSViewLayerContentsRedrawPolicy"]];
    CLKCustomViewDecoded(coder, self, newView);
    [self release];
    return (NSCustomView *)newView;
}

__attribute__((constructor)) static void ck_customview_init(void) {
    class_replaceMethod([NSCustomView class], @selector(initWithCoder:), (IMP)ck_customViewInitWithCoder, "@@:@");
}
