// CLShowView.h - ClokeOS: zeigt eine beliebige Datei: Bild, Film, Musik, Dokument, 3D-Teil, Text, sonst Symbol und Angaben (ohne ARC)
#import "CLPagesView.h"
#import "CLPictureView.h"
#import "CLModelView.h"
#import "CLMediaView.h"

typedef enum { CLShowNothing, CLShowPicture, CLShowMovie, CLShowMusic, CLShowPages, CLShowModel, CLShowText, CLShowInfo } CLShowWhat;

@interface CLShowView : NSView <CLPagesDelegate> {
    NSString *_path, *_text;
    NSView *_inner, *_next;
    CLShowWhat _what, _nextWhat;
    CLDoc *_doc, *_nextDoc;
    int _round, _lines;
    BOOL _ready;
    NSSize _lost;
}
@property (nonatomic, copy) void (^changed)(void);      // Neues ist da, oder Angaben (Seite, Vergrößerung) sind anders
@property (nonatomic, assign) BOOL drags;               // Klicks ins Leere ziehen das Fenster (Vorschaufenster)
@property (nonatomic, assign) BOOL plays;               // Filme und Musik laufen gleich los
@property (nonatomic, copy) void (^edited)(void);       // im Dokument wurde etwas geändert
@property (nonatomic, copy) BOOL (^locked)(CLDoc *doc); // braucht ein Kennwort; YES: es wird danach gefragt und unlock: aufgerufen
- (void)openPath:(NSString *)path;      // das Bisherige bleibt stehen, bis das Neue fertig ist
- (void)close;
- (NSString *)path;
- (CLShowWhat)what;
- (BOOL)ready;                          // nach openPath: ist das Neue schon zu sehen?
- (BOOL)onDark;                         // Film oder Musik: dunkel bis an den Rand, darüber gehört helle Schrift
- (NSString *)detail;                   // „4 Seiten“, „1280 × 720“, „60 × 31 × 48 mm“, …
- (NSSize)wishIn:(NSSize)most;          // gute Größe, höchstens so groß
- (CLDoc *)doc;                         // was hinter pages steht
- (CLPagesView *)pages;                 // nil, wenn gerade etwas anderes zu sehen ist
- (CLPictureView *)picture;
- (CLModelView *)model;
- (CLMediaView *)media;
@end
