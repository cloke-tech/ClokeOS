/* Dateieigenschaften von URLs (getResourceValue:forKey:) und Ordnerdurchlauf (CFURLEnumerator) wie auf dem Mac. Gehört zu CoreFoundation.
 * Darlings Fassung kannte kein IsPackage, keine Dateigröße, keinen Dateityp, meldete "vom Backup ausgenommen" für alles, merkte sich Werte für
 * immer und hielt fehlende Werte für Fehler; ihr Durchlauf betrat Pakete und Unterordner auch dann, wenn der Aufrufer sie überspringen wollte
 * (Logic Pros Klangbibliothek blieb leer, weil es in jedes Marimba.patch hineinlief). Darlings Funktionen gleichen Namens sind umbenannt
 * (patches/darling-corefoundation/NSURL.m.sed). Verglichen mit dem Mac: compat-Test enm. */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFURLEnumerator.h>
#import <Foundation/NSObject.h>
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/xattr.h>
#include <unistd.h>

extern CFTypeRef clk_darling_property(CFURLRef url, CFStringRef key, CFErrorRef *error) __attribute__((visibility("hidden")));

static CFErrorRef fileError(int e, CFURLRef url, Boolean writing) {
    CFIndex code = writing ? (e == ENOENT || e == ENOTDIR ? 4 : e == EACCES || e == EPERM ? 513 : e == EEXIST ? 516 : e == EROFS ? 642 : 512) : (e == ENOENT ? 260 : e == EACCES || e == EPERM ? 257 : 256);
    CFErrorRef under = CFErrorCreate(NULL, kCFErrorDomainPOSIX, e, NULL); CFStringRef path = CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle);
    const void *k[] = { CFSTR("NSURL"), CFSTR("NSFilePath"), CFSTR("NSUnderlyingError") }, *v[] = { url, path ? path : CFSTR(""), under };
    CFDictionaryRef info = CFDictionaryCreate(NULL, k, v, 3, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); CFErrorRef r = CFErrorCreate(NULL, kCFErrorDomainCocoa, code, info);
    CFRelease(info); CFRelease(under); if (path) CFRelease(path); return r;
}

