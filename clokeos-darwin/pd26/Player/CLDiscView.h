// CLDiscView.h - ClokeOS: eine Disc im Player: Audio-CD mit Titelliste, DVD und Blu-ray mit ihren Menüs (ohne ARC)
#import "CLMediaView.h"

@interface CLDiscView : CLMediaView {
    struct cl_disc _disc;           // was die Disc gerade zeigt
    struct cl_title _list[100];     // Audio-CD
    int _count, _row;               // _row: Zeile unter der Maus oder -1
    CGFloat _scroll;
    NSTimeInterval _poke, _began;   // bis dahin öfter nachsehen: der Nutzer hat etwas getan; seit wann gelesen wird
    NSTimeInterval _lackAt;           // seit wann der Hinweis zu sehen ist, dass den Menüs etwas fehlt
    double _marks[200];             // Kapitelanfänge
    int _markCount;
    NSImage *_face;
}
+ (BOOL)isDisc:(NSString *)path;    // Laufwerk, Abbild oder Ordner
- (const struct cl_disc *)disc;
- (BOOL)inDrive;
- (NSSize)wantedSize;               // so groß sollte das Fenster sein; 0 = noch unbekannt
- (IBAction)discMenu:(id)sender;    // das Menü, das man meint: bei DVD das des Films, bei Blu-ray das über dem Film
- (IBAction)topMenu:(id)sender;
- (IBAction)goTitle:(id)sender;     // tag
- (IBAction)goChapter:(id)sender;
- (IBAction)goAngle:(id)sender;
- (void)addTitlesTo:(NSMenu *)menu;
- (void)addChaptersTo:(NSMenu *)menu;
- (void)addAnglesTo:(NSMenu *)menu;
@end
