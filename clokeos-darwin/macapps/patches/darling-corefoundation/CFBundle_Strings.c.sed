# ClokeOS: Einträge aus .stringsdict gehen vor (macapps/fndplural.m)
s/^CF_EXPORT CFStringRef CFBundleCopyLocalizedString\(CFBundleRef bundle, CFStringRef key, CFStringRef value, CFStringRef tableName\) \{$/CF_EXPORT CFStringRef (*ClkPluralLookup)(CFBundleRef bundle, CFStringRef key, CFStringRef table, CFStringRef loc);\
CFStringRef (*ClkPluralLookup)(CFBundleRef bundle, CFStringRef key, CFStringRef table, CFStringRef loc);\
&/
s/^    if \(!tableName \|\| CFEqual\(tableName, CFSTR\(""\)\)\) tableName = _CFBundleDefaultStringTableName;$/&\
    CFStringRef clkPlural = !ClkPluralLookup ? NULL : ClkPluralLookup(bundle, key, tableName, localizationName);\
    if (clkPlural) return clkPlural;/
