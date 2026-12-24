// setup.h - ClokeOS: Einrichtungsassistent wie bei macOS, im Anmeldefenster (loginwindow, läuft als root)
//
// Erscheint beim ersten Start: wenn es noch kein Konto gibt oder /var/db/.RunClokeOSSetup da ist (der Installer legt
// es auf jede frisch installierte Platte). Seiten wie in ClokeOS 3.0 (cloakserver/setup.c): „hello“ in wechselnden
// Sprachen, Sprache, Land oder Region, Zeitzone (wo es mehrere gibt), Tastatur, Computer-Account, Erscheinungsbild. Danach legt loginwindow das Konto
// an (Administrator) und meldet es an.

#import <AppKit/AppKit.h>
#import "CLGlass.h"
#import "CLRegion.h"

#define SETUP_MARK "/var/db/.RunClokeOSSetup"
#define SETUP_DONE "/var/db/.ClokeOSSetupDone"

@interface SetupView : NSView {
@public
    // Ergebnis
    NSString *language;      // Kennung wie in CLLanguages()
    NSString *region;        // Kürzel, "AT"
    NSString *keyboard;      // Kennung wie in CLKeyboards()
    NSString *zone;          // Name in /usr/share/zoneinfo
    NSMutableString *fields[4];   // voller Name, Accountname, Passwort, Bestätigung
    int look;                // 0 hell, 1 dunkel, 2 automatisch
    NSString *error;         // Meldung auf der Account-Seite (z. B. vom Anlegen)
    id target;
    SEL action;              // -setupDone:(SetupView *)
}
- (instancetype)initWithFrame:(NSRect)frame backdrop:(CLBackdrop *)backdrop;
- (void)showAccountError:(NSString *)text;
@end
