# ClokeOS: Pfeil- und Funktionstasten tragen wie bei Apple NSFunctionKeyMask (ws/WSDisplay.m), die Tabelle kennt es nicht
s/^    flags &= ~NSNumericPadKeyMask;$/    flags \&= NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask;/
