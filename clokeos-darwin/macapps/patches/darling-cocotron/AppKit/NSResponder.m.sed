# ClokeOS: am Ende der Antwortkette noResponderFor: rufen (am Mac nachgemessen, Tests rch/rck); vorher verschwand das Ereignis still
s/^    \[_nextResponder performSelector: _cmd withObject: event\];$/    if (_nextResponder != nil)\
        [_nextResponder performSelector: _cmd withObject: event];\
    else\
        [self noResponderFor: _cmd];/
