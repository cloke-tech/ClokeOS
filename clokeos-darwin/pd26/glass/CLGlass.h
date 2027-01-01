// CLGlass.h - ClokeOS: Knöpfe, Felder und Flächen aus Liquid Glass für die selbst gezeichneten Programme
// (Anmeldung, Einrichtung, Installer, Einstellungen, Dock, Leiste, App Store). Rechnung: cloke_glass.h.
//
// Programme, die ihren Hintergrund selbst malen (Anmeldung), geben ihn als CLBackdrop mit: dann bricht das Glas
// wirklich das Bild. Ohne CLBackdrop liegt das Glas auf der Fläche eines Fensters und lässt sie durchscheinen.
#import <AppKit/AppKit.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    CLGlassRegular,    // mattes Glas, für fast alles
    CLGlassClear,      // klares Glas, nur über Bildern
    CLGlassProminent,  // getönt, für die eine Hauptaktion
    CLGlassField,      // vertieft, für Eingabefelder
} CLGlassStyle;

enum {
    CLHover = 1, CLPressed = 2, CLFocused = 4, CLDisabled = 8,
    CLDark = 16,       // dunkles Erscheinungsbild
    CLFlat = 32,       // ohne Schatten, in einer Leiste oder auf anderem Glas
};

// Hintergrund eines Fensters in Bildpunkten, füllend zugeschnitten
@interface CLBackdrop : NSObject {
@public
    unsigned char *_px;
    int _w, _h;
    CGFloat _scale;
    NSBitmapImageRep *_rep;
    NSImage *_image;
    unsigned _serial;
}
// shade: Farbe über dem ganzen Bild oder nil; top/bottom: Abdunklung an den Rändern, 0 bis 1
+ (CLBackdrop *)backdropWithImage:(NSImage *)image size:(NSSize)size base:(NSColor *)base shade:(NSColor *)shade
                              top:(CGFloat)top bottom:(CGFloat)bottom;
- (void)drawRect:(NSRect)dirty;   // der Ausschnitt an seiner Stelle, in einer gekippten Ansicht
@end

NSColor *CLAccent(void);                // Akzentfarbe des Benutzers, ohne Wahl das Lila von ClokeOS
void CLSetAccent(NSColor *accent);
NSFont *CLFont(CGFloat size, int weight); // 400, 500, 600, 700

// Glaskörper; radius < 0: Kapsel. tint nil: Akzentfarbe bei CLGlassProminent, sonst ungetönt
void CLDrawGlass(NSRect r, CGFloat radius, CLGlassStyle style, NSColor *tint, unsigned state, CLBackdrop *backdrop);
// Schwebende Fläche eines durchsichtigen Fensters (Menü, Dock, Suche, Kontrollzentrum): das Unscharfe dahinter macht der
// Compositor, hier kommen Tönung, dunkle Haarlinie und Lichtkante. veil: Deckkraft in der Mittelstellung des Glasreglers;
// mit CLFlat gilt sie fest (Auswahl auf anderem Glas). tint nil: Weiß oder Dunkelgrau des Erscheinungsbilds
void CLDrawPanel(NSRect r, CGFloat radius, NSColor *tint, CGFloat veil, unsigned state);
// Knopf mit Text in der Mitte
void CLDrawButton(NSRect r, NSString *title, CLGlassStyle style, unsigned state, CLBackdrop *backdrop);
CGFloat CLButtonWidth(NSString *title, CGFloat height);
// runder Knopf, das Symbol zeichnet der Aufrufer darüber
void CLDrawRoundButton(NSRect r, CLGlassStyle style, unsigned state, CLBackdrop *backdrop);
// Ring um das Element, das die Tastatur hat
void CLDrawFocusRing(NSRect r, CGFloat radius, NSColor *color);
// Text aus Glas (große Ziffern der Uhr), Platz des Textes wie drawAtPoint:
void CLDrawGlassText(NSString *text, NSPoint at, NSDictionary *attributes, CLBackdrop *backdrop, unsigned state, CGFloat alpha);
// Schalter wie in den Systemeinstellungen, 38 x 22
void CLDrawSwitch(NSRect r, BOOL on, unsigned state);
// ein Licht der Ampel: 0 schließen, 1 ablegen, 2 vergrößern; over: die Maus ist darauf, dann steht das Zeichen darin; grey: ohne Fokus oder nicht möglich
void CLDrawLight(NSRect r, int which, BOOL over, BOOL grey, BOOL dark);
// Pfeil nach rechts oder links in einem Knopf
void CLDrawArrow(NSPoint c, CGFloat size, BOOL right, NSColor *color, CGFloat width);
void CLGlassFlush(void);                // Zwischenspeicher leeren (neuer Hintergrund, anderes Erscheinungsbild)

// Vorlieben fürs Aussehen (Einstellungen > Erscheinungsbild), für alle Programme gleich
#define CLLookChangedNotification @"org.clokeos.LookChanged"
// Menüs von Dock und Menüleiste: solange eines offen ist, schließt der Compositor es bei einem Klick daneben und mit Esc (libswc/menus.c)
void CLMenuOpen(BOOL open);
id CLGlobalPref(NSString *key);           // globale Voreinstellung oder nil
void CLUseGlobalPrefs(NSDictionary *prefs);   // die einer anderen Person (SecurityAgent hat ein eigenes Konto)
CGFloat CLGlassTint(void);                // Regler "Liquid Glass": 0 ganz klar bis 1 ganz getönt
// so weit soll gerollt werden: dieses Ereignis und alle, die schon warten. Ein Touchpad meldet sich 125-mal je Sekunde; wer für jede
// Meldung neu zeichnet, läuft hinterher
CGFloat CLScrollDelta(NSEvent *event);
// dasselbe in Punkten. Eine Raste des Mausrads und ein Millimeter auf dem Touchpad melden sich beide als eine Zeile; je schneller sie
// kommen, desto weiter geht es
CGFloat CLScrollPoints(NSEvent *event);
BOOL CLReduceTransparency(void);          // Bedienungshilfe: undurchsichtige Flächen statt Glas
BOOL CLReduceMotion(void);                // Bedienungshilfe: nichts hüpft oder gleitet
// Deckkraft eines Schleiers über unscharfem Hintergrund, die der Regler verschiebt; base gilt in der Mittelstellung
CGFloat CLVeilAlpha(CGFloat base);
// meldet dem Compositor Rundung, Schatten und Unschärfe der Fenster (globale Vorgaben PDWindowRoundedCorners, PDWindowShadows, ClokeGlassTint)
void CLPushWindowStyle(void);
// Hell/Dunkel, Akzentfarbe, Symbolstil oder Glas haben gewechselt: erst sind die Zwischenspeicher leer, dann läuft changed
void CLLookObserve(void (^changed)(void));
void CLLookPost(void);                    // Einstellungen: allen Programmen Bescheid sagen
void CLLookRegister(void (*flush)(void)); // Bausteine mit eigenem Zwischenspeicher (CLIcons)

// CLAgent.m: Hauptschleife ohne halbsekündliches Wecken, für Programme ohne Menü; gleich nach sharedApplication aufrufen
void CLQuietAgent(void);

#ifdef __cplusplus
}

#endif
