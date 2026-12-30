/* NSView alphaValue (am Mac gemessen, Test alp): der Wert bleibt, wie er gesetzt wurde (auch über 1 und unter 0), ändert isHidden und hitTest: nicht.
 * Eine Ansicht mit Deckkraft unter 1 wird samt Unteransichten als Gruppe aufgetragen, bei 0 gar nicht gezeichnet. Sie ist nicht deckend: wer in ihr
 * neu zeichnet, muss bei dem anfangen, was dahinter liegt (opaqueAncestor). NSView.m.sed ruft die Funktionen. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

static char key;
static BOOL used;      /* solange niemand alphaValue setzt, kostet es nichts */
static NSView *group;  /* Ansicht, deren Gruppe gerade gezeichnet wird */

CGFloat ClkViewAlpha(NSView *v) {
    id a = used ? objc_getAssociatedObject(v, &key) : nil;
    return a ? [a doubleValue] : 1;
}
void ClkViewSetAlpha(NSView *v, CGFloat a) {
    if (a == ClkViewAlpha(v)) return;
    if (a != 1) used = YES;
    objc_setAssociatedObject(v, &key, a == 1 ? nil : @(a), OBJC_ASSOCIATION_RETAIN);
    [v setNeedsDisplay: YES];
    [[v superview] setNeedsDisplayInRect: [v frame]];
}
/* Ansicht, bei der das Zeichnen von v beginnen muss, wenn v in einer durchscheinenden steckt, sonst nil */
NSView *ClkViewBehindAlpha(NSView *v) {
    if (!used) return nil;
    NSView *behind = nil;
    for (NSView *p = v; p; p = [p superview]) if (ClkViewAlpha(p) < 1 && [p superview]) behind = [p superview];
    return behind;
}
/* YES: rect ist erledigt */
BOOL ClkViewDrawAlpha(NSView *v, NSRect rect) {
    if (!used || group == v) return NO;
    CGFloat a = ClkViewAlpha(v);
    if (a >= 1) return NO;
    if (a <= 0) return YES;
    if (![v canDraw]) return NO;
    [v lockFocus];
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    CGContextClipToRect(c, rect);
    CGContextSetAlpha(c, a);
    CGContextBeginTransparencyLayer(c, NULL);
    NSView *before = group;
    group = v;
    [v displayRectIgnoringOpacity: rect];
    group = before;
    CGContextEndTransparencyLayer(c);
    [v unlockFocus];
    return YES;
}