// ---- Pakete: Ordner, die sich wie eine Datei verhalten. Liste vom Mac abgelesen, dazu die Typen, die das Programm in seiner Info.plist erklärt.
static Boolean listHas(CFTypeRef list, CFStringRef s) { // Zeichenkette oder Liste, ohne Groß/klein
    if (!list) return false; if (CFGetTypeID(list) == CFStringGetTypeID()) return CFStringCompare(list, s, kCFCompareCaseInsensitive) == 0; if (CFGetTypeID(list) != CFArrayGetTypeID()) return false;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) { CFTypeRef x = CFArrayGetValueAtIndex(list, i); if (CFGetTypeID(x) == CFStringGetTypeID() && CFStringCompare(x, s, kCFCompareCaseInsensitive) == 0) return true; } return false;
}
static Boolean declaredPackage(CFStringRef ext) {
    CFBundleRef b = CFBundleGetMainBundle(); CFDictionaryRef info = b ? CFBundleGetInfoDictionary(b) : NULL; if (!info) return false;
    CFStringRef lists[] = { CFSTR("UTExportedTypeDeclarations"), CFSTR("UTImportedTypeDeclarations") };
    for (int l = 0; l < 2; l++) { CFArrayRef a = CFDictionaryGetValue(info, lists[l]); if (!a || CFGetTypeID(a) != CFArrayGetTypeID()) continue;
        for (CFIndex i = 0; i < CFArrayGetCount(a); i++) { CFDictionaryRef d = CFArrayGetValueAtIndex(a, i); if (CFGetTypeID(d) != CFDictionaryGetTypeID()) continue; CFDictionaryRef tags = CFDictionaryGetValue(d, CFSTR("UTTypeTagSpecification")); if (!tags || CFGetTypeID(tags) != CFDictionaryGetTypeID() || !listHas(CFDictionaryGetValue(tags, CFSTR("public.filename-extension")), ext)) continue;
            CFTypeRef up = CFDictionaryGetValue(d, CFSTR("UTTypeConformsTo")); if (listHas(up, CFSTR("com.apple.package")) || listHas(up, CFSTR("com.apple.bundle"))) return true; } }
    CFArrayRef docs = CFDictionaryGetValue(info, CFSTR("CFBundleDocumentTypes")); if (docs && CFGetTypeID(docs) == CFArrayGetTypeID())
        for (CFIndex i = 0; i < CFArrayGetCount(docs); i++) { CFDictionaryRef d = CFArrayGetValueAtIndex(docs, i); if (CFGetTypeID(d) != CFDictionaryGetTypeID()) continue; CFTypeRef p = CFDictionaryGetValue(d, CFSTR("LSTypeIsPackage")); if (p && CFGetTypeID(p) == CFBooleanGetTypeID() && CFBooleanGetValue(p) && listHas(CFDictionaryGetValue(d, CFSTR("CFBundleTypeExtensions")), ext)) return true; }
    return false;
}
static Boolean extIsPackage(CFStringRef ext) {
    static CFSetRef known; static CFMutableDictionaryRef seen; static dispatch_once_t once; static dispatch_queue_t q;
    dispatch_once(&once, ^{ const char *l[] = { "app", "bundle", "plugin", "kext", "rtfd", "pkg", "mpkg", "prefpane", "qlgenerator", "mdimporter", "xpc", "appex", "logicx", "band", "patch", "photoslibrary", "xcodeproj", "xcworkspace", "playground", "pages", "key", "numbers", "sparsebundle", "dsym", "scptd", "wdgt", "saver", "aplibrary", "tvlibrary", "musiclibrary", "download", "nib", "storyboardc", "docset", "workflow", "action", "systemextension", "dext", "pluginkit", "service" };
        CFMutableSetRef s = CFSetCreateMutable(NULL, 0, &kCFTypeSetCallBacks); for (size_t i = 0; i < sizeof l / sizeof *l; i++) { CFStringRef x = CFStringCreateWithCString(NULL, l[i], kCFStringEncodingASCII); CFSetAddValue(s, x); CFRelease(x); }
        known = s; seen = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); q = dispatch_queue_create("clk.packages", NULL); });
    CFMutableStringRef low = CFStringCreateMutableCopy(NULL, 0, ext); CFStringLowercase(low, NULL); __block Boolean r = CFSetContainsValue(known, low);
    if (!r) dispatch_sync(q, ^{ CFBooleanRef v = CFDictionaryGetValue(seen, low); if (!v) { v = declaredPackage(low) ? kCFBooleanTrue : kCFBooleanFalse; CFDictionarySetValue(seen, low, v); } r = v == kCFBooleanTrue; });
    CFRelease(low); return r;
}
static Boolean nameIsPackage(const char *name) {
    const char *dot = strrchr(name, '.'); if (!dot || dot == name || !dot[1]) return false; CFStringRef e = CFStringCreateWithFileSystemRepresentation(NULL, dot + 1); if (!e) return false; Boolean r = extIsPackage(e); CFRelease(e); return r;
}
Boolean ClkPathIsPackage(const char *path) { struct stat s; if (!path || lstat(path, &s) || !S_ISDIR(s.st_mode)) return false; const char *n = strrchr(path, '/'); return nameIsPackage(n ? n + 1 : path); } // auch für AppKit

