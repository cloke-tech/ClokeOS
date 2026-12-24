// CLIcons.h - ClokeOS: farbige Symbole für Programme, Ordner, Dateien und Laufwerke an einer Stelle, für Dock, Launchpad, Leiste,
// Einstellungen, App Store, Dienstprogramme und das Thema. Der Satz liegt unter /System/Library/ClokeOS/Icons (pd26/icons).
//
// Stil der Programmsymbole wie in macOS: Standard, Dunkel, Klar, Getönt (Voreinstellung ClokeIconStyle, für alle Programme).
// Symbole fremder Programme, die nicht die Grundform haben, kommen auf eine Glasplatte, im Stil Klar und Getönt werden sie einfarbig.
#import <AppKit/AppKit.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum { CLIconStandard, CLIconDark, CLIconClear, CLIconTinted } CLIconStyle;

CLIconStyle CLIconStyleNow(void);          // "default", "dark", "auto" (folgt dem Erscheinungsbild), "clear", "tinted"
// Wechsel von Stil oder Akzentfarbe: CLLookObserve (CLGlass.h) leert auch den Speicher der Symbole

NSImage *CLNamedIcon(NSString *name);      // folder, trash, volume, document-pdf, caution, ...; nil, wenn es das Symbol nicht gibt
NSImage *CLSystemAppIcon(NSString *name);  // files, web, settings, ... im gewählten Stil
NSImage *CLSystemAppIconIn(NSString *name, CLIconStyle style);   // in einem bestimmten (Vorschau in den Einstellungen)
NSImage *CLAppIcon(NSString *bundlePath);  // Symbol eines Programms, nie nil
NSImage *CLPathIcon(NSString *path);       // Programm, Ordner, Laufwerk oder Datei
NSImage *CLFramedIcon(NSImage *image, NSString *key);   // beliebiges Bild in der Form der Programmsymbole (App Store); key: eindeutiger Name
NSImage *CLLetterIcon(NSString *name);     // Anfangsbuchstabe auf der Glasplatte, wenn es kein Bild gibt
NSImage *CLFileTypeIcon(NSString *extension);
NSString *CLSystemAppName(NSString *bundleIdentifier);   // org.puredarwin.Terminal -> terminal, sonst nil

// zeichnet ein Symbol in jeder Größe sauber (verkleinert über Zwischenstufen), richtig herum in gekippten Ansichten
void CLDrawIcon(NSImage *icon, NSRect r, CGFloat alpha);

#ifdef __cplusplus
}
#endif
