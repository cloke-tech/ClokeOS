# Darling-Fehler: -initWithTitle:action:keyEquivalent: setzte keinen Modifikator, Apple setzt dort ⌘
# (NSEventModifierFlagCommand). Kürzel wie "q" galten so ohne ⌘, und Menüs zeigten "Q" statt "⌘Q".
# Aus Nibs gelesene Einträge bringen ihre eigene Maske mit und bleiben unberührt.
/^- initWithTitle: \(NSString \*\) title$/,/^}/ s/^    _keyEquivalentModifierMask = 0;$/    _keyEquivalentModifierMask = NSCommandKeyMask;/
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSMenuItem)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
