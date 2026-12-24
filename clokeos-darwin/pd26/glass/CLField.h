// CLField.h - ClokeOS: echtes Textfeld für die selbst gezeichneten Fenster (Suche, Kennwörter, WLAN, Benutzer)
//
// Einfügemarke, Markieren, Zwischenablage, Widerrufen und Eingabemethoden kommen von AppKit, Rand und Fokusring vom Glas-Bausatz.
#import <AppKit/AppKit.h>

@interface CLField : NSView
@property (nonatomic, copy) void (^changed)(void);       // der Text ist ein anderer
@property (nonatomic, copy) void (^submit)(void);        // Eingabetaste
@property (nonatomic, copy) void (^cancel)(void);        // Esc
@property (nonatomic, copy) BOOL (^arrow)(int step);     // Pfeil hoch (-1) oder runter (1); YES: erledigt
@property (nonatomic, assign) CLField *next;             // Tabulator; im Kreis, dann geht es auch rückwärts
@property (nonatomic, assign) NSUInteger limit;          // höchstens so viele Zeichen, 0: beliebig
@property (nonatomic, assign) BOOL plain;                // ohne Rand, den zeichnet das Fenster selbst
// r: der sichtbare Rand des Feldes, in der Ansicht, in die es kommt
- (instancetype)initWithFrame:(NSRect)r secure:(BOOL)secure;
- (void)place:(NSRect)r;
- (void)setSecure:(BOOL)secure;                          // Punkte statt Zeichen; der Text bleibt
- (void)setPlaceholder:(NSString *)text;
- (void)setEnabled:(BOOL)enabled;
- (NSString *)text;
- (void)setText:(NSString *)text;
- (BOOL)focused;
- (void)focus;
@end

#ifdef __cplusplus
extern "C" {
#endif
// Gemeinsames Aussehen der Dialoge: Fläche und Knopf unten rechts (tint nil: Akzentfarbe); gibt den Platz des Knopfs zurück
void CLDrawSheet(NSRect r);
NSRect CLDrawSheetButton(NSString *title, CGFloat right, CGFloat y, BOOL primary, NSColor *tint, BOOL enabled);
#ifdef __cplusplus
}
#endif
