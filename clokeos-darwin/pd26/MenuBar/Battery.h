// Battery.h - ClokeOS: Ladestand des Akkus für Leiste und Kontrollzentrum, aus IOKit (IOPMPowerSource wie bei macOS)
#import <AppKit/AppKit.h>

typedef struct {
    BOOL present, charging, external;   // external: am Netzteil
    int percent;
    int minutes;                        // Restzeit bis leer oder voll, 0 = unbekannt
} CKBattery;

CKBattery CKBatteryNow(void);           // höchstens alle 5 Sekunden neu gelesen
void CKDrawBattery(CKBattery b, NSRect r, NSColor *color);
