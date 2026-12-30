// LevelHUD.h - Regler für den eingebauten Bildschirm: gemeinsames Zeichnen und die Einblendung für die Helligkeitstasten
// Copyright (c) 2026 cloke-tech, MIT

#import <AppKit/AppKit.h>

// die Helligkeit hat sich geändert oder ein regelbarer Bildschirm ist dazugekommen (im Programm, Hauptfaden)
extern NSString *const PanelLevelChangedNotification;

@interface LevelHUD : NSObject
+ (void)start;      // beobachtet den Bildschirm; an Rechnern ohne regelbaren Bildschirm passiert nichts
@end

// Schieber wie im Kontrollzentrum: helle Füllung mit Knopf auf dunkler Spur, 22 hoch
void CCDrawTrack(NSRect track, CGFloat value, BOOL dark);
void CCSunGlyph(NSPoint center, NSColor *ink);
