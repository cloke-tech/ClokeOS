# ClokeOS: Formate mit Mehrzahlregeln (.stringsdict) setzt macapps/fndplural.m ein
s/^static void __CFStringAppendFormatCore\(CFMutableStringRef outputString, .*\) \{$/CF_EXPORT CFStringRef (*ClkPluralExpand)(CFDictionaryRef opts, CFStringRef format, va_list args);\
CFStringRef (*ClkPluralExpand)(CFDictionaryRef opts, CFStringRef format, va_list args);\
CF_EXPORT CFStringRef (*ClkCopyDesc)(CFStringRef (*copy)(void *, const void *), void *obj, const void *options);\
CFStringRef (*ClkCopyDesc)(CFStringRef (*copy)(void *, const void *), void *obj, const void *options);\
&\
    CFStringRef clkPlural = !ClkPluralExpand ? NULL : ClkPluralExpand(formatOptions, formatString, args);\
    if (clkPlural) { CFStringAppend(outputString, clkPlural); CFRelease(clkPlural); return; }/

# %@ mit Sprache: Zahlen mit Tausendertrenner und Komma (macapps/fndprint.m)
s/^( +)str = copyDescFunc\((values\[specs\[curSpec\]\.mainArgNum\]\.value\.pointerValue), formatOptions\);$/\1str = ClkCopyDesc ? ClkCopyDesc(copyDescFunc, \2, formatOptions) : copyDescFunc(\2, formatOptions);/
