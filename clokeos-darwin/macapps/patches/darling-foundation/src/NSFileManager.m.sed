# setAttributes:ofItemAtPath: meldet Cocoa-Fehler (macapps/fndcopy.m)
s/^    NSString \*pathKey = .*$/    extern NSError *_ClkFileError(int e, BOOL reading, id where); return _ClkFileError(code, NO, path);/
/^    NSString \*underlyingError = /d
/^    NSDictionary \*userInfo = @\{ pathKey: path/d
/^    return \[NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:userInfo\];/d
