/* Textform von Zahlen, Listen, Datenblöcken und Fehlern wie am Mac (gemessen: compat-Tests nds, nty, cde, nlo), dazu Internetadressen mit
 * Zeichen, die erst verschlüsselt werden müssen. Vorher: 0.0 statt 0, float mit 16 Stellen, große vorzeichenlose Zahlen als -1, Listen ohne
 * Anführungszeichen, "couldn\U2019t" in Fehlertexten, und componentsJoinedByString: ließ Trenner weg, wenn ein Eintrag mehrfach vorkam. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <float.h>
#include <math.h>
#include <mach/mach_error.h>
#include <string.h>

extern uint32_t dyld_get_program_sdk_version(void);

#pragma mark Zahlen

static NSString *real_text(double d, int digits) {
    if (isnan(d)) return @"nan";
    if (isinf(d)) return d < 0 ? @"-inf" : @"inf";
    char b[64];
    snprintf(b, sizeof b, "%.*g", digits, d);
    return [NSString stringWithUTF8String: b];
}
static NSString *number_text(NSNumber *n) {
    switch ([n objCType][0]) {
    case 'd': return real_text([n doubleValue], 16);
    case 'f': return real_text([n floatValue], 7);
    case 'Q': case 'L': return [NSString stringWithFormat: @"%llu", [n unsignedLongLongValue]];
    default: return [NSString stringWithFormat: @"%lld", [n longLongValue]];
    }
}
/* Mit Sprache: gleiche Ziffern, dazu Tausendertrenner und Komma; Zehnerpotenzen mit großem E */
static NSString *number_local(NSNumber *n, id locale) {
    NSString *s = number_text(n);
    if (![locale isKindOfClass: [NSLocale class]]) return s;
    if ([s hasSuffix: @"inf"]) return [s hasPrefix: @"-"] ? @"-∞" : @"∞";
    if ([s isEqualToString: @"nan"]) return @"NaN";
    NSString *dec = [locale objectForKey: NSLocaleDecimalSeparator] ?: @".", *grp = [locale objectForKey: NSLocaleGroupingSeparator] ?: @"";
    if ([[locale localeIdentifier] hasPrefix: @"en_US_POSIX"]) grp = @"";
    NSRange e = [s rangeOfString: @"e"];
    NSString *exp = @"";
    if (e.location != NSNotFound) {
        exp = [@"E" stringByAppendingString: [s substringFromIndex: e.location + 1]];
        s = [s substringToIndex: e.location];
    }
    NSString *sign = @"";
    if ([s hasPrefix: @"-"]) { sign = @"-"; s = [s substringFromIndex: 1]; }
    NSRange dot = [s rangeOfString: @"."];
    NSString *whole = dot.location == NSNotFound ? s : [s substringToIndex: dot.location];
    NSString *part = dot.location == NSNotFound ? @"" : [dec stringByAppendingString: [s substringFromIndex: dot.location + 1]];
    NSMutableString *w = [NSMutableString stringWithString: whole];
    if ([grp length]) for (NSInteger i = (NSInteger) [w length] - 3; i > 0; i -= 3) [w insertString: grp atIndex: i];
    return [NSString stringWithFormat: @"%@%@%@%@", sign, w, part, exp];
}
extern CFStringRef (*ClkCopyDesc)(CFStringRef (*copy)(void *, const void *), void *obj, const void *options);
static CFStringRef with_locale(CFStringRef (*copy)(void *, const void *), void *obj, const void *options) {
    if (obj && options && [(id) options isKindOfClass: [NSLocale class]] && [(id) obj isKindOfClass: [NSNumber class]])
        return (CFStringRef) [[(id) obj descriptionWithLocale: (id) options] retain];
    return copy(obj, options);
}
static id n_string(id s, SEL c) { return number_text(s); }
static id n_local(id s, SEL c, id locale) { return number_local(s, locale); }
static IMP o_objctype;
static const char *n_type(id s, SEL c) {
    const char *t = ((const char *(*)(id, SEL)) o_objctype)(s, c);
    return t && *t ? t : "Q";   /* über LLONG_MAX: intern 128 Bit */
}
static id n_init_ull(id s, SEL c, unsigned long long v) {
    if (v <= LLONG_MAX) return (id) CFNumberCreate(NULL, kCFNumberSInt64Type, &v);
    struct { int64_t high; uint64_t low; } big = { 0, v };
    return (id) CFNumberCreate(NULL, (CFNumberType) 17, &big);
}
static CFNumberType b_type(id s, SEL c) { return kCFNumberCharType; }

#pragma mark Listen

