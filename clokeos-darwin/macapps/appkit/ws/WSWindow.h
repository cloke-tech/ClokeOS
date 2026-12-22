/* WSWindow: ein Fenster von Darlings AppKit auf PureDarwin 26.5 über libWindowServer (Wayland im Prozess).
 *
 * Gegenstück zu X11Window (X11.backend). Das Bild zeichnet Onyx2D in den Shared-Memory-Puffer, den libWindowServer für das
 * Fenster anlegt (wsWindowShmPath); kWSWindowFlush mit dem geänderten Bereich reicht es an den Compositor. Eine Titelleiste
 * zeichnet unter PureDarwin niemand für solche Fenster, deshalb zeichnet WSWindow sie selbst über das Bild, bevor es
 * weitergeht (wie CloakServer unter X11 nach _CLOKE_TITLEBAR, titlebar.m). */
#import <CoreGraphics/CGWindow.h>
#import <Onyx2D/O2Geometry.h>

@class NSWindow, O2Context;

/* Höhe der selbst gezeichneten Titelleiste (macOS 27, wie CK_DEFAULT_H in titlebar.m) */
#define WS_TITLEBAR_H 32

@interface WSWindow : CGWindow {
    NSWindow *_delegate;
    int _windowID;
    int _level;
    NSUInteger _styleMask;
    O2Rect _frame;           /* Cocoa-Koordinaten, Ursprung unten links */
    O2Context *_context;
    void *_pixels;           /* der Puffer von libWindowServer, gemappt */
    size_t _pixelsSize;
    int _pixelsW, _pixelsH;
    BOOL _created, _visible, _key, _miniaturized;
    BOOL _transparent;       /* setAlphaValue: 0 */
    long _titlebar[6];       /* _CLOKE_TITLEBAR-Werte (titlebar.m) */
    BOOL _hasTitlebarValues;
    CGPoint _lastMotionPos;
    NSString *_title;
    uint32_t _tbSig[12];     /* Stichprobe nach dem letzten Zeichnen der Titelleiste (flushBuffer) */
    int _tbSigN;
    BOOL _tbSigValid;
    double _flushEnd, _flushGap;   /* Ende des letzten Bildes, Abstand bis zum nächsten (flushBuffer) */
    CFRunLoopTimerRef _flushTimer; /* gesetzt, solange ein Bild aussteht */
}
- (void) presentNow;
- (int) titlebarSignature: (uint32_t *) sig;

- (instancetype) initWithDelegate: (NSWindow *) delegate;
- (int) windowID;
- (NSWindow *) delegate;
- (O2Rect) frame;

/* aus WSDisplay (Ereignisse des Compositors) */
- (void) serverConfiguredSize: (NSSize) size;
- (void) serverMovedToTopLeft: (NSPoint) p;
- (void) serverFocus: (BOOL) gained;
- (void) setLastKnownCursorPosition: (CGPoint) point;
/* ein Linksklick: YES, wenn er die Ampel oder den Rand traf und damit erledigt ist */
- (BOOL) handleTitlebarMouseDown: (NSPoint) p clickCount: (NSInteger) clicks;

/* titlebar.m */
- (void) clokeSetTitlebar: (const long *) v;
- (void) clokeBeginMove;
- (int) clokeOwnTitlebarHeight;
@end

/* Höhe oben, die WSWindow für ein Fenster mit dieser styleMask selbst zeichnet (0: keine) */
CGFloat WSTitlebarHeightForStyle(NSUInteger styleMask);
