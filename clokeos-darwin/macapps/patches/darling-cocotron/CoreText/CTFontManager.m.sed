# ClokeOS: CTFontManagerRegisterFontsForURL trägt die Schriftdatei in Onyx2Ds fontconfig-Konfiguration ein (dieselbe, aus der
# +[NSFont fontWithName:size:] sucht). Logic Pro registriert so seine eigenen Schriften (MACore/Resources/*.ttf, z. B. für die
# Transportanzeige); als Platzhalter (false) blieb die Schrift nil, und Logic warf beim Öffnen eines Projekts eine Ausnahme.
# fontconfig und Onyx2D werden über dlsym gefunden (beide sind in jedem AppKit-Prozess geladen), CoreText bindet sie nicht.
s/^(#import <CoreText\/CTFontManager.h>)$/\1\n#include <dlfcn.h>\n#include <limits.h>\n#include <pthread.h>\n#include <unistd.h>\nstatic bool clk_register_font(CFURLRef url, bool add, CFErrorRef *error) {\n    char path[PATH_MAX];\n    if (url == NULL || !CFURLGetFileSystemRepresentation(url, true, (UInt8 *) path, sizeof path))\n        return false;\n    void *(*shared)(void) = (void *(*)(void)) dlsym(RTLD_DEFAULT, "O2FontSharedFontConfig");\n    int (*addFile)(void *, const unsigned char *) = (int (*)(void *, const unsigned char *)) dlsym(RTLD_DEFAULT, "FcConfigAppFontAddFile");\n    if (!add)\n        return true;   \/* Abmelden kennt fontconfig nicht; die Schrift bleibt bis zum Prozessende *\/\n    if (shared == NULL || addFile == NULL)\n        return false;\n    static CFMutableSetRef known;   \/* schon angemeldete Dateien *\/\n    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;\n    CFStringRef key = CFStringCreateWithFileSystemRepresentation(NULL, path);\n    pthread_mutex_lock(\&lock);\n    if (known == NULL) known = CFSetCreateMutable(NULL, 0, \&kCFTypeSetCallBacks);\n    CFIndex code = access(path, R_OK) != 0 ? 101 : CFSetContainsValue(known, key) ? 105 : addFile(shared(), (const unsigned char *) path) ? 0 : 103;\n    if (code == 0) CFSetAddValue(known, key);\n    pthread_mutex_unlock(\&lock);\n    CFRelease(key);\n    if (code \&\& error) *error = CFErrorCreate(NULL, CFSTR("com.apple.CoreText.CTFontManagerErrorDomain"), code, NULL);\n    return code == 0;\n}/
/^bool CTFontManagerRegisterFontsForURL\(CFURLRef fontURL, CTFontManagerScope scope, CFErrorRef \* error\)$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$/    if (error) *error = NULL;/
s/^    return false;$/    return clk_register_font(fontURL, true, error);/
}
/^bool CTFontManagerUnregisterFontsForURL\(CFURLRef fontURL, CTFontManagerScope scope, CFErrorRef \* error\)$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$/    if (error) *error = NULL;/
s/^    return false;$/    return clk_register_font(fontURL, false, error);/
}
