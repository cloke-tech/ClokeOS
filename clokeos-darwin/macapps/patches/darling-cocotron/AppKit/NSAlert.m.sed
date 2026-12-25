# Der Aufbau steht in appkit/alert.m; Inhalt bis an die Oberkante, der Standardknopf ergibt sich aus der Taste
s/^    \[_window setStyleMask: NSTitledWindowMask\];$/    [_window setStyleMask: NSTitledWindowMask | (1 << 15)];/
s/^                                         styleMask: NSTitledWindowMask$/                                         styleMask: NSTitledWindowMask | (1 << 15)/
/^    \[_window setDefaultButtonCell: \[\[_buttons objectAtIndex: 0\] cell\]\];$/d
s/@"Do not show this message again"/@"Don’t ask again"/
