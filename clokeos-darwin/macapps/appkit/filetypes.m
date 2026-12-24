/* Typbezeichner (UTI) und Dateiendungen: ClkExtensionsForType() löst einen Bezeichner über die Info.plist des Programms (Export-/Import-
 * Erklärungen, CFBundleDocumentTypes) und eine kleine Tabelle der üblichen auf. Die Sichern-/Öffnen-Dialoge brauchen Endungen; Logic nennt
 * com.apple.logicx.project, und das Projekt hieß danach "Untitled 1.com.apple.logicx.project" statt .logicx.
 * Dazu UTType (in UniformTypeIdentifiers nur ein Platzhalter): typeWithIdentifier:, typeWithFilenameExtension:, …; allowedContentTypes der
 * Dialoge; NSFileWrapper mit URLs; NSWorkspace: Programme per URL öffnen, Fundstelle zeigen, Bedienungshilfen-Abfragen. */
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <errno.h>
#include <sys/stat.h>

static const struct { const char *uti, *ext; } common_types[] = {
    { "public.aiff-audio", "aif aiff" }, { "public.aifc-audio", "aifc" }, { "com.microsoft.waveform-audio", "wav" }, { "public.mp3", "mp3" },
    { "public.mpeg-4-audio", "m4a" }, { "com.apple.m4a-audio", "m4a" }, { "com.apple.coreaudio-format", "caf" }, { "public.midi-audio", "mid midi" },
    { "public.mpeg-4", "mp4" }, { "com.apple.quicktime-movie", "mov" }, { "public.plain-text", "txt" }, { "public.utf8-plain-text", "txt" },
    { "public.rtf", "rtf" }, { "com.apple.rtfd", "rtfd" }, { "public.html", "html htm" }, { "public.xml", "xml" }, { "public.json", "json" },
    { "com.apple.property-list", "plist" }, { "public.comma-separated-values-text", "csv" }, { "com.adobe.pdf", "pdf" }, { "public.png", "png" },
    { "public.jpeg", "jpg jpeg" }, { "public.tiff", "tiff tif" }, { "com.compuserve.gif", "gif" }, { "public.heic", "heic" },
    { "com.microsoft.bmp", "bmp" }, { "com.apple.icns", "icns" }, { "public.svg-image", "svg" }, { "public.zip-archive", "zip" },
    { "org.gnu.gnu-zip-archive", "gz" }, { "public.tar-archive", "tar" }, { "com.apple.application-bundle", "app" },
};
static NSArray *listed(id v) { return [v isKindOfClass: [NSString class]] ? [NSArray arrayWithObject: v] : [v isKindOfClass: [NSArray class]] ? v : nil; }
static NSArray *declarations(void) {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *k in [NSArray arrayWithObjects: @"UTExportedTypeDeclarations", @"UTImportedTypeDeclarations", nil]) {
        NSArray *l = listed([info objectForKey: k]);
        if (l) [a addObjectsFromArray: l];
    }
    return a;
}
static NSArray *tag_exts(NSDictionary *d) { return listed([[d objectForKey: @"UTTypeTagSpecification"] objectForKey: @"public.filename-extension"]); }

/* Endungen zu einem Bezeichner; nil: unbekannt */
__attribute__((visibility("hidden"))) NSArray *ClkExtensionsForType(NSString *t) {
    for (NSDictionary *d in declarations())
        if ([[d objectForKey: @"UTTypeIdentifier"] isEqual: t] && [tag_exts(d) count]) return tag_exts(d);
    for (NSDictionary *d in listed([[[NSBundle mainBundle] infoDictionary] objectForKey: @"CFBundleDocumentTypes"]))
        if ([listed([d objectForKey: @"LSItemContentTypes"]) containsObject: t]) {
            NSArray *e = listed([d objectForKey: @"CFBundleTypeExtensions"]);
            if ([e count] && ![e containsObject: @"*"]) return e;
        }
    for (unsigned i = 0; i < sizeof common_types / sizeof *common_types; i++)
        if ([t isEqualToString: [NSString stringWithUTF8String: common_types[i].uti]])
            return [[NSString stringWithUTF8String: common_types[i].ext] componentsSeparatedByString: @" "];
    return nil;
}
static NSString *type_for_ext(NSString *e) {
    e = [e lowercaseString];
    for (NSDictionary *d in declarations())
        for (NSString *x in tag_exts(d)) if ([[x lowercaseString] isEqualToString: e]) return [d objectForKey: @"UTTypeIdentifier"];
    for (unsigned i = 0; i < sizeof common_types / sizeof *common_types; i++)
        if ([[[NSString stringWithUTF8String: common_types[i].ext] componentsSeparatedByString: @" "] containsObject: e])
            return [NSString stringWithUTF8String: common_types[i].uti];
    return nil;
}
/* Liste aus Endungen und Bezeichnern (allowedFileTypes) in Endungen; unbekannte Bezeichner fallen weg */
__attribute__((visibility("default"))) NSArray *ClkExtensionsForTypes(NSArray *types) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *t in types) {
        if (![t isKindOfClass: [NSString class]]) continue;
        NSArray *e = ClkExtensionsForType(t);
        if (!e && [[t componentsSeparatedByString: @"."] count] < 3 && ![t hasPrefix: @"public."]) e = [NSArray arrayWithObject: t];
        for (NSString *x in e) if (![r containsObject: x]) [r addObject: x];
    }
    return r;
}

