# ClokeOS: die echten Werte von macOS; Programme bringen sie fertig übersetzt mit, und libWindowServer ordnet danach (ab 101 als Ebene über allem)
s/^    kCGNormalWindowLevel,/    kCGNormalWindowLevel = 0,/
s/^    kCGFloatingWindowLevel,/    kCGFloatingWindowLevel = 3,/
s/^    kCGTornOffMenuWindowLevel,/    kCGTornOffMenuWindowLevel = 3,/
s/^    kCGMainMenuWindowLevel,/    kCGMainMenuWindowLevel = 24,/
s/^    kCGStatusWindowLevel,/    kCGStatusWindowLevel = 25,/
s/^    kCGModalPanelWindowLevel,/    kCGModalPanelWindowLevel = 8,/
s/^    kCGPopUpMenuWindowLevel,/    kCGPopUpMenuWindowLevel = 101,/
s/^    kCGScreenSaverWindowLevel,/    kCGScreenSaverWindowLevel = 1000,/
