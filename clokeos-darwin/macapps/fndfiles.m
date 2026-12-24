/* Datei-Methoden, die Darlings Foundation fehlen (abgeglichen mit den Selektoren, die Logic Pro benutzt, und Apples Klassen):
 *   NSFileManager: replaceItemAtURL:… (jedes sichere Speichern endet damit; ohne sie blieb ein neues Logic-Projekt leer), trashItemAtURL:…,
 *     Verknüpfungen, homeDirectoryForCurrentUser, temporaryDirectory, getRelationship:…, alte copyPath:/movePath:/removeFileAtPath:handler:,
 *     iCloud-Abfragen (kein iCloud: nil bzw. Fehler)
 *   NSURL: fileURLWithPath:relativeToURL:, hasDirectoryPath
 *   NSUndoManager: registerUndoWithTarget:handler:; NSProgress: Anteil, Texte, Art; NSData: initWithBytesNoCopy:length:deallocator:
 * Kategorien in Foundation, ohne ARC. */
#import <Foundation/Foundation.h>
#import <Foundation/NSProgress.h>
#import <objc/runtime.h>
#include <errno.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static NSError *posix_error(int e, NSString *path) {
    NSDictionary *u = path ? [NSDictionary dictionaryWithObject: path forKey: NSFilePathErrorKey] : nil;
    return [NSError errorWithDomain: NSPOSIXErrorDomain code: e userInfo: u];
}
static BOOL fail(NSError **out, int e, NSString *path) { if (out) *out = posix_error(e, path); return NO; }
static BOOL there(NSString *p) { struct stat st; return p && lstat([p fileSystemRepresentation], &st) == 0; }