/* ---- NSFileWrapper: die URL-Fassungen ---- */
static BOOL there(NSString *p) { struct stat st; return p && lstat([p fileSystemRepresentation], &st) == 0; }
static BOOL fail(NSError **out, int e, NSString *p) {
    if (out) *out = [NSError errorWithDomain: NSPOSIXErrorDomain code: e userInfo: p ? [NSDictionary dictionaryWithObject: p forKey: NSFilePathErrorKey] : nil];
    return NO;
}
@interface NSFileWrapper (ClkDecl)
- (id) initWithPath: (NSString *) p;
- (id) initSymbolicLinkWithDestination: (NSString *) p;
- (NSString *) symbolicLinkDestination;
- (BOOL) updateFromPath: (NSString *) p;
- (BOOL) needsToBeUpdatedFromPath: (NSString *) p;
- (BOOL) writeToFile: (NSString *) p atomically: (BOOL) a updateFilenames: (BOOL) f;
@end
@implementation NSFileWrapper (ClokeFiles)
- (instancetype) initWithURL: (NSURL *) u options: (NSUInteger) o error: (NSError **) error {
    NSString *p = [[[u path] retain] autorelease];
    self = [self initWithPath: p];
    if (!self) fail(error, there(p) ? EIO : ENOENT, p);
    return self;
}
- (instancetype) initSymbolicLinkWithDestinationURL: (NSURL *) u { return [self initSymbolicLinkWithDestination: [u path]]; }
- (NSURL *) symbolicLinkDestinationURL { NSString *p = [self symbolicLinkDestination]; return p ? [NSURL fileURLWithPath: p] : nil; }
- (BOOL) readFromURL: (NSURL *) u options: (NSUInteger) o error: (NSError **) error {
    if (!there([u path])) return fail(error, ENOENT, [u path]);
    [self updateFromPath: [u path]];
    return YES;
}
- (BOOL) matchesContentsOfURL: (NSURL *) u { return ![self needsToBeUpdatedFromPath: [u path]]; }
- (BOOL) writeToURL: (NSURL *) u options: (NSUInteger) o originalContentsURL: (NSURL *) old error: (NSError **) error {
    return [self writeToFile: [u path] atomically: (o & 1) != 0 updateFilenames: (o & 2) != 0] ? YES : fail(error, errno ? errno : EIO, [u path]);
}
- (NSString *) addRegularFileWithContents: (NSData *) d preferredFilename: (NSString *) n {
    NSFileWrapper *w = [[[NSFileWrapper alloc] initRegularFileWithContents: d] autorelease];
    [w setPreferredFilename: n];
    return [self addFileWrapper: w];
}
- (NSString *) keyForFileWrapper: (NSFileWrapper *) w { return [[[self fileWrappers] allKeysForObject: w] lastObject]; }
@end

/* ---- UTType ---- */
static char k_id, k_types;
static id ut_make(Class c, NSString *ident) {
    static NSMutableDictionary *all;
    if (![ident length]) return nil;
    @synchronized([NSWorkspace class]) {
        if (!all) all = [NSMutableDictionary new];
        id t = [all objectForKey: ident];
        if (!t) {
            t = [[class_createInstance(c, 0) retain] autorelease];
            objc_setAssociatedObject(t, &k_id, ident, OBJC_ASSOCIATION_COPY);
            [all setObject: t forKey: ident];
        }
        return t;
    }
}
static id ut_ident(Class c, SEL s, NSString *i) { return ut_make(c, i); }
static id ut_ext(Class c, SEL s, NSString *e) { NSString *t = type_for_ext(e); return ut_make(c, t ? t : [e length] ? [@"dyn.ext." stringByAppendingString: e] : nil); }
static id ut_ext_conf(Class c, SEL s, NSString *e, id p) { return ut_ext(c, s, e); }
static id ut_tag(Class c, SEL s, NSString *tag, NSString *cls, id p) { return [cls isEqual: @"public.filename-extension"] ? ut_ext(c, s, tag) : nil; }
static id ut_identifier(id self, SEL s) { return objc_getAssociatedObject(self, &k_id); }
static id ut_pref(id self, SEL s) {
    NSString *i = ut_identifier(self, s);
    if ([i hasPrefix: @"dyn.ext."]) return [i substringFromIndex: 8];
    NSArray *e = ClkExtensionsForType(i);
    return [e count] ? [e objectAtIndex: 0] : nil;
}
static BOOL ut_conforms(id self, SEL s, id o) {
    return o && ((BOOL (*)(id, SEL, id, id)) objc_msgSend)([NSWorkspace sharedWorkspace], sel_registerName("type:conformsToType:"), ut_identifier(self, s), ut_identifier(o, s));
}
static BOOL ut_equal(id self, SEL s, id o) { return self == o || (object_getClass(self) == object_getClass(o) && [ut_identifier(self, s) isEqual: ut_identifier(o, s)]); }
static NSUInteger ut_hash(id self, SEL s) { return [ut_identifier(self, s) hash]; }
static BOOL ut_dynamic(id self, SEL s) { return [ut_identifier(self, s) hasPrefix: @"dyn."]; }
static id ut_descr(id self, SEL s) {
    for (NSDictionary *d in declarations())
        if ([[d objectForKey: @"UTTypeIdentifier"] isEqual: ut_identifier(self, s)] && [d objectForKey: @"UTTypeDescription"]) return [d objectForKey: @"UTTypeDescription"];
    return ut_identifier(self, s);
}
static id ut_copy(id self, SEL s, void *z) { return [self retain]; }

