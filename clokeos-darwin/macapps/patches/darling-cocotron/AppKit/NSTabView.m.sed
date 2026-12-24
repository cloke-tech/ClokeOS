# ClokeOS: Größenänderungen kommen wie bei Apple über setFrameSize: (siehe NSView.m.sed)
/^- \(void\) setFrame: \(NSRect\) frame \{$/,/^\}$/{
s/^- \(void\) setFrame: \(NSRect\) frame \{$/- (void) setFrameSize: (NSSize) size {/
s/^    \[super setFrame: frame\];$/    [super setFrameSize: size];/
}
# ClokeOS: schwache Verweise, die beim Freigeben des Ziels nil werden (appkit/weakrefs.m)
s/(^|\n)(@implementation NSTabView)$/\1void ClkWeakStore(id owner, id *slot, id value);\
\2/
s/(^|\n)( *)_(delegate|dataSource|target|windowController) = ([^;]+);/\1\2ClkWeakStore(self, (id *) \&_\3, \4);/
