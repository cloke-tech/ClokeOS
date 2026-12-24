# nil im Text ist hier NSNull: als "nil" ausgeben
s/^    if \(constantValue == nil\)$/    if (constantValue == nil || [constantValue isKindOfClass:NSClassFromString(@"NSNull")])/