/* ---- Dialoge ---- */
static void sp_set_types(NSSavePanel *self, SEL s, NSArray *types) {
    objc_setAssociatedObject(self, &k_types, types, OBJC_ASSOCIATION_COPY);
    NSMutableArray *a = [NSMutableArray array];
    for (id t in types) { NSString *i = [t respondsToSelector: @selector(identifier)] ? [t performSelector: @selector(identifier)] : nil; if (i) [a addObject: i]; }
    [self setAllowedFileTypes: [a count] ? a : nil];
}
static id sp_types(NSSavePanel *self, SEL s) { id t = objc_getAssociatedObject(self, &k_types); return t ? t : [NSArray array]; }

/* ---- NSWorkspace ---- */
static BOOL no(id self, SEL s) { return NO; }
static id ws_app_by_id(NSWorkspace *self, SEL s, NSString *i) {
    NSString *p = [self absolutePathForAppBundleWithIdentifier: i];
    return p ? [NSURL fileURLWithPath: p] : nil;
}
static void run_open(NSArray *args) { [NSTask launchedTaskWithLaunchPath: @"/usr/bin/open" arguments: args]; }
static void ws_reveal(id self, SEL s, NSArray *urls) {   // zeigt den Ordner der Fundstelle
    NSString *p = [[urls count] ? [urls objectAtIndex: 0] : nil path];
    if (p) run_open([NSArray arrayWithObject: [p stringByDeletingLastPathComponent]]);
}
static void ws_open_app(id self, SEL s, NSURL *app, id conf, void (^done)(id, NSError *)) {
    run_open([NSArray arrayWithObject: [app path]]);
    if (done) done(nil, nil);
}
static void ws_open_with(id self, SEL s, NSArray *urls, NSURL *app, id conf, void (^done)(id, NSError *)) {
    NSMutableArray *a = [NSMutableArray arrayWithObjects: @"-a", [app path], nil];
    for (NSURL *u in urls) [a addObject: [u isFileURL] ? [u path] : [u absoluteString]];
    run_open(a);
    if (done) done(nil, nil);
}

static void add(Class c, const char *n, void *f, const char *t) { if (c) class_addMethod(c, sel_registerName(n), (IMP) f, t); }
__attribute__((constructor)) static void clk_filetypes_init(void) {
    Class u = objc_getClass("UTType"), m = u ? object_getClass(u) : Nil, p = [NSSavePanel class], w = [NSWorkspace class];
    add(m, "typeWithIdentifier:", ut_ident, "@@:@");
    add(m, "importedTypeWithIdentifier:", ut_ident, "@@:@");
    add(m, "exportedTypeWithIdentifier:", ut_ident, "@@:@");
    add(m, "typeWithFilenameExtension:", ut_ext, "@@:@");
    add(m, "typeWithFilenameExtension:conformingToType:", ut_ext_conf, "@@:@@");
    add(m, "typeWithTag:tagClass:conformingToType:", ut_tag, "@@:@@@");
    add(u, "identifier", ut_identifier, "@@:");
    add(u, "preferredFilenameExtension", ut_pref, "@@:");
    add(u, "conformsToType:", ut_conforms, "c@:@");
    add(u, "isEqual:", ut_equal, "c@:@");
    add(u, "hash", ut_hash, "Q@:");
    add(u, "isDynamic", ut_dynamic, "c@:");
    add(u, "localizedDescription", ut_descr, "@@:");
    add(u, "description", ut_identifier, "@@:");
    add(u, "copyWithZone:", ut_copy, "@@:^v");
    add(p, "setAllowedContentTypes:", sp_set_types, "v@:@");
    add(p, "allowedContentTypes", sp_types, "@@:");
    add(w, "accessibilityDisplayShouldReduceMotion", no, "c@:");
    add(w, "accessibilityDisplayShouldReduceTransparency", no, "c@:");
    add(w, "accessibilityDisplayShouldIncreaseContrast", no, "c@:");
    add(w, "isVoiceOverEnabled", no, "c@:");
    add(w, "URLForApplicationWithBundleIdentifier:", ws_app_by_id, "@@:@");
    add(w, "activateFileViewerSelectingURLs:", ws_reveal, "v@:@");
    add(w, "openApplicationAtURL:configuration:completionHandler:", ws_open_app, "v@:@@@?");
    add(w, "openURLs:withApplicationAtURL:configuration:completionHandler:", ws_open_with, "v@:@@@@?");
}