/* Buchstaben und Ziffern bleiben ohne Anführungszeichen, alles andere bekommt sie */
static NSString *quoted(NSString *s) {
    NSUInteger n = [s length];
    BOOL plain = n > 0;
    for (NSUInteger i = 0; plain && i < n; i++) {
        unichar c = [s characterAtIndex: i];
        plain = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    }
    if (plain) return s;
    NSMutableString *r = [NSMutableString stringWithString: @"\""];
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex: i];
        switch (c) {
        case '"': [r appendString: @"\\\""]; break;
        case '\\': [r appendString: @"\\\\"]; break;
        case '\n': [r appendString: @"\\n"]; break;
        case '\t': [r appendString: @"\\t"]; break;
        default: if (c < 128) [r appendFormat: @"%C", c]; else [r appendFormat: @"\\U%04x", c];
        }
    }
    [r appendString: @"\""];
    return r;
}
static NSString *pad(NSUInteger level) { return [@"" stringByPaddingToLength: level * 4 withString: @" " startingAtIndex: 0]; }
static NSString *item(id o, id locale, NSUInteger level) {
    if ([o isKindOfClass: [NSArray class]] || [o isKindOfClass: [NSDictionary class]] || [o isKindOfClass: [NSOrderedSet class]])
        return ((id (*)(id, SEL, id, NSUInteger)) objc_msgSend)(o, @selector(descriptionWithLocale:indent:), locale, level) ?: @"(null)";
    if ([o isKindOfClass: [NSData class]]) return [o description];
    return quoted([o description] ?: @"(null)");
}
static NSString *list(id items, id locale, NSUInteger level, NSString *open, NSString *close) {
    NSMutableString *r = [NSMutableString stringWithFormat: @"%@%@\n", pad(level), open];
    NSUInteger n = [items count], i = 0;
    for (id o in items) {
        BOOL nested = [o isKindOfClass: [NSArray class]] || [o isKindOfClass: [NSDictionary class]] || [o isKindOfClass: [NSOrderedSet class]];
        [r appendFormat: @"%@%@%@\n", pad(level + 1), nested ? item(o, locale, level + 1) : item(o, locale, 0), ++i < n ? @"," : @""];
    }
    [r appendFormat: @"%@%@", pad(level), close];
    return r;
}
static id a_indent(id s, SEL c, id locale, NSUInteger level) { return list(s, locale, level, @"(", @")"); }
static id o_indent(id s, SEL c, id locale, NSUInteger level) { return list(s, locale, level, @"{(", @")}"); }
static id s_indent(id s, SEL c, id locale, NSUInteger level) { return list([s allObjects], locale, level, @"{(", @")}"); }
static id d_indent(id s, SEL c, id locale, NSUInteger level) {
    NSArray *keys = [s allKeys];
    Class k = Nil;
    BOOL sortable = [keys count] > 0;
    for (id o in keys) {
        Class g = [o isKindOfClass: [NSString class]] ? [NSString class] : [o isKindOfClass: [NSNumber class]] ? [NSNumber class] : [o class];
        if (k == Nil) k = g; else if (k != g) sortable = NO;
        if (![o respondsToSelector: @selector(compare:)]) sortable = NO;
    }
    if (sortable) keys = [keys sortedArrayUsingSelector: @selector(compare:)];
    NSMutableString *r = [NSMutableString stringWithFormat: @"%@{\n", pad(level)];
    for (id o in keys) [r appendFormat: @"%@%@ = %@;\n", pad(level + 1), item(o, locale, level + 1), item([s objectForKey: o], locale, level + 1)];
    [r appendFormat: @"%@}", pad(level)];
    return r;
}
static id c_local(id s, SEL c, id locale) {
    return ((id (*)(id, SEL, id, NSUInteger)) objc_msgSend)(s, @selector(descriptionWithLocale:indent:), locale, 0);
}
static id c_plain(id s, SEL c) { return c_local(s, c, nil); }

static id a_join(NSArray *s, SEL c, NSString *sep) {
    NSMutableString *r = [NSMutableString string];
    BOOL first = YES;
    for (id o in s) {
        if (!first && sep) [r appendString: sep];
        first = NO;
        NSString *t = [o isKindOfClass: [NSString class]] ? o : [o description];
        if (t) [r appendString: t];
    }
    return [NSString stringWithString: r];
}

