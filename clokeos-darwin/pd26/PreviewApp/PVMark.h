// PVMark.h - ClokeOS: die Werkzeugleiste zum Beschriften von Dokumenten und Bildern (ohne ARC)
#import "CLPagesView.h"
#import "PDUtility.h"

@class PVMark;
@protocol PVMarkDelegate <NSObject>
- (void)mark:(PVMark *)m signature:(NSEvent *)e;        // Knopf Unterschrift: Menü mit gespeicherten und „Neu“
- (void)markPicture:(PVMark *)m;                        // ein Bild aussuchen und absetzen
- (void)undo:(id)sender;
- (void)redo:(id)sender;
@end

@interface PVMark : NSView {
    NSMutableArray *_marks, *_shapes, *_single, *_texts, *_more, *_steps, *_folded;
    NSRect _dots[8], _widths[3], _less, _larger, _dot;
    int _tight;                         // schmales Fenster: 1 Anstreichen und Formen, 2 auch Text und der Rest hinter einem Knopf
}
@property (nonatomic, assign) id<PVMarkDelegate> delegate;
@property (nonatomic, assign) CLPagesView *pages;       // was beschriftet wird
@property (nonatomic, assign) CGFloat unit;             // Bilder: so viele Bildpunkte entsprechen einem Punkt auf Papier
@property (nonatomic, assign) BOOL picture;             // ein Bild: kein Text zum Anstreichen oder Ändern
@property (nonatomic, assign) BOOL canUndo, canRedo;
- (void)prepare;                                        // Strichstärke und Schriftgröße nach unit
@end
