// SettingsKit.h - ClokeOS: was sich die Seiten der Einstellungen teilen (Farben, Schrift, Karten, Zeilen); nur innerhalb des Programms.
// Eine Seite ist eine Kategorie von SettingsView und besteht aus Karten, eine Karte aus Zeilen: [self card:@[ [self switchRow:…], … ] at:y].
// Geladen wird in loadPane:, gezeichnet nur, was schon da ist.
#import "SettingsView.h"
#import "SettingsData.h"
#import "CLGlass.h"
#import "CLRegion.h"
#import "CLIcons.h"
#import "CLSymbols.h"
#import "RunTool.h"

// Maße wie in den Dienstprogrammen (apps/UtilityKit)
#define TB_H 52
#define SIDE_W 226
#define PAD 22
#define INSET 14        // Text in einer Karte
#define ROW_MIN 40
#define CARD_R 12
#define LINE_SCROLL 24

#define T(key) NSLocalizedString(key, @"")

typedef void (^HitBlock)(NSPoint p, BOOL dragging);
typedef void (^DrawBlock)(NSRect r);

#pragma GCC visibility push(hidden)
BOOL darkNow(void);
unsigned glassNow(void);            // Zustand für CLGlass im jetzigen Erscheinungsbild
NSColor *fixed(int r, int g, int b);
NSColor *rgba(int r, int g, int b, CGFloat a);
NSColor *ink(void);                 // Schrift
NSColor *soft(void);                // Werte, erklärender Text
NSColor *faint(void);               // Nebenzeilen
NSColor *content(void);             // Fläche rechts
NSColor *side(void);                // Seitenleiste
NSColor *surface(void);             // Karten
NSColor *hair(void);                // Trennlinien
NSColor *trough(void);              // leere Balken und Regler
NSColor *good(void);
NSColor *bad(void);
NSColor *accent(void);
int accentValue(void);
typedef struct { int value; int r, g, b; } SettingsAccent;
extern const SettingsAccent accents[8];
NSFont *font(NSString *name, CGFloat size);
NSDictionary *attrs(NSString *face, CGFloat size, NSColor *color);
NSString *fitted(NSString *text, NSDictionary *a, CGFloat width);
NSArray *wrapped(NSString *text, NSDictionary *a, CGFloat width);
NSImage *image(NSString *name);
// ein Bild, das r füllt, mit runden Ecken (img nil: nur die Fläche); radius höchstens 16
void drawPicture(NSImage *img, NSRect r, CGFloat radius, NSColor *empty);
// Bilddatei auf höchstens side Punkte verkleinert, aus jedem Faden; gehört dem Aufrufer
NSImage *newSmallCopy(NSString *path, CGFloat side);
void fillRounded(NSRect r, CGFloat radius, NSColor *color);
NSString *byteString(double bytes);
// Befehl als root; Verwalter brauchen kein Kennwort, bei allen anderen scheitert er
NSArray *asAdmin(NSArray *argv);
void ckEndSession(const char *kind, BOOL ask);  // "restart", "recovery": Neustart über die Menüleiste, mit oder ohne Rückfrage
NSString *clokeVersionString(void);
// ein Eintrag für itemRow: und userRow: @[Titel, ob als Taste, Block]; der Block wird kopiert, ohne ARC läge er sonst auf dem Stapel
NSArray *action(NSString *title, BOOL button, void (^block)(void));
#pragma GCC visibility pop

@interface SettingsView (Rows)
- (CGFloat)cardWidth;
- (void)hit:(NSRect)r block:(HitBlock)block;
- (NSDictionary *)row:(CGFloat)height draw:(DrawBlock)draw;
- (void)drawLabel:(NSString *)label sub:(NSString *)sub in:(NSRect)r code:(BOOL)code;
- (NSDictionary *)valueRow:(NSString *)label value:(NSString *)value;
- (NSDictionary *)textRow:(NSString *)string;
- (NSDictionary *)progressRow:(NSString *)label value:(double)value;
- (NSDictionary *)switchRow:(NSString *)label sub:(NSString *)sub on:(BOOL)on toggle:(void (^)(BOOL on))toggle;
- (NSDictionary *)switchRow:(NSString *)label sub:(NSString *)sub code:(BOOL)code dot:(NSColor *)dot
                         on:(BOOL)on enabled:(BOOL)enabled toggle:(void (^)(BOOL on))toggle;
- (NSDictionary *)sliderRow:(NSString *)label value:(CGFloat)value change:(void (^)(CGFloat v, BOOL dragging))change;
- (NSDictionary *)sliderRow:(NSString *)label low:(NSString *)low high:(NSString *)high value:(CGFloat)value
                     change:(void (^)(CGFloat v, BOOL dragging))change;
