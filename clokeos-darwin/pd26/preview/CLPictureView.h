// CLPictureView.h - ClokeOS: ein Bild mit Vergrößern und Verschieben; bewegte Bilder (GIF, WebP, APNG) laufen (ohne ARC)
//
// Gelesen wird mit libclmedia (cl_still): damit gehen HEIC, AVIF, WebP, JPEG 2000 und alles andere, was FFmpeg kann, Drehung und HDR
// richtig umgerechnet. SVG zeichnet rsvg-convert passend zur Vergrößerung.
#import <AppKit/AppKit.h>
#include "clmedia.h"

@interface CLPictureView : NSView {
    NSString *_path;
    CGImageRef _image;
    NSSize _size;               // in Bildpunkten der Datei
    int _have;                  // so groß ist, was schon gelesen ist (längere Seite)
    int _asked, _round, _turn;
    BOOL _failed, _vector, _panned;
    CGFloat _scale;             // Punkte je Bildpunkt, 0: eingepasst
    NSPoint _shift, _last;
    cl_media *_moving;
    NSTimer *_timer;
    const uint8_t *_px;
    int _pw, _ph, _ps;
}
@property (nonatomic, copy) void (^changed)(void);      // gelesen, gescheitert oder Vergrößerung anders
@property (nonatomic, assign) CGFloat top, bottom, side;      // verdeckte Ränder, beim Einpassen frei gelassen
@property (nonatomic, retain) NSColor *paper;
@property (nonatomic, assign) BOOL drags;               // ein Klick daneben oder auf ein eingepasstes Bild geht an den Nächsten (Fenster ziehen)
- (void)openPath:(NSString *)path;
- (void)close;
- (BOOL)failed;
- (NSSize)pictureSize;                                  // gedreht, 0: noch unbekannt
- (CGFloat)scale;
- (BOOL)fits;
- (NSRect)place;                                        // wo das Bild in der Ansicht liegt
- (void)showImage:(CGImageRef)image as:(NSSize)size;     // ein bearbeiteter Stand statt der Datei, auch verkleinert; gleiche Größe: gleicher Ausschnitt
- (int)turn;                                            // 0 bis 3 Vierteldrehungen nach rechts
- (void)turnBy:(int)quarters;
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)zoomToFit:(id)sender;
- (IBAction)actualSize:(id)sender;
- (void)zoomTo:(CGFloat)scale at:(NSPoint)p;
@end

// ein Bild in der Datei: BGRA, dicht; für SVG in der gewünschten Größe
uint8_t *CLReadPicture(NSString *path, int most, int *w, int *h);
CGImageRef CLImageFromPixels(uint8_t *bgra, int w, int h);       // übernimmt den Speicher
CGImageRef CLImageFromReady(uint8_t *bgra, int w, int h);        // … Farben schon mit der Deckkraft malgenommen
void CLPremultiply(uint8_t *bgra, int w, int h);
