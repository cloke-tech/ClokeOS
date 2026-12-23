# ClokeOS: lineFragmentPadding zählte links doppelt: hier und im Setzer (NSTypesetter_concrete). Wie bei Apple liefert der Behälter die Zeile ohne
# Rand; der Text begann sonst um den Rand zu weit rechts (Logic Pros Wertefelder im Inspektor).
/^- \(NSRect\) lineFragmentRectForProposedRect: /,/^\}$/{
/^    r\.origin\.x \+= _lineFragmentPadding;$/d
/^    r\.size\.width -= _lineFragmentPadding;$/d
}
