// OpenPanel.h - die Fenster von /usr/bin/open: Rückfrage, laufende Arbeit, Kennwort. Alle Aufrufe warten auf die Antwort
// und gehören deshalb nicht auf den Hauptthread
#import <AppKit/AppKit.h>

// YES bei go; cancel nil: eine Meldung mit nur einem Knopf
BOOL OpenAsk(NSString *question, NSString *message, NSString *symbol, NSString *color, NSString *go, NSString *cancel);

// nil bei Abbrechen
NSString *OpenPassword(NSString *question, NSString *message, NSString *go, NSString *cancel);

// Werkzeug laufen lassen: "PROGRESS 0" bis "PROGRESS 1000" füllt den Balken, die übrigen Zeilen kommen zurück. input geht an die
// Standardeingabe. cancel nil: läuft bis zum Ende. Das Fenster erscheint erst, wenn es länger dauert
NSArray<NSString *> *OpenWork(NSString *title, NSString *symbol, NSString *color, NSString *cancel,
                              NSString *tool, NSArray<NSString *> *arguments, NSString *input);
