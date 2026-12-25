/* Dateioperationen von NSFileManager wie auf dem Mac. Darlings Fassung konnte keine Ordner kopieren (ENOTSUP; Logic Pro brachte so seine
 * Klangdatenbank nie in den Musikordner), überschrieb beim Kopieren vorhandene Dateien, vertauschte bei createSymbolicLinkAtPath: Ziel und
 * Verknüpfung, löste Verknüpfungen mit realpath auf und meldete rohe POSIX-Fehler statt der Cocoa-Codes (260, 513, 516 …), auf die Apps prüfen.
 * Kopiert werden Inhalt, Rechte, Zeiten, erweiterte Attribute, Verknüpfungen als Verknüpfungen. Kategorie in Foundation, ohne ARC. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CFURLEnumerator.h>
#include <dirent.h>
@interface NSObject (ClokeStat) + (id) attributesWithStat: (void *) s; @end
@interface NSFileManager (ClokeErase) - (BOOL) cdErase: (NSString *) a url: (BOOL) url error: (NSError **) error; @end
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/xattr.h>
#include <unistd.h>

enum { OpRead, OpCopy, OpMove, OpLink, OpRemove, OpWrite };
static NSString *const opName[] = { nil, @"Copy", @"Move", @"Link", @"Remove", nil };

static NSInteger cocoaCode(int e, int op, BOOL src) {
    if (e == ENOTDIR && op == OpWrite) return 512;
    if (op == OpRead || src) switch (e) { case ENOENT: case ENOTDIR: return op == OpRemove || op == OpMove ? 4 : 260; case EACCES: case EPERM: return op == OpRead || op == OpCopy ? 257 : 513; default: return 256; }
    switch (e) { case ENOENT: case ENOTDIR: return 4; case EACCES: case EPERM: return 513; case EEXIST: case ENOTEMPTY: return 516; case ENOSPC: case EDQUOT: return 640; case EROFS: return 642; case ENAMETOOLONG: return 514; } return 512;
}
static NSError *mk(int e, int op, BOOL src, NSString *path, NSString *to) {
    NSInteger c = cocoaCode(e, op, src); NSString *n = [path lastPathComponent] ?: @"", *why = nil, *what;
    switch (c) { case 4: case 260: why = @"The file doesn’t exist."; break; case 257: case 513: why = @"You don’t have permission."; break; case 516: why = @"A file with the same name already exists."; break; case 640: why = @"There isn’t enough space."; break; case 642: why = @"The volume is read only."; break; }
    what = op == OpCopy ? @"“%@” couldn’t be copied." : op == OpMove ? @"“%@” couldn’t be moved." : op == OpLink ? @"“%@” couldn’t be linked." : op == OpRemove ? @"“%@” couldn’t be removed." : op == OpRead ? @"The file “%@” couldn’t be opened." : @"The file “%@” couldn’t be saved.";
    if (c == 516 && to) why = [NSString stringWithFormat: @"An item named “%@” already exists there.", [to lastPathComponent]];
    NSMutableDictionary *u = [NSMutableDictionary dictionary]; NSString *text = [NSString stringWithFormat: what, n];
    [u setObject: why ? [[text substringToIndex: [text length] - 1] stringByAppendingFormat: @": %@", why] : text forKey: NSLocalizedDescriptionKey]; if (why) [u setObject: why forKey: NSLocalizedFailureReasonErrorKey];
    if (path) [u setObject: path forKey: NSFilePathErrorKey]; if (to) [u setObject: to forKey: @"NSDestinationFilePath"]; if (opName[op]) [u setObject: [NSArray arrayWithObject: opName[op]] forKey: @"NSUserStringVariant"];
    [u setObject: [NSError errorWithDomain: NSPOSIXErrorDomain code: e userInfo: [NSDictionary dictionaryWithObject: [NSString stringWithUTF8String: strerror(e)] forKey: NSLocalizedDescriptionKey]] forKey: NSUnderlyingErrorKey];
    return [NSError errorWithDomain: NSCocoaErrorDomain code: c userInfo: u];
}
#define FAIL(e, op, src, p, to) ({ int _c = (e); if (error) *error = mk(_c, op, src, p, to); NO; })

static void copyMeta(const char *a, const char *b, const struct stat *s) { // Rechte und Zeiten; was das Dateisystem nicht kann, entfällt still
    ssize_t n = listxattr(a, NULL, 0, XATTR_NOFOLLOW);
    if (n > 0) { char *l = malloc(n); n = listxattr(a, l, n, XATTR_NOFOLLOW); for (char *k = l; n > 0 && k < l + n; k += strlen(k) + 1) { ssize_t z = getxattr(a, k, NULL, 0, 0, XATTR_NOFOLLOW); if (z < 0) continue; void *v = malloc(z + 1); z = getxattr(a, k, v, z, 0, XATTR_NOFOLLOW); if (z >= 0) setxattr(b, k, v, z, 0, XATTR_NOFOLLOW); free(v); } free(l); }
    if (S_ISLNK(s->st_mode)) return;
    chown(b, -1, s->st_gid); chmod(b, s->st_mode & 07777);
    struct timeval t[2] = { { s->st_atimespec.tv_sec, s->st_atimespec.tv_nsec / 1000 }, { s->st_mtimespec.tv_sec, s->st_mtimespec.tv_nsec / 1000 } }; utimes(b, t);
}
// 0 oder errno; *src: der Fehler betrifft die Quelle
static int copyFile(const char *a, const char *b, const struct stat *s, BOOL *src) {
    *src = YES; int i = open(a, O_RDONLY | O_CLOEXEC); if (i < 0) return errno;
    *src = NO; int o = open(b, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600); if (o < 0) { int e = errno; close(i); return e; }
    int e = 0; size_t cap = 1 << 20; char *buf = malloc(cap);
    for (;;) { ssize_t n = read(i, buf, cap); if (n == 0) break; if (n < 0) { if (errno == EINTR) continue; e = errno; *src = YES; break; } for (ssize_t w = 0; w < n && !e; ) { ssize_t k = write(o, buf + w, n - w); if (k < 0) { if (errno != EINTR) e = errno; } else w += k; } if (e) break; }
    free(buf); close(i); if (close(o) && !e) e = errno; if (e) { unlink(b); return e; } copyMeta(a, b, s); return 0;
}
static NSArray *names(const char *p) { // nil: errno
    DIR *d = opendir(p); if (!d) return nil; NSMutableArray *a = [NSMutableArray array]; struct dirent *e;
    while ((e = readdir(d))) { if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue; NSString *n = [[NSFileManager defaultManager] stringWithFileSystemRepresentation: e->d_name length: strlen(e->d_name)]; if (n) [a addObject: n]; }
    closedir(d); return a;
}

// für NSData/NSString (_NSFileIO.m) und setAttributes:
NSError *_ClkFileError(int e, BOOL reading, id where) { return mk(e, reading ? OpRead : OpWrite, NO, [where isKindOfClass: [NSURL class]] ? [where path] : where, nil); }
BOOL _NSWriteBytesToFile(NSData *data, id where, NSDataWritingOptions opt, NSError **error) {
    NSString *path = [where isKindOfClass: [NSURL class]] ? [where path] : where; if (![path length]) { if (error) *error = _ClkFileError(ENOENT, NO, path); return NO; }
    char tmp[PATH_MAX]; const char *p = [path fileSystemRepresentation]; struct stat s; int e = 0, fd; BOOL atomic = (opt & NSDataWritingAtomic) != 0, fresh = (opt & NSDataWritingWithoutOverwriting) != 0, old;
    if (atomic && fresh) [NSException raise: NSInvalidArgumentException format: @"NSDataWritingWithoutOverwriting is not supported with NSDataWritingAtomic"];
    old = !lstat(p, &s); if (fresh && old) { if (error) *error = _ClkFileError(EEXIST, NO, path); return NO; } if (old && S_ISDIR(s.st_mode)) { if (error) *error = _ClkFileError(EISDIR, NO, path); return NO; }
    if (atomic && old && !S_ISREG(s.st_mode) && !S_ISLNK(s.st_mode)) atomic = NO; // Geräte, FIFOs; eine Verknüpfung wird wie auf dem Mac ersetzt
    if (atomic) { static _Atomic int nr; const char *l = strrchr(p, '/'); int n = l ? (int) (l + 1 - p) : 0; snprintf(tmp, sizeof tmp, "%.*s.dat.clk%x.%x", n, p, getpid(), ++nr); fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666); }
    else fd = open(p, O_WRONLY | O_CREAT | O_CLOEXEC | (fresh ? O_EXCL : O_TRUNC), 0666);
    if (fd < 0) { if (error) *error = _ClkFileError(errno, NO, path); return NO; }
    const char *b = [data bytes]; NSUInteger left = [data length];
    while (left && !e) { ssize_t k = write(fd, b, left > (1 << 30) ? (1 << 30) : left); if (k < 0) { if (errno != EINTR) e = errno; } else { b += k; left -= k; } }
    if (atomic && old) fchmod(fd, s.st_mode & 07777); if (close(fd) && !e) e = errno; if (atomic && !e && rename(tmp, p)) e = errno; if (atomic && e) unlink(tmp);
    if (e && error) *error = _ClkFileError(e, NO, path); return e == 0;
}

// Ordnerdurchlauf: Unterordner erst beim nächsten Schritt öffnen, damit skipDescendants wirkt (CFURLEnumerator: macapps/cfurlprops.m)
extern Boolean ClkPathIsPackage(const char *path);
@interface ClkURLEnumerator : NSDirectoryEnumerator { @public CFURLEnumeratorRef e; BOOL (^onError)(NSURL *, NSError *); BOOL stop, post; NSURL *last, *root; } @end
@implementation ClkURLEnumerator
- (id) nextObject {
    while (!stop) {
        CFURLRef u = NULL; CFErrorRef x = NULL; CFURLEnumeratorResult r = CFURLEnumeratorGetNextURL(e, &u, &x);
        if (r == kCFURLEnumeratorSuccess || r == kCFURLEnumeratorDirectoryPostOrderSuccess) { post = r == kCFURLEnumeratorDirectoryPostOrderSuccess; [last release]; last = (NSURL *) u; return [[last retain] autorelease]; }
        if (r != kCFURLEnumeratorError) { stop = YES; break; } NSError *err = [(NSError *) x autorelease]; if (onError && !onError([[err userInfo] objectForKey: @"NSURL"], err)) stop = YES; // ohne Behandler geht es weiter
    } return nil;
}
- (void) skipDescendants { CFURLEnumeratorSkipDescendents(e); }
- (void) skipDescendents { CFURLEnumeratorSkipDescendents(e); }
- (NSUInteger) level { return CFURLEnumeratorGetDescendentLevel(e); }
- (BOOL) isEnumeratingDirectoryPostOrder { return post; }
- (NSDictionary *) fileAttributes { return last ? [[NSFileManager defaultManager] attributesOfItemAtPath: [last path] error: NULL] : nil; }
- (NSDictionary *) directoryAttributes { return [[NSFileManager defaultManager] attributesOfItemAtPath: [root path] error: NULL]; }
- (void) dealloc { if (e) CFRelease(e); [onError release]; [last release]; [root release]; [super dealloc]; }
@end
@interface ClkPathEnumerator : NSDirectoryEnumerator { @public NSString *root, *last; NSMutableArray *dirs, *lists; BOOL enter; NSUInteger level; } @end // dirs: Pfade relativ zur Wurzel, lists: noch offene Namen, rückwärts
@implementation ClkPathEnumerator
- (void) open: (NSString *) rel {
    NSArray *n = names([[root stringByAppendingPathComponent: rel] fileSystemRepresentation]); if (!n) return; NSMutableArray *m = [[[n sortedArrayUsingSelector: @selector(caseInsensitiveCompare:)] mutableCopy] autorelease];
    for (NSUInteger i = 0, k = [m count]; i < k / 2; i++) [m exchangeObjectAtIndex: i withObjectAtIndex: k - 1 - i]; [dirs addObject: rel]; [lists addObject: m];
}
- (id) nextObject {
    if (enter) { enter = NO; [self open: last]; }
    while ([lists count]) {
        NSMutableArray *l = [lists lastObject]; if (![l count]) { [lists removeLastObject]; [dirs removeLastObject]; continue; }
        NSString *rel = [[dirs lastObject] stringByAppendingPathComponent: [l lastObject]]; [l removeLastObject]; level = [lists count]; [last release]; last = [rel copy];
        struct stat s; enter = !lstat([[root stringByAppendingPathComponent: rel] fileSystemRepresentation], &s) && S_ISDIR(s.st_mode); return [[last retain] autorelease];
    } return nil;
}
- (void) skipDescendants { enter = NO; }
- (void) skipDescendents { enter = NO; }
- (NSUInteger) level { return level; }
- (NSDictionary *) fileAttributes { return last ? [[NSFileManager defaultManager] attributesOfItemAtPath: [root stringByAppendingPathComponent: last] error: NULL] : nil; }
- (NSDictionary *) directoryAttributes { return [[NSFileManager defaultManager] attributesOfItemAtPath: root error: NULL]; }
- (void) dealloc { [root release]; [last release]; [dirs release]; [lists release]; [super dealloc]; }
@end

@implementation NSFileManager (ClokeCopy)
- (NSDirectoryEnumerator *) enumeratorAtURL: (NSURL *) url includingPropertiesForKeys: (NSArray *) keys options: (NSDirectoryEnumerationOptions) o errorHandler: (BOOL (^)(NSURL *, NSError *)) h {
    if (!url) [NSException raise: NSInvalidArgumentException format: @"*** -[NSFileManager enumeratorAtURL:includingPropertiesForKeys:options:errorHandler:]: URL is nil"];
    CFURLEnumeratorOptions c = kCFURLEnumeratorIncludeDirectoriesPreOrder; if (!(o & 1)) c |= kCFURLEnumeratorDescendRecursively; if (o & 2) c |= kCFURLEnumeratorSkipPackageContents; if (o & 4) c |= kCFURLEnumeratorSkipInvisibles; if (o & 8) c |= kCFURLEnumeratorIncludeDirectoriesPostOrder; if (o & 16) c |= 64;
    ClkURLEnumerator *e = [[ClkURLEnumerator new] autorelease]; e->e = CFURLEnumeratorCreateForDirectoryURL(NULL, (CFURLRef) url, c, (CFArrayRef) keys); e->onError = [h copy]; e->root = [url retain]; return e;
}
- (NSDirectoryEnumerator *) enumeratorAtPath: (NSString *) p {
    struct stat s; if (!p || stat([p fileSystemRepresentation], &s)) return nil; ClkPathEnumerator *e = [[ClkPathEnumerator new] autorelease]; e->root = [p copy]; e->last = [@"" copy]; e->dirs = [NSMutableArray new]; e->lists = [NSMutableArray new]; e->enter = S_ISDIR(s.st_mode); return e;
}
- (NSArray *) contentsOfDirectoryAtURL: (NSURL *) url includingPropertiesForKeys: (NSArray *) keys options: (NSDirectoryEnumerationOptions) o error: (NSError **) error {
    __block NSError *x = nil; NSMutableArray *a = [NSMutableArray array]; if (!url) { if (error) *error = mk(ENOENT, OpRead, NO, nil, nil); return nil; }
    for (NSURL *u in [self enumeratorAtURL: url includingPropertiesForKeys: keys options: (o & ~8) | 1 errorHandler: ^BOOL(NSURL *w, NSError *f) { x = [f retain]; return NO; }]) [a addObject: u];
    if (x) { [x autorelease]; if (error) *error = x; return nil; } return a;
}
- (NSArray *) mountedVolumeURLsIncludingResourceValuesForKeys: (NSArray *) keys options: (NSVolumeEnumerationOptions) o {
    NSMutableArray *a = [NSMutableArray array]; CFURLEnumeratorRef e = CFURLEnumeratorCreateForMountedVolumes(NULL, o & 2 ? kCFURLEnumeratorSkipInvisibles : 0, NULL); CFURLRef u; while (CFURLEnumeratorGetNextURL(e, &u, NULL) == kCFURLEnumeratorSuccess) { [a addObject: [(NSURL *) u URLByStandardizingPath]]; CFRelease(u); } CFRelease(e); return a;
}
- (NSString *) displayNameAtPath: (NSString *) p { NSString *n = nil; if ([[NSURL fileURLWithPath: p] getResourceValue: &n forKey: @"NSURLLocalizedNameKey" error: NULL] && n) return n; return [p lastPathComponent]; }
- (BOOL) cdMay: (int) op path: (NSString *) a to: (NSString *) b url: (BOOL) url {
    id d = [self delegate]; if (!d) return YES;
    switch (op) {
    case OpCopy: if (url && [d respondsToSelector: @selector(fileManager:shouldCopyItemAtURL:toURL:)]) return [d fileManager: self shouldCopyItemAtURL: [NSURL fileURLWithPath: a] toURL: [NSURL fileURLWithPath: b]]; return ![d respondsToSelector: @selector(fileManager:shouldCopyItemAtPath:toPath:)] || [d fileManager: self shouldCopyItemAtPath: a toPath: b];
    case OpMove: if (url && [d respondsToSelector: @selector(fileManager:shouldMoveItemAtURL:toURL:)]) return [d fileManager: self shouldMoveItemAtURL: [NSURL fileURLWithPath: a] toURL: [NSURL fileURLWithPath: b]]; return ![d respondsToSelector: @selector(fileManager:shouldMoveItemAtPath:toPath:)] || [d fileManager: self shouldMoveItemAtPath: a toPath: b];
    case OpLink: if (url && [d respondsToSelector: @selector(fileManager:shouldLinkItemAtURL:toURL:)]) return [d fileManager: self shouldLinkItemAtURL: [NSURL fileURLWithPath: a] toURL: [NSURL fileURLWithPath: b]]; return ![d respondsToSelector: @selector(fileManager:shouldLinkItemAtPath:toPath:)] || [d fileManager: self shouldLinkItemAtPath: a toPath: b];
    case OpRemove: if (url && [d respondsToSelector: @selector(fileManager:shouldRemoveItemAtURL:)]) return [d fileManager: self shouldRemoveItemAtURL: [NSURL fileURLWithPath: a]]; return ![d respondsToSelector: @selector(fileManager:shouldRemoveItemAtPath:)] || [d fileManager: self shouldRemoveItemAtPath: a];
    } return YES;
}
- (BOOL) cdGoOn: (NSError *) e op: (int) op path: (NSString *) a to: (NSString *) b url: (BOOL) url { // Delegierter darf Fehler übergehen
    id d = [self delegate]; if (!d) return NO;
    switch (op) {
    case OpCopy: if (url && [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:copyingItemAtURL:toURL:)]) return [d fileManager: self shouldProceedAfterError: e copyingItemAtURL: [NSURL fileURLWithPath: a] toURL: [NSURL fileURLWithPath: b]]; return [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:copyingItemAtPath:toPath:)] && [d fileManager: self shouldProceedAfterError: e copyingItemAtPath: a toPath: b];
    case OpMove: return [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:movingItemAtPath:toPath:)] && [d fileManager: self shouldProceedAfterError: e movingItemAtPath: a toPath: b];
    case OpLink: return [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:linkingItemAtPath:toPath:)] && [d fileManager: self shouldProceedAfterError: e linkingItemAtPath: a toPath: b];
    case OpRemove: if (url && [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:removingItemAtURL:)]) return [d fileManager: self shouldProceedAfterError: e removingItemAtURL: [NSURL fileURLWithPath: a]]; return [d respondsToSelector: @selector(fileManager:shouldProceedAfterError:removingItemAtPath:)] && [d fileManager: self shouldProceedAfterError: e removingItemAtPath: a];
    } return NO;
}
- (BOOL) cdTree: (NSString *) a to: (NSString *) b op: (int) op url: (BOOL) url error: (NSError **) error {
    if (![self cdMay: op path: a to: b url: url]) return YES;
    NSAutoreleasePool *pool = [NSAutoreleasePool new]; const char *p = [a fileSystemRepresentation], *q = [b fileSystemRepresentation]; struct stat s, t; int e = 0; BOOL src = NO, ok = YES; NSError *sub = nil;
    if (lstat(p, &s)) { e = errno; src = YES; } else if (!lstat(q, &t)) e = EEXIST;
    else if (S_ISDIR(s.st_mode)) {
        NSArray *n = names(p); if (!n) { e = errno; src = YES; } else if (mkdir(q, 0700)) e = errno;
        else { for (NSString *x in n) if (![self cdTree: [a stringByAppendingPathComponent: x] to: [b stringByAppendingPathComponent: x] op: op url: url error: &sub]) { ok = NO; [sub retain]; break; } if (ok) copyMeta(p, q, &s); }
    } else if (op == OpLink) { if (link(p, q)) e = errno; }
    else if (S_ISLNK(s.st_mode)) { char l[PATH_MAX + 1]; ssize_t n = readlink(p, l, PATH_MAX); if (n < 0) { e = errno; src = YES; } else { l[n] = 0; if (symlink(l, q)) e = errno; else copyMeta(p, q, &s); } }
    else if (S_ISFIFO(s.st_mode)) { if (mkfifo(q, s.st_mode & 07777)) e = errno; }
    else e = copyFile(p, q, &s, &src);
    if (e) { sub = [mk(e, op, src, a, b) retain]; ok = [self cdGoOn: sub op: op path: a to: b url: url]; if (ok) { [sub release]; sub = nil; } }
    [pool release]; [sub autorelease]; if (!ok && error) *error = sub; return ok;
}
// Ordner erst unter einem Hilfsnamen füllen, dann umbenennen: auf dem Mac erscheint die Kopie (Klon) in einem Schritt. Logic Pro öffnete sonst
// aus einem zweiten Faden die halb kopierte Datenbank und legte darin eine leere an.
- (BOOL) cdCopy: (NSString *) a to: (NSString *) b op: (int) op url: (BOOL) url error: (NSError **) error {
    struct stat s, t; const char *q = [b fileSystemRepresentation];
    if ([self delegate] || lstat([a fileSystemRepresentation], &s) || !S_ISDIR(s.st_mode) || !lstat(q, &t)) return [self cdTree: a to: b op: op url: url error: error];
    static _Atomic int nr; char num[40]; snprintf(num, sizeof num, ".clk%d-%d", getpid(), ++nr); NSString *h = [[b stringByDeletingLastPathComponent] stringByAppendingPathComponent: [NSString stringWithUTF8String: num]]; NSError *sub = nil;
    if (![self cdTree: a to: h op: op url: url error: &sub]) {
        [self cdErase: h url: NO error: NULL]; NSError *u = [[sub userInfo] objectForKey: NSUnderlyingErrorKey]; NSString *from = [[sub userInfo] objectForKey: NSFilePathErrorKey], *to = [[sub userInfo] objectForKey: @"NSDestinationFilePath"];
        if (error) *error = mk((int) [u code], op, [sub code] >= 256 && [sub code] < 300, from, [to hasPrefix: h] ? [b stringByAppendingString: [to substringFromIndex: [h length]]] : to); return NO;
    }
    if (!lstat(q, &t)) errno = EEXIST; else if (!rename([h fileSystemRepresentation], q)) return YES;
    int e = errno; [self cdErase: h url: NO error: NULL]; return FAIL(e, op, NO, a, b);
}
- (BOOL) cdErase: (NSString *) a url: (BOOL) url error: (NSError **) error {
    if (![self cdMay: OpRemove path: a to: nil url: url]) return YES;
    NSAutoreleasePool *pool = [NSAutoreleasePool new]; const char *p = [a fileSystemRepresentation]; struct stat s; int e = 0; BOOL ok = YES; NSError *sub = nil;
    if (lstat(p, &s)) e = errno;
    else if (S_ISDIR(s.st_mode)) { NSArray *n = names(p); if (!n) e = errno; else { for (NSString *x in n) if (![self cdErase: [a stringByAppendingPathComponent: x] url: url error: &sub]) { ok = NO; [sub retain]; break; } if (ok && rmdir(p)) e = errno; } }
    else if (unlink(p)) e = errno;
    if (e) { sub = [mk(e, OpRemove, NO, a, nil) retain]; ok = [self cdGoOn: sub op: OpRemove path: a to: nil url: url]; if (ok) { [sub release]; sub = nil; } }
    [pool release]; [sub autorelease]; if (!ok && error) *error = sub; return ok;
}
- (BOOL) cdMove: (NSString *) a to: (NSString *) b url: (BOOL) url error: (NSError **) error {
    if (![self cdMay: OpMove path: a to: b url: url]) return YES;
    struct stat s, t; const char *p = [a fileSystemRepresentation], *q = [b fileSystemRepresentation]; if (lstat(p, &s)) return FAIL(errno, OpMove, YES, a, b);
    if (!lstat(q, &t) && !(s.st_ino == t.st_ino && s.st_dev == t.st_dev)) return FAIL(EEXIST, OpMove, NO, a, b); // gleiche Datei: nur Groß/klein geändert
    if (!rename(p, q)) return YES; if (errno != EXDEV) return FAIL(errno, OpMove, NO, a, b);
    if (![self cdCopy: a to: b op: OpCopy url: url error: error]) { [self cdErase: b url: NO error: NULL]; return NO; } return [self cdErase: a url: NO error: error];
}
#define NEED(x, n) if (!(x)) [NSException raise: NSInvalidArgumentException format: @"*** -[NSFileManager %@]: %s is nil", NSStringFromSelector(_cmd), n]
- (BOOL) copyItemAtPath: (NSString *) a toPath: (NSString *) b error: (NSError **) error { NEED(a, "source path"); NEED(b, "destination path"); return [self cdCopy: a to: b op: OpCopy url: NO error: error]; }
- (BOOL) copyItemAtURL: (NSURL *) a toURL: (NSURL *) b error: (NSError **) error { NEED(a, "source URL"); NEED(b, "destination URL"); return [self cdCopy: [a path] to: [b path] op: OpCopy url: YES error: error]; }
- (BOOL) moveItemAtPath: (NSString *) a toPath: (NSString *) b error: (NSError **) error { NEED(a, "source path"); NEED(b, "destination path"); return [self cdMove: a to: b url: NO error: error]; }
- (BOOL) moveItemAtURL: (NSURL *) a toURL: (NSURL *) b error: (NSError **) error { NEED(a, "source URL"); NEED(b, "destination URL"); return [self cdMove: [a path] to: [b path] url: YES error: error]; }
- (BOOL) linkItemAtPath: (NSString *) a toPath: (NSString *) b error: (NSError **) error { return [self cdCopy: a to: b op: OpLink url: NO error: error]; }
- (BOOL) linkItemAtURL: (NSURL *) a toURL: (NSURL *) b error: (NSError **) error { return [self cdCopy: [a path] to: [b path] op: OpLink url: YES error: error]; }
- (BOOL) removeItemAtPath: (NSString *) a error: (NSError **) error { if (!a) return FAIL(ENOENT, OpRemove, NO, nil, nil); return [self cdErase: a url: NO error: error]; }
- (BOOL) removeItemAtURL: (NSURL *) a error: (NSError **) error { if (!a) return FAIL(ENOENT, OpRemove, NO, nil, nil); return [self cdErase: [a path] url: YES error: error]; }

- (BOOL) createSymbolicLinkAtPath: (NSString *) a withDestinationPath: (NSString *) to error: (NSError **) error { return symlink([to fileSystemRepresentation], [a fileSystemRepresentation]) ? FAIL(errno, OpWrite, NO, a, nil) : YES; }
- (NSString *) destinationOfSymbolicLinkAtPath: (NSString *) a error: (NSError **) error {
    char l[PATH_MAX + 1]; ssize_t n = readlink([a fileSystemRepresentation], l, PATH_MAX); if (n < 0) { FAIL(errno, OpRead, NO, a, nil); return nil; } return [self stringWithFileSystemRepresentation: l length: n];
}
- (NSArray *) contentsOfDirectoryAtPath: (NSString *) a error: (NSError **) error { NSArray *n = a ? names([a fileSystemRepresentation]) : nil; if (!n) FAIL(a ? errno : ENOENT, OpRead, NO, a, nil); return n; }
- (NSArray *) subpathsOfDirectoryAtPath: (NSString *) a error: (NSError **) error {
    NSArray *n = a ? names([a fileSystemRepresentation]) : nil; if (!n) { FAIL(a ? errno : ENOENT, OpRead, NO, a, nil); return nil; }
    NSMutableArray *r = [NSMutableArray array]; for (NSString *x in n) { [r addObject: x]; NSString *p = [a stringByAppendingPathComponent: x]; struct stat s; if (lstat([p fileSystemRepresentation], &s) || !S_ISDIR(s.st_mode)) continue; for (NSString *y in [self subpathsOfDirectoryAtPath: p error: NULL]) [r addObject: [x stringByAppendingPathComponent: y]]; } return r;
}
- (NSDictionary *) attributesOfItemAtPath: (NSString *) a error: (NSError **) error { struct stat s; if (!a || lstat([a fileSystemRepresentation], &s)) { FAIL(a ? errno : ENOENT, OpRead, NO, a, nil); return nil; } return [NSClassFromString(@"NSFileAttributes") attributesWithStat: &s]; }
- (NSDictionary *) fileAttributesAtPath: (NSString *) a traverseLink: (BOOL) follow { struct stat s; const char *p = [a fileSystemRepresentation]; return !p || (follow ? stat(p, &s) : lstat(p, &s)) ? nil : [NSClassFromString(@"NSFileAttributes") attributesWithStat: &s]; }
- (NSArray *) subpathsAtPath: (NSString *) a { return [self subpathsOfDirectoryAtPath: a error: NULL]; }
- (BOOL) createDirectoryAtPath: (NSString *) a withIntermediateDirectories: (BOOL) all attributes: (NSDictionary *) attr error: (NSError **) error {
    NEED(a, "path"); const char *p = [a fileSystemRepresentation]; struct stat s;
    if (mkdir(p, 0777)) {
        int e = errno;
        if (e == EEXIST) { if (all && !stat(p, &s) && S_ISDIR(s.st_mode)) return YES; return FAIL(e, OpWrite, NO, a, nil); }
        NSString *up = [a stringByDeletingLastPathComponent]; if (e != ENOENT || !all || ![up length] || [up isEqualToString: a]) return FAIL(e, OpWrite, NO, a, nil);
        if (![self createDirectoryAtPath: up withIntermediateDirectories: YES attributes: attr error: error]) return NO;
        if (mkdir(p, 0777) && errno != EEXIST) return FAIL(errno, OpWrite, NO, a, nil);
    }
    if ([attr count]) [self setAttributes: attr ofItemAtPath: a error: NULL]; return YES;
}
- (BOOL) createDirectoryAtURL: (NSURL *) a withIntermediateDirectories: (BOOL) all attributes: (NSDictionary *) attr error: (NSError **) error { NEED(a, "URL"); return [self createDirectoryAtPath: [a path] withIntermediateDirectories: all attributes: attr error: error]; }
@end
