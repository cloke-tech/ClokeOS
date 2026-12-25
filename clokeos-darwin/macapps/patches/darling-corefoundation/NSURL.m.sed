# ClokeOS: eine URL ohne Endung hat keine Pfadendung (NULL); nicht freigeben, kein Typbezeichner (Logic Pro, Ordner ohne Endung beim
# Öffnen eines Projekts: CFRelease(NULL) -> Absturz). Wird erst erreicht, seit es LaunchServices gibt (macapps/launchservices.c).
s/^(        CFStringRef extension = CFURLCopyPathExtension\(url\);)$/\1\n        if (extension == NULL)\n            return NULL;/
# ClokeOS: Lesezeichen (Bookmarks) und CFURLResourceIsReachable kommen aus macapps/cfcompat.m; Darlings Platzhalter (immer NULL/false) werden
# umbenannt. Logic Pro findet seine Klangbibliothek nur über ein Lesezeichen (Logic Pro Library.bookmark).
s/^CFDataRef CFURLCreateBookmarkDataFromFile\(/static CFDataRef clk_darling_stub_fromfile(/
s/^Boolean CFURLWriteBookmarkDataToFile\(/static Boolean clk_darling_stub_tofile(/
s/^CFURLRef CFURLCreateByResolvingBookmarkData\(/static CFURLRef clk_darling_stub_resolve(/
s/^CFDataRef CFURLCreateBookmarkData\(/static CFDataRef clk_darling_stub_create(/
s/^Boolean CFURLResourceIsReachable\(/static Boolean clk_darling_stub_reachable(/
# ClokeOS: Dateieigenschaften stehen in macapps/cfurlprops.m; Darlings Einzelabfrage bleibt für seltene Schlüssel erreichbar
s/^static CFTypeRef CFURLCreatePropertyForKey\(/__attribute__((visibility("hidden"))) CFTypeRef clk_darling_property(/
s/= CFURLCreatePropertyForKey\(/= clk_darling_property(/
s/^Boolean CFURLCopyResourcePropertyForKey\(/static __attribute__((unused)) Boolean clk_darling_copyprop(/
s/^CFDictionaryRef CFURLCopyResourcePropertiesForKeys\(/static __attribute__((unused)) CFDictionaryRef clk_darling_copyprops(/
s/^Boolean CFURLSetResourcePropertyForKey\(/static __attribute__((unused)) Boolean clk_darling_setprop(/
s/^Boolean CFURLSetResourcePropertiesForKeys\(/static __attribute__((unused)) Boolean clk_darling_setprops(/
/^- \(BOOL\)getResourceValue:/i\
- (void)removeCachedResourceValueForKey:(NSString *)key { extern void CFURLClearResourcePropertyCacheForKey(CFURLRef, CFStringRef); CFURLClearResourcePropertyCacheForKey([self _cfurl], (CFStringRef)key); }\
- (void)removeAllCachedResourceValues { extern void CFURLClearResourcePropertyCache(CFURLRef); CFURLClearResourcePropertyCache([self _cfurl]); }\
- (void)setTemporaryResourceValue:(id)value forKey:(NSString *)key { extern void CFURLSetTemporaryResourcePropertyForKey(CFURLRef, CFStringRef, CFTypeRef); CFURLSetTemporaryResourcePropertyForKey([self _cfurl], (CFStringRef)key, (CFTypeRef)value); }\

s/^    return CFURLCopyResourcePropertyForKey\(\[self _cfurl\], \(CFStringRef\)key, value, \(CFErrorRef \*\)error\);/    BOOL ok = CFURLCopyResourcePropertyForKey([self _cfurl], (CFStringRef)key, value, (CFErrorRef *)error);\
    if (value) [*value autorelease];\
    if (!ok \&\& error) [*error autorelease];\
    return ok;/
