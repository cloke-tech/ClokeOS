// CLAsk.h - Rückfrage des Systems in einem eigenen kleinen Fenster: Kachel, Frage, Erklärung, zwei Knöpfe (Neustart, Papierkorb leeren)
#import <AppKit/AppKit.h>

// Dialog weg: Das Fenster dahinter bekommt die Tastatur zurück. Von allein geschieht das nicht, wenn inzwischen jemand daneben geklickt hat
void CLDialogGone(NSWindow *dialog);

@interface CLAsk : NSView
// Eingabetaste und go antworten mit YES, Esc und cancel mit NO; das Fenster schließt sich vorher. cancel nil: nur ein Knopf
+ (CLAsk *)ask:(NSString *)question message:(NSString *)message symbol:(NSString *)symbol color:(NSString *)color
            go:(NSString *)go destructive:(BOOL)destructive cancel:(NSString *)cancel done:(void (^)(BOOL yes))done;
- (void)setMessage:(NSString *)message;     // etwa für die verbleibenden Sekunden; das Fenster behält seine Größe
- (void)dismiss;                            // schließen ohne Antwort
@end
