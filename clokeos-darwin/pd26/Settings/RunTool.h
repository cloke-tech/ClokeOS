// RunTool.h - ein Werkzeug im Hintergrund starten und seine Zeilen lesen, für die Seiten „Softwareupdate“ und „Grafik“

#import <Foundation/Foundation.h>

// argv[0] ist der volle Pfad. Beide Blöcke laufen auf dem Hauptthread: line je Zeile sofort, done am Ende mit dem Beendigungsstatus,
// -1, wenn es gar nicht startete
void CKRunTool(NSArray *argv, void (^line)(NSString *), void (^done)(int));
