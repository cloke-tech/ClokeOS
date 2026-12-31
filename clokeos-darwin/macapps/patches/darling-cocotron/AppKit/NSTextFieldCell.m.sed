# ClokeOS: auf hervorgehobenem Grund (backgroundStyle Emphasized, z. B. gewählte Zeile einer ansichtsbasierten Tabelle) zeichnet die Zelle
# Systemfarben für Schrift (controlTextColor, labelColor, textColor …) wie AppKit in alternateSelectedControlTextColor; eigene Farben
# bleiben (macapps/appkit/tableviews.m, ClkCellTextColor). Ohne eigene Farbe gilt wie bei Apple controlTextColor, vorher Schwarz (dunkel unlesbar).
s/^@implementation NSTextFieldCell$/NSColor *ClkCellTextColor(NSCell *cell, NSColor *color);\n\n&/
/^- \(NSAttributedString \*\) attributedStringValue \{$/,/^\}$/s/^            if \(_textColor != nil\)$/            if (ClkCellTextColor(self, _textColor ?: [NSColor controlTextColor]) != nil)/
/^- \(NSAttributedString \*\) attributedStringValue \{$/,/^\}$/s/^                \[attributes setObject: _textColor$/                [attributes setObject: ClkCellTextColor(self, _textColor ?: [NSColor controlTextColor])/
# ClokeOS: Rechtecke wie auf dem Mac gemessen (macOS 27): ohne Rahmen ist die Textfläche das ganze Feld, mit Rahmen 4 Punkte Rand seitlich und
# je nach Höhe 2 bis 4 oben/unten; die Schrift beginnt darin 2 Punkte weiter rechts. Gezeichnet und bearbeitet wird in drawingRectForBounds:,
# nicht in titleRectForBounds: – darüber zentrieren Programme ihre Texte (Logic Pros MATextFieldCell; die Beschriftungen im Inspektor saßen zu hoch).
/^- \(NSRect\) _valueRectForBounds: \(NSRect\) rect \{$/,/^\}$/c\
- (NSRect) _valueRectForBounds: (NSRect) rect {\
    if ([self isBezeled]) {\
        CGFloat pad = (rect.size.height - 16) / 2;\
        pad = pad < 2 ? 2 : pad > 4 ? 4 : pad;\
        rect = NSInsetRect(rect, 4, pad);\
    }\
    return rect;\
}\
\
- (NSRect) _clkTextRectForBounds: (NSRect) rect {\
    /* Such- und Kombinationsfeld halten im titleRect Platz für ihre Knöpfe frei */\
    BOOL title = [self isKindOfClass: NSClassFromString(@"NSSearchFieldCell")] || [self isKindOfClass: NSClassFromString(@"NSComboBoxCell")];\
    NSRect r = NSInsetRect(title ? [self titleRectForBounds: rect] : [self drawingRectForBounds: rect], 2, 0);\
    /* private Eigenschaft _verticallyCentered (macapps/appkit/modern.m): Text senkrecht mittig */\
    if ([self respondsToSelector: @selector(_isVerticallyCentered)] \&\& ((BOOL (*)(id, SEL)) objc_msgSend)(self, @selector(_isVerticallyCentered))) {\
        CGFloat h = ceil([[self attributedStringValue] size].height);\
        if (h > 0 \&\& h < r.size.height) {\
            r.origin.y += floor((r.size.height - h) / 2);\
            r.size.height = h;\
        }\
    }\
    return r;\
}
s/^    frame = \[self titleRectForBounds: frame\];$/    frame = [self _clkTextRectForBounds: frame];/
s/^    NSRect titleRect = \[self titleRectForBounds: frame\];$/    NSRect titleRect = [self _clkTextRectForBounds: frame];/
# ... und der Hintergrund richtet sich nach dem Rahmen, nicht nach der Textfläche
/^- \(void\) drawWithFrame: \(NSRect\) frame inView: \(NSView \*\) control \{$/,/^\}$/{
s/^    NSRect backRect = \[self drawingRectForBounds: frame\];$/    NSRect backRect = frame;/
s/^            backRect = NSInsetRect\(backRect, -1, -1\);$/            backRect = NSInsetRect(frame, [self isBezeled] ? 2 : 1, [self isBezeled] ? 2 : 1);/
}
/^- copyWithZone: \(NSZone \*\) zone \{$/,/^\}$/s/^    return cell;$/    if ([self respondsToSelector: @selector(_isVerticallyCentered)] \&\& ((BOOL (*)(id, SEL)) objc_msgSend)(self, @selector(_isVerticallyCentered)))\
        ((void (*)(id, SEL, BOOL)) objc_msgSend)(cell, @selector(_setVerticallyCentered:), YES);\
    return cell;/
s/^#import <AppKit\/NSTextFieldCell.h>$/&\
#import <objc\/message.h>\
#include <math.h>/
# ClokeOS: Textattribute über das bei Apple private -_textAttributes, das Programme überschreiben (macapps/appkit/modern.m)
s/^#import <AppKit\/NSParagraphStyle.h>$/&\
NSDictionary *ClkCellAttributes(NSCell *cell, NSDictionary *own);\
CGFloat ClkCellTextHeight(NSCell *cell, CGFloat h);\
NSColor *ClkFieldTextColor(NSCell *cell, NSColor *color);\
void ClkDrawRoundBezel(NSRect f);/
/^- \(NSAttributedString \*\) attributedStringValue \{$/,/^\}$/s/setObject: \[NSColor disabledControlTextColor\]/setObject: ClkFieldTextColor(self, _textColor)/
/^- \(NSSize\) cellSize \{$/,/^\}$/s/^    NSSize size = \[\[self attributedStringValue\] size\];$/&\
    size.height = ClkCellTextHeight(self, size.height);/
/^- \(NSAttributedString \*\) attributedStringValue \{$/,/^\}$/s/attributes: attributes\]/attributes: ClkCellAttributes(self, attributes)]/
# ClokeOS: ohne eigene Farbe meldet Apple controlTextColor, nicht nil
/^- \(NSColor \*\) textColor \{$/,/^\}$/s/return _textColor;/return _textColor ?: [NSColor controlTextColor];/
# ClokeOS: Inter reicht bei großen Schriften einen Punkt tiefer als Apples Systemschrift; in Feldern, die genau für Apples Zeilenhöhe
# bemessen sind (30 pt für 26 pt Schrift, "Logic Pro" im Startbild), sonst unten gekappt: einen Punkt höher zeichnen
s/^    \[drawValue _clipAndDrawInRect: titleRect$/    if ([control isFlipped] \&\& [[self font] pointSize] >= 20 \&\& [drawValue length] > 0) {\
        CGFloat over = [drawValue size].height - titleRect.size.height;\
        if (over > 0 \&\& over <= 1.5) titleRect.origin.y -= 1, titleRect.size.height += 1;\
    }\
&/
# ClokeOS: runder Rahmen (Suchfelder) nach hell/dunkel statt fest weiß: appkit/searchfield.m
/^        case NSTextFieldRoundedBezel:;$/,/^            break;$/c\
        case NSTextFieldRoundedBezel:\
            ClkDrawRoundBezel(frame);\
            break;
# ClokeOS: neue Zellen haben wie bei Apple den Grund textBackgroundColor (gezeichnet wird er erst mit drawsBackground)
s/^    \/\/ default for _isBezeled=NO;$/    if (!_backgroundColor) _backgroundColor = [[NSColor textBackgroundColor] retain];/
# ClokeOS: Felder mit Rahmen messen wie am Mac (Tests kpm, kpn): Text + 8 bzw. 12, Höhe je Größe und Alter des Programms
/^- \(NSSize\) cellSize \{$/,/^\}$/s/^        size\.height \+= 6;$/&\
        NSSize ClkFieldSize(NSTextFieldCell *c, NSSize text);\
        size = ClkFieldSize(self, size);/
