# ClokeOS: opacity ist float (siehe include/QuartzCore/CALayer.h.sed)
s/^- \(CGFloat\) opacity \{$/- (float) opacity {/
s/^- \(void\) setOpacity: \(CGFloat\) value \{$/- (void) setOpacity: (float) value {/
# Vorgaben wie am Mac: nicht deckend; ohne Unterebenen liefert sublayers nil
s/^    _opaque = YES;$/    _opaque = NO;/
s/^    return _sublayers;$/    return [_sublayers count] ? _sublayers : nil;/
# Standardübergänge legt macapps/appkit/caanim.m an (nur außerhalb von Ansichtsebenen)
s/^    if \(animation == nil \&\& !\[CATransaction disableActions\]\) \{$/    if (0) {/
# Wird die Oberebene freigegeben, zeigten ihre Unterebenen weiter auf sie
s/^    \[_animations release\];$/    [_animations release];\
    for (CALayer *l in _sublayers) if (l->_superlayer == self) l->_superlayer = nil;/
s/^    \[_sublayers release\];$/    [_sublayers autorelease];/
