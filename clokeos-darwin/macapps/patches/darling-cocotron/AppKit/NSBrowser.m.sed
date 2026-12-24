# setDelegate: Apple wirft hier nicht: nil beim Abbau (Logics Klangbibliothek) und Delegates mit der Methodenfamilie browser:child:ofItem: sind erlaubt
/^    \/\/ check delegate validity$/,/^                                @"delegate methods"\];$/d
# Vorgaben und Nib-Schlüssel, die Cocotron nicht kennt: appkit/browser.m
/^- initWithCoder: \(NSCoder \*\) coder \{$/,/^\}$/s/^        \[self tile\];$/        [self clkSetup: keyed];/
/^- initWithFrame: \(NSRect\) frame \{$/,/^\}$/s/^    return self;$/    [self clkSetup: nil];\
    return self;/
s/^@interface NSBrowser \(Private\)$/&\
- (void) clkSetup: (NSKeyedUnarchiver *) k;/
