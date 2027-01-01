# ClokeOS: setSelectedSegment:-1 (oder außerhalb) wählt wie bei Apple nichts aus, statt mit einem ungültigen Index in die Segmentliste zu greifen
# (NSRangeException in Logic Pros Transportleiste).
/^- \(void\) setSelectedSegment: \(NSInteger\) segment \{$/,/^\}$/s/^    \[\[_segments objectAtIndex: segment\] setSelected: YES\];$/    if (segment >= 0 \&\& segment < (NSInteger) [_segments count])\n        [[_segments objectAtIndex: segment] setSelected: YES];\n    else\n        _selectedSegment = -1;/
# ClokeOS: _labelRectForSegment:inFrame:withView: (privat bei Apple; Logic Pros MASegmentedCell überschreibt es und ruft super): das
# Rechteck der Beschriftung im Segment, waagerecht 10 Punkte eingerückt, senkrecht in der Mitte auf Schrifthöhe
s/^- \(NSSize\) cellSize \{$/- (NSRect) _labelRectForSegment: (NSInteger) segment inFrame: (NSRect) frame withView: (NSView *) view {\n    \/* am Mac gemessen: Text + 8 mittig in der Segmentbreite (nicht im Rechteck), 11 rechts für den Menüpfeil, Bild + 4 davor *\/\n    NSFont *f = [self font] ? [self font] : [NSFont systemFontOfSize: [NSFont systemFontSize]];\n    CGFloat h = MIN(frame.size.height, ceil([f ascender] - [f descender]) - 1), w = [[_segments objectAtIndex: segment] width];\n    if (w <= 0) w = frame.size.width;\n    if ([self isMenuIndicatorShownForSegment: segment]) w -= 11;\n    NSImage *im = [self imageForSegment: segment];\n    CGFloat lead = im ? [im size].width + 4 : 0;\n    CGFloat t = ceil([[self labelForSegment: segment] sizeWithAttributes: [NSDictionary dictionaryWithObject: f forKey: NSFontAttributeName]].width - .001) + 8;\n    if (t > w - lead) t = MAX(0, w - lead);\n    return NSMakeRect(frame.origin.x + lead + floor((w - lead - t) \/ 2 + .5), frame.origin.y + floor((frame.size.height - h) \/ 2), t, h);\n}\n\n- (NSSize) cellSize {/
# ClokeOS: _rectForSegment:inFrame: (privat bei Apple): Rechteck eines Segments im Zellrahmen, mit denselben Breiten wie drawWithFrame:.
# MAToolKit fragt respondsToSelector: und setzt damit die Menüpfeile; ohne die Methode lagen sie falsch und die Beschriftungen von
# Logic Pros „Bearbeiten / Funktionen / Darstellung“ bekamen negative Breiten.
s/^- \(void\) _wasDrawnWithFrame: \(NSRect\) cellFrame inView: \(NSView \*\) controlView \{$/- (NSRect) _rectForSegment: (NSInteger) segment inFrame: (NSRect) frame {\n    NSInteger count = [self segmentCount];\n    if ([_segmentComputedWidths count] != count)\n        [self _recomputeSegmentWidths];\n    if ([self _clkClassic])\n        frame = ClkClassicBody(frame, [[self controlView] isFlipped], ClkClassicInsets(CLS_SEGMENT, (int) [self controlSize], (int) [self segmentStyle]), ClkClassicHeight(CLS_SEGMENT, (int) [self controlSize], (int) [self segmentStyle]));\n    NSRect r = frame;\n    CGFloat sum = 0, extra = 0;\n    NSInteger automatic = 0;\n    for (NSInteger i = 0; i < count; i++) {\n        sum += [[_segmentComputedWidths objectAtIndex: i] doubleValue];\n        if ([[_segments objectAtIndex: i] width] <= 0)\n            automatic++;\n    }\n    if (frame.size.width > sum) {\n        if (automatic > 0)\n            extra = (frame.size.width - sum) \/ automatic;\n        else\n            r.origin.x += (frame.size.width - sum) \/ 2;\n    }\n    for (NSInteger i = 0; i < count; i++) {\n        r.size.width = [[_segmentComputedWidths objectAtIndex: i] doubleValue] + ([[_segments objectAtIndex: i] width] <= 0 ? extra : 0);\n        if (i == segment)\n            return r;\n        r.origin.x += r.size.width;\n    }\n    return NSZeroRect;\n}\n\n&/
# ClokeOS: Menüpfeile je Segment (setShowsMenuIndicator:forSegment: ab macOS 10.13, an der Zelle setMenuIndicatorShown:forSegment:).
# Automatisch breite Segmente bekommen wie bei Apple Platz für den Pfeil; sonst waren Logic Pros Menü-Segmente zu schmal für ihre Titel.
s/^(#import <AppKit\/NSSegmentedCell.h>)$/\1\n#import <objc\/runtime.h>\n#import "clkclassic.h"\n@interface NSSegmentedCell (ClkClassicWidth)\n- (CGFloat) _clkClassicWidthOfSegment: (NSInteger) i;\n- (BOOL) _clkClassic;\n@end\nstatic char clk_menu_shown;\n#define CLK_MENU_INDICATOR_WIDTH 16/
s/^@implementation NSSegmentedCell$/&\n\n- (void) setMenuIndicatorShown: (BOOL) shown forSegment: (NSInteger) segment {\n    NSMutableIndexSet *s = objc_getAssociatedObject(self, \&clk_menu_shown);\n    if (s == nil) {\n        s = [NSMutableIndexSet indexSet];\n        objc_setAssociatedObject(self, \&clk_menu_shown, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);\n    }\n    if (segment < 0)\n        return;\n    if (shown)\n        [s addIndex: segment];\n    else\n        [s removeIndex: segment];\n    [_segmentComputedWidths removeAllObjects];\n}\n\n- (BOOL) isMenuIndicatorShownForSegment: (NSInteger) segment {\n    return segment >= 0 \&\& [objc_getAssociatedObject(self, \&clk_menu_shown) containsIndex: segment];\n}\n/
s/^            w = \[cell cellSize\]\.width;$/            w = [self _clkNaturalWidthOfSegment: i];/
# ClokeOS: Zeichenablauf wie bei Apple (compat-Test segt): drawWithFrame: -> _drawBackgroundWithFrame:inView: (Rahmen, Trenner, Menüpfeile)
# -> drawInteriorWithFrame:inView: -> drawSegment: je Segment (nur Bild und Titel). Logic Pros MASegmentedCell bereitet im überschriebenen
# Hintergrund auch die eingefärbten Symbole vor; ohne den Aufruf fehlten Rahmen, blaue Markierung und Pfeile, Werkzeugsymbole waren schwarz.
# Lage: feste Breiten mittig im Rahmen, automatische Breiten teilen sich den freien Platz.
/^- \(void\) drawSegment: \(NSInteger\) idx$/,/^\}$/c\
- (void) drawSegment: (NSInteger) idx\
             inFrame: (NSRect) frame\
            withView: (NSView *) view\
{\
    NSButtonCell *cell = [self _cellForSegment: idx];\
\
    if ([self isMenuIndicatorShownForSegment: idx])\
        frame.size.width = MAX(0, frame.size.width - CLK_MENU_INDICATOR_WIDTH);\
    [cell setControlView: view];\
    [cell drawInteriorWithFrame: frame inView: view];\
}\
\
- (void) _drawMenuIndicatorForSegment: (NSInteger) idx withRect: (NSRect) r inView: (NSView *) view {\
    CGFloat x = NSMaxX(r) - CLK_MENU_INDICATOR_WIDTH + 3, y = NSMidY(r), d = [view isFlipped] ? 2 : -2;\
    NSBezierPath *p = [NSBezierPath bezierPath];\
\
    [p moveToPoint: NSMakePoint(x, y - d)];\
    [p lineToPoint: NSMakePoint(x + 4, y + d)];\
    [p lineToPoint: NSMakePoint(x + 8, y - d)];\
    [p setLineWidth: 1.5];\
    [([self isEnabled] ? [NSColor controlTextColor] : [NSColor disabledControlTextColor]) setStroke];\
    [p stroke];\
}\
\
- (void) _drawBackgroundWithFrame: (NSRect) frame inView: (NSView *) view {\
    for (NSInteger i = 0; i < [self segmentCount]; i++) {\
        NSRect r = [self _rectForSegment: i inFrame: frame];\
        NSButtonCell *cell = [self _cellForSegment: i];\
\
        [cell setControlView: view];\
        [cell drawBezelWithFrame: r inView: view];\
        if ([self isMenuIndicatorShownForSegment: i])\
            [self _drawMenuIndicatorForSegment: i withRect: r inView: view];\
    }\
}\
\
- (void) drawInteriorWithFrame: (NSRect) frame inView: (NSView *) view {\
    for (NSInteger i = 0; i < [self segmentCount]; i++) {\
        NSRect r = [self _rectForSegment: i inFrame: frame];\
\
        [NSGraphicsContext saveGraphicsState];\
        // Make sure that segment drawing is not allowed to spill out into other\
        // segments\
        [[NSBezierPath bezierPathWithRect: r] addClip];\
        [self drawSegment: i inFrame: r withView: view];\
        [NSGraphicsContext restoreGraphicsState];\
    }\
}
/^- \(void\) drawWithFrame: \(NSRect\) cellFrame inView: \(NSView \*\) controlView \{$/,/^\}$/c\
- (void) drawWithFrame: (NSRect) cellFrame inView: (NSView *) controlView {\
    _lastDrawRect = cellFrame;\
    [self _drawBackgroundWithFrame: cellFrame inView: controlView];\
    [self drawInteriorWithFrame: cellFrame inView: controlView];\
}
/^- \(NSInteger\) _segmentForPoint: \(NSPoint\) point \{$/,/^\}$/s/^        if \(NSPointInRect\(point, segmentFrame\)\) \{$/        segmentFrame = [self _rectForSegment: i inFrame: NSMakeRect(_lastDrawRect.origin.x, _lastDrawRect.origin.y, _lastDrawRect.size.width, MAX(_lastDrawRect.size.height, 1))];\
&/
s/^- \(void\) _recomputeSegmentWidths;$/&\
- (NSRect) _rectForSegment: (NSInteger) segment inFrame: (NSRect) frame;/
# ClokeOS: natürliche Segmentbreite und Zellhöhe wie bei Apple (Test segw): Text + 24, Bild + 10, Bild und Text + 26, Menüpfeil + 14; kleine und
# Mini-Größe schmaler. Vorher maß cellSize Knopfzellen ohne Menüpfeil (Logic Pros Menüleiste Edit/Functions/View war zu eng).
/^- \(void\) _recomputeSegmentWidths \{$/i\
- (CGFloat) _clkNaturalWidthOfSegment: (NSInteger) idx {\
    if ([self _clkClassic])\
        return [self _clkClassicWidthOfSegment: idx];\
    static const struct { CGFloat text, both, menu; } pad[] = { { 24, 26, 14 }, { 20, 22, 11.5 }, { 16, 18, 11.5 } };\
    int k = [self controlSize] == NSSmallControlSize ? 1 : [self controlSize] == NSMiniControlSize ? 2 : 0;\
    NSSegmentItem *segment = [_segments objectAtIndex: idx];\
    NSImage *image = [segment image];\
    CGFloat w = image ? [image size].width : 0;\
    if ([[segment label] length]) {\
        NSFont *f = [self font] ? [self font] : [NSFont systemFontOfSize: [NSFont systemFontSize]];\
        w += ceil([[segment label] sizeWithAttributes: [NSDictionary dictionaryWithObject: f forKey: NSFontAttributeName]].width) +\
             (image ? pad[k].both : pad[k].text);\
    } else\
        w += k == 2 ? 8 : 10;\
    return [self isMenuIndicatorShownForSegment: idx] ? w + pad[k].menu : w;\
}\

/^            NSCell \*cell = \[self _cellForSegment: i\];$/d
/^    NSSize cellSize = NSMakeSize\(0\., 0\.\);$/,/^    return cellSize;$/{
/^        NSCell \*cell = \[self _cellForSegment: i\];$/d
/^        NSSize size = \[cell cellSize\];$/d
s/^        cellSize\.width \+= size\.width;$/        cellSize.width += [[_segments objectAtIndex: i] width] > 0 ? [[_segments objectAtIndex: i] width] : [self _clkNaturalWidthOfSegment: i];/
s/^        cellSize\.height = MAX\(size\.height, cellSize\.height\);$/        cellSize.height = [self controlSize] == NSSmallControlSize ? 20 : [self controlSize] == NSMiniControlSize ? 16 : 24;/
s/^    return cellSize;$/    if ([self _clkClassic] \&\& [self segmentCount]) {\
        NSEdgeInsets in = ClkClassicInsets(CLS_SEGMENT, (int) [self controlSize], (int) [self segmentStyle]);\
        cellSize.width += in.left + in.right + [self segmentCount] - 1;\
        cellSize.height = ClkClassicHeight(CLS_SEGMENT, (int) [self controlSize], (int) [self segmentStyle]) + in.top + in.bottom;\
    }\
    return cellSize;/
}
# ClokeOS: Verfolgung in appkit/tracking.m (gewählt wird unter dem Loslassen, gesperrte Segmente schicken keine Aktion)
/^- \(BOOL\) startTrackingAt: \(NSPoint\) startPoint inView: \(NSView \*\) controlView \{$/,/^\}$/d
/^- \(BOOL\) continueTracking: \(NSPoint\) lastPoint$/,/^\}$/d
/^- \(void\) stopTracking: \(NSPoint\) lastPoint$/,/^\}$/d
# ClokeOS: trackMouse: ebenso dort; nichts gewählt ist wie bei Apple -1
/^- \(BOOL\) trackMouse: \(NSEvent \*\) event$/,/^\}$/d
/^- \(NSInteger\) selectedSegment \{$/,/^\}$/s/^    return _selectedSegment;$/    return _selectedSegment == NSNotFound ? -1 : _selectedSegment;/
