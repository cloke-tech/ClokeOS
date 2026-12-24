# predicateFormat nennt auch die Optionen ("ENDSWITH[c]")
s/^- \(NSString \*\)symbol$/- (NSString *)predicateFormat\
{\
    return [[self symbol] stringByAppendingString:[self _modifierString]];\
}\
\
&/
