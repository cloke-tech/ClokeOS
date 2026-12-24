# ClokeOS: Hilfetexte in den Farben des Erscheinungsbilds (appkit/searchfield.m), höchstens so breit, dass sie auf den Schirm passen
s/^@implementation NSToolTipWindow$/void ClkStyleToolTip(NSWindow *w, NSTextField *t);\
&/
s/^- \(void\) orderFront: \(id\) sender \{$/&\
    ClkStyleToolTip(self, _textField);/
