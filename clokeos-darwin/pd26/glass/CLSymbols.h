// CLSymbols.h - ClokeOS: einfarbige Symbole und farbige Kacheln für alle Programme, ein Satz für ein einheitliches Bild.
// Die Zeichen liegen als Pfade in cl_symbols.h (pd26/icons/symbols.py) und sind in jeder Größe scharf.
#import <AppKit/AppKit.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    CLSymbolLine,   // nur Striche
    CLSymbolDuo,    // Striche, geschlossene Formen zart gefüllt (Seitenleisten)
    CLSymbolFill,   // geschlossene Formen voll (kleine Statuszeichen)
} CLSymbolStyle;

BOOL CLHasSymbol(NSString *name);
// zeichnet das Zeichen mittig in r, richtig herum in gekippten und ungekippten Ansichten; weight in 24steln der Größe, 0 = 1,9
void CLDrawSymbol(NSString *name, NSRect r, NSColor *color, CLSymbolStyle style, CGFloat weight);
NSImage *CLSymbolImage(NSString *name, CGFloat size, NSColor *color, CLSymbolStyle style);
// Kachel wie in den Einstellungen: farbiges Glas mit weißem Zeichen; symbol nil: nur die Kachel
void CLDrawKeyboardMark(NSString *mark, NSRect r, NSColor *color);
void CLDrawTile(NSRect r, NSColor *color, NSString *symbol, unsigned state);
// die festen Kachelfarben: red orange yellow green mint teal blue indigo purple pink brown gray graphite
NSColor *CLTileColor(NSString *name);

#ifdef __cplusplus
}
#endif