@implementation NSFileManager (ClokeFiles)
/* new tritt an die Stelle von old. Erst old beiseite, dann new hin; schlägt das fehl, kommt old zurück. */
- (BOOL) replaceItemAtURL: (NSURL *) oldURL withItemAtURL: (NSURL *) newURL backupItemName: (NSString *) backup options: (NSUInteger) opt
         resultingItemURL: (NSURL **) result error: (NSError **) error {
    NSString *o = [oldURL path], *n = [newURL path];
    if (!o || !there(n)) return fail(error, ENOENT, n);
    NSString *dir = [o stringByDeletingLastPathComponent], *aside = nil;
    if (there(o)) {
        aside = [dir stringByAppendingPathComponent: [backup length] ? backup
                 : [NSString stringWithFormat: @".%@.cloke-%d", [o lastPathComponent], getpid()]];
        if (there(aside) && ![self removeItemAtPath: aside error: error]) return NO;
        if (rename([o fileSystemRepresentation], [aside fileSystemRepresentation]) != 0) return fail(error, errno, o);
    }
    BOOL ok = rename([n fileSystemRepresentation], [o fileSystemRepresentation]) == 0;
    if (!ok) {
        int e = errno;
        ok = e == EXDEV ? [self moveItemAtPath: n toPath: o error: error] : fail(error, e, o);
    }
    if (!ok) {
        if (aside) { [self removeItemAtPath: o error: NULL]; rename([aside fileSystemRepresentation], [o fileSystemRepresentation]); }
        return NO;
    }
    if (aside && !(opt & 2)) [self removeItemAtPath: aside error: NULL];   // NSFileManagerItemReplacementWithoutDeletingBackupItem
    if (result) *result = [NSURL fileURLWithPath: o];
    return YES;
}
- (BOOL) trashItemAtURL: (NSURL *) url resultingItemURL: (NSURL **) result error: (NSError **) error {
    NSString *p = [url path], *trash = [NSHomeDirectory() stringByAppendingPathComponent: @".Trash"];
    if (!there(p)) return fail(error, ENOENT, p);
    mkdir([trash fileSystemRepresentation], 0700);
    NSString *name = [p lastPathComponent], *to = [trash stringByAppendingPathComponent: name];
    for (int i = 2; there(to); i++) {
        NSString *s = [NSString stringWithFormat: @"%@ %d", [name stringByDeletingPathExtension], i];
        if ([[name pathExtension] length]) s = [s stringByAppendingPathExtension: [name pathExtension]];
        to = [trash stringByAppendingPathComponent: s];
    }
    if (![self moveItemAtPath: p toPath: to error: error]) return NO;
    if (result) *result = [NSURL fileURLWithPath: to];
    return YES;
}
- (BOOL) createSymbolicLinkAtURL: (NSURL *) at withDestinationURL: (NSURL *) to error: (NSError **) error {
    return [self createSymbolicLinkAtPath: [at path] withDestinationPath: [to path] error: error];
}
- (BOOL) linkItemAtPath: (NSString *) a toPath: (NSString *) b error: (NSError **) error {
    return link([a fileSystemRepresentation], [b fileSystemRepresentation]) == 0 ? YES : fail(error, errno, a);
}
- (BOOL) linkItemAtURL: (NSURL *) a toURL: (NSURL *) b error: (NSError **) error { return [self linkItemAtPath: [a path] toPath: [b path] error: error]; }
- (NSURL *) homeDirectoryForCurrentUser { return [NSURL fileURLWithPath: NSHomeDirectory() isDirectory: YES]; }
- (NSURL *) temporaryDirectory { return [NSURL fileURLWithPath: NSTemporaryDirectory() isDirectory: YES]; }
/* 0 enthält, 1 gleich, 2 etwas anderes */
- (BOOL) getRelationship: (NSInteger *) r ofDirectoryAtURL: (NSURL *) d toItemAtURL: (NSURL *) i error: (NSError **) error {
    NSString *a = [[[d path] stringByResolvingSymlinksInPath] stringByStandardizingPath], *b = [[[i path] stringByResolvingSymlinksInPath] stringByStandardizingPath];
    if (!there(a)) return fail(error, ENOENT, a);
    if (!there(b)) return fail(error, ENOENT, b);
    if (r) *r = [a isEqualToString: b] ? 1 : [b hasPrefix: [a hasSuffix: @"/"] ? a : [a stringByAppendingString: @"/"]] ? 0 : 2;
    return YES;
}
- (BOOL) getRelationship: (NSInteger *) r ofDirectory: (NSUInteger) dir inDomain: (NSUInteger) dom toItemAtURL: (NSURL *) i error: (NSError **) error {
    if (dir == 102) {   // NSTrashDirectory
        return [self getRelationship: r ofDirectoryAtURL: [NSURL fileURLWithPath: [NSHomeDirectory() stringByAppendingPathComponent: @".Trash"]]
                         toItemAtURL: i error: error];
    }
    NSURL *u = [self URLForDirectory: dir inDomain: dom ? dom : 1 appropriateForURL: nil create: NO error: error];
    return u ? [self getRelationship: r ofDirectoryAtURL: u toItemAtURL: i error: error] : NO;
}
- (BOOL) copyPath: (NSString *) a toPath: (NSString *) b handler: (id) h { return [self copyItemAtPath: a toPath: b error: NULL]; }
- (BOOL) movePath: (NSString *) a toPath: (NSString *) b handler: (id) h { return [self moveItemAtPath: a toPath: b error: NULL]; }
- (BOOL) removeFileAtPath: (NSString *) a handler: (id) h { return [self removeItemAtPath: a error: NULL]; }
- (NSArray *) directoryContentsAtPath: (NSString *) p { return [self contentsOfDirectoryAtPath: p error: NULL]; }
/* kein iCloud */
- (id) ubiquityIdentityToken { return nil; }
- (NSURL *) URLForUbiquityContainerIdentifier: (NSString *) i { return nil; }
- (BOOL) setUbiquitous: (BOOL) f itemAtURL: (NSURL *) a destinationURL: (NSURL *) b error: (NSError **) error { return fail(error, ENOTSUP, [a path]); }
- (BOOL) startDownloadingUbiquitousItemAtURL: (NSURL *) a error: (NSError **) error { return fail(error, ENOTSUP, [a path]); }
- (BOOL) evictUbiquitousItemAtURL: (NSURL *) a error: (NSError **) error { return fail(error, ENOTSUP, [a path]); }
@end

