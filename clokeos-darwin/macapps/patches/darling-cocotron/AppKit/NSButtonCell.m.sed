# ClokeOS: Bildlage wie bei Apple (auf dem Mac nachgeprüft): setImage: mit Bild bei NSNoImage macht daraus NSImageOnly, setTitle: mit Text
# bei einer reinen Bildzelle ohne bisherigen Titel NSImageOverlaps. Cocotron ließ NSNoImage stehen; Knöpfe, die ein Programm im Code mit
# Bild baut (Logic Pros Transport- und Ansichtsknöpfe), zeigten so nur ihren Titel ("Play", "Stop") statt des Bildes.
/^- \(void\) setTitle: \(NSString \*\) title \{$/,/^\}$/c\
- (void) setImage: (NSImage *) image {\
    [super setImage: image];\
    if (image != nil && _imagePosition == NSNoImage)\
        _imagePosition = NSImageOnly;\
}\
\
- (void) setTitle: (NSString *) title {\
    if ([title length] > 0 && _imagePosition == NSImageOnly && [_titleOrAttributedTitle length] == 0 && [self image] != nil)\
        _imagePosition = NSImageOverlaps;\
    title = [title copy];\
    [_titleOrAttributedTitle release];\
    _titleOrAttributedTitle = title;\
}
# ClokeOS: CLOKE_BUTTON_TRACE=1 meldet für die ersten 60 Knöpfe mit Bild: Titel, Bild, Bildrechteck, Rahmen der Ansicht (Fehlersuche)
s/^        \[self drawImage: image withFrame: rect inView: controlView\];$/        {\n            static int clk_trace = -1, clk_n;\n            if (clk_trace < 0) clk_trace = getenv("CLOKE_BUTTON_TRACE") != NULL;\n            if (clk_trace \&\& clk_n++ < 60)\n                NSLog(@"[clokeos-button] %@ \\"%@\\" image=%@ %@ rect=%@ view=%@ flipped=%d", [self class], [self title], image ? NSStringFromSize([image size]) : @"nil", image, NSStringFromRect(rect), NSStringFromRect([controlView frame]), (int) [controlView isFlipped]);\n        }\n        [self drawImage: image withFrame: rect inView: controlView];/
# ClokeOS: Der "textured"-Zweig malt jeden Titel schwarz mit hellem Schatten und wirft dabei die Attribute weg. Nur noch für berandete Knöpfe
# mit einfachem Titel im hellen Erscheinungsbild; sonst gelten die Farben des Titels (Logic Pro: "Version 12.3" im Startfenster ist ein
# randloser Knopf mit grauem attributedTitle und stand schwarz auf dunklem Grund).
s/^        if \(isTextured && \[title length\]\) \{$/        if (isTextured \&\& [self isBordered] \&\& !clkButtonDark() \&\&\n            ![_titleOrAttributedTitle isKindOfClass: [NSAttributedString class]] \&\& [title length]) {/
/^#import <Foundation\/NSKeyedArchiver.h>$/a\
#import <objc/message.h>\
static BOOL clkButtonDark(void) {\
    Class c = NSClassFromString(@"NSAppearance");\
    SEL s = NSSelectorFromString(@"_clokeIsDark");\
    return [c respondsToSelector: s] && ((BOOL (*)(id, SEL)) objc_msgSend)(c, s);\
}
# ClokeOS: kein Einzug mehr für Druckknöpfe (Art MomentaryPushIn, die üblichste, auch aus Nibs): Der Körper ist wie auf dem Mac die Mitte des
# Rahmens (glass.m). Die alte Rechnung machte Knöpfe in Auto Layout flach, und „0 * 2 - 3“ lief über, weil NSControlSize vorzeichenlos ist:
# In höheren Rahmen lag der Knopf weit außerhalb seiner Ansicht, unsichtbar, aber anklickbar.
s/^    \} else if \(\(_bezelStyle == NSRoundedBezelStyle\) &&$/    } else if (0 \&\& (_bezelStyle == NSRoundedBezelStyle) \&\&/
# ClokeOS: Ankreuz- und Auswahlfelder: 14-pt-Kästchen (NSGraphicsStyle.m.sed) am Rand, Titel mit 6 pt Abstand wie bei macOS
s/^        imageOrigin.x = frame.origin.x \+ kImageMargin;$/        imageOrigin.x = frame.origin.x + (clkIsToggle(image) ? 0 : kImageMargin);/
/^    case NSImageLeft:$/,/^        break;$/{
s/^        titleRect.origin.x \+= imageSize.width \+ 4;$/        titleRect.origin.x += imageSize.width + (clkIsToggle(image) ? 6 : 4);/
s/^        titleRect.size.width -= imageSize.width \+ 4;$/        titleRect.size.width -= imageSize.width + (clkIsToggle(image) ? 6 : 4);/
}
/^static const CGFloat kImageMargin = 2.;$/a\
static BOOL clkIsToggle(NSImage *i) {\
    NSString *n = [i name];\
    return [n isEqualToString: @"NSSwitch"] || [n isEqualToString: @"NSHighlightedSwitch"] || [n isEqualToString: @"NSRadioButton"] ||\
           [n isEqualToString: @"NSHighlightedRadioButton"];\
}
# ClokeOS: Standardknopf (Eingabetaste) wie bei macOS in der Akzentfarbe mit weißem Titel; Cocotron kannte nur den per setDefaultButtonCell:
# gesetzten und malte ihm einen schwarzen Rand. Knöpfe aus Nibs und aus dem Code haben als Kennzeichen nur das Tastenkürzel.
/^static const CGFloat kImageMargin = 2.;$/a\
static BOOL clkIsDefault(NSButtonCell *c) {\
    return [c isBordered] \&\& [c isEnabled] \&\& [c bezelStyle] == NSRoundedBezelStyle \&\& [[c keyEquivalent] isEqualToString: @"\\r"] \&\&\
           ![c isKindOfClass: [NSPopUpButtonCell class]];\
}
/^- \(void\) drawBezelWithFrame: \(NSRect\) frame inView: \(NSView \*\) controlView \{$/,/^\}$/s/^    BOOL defaulted = \(\[\[controlView window\] defaultButtonCell\] == self\);$/    BOOL defaulted = clkIsDefault(self);/
/^- \(NSAttributedString \*\) attributedTitle \{$/,/^\}$/s/^            \[attributes setObject: \[NSColor controlTextColor\]$/            [attributes setObject: clkIsDefault(self) ? [NSColor whiteColor] : [NSColor controlTextColor]/
/^- \(NSAttributedString \*\) attributedTitle \{$/,/^\}$/s/clkIsDefault\(self\) \? /[[self controlView] respondsToSelector: @selector(hasDestructiveAction)] \&\& [(id) [self controlView] hasDestructiveAction] ? [NSColor systemRedColor] : &/
# ClokeOS: Aufklappknopf als Winkel wie seit macOS 11 (Test dist: 13 x 13, Strich 1.7, hell 0.75, dunkel 0.5) statt Cocotrons gefülltem Dreieck
s/^@implementation NSButtonCell$/static NSImage *clkDisclosure(BOOL open, BOOL pressed) {\
    static NSImage *cache[8];\
    BOOL dark = clkButtonDark();\
    int n = (open ? 1 : 0) + (pressed ? 2 : 0) + (dark ? 4 : 0);\
    if (cache[n] == nil) {\
        NSImage *img = [[NSImage alloc] initWithSize: NSMakeSize(13, 13)];\
        NSBezierPath *p = [NSBezierPath bezierPath];\
        [img lockFocus];\
        if (open) {\
            [p moveToPoint: NSMakePoint(2.5, 8.7)];\
            [p lineToPoint: NSMakePoint(6.5, 4.3)];\
            [p lineToPoint: NSMakePoint(10.5, 8.7)];\
        } else {\
            [p moveToPoint: NSMakePoint(4.3, 10.5)];\
            [p lineToPoint: NSMakePoint(8.7, 6.5)];\
            [p lineToPoint: NSMakePoint(4.3, 2.5)];\
        }\
        [p setLineWidth: 1.7];\
        [p setLineCapStyle: NSRoundLineCapStyle];\
        [p setLineJoinStyle: NSRoundLineJoinStyle];\
        [[NSColor colorWithDeviceWhite: (dark ? 0.5 : 0.75) + (pressed ? (dark ? 0.25 : -0.25) : 0) alpha: 1] setStroke];\
        [p stroke];\
        [img unlockFocus];\
        cache[n] = img;\
    }\
    return cache[n];\
}\
\
&/
s/^            return \[NSImage imageNamed: @"NSButtonCell_disclosure_highlighted"\];$/            return clkDisclosure([self state] != 0, YES);/
s/^            return \[NSImage imageNamed: @"NSButtonCell_disclosure_selected"\];$/            return clkDisclosure(YES, NO);/
s/^            return \[NSImage imageNamed: @"NSButtonCell_disclosure_normal"\];$/            return clkDisclosure(NO, NO);/
s/^#import <AppKit\/NSButtonImageSource\.h>$/#import <AppKit\/NSBezierPath.h>\
&/
# … er misst immer 13 x 13 und sitzt mittig im Rahmen
/^- \(NSSize\) cellSize \{$/,/^\}$/s/^    NSSize result = NSMakeSize\(0, 0\);$/&\
    if (_bezelStyle == NSDisclosureBezelStyle)\
        return NSMakeSize(13, 13);\
    if (ClkButtonSize(self, \&result))\
        return result;/
/^    case NSImageOnly:$/,/^        break;$/s/^        drawTitle = NO;$/&\
        if (_bezelStyle == NSDisclosureBezelStyle)\
            imageOrigin = NSMakePoint(floor(NSMidX(frame) - imageSize.width \/ 2), floor(NSMidY(frame) - imageSize.height \/ 2));/
# ClokeOS: Textattribute über das bei Apple private -_textAttributes, das Programme überschreiben (macapps/appkit/modern.m)
s/^#import <AppKit\/NSWindow.h>$/&\
@class NSCell, NSDictionary, NSButtonCell;\
BOOL ClkButtonSize(NSButtonCell *c, NSSize *out);\
NSDictionary *ClkCellAttributes(NSCell *cell, NSDictionary *own);/
/^- \(NSAttributedString \*\) attributed(Alternate)?Title \{$/,/^\}$/s/attributes: attributes\]/attributes: ClkCellAttributes(self, attributes)]/
# ClokeOS: Bit 3 des Rahmenstils ging durch die Rangfolge von >> und & verloren (Hilfeknopf 9 wurde 1, texturedRounded 11 wurde 3, roundRect 12 wurde 4);
# neuere Archive nennen den Stil zusätzlich als NSBezelStyle
s/(^|\n)    _bezelStyle = \(flags2 & 0x7\) \| \(flags2 & 0x20 >> 2\);/\1    _bezelStyle = (flags2 \& 0x7) | ((flags2 \& 0x20) >> 2);/
s/(^|\n)        \[self _applyButtonCellAppleFlags: flags flags2: flags2\];/&\
        if ([keyed containsValueForKey: @"NSBezelStyle"] \&\& [keyed decodeIntForKey: @"NSBezelStyle"] > 0)\
            _bezelStyle = [keyed decodeIntForKey: @"NSBezelStyle"];/
# ClokeOS: der Titel steht senkrecht mittig im Rechteck, so viele Zeilen wie hineinpassen, mindestens eine (am Mac gemessen, Test dtit)
s/^    \[title _clipAndDrawInRect: titleRect\];$/    NSUInteger clkLines = [[[title string] componentsSeparatedByString: @"\\n"] count];\
    CGFloat clkLine = ceil([title size].height \/ MAX(clkLines, 1)), clkFit = MAX(floor(titleRect.size.height \/ MAX(clkLine, 1)), 1);\
    CGFloat clkBlock = clkLine * MIN(clkLines, clkFit), clkOff = ceil((titleRect.size.height - clkBlock) \/ 2);\
    NSRect clkRect = titleRect;\
    clkRect.origin.y = [controlView isFlipped] ? NSMinY(titleRect) + clkOff : NSMaxY(titleRect) - clkOff - clkBlock;\
    clkRect.size.height = clkBlock;\
    [title _clipAndDrawInRect: clkRect];/
# ClokeOS: Bilder in Knöpfen wie am Mac gemessen (Test dim): gesperrt dunkelt ab (Vorgabe an); Vorlagenbilder sind ohne Rahmen halb deckend und gesperrt
# noch einmal halbiert, mit Rahmen in der Textfarbe und gesperrt bei einem Drittel
s/^    _imageDimsWhenDisabled = NO;$/    _imageDimsWhenDisabled = YES;/
/^- \(void\) drawImage: \(NSImage \*\) image$/,/^\}$/{
s/^    BOOL enabled = \[self isEnabled\] \? YES : !\[self imageDimsWhenDisabled\];$/    BOOL enabled = [self isEnabled] || (![self isBordered] \&\& ![self imageDimsWhenDisabled]);\
    extern id ClkContentTint(void);\
    if ([image isTemplate] \&\& [image respondsToSelector: @selector(_clkTintedWithColor:)]) {\
        CGFloat alpha = [self isBordered] ? (enabled ? 1 : .33) : (enabled ? .59 : .295);\
        image = [image performSelector: @selector(_clkTintedWithColor:) withObject: [[NSColor controlTextColor] colorWithAlphaComponent: alpha * [[[NSColor controlTextColor] colorUsingColorSpaceName: NSDeviceRGBColorSpace] alphaComponent]]];\
        [image setTemplate: NO];\
        enabled = enabled || ClkContentTint() == nil;   \/* contentTintColor: gesperrt halb deckend *\/\
    }/
}
# ClokeOS: die alte Näherung heißt jetzt anders, davor fragt appkit/glass.m nach den Maßen des Programms (appkit/classic.m)
s/^- \(NSRect\) getControlSizeAdjustment: \(BOOL\) flipped \{$/- (NSRect) _clkOldAdjustment: (BOOL) flipped {/
s/(^|\n)@implementation NSButtonCell/\1@interface NSButtonCell (ClkAdjustment)\
- (NSRect) getControlSizeAdjustment: (BOOL) flipped;\
@end\
@implementation NSButtonCell/
# ClokeOS: NSControlSize ist in heutigen SDKs vorzeichenlos: _controlSize * 2 - 3 lief über, und jeder runde Knopf über 25 Punkt Höhe, dessen
# Rahmen diese Näherung nutzt, wurde bei y = 2147483648 gezeichnet, also gar nicht. Oben sind es 3 Punkte wie in der nicht gespiegelten Ansicht.
s/^                    flipped \? _controlSize \* 2 - 3 : 7 - _controlSize \* 2;$/                    flipped ? 3 : 7 - (int) _controlSize * 2;/
