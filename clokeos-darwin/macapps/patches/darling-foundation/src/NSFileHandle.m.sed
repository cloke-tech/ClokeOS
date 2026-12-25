# Cocoa-Fehlercodes statt errno in der Cocoa-Domäne (macapps/fndcopy.m)
s/^static NSError \*_NSErrorWithFilePath\(int code, id path\)$/extern NSError *_ClkFileError(int e, BOOL reading, id where);\
&/
s/\*error = _NSErrorWithFilePath\(errno, \[url path\]\);/*error = _ClkFileError(errno, NO, [url path]);/
