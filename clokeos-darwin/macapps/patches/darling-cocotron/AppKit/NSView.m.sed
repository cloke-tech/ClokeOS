# ClokeOS: Ebenen (Core Animation) zeichnet Cocotron über OpenGL, das es hier nicht gibt; ebenengestützte Ansichten blieben schwarz
# (Logic Pro). Ohne Ebenen zeichnet jede Ansicht wie gewohnt mit drawRect: ins Fenster. CLOKE_VIEW_LAYERS=1 schaltet sie wieder ein.
s|^    //NSViewLayersEnabled = \[defaults boolForKey: @"NSViewLayersEnabled"\];$|    NSViewLayersEnabled = getenv("CLOKE_VIEW_LAYERS") != NULL;|
# ClokeOS: trackingAreas liefert wie bei Apple eine Kopie. Programme entfernen beim Durchlaufen Bereiche (Logic Pros MAToolKit in
# updateTrackingAreas); mit dem inneren Array warf das "Illegal mutation while fast enumerating" und beendete Logic.
/^- \(NSArray \*\) trackingAreas \{$/,/^\}$/s/^    return _trackingAreas;$/    return [[_trackingAreas copy] autorelease];/
# ClokeOS: gemeinsamer Vorfahr zweier Ansichten (war nicht umgesetzt; Logic Pro rechnet damit Koordinaten zwischen Spurkopf und Spur um)
/^- \(NSView \*\) ancestorSharedWithView: \(NSView \*\) view \{$/,/^\}$/c\
- (NSView *) ancestorSharedWithView: (NSView *) view {\
    for (NSView *a = self; a != nil; a = [a superview])\
        if (view == a || [view isDescendantOf: a])\
            return a;\
    return nil;\
}
# … nebenläufiges Zeichnen gibt es nicht; Abfrage und Setzen ohne Meldung
/^- \(BOOL\) canDrawConcurrently \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$//
/^- \(void\) setCanDrawConcurrently: \(BOOL\) canDraw \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$//
# ClokeOS: Ebenen ohne OpenGL (macapps/appkit/softlayers.m). Bei ausgeschalteter Ebenen-Darstellung hat eine Ansicht mit wantsLayer
# trotzdem eine Ebene (wie bei Apple; vorher nil, und alles, was ein Programm an layer setzte, ging verloren), ebenso eine mit setLayer:
# gesetzte. Gezeichnet wird weiter ins Fenster (nicht in ein eigenes Bitmap wie Cocotrons OpenGL-Weg); die Ebene malt softlayers.m dazu.
s|^#import <QuartzCore/CATransaction.h>$|#import <QuartzCore/CATransaction.h>\n#import <objc/message.h>|
/^- \(CALayer \*\) layer \{$/,/^\}$/s/^    return _layer;$/    if (_layer == nil \&\& _wantsLayer \&\& !NSViewLayersEnabled) {\n        _layer = [[self makeBackingLayer] retain];\n        [_layer setDelegate: self];\n        configureLayerGeometry(self);\n    }\n    return _layer;/
/^- \(void\) setLayer: \(CALayer \*\) value \{$/,/^\}$/s/^        return;$/    {\n        if (value != _layer) {\n            [_layer release];\n            _layer = [value retain];\n            [self setNeedsDisplay: YES];\n        }\n        return;\n    }/
s/^        \} else if \(_layer != nil\) \{$/        } else if (_layer != nil \&\& NSViewLayersEnabled) {/
s/^    if \(viewBeingPrinted == nil \&\& _layer != nil\) \{$/    if (viewBeingPrinted == nil \&\& _layer != nil \&\& NSViewLayersEnabled) {/
s/^            \[self drawRect: rect\];$/            if (!NSViewLayersEnabled \&\& (_layer != nil || _wantsLayer) \&\& [self respondsToSelector: @selector(_clkDrawLayerBackedRect:)])\n                ((void (*)(id, SEL, NSRect)) objc_msgSend)(self, @selector(_clkDrawLayerBackedRect:), rect);\n            else\n                [self drawRect: rect];/
# ClokeOS: setFrame: geht wie bei Apple immer über die überschreibbaren setFrameOrigin: und setFrameSize: (auf dem Mac nachgemessen,
# compat-Test frmt); Cocotron rief umgekehrt setFrame:. Logic Pros Kachelansichten (MAKitTileBackgroundView) legen ihren Inhalt in
# setFrameSize: aus und blieben deshalb schmal. Unteransichten nur bei geänderter Größe anpassen; bei Lage und Größe zugleich eine Nachricht.
s/^- \(void\) setFrame: \(NSRect\) frame \{$/static NSView *clk_frame_quiet;\
- (void) setFrame: (NSRect) frame {\
    NSView *old = clk_frame_quiet;\
    if (!NSEqualSizes(_frame.size, frame.size))\
        clk_frame_quiet = self;\
    [self setFrameOrigin: frame.origin];\
    clk_frame_quiet = old;\
    [self setFrameSize: frame.size];\
}\
\
- (void) _clkSetFrame: (NSRect) frame {/
/- \(void\) _clkSetFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^    _frame = frame;$/    BOOL clk_resized = !NSEqualSizes(_frame.size, frame.size);\
    _frame = frame;/
s/^    if \(_autoresizesSubviews\) \{$/    if (_autoresizesSubviews \&\& clk_resized) {/
s/^    if \(_postsNotificationOnFrameChange\)$/    if (_postsNotificationOnFrameChange \&\& clk_frame_quiet != self)/
}
/^- \(void\) setFrameSize: /,/^\}$/s/\[self setFrame: frame\]/[self _clkSetFrame: frame]/
/^- \(void\) setFrameOrigin: /,/^\}$/{
s/\[self setFrame: frame\]/[self _clkSetFrame: frame]/
s/NSRect frame = \[self frame\];/NSRect frame = _frame;/
}
# ClokeOS: Zeichnen in ein Bitmap oder einen fremden Kontext steht in macapps/appkit/viewcache.m (hier nur NSUnimplementedMethod)
/^- \(NSBitmapImageRep \*\) bitmapImageRepForCachingDisplayInRect: /,/^\}$/d
/^- \(void\) cacheDisplayInRect: /,/^\}$/d
/^- \(void\) displayRectIgnoringOpacity: \(NSRect\) rect$/,/^\}$/d
# ClokeOS: beim Zeichnen gilt das Erscheinungsbild (hell/dunkel) der Ansicht; macapps/appkit/appearance.m
s/^@implementation NSView$/id ClkAppearancePush(NSView *v);\
void ClkAppearancePop(id old);\
CGFloat ClkViewAlpha(NSView *v);\
void ClkViewSetAlpha(NSView *v, CGFloat a);\
NSView *ClkViewBehindAlpha(NSView *v);\
BOOL ClkViewDrawAlpha(NSView *v, NSRect rect);\
&/
/^- \(void\) displayRectIgnoringOpacity: \(NSRect\) rect \{$/,/^\}$/{
s/^        \[self lockFocus\];$/&\
        id clkLook = ClkAppearancePush(self);/
s/^        \[self unlockFocus\];$/        ClkAppearancePop(clkLook);\
&/
}
# Ansichten ohne Breite oder Höhe: 0/0 machte jede Koordinate zu NaN (compat-Test flo)
s/^(            CGAffineTransformMakeScale\()NSWidth\(frame\) \/ NSWidth\(bounds\),$/\1NSWidth(bounds) != 0 ? NSWidth(frame) \/ NSWidth(bounds) : 1,/
s/^( +)NSHeight\(frame\) \/ NSHeight\(bounds\)\);$/\1NSHeight(bounds) != 0 ? NSHeight(frame) \/ NSHeight(bounds) : 1);/
# ClokeOS: für NSClipView.m.sed
s/^static CGAffineTransform concatViewTransform\(CGAffineTransform result,$/void ClkInvalidateTransform(NSView *v) { invalidateTransform(v); }\
\
&/
# ClokeOS: alphaValue (macapps/appkit/viewalpha.m); animator setzt ohne Übergang
/^- \(CGFloat\) alphaValue \{$/,/^\}$/{
/NSUnimplementedMethod/d
s/return 0\.;/return ClkViewAlpha(self);/
}
/^- \(void\) setAlphaValue: \(CGFloat\) alpha \{$/,/^\}$/s/NSUnimplementedMethod\(\);/ClkViewSetAlpha(self, alpha);/
/^- animator \{$/,/^\}$/{
/NSUnimplementedMethod/d
}
/^- \(NSView \*\) opaqueAncestor \{$/,/^\}$/s/^    if \(\[self isOpaque\]\)$/    NSView *clkBehind = ClkViewBehindAlpha(self);\
    if (clkBehind != nil)\
        return [clkBehind opaqueAncestor];\
&/
/^- \(void\) displayRectIgnoringOpacity: \(NSRect\) rect \{$/,/^\}$/s/^    BOOL shouldFlush = NO;$/    if (ClkViewDrawAlpha(self, rect))\
        return;\
\
&/
# ClokeOS: addTrackingRect:… reicht userData an die Mausereignisse weiter wie bei Apple; vorher kam NULL an und Logic Pros Musical Typing las
# beim Zeigen auf eine Taste daraus (Absturz).
/^- \(NSTrackingRectTag\) addTrackingRect: /,/^\}$/s/^                                        userData: NULL$/                                        userData: userData/

