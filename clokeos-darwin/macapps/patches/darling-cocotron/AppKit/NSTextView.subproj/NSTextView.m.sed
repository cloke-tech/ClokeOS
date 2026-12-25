# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSTextView)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: Ist Text markiert, gibt es keine Einfügemarke; der Zeitgeber zeichnete trotzdem alle halbe Sekunde ein leeres Rechteck und
# schickte das ganze Fenster neu.
s/^    if \(\[self shouldDrawInsertionPoint\]\)$/    if ([self shouldDrawInsertionPoint] \&\& [self selectedRange].length == 0)/
