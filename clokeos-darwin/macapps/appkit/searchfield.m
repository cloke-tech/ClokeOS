/* Suchfeld (Kapsel mit Lupe links und Löschkreuz rechts), runder Textfeldrahmen und Hilfetexte in hell und dunkel. Cocotron malte den runden
 * Rahmen fest in Weiß und suchte Lupe und Kreuz als Bilder, die es hier nicht gibt; Hilfetexte waren fest hellgelb, die Schrift aber folgte
 * dem Erscheinungsbild (im dunklen Modus Weiß auf Gelb). */
#import <AppKit/AppKit.h>
#import <objc/message.h>

@interface NSColor (CLKSearchColors)
+ (NSColor *) secondaryLabelColor;
+ (NSColor *) labelColor;
@end
@interface NSTextFieldCell (CLKSearchDraw)
- (void) drawInteriorWithFrame: (NSRect) f inView: (NSView *) v;
@end

static BOOL is_dark(void) {
    SEL s = sel_registerName("_clokeIsDark"); Class a = NSClassFromString(@"NSAppearance");
    return [a respondsToSelector: s] && ((BOOL (*)(id, SEL)) objc_msgSend)(a, s);
}

// aus NSTextFieldCell drawWithFrame:inView: (patches/…/NSTextFieldCell.m.sed)
void ClkDrawRoundBezel(NSRect f) {
    BOOL d = is_dark();
    NSRect r = NSInsetRect(f, .5, .5);
    CGFloat rad = r.size.height / 2;
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect: r xRadius: rad yRadius: rad];
    [(d ? [NSColor colorWithCalibratedWhite: 1 alpha: .08] : [NSColor colorWithCalibratedWhite: 1 alpha: 1]) setFill]; [p fill];
    [(d ? [NSColor colorWithCalibratedWhite: 1 alpha: .16] : [NSColor colorWithCalibratedWhite: 0 alpha: .18]) setStroke]; [p setLineWidth: 1]; [p stroke];
}

// aus NSToolTipWindow orderFront: (patches/…/NSToolTipWindow.m.sed)
void ClkStyleToolTip(NSWindow *w, NSTextField *t) {
    BOOL d = is_dark();
    [w setBackgroundColor: d ? [NSColor colorWithCalibratedWhite: .2 alpha: 1] : [NSColor colorWithCalibratedWhite: .96 alpha: 1]];
    [t setDrawsBackground: NO];
    [t setTextColor: d ? [NSColor colorWithCalibratedWhite: .92 alpha: 1] : [NSColor colorWithCalibratedWhite: .12 alpha: 1]];
}

@implementation NSSearchFieldCell (CLKSearchField)
- (NSRect) searchButtonRectForBounds: (NSRect) b { return NSMakeRect(b.origin.x + 6, b.origin.y + floor((b.size.height - 14) / 2), 14, 14); }
- (NSRect) cancelButtonRectForBounds: (NSRect) b { return NSMakeRect(NSMaxX(b) - 20, b.origin.y + floor((b.size.height - 14) / 2), 14, 14); }
- (NSRect) titleRectForBounds: (NSRect) b {
    NSRect r = [super titleRectForBounds: b];
    r.origin.x = b.origin.x + 21; r.size.width = b.size.width - 21 - 22;
    return r;
}
- (void) resetSearchButtonCell { }
- (void) resetCancelButtonCell { }
- (void) drawWithFrame: (NSRect) f inView: (NSView *) v {
    [super drawWithFrame: f inView: v];
    NSRect r = [self searchButtonRectForBounds: f];
    BOOL fl = [v isFlipped]; CGFloat up = fl ? 1 : -1;
    NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect: NSMakeRect(r.origin.x + 1.5, NSMidY(r) - (fl ? 5.5 : 2.5), 8, 8)];
    [p moveToPoint: NSMakePoint(r.origin.x + 8.4, NSMidY(r) + up * 1.4)]; [p lineToPoint: NSMakePoint(r.origin.x + 12, NSMidY(r) + up * 5)];
    [p setLineWidth: 1.4]; [p setLineCapStyle: NSRoundLineCapStyle]; [[NSColor secondaryLabelColor] setStroke]; [p stroke];
    if (![[self stringValue] length]) return;
    r = NSInsetRect([self cancelButtonRectForBounds: f], .5, .5);
    [[NSColor secondaryLabelColor] setFill]; [[NSBezierPath bezierPathWithOvalInRect: r] fill];
    p = [NSBezierPath bezierPath]; CGFloat x = NSMidX(r), y = NSMidY(r);
    [p moveToPoint: NSMakePoint(x - 2.5, y - 2.5)]; [p lineToPoint: NSMakePoint(x + 2.5, y + 2.5)]; [p moveToPoint: NSMakePoint(x + 2.5, y - 2.5)]; [p lineToPoint: NSMakePoint(x - 2.5, y + 2.5)];
    [p setLineWidth: 1.4]; [p setLineCapStyle: NSRoundLineCapStyle]; [[NSColor colorWithCalibratedWhite: is_dark() ? .15 : 1 alpha: 1] setStroke]; [p stroke];
}
// Klick auf das Kreuz leert das Feld und schickt die Aktion (wie bei Apple)
- (BOOL) trackMouse: (NSEvent *) e inRect: (NSRect) f ofView: (NSView *) v untilMouseUp: (BOOL) up {
    NSPoint p = [v convertPoint: [e locationInWindow] fromView: nil];
    if ([[self stringValue] length] && NSPointInRect(p, NSInsetRect([self cancelButtonRectForBounds: f], -3, -3))) {
        [(NSControl *) v abortEditing]; [(NSControl *) v setStringValue: @""];
        [(NSControl *) v sendAction: [(NSControl *) v action] to: [(NSControl *) v target]];
        return YES;
    }
    return [super trackMouse: e inRect: f ofView: v untilMouseUp: up];
}
@end
