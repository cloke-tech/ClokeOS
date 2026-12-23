# ClokeOS: NSDrawWhiteBezel (Rahmen von Textfeldern und "bezeled" Textzellen, auch Logic Pros Inspektor-Popups) füllte immer mit Weiß: im Dunkelmodus
# stand dann helle Schrift auf weißem Feld. textBackgroundColor ist hell Weiß wie bisher, dunkel das dunkle Feld (appearance.m).
/^void NSDrawWhiteBezel\(/,/^}/s/\[NSColor whiteColor\]/[NSColor textBackgroundColor]/
# ... und controlColor ist dunkel halbdurchsichtig: in abgerundeten (nicht deckenden) Fenstern schien in der Innenlinie das Fenster dahinter durch.
/^void NSDrawWhiteBezel\(/,/^}/s/\[NSColor controlColor\]/[NSColor windowBackgroundColor]/
# ClokeOS: NSRectFill & Co. ersetzen den Inhalt ("copy"). Auf dem Mac zeichnet jede Ansicht in ihre eigene, leere Ebene: eine halbdurchsichtige
# oder durchsichtige Farbe lässt dort die Ansicht darunter durchscheinen. Hier teilen sich alle Ansichten den Fensterpuffer, und "copy" stanzte
# Löcher ins Fenster (Logic Pros Bounce-Dialog: Tabellenkopf und Taktfelder zeigten das Fenster dahinter). In deckenden Fenstern daher
# darüberzeichnen; in durchsichtigen Fenstern und eigenen Bildern bleibt es beim Ersetzen.
/^void NSRectFillListWithColors\(/i\
static BOOL clkSharedBacking(void) {\
    NSView *v = [NSView focusView];\
    return [v isKindOfClass: [NSView class]] \&\& [[NSGraphicsContext currentContext] isDrawingToScreen] \&\& [[v window] isOpaque] \&\&\
           [[v window] cgContext] == NSCurrentGraphicsPort();\
}\
static CGBlendMode clkCopyMode(void) { return clkSharedBacking() ? kCGBlendModeNormal : kCGBlendModeCopy; }\

s/^    CGContextSetBlendMode\(context, kCGBlendModeCopy\);$/    CGContextSetBlendMode(context, clkCopyMode());/
/^void NSRectFillListUsingOperation\(/,/^\}$/s/^    CGContextRef context = NSCurrentGraphicsPort\(\);$/    if ((operation == NSCompositeCopy || operation == NSCompositeClear) \&\& clkSharedBacking()) {\
        if (operation == NSCompositeClear)\
            return;\
        operation = NSCompositeSourceOver;\
    }\
&/
/^#import <AppKit\/NSView.h>$/a\
#import <AppKit/NSWindow-Private.h>