// ---- einzelne Eigenschaften
static CFTypeRef num(long long v) { return CFNumberCreate(NULL, kCFNumberLongLongType, &v); }
static CFTypeRef flag(Boolean b) { return CFRetain(b ? kCFBooleanTrue : kCFBooleanFalse); }
static CFTypeRef date(struct timespec t) { return CFDateCreate(NULL, t.tv_sec + t.tv_nsec / 1e9 - kCFAbsoluteTimeIntervalSince1970); }
static CFStringRef str(const char *s) { return CFStringCreateWithFileSystemRepresentation(NULL, s); }
static CFStringRef typeForExt(CFStringRef ext) {
    static CFStringRef (*f)(CFStringRef, CFStringRef, CFStringRef); static CFStringRef *cls; static dispatch_once_t once;
    dispatch_once(&once, ^{ void *h = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/LaunchServices", RTLD_LAZY | RTLD_LOCAL); if (h) { f = dlsym(h, "UTTypeCreatePreferredIdentifierForTag"); cls = dlsym(h, "kUTTagClassFilenameExtension"); } });
    return f && cls && ext ? f(*cls, ext, NULL) : NULL;
}
static CFStringRef typeId(CFURLRef url, const struct stat *s, const char *name, CFStringRef ext) {
    if (S_ISLNK(s->st_mode)) return CFRetain(CFSTR("public.symlink"));
    if (S_ISDIR(s->st_mode)) {
        static const char *const t[][2] = { { "app", "com.apple.application-bundle" }, { "rtfd", "com.apple.rtfd" }, { "bundle", "com.apple.generic-bundle" }, { "framework", "com.apple.framework" }, { "logicx", "com.apple.logicx.project" } };
        if (ext) for (size_t i = 0; i < sizeof t / sizeof *t; i++) { CFStringRef x = CFStringCreateWithCString(NULL, t[i][0], kCFStringEncodingASCII); Boolean hit = CFStringCompare(ext, x, kCFCompareCaseInsensitive) == 0; CFRelease(x); if (hit) return CFStringCreateWithCString(NULL, t[i][1], kCFStringEncodingASCII); }
        if (!nameIsPackage(name)) return CFRetain(CFSTR("public.folder")); CFStringRef r = typeForExt(ext); return r ? r : CFRetain(CFSTR("com.apple.package"));
    }
    if (!S_ISREG(s->st_mode)) return CFRetain(CFSTR("public.item")); CFStringRef r = name[0] == '.' && !strchr(name + 1, '.') ? NULL : typeForExt(ext); if (r) return r;
    return CFRetain(!ext && (s->st_mode & 0111) ? CFSTR("public.unix-executable") : CFSTR("public.data"));
}
static CFTypeRef volumeValue(CFStringRef key, const char *path) {
    struct statfs v; if (statfs(path, &v)) return NULL; const char *mn = v.f_mntonname, *last = strrchr(mn, '/'); Boolean root = !strcmp(mn, "/");
#define K(x) CFEqual(key, CFSTR("NSURLVolume" x))
    if (K("NameKey") || K("LocalizedNameKey")) return root ? CFRetain(CFSTR("ClokeOS")) : (CFTypeRef) str(last ? last + 1 : mn);
    if (K("TotalCapacityKey")) return num((long long) v.f_blocks * v.f_bsize); if (K("AvailableCapacityKey") || K("AvailableCapacityForImportantUsageKey") || K("AvailableCapacityForOpportunisticUsageKey")) return num((long long) v.f_bavail * v.f_bsize);
    if (K("ResourceCountKey")) return num((long long) v.f_files - v.f_ffree); if (K("LocalizedFormatDescriptionKey") || K("TypeNameKey")) return str(v.f_fstypename); if (K("MountFromLocationKey")) return str(v.f_mntfromname); if (K("URLKey")) return CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *) mn, strlen(mn), true);
    if (K("IsLocalKey")) return flag((v.f_flags & MNT_LOCAL) != 0); if (K("IsReadOnlyKey")) return flag((v.f_flags & MNT_RDONLY) != 0); if (K("IsBrowsableKey")) return flag(!(v.f_flags & MNT_DONTBROWSE)); if (K("IsRootFileSystemKey") || K("IsInternalKey")) return flag(root); if (K("IsEjectableKey") || K("IsRemovableKey")) return flag(!root && (v.f_flags & MNT_LOCAL)); if (K("IsAutomountedKey")) return flag((v.f_flags & MNT_AUTOMOUNTED) != 0); if (K("IsJournalingKey") || K("SupportsJournalingKey")) return flag((v.f_flags & MNT_JOURNALED) != 0 || !strncmp(v.f_fstypename, "ext", 3));
    if (K("SupportsCaseSensitiveNamesKey")) return flag(pathconf(path, _PC_CASE_SENSITIVE) == 1); if (K("SupportsSymbolicLinksKey") || K("SupportsHardLinksKey") || K("SupportsSparseFilesKey")) return flag(strncmp(v.f_fstypename, "msdos", 5) && strcmp(v.f_fstypename, "exfat")); if (K("SupportsCasePreservedNamesKey") || K("SupportsVolumeSizesKey") || K("SupportsRootDirectoryDatesKey") || K("SupportsAdvisoryFileLockingKey")) return flag(true);
    if (K("SupportsPersistentIDsKey") || K("SupportsZeroRunsKey") || K("SupportsRenamingKey") || K("SupportsExtendedSecurityKey") || K("SupportsFileCloningKey") || K("SupportsSwapRenamingKey") || K("SupportsExclusiveRenamingKey") || K("SupportsCompressionKey") || K("IsEncryptedKey") || K("SupportsImmutableFilesKey") || K("SupportsAccessPermissionsKey") || K("SupportsFileProtectionKey")) return flag(false);
    if (K("IdentifierKey")) return CFDataCreate(NULL, (const UInt8 *) &v.f_fsid, sizeof v.f_fsid); return NULL;
#undef K
}
// true: Schlüssel ausgewertet (value darf NULL sein: die Datei hat diesen Wert nicht); false: Fehler
static Boolean property(CFURLRef url, CFStringRef key, CFTypeRef *value, CFErrorRef *error) {
    char path[PATH_MAX]; struct stat s; *value = NULL; if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *) path, sizeof path)) { if (error) *error = CFErrorCreate(NULL, kCFErrorDomainCocoa, 262, NULL); return false; }
    size_t n = strlen(path); while (n > 1 && path[n - 1] == '/') path[--n] = 0;
    if (lstat(path, &s)) { if (error) *error = fileError(errno, url, false); return false; }
    const char *name = strrchr(path, '/'); name = name && name[1] ? name + 1 : path; mode_t t = s.st_mode & S_IFMT; const char *dot = strrchr(name, '.');