static id data_text(NSData *d, SEL c) {
    const unsigned char *p = [d bytes];
    NSUInteger n = [d length];
    NSMutableString *r = [NSMutableString stringWithFormat: @"{length = %lu, bytes = 0x", (unsigned long) n];
    if (n <= 24) {
        for (NSUInteger i = 0; i < n; i++) [r appendFormat: @"%02x", p[i]];
        [r appendString: @"}"];
    } else {
        for (NSUInteger i = 0; i < 16; i++) [r appendFormat: i % 4 == 3 ? @"%02x " : @"%02x", p[i]];
        [r appendString: @"... "];
        for (NSUInteger i = 0; i < 8; i++) [r appendFormat: i % 4 == 3 ? @"%02x " : @"%02x", p[n - 8 + i]];
        [r appendString: @"}"];
    }
    return r;
}
static id null_text(id s, SEL c) { return @"<null>"; }
static id ix_text(NSIndexSet *s, SEL c) {
    NSMutableString *r = [NSMutableString stringWithFormat: @"<%@: %p>", [s class], s];
    if ([s count] == 0) { [r appendString: @"(no indexes)"]; return r; }
    NSMutableArray *parts = [NSMutableArray array];
    [s enumerateRangesUsingBlock: ^(NSRange g, BOOL *stop) {
        [parts addObject: g.length == 1 ? [NSString stringWithFormat: @"%lu", (unsigned long) g.location]
                                        : [NSString stringWithFormat: @"%lu-%lu", (unsigned long) g.location, (unsigned long) (NSMaxRange(g) - 1)]];
    }];
    [r appendFormat: @"[number of indexes: %lu (in %lu ranges), indexes: (%@)]", (unsigned long) [s count], (unsigned long) [parts count],
                     [parts componentsJoinedByString: @" "]];
    return r;
}
static id path_text(NSIndexPath *s, SEL c) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSUInteger i = 0; i < [s length]; i++) [a addObject: [NSString stringWithFormat: @"%lu", (unsigned long) [s indexAtPosition: i]]];
    return [NSString stringWithFormat: @"<%@: %p> {length = %lu, path = %@}", [s class], s, (unsigned long) [s length], [a componentsJoinedByString: @" - "]];
}
static IMP o_value_text;
static id value_text(NSValue *s, SEL c) {
    const char *t = [s objCType];
    if (strstr(t, "Range=QQ") && !strstr(t, "CFRange")) return [@"NSRange: " stringByAppendingString: NSStringFromRange([s rangeValue])];
    double d[4] = { 0, 0, 0, 0 };
    if (!strncmp(t, "{CGRect", 7)) {
        [s getValue: d];
        return [NSString stringWithFormat: @"NSRect: {{%.*g, %.*g}, {%.*g, %.*g}}", DBL_DIG + 2, d[0], DBL_DIG + 2, d[1], DBL_DIG + 2, d[2], DBL_DIG + 2, d[3]];
    }
    if (!strncmp(t, "{CGPoint", 8) || !strncmp(t, "{CGSize", 7)) {
        [s getValue: d];
        return [NSString stringWithFormat: @"%s: {%.*g, %.*g}", t[3] == 'P' ? "NSPoint" : "NSSize", DBL_DIG + 2, d[0], DBL_DIG + 2, d[1]];
    }
    return ((id (*)(id, SEL)) o_value_text)(s, c);
}

#pragma mark Fehler

static NSMutableDictionary *g_providers;
static id provided(NSError *e, NSString *key) {
    id (^p)(NSError *, NSString *) = nil;
    @synchronized (g_providers) { p = [[[g_providers objectForKey: [e domain]] retain] autorelease]; }
    return p ? p(e, key) : nil;
}
static id info(NSError *e, NSString *key) { return [[e userInfo] objectForKey: key] ?: provided(e, key); }

