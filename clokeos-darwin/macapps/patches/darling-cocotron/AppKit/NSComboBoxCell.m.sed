# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSComboBoxCell)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: endEditing: übernimmt den Text nicht mehr (NSCell.m.sed); das Feld bleibt nach der Auswahl in Bearbeitung
s/^            \[self endEditing: editor\];$/            [self setStringValue: [editor string]];/
