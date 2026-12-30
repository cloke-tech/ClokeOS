// ControlCenter.h - Kontrollzentrum von ClokeOS: WLAN, Bluetooth, Dunkelmodus, Bildschirmfoto, Helligkeit, Lautstärke
// Copyright (c) 2026 cloke-tech, MIT

#import <AppKit/AppKit.h>

@interface ControlCenter : NSObject
+ (ControlCenter *)shared;
- (void)toggle;
- (BOOL)isOpen;
- (void)close;
@end

BOOL CCDarkMode(void);
BOOL CCWindowsLayout(void);     // NT-Modus
