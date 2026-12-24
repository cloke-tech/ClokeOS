# predicateWithSubstitutionVariables: gewöhnliche Werte werden Konstanten (vorher ging jeder Wert, der kein NSExpression war, als nil verloren)
s/^    if \(value == \[NSNull null\] \|\| !\[value isKindOfClass:\[NSExpression class\]\]\)$/    if (value != [NSNull null] \&\& ![value isKindOfClass:[NSExpression class]])\
        return [NSExpression expressionForConstantValue:value];\
    if (value == [NSNull null])/
