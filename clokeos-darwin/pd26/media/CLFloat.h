// CLFloat.h - ClokeOS: ein Fenster ohne Leiste, für Player, Schnellansicht und Filme in der Vorschau (ohne ARC)
//
// Der Inhalt füllt das ganze Fenster. Ampel, Name und Knöpfe schweben darüber und sind nur zu sehen, wenn sich die Maus im Fenster
// bewegt, und solange sie auf ihnen liegt. Das Bedienfeld eines Films (CLMediaView) kommt und geht nach derselben Uhr.
#import <AppKit/AppKit.h>

extern NSString *const CLFloatChanged;      // Objekt: das Fenster, shown ist anders

@interface CLFloat : NSView {
    NSImage *_row;                  // alles fertig gezeichnet, zum Blenden
    unsigned _look;                 // wofür
    NSRect _lights, _name, _tools;
    CGFloat _shown;
    NSTimeInterval _last, _then;    // letzte Bewegung, letzter Schritt
    NSTimer *_timer;
    id _watch;
    NSPoint _at;
    BOOL _in, _over, _hover;        // die Maus ist im Fenster, auf etwas zum Klicken, auf der Ampel
}
@property (nonatomic, copy) NSString *title, *detail;
@property (nonatomic, copy) NSArray *buttons;       // PDToolButton, rechts in einer Kapsel
@property (nonatomic, assign) BOOL film;            // helle Schrift auf dunklem Glas, sonst nach dem Erscheinungsbild
@property (nonatomic, assign) BOOL alone;           // im Vollbild ist hier nichts zu sehen, der Inhalt führt selbst zurück
@property (nonatomic, assign) BOOL fixed;           // das Fenster lässt sich nicht ablegen
@property (nonatomic, assign) BOOL held;            // bleibt sichtbar: ein Menü ist offen, ein Regler wird gezogen
+ (CLFloat *)in:(NSWindow *)window;
- (CGFloat)shown;                                   // 0 bis 1; über 0 zeichnet der Fensterinhalt alles als Ganzes (CLCover.h)
- (BOOL)inside;                                     // ist die Maus im Fenster?
- (void)refresh;                                    // Name oder Knöpfe sind anders
- (void)wake;                                       // wie eine Mausbewegung
- (void)rest;                                       // sofort weg, das Fenster geht zu
@end

@interface NSObject (CLFloatHolds)
- (BOOL)holdsFloat:(NSPoint)inWindow;               // eine Ansicht darunter: hier bleibt alles sichtbar, solange die Maus da ist
- (BOOL)takesMouse:(NSPoint)inWindow;               // der Fensterinhalt erfährt jede Bewegung; YES: er braucht sie selbst (Menü einer Disc)
@end

// die Fläche unter schwebenden Knöpfen
void CLFloatGlass(NSRect r, CGFloat radius, BOOL film, CGFloat alpha);
