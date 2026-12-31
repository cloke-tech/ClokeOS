// PVWindow.h - ClokeOS: ein Fenster der Vorschau mit allem, was man darin tun kann (ohne ARC)
#import <AppKit/AppKit.h>
#import "CLShowView.h"
#import "PVMark.h"
#import "PVParts.h"
#import "PVPicture.h"
#import "PVSide.h"

@class PVFrame, PVWindow;
@protocol PVOwner <NSObject>
- (void)closed:(PVWindow *)w;
- (void)openFiles:(NSArray *)paths;
@end

@interface PVWindow : NSObject <NSWindowDelegate, PVSideDelegate> {
@public
    NSWindow *window;
    NSString *path;                     // nil: neu, noch nicht gesichert
    id<PVOwner> owner;
    PVFrame *_frame;
    CLShowView *_show;
    CLFloat *_top;                      // Filme und Musik haben keine Leiste: Name und Knopf schweben darüber
    PVSide *_side;
    PVMark *_mark;
    CLField *_find;
    PVPanel *_panel;
    PVCrop *_crop;
    NSArray *_folder;
    PVPicture *_picture;
    // ein Bild beschriften: es liegt solange als einzige Seite in einem eigenen Dokument
    CLDoc *_inkDoc;
    CLPagesView *_ink;
    NSString *_inkFile;
    BOOL _sideOn, _markOn, _sideSet, _fresh, _sized, _shownOnce, _edited, _canUndo, _canRedo, _busy, _wire, _infoOn;
    BOOL _inkSoon;                      // das Bild wird gerade zum Beschriften vorbereitet
    NSArray *_spot;                     // wohin die Seiten nach dem Zuschneiden zurückkehren
    int _tries, _state;
    NSMutableArray *_groups;            // Knöpfe der Leiste, von rechts
    PDToolButton *_bSide;
    dispatch_queue_t _queue;
    int _round;                         // Vorschau der Farbregler
    int _there, _thereCount, _thereWas; // nach dem Verschieben oder Einfügen: diese Seiten zeigen
}
- (instancetype)initWithOwner:(id<PVOwner>)o offset:(CGFloat)offset;
- (void)open:(NSString *)path;
- (void)openAll:(NSArray *)pictures;    // das erste ist zu sehen, alle stehen in der Seitenleiste
- (void)openPicture:(PVPicture *)p;     // aus der Zwischenablage
- (BOOL)dirty;
- (void)leave:(void (^)(BOOL go))then;  // vor dem Schließen oder Wechseln: ungesicherte Änderungen klären
- (CLDoc *)doc;
- (void)refreshState;
- (void)layout;
- (void)shown;
- (void)edited;
- (NSString *)pickedPages;              // "3,4": in der Leiste gewählt, sonst die jetzige
- (CLPagesView *)pages;                 // die Seiten, die gerade bearbeitet werden, auch die eines beschrifteten Bildes
@end