#define K(x) CFEqual(key, CFSTR("NSURL" x))
#define IS(k, e) if (K(k)) { *value = (e); return true; }
    Boolean app = t == S_IFDIR && dot && dot != name && !strcasecmp(dot, ".app");
    IS("NameKey", !strcmp(path, "/") ? volumeValue(CFSTR("NSURLVolumeNameKey"), path) : str(name))
    if (K("LocalizedNameKey")) { if (!app) *value = !strcmp(path, "/") ? volumeValue(CFSTR("NSURLVolumeNameKey"), path) : str(name); else { char b[PATH_MAX]; snprintf(b, sizeof b, "%.*s", (int) (dot - name), name); *value = str(b); } return true; }
    IS("IsRegularFileKey", flag(t == S_IFREG)) IS("IsDirectoryKey", flag(t == S_IFDIR)) IS("IsSymbolicLinkKey", flag(t == S_IFLNK)) IS("IsAliasFileKey", flag(t == S_IFLNK)) IS("IsPackageKey", flag(t == S_IFDIR && nameIsPackage(name))) IS("IsApplicationKey", flag(app))
    IS("IsHiddenKey", flag((name[0] == '.' && name[1]) || (s.st_flags & UF_HIDDEN))) IS("HasHiddenExtensionKey", flag(app)) IS("IsUserImmutableKey", flag((s.st_flags & UF_IMMUTABLE) != 0)) IS("IsSystemImmutableKey", flag((s.st_flags & SF_IMMUTABLE) != 0))
    if (K("FileSizeKey") || K("TotalFileSizeKey")) { if (t != S_IFDIR) *value = num(s.st_size); return true; }
    if (K("FileAllocatedSizeKey") || K("TotalFileAllocatedSizeKey")) { if (t != S_IFDIR) *value = num((long long) s.st_blocks * 512); return true; }
    IS("CreationDateKey", date(s.st_birthtimespec.tv_sec > 0 ? s.st_birthtimespec : s.st_mtimespec)) IS("ContentAccessDateKey", date(s.st_atimespec)) IS("ContentModificationDateKey", date(s.st_mtimespec)) IS("AttributeModificationDateKey", date(s.st_ctimespec)) IS("AddedToDirectoryDateKey", date(s.st_ctimespec)) IS("GenerationIdentifierKey", CFDataCreate(NULL, (const UInt8 *) &s.st_ctimespec, sizeof s.st_ctimespec))
    IS("LinkCountKey", num(t == S_IFDIR ? 1 : s.st_nlink)) IS("PreferredIOBlockSizeKey", num(s.st_blksize)) IS("FileIdentifierKey", num(s.st_ino)) IS("LabelNumberKey", num(0))
    if (K("ParentDirectoryURLKey")) { if (strcmp(path, "/")) *value = CFURLCreateCopyDeletingLastPathComponent(NULL, url); return true; }
    if (K("FileResourceIdentifierKey")) { struct { uint64_t d, i; } x = { (uint64_t) s.st_dev, s.st_ino }; *value = CFDataCreate(NULL, (const UInt8 *) &x, sizeof x); return true; }
    IS("IsReadableKey", flag(access(path, R_OK) == 0 || t == S_IFLNK)) IS("IsWritableKey", flag(access(path, W_OK) == 0 || t == S_IFLNK)) IS("IsExecutableKey", flag(access(path, X_OK) == 0 || t == S_IFLNK))
    IS("FileResourceTypeKey", CFRetain(t == S_IFREG ? CFSTR("NSURLFileResourceTypeRegular") : t == S_IFDIR ? CFSTR("NSURLFileResourceTypeDirectory") : t == S_IFLNK ? CFSTR("NSURLFileResourceTypeSymbolicLink") : t == S_IFIFO ? CFSTR("NSURLFileResourceTypeNamedPipe") : t == S_IFCHR ? CFSTR("NSURLFileResourceTypeCharacterSpecial") : t == S_IFBLK ? CFSTR("NSURLFileResourceTypeBlockSpecial") : t == S_IFSOCK ? CFSTR("NSURLFileResourceTypeSocket") : CFSTR("NSURLFileResourceTypeUnknown")))
    if (K("IsVolumeKey")) { struct statfs v; *value = flag(t == S_IFDIR && !statfs(path, &v) && !strcmp(v.f_mntonname, path)); return true; }
    if (K("IsExcludedFromBackupKey")) { *value = flag(getxattr(path, "com.apple.metadata:com_apple_backup_excludeItem", NULL, 0, 0, XATTR_NOFOLLOW) > 0); return true; }
    IS("IsMountTriggerKey", flag(false)) IS("IsUbiquitousItemKey", flag(false)) IS("IsPurgeableKey", flag(false)) IS("IsSparseKey", flag(t == S_IFREG && (long long) s.st_blocks * 512 < s.st_size)) IS("MayHaveExtendedAttributesKey", flag(listxattr(path, NULL, 0, XATTR_NOFOLLOW) > 0)) IS("MayShareFileContentKey", flag(false)) IS("ApplicationIsScriptableKey", app ? flag(false) : NULL)
    IS("TagNamesKey", NULL) IS("LabelColorKey", NULL) IS("LocalizedLabelKey", NULL) IS("DocumentIdentifierKey", NULL) IS("QuarantinePropertiesKey", NULL) IS("ThumbnailDictionaryKey", NULL) IS("FileSecurityKey", NULL) IS("FileProtectionKey", NULL)
    if (K("CanonicalPathKey")) { char r[PATH_MAX]; if (realpath(path, r)) *value = str(r); return true; } if (CFEqual(key, CFSTR("_NSURLPathKey"))) { *value = str(path); return true; }
    if (K("TypeIdentifierKey") || K("ContentTypeKey") || K("LocalizedTypeDescriptionKey")) {
        CFStringRef ext = CFURLCopyPathExtension(url), uti = typeId(url, &s, name, ext); if (ext) CFRelease(ext);
        if (K("TypeIdentifierKey")) { *value = uti; return true; }
        Class ut = objc_getClass("UTType"); id type = ut ? ((id (*)(id, SEL, id)) objc_msgSend)((id) ut, sel_registerName("typeWithIdentifier:"), (id) uti) : nil;
        if (K("ContentTypeKey")) { if (type) *value = CFRetain((CFTypeRef) type); CFRelease(uti); return true; }
        SEL d = sel_registerName("localizedDescription"); id text = t == S_IFLNK ? (id) CFSTR("Alias") : CFEqual(uti, CFSTR("public.folder")) ? (id) CFSTR("Folder") : app ? (id) CFSTR("Application") : CFEqual(uti, CFSTR("public.plain-text")) ? (id) CFSTR("Plain Text Document") : CFEqual(uti, CFSTR("com.apple.rtfd")) ? (id) CFSTR("Rich Text Document with Attachments") : type && class_respondsToSelector(object_getClass(type), d) ? ((id (*)(id, SEL)) objc_msgSend)(type, d) : nil;
        *value = CFRetain(text ? (CFTypeRef) text : (CFTypeRef) CFSTR("Document")); CFRelease(uti); return true;
    }
    if (CFStringHasPrefix(key, CFSTR("NSURLVolume"))) { *value = volumeValue(key, path); return true; } if (CFStringHasPrefix(key, CFSTR("NSURLUbiquitous"))) return true;
    CFErrorRef e = NULL; *value = clk_darling_property(url, key, &e); if (e) { if (error && !*value) *error = e; else CFRelease(e); } return true;
