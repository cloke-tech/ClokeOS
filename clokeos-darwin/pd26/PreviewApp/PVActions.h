// PVActions.h - ClokeOS: was man in einem Fenster der Vorschau tun kann (ohne ARC)
#import "PVWindow.h"
#import <objc/runtime.h>

#define N_(s) s                 // Texte in festen Tabellen, damit l10n.py sie findet

@interface PVWindow (Actions) <PVMarkDelegate, CLPagesDelegate>
- (PVPanel *)panel:(NSString *)title message:(NSString *)message right:(BOOL)right size:(NSSize)size buttons:(NSArray *)buttons done:(BOOL (^)(NSInteger))done;
- (void)closeSmall;
- (void)settle:(void (^)(void))then;    // Beschriftung eines Bildes ins Bild übernehmen
- (void)endInk;                         // … ohne sie
- (void)endTools;
- (void)placeCrop;
- (void)password:(CLDoc *)doc;
- (void)search;
- (void)insertFiles:(NSArray *)files at:(int)page;
- (void)goThere;
- (void)change:(NSArray *)edit show:(int)page count:(int)n;    // Seiten ändern und danach n Seiten ab dieser zeigen und wählen; n < 0: alles, was dazukam
- (void)save:(void (^)(BOOL ok))done;
- (void)saveDocument:(id)sender;
- (void)saveAs:(id)sender;
- (void)exportAs:(id)sender;
- (void)undo:(id)sender;
- (void)redo:(id)sender;
- (void)copy:(id)sender;
- (void)paste:(id)sender;
- (void)delete:(id)sender;
- (void)selectAll:(id)sender;
- (void)focusFind:(id)sender;
- (void)findNext:(id)sender;
- (void)findPrevious:(id)sender;
- (void)toggleMark:(id)sender;
- (void)turnLeft:(id)sender;
- (void)turnRight:(id)sender;
- (void)flipAcross:(id)sender;
- (void)flipDown:(id)sender;
- (void)crop:(id)sender;
- (void)uncrop:(id)sender;
- (void)adjustColor:(id)sender;
- (void)adjustSize:(id)sender;
- (void)insertBlank:(id)sender;
- (void)insertFile:(id)sender;
- (void)extractPages:(id)sender;
- (void)deletePages:(id)sender;
- (void)setWallpaper:(id)sender;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
- (void)zoomToFit:(id)sender;
- (void)zoomToWidth:(id)sender;
- (void)actualSize:(id)sender;
- (void)previous:(id)sender;
- (void)next:(id)sender;
- (void)firstPage:(id)sender;
- (void)lastPage:(id)sender;
- (void)goToPage:(id)sender;
- (void)modelViews:(id)sender;
- (void)modelColors:(id)sender;
- (void)toggleWire:(id)sender;
- (void)closeWindow:(id)sender;
@end
@interface PVWindow (Info)
- (void)showInfo:(id)sender;
- (void)showRows:(NSArray *)rows;
- (BOOL)can:(SEL)action item:(NSMenuItem *)item;        // geht das gerade? setzt auch Haken und Titel
- (void)pickTool:(id)sender;
- (void)showInFundus:(id)sender;
@end
NSString *PVClipboardPicture(void);     // das Bild der Zwischenablage als Datei oder nil