@implementation NSURL (ClokeFiles)
+ (NSURL *) fileURLWithPath: (NSString *) p isDirectory: (BOOL) d relativeToURL: (NSURL *) base {
    if (!base || [p isAbsolutePath]) return [self fileURLWithPath: p isDirectory: d];
    NSURL *b = [self fileURLWithPath: [base path] isDirectory: YES];
    NSString *e = [p stringByAddingPercentEscapesUsingEncoding: NSUTF8StringEncoding];
    if (d && ![e hasSuffix: @"/"]) e = [e stringByAppendingString: @"/"];
    return [self URLWithString: e relativeToURL: b];
}
+ (NSURL *) fileURLWithPath: (NSString *) p relativeToURL: (NSURL *) base {
    BOOL d = NO;
    NSString *full = base && ![p isAbsolutePath] ? [[base path] stringByAppendingPathComponent: p] : p;
    [[NSFileManager defaultManager] fileExistsAtPath: full isDirectory: &d];
    return [self fileURLWithPath: p isDirectory: d || [p hasSuffix: @"/"] relativeToURL: base];
}
- (BOOL) hasDirectoryPath { return CFURLHasDirectoryPath((CFURLRef) self); }
- (BOOL) getPromisedItemResourceValue: (id *) v forKey: (NSString *) k error: (NSError **) error { return [self getResourceValue: v forKey: k error: error]; }
@end

@implementation NSObject (ClokeUndo)
- (void) _clkRunUndoBlock: (void (^)(id)) b { b(self); }
@end
@implementation NSUndoManager (ClokeFiles)
- (void) registerUndoWithTarget: (id) t handler: (void (^)(id)) h {
    [self registerUndoWithTarget: t selector: @selector(_clkRunUndoBlock:) object: [[h copy] autorelease]];
}
@end

static char k_kind, k_desc, k_more, k_info;
#define KEEP(k, v) objc_setAssociatedObject(self, &k, v, OBJC_ASSOCIATION_COPY)
@implementation NSProgress (ClokeFiles)
- (instancetype) init { return [self initWithParent: nil userInfo: nil]; }
- (BOOL) isIndeterminate { return [self totalUnitCount] < 0 || [self completedUnitCount] < 0 || ([self totalUnitCount] == 0 && [self completedUnitCount] == 0); }
- (double) fractionCompleted { return [self totalUnitCount] > 0 ? (double) [self completedUnitCount] / [self totalUnitCount] : 0; }
- (BOOL) isFinished { return [self totalUnitCount] > 0 && [self completedUnitCount] >= [self totalUnitCount]; }
- (NSString *) kind { return objc_getAssociatedObject(self, &k_kind); }
- (void) setKind: (NSString *) s { KEEP(k_kind, s); }
- (NSString *) localizedDescription {
    NSString *s = objc_getAssociatedObject(self, &k_desc);
    return s ? s : [NSString stringWithFormat: @"%d%%", (int) ([self fractionCompleted] * 100)];
}
- (void) setLocalizedDescription: (NSString *) s { KEEP(k_desc, s); }
- (NSString *) localizedAdditionalDescription {
    NSString *s = objc_getAssociatedObject(self, &k_more);
    return s ? s : [NSString stringWithFormat: @"%lld / %lld", (long long) [self completedUnitCount], (long long) [self totalUnitCount]];
}
- (void) setLocalizedAdditionalDescription: (NSString *) s { KEEP(k_more, s); }
- (NSDictionary *) userInfo { NSDictionary *d = objc_getAssociatedObject(self, &k_info); return d ? d : [NSDictionary dictionary]; }
- (void) setUserInfoObject: (id) v forKey: (NSString *) k {
    NSMutableDictionary *d = [[[self userInfo] mutableCopy] autorelease];
    if (v) [d setObject: v forKey: k]; else [d removeObjectForKey: k];
    KEEP(k_info, d);
}
- (NSURL *) fileURL { return [[self userInfo] objectForKey: @"NSProgressFileURLKey"]; }
- (void) setFileURL: (NSURL *) u { [self setUserInfoObject: u forKey: @"NSProgressFileURLKey"]; }
- (NSNumber *) estimatedTimeRemaining { return [[self userInfo] objectForKey: @"NSProgressEstimatedTimeRemainingKey"]; }
- (void) becomeCurrentWithPendingUnitCount: (int64_t) n {}   // keine Verkettung mit Unterfortschritten
- (void) resignCurrent {}
@end

@implementation NSData (ClokeFiles)
- (instancetype) initWithBytesNoCopy: (void *) p length: (NSUInteger) n deallocator: (void (^)(void *, NSUInteger)) d {
    self = [self initWithBytes: p length: n];   // Kopie; der Aufrufer darf seinen Speicher sofort freigeben
    if (d) d(p, n);
    return self;
}
@end
