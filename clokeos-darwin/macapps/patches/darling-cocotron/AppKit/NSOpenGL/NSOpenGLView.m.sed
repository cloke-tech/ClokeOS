# ClokeOS: Größenänderungen kommen wie bei Apple auch direkt über setFrameSize: (siehe NSView.m.sed)
s/^- \(void\) setFrame: \(NSRect\) frame \{$/- (void) setFrameSize: (NSSize) size {\
    [super setFrameSize: size];\
    _needsReshape = YES;\
    [self update];\
}\
\
&/