#undef IS
}

// Werte, die das Programm nur dem URL-Objekt mitgibt (setTemporaryResourceValue). Sonst wird jedes Mal frisch gelesen: Darling hielt die Werte
// für immer, der Mac nur bis zum Ende des Laufschleifendurchgangs.
static char tempKey;
static CFTypeRef temporary(CFURLRef url, CFStringRef key) { id d = objc_getAssociatedObject((id) url, &tempKey); if (!d) return NULL; CFTypeRef r; @synchronized(d) { r = CFDictionaryGetValue((CFDictionaryRef) d, key); if (r) CFRetain(r); } return r; }
void CFURLSetTemporaryResourcePropertyForKey(CFURLRef url, CFStringRef key, CFTypeRef value) {
    id d = objc_getAssociatedObject((id) url, &tempKey); if (!d) { d = (id) CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); objc_setAssociatedObject((id) url, &tempKey, d, OBJC_ASSOCIATION_RETAIN); [d release]; }
    @synchronized(d) { if (value) CFDictionarySetValue((CFMutableDictionaryRef) d, key, value); else CFDictionaryRemoveValue((CFMutableDictionaryRef) d, key); }
}
void CFURLClearResourcePropertyCacheForKey(CFURLRef url, CFStringRef key) { if (objc_getAssociatedObject((id) url, &tempKey)) CFURLSetTemporaryResourcePropertyForKey(url, key, NULL); }
void CFURLClearResourcePropertyCache(CFURLRef url) { objc_setAssociatedObject((id) url, &tempKey, nil, OBJC_ASSOCIATION_RETAIN); }

