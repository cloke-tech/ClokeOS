// CLPagesView.h - ClokeOS: die Seiten eines Dokuments untereinander, mit Auswahl, Suche, Links; in PDF auch bearbeiten (ohne ARC)
#import "CLDoc.h"

typedef enum { CLToolSelect, CLToolHighlight, CLToolUnderline, CLToolStrikeout, CLToolInk, CLToolRect, CLToolOval, CLToolLine, CLToolArrow, CLToolText, CLToolNote, CLToolPlace,
	CLToolWords, CLToolRedact } CLTool;                    // vorhandenen Text ändern, schwärzen

@class CLPagesView;
@protocol CLPagesDelegate <NSObject>
@optional
- (void)pagesChanged:(CLPagesView *)v;          // Seite, Vergrößerung, Auswahl, Werkzeug oder Treffer sind anders
- (void)pagesEdited:(CLPagesView *)v;           // das Dokument ist anders: Widerrufen und Sichern neu bewerten
- (void)pages:(CLPagesView *)v clicked:(NSEvent *)event;        // Klick neben alles: das Vorschaufenster lässt sich so verschieben
@end

@interface CLDocObject : NSObject {             // Markierung, Form, Text oder Formularfeld
@public
    int page, number, flags;                    // Merkmale: 1 nur lesen, 2 mehrzeilig
    NSString *kind, *text, *face;               // face: Schrift einer vorhandenen Textzeile (kind "line")
    NSArray *choices;
    NSRect rect;                                // Punkte auf der Seite, von links oben
    NSColor *color;
    CGFloat width;
}
@end

@interface CLPagesView : NSView <CLDocClient, NSTextViewDelegate> {
    CLDoc *_doc;
    NSMutableDictionary *_tiles, *_objects, *_links, *_picked, *_versions;
    CGFloat *_sum, _widest, _scale, _pinch;
    int _n, _fit, _said;
    NSPoint _off, _down, _last;
    // Auswahl im Text
    int _fromPage, _toPage, _mode;
    NSPoint _from, _to;
    BOOL _picking, _again, _moved;
    // Suche
    NSString *_needle;
    NSArray *_hits;
    NSInteger _hit;
    // Bearbeiten
    CLDocObject *_chosen;
    int _grip;                                  // 0 verschieben, 1 bis 8 Ecken und Kanten, -1 nichts
    NSRect _ghost;
    NSMutableArray *_stroke;
    NSTextView *_editor;
    CLDocObject *_edited;
    int _editPage;
    NSRect _editRect;
    CGFloat _drawnWide;
    BOOL _editNote;
    NSScrollView *_editScroll;
    NSString *_placing;                         // Datei des Bildes, das der nächste Klick absetzt
    NSMutableDictionary *_colors;
    NSArray *_ink;                              // Unterschrift: Striche in 0…1
    NSPoint _wordsAt;
    BOOL _bar;
    CGFloat _barFrom;
}
@property (nonatomic, assign) id<CLPagesDelegate> delegate;
@property (nonatomic, assign) CGFloat top, bottom;      // so viel verdecken Leisten darüber und darunter
@property (nonatomic, assign) BOOL editable;
@property (nonatomic, assign) CLTool tool;
@property (nonatomic, assign) CGFloat lineWidth, fontSize;
@property (nonatomic, retain) NSColor *paper;           // Fläche hinter den Seiten; nil: nach dem Erscheinungsbild
- (NSColor *)color;                     // die des Gewählten, sonst die des Werkzeugs; jedes Werkzeug merkt sich seine
- (void)setColor:(NSColor *)color;
- (void)setDoc:(CLDoc *)doc;            // danach reload, sobald das Dokument fertig ist
- (CLDoc *)doc;
- (void)reload;
- (void)refresh:(int)page;              // die Seite sieht anders aus, -1: alle
- (void)stop;                           // vor dem Loslassen
- (CGFloat)scale;
- (int)fit;                             // 0 von Hand, 1 Breite, 2 ganze Seite
- (int)currentPage;
- (NSRect)rectOfPage:(int)page;         // wo sie jetzt in der Ansicht liegt
- (void)goToPage:(int)page;
- (void)goToPage:(int)page rect:(NSRect)r;
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)zoomToFit:(id)sender;       // ganze Seite
- (IBAction)zoomToWidth:(id)sender;
- (NSArray *)spot;                      // Vergrößerung und Stelle, zum Zurückkehren
- (void)goToSpot:(NSArray *)spot;
- (IBAction)actualSize:(id)sender;
- (IBAction)copy:(id)sender;
- (IBAction)selectAll:(id)sender;
- (NSString *)selectedText;
- (void)find:(NSString *)text;
- (NSInteger)hits;
- (NSInteger)hit;                       // der jetzige Treffer, von 1
- (void)findNext:(int)step;
// Bearbeiten
- (CLDocObject *)chosen;
- (IBAction)delete:(id)sender;
- (void)change:(NSString *)what to:(NSString *)value;           // am Gewählten: color fill width opacity size text
- (void)place:(NSString *)picture;      // der nächste Klick setzt dieses Bild ab
- (void)placeInk:(NSArray *)strokes;    // … oder diese Striche (Unterschrift)
- (void)edit:(NSArray *)fields page:(int)page;                  // beliebiger Befehl von clsession.c, danach neu zeichnen
- (void)endEditing;
@end
