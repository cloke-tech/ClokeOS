# ohne Optionen keine leeren Klammern ("LIKE" statt "LIKE[]")
s/^    return modifierString;$/    return [modifierString length] > 2 ? modifierString : @"";/
