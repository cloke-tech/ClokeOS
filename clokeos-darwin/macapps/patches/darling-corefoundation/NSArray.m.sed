# removeObjectsInRange: mit leerem Bereich am Anfang: idx (-1) wurde vorzeichenlos verglichen und entfernte Index -1 (Ausnahme; Logic Pros Smart Controls)
s/^    for \(NSInteger idx = NSMaxRange\(range\) - 1; idx >= range\.location; idx--\)$/    for (NSInteger idx = (NSInteger) NSMaxRange(range) - 1; idx >= (NSInteger) range.location; idx--)/
# exchangeObjectAtIndex:withObjectAtIndex:: nur das erste Objekt wurde festgehalten; das zweite gab schon das erste Ersetzen frei, danach stand ein
# totes Objekt im Array (Absturz, sobald nur das Array es hielt)
s/^    id obj2 = \[self objectAtIndex:idx2\];$/    id obj2 = [[self objectAtIndex:idx2] retain];/
s/^    \[self replaceObjectAtIndex:idx1 withObject:obj2\];$/&\
    [obj2 release];/
