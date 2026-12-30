# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSMatrix)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
# ClokeOS: Zellen schalten selbst um und schicken die Aktion (appkit/tracking.m); die gewählte Zelle steht vorher fest. Ein Doppelklick schickt
# danach nur noch eine eigene doubleAction.
/^- \(BOOL\) _mouseDownHighlight: \(NSEvent \*\) event \{$/,/^\}$/{
s/^            int currentState = \[cell state\];$/            NSInteger before = _selectedIndex;/
/^            int nextState = \[cell nextState\];$/d
s/^            result = YES;$/            _selectedIndex = _keyCellIndex = [_cells indexOfObjectIdenticalTo: cell];/
/^            \[cell setState: nextState\];$/d
/^                _selectedIndex = \[_cells indexOfObjectIdenticalTo: cell\];$/d
/^                _keyCellIndex = _selectedIndex;$/d
s/^            if \(\[cell trackMouse: lastMouse$/            [self unlockFocus]; \/* die Aktion kann ein Fenster öffnen *\/\
&/
s/^                \[cell highlight: NO withFrame: cellFrame inView: self\];$/                [self lockFocus];\
&/
s/^                \[cell setState: currentState\];$/                _selectedIndex = before;/
s/^    return result;$/    return [event clickCount] == 2 \&\& [self doubleAction] != NULL;/
}
/^- \(BOOL\) _mouseDownTrack: \(NSEvent \*\) event \{$/,/^\}$/{
s/^        if \(\[cell trackMouse: event$/        _selectedIndex = _keyCellIndex = [_cells indexOfObjectIdenticalTo: cell];\
        [self unlockFocus];\
        [cell trackMouse: event/
s/^                    untilMouseUp: YES\]\) \{$/                    untilMouseUp: YES];\
        [self lockFocus];/
/^            \[self selectCell: cell\];$/,/^        \}$/d
/^            \[cell setState: \[cell nextState\]\];$/d
/^        result = YES;$/d
s/^    return result;$/    return [event clickCount] == 2 \&\& [self doubleAction] != NULL;/
}
# ClokeOS: Pfeiltasten (appkit/tracking.m), alles andere geht an den nächsten Responder statt zu verschwinden (Test brk)
/^- \(void\) keyDown: \(NSEvent \*\) event \{$/,/^\}$/s/^    \[self interpretKeyEvents: .*$/    extern BOOL ClkMatrixKey(NSMatrix *, NSEvent *);\
    if (!ClkMatrixKey(self, event))\
        [super keyDown: event];/
