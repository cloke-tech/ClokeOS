# ClokeOS: opacity ist float (siehe include/QuartzCore/CALayer.h.sed)
s/^- \(CGFloat\) opacity \{$/- (float) opacity {/
s/^- \(void\) setOpacity: \(CGFloat\) value \{$/- (void) setOpacity: (float) value {/
