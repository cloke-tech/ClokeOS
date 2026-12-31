// PVParts.h - ClokeOS: Bausteine der Vorschau: Regler, Blatt mit eigenem Inhalt, Rahmen zum Beschneiden, Dateidialog (ohne ARC)
#import <AppKit/AppKit.h>
#import "CLField.h"

@interface PVSlider : NSView
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) CGFloat min, max, rest, value;            // rest: Ruhelage, ein Doppelklick stellt sie wieder her
@property (nonatomic, copy) void (^changed)(BOOL done);                 // done: losgelassen
@property (nonatomic, copy) NSString *(^shown)(CGFloat value);          // Text rechts; nil: Prozent
+ (PVSlider *)sliderIn:(NSView *)v at:(NSRect)r label:(NSString *)label from:(CGFloat)min to:(CGFloat)max rest:(CGFloat)rest value:(CGFloat)value changed:(void (^)(BOOL done))changed;
@end

// Karte über dem Fenster. In der Mitte tritt der Rest zurück und wartet, rechts bleibt er bedienbar (Farben anpassen)
@interface PVPanel : NSView {
    NSString *_title, *_message;
    NSArray *_buttons;
    NSMutableArray *_rects;
    NSResponder *_before;
    NSView *_clip;                      // sieht nur so viel vom Inhalt, wie ins Fenster passt
    BOOL _right;
}
@property (nonatomic, retain) NSView *body;                             // hierhin kommt der Inhalt, gekippt
@property (nonatomic, copy) BOOL (^done)(NSInteger button);             // der letzte Knopf gilt für die Eingabetaste, „Cancel“ für Esc; YES: schließen
@property (nonatomic, copy) BOOL (^able)(void);                         // ob der letzte Knopf jetzt etwas tut
+ (PVPanel *)showIn:(NSView *)host right:(BOOL)right title:(NSString *)title message:(NSString *)message size:(NSSize)body buttons:(NSArray *)buttons done:(BOOL (^)(NSInteger button))done;
- (void)finish:(NSInteger)button;
- (NSSize)inner;                        // Platz für den Inhalt, je nach Sprache breiter als bestellt
- (void)fit:(CGFloat)height;                                            // Höhe des Inhalts, die Karte wächst mit
- (void)dismiss;
@end

@interface PVChoice : NSView                                            // gleich breite Felder, eines gilt
@property (nonatomic, copy) NSArray *labels;
@property (nonatomic, assign) NSInteger selected;
@property (nonatomic, copy) void (^changed)(void);
+ (PVChoice *)choiceIn:(NSView *)v at:(NSRect)r labels:(NSArray *)labels selected:(NSInteger)i changed:(void (^)(void))changed;
@end

@interface PVFlipped : NSView                                           // leere gekippte Ansicht mit eigenem Bild
@property (nonatomic, copy) void (^draw)(NSRect bounds);
@property (nonatomic, copy) void (^mouse)(NSEvent *e, NSPoint p);       // drücken, ziehen, loslassen
@end

@interface PVCrop : NSView
@property (nonatomic, assign) NSRect area;                              // hier liegt das Bild oder die Seite, in dieser Ansicht
@property (nonatomic, assign) NSSize real;                              // so groß ist sie wirklich, für die Anzeige
@property (nonatomic, copy) void (^done)(BOOL take, NSRect part);       // part: Anteile von 0 bis 1, von links oben
@end

// Fundus' Dialog: die gewählten Pfade oder nil. options wie bei +[FKPanel fk_runPanelWithOptions:]
NSArray *PVRunPanel(NSDictionary *options);
void PVTextAt(NSString *s, NSPoint at, CGFloat size, NSColor *color, BOOL strong);
CGFloat PVTextWidth(NSString *s, CGFloat size, BOOL strong);
