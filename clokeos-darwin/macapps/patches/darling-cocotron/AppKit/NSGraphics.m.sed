# ClokeOS: NSDrawWhiteBezel (Rahmen von Textfeldern und "bezeled" Textzellen, auch Logic Pros Inspektor-Popups) füllte immer mit Weiß: im Dunkelmodus
# stand dann helle Schrift auf weißem Feld. textBackgroundColor ist hell Weiß wie bisher, dunkel das dunkle Feld (appearance.m).
/^void NSDrawWhiteBezel\(/,/^}/s/\[NSColor whiteColor\]/[NSColor textBackgroundColor]/
