# ClokeOS: wie bei Apple gespiegelt (compat-Test flipt); Zellen fremder Programme rechnen fest damit
/^#if 0$/,/^#endif$/d
s/^@implementation NSButton$/&\
\
- (BOOL) isFlipped {\
    return YES;\
}/
