# ClokeOS: -init darf ein anderes Objekt liefern (Logic Pros Dokumentklasse tut es): "[self init];" warf das Ergebnis weg und
# die Methode arbeitete mit dem freigegebenen alten self weiter (Absturz in objc_msgSend, isa == 0). Wie bei Apple: self = [self init].
s/^( *)\[self init\];/\1self = [self init];/
# Änderungsstand: siehe appkit/documents.m. Die Gruppe öffnet der NSUndoManager selbst; gezählt wird, wenn die äußerste geschlossen ist
/^- \(NSUndoManager \*\) undoManager \{$/,/^\}$/{
s/^        \[self setUndoManager: \[NSUndoManager new\]\];$/        [self setUndoManager: [[NSUndoManager new] autorelease]];/
/^        \[_undoManager beginUndoGrouping\];$/d
}
s/NSUndoManagerWillCloseUndoGroupNotification/@"NSUndoManagerDidCloseUndoGroupNotification"/
