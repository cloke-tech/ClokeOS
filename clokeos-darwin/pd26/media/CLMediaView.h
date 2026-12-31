// CLMediaView.h - ClokeOS: ein Film oder ein Musikstück mit Bedienfeld, für den Player und die Vorschau (ohne ARC)
#import <AppKit/AppKit.h>
#import "CLFloat.h"
#include "clmedia.h"
#include "clokecolor.h"

extern NSString *const CLMediaChanged;     // Zustand oder Titel haben sich geändert

enum { BarNone, BarPlay, BarBack, BarForward, BarMute, BarVolume, BarTime, BarMenu, BarTracks, BarFull, BarParts };     // im Bedienfeld

@interface CLMediaView : NSView {
    cl_media *_media;
    NSString *_path;
    NSImage *_cover;
    NSTimer *_timer;
    const uint8_t *_pixels;
    int _w, _h, _stride;
    CGFloat _alpha;             // wie sichtbar das Bedienfeld ist: bei Musik immer, bei Filmen, solange sich die Maus bewegt (CLFloat)
    int _held;                  // Regler unter der Maus
    BOOL _waiting, _muted;
    float _volume;
    char _awake[128];
    NSString *_caption;
    int _color;                 // HDR: Verbindung zum Compositor, was er zuletzt gesagt bekam, wann er wieder gefragt wird, seine Antwort
    struct cloke_glow _told;
    NSTimeInterval _again;
    float _room;
    NSRect _film;               // wo er zuletzt stand
}
+ (BOOL)canPlay:(NSString *)path;          // nach der Endung
- (BOOL)openPath:(NSString *)path error:(NSString **)why;
- (void)close;
- (cl_media *)media;
- (NSString *)path;
- (NSString *)title;
- (NSSize)pictureSize;                     // 0 bei Musik
- (BOOL)isPlaying;
- (IBAction)togglePlay:(id)sender;
- (IBAction)skipBack:(id)sender;
- (IBAction)skipForward:(id)sender;
- (IBAction)toggleMute:(id)sender;
- (IBAction)toggleFullScreen:(id)sender;
- (IBAction)selectTrack:(id)sender;        // tag = Spur, representedObject = Art
- (void)addTracksTo:(NSMenu *)menu;

// was eine Disc anders macht (Player/CLDiscView)
- (void)opened;                            // die Datei ist offen, noch läuft nichts
- (double)rhythm;                          // so oft wird nachgesehen, Sekunden, 0 = gar nicht
- (void)pace;                              // rhythm ist anders
- (void)tick:(NSTimer *)timer;
- (void)faded:(NSNotification *)note;
- (void)tell;                              // CLMediaChanged
- (void)keepAwake;
- (void)jump:(double)to;
- (CLFloat *)top;
- (BOOL)barStays;                          // das Bedienfeld bleibt stehen, bei Musik
- (NSRect)bar;
- (NSRect)part:(int)p;
- (int)partAt:(NSPoint)p;
- (NSString *)symbolFor:(int)part;         // nil: gibt es gerade nicht
- (void)slider:(NSRect)r at:(double)v;
- (void)drawTime:(NSRect)bar;
- (void)drawBar;
- (NSRect)filmRect;
- (NSSize)box;                             // in diese Größe rechnet der Kern das Bild
@end

NSString *CLClock(double seconds, BOOL hours);
void CLSay(NSString *text, NSRect r, CGFloat size, int weight, NSColor *color, NSTextAlignment align);
void CLPill(NSRect r, NSColor *c);
