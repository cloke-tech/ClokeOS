// PVSide.h - ClokeOS: die Seitenleiste der Vorschau: Seiten, Inhaltsverzeichnis oder die Bilder des Ordners (ohne ARC)
#import "CLDoc.h"
#import "PDUtility.h"

@class PVSide;
@protocol PVSideDelegate <NSObject>
- (void)side:(PVSide *)s goTo:(int)page at:(CGFloat)y;                           // y: Punkte von oben, 0: der Anfang der Seite
- (void)side:(PVSide *)s open:(NSString *)path;
- (void)side:(PVSide *)s move:(NSIndexSet *)pages before:(int)page;             // hinter der letzten: Anzahl
- (void)side:(PVSide *)s dropped:(NSArray *)paths before:(int)page;
- (NSMenu *)side:(PVSide *)s menuFor:(NSIndexSet *)pages;
@end

@interface PVSide : NSView <CLDocClient> {
    CLDoc *_doc;
    NSArray *_paths, *_heads;                   // Bilder des Ordners; Überschriften: @{ @"l": Ebene, @"p": Seite, @"y": Höhe, @"t": Titel }
    NSMutableDictionary *_tiles;
    NSMutableIndexSet *_picked;
    NSString *_asked;
    CGFloat *_y, _off, _barFrom;
    int _n, _current, _anchor, _version, _gap, _row;
    BOOL _contents, _moving, _bar, _late;
    NSPoint _down, _last;
    PDSegments *_switch;
}
@property (nonatomic, assign) id<PVSideDelegate> delegate;
@property (nonatomic, assign) BOOL editable;    // Seiten lassen sich umsortieren
- (void)setDoc:(CLDoc *)doc;
- (void)setPaths:(NSArray *)paths;
- (void)sync;                                   // vielleicht andere Seiten oder Größen
- (void)refresh;                                // die Seiten sehen anders aus
- (void)pickPages:(NSRange)r;            // eben verschobene oder eingefügte Seiten
- (void)setCurrent:(int)i;
- (NSIndexSet *)picked;                         // gewählte Seiten, mindestens die jetzige
- (void)stop;
@end
