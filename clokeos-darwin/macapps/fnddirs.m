/* fnddirs.m – Standardordner wie am Mac (Darlings Fassung kennt nur den Benutzerbereich und genau einen Benutzer).
 * NSSearchPathForDirectoriesInDomains, NSHomeDirectoryForUser, NSFullUserName, URL(s)ForDirectory: am Mac abgefragt (compat-Test pfd).
 * Einziger Unterschied: keine Cryptex-Pfade, die gibt es hier nicht. */
#import <Foundation/Foundation.h>
#import <pwd.h>
#import <sys/stat.h>
#import <unistd.h>

// Spalten: Benutzer, Rechner, Netz, System; NULL = gibt es nicht
static const char *const table[24][4] = {
    [1] = {"~/Applications", "/Applications", "/Network/Applications", "/System/Applications"},
    [2] = {"~/Applications/Demos", "/Applications/Demos", "/Network/Applications/Demos", "/Applications/Demos"},
    [3] = {"~/Developer/Applications", "/Developer/Applications", "/Network/Developer/Applications", "/Developer/Applications"},
    [4] = {"~/Applications/Utilities", "/Applications/Utilities", "/Network/Applications/Utilities", "/System/Applications/Utilities"},
    [5] = {"~/Library", "/Library", "/Network/Library", "/System/Library"},
    [6] = {"~/Developer", "/Developer", "/Network/Developer", "/Developer"},
    [7] = {NULL, "/Users", "/Network/Users", NULL},
    [8] = {"~/Library/Documentation", "/Library/Documentation", "/Network/Library/Documentation", "/System/Library/Documentation"},
    [9] = {"~/Documents"},
    [10] = {NULL, NULL, NULL, "/System/Library/CoreServices"},
    [11] = {"~/Library/Autosave Information"},
    [12] = {"~/Desktop"},
    [13] = {"~/Library/Caches", "/Library/Caches", NULL, "/System/Library/Caches"},
    [14] = {"~/Library/Application Support", "/Library/Application Support", "/Network/Library/Application Support", "/Library/Application Support"},
    [15] = {"~/Downloads"},
    [16] = {"~/Library/Input Methods", "/Library/Input Methods", "/Network/Library/Input Methods", "/System/Library/Input Methods"},
    [17] = {"~/Movies"}, [18] = {"~/Music"}, [19] = {"~/Pictures"},
    [20] = {NULL, NULL, NULL, "/System/Library/Printers/PPDs"},
    [21] = {"~/Public"},
    [22] = {"~/Library/PreferencePanes", "/Library/PreferencePanes", NULL, "/System/Library/PreferencePanes"},
};

NSArray *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory d, NSSearchPathDomainMask mask, BOOL expand) {
    NSMutableArray *out = [NSMutableArray array]; int list[4] = {(int) d, 0, 0, 0}, n = 1;
    if (d == 100) { list[0] = 1; list[1] = 4; list[2] = 3; list[3] = 2; n = 4; } else if (d == 101) { list[0] = 5; list[1] = 6; n = 2; }
    for (int m = 0; m < 4; m++) if (mask & (1 << m)) for (int i = 0; i < n; i++) {
        const char *p = NULL; NSString *s = nil;
        if (list[i] > 0 && list[i] < 24) p = table[list[i]][m];
        if (d == 102 && m < 2) p = "~/.Trash";
        if (d == 103 && m == 0) p = "~";
        if (d == 100 && m == 3 && list[i] == 3) p = "/System/Developer/Applications"; if (d == 100 && m == 3 && list[i] == 2) p = "/System/Applications/Demos";
        if (d == 23 && m == 0) { NSString *b = [[NSBundle mainBundle] bundleIdentifier]; if (!b) b = [[NSProcessInfo processInfo] processName]; s = [@"~/Library/Application Scripts" stringByAppendingPathComponent: b]; }
        else if (p) s = [NSString stringWithUTF8String: p];
        if (s) [out addObject: expand && [s hasPrefix: @"~"] ? [NSHomeDirectory() stringByAppendingString: [s substringFromIndex: 1]] : s];
    }
    return [NSArray arrayWithArray: out];
}

static struct passwd *user(NSString *name, struct passwd *pw, char *buf, size_t n) { struct passwd *r = NULL; if (name ? getpwnam_r([name UTF8String], pw, buf, n, &r) : getpwuid_r(getuid(), pw, buf, n, &r)) return NULL; return r; }
NSString *NSHomeDirectoryForUser(NSString *name) {
    if (![name length] || [name isEqualToString: NSUserName()]) return NSHomeDirectory();
    struct passwd pw; char buf[4096]; struct passwd *u = user(name, &pw, buf, sizeof buf); return u && u->pw_dir ? [NSString stringWithUTF8String: u->pw_dir] : nil;
}
NSString *NSFullUserName(void) {
    struct passwd pw; char buf[4096]; struct passwd *u = user(nil, &pw, buf, sizeof buf); NSString *s = u && u->pw_gecos && *u->pw_gecos ? [NSString stringWithUTF8String: u->pw_gecos] : nil;
    s = [[s componentsSeparatedByString: @","] objectAtIndex: 0]; return [s length] ? s : NSUserName();
}

@implementation NSFileManager (ClokeDirs)
- (NSArray *) URLsForDirectory: (NSSearchPathDirectory) d inDomains: (NSSearchPathDomainMask) m {
    NSMutableArray *a = [NSMutableArray array]; for (NSString *p in NSSearchPathForDirectoriesInDomains(d, m, YES)) [a addObject: [NSURL fileURLWithPath: p isDirectory: YES]]; return a;
}
- (NSURL *) URLForDirectory: (NSSearchPathDirectory) d inDomain: (NSSearchPathDomainMask) m appropriateForURL: (NSURL *) u create: (BOOL) create error: (NSError **) error {
    if (d == 99) {   // Austauschordner: neuer, leerer Ordner auf demselben Datenträger wie u (dort, wo umbenannt werden kann)
        NSString *base = NSTemporaryDirectory(); NSURL *near = [[u path] length] ? [NSURL fileURLWithPath: [[u path] stringByDeletingLastPathComponent] isDirectory: YES] : nil;
        if (near) { struct stat x, y; if (!stat([[near path] fileSystemRepresentation], &x) && !stat([base fileSystemRepresentation], &y) && x.st_dev != y.st_dev) base = [near path]; }
        char t[PATH_MAX]; snprintf(t, sizeof t, "%s/%s", [base fileSystemRepresentation], ".clk-tausch.XXXXXX");
        if (!mkdtemp(t)) { if (error) *error = [NSError errorWithDomain: NSCocoaErrorDomain code: 513 userInfo: [NSDictionary dictionaryWithObject: base forKey: NSFilePathErrorKey]]; return nil; }
        return [NSURL fileURLWithPath: [NSString stringWithUTF8String: t] isDirectory: YES];
    }
    NSArray *p = NSSearchPathForDirectoriesInDomains(d, m, YES);
    if (![p count]) { if (error) *error = [NSError errorWithDomain: NSCocoaErrorDomain code: 256 userInfo: nil]; return nil; }
    NSString *s = [p objectAtIndex: 0]; if (create && ![self fileExistsAtPath: s] && ![self createDirectoryAtPath: s withIntermediateDirectories: YES attributes: nil error: error]) return nil;
    return [NSURL fileURLWithPath: s isDirectory: YES];
}
@end
