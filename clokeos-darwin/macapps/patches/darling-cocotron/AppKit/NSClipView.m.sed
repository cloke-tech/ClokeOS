# ClokeOS: isFlipped richtet sich nach dem Inhalt. Wechselt der Inhalt, gilt die gemerkte Umrechnung nicht mehr (NSView.m.sed: ClkInvalidateTransform);
# sonst stand eine später eingesetzte Liste auf dem Kopf (zweite Spalte in Logic Pros Klangbibliothek).
/^- \(void\) setDocumentView: \(NSView \*\) view \{$/,/^\}$/s/^    \[self addSubview: view\];$/&\
    extern void ClkInvalidateTransform(NSView *v);\
    ClkInvalidateTransform(self);/
