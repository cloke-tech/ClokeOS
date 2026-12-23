# ClokeOS: Größenänderungen kommen wie bei Apple über setFrameSize: (siehe NSView.m.sed)
/^- \(void\) setFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^- \(void\) setFrame: \(NSRect\) frame \{$/- (void) setFrameSize: (NSSize) size {/
s/^    \[super setFrame: frame\];$/    [super setFrameSize: size];/
}