# ClokeOS: Maßstab einer Ansicht (am Mac gemessen, compat-Tests bsc und bsd): bleibt bei neuem Rahmen erhalten, setBoundsSize: und scaleUnitSquareToSize:
# rechnen den Ursprung mit um, und solange er nicht 1 ist, werden Unteransichten nicht automatisch angepasst. Logic Pros Plug-in-Fenster skalieren damit.
/^- \(BOOL\) isRotatedOrScaledFromBase \{$/,/^\}$/c\
extern id objc_getAssociatedObject(id, const void *);\
extern void objc_setAssociatedObject(id, const void *, id, uintptr_t);\
static char clk_scale_key;\
static void clk_note_scale(NSView *v, NSSize f, NSSize b) {\
    NSValue *s = nil;\
    if (f.width > 0 && f.height > 0 && b.width > 0 && b.height > 0 && !NSEqualSizes(f, b))\
        s = [NSValue valueWithSize: NSMakeSize(f.width / b.width, f.height / b.height)];\
    if (s || objc_getAssociatedObject(v, &clk_scale_key))\
        objc_setAssociatedObject(v, &clk_scale_key, s, 1);\
}\
- (BOOL) isRotatedOrScaledFromBase {\
    for (NSView *v = self; v; v = [v superview])\
        if (objc_getAssociatedObject(v, &clk_scale_key)) return YES;\
    return NO;\
}
s/^    if \(_bounds\.size\.width == 0 \|\| _bounds\.size\.height == 0\) \{$/    NSValue *clk_scale = objc_getAssociatedObject(self, \&clk_scale_key);\
    if (clk_scale) {\
        NSSize sc = [clk_scale sizeValue];\
        _bounds.size = NSMakeSize(frame.size.width \/ sc.width, frame.size.height \/ sc.height);\
    } else if (_bounds.size.width == 0 || _bounds.size.height == 0) {/
s/^    if \(_autoresizesSubviews && clk_resized\) \{$/    if (_autoresizesSubviews \&\& clk_resized \&\& clk_scale == nil) {/
/^- \(void\) setBounds: \(NSRect\) bounds \{$/,/^\}$/s/^        _bounds = bounds;$/&\
        clk_note_scale(self, _frame.size, bounds.size);/
/^- \(void\) setBoundsSize: \(NSSize\) size \{$/,/^\}$/s/^    bounds\.size = size;$/    if (bounds.size.width > 0 \&\& bounds.size.height > 0) {\
        bounds.origin.x *= size.width \/ bounds.size.width;\
        bounds.origin.y *= size.height \/ bounds.size.height;\
    }\
&/
/^- \(void\) scaleUnitSquareToSize: \(NSSize\) size \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$/    if (size.width == 0 || size.height == 0)\
        return;\
    NSSize b = [self bounds].size;\
    [self setBoundsSize: NSMakeSize(b.width \/ size.width, b.height \/ size.height)];/
# ClokeOS: acceptsFirstMouse: ist in NSView schlicht NO, ohne Meldung (die Bedienelemente: gaps2.m)
/^- \(BOOL\) acceptsFirstMouse: \(NSEvent \*\) event \{$/,/^\}$/s/^    NSUnimplementedMethod\(\);$//