/* Meldungen der Cocoa-Fehler (Test cet): ohne Datei, mit Datei (%1$@ Name, %2$@ Ordner), Grund, Rat */
static const struct { int code; const char *plain, *named, *why, *hint; } g_cocoa[] = {
    { 4, "The file doesn’t exist.", "The file “%1$@” doesn’t exist.", "The file doesn’t exist.", NULL },
    { 255, "The file couldn’t be locked.", "The file “%1$@” couldn’t be locked.", "The file couldn’t be locked.", "The file might already be locked, or you may not be allowed to lock it." },
    { 256, "The file couldn’t be opened.", "The file “%1$@” couldn’t be opened.", NULL, NULL },
    { 257, "The file couldn’t be opened because you don’t have permission to view it.",
      "The file “%1$@” couldn’t be opened because you don’t have permission to view it.", "You don’t have permission.", "You can view or change permissions in the Info window of Finder." },
    { 258, "The file name is invalid.", "The item couldn’t be opened because the file name “%1$@” is invalid.", "The file name is invalid.", NULL },
    { 259, "The file couldn’t be opened because it isn’t in the correct format.",
      "The file “%1$@” couldn’t be opened because it isn’t in the correct format.", "The file isn’t in the correct format.", "The file might be damaged or in a different format." },
    { 260, "The file couldn’t be opened because it doesn’t exist.", "The file “%1$@” couldn’t be opened because there is no such file.",
      "The file doesn’t exist.", NULL },
    { 261, "The file couldn’t be opened using the specified text encoding.", NULL, "The specified text encoding isn’t applicable.", "Choose a different text encoding, or check whether this is a text file." },
    { 262, "The file couldn’t be opened because the specified URL type isn’t supported.", NULL, "The specified URL type isn’t supported.", NULL },
    { 263, "The item couldn’t be opened because it is too large.", "The item “%1$@” couldn’t be opened because it is too large.",
      "The item is too large.", NULL },
    { 264, "The file couldn’t be opened because the text encoding of the contents couldn’t be determined.",
      "The file “%1$@” couldn’t be opened because the text encoding of its contents can’t be determined.",
      "The text encoding of the contents couldn’t be determined.", "You may be able to open the file by specifying a text encoding." },
    { 512, "The file couldn’t be saved.", "The file “%1$@” couldn’t be saved in the folder “%2$@”.", NULL, NULL },
    { 513, "The file couldn’t be saved because you don’t have permission.",
      "You don’t have permission to save the file “%1$@” in the folder “%2$@”.", "You don’t have permission.", "You can view or change permissions in the Info window of Finder." },
    { 514, "The item couldn’t be saved because the file name is invalid.", "The item couldn’t be saved because the file name “%1$@” is invalid.",
      "The file name is invalid.", NULL },
    { 516, "The file couldn’t be saved because a file with the same name already exists.",
      "The file “%1$@” couldn’t be saved in the folder “%2$@” because a file with the same name already exists.",
      "A file with the same name already exists.", "Choose a different name, or move the existing file first." },
    { 517, "The file couldn’t be saved using the specified text encoding.", NULL, "The specified text encoding isn’t applicable.", "Choose a different text encoding." },
    { 518, "The file couldn’t be saved because the specified URL type isn’t supported.", NULL, "The specified URL type isn’t supported.", NULL },
    { 640, "The file couldn’t be saved because there isn’t enough space.", "You can’t save the file “%1$@” because there isn’t enough space.",
      "There isn’t enough space.", "Remove some files from the volume, and then try again." },
    { 642, "The file couldn’t be saved because the volume is read only.", "You can’t save the file “%1$@” because the volume is read only.",
      "The volume is read only.", "Try saving the file to another volume." },
    { 1024, "The value is invalid.", NULL, "The value is invalid.", "Please provide a valid value." },
    { 2048, "The value is invalid.", NULL, "The value is invalid.", "Please provide a valid value." },
    { 3072, "The operation was cancelled.", NULL, "The operation was cancelled.", NULL },
    { 3328, "The requested operation couldn’t be completed because the feature is not supported.", NULL, "The requested operation is not supported.", NULL },
    { 3840, "The data couldn’t be read because it isn’t in the correct format.", NULL, "The data is not in the correct format.", NULL },
    { 3851, "The data couldn’t be written because of an error in the destination for the data.", NULL, "An error occurred in the destination for the data.", NULL },
    { 3852, "The data couldn’t be written because of an error in the content of the data.", NULL, "An error occurred in the content of the data.", NULL },
    { 4097, "Couldn’t communicate with a helper application.", NULL, NULL, NULL },
    { 4099, "Couldn’t communicate with a helper application.", NULL, NULL, NULL },
    { 4101, "Couldn’t communicate with a helper application.", NULL, NULL, NULL },
    { 4864, "The data couldn’t be read because it isn’t in the correct format.", NULL, "The data isn’t in the correct format.", NULL },
    { 4865, "The data couldn’t be read because it is missing.", NULL, "The data is missing.", NULL },
    { 4866, "The data couldn’t be written because it isn’t in the correct format.", NULL, "The data isn’t in the correct format.", NULL },
};
static int cocoa_row(NSError *e) {
    if ([[e domain] isEqualToString: NSCocoaErrorDomain])
        for (int i = 0; i < (int) (sizeof g_cocoa / sizeof *g_cocoa); i++) if (g_cocoa[i].code == [e code]) return i;
    return -1;
}
static NSString *utf(const char *s) { return s ? [NSString stringWithUTF8String: s] : nil; }
static NSString *cocoa_text(NSError *e) {
    int i = cocoa_row(e);
    if (i < 0) return nil;
    NSDictionary *u = [e userInfo];
    NSString *path = [u objectForKey: NSFilePathErrorKey] ?: [[u objectForKey: NSURLErrorKey] path], *name = [path lastPathComponent];
    NSString *folder = [[path stringByDeletingLastPathComponent] lastPathComponent] ?: @"", *to = [u objectForKey: @"NSDestinationFilePath"];
    id kind = [u objectForKey: @"NSUserStringVariant"];
    if ([kind isKindOfClass: [NSArray class]]) kind = [kind lastObject];
    NSInteger c = [e code];
    if (name && [kind isKindOfClass: [NSString class]]) {
        NSString *verb = [kind isEqualToString: @"Copy"] ? @"copied" : [kind isEqualToString: @"Move"] ? @"moved" : [kind isEqualToString: @"Link"] ? @"linked" : nil;
        NSString *there = [[to stringByDeletingLastPathComponent] lastPathComponent] ?: @"";
        if (verb && to) switch (c) {
        case 516: return [NSString stringWithFormat: @"“%@” couldn’t be %@ to “%@” because an item with the same name already exists.", name, verb, there];
        case 4: return [NSString stringWithFormat: @"“%@” couldn’t be %@ to “%@” because either the former doesn’t exist, or the folder containing the latter doesn’t exist.", name, verb, there];
        case 513: return [NSString stringWithFormat: @"“%@” couldn’t be %@ because you don’t have permission to access “%@”.", name, verb, there];
        case 640: return [NSString stringWithFormat: @"“%@” couldn’t be %@ because there isn’t enough space.", name, verb];
        case 642: return [NSString stringWithFormat: @"“%@” couldn’t be %@ because the volume “%@” is read only.", name, verb, there];
        case 512: return [NSString stringWithFormat: @"“%@” couldn’t be %@ to “%@”.", name, verb, there];
        }
        if ([kind isEqualToString: @"Remove"])
            return [NSString stringWithFormat: c == 513 ? @"“%@” couldn’t be removed because you don’t have permission to access it." : @"“%@” couldn’t be removed.", name];
        if ([kind isEqualToString: @"Folder"] && (c == 4 || c == 260)) return [NSString stringWithFormat: @"The folder “%@” doesn’t exist.", name];
    }
    NSNumber *enc = [u objectForKey: NSStringEncodingErrorKey];
    if (name && enc && c == 261)
        return [NSString stringWithFormat: @"The file “%@” couldn’t be opened using text encoding %@.", name, [NSString localizedNameOfStringEncoding: [enc unsignedIntegerValue]]];
    if (c == 2048 && [u objectForKey: @"NSInvalidValue"]) return [NSString stringWithFormat: @"The value “%@” is invalid.", [u objectForKey: @"NSInvalidValue"]];
    if (name && g_cocoa[i].named) return [NSString stringWithFormat: utf(g_cocoa[i].named), name, folder];
    return utf(g_cocoa[i].plain);
}
static NSString *system_reason(NSError *e) {
    const char *t = NULL;
    if ([[e domain] isEqualToString: NSPOSIXErrorDomain]) t = strerror((int) [e code]);
    else if ([[e domain] isEqualToString: NSMachErrorDomain]) t = mach_error_string((mach_error_t) [e code]);
    return t ? [NSString stringWithUTF8String: t] : nil;
}
static id e_reason(NSError *e, SEL c) {
    int i = cocoa_row(e);
    id s = info(e, NSLocalizedFailureReasonErrorKey);
    return s ? s : i >= 0 ? utf(g_cocoa[i].why) : system_reason(e);
}
static id e_local(NSError *e, SEL c) {
    NSString *s = info(e, NSLocalizedDescriptionKey);
    if (s) return s;
    if ([[e domain] isEqualToString: NSCocoaErrorDomain] && (s = cocoa_text(e))) return s;
    if ((s = [e localizedFailureReason])) return [NSString stringWithFormat: @"The operation couldn’t be completed. %@", s];
    NSString *d = [e domain];
    if ([d isEqualToString: NSCocoaErrorDomain]) d = @"Cocoa";
    else if ([d isEqualToString: NSOSStatusErrorDomain]) d = @"OSStatus";
    return [NSString stringWithFormat: @"The operation couldn’t be completed. (%@ error %ld.)", d, (long) [e code]];
}
static id e_text(NSError *e, SEL c) {
    NSString *s = info(e, NSLocalizedDescriptionKey);
    if (s == nil && [[e domain] isEqualToString: NSCocoaErrorDomain]) s = cocoa_text(e);
    if (s == nil) s = [e localizedFailureReason] ?: info(e, @"NSDebugDescription");
    NSMutableString *r = [NSMutableString stringWithFormat: @"Error Domain=%@ Code=%ld \"%@\"", [e domain], (long) [e code], s ?: @"(null)"];
    NSDictionary *u = [e userInfo];
    if ([u count]) {
        NSMutableArray *p = [NSMutableArray array];
        for (id k in u) {
            id v = [u objectForKey: k];
            [p addObject: [v isKindOfClass: [NSError class]] ? [NSString stringWithFormat: @"%@=%p {%@}", k, v, v] : [NSString stringWithFormat: @"%@=%@", k, v]];
        }
        [r appendFormat: @" UserInfo={%@}", [p componentsJoinedByString: @", "]];
    }
    return r;
}
static id e_suggestion(NSError *e, SEL c) {
    id s = info(e, NSLocalizedRecoverySuggestionErrorKey);
    int i = s ? -1 : cocoa_row(e);
    return i >= 0 ? utf(g_cocoa[i].hint) : s;
}
static id e_options(NSError *e, SEL c) { return info(e, NSLocalizedRecoveryOptionsErrorKey); }
static id e_attempter(NSError *e, SEL c) { return info(e, NSRecoveryAttempterErrorKey); }
static id e_help(NSError *e, SEL c) { return info(e, NSHelpAnchorErrorKey); }
static void e_set_provider(id s, SEL c, NSString *domain, id block) {
    if (domain == nil) return;
    @synchronized (g_providers) {
        if (block) [g_providers setObject: [[block copy] autorelease] forKey: domain]; else [g_providers removeObjectForKey: domain];
    }
}
static id e_provider(id s, SEL c, NSString *domain) { @synchronized (g_providers) { return domain ? [[[g_providers objectForKey: domain] retain] autorelease] : nil; } }

