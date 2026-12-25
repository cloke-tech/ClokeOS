# getObjectValue:forString:errorDescription: reichte einen nicht belegten Bereich weiter. Die Zahl muss die ganze Zeichenkette füllen (wie bei Apple).
s/^    NSRange r;$/    NSRange r = NSMakeRange(0, [string length]);/
s/^    BOOL success = \[self getObjectValue:obj forString:string range:&r error:&error\];$/    id value = nil;\
    BOOL success = [self getObjectValue:\&value forString:string range:\&r error:\&error];\
    if (success \&\& r.length != [string length]) {\
        success = NO;\
        error = [NSError errorWithDomain:NSCocoaErrorDomain code:2048 userInfo:nil];\
    }\
    if (success \&\& obj != NULL) *obj = value;/
