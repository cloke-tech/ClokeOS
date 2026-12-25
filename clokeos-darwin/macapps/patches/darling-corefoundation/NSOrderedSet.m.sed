# initWithCoder: warf das Ergebnis des Platzhalters weg, die gelesene Menge war danach "uninitialized"
s/^    \[self initWithObjects:objects count:idx\];$/    self = [self initWithObjects:objects count:idx];/
