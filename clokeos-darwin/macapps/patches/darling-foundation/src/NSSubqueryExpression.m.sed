# SUBQUERY ohne äußere Variablen: ohne Wörterbuch blieb die Laufvariable leer und nichts passte
s/^    NSString \*variable = \[self variable\];$/&\
    if (context == nil)\
        context = [NSMutableDictionary dictionary];/