- (NSDictionary *)popupRow:(NSString *)label items:(NSArray *)items selected:(NSUInteger)selected pick:(void (^)(NSUInteger i))pick;
- (NSDictionary *)popupRow:(NSString *)label sub:(NSString *)sub items:(NSArray *)items selected:(NSUInteger)selected pick:(void (^)(NSUInteger i))pick;
// title rechts wie bei einer Auswahl, menu baut beim Druck das Menü (für Untermenüs)
- (NSDictionary *)menuRow:(NSString *)label sub:(NSString *)sub title:(NSString *)title menu:(NSMenu *(^)(void))menu;
- (NSMenuItem *)addTo:(NSMenu *)menu title:(NSString *)title on:(BOOL)on action:(void (^)(void))action;
- (NSDictionary *)buttonRow:(NSString *)title note:(NSString *)note action:(void (^)(void))action;
- (NSDictionary *)buttonRow:(NSString *)title note:(NSString *)note primary:(BOOL)primary action:(void (^)(void))action;
// Name links, rechts Knöpfe @[ Titel, @(gefüllt), Block ]; icon nil oder ein Bild
- (NSDictionary *)itemRow:(NSString *)name sub:(NSString *)sub icon:(NSImage *)icon actions:(NSArray *)actions;
// führt zu einer Unterseite: Kachel, Name, was dort gilt, Pfeil
- (NSDictionary *)pageRow:(NSString *)page value:(NSString *)value;
- (CGFloat)control:(NSString *)title button:(BOOL)button right:(CGFloat)right mid:(CGFloat)mid action:(void (^)(void))action;
- (CGFloat)card:(NSArray *)rows at:(CGFloat)y;
- (CGFloat)title:(NSString *)text at:(CGFloat)y;
- (CGFloat)lead:(NSString *)text at:(CGFloat)y;
- (CGFloat)noticeAt:(CGFloat)y;     // _message als Karte, falls es eine gibt
// ein Werkzeug als root starten; scheitert es, steht der Grund als Meldung auf der Seite, und die Seite lädt neu
- (void)admin:(NSArray *)argv done:(void (^)(BOOL ok))done;
- (void)setMessage:(NSString *)message;
// eine Zeile der Datei, die der Compositor liest (Tastatur, Maus, Zeiger); standard entfernt sie
- (void)setArgon:(NSString *)key to:(NSString *)value standard:(NSString *)standard;
@end

@interface SettingsView (Pages)
- (void)loadPane:(NSString *)pane;
- (NSArray *)pageInfo:(NSString *)pane;      // @[ Kennung, Name, Zeichen, Kachelfarbe, übergeordnete Seite, Suchwörter ]
@end

// PowerPanes.m
@interface SettingsView (PowerPanes)
- (void)loadPower;
- (CGFloat)drawPowerAt:(CGFloat)y;
- (CGFloat)drawLockAt:(CGFloat)y;
@end

// DiscPane.m
@interface SettingsView (DiscPane)
- (void)loadDiscs;
- (CGFloat)drawDiscsAt:(CGFloat)y;
@end

// LookPanes.m
@interface SettingsView (LookPanes)
- (CGFloat)drawAppearanceAt:(CGFloat)y;
- (CGFloat)drawAccessibilityAt:(CGFloat)y;
- (NSArray *)clockRows;
- (CGFloat)drawMenuBarAt:(CGFloat)y;
- (CGFloat)drawDockAt:(CGFloat)y;
- (void)loadWallpapers;
- (CGFloat)drawWallpaperAt:(CGFloat)y;
@end

// InputPanes.m
@interface SettingsView (InputPanes)
- (CGFloat)drawKeyboardAt:(CGFloat)y;
- (CGFloat)drawMouseAt:(CGFloat)y;
- (void)loadFingers;
- (CGFloat)drawPasswordAt:(CGFloat)y;
@end

// RegionPane.m
@interface SettingsView (RegionPane)
- (NSMenu *)menu:(NSString *)title entries:(NSArray *)all;
- (CGFloat)drawLanguageAt:(CGFloat)y;
- (void)shareLanguage;
- (CGFloat)drawLayoutsAt:(CGFloat)y;
@end

// ColorPane.m
@interface SettingsView (ColorPane)
- (void)loadColor;                          // was der Compositor je Bildschirm aufgehoben hat
- (CGFloat)drawColorAt:(CGFloat)y;
@end

// BluetoothPane.m
NSString *CKBluetoothTitle(void);       // Name des Geräts, dessen Seite offen ist
@interface SettingsView (BluetoothPane)
- (void)loadBluetooth;
- (void)bluetoothWatch:(NSNotification *)n;
- (CGFloat)drawBluetoothAt:(CGFloat)y;
- (CGFloat)drawDeviceAt:(CGFloat)y;
@end

// GeneralPanes.m
@interface SettingsView (GeneralPanes)
- (CGFloat)drawGeneralAt:(CGFloat)y;
- (CGFloat)drawAboutAt:(CGFloat)y;
- (void)loadStorage;
- (CGFloat)drawStorageAt:(CGFloat)y;
- (void)loadClock;
- (CGFloat)drawClockAt:(CGFloat)y;
- (void)loadSharing;
- (CGFloat)drawSharingAt:(CGFloat)y;
- (void)loadLoginItems;
- (CGFloat)drawLoginItemsAt:(CGFloat)y;
@end
