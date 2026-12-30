# ClokeOS: -window nicht erneut betreten, während das Fenster lädt. Schlägt das Laden der Nib fehl, fragt Code aus loadWindow/windowDidLoad
# wieder nach -window und lud die Nib endlos neu (Stapelüberlauf bei Logic Pro). Merker je Objekt über ein zugeordnetes Objekt.
s/^(- \(NSWindow \*\) window \{)$/static char clk_loading_window;\n\1/
s/^    if \(_window == nil && \[self windowNibPath\] != nil\) \{$/    if (_window == nil \&\& !objc_getAssociatedObject(self, \&clk_loading_window) \&\& [self windowNibPath] != nil) {\n        objc_setAssociatedObject(self, \&clk_loading_window, self, OBJC_ASSOCIATION_ASSIGN);/
s/^        \[_document windowControllerDidLoadNib: self\];$/&\n        objc_setAssociatedObject(self, \&clk_loading_window, nil, OBJC_ASSOCIATION_ASSIGN);/
s/^(#import <AppKit\/NSWindowController.h>)$/\1\n#import <objc\/runtime.h>/
# ClokeOS: ohne Nib-Namen gibt es keinen Nib-Pfad (wie bei Apple). pathForResource:nil ofType:@"nib" lieferte die erstbeste Nib des Bundles:
# Logic Pros LgAlertCollector (baut sein Fenster selbst) lud so Beta.nib mit sich als Besitzer, dessen OK-Knopf ins Leere ging.
s/^(        NSString \*name = \[self windowNibName\];)$/\1\n        if (name == nil)\n            return nil;/
# ClokeOS: das Fenster zeigt die Datei des Dokuments (Symbol in der Titelleiste)
/^- \(void\) synchronizeWindowTitleWithDocumentName \{$/,/^\}$/s/^        \[_window setTitle: title\];$/&\
        [_window setRepresentedURL: [_document fileURL]];/
# ClokeOS: die Fenstersteuerung ist meist auch der Delegate ihres Fensters. Beide Rollen hörten auf NSWindowWillCloseNotification desselben Fensters,
# und wer sich abmeldete, nahm der anderen die Anmeldung mit: windowWillClose: des Delegates fiel aus (Logic Pro behielt ein geschlossenes Projekt
# und stürzte in der Menüprüfung ab). Eigener Name, den -[NSWindow close] nach der öffentlichen Benachrichtigung schickt. Wie bei Apple behält die
# Steuerung ihr Fenster nach dem Schließen.
s/NSWindowWillCloseNotification/@"_ClkWindowClosed"/
/^- \(void\) _windowWillClose: /,/^\}$/{
s/^    \[self setWindow: nil\];$/    static char closing;\
    if (objc_getAssociatedObject(self, \&closing)) return;   \/* das Dokument schließt seine Fenster noch einmal *\/\
    [[self retain] autorelease];\
    objc_setAssociatedObject(self, \&closing, (id) kCFBooleanTrue, OBJC_ASSOCIATION_ASSIGN);/
s/^\}$/    objc_setAssociatedObject(self, \&closing, nil, OBJC_ASSOCIATION_ASSIGN);\
}/
}
# ClokeOS: die Steuerung hängt hinter ihrem Fenster in der Antwortkette (am Mac nachgemessen, Tests rch/rck). Ohne sie gingen Tasten verloren, die
# erst die Steuerung bearbeitet.
/^- initWithWindow: \(NSWindow \*\) window \{$/,/^\}$/s/^    \[_window setWindowController: self\];$/&\
    [_window setNextResponder: self];/
/^- \(void\) (dealloc|setWindow: \(NSWindow \*\) window) \{$/,/^\}$/{
s/^    \[_window setWindowController: nil\];$/&\
    if ([_window nextResponder] == self)\
        [_window setNextResponder: nil];/
s/^    \[_window setWindowController: self\];$/&\
    [_window setNextResponder: self];/
}
