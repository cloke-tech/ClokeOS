# ClokeOS: Cocotron schrieb die Schriftstärken als Bitmuster in double-Konstanten; das sind riesige Zahlen statt -0.8 … 0.62, jede Stärke außer
# Regular galt damit als fett (Test attt)
s/^const NSFontWeight NSFontWeightThin = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightThin = -0.60000002384185791;/
s/^const NSFontWeight NSFontWeightLight = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightLight = -0.40000000596046448;/
s/^const NSFontWeight NSFontWeightUltraLight = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightUltraLight = -0.80000001192092896;/
s/^const NSFontWeight NSFontWeightBlack = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightBlack = 0.62000000476837158;/
s/^const NSFontWeight NSFontWeightHeavy = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightHeavy = 0.56000000238418579;/
s/^const NSFontWeight NSFontWeightSemibold = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightSemibold = 0.30000001192092896;/
s/^const NSFontWeight NSFontWeightBold = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightBold = 0.40000000596046448;/
s/^const NSFontWeight NSFontWeightMedium = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightMedium = 0.23000000417232513;/
s/^const NSFontWeight NSFontWeightRegular = 0x[0-9a-f]+;$/const NSFontWeight NSFontWeightRegular = 0;/