/* Fehler, die Darling mit eigenen Bereichen oder gar nicht meldet, in Apples Form: JSON, Suchmuster, Textkodierung */
static IMP o_json, o_regex, o_read_file, o_read_url;
static id j_object(id c, SEL s, NSData *d, NSUInteger o, NSError **e) {
    NSError *x = nil;
    id r = ((id (*)(id, SEL, id, NSUInteger, NSError **)) o_json)(c, s, d, o, &x);
    if (r == nil && e) *e = [NSError errorWithDomain: NSCocoaErrorDomain code: 3840 userInfo: @{ @"NSDebugDescription": [[x userInfo] objectForKey: NSLocalizedDescriptionKey] ?: @"Invalid value." }];
    return r;
}
static id r_init(id self, SEL s, NSString *p, NSUInteger o, NSError **e) {
    NSError *x = nil;
    id r = ((id (*)(id, SEL, id, NSUInteger, NSError **)) o_regex)(self, s, p, o, &x);
    if (r == nil && e) *e = [NSError errorWithDomain: NSCocoaErrorDomain code: 2048 userInfo: p ? @{ @"NSInvalidValue": p } : nil];
    return r;
}
static id t_read(id self, SEL s, id where, NSStringEncoding enc, NSError **e) {
    NSError *x = nil;
    BOOL url = [where isKindOfClass: [NSURL class]];
    id r = ((id (*)(id, SEL, id, NSStringEncoding, NSError **)) (url ? o_read_url : o_read_file))(self, s, where, enc, &x);
    if (r == nil && e) {
        NSString *path = url ? [where path] : where;
        if (x == nil && path) x = [NSError errorWithDomain: NSCocoaErrorDomain code: 261 userInfo: @{ NSFilePathErrorKey: path, NSStringEncodingErrorKey: @(enc) }];
        *e = x;
    }
    return r;
}