Boolean CFURLCopyResourcePropertyForKey(CFURLRef url, CFStringRef key, void *out, CFErrorRef *error) {
    CFTypeRef v = temporary(url, key); if (error) *error = NULL; Boolean ok = v || property(url, key, &v, error); if (out) *(CFTypeRef *) out = ok ? v : NULL; else if (v) CFRelease(v); return ok;
}
CFDictionaryRef CFURLCopyResourcePropertiesForKeys(CFURLRef url, CFArrayRef keys, CFErrorRef *error) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); CFTypeRef v;
    for (CFIndex i = 0, n = keys ? CFArrayGetCount(keys) : 0; i < n; i++) { CFStringRef k = CFArrayGetValueAtIndex(keys, i); if (!CFURLCopyResourcePropertyForKey(url, k, &v, error)) { CFRelease(d); return NULL; } if (v) { CFDictionarySetValue(d, k, v); CFRelease(v); } } return d;
}
static struct timeval tv(CFTypeRef d) { double t = CFDateGetAbsoluteTime(d) + kCFAbsoluteTimeIntervalSince1970; struct timeval r = { (time_t) floor(t), (suseconds_t) ((t - floor(t)) * 1e6) }; return r; }
Boolean CFURLSetResourcePropertyForKey(CFURLRef url, CFStringRef key, CFTypeRef v, CFErrorRef *error) {
    char path[PATH_MAX]; struct stat s; int e = 0; CFTypeID t = v ? CFGetTypeID(v) : 0; if (error) *error = NULL;
    if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *) path, sizeof path) || lstat(path, &s)) { if (error) *error = fileError(ENOENT, url, true); return false; }
    Boolean on = t == CFBooleanGetTypeID() && CFBooleanGetValue(v);
    if ((K("ContentModificationDateKey") || K("ContentAccessDateKey")) && t == CFDateGetTypeID()) { struct timeval w[2] = { { s.st_atimespec.tv_sec, s.st_atimespec.tv_nsec / 1000 }, { s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec / 1000 } }; w[K("ContentModificationDateKey") ? 1 : 0] = tv(v); if (utimes(path, w)) e = errno; }
    else if (K("IsHiddenKey") || K("IsUserImmutableKey")) { uint32_t f = K("IsHiddenKey") ? UF_HIDDEN : UF_IMMUTABLE; if (lchflags(path, on ? s.st_flags | f : s.st_flags & ~f) && errno != ENOTSUP && errno != EINVAL && errno != ENOSYS) e = errno; }
    else if (K("IsExcludedFromBackupKey")) { const char *x = "com.apple.metadata:com_apple_backup_excludeItem"; if (on) setxattr(path, x, "com.apple.backupd", 17, 0, XATTR_NOFOLLOW); else removexattr(path, x, XATTR_NOFOLLOW); }
    else if (K("NameKey") && t == CFStringGetTypeID()) { char to[PATH_MAX], b[PATH_MAX]; char *l = strrchr(path, '/'); if (l && CFStringGetFileSystemRepresentation(v, b, sizeof b)) { struct stat z; snprintf(to, sizeof to, "%.*s/%s", (int) (l - path), path, b); if (!lstat(to, &z) && z.st_ino != s.st_ino) e = EEXIST; else if (rename(path, to)) e = errno; } }
    CFURLClearResourcePropertyCacheForKey(url, key); if (e && error) *error = fileError(e, url, true); return e == 0; // Etiketten, Schlagwörter, Erstellungsdatum: angenommen, ext4 kennt sie nicht
}
Boolean CFURLSetResourcePropertiesForKeys(CFURLRef url, CFDictionaryRef d, CFErrorRef *error) {
    CFIndex n = d ? CFDictionaryGetCount(d) : 0; const void *k[n ? n : 1], *v[n ? n : 1]; if (n) CFDictionaryGetKeysAndValues(d, k, v); for (CFIndex i = 0; i < n; i++) if (!CFURLSetResourcePropertyForKey(url, k[i], v[i], error)) return false; return true;
}
#undef K

