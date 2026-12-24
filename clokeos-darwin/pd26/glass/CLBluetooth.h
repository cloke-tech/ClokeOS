// CLBluetooth.h - ClokeOS: was der Bluetooth-Dienst (pd26/bluetooth/api.c) weiß, für Einstellungen, Kontrollzentrum und Menüleiste
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif
extern NSString *const CLBluetoothChanged;          // Nachricht im Programm, auf dem Hauptfaden
void CLBluetoothStart(void);                        // verbinden, mehrfach aufrufbar; meldet sich nach einem Neustart des Dienstes wieder an
NSDictionary *CLBluetoothState(void);               // der ganze Zustand, leer ohne Dienst
BOOL CLBluetoothUsable(void);                       // es gibt einen Sender, und er kann klassisches Bluetooth
BOOL CLBluetoothPower(void);
void CLBluetoothSend(NSString *command);
NSArray *CLBluetoothDevices(void);                  // verbundene zuerst, dann gekoppelte, dann die in der Nähe
NSDictionary *CLBluetoothDevice(NSString *ident);
NSString *CLBluetoothName(NSDictionary *device);    // ohne Namen die Art oder die Adresse
NSString *CLBluetoothSymbol(NSDictionary *device);  // Zeichen für CLDrawSymbol
int CLBluetoothLevel(NSDictionary *device);         // Akku: der niedrigste Stand der Ohrhörer, -1 unbekannt
NSString *CLBluetoothStatus(NSDictionary *device);  // "Verbunden · 80 %", "Wird verbunden …", ein Fehler
// Geräuschmodi in der Reihenfolge der Anzeige: @[ @[ @(Modus), Name, Zeichen ], … ], nur was das Gerät kann
NSArray *CLBluetoothModes(NSDictionary *device);
NSArray *CLBluetoothSpatial(NSDictionary *device);  // ebenso für den Raumklang
#ifdef __cplusplus
}
#endif