#pragma mark Internetadressen

/* Punycode (RFC 3492) für einen Teil des Rechnernamens */
static NSString *puny(NSString *part) {
    NSData *d = [[part lowercaseString] dataUsingEncoding: NSUTF32LittleEndianStringEncoding];
    const uint32_t *u = [d bytes];
    NSUInteger n = [d length] / 4, basic = 0, done;
    NSMutableString *r = [NSMutableString string];
    for (NSUInteger i = 0; i < n; i++) if (u[i] < 128) { [r appendFormat: @"%c", (char) u[i]]; basic++; }
    if (basic == n) return part;
    if (basic) [r appendString: @"-"];
    uint32_t code = 128, delta = 0, bias = 72;
    for (done = basic; done < n; delta++, code++) {
        uint32_t next = UINT32_MAX;
        for (NSUInteger i = 0; i < n; i++) if (u[i] >= code && u[i] < next) next = u[i];
        delta += (next - code) * (uint32_t) (done + 1);
        code = next;
        for (NSUInteger i = 0; i < n; i++) {
            if (u[i] < code) delta++;
            if (u[i] != code) continue;
            uint32_t q = delta;
            for (uint32_t k = 36;; k += 36) {
                uint32_t t = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias;
                uint32_t digit = q < t ? q : t + (q - t) % (36 - t);
                [r appendFormat: @"%c", (char) (digit < 26 ? 'a' + digit : '0' + digit - 26)];
                if (q < t) break;
                q = (q - t) / (36 - t);
            }
            uint32_t v = done == basic ? delta / 700 : delta / 2, k = 0;
            v += v / (uint32_t) (done + 1);
            for (; v > 455; k += 36) v /= 35;
            bias = k + 36 * v / (v + 38);
            delta = 0;
            done++;
        }
    }
    return [@"xn--" stringByAppendingString: r];
}