// ---- Durchlauf. Ein Unterordner wird erst beim nächsten Schritt geöffnet, damit skipDescendents ihn noch auslassen kann.
@interface ClkURLWalk : NSObject { @public CFURLRef root, last; CFURLEnumeratorOptions opt; CFMutableArrayRef dirs, lists; CFIndex pos[256]; CFIndex level; Boolean enter, failed; } @end // dirs: offene Ordner (URL), lists: ihre Namen
@implementation ClkURLWalk
- (void) dealloc { if (root) CFRelease(root); if (last) CFRelease(last); if (dirs) CFRelease(dirs); if (lists) CFRelease(lists); [super dealloc]; }
@end
CFTypeID CFURLEnumeratorGetTypeID(void) { static dispatch_once_t once; static CFTypeID t; dispatch_once(&once, ^{ t = 0x7e55; }); return t; }
CFURLEnumeratorRef CFURLEnumeratorCreateForDirectoryURL(CFAllocatorRef a, CFURLRef url, CFURLEnumeratorOptions opt, CFArrayRef keys) {
    if (!url) return NULL; ClkURLWalk *w = [ClkURLWalk new]; char p[PATH_MAX]; // Wurzel mit Schrägstrich am Ende
    w->root = CFURLHasDirectoryPath(url) || !CFURLGetFileSystemRepresentation(url, true, (UInt8 *) p, sizeof p) ? CFRetain(url) : CFURLCreateFromFileSystemRepresentation(NULL, (UInt8 *) p, strlen(p), true);
    w->opt = opt; w->dirs = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks); w->lists = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks); w->enter = true; w->last = CFRetain(w->root); return (CFURLEnumeratorRef) w;
}
static CFComparisonResult byName(const void *a, const void *b, void *c) { return CFStringCompare(a, b, kCFCompareCaseInsensitive | kCFCompareForcedOrdering); }
static int openDir(ClkURLWalk *w, CFURLRef url) { // Namen, Ordner mit "/" am Ende
    char p[PATH_MAX]; if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *) p, sizeof p)) return EINVAL; if (CFArrayGetCount(w->dirs) >= 255) return ELOOP; DIR *d = opendir(p); if (!d) return errno; struct dirent *e;
    CFMutableArrayRef l = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    while ((e = readdir(d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue; if ((w->opt & kCFURLEnumeratorSkipInvisibles) && e->d_name[0] == '.') continue;
        Boolean dir = e->d_type == DT_DIR; if (e->d_type == DT_UNKNOWN || (w->opt & kCFURLEnumeratorSkipInvisibles)) { struct stat s; if (!fstatat(dirfd(d), e->d_name, &s, AT_SYMLINK_NOFOLLOW)) { dir = S_ISDIR(s.st_mode); if ((w->opt & kCFURLEnumeratorSkipInvisibles) && (s.st_flags & UF_HIDDEN)) continue; } }
        char b[NAME_MAX * 4 + 2]; snprintf(b, sizeof b, "%s%s", e->d_name, dir ? "/" : ""); CFStringRef s = str(b); if (s) { CFArrayAppendValue(l, s); CFRelease(s); }
    }
    closedir(d); CFArraySortValues(l, CFRangeMake(0, CFArrayGetCount(l)), byName, NULL); w->pos[CFArrayGetCount(w->dirs)] = 0; CFArrayAppendValue(w->dirs, url); CFArrayAppendValue(w->lists, l); CFRelease(l); return 0;
}
enum { PostOrder = 32, RelativeURLs = 64 };
CFURLEnumeratorResult CFURLEnumeratorGetNextURL(CFURLEnumeratorRef en, CFURLRef *url, CFErrorRef *error) {
    ClkURLWalk *w = (ClkURLWalk *) en; if (url) *url = NULL; if (error) *error = NULL;
    if (w->enter && w->last) { w->enter = false; int e = openDir(w, w->last); if (e) { if (error) *error = fileError(e, w->last, false); return kCFURLEnumeratorError; } }
    for (CFIndex top; (top = CFArrayGetCount(w->dirs) - 1) >= 0; ) {
        CFArrayRef l = CFArrayGetValueAtIndex(w->lists, top);
        if (w->pos[top] >= CFArrayGetCount(l)) {
            CFURLRef done = CFRetain(CFArrayGetValueAtIndex(w->dirs, top)); CFArrayRemoveValueAtIndex(w->dirs, top); CFArrayRemoveValueAtIndex(w->lists, top);
            if ((w->opt & PostOrder) && top > 0) { if (w->last) CFRelease(w->last); w->last = done; w->level = top; if (url) *url = CFRetain(done); return kCFURLEnumeratorDirectoryPostOrderSuccess; } CFRelease(done); continue;
        }
        CFStringRef name = CFArrayGetValueAtIndex(l, w->pos[top]++); CFURLRef in = CFArrayGetValueAtIndex(w->dirs, top), u; Boolean dir = CFStringHasSuffix(name, CFSTR("/")); CFStringRef plain = dir ? CFStringCreateWithSubstring(NULL, name, CFRangeMake(0, CFStringGetLength(name) - 1)) : CFRetain(name);
        if (w->opt & RelativeURLs) { CFStringRef pre = top ? CFURLCopyFileSystemPath(in, kCFURLPOSIXPathStyle) : NULL, rel = pre ? CFStringCreateWithFormat(NULL, NULL, CFSTR("%@/%@"), pre, plain) : CFRetain(plain); u = CFURLCreateWithFileSystemPathRelativeToBase(NULL, rel, kCFURLPOSIXPathStyle, dir, w->root); CFRelease(rel); if (pre) CFRelease(pre); }
        else u = CFURLCreateCopyAppendingPathComponent(NULL, in, plain, dir);
        char n[NAME_MAX * 4]; Boolean pack = dir && (w->opt & kCFURLEnumeratorSkipPackageContents) && CFStringGetFileSystemRepresentation(plain, n, sizeof n) && nameIsPackage(n); CFRelease(plain); if (!u) continue;
        if (w->last) CFRelease(w->last); w->last = CFRetain(u); w->level = top + 1; w->enter = dir && !pack && (w->opt & kCFURLEnumeratorDescendRecursively);
        if (w->enter && (w->opt & PostOrder) && !(w->opt & kCFURLEnumeratorIncludeDirectoriesPreOrder)) { CFRelease(u); w->enter = false; int e = openDir(w, w->last); if (e) { if (error) *error = fileError(e, w->last, false); return kCFURLEnumeratorError; } continue; }
        if (url) *url = u; else CFRelease(u); return kCFURLEnumeratorSuccess;
    }
    return kCFURLEnumeratorEnd;
}
void CFURLEnumeratorSkipDescendents(CFURLEnumeratorRef en) { ((ClkURLWalk *) en)->enter = false; }
CFIndex CFURLEnumeratorGetDescendentLevel(CFURLEnumeratorRef en) { return ((ClkURLWalk *) en)->level; }
Boolean CFURLEnumeratorGetSourceDidChange(CFURLEnumeratorRef en) { return false; }
CFURLEnumeratorRef CFURLEnumeratorCreateForMountedVolumes(CFAllocatorRef a, CFURLEnumeratorOptions opt, CFArrayRef keys) {
    ClkURLWalk *w = [ClkURLWalk new]; w->opt = opt & ~(kCFURLEnumeratorDescendRecursively | RelativeURLs); w->root = CFURLCreateWithFileSystemPath(NULL, CFSTR("/"), kCFURLPOSIXPathStyle, true); w->dirs = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks); w->lists = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFMutableArrayRef l = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks); struct statfs *m; int n = getmntinfo(&m, MNT_NOWAIT);
    for (int i = 0; i < n; i++) { if (!strcmp(m[i].f_fstypename, "devfs") || !strcmp(m[i].f_fstypename, "autofs") || ((opt & kCFURLEnumeratorSkipInvisibles) && (m[i].f_flags & MNT_DONTBROWSE))) continue; char b[MAXPATHLEN + 2]; snprintf(b, sizeof b, "%s/", strcmp(m[i].f_mntonname, "/") ? m[i].f_mntonname + 1 : "."); CFStringRef s = str(b); if (s) { CFArrayAppendValue(l, s); CFRelease(s); } }
    w->pos[0] = 0; CFArrayAppendValue(w->dirs, w->root); CFArrayAppendValue(w->lists, l); CFRelease(l); return (CFURLEnumeratorRef) w;
}
