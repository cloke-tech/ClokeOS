# ClokeOS: wie bei Apple gespiegelt (compat-Test flipt); Zellen fremder Programme rechnen fest damit
s/^@implementation NSSlider$/&\
\
- (BOOL) isFlipped {\
    return YES;\
}/