/* Programme ab SDK 14 dürfen Leerzeichen, Umlaute und Klammern übergeben. Nur im Rechnernamen bleibt Ungültiges ein Fehler. */
static NSString *encoded(NSString *s) {   /* nil: ungültig */
    const unsigned char *u = (const unsigned char *) [s UTF8String];
    if (u == NULL) return nil;
    size_t n = strlen((const char *) u), i = 0;
    const char *a = strstr((const char *) u, "://");
    BOOL dirty = NO;
    size_t start = 0;
    if (a) {
        start = (a - (const char *) u) + 3;
        while (start < n && !strchr("/?#", u[start])) start++;
    }
    if (a) {   /* Rechnername: Umlaute umschreiben, Leerzeichen und ein Port aus Buchstaben sind Fehler */
        size_t h = (a - (const char *) u) + 3;
        NSString *host = [[[NSString alloc] initWithBytes: u + h length: start - h encoding: NSUTF8StringEncoding] autorelease];
        NSRange port = [host rangeOfString: @":" options: NSBackwardsSearch];
        if (port.location != NSNotFound && ![host hasSuffix: @"]"] &&
            [[host substringFromIndex: port.location + 1] rangeOfCharacterFromSet: [[NSCharacterSet characterSetWithCharactersInString: @"0123456789"] invertedSet]].location != NSNotFound) return nil;
        BOOL wide = NO;
        for (i = 0; i < start; i++) { if (u[i] <= ' ' || u[i] == 127) return nil; if (u[i] > 126) { if (i < h) return nil; wide = YES; } }
        if (wide) {
            NSMutableArray *parts = [NSMutableArray array];
            for (NSString *p in [host componentsSeparatedByString: @"."]) [parts addObject: puny(p)];
            NSString *rest = [[[NSString alloc] initWithBytes: u + start length: n - start encoding: NSUTF8StringEncoding] autorelease];
            NSString *head = [[[NSString alloc] initWithBytes: u length: h encoding: NSUTF8StringEncoding] autorelease];
            return encoded([NSString stringWithFormat: @"%@%@%@", head, [parts componentsJoinedByString: @"."], rest]);
        }
    }
    NSMutableString *r = [NSMutableString stringWithString: [[[NSString alloc] initWithBytes: u length: start encoding: NSUTF8StringEncoding] autorelease]];
    BOOL fragment = NO;
    for (i = start; i < n; i++) {
        unsigned char c = u[i];
        BOOL ok = isascii(c) && (isalnum(c) || strchr("-._~!$&'()*+,;=:@/?", c));
        if (c == '%') ok = i + 2 < n && isxdigit(u[i + 1]) && isxdigit(u[i + 2]);
        else if (c == '#' && !fragment) ok = fragment = YES;
        if (ok) [r appendFormat: @"%c", c]; else { [r appendFormat: @"%%%02X", c]; dirty = YES; }
    }
    return dirty ? r : s;
}
static BOOL encodes(void) {
    static int on = -1;
    if (on < 0) on = dyld_get_program_sdk_version() >= 0x000E0000;
    return on;
}
static IMP o_url_init;
static id u_init(id s, SEL c, NSString *str, NSURL *base) {
    if (encodes() && str) {
        NSString *e = encoded(str);
        if (e == nil) { [s release]; return nil; }
        str = e;
    }
    return ((id (*)(id, SEL, id, id)) o_url_init)(s, c, str, base);
}
static id u_init_enc(id s, SEL c, NSString *str, BOOL enc) {
    if (str) {
        NSString *e = encoded(str);
        if (e == nil || (!enc && e != str)) { [s release]; return nil; }
        str = e;
    }
    return ((id (*)(id, SEL, id, id)) o_url_init)(s, @selector(initWithString:relativeToURL:), str, nil);
}
static id u_with_enc(Class s, SEL c, NSString *str, BOOL enc) { return [u_init_enc([s alloc], c, str, enc) autorelease]; }

#pragma mark Eintragen

static void put(Class k, const char *sel, IMP imp, const char *types) { if (k) class_replaceMethod(k, sel_registerName(sel), imp, types); }

