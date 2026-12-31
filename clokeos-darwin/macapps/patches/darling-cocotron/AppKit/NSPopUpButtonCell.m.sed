# ClokeOS: Cocotrons eigene Aufrufe von synchronizeTitleAndSelectedItem laufen über _clkSynchronize: die (überschreibbare) Methode einmal,
# verschachtelte Aufrufe direkt die Fassung von NSPopUpButtonCell. Logic Pros MAPopUpButtonCell ruft darin selectItem: auf, das wieder
# synchronisierte: endlose Rekursion bis zum Stapelüberlauf beim Öffnen eines Projekts.
s/^( *)\[self synchronizeTitleAndSelectedItem\];$/\1[self _clkSynchronize];/
s/^@end$/static int clk_sync_depth;\n- (void) _clkSynchronize {\n    if (clk_sync_depth > 0) {\n        ((void (*)(id, SEL)) [NSPopUpButtonCell instanceMethodForSelector: @selector(synchronizeTitleAndSelectedItem)])(self, @selector(synchronizeTitleAndSelectedItem));\n        return;\n    }\n    clk_sync_depth++;\n    [self synchronizeTitleAndSelectedItem];\n    clk_sync_depth--;\n}\n\n@end/
# ClokeOS: eigene Wert-Setzer wie bei Apple: setObjectValue: wählt den Eintrag [Wert intValue]; setIntValue:/setIntegerValue:/setFloatValue:/
# setDoubleValue: wählen den Eintrag direkt, ohne über setObjectValue: zu gehen (auf dem Mac nachgeprüft), setStringValue: tut nichts.
# Sonst liefen NSCells Setzer über setObjectValue:, und Logic Pros MyPopUpButtonCell (setObjectValue: ruft setDoubleValue:) rekursierte
# bis zum Stapelüberlauf.
s/static int clk_sync_depth;/- (void) setObjectValue: (id) value {\n    if ([value respondsToSelector: @selector(intValue)])\n        [self selectItemAtIndex: [value intValue]];\n}\n- (void) setIntValue: (int) value {\n    [self selectItemAtIndex: value];\n}\n- (void) setIntegerValue: (NSInteger) value {\n    [self selectItemAtIndex: value];\n}\n- (void) setFloatValue: (float) value {\n    [self selectItemAtIndex: (NSInteger) value];\n}\n- (void) setDoubleValue: (double) value {\n    [self selectItemAtIndex: (NSInteger) value];\n}\n- (void) setStringValue: (NSString *) value {\n}\nstatic int clk_sync_depth;/
# … ein Index außerhalb der Einträge wählt nichts aus (statt einer NSRangeException aus itemAtIndex:)
s/^    NSMenuItem \*item = \(index < 0\) \? nil : \[self itemAtIndex: index\];$/    NSMenuItem *item = (index < 0 || index >= [self numberOfItems]) ? nil : [self itemAtIndex: index];/
# ClokeOS: CLOKE_BUTTON_TRACE meldet setTitle: von Aufklapp-Zellen (Titel, abwärts klappend, Einträge vorher/nachher, gewählter Titel)
/^- \(void\) setTitle: \(NSString \*\) title \{$/,/^\}$/s/^\}$/    {\
        static int clk_t = -1, clk_n;\
        if (clk_t < 0) clk_t = getenv("CLOKE_BUTTON_TRACE") != NULL;\
        if (clk_t \&\& clk_n++ < 400)\
            NSLog(@"[clokeos-popup] %s setTitle:%@ pullsDown=%d items=%ld sel=%ld title=%@ idx=%ld,%ld menu=%p,%p erstes=%@", object_getClassName(self), title, (int) _pullsDown, (long) [_menu numberOfItems], (long) _selectedIndex, [self title], (long) [_menu indexOfItemWithTitle: title], (long) [self indexOfItemWithTitle: title], _menu, [self menu], [_menu numberOfItems] ? [[_menu itemAtIndex: 0] title] : nil);\
    }\
}/
# ClokeOS: altersStateOfSelectedItem (Standard YES) wie bei Apple: selectItem: schaltet den bisher gewählten Eintrag aus und den neuen
# ein. Logic Pros MAPopUpButtonCell sucht in synchronizeTitleAndSelectedItem den eingeschalteten Eintrag und wählte ohne ihn keinen
# (die Aufklappmenüs im Inspektor blieben leer).
/^- \(void\) selectItem: \(NSMenuItem \*\) item \{$/,/^\}$/s/^    if \(selectedIndex != _selectedIndex\) \{$/    if ([self altersStateOfSelectedItem]) {\
        NSArray *clk_items = [_menu itemArray];\
        if (_selectedIndex >= 0 \&\& _selectedIndex < (NSInteger) [clk_items count] \&\& _selectedIndex != selectedIndex)\
            [[clk_items objectAtIndex: _selectedIndex] setState: NSOffState];\
        if (item != nil \&\& selectedIndex >= 0)\
            [item setState: NSOnState];\
    }\
    if (selectedIndex != _selectedIndex) {/
s/static int clk_sync_depth;/static char clk_alters_key;\
- (BOOL) altersStateOfSelectedItem {\
    NSNumber *v = objc_getAssociatedObject(self, \&clk_alters_key);\
    return v ? [v boolValue] : YES;\
}\
- (void) setAltersStateOfSelectedItem: (BOOL) flag {\
    objc_setAssociatedObject(self, \&clk_alters_key, [NSNumber numberWithBool: flag], OBJC_ASSOCIATION_RETAIN_NONATOMIC);\
}\
static int clk_sync_depth;/
s/^#import <AppKit\/NSPopUpButtonCell.h>$/#import <AppKit\/NSPopUpButtonCell.h>\
#import <objc\/runtime.h>\
#import <objc\/message.h>\
#import "clkclassic.h"\
BOOL ClkClassicPopUp(NSPopUpButtonCell *c);\
NSSize ClkClassicPopUpSize(NSPopUpButtonCell *c);/
# ClokeOS: Zeichnen in Schritten wie bei Apple (drawBorderAndBackgroundWithFrame:, drawImageWithFrame:, drawTitleWithFrame:) und Maße vom Mac
/^- \(NSRect\) titleRectForBounds: \(NSRect\) rect \{$/,/^\}$/d
s/static int clk_sync_depth;/\/* Maße wie auf dem Mac (compat-Test popt): links 3 (mit Rahmen) oder 8, Bild + 4, rechts Platz für die Pfeile, Text senkrecht mittig *\/\
- (BOOL) _clkMenuItemLayout {\
    \/* eigene Zellen mit eigener Titellage (Logic Pros MAPopUpButtonCell) rechnen vom schmalen Rand aus *\/\
    return ![self isBordered] || [self bezelStyle] == 0 ||\
           [self methodForSelector: @selector(titleRectForBounds:)] != [NSPopUpButtonCell instanceMethodForSelector: @selector(titleRectForBounds:)];\
}\
- (CGFloat) _clkRightInset {\
    BOOL b = [self isBordered];\
    if (_arrowPosition == NSPopUpNoArrow || (_arrowPosition == NSPopUpArrowAtCenter \&\& [self bezelStyle] == 0))\
        return 3;\
    switch ([self controlSize]) {\
    case NSSmallControlSize: return b ? 13 : 14;\
    case NSMiniControlSize: return b ? 3 : 13;\
    default: return b ? 16 : 17;\
    }\
}\
- (NSRect) imageRectForBounds: (NSRect) rect {\
    NSRect r = [super imageRectForBounds: rect];\
    CGFloat left = [self isBordered] ? 3 : 8;\
    if (![self _clkMenuItemLayout])\
        left = [self controlSize] == NSSmallControlSize ? 10 : [self controlSize] == NSMiniControlSize ? 8 : 12;\
    if (r.size.width <= 0 || r.size.height <= 0)\
        return NSMakeRect(rect.origin.x + 3, 0, 0, 0);\
    r.origin.x = rect.origin.x + left;\
    if ([self imagePosition] == NSImageOnly)\
        r.origin.x += (rect.size.width - left - [self _clkRightInset] - r.size.width) \/ 2;\
    r.origin.y = rect.origin.y + (rect.size.height - r.size.height) \/ 2;\
    return r;\
}\
- (NSRect) titleRectForBounds: (NSRect) rect {\
    if (![self _clkMenuItemLayout]) {\
        \/* mit Rahmen: am Mac gemessen (Test ptr) *\/\
        NSControlSize cs = [self controlSize];\
        CGFloat left = cs == NSSmallControlSize ? 10 : cs == NSMiniControlSize ? 8 : 12;\
        if (ClkClassicPopUp(self)) {\
            rect = ClkClassicBody(rect, [[self controlView] isFlipped], ClkClassicInsets(CLS_POPUP, (int) cs, 0), ClkClassicHeight(CLS_POPUP, (int) cs, 0));\
            left = cs == NSSmallControlSize ? 6 : cs == NSMiniControlSize ? 5 : 8;\
            if (cs != NSSmallControlSize \&\& cs != NSMiniControlSize)\
                rect.size.height -= 2;\
        }\
        CGFloat right = _arrowPosition == NSPopUpNoArrow ? left : 3 * left;\
        NSSize t = [[self attributedTitle] size], i = [super imageRectForBounds: rect].size;\
        if (i.width > 0 \&\& i.height > 0)\
            left += i.width + 4;\
        CGFloat h = ceil(t.height), w = MAX(0, rect.size.width - left - right);\
        if ([self alignment] == NSNaturalTextAlignment || [self alignment] == NSLeftTextAlignment)\
            w = MIN(w, ceil(t.width));\
        rect = NSMakeRect(rect.origin.x + left, rect.origin.y + floor((rect.size.height - h) \/ 2), w, h);\
        return rect;\
    }\
    if ([self imagePosition] == NSImageOnly)\
        return NSZeroRect;\
    CGFloat left = [self isBordered] ? 3 : 8;\
    NSSize i = [super imageRectForBounds: rect].size;\
    if (i.width > 0 \&\& i.height > 0)\
        left += i.width + 4;\
    CGFloat h = ceil([[self attributedTitle] size].height);\
    return NSMakeRect(rect.origin.x + left, rect.origin.y + (rect.size.height - h) \/ 2,\
                      MAX(0, rect.size.width - left - [self _clkRightInset]), h);\
}\
\/* Zeichenfolge wie bei Apple: Rahmen, Bild und Titel über eigene, überschreibbare Methoden. Logic Pros MAPopUpButtonCell ersetzt alle drei\
 * (im Inspektor kein Rahmen, eigene Pfeile und Farben). *\/\
- (void) drawBorderAndBackgroundWithFrame: (NSRect) frame inView: (NSView *) view {\
    [self drawBezelWithFrame: frame inView: view];\
}\
- (void) drawImageWithFrame: (NSRect) frame inView: (NSView *) view {\
    NSImage *image = [self imageForHighlight];\
    NSRect r = [self imageRectForBounds: frame];\
    if (image != nil \&\& r.size.width > 0 \&\& r.size.height > 0)\
        [self drawImage: image withFrame: r inView: view];\
}\
- (void) drawTitleWithFrame: (NSRect) frame inView: (NSView *) view {\
    NSRect r = [self titleRectForBounds: frame];\
    if (r.size.width > 0 \&\& (![self isBordered] || ![self _clkMenuItemLayout]))\
        r.size.width += 6; \/* der Titel darf bis an die Pfeile reichen, sonst Auslassungspunkte bei genau passender Breite *\/\
    if (r.size.width > 0 \&\& r.size.height > 0)\
        [self drawTitle: [self titleForHighlight] withFrame: r inView: view];\
}\
- (void) drawInteriorWithFrame: (NSRect) frame inView: (NSView *) view {\
    if ([self isTransparent])\
        return;\
    [self drawImageWithFrame: frame inView: view];\
    [self drawTitleWithFrame: frame inView: view];\
}\
- (void) drawWithFrame: (NSRect) frame inView: (NSView *) view {\
    _controlView = view;\
    if ([self isTransparent])\
        return;\
    [self drawBorderAndBackgroundWithFrame: frame inView: view];\
    [self drawInteriorWithFrame: frame inView: view];\
}\
static int clk_sync_depth;/

# ClokeOS: Startwerte wie am Mac (Test pod): abgerundeter Rahmen, 13 Punkt, natürliche Ausrichtung, Auslassungspunkte am Ende
/^- initTextCell: \(NSString \*\) string pullsDown: \(BOOL\) pullDown \{$/,/^\}$/s/^    self = \[super initTextCell: string\];$/&\
    [self _clkDefaults];/
/^- init \{$/,/^\}$/s/^    self = \[super init\];$/&\
    [self _clkDefaults];/
/^- init \{$/i\
- (void) _clkDefaults {\
    [self setBezelStyle: NSRoundedBezelStyle];\
    [self setFont: [NSFont systemFontOfSize: 13]];\
    [self setAlignment: NSNaturalTextAlignment];\
    [self setLineBreakMode: NSLineBreakByTruncatingTail];\
}\

s/^    _arrowPosition = NSPopUpArrowAtCenter;$/    _arrowPosition = NSPopUpArrowAtBottom;/
/^- initTextCell: \(NSString \*\) string pullsDown: \(BOOL\) pullDown \{$/,/^\}$/s/^    \[_menu addItemWithTitle: string action/    if ([string length])\
        [_menu addItemWithTitle: string action/
# ClokeOS: Programme mit alten Maßen (appkit/classic.m)
/^- \(NSSize\) cellSize \{$/,/^\}$/s/^    NSSize result = \[super cellSize\];$/    if (ClkClassicPopUp(self))\
        return ClkClassicPopUpSize(self);\
    if ([self isBordered] \&\& _bezelStyle == NSRoundedBezelStyle \&\& [[self controlView] isMemberOfClass: [NSPopUpButton class]])\
        return ((NSSize (*)(id, SEL)) objc_msgSend)([self controlView], @selector(intrinsicContentSize));\
&/
