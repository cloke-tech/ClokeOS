# removeObjectsInRange: mit leerem Bereich am Anfang: idx (-1) wurde vorzeichenlos verglichen und entfernte Index -1 (Ausnahme; Logic Pros Smart Controls)
s/^    for \(NSInteger idx = NSMaxRange\(range\) - 1; idx >= range\.location; idx--\)$/    for (NSInteger idx = (NSInteger) NSMaxRange(range) - 1; idx >= (NSInteger) range.location; idx--)/