__attribute__((constructor)) static void clk_print_init(void) {
    ClkCopyDesc = with_locale;
    Class n = objc_getClass("__NSCFNumber"), b = objc_getClass("__NSCFBoolean"), ph = objc_getClass("NSPlaceholderNumber");
    Method m = class_getInstanceMethod(n, @selector(objCType));
    if (m) { o_objctype = method_getImplementation(m); put(n, "objCType", (IMP) n_type, "*@:"); }
    Class nums[] = { n, objc_getClass("NSConstantIntegerNumber"), objc_getClass("NSConstantDoubleNumber"), objc_getClass("NSConstantFloatNumber") };
    for (int i = 0; i < 4; i++) {
        put(nums[i], "description", (IMP) n_string, "@@:");
        put(nums[i], "stringValue", (IMP) n_string, "@@:");
        put(nums[i], "descriptionWithLocale:", (IMP) n_local, "@@:@");
    }
    put(ph, "initWithUnsignedLongLong:", (IMP) n_init_ull, "@@:Q");
    put(ph, "initWithUnsignedLong:", (IMP) n_init_ull, "@@:Q");
    put(ph, "initWithUnsignedInteger:", (IMP) n_init_ull, "@@:Q");
    put(b, "_cfNumberType", (IMP) b_type, "q@:");

    struct { const char *name; IMP indent; } lists[] = {
        { "NSArray", (IMP) a_indent }, { "NSDictionary", (IMP) d_indent }, { "NSSet", (IMP) s_indent }, { "NSOrderedSet", (IMP) o_indent } };
    for (int i = 0; i < 4; i++) {
        Class k = objc_getClass(lists[i].name);
        put(k, "description", (IMP) c_plain, "@@:");
        put(k, "descriptionWithLocale:", (IMP) c_local, "@@:@");
        put(k, "descriptionWithLocale:indent:", lists[i].indent, "@@:@Q");
    }
    put(objc_getClass("NSArray"), "componentsJoinedByString:", (IMP) a_join, "@@:@");
    put(objc_getClass("NSData"), "description", (IMP) data_text, "@@:");
    put(objc_getClass("NSNull"), "description", (IMP) null_text, "@@:");
    put(objc_getClass("NSIndexSet"), "description", (IMP) ix_text, "@@:");
    put(objc_getClass("NSIndexPath"), "description", (IMP) path_text, "@@:");
    m = class_getInstanceMethod(objc_getClass("NSValue"), @selector(description));
    if (m) { o_value_text = method_getImplementation(m); put(objc_getClass("NSValue"), "description", (IMP) value_text, "@@:"); put(objc_getClass("NSConcreteValue"), "description", (IMP) value_text, "@@:"); }

    g_providers = [NSMutableDictionary new];
    Class e = objc_getClass("NSError");
    put(e, "description", (IMP) e_text, "@@:");
    put(e, "localizedDescription", (IMP) e_local, "@@:");
    put(e, "localizedFailureReason", (IMP) e_reason, "@@:");
    put(e, "localizedRecoverySuggestion", (IMP) e_suggestion, "@@:");
    put(e, "localizedRecoveryOptions", (IMP) e_options, "@@:");
    put(e, "recoveryAttempter", (IMP) e_attempter, "@@:");
    put(e, "helpAnchor", (IMP) e_help, "@@:");
    put(object_getClass(e), "setUserInfoValueProviderForDomain:provider:", (IMP) e_set_provider, "v@:@@?");
    put(object_getClass(e), "userInfoValueProviderForDomain:", (IMP) e_provider, "@?@:@");

    if ((m = class_getClassMethod(objc_getClass("NSJSONSerialization"), @selector(JSONObjectWithData:options:error:)))) o_json = method_setImplementation(m, (IMP) j_object);
    if ((m = class_getInstanceMethod(objc_getClass("NSRegularExpression"), @selector(initWithPattern:options:error:)))) o_regex = method_setImplementation(m, (IMP) r_init);
    if ((m = class_getInstanceMethod(objc_getClass("NSString"), @selector(initWithContentsOfFile:encoding:error:)))) o_read_file = method_setImplementation(m, (IMP) t_read);
    if ((m = class_getInstanceMethod(objc_getClass("NSString"), @selector(initWithContentsOfURL:encoding:error:)))) o_read_url = method_setImplementation(m, (IMP) t_read);

    Class u = objc_getClass("NSURL");
    m = class_getInstanceMethod(u, @selector(initWithString:relativeToURL:));
    if (m) {
        o_url_init = method_setImplementation(m, (IMP) u_init);
        put(u, "initWithString:encodingInvalidCharacters:", (IMP) u_init_enc, "@@:@c");
        put(object_getClass(u), "URLWithString:encodingInvalidCharacters:", (IMP) u_with_enc, "@@:@c");
    }
}
