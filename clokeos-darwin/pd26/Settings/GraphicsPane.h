// GraphicsPane.h - was die Seite „Grafik“ liest und auslöst, über das Werkzeug cloke-graphics (pd26/drivers)

#import <AppKit/AppKit.h>

// auf dem Hauptthread, sobald sich Stand, Fortschritt oder Meldung geändert haben
extern NSString *const CKGraphicsChangedNotification;

@interface CKGraphics : NSObject {
    NSDictionary *_status;
    NSArray *_gpus;
    NSString *_job, *_message;
    double _progress;
    BOOL _needsRestart, _polling;
    NSTimer *_timer;
}
+ (CKGraphics *)shared;

- (NSDictionary *)status;       // cloke-graphics status --json, nil vor der ersten Antwort
- (NSArray *)gpus;              // Messwerte laufender NVIDIA-Karten
- (NSString *)job;              // was gerade läuft: download, check, unpack, install, change; nil, wenn nichts läuft
- (double)progress;             // 0 bis 1
- (NSString *)message;          // letzter Fehler, übersetzt
- (BOOL)needsRestart;

- (void)refresh;
- (void)watch:(BOOL)on;         // Messwerte alle paar Sekunden, solange die Seite offen ist
- (void)choose:(NSString *)driver;      // firmware, nouveau, nvidia
- (void)download;
- (void)showLicenceWithAccent:(NSColor *)accent;    // nach dem Zustimmen wird installiert und NVIDIAs Treiber gewählt
- (void)removeDriver;
- (void)retry;
- (void)setExtraDrivers:(BOOL)on;
- (void)setPerformance:(BOOL)on;
@end
