# ClokeOS: Formate mit Mehrzahlregeln (.stringsdict) setzt macapps/fndplural.m ein
s/^static void __CFStringAppendFormatCore\(CFMutableStringRef outputString, .*\) \{$/CF_EXPORT CFStringRef (*ClkPluralExpand)(CFDictionaryRef opts, CFStringRef format, va_list args);\
CFStringRef (*ClkPluralExpand)(CFDictionaryRef opts, CFStringRef format, va_list args);\
&\
    CFStringRef clkPlural = !ClkPluralExpand ? NULL : ClkPluralExpand(formatOptions, formatString, args);\
    if (clkPlural) { CFStringAppend(outputString, clkPlural); CFRelease(clkPlural); return; }/
