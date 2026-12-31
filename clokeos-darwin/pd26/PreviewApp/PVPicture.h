// PVPicture.h - ClokeOS: ein Bild zum Bearbeiten, mit Verlauf; geschrieben wird mit clokeos-pdf (ohne ARC)
#import <AppKit/AppKit.h>
#include "clexif.h"
#include "pvpixels.h"

@class PVState;
@interface PVPicture : NSObject {
    NSString *_path;
    PVState *_now;
    NSMutableArray *_undo, *_redo;
    int _saved, _count, _lay;           // _lay: so liegt das Bild in der Datei (EXIF), 0: unbekannt
    BOOL _loading;
    NSMutableArray *_waiting;
}
@property (nonatomic, copy) void (^changed)(void);              // anderes Bild
- (instancetype)initWithPath:(NSString *)path;                  // nil: noch keine Datei
- (instancetype)initWithPixels:(pv_image)p;                     // übernimmt den Speicher; neues Bild
- (void)load:(void (^)(BOOL ok))done;                           // in voller Größe lesen, beim ersten Mal
- (BOOL)loaded;
- (CGImageRef)image;
- (pv_image)pixels;
- (void)turn:(int)quarters;
- (void)flip:(BOOL)down;
- (void)cut:(NSRect)part;                                       // Anteile von 0 bis 1
- (BOOL)scaleTo:(NSSize)size;
- (void)adjust:(const pv_look *)look;
- (void)paint:(uint8_t *)px;                                    // gleiche Größe, beschriftet; übernimmt den Speicher
- (BOOL)canUndo;
- (BOOL)canRedo;
- (void)undo;
- (void)redo;
- (BOOL)dirty;
- (NSString *)path;
// type: png jpeg tiff bmp jp2 pdf. exact: eine nur gedrehte JPEG-Datei bleibt unangetastet und bekommt nur eine neue Lage
- (void)saveTo:(NSString *)path type:(NSString *)type quality:(int)quality exact:(BOOL)exact own:(BOOL)own done:(void (^)(NSString *error))done;
+ (NSString *)typeOf:(NSString *)path;
+ (NSArray *)endings;                   // alle Endungen, die sich schreiben lassen                          // nil: dieses Format kann nicht geschrieben werden
@end
// Bildpunkte schreiben; blockiert, also im Hintergrund aufrufen; nil: gut
NSString *PVWritePixels(pv_image p, NSString *type, int quality, int dpi, NSString *path, const cl_exif *exif);
