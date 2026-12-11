/* WSDisplay: NSDisplay für Darlings AppKit auf PureDarwin 26.5 über libWindowServer (Gegenstück zu X11Display).
 *
 * libWindowServer ist PureDarwins Wayland-Client im Prozess. Ein eigener Faden wartet in _windowServerReceiveMessage auf
 * Eingaben und Fensterereignisse, legt sie in eine Warteschlange und weckt den Hauptfaden über ein Socket-Paar (CFSocket);
 * dort werden sie zu NSEvents oder Aufrufen an WSWindow. */
#import <AppKit/NSDisplay.h>

@class WSWindow;

@interface WSDisplay : NSDisplay {
    NSMutableDictionary *_windowsByID;
    int _wakePipe[2];
    CFSocketRef _wakeFD;
    CFRunLoopSourceRef _wakeSource;
    NSTimeInterval _lastClickTime[3];
    NSInteger _clickCount[3];
    NSArray *_screens;
    unsigned int _modifiers;
}

- (void) setWindow: (WSWindow *) window forID: (int) windowID;
- (WSWindow *) windowForID: (int) windowID;
- (CGFloat) screenHeight;
- (void) processPendingEvents;
@end
