# Cocoa-Fehlercodes beim Lesen; Schreiben steht in macapps/fndcopy.m
s/^BOOL _NSWriteBytesToFile\(/extern NSError *_ClkFileError(int e, BOOL reading, id where);\
static __attribute__((unused)) BOOL darling_NSWriteBytesToFile(/
s/^void \*_NSReadBytesFromFile\(/extern NSError *_ClkFileError(int e, BOOL reading, id where);\
&/
s/\*err = \[NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:.*$/*err = _ClkFileError(errno, YES, path);/
s/\*err = \[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoPermissionError userInfo:.*$/*err = _ClkFileError(EISDIR, YES, path);/
