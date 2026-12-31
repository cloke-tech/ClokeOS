// CLModelView.h - ClokeOS: ein 3D-Teil zum Drehen; gerechnet wird im Hintergrund, beim Bewegen schnell, in Ruhe fein (ohne ARC)
#import <AppKit/AppKit.h>
#include "clmodel.h"

@interface CLModelView : NSView {
    cl_model *_model;
    NSString *_error;
    cl_camera _camera;
    dispatch_queue_t _queue;
    CGImageRef _image;
    int _round, _want, _shown;
    BOOL _busy, _loaded, _untouched;
    NSPoint _last;
    NSTimeInterval _touched;
}
@property (nonatomic, copy) void (^changed)(void);      // gelesen oder gescheitert
@property (nonatomic, assign) CGFloat top, bottom;
@property (nonatomic, retain) NSColor *paper;
- (void)openPath:(NSString *)path;
- (void)close;
- (NSString *)error;                    // empty, unreadable, large, memory, compressed; nil: alles gut oder noch beim Lesen
- (const struct cl_model_info *)info;   // NULL, solange gelesen wird
- (cl_camera)camera;
- (void)setYaw:(CGFloat)yaw pitch:(CGFloat)pitch;       // Ansicht von vorn, oben … und wieder eingepasst
- (void)setWire:(BOOL)on;
- (void)setPaint:(NSColor *)color;      // Farbe für Teile ohne eigene, nil: die übliche
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)zoomToFit:(id)sender;       // zurück zur ersten Ansicht
- (CGImageRef)copyPictureWidth:(int)w height:(int)h;    // für Kopieren und Sichern als Bild
- (NSString *)measures;                 // „60 × 31 × 48 mm“
@end
