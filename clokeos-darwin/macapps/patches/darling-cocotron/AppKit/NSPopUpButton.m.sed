# ClokeOS: wie bei Apple gespiegelt (compat-Test flipt); Zellen fremder Programme rechnen fest damit
s/^@implementation NSPopUpButton$/&\
\
- (BOOL) isFlipped {\
    return YES;\
}/
