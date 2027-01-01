/* Administratorrechte für Mac-Programme: -[NSWorkspace requestAuthorizationOfType:completionHandler:] und der NSFileManager, der
 * damit arbeitet. Die Abfrage selbst zeigt das System (pd26/admin): PureDarwins Security-Framework fragt pdauthd, der den Dialog in
 * einem eigenen Konto startet. Das Programm sieht das Passwort nie. Ausgeführt wird über security_authtrampoline.
 *
 * Die Datei steckt zweimal im System: in Darlings AppKit und im Thema, das PureDarwins AppKit in jedes Programm lädt.
 * Wie bei Apple erlaubt eine Genehmigung genau eine Handlung der genehmigten Art. */
#import <Foundation/Foundation.h>
#import <AppKit/NSWorkspace.h>
#include <Security/Authorization.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

#define TRAMPOLINE "/usr/libexec/security_authtrampoline"
#define FORM 9

extern char **environ;

/* Security erst bei Bedarf laden: die meisten Programme fragen nie */
static void *sec(const char *name)
{
    static void *lib;
    static dispatch_once_t once;

    dispatch_once(&once, ^{ lib = dlopen("/System/Library/Frameworks/Security.framework/Versions/A/Security", RTLD_LAZY); });
    return lib != NULL ? dlsym(lib, name) : NULL;
}

#define SEC(f) ((__typeof__(&f))sec(#f))

#ifdef CLOKE_SDK_APPKIT      /* im Thema (pd26/build.sh) mit Apples Kopfdateien, die kennen die Klasse schon */
@interface NSWorkspaceAuthorization () {
#else
typedef NSUInteger NSFileManagerItemReplacementOptions;
@interface NSWorkspaceAuthorization : NSObject {
#endif
@public
    AuthorizationRef _ref;
    NSInteger _type;        // 0 Symlink anlegen, 1 Eigenschaften setzen, 2 Datei ersetzen
    BOOL _used;
}
@end

@implementation NSWorkspaceAuthorization
- (void)dealloc
{
    if (_ref != NULL)
        SEC(AuthorizationFree)(_ref, kAuthorizationFlagDestroyRights);
    [super dealloc];
}
@end

static NSError *cocoaError(NSInteger code, NSString *path)
{
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:path != nil ? [NSDictionary dictionaryWithObject:path forKey:NSFilePathErrorKey] : nil];
}

@implementation NSWorkspace (ClokeAuthorization)
- (void)requestAuthorizationOfType:(NSInteger)type completionHandler:(void (^)(NSWorkspaceAuthorization *, NSError *))handler
{
    handler = [handler copy];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        AuthorizationItem item = { "system.privilege.admin", 0, NULL, 0 };
        AuthorizationRights rights = { 1, &item };
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSWorkspaceAuthorization *a = [[[NSWorkspaceAuthorization alloc] init] autorelease];
        OSStatus e = errAuthorizationDenied;

        a->_type = type;
        if (type >= 0 && type <= 2 && SEC(AuthorizationCreate) != NULL
            && (e = SEC(AuthorizationCreate)(NULL, NULL, kAuthorizationFlagDefaults, &a->_ref)) == errAuthorizationSuccess)
            e = SEC(AuthorizationCopyRights)(a->_ref, &rights, NULL, kAuthorizationFlagInteractionAllowed | kAuthorizationFlagExtendRights, NULL);
        if (e == errAuthorizationSuccess)
            handler(a, nil);
        else    // NSUserCancelledError oder NSWorkspaceAuthorizationInvalidError
            handler(nil, cocoaError(e == errAuthorizationCanceled ? 3072 : 67328, nil));
        [handler release];
        [pool release];
    });
}
@end

@interface ClokeAuthorizedFileManager : NSFileManager {
    NSWorkspaceAuthorization *_authorization;
}
- (void)setAuthorization:(NSWorkspaceAuthorization *)a;
@end

@implementation ClokeAuthorizedFileManager
- (void)setAuthorization:(NSWorkspaceAuthorization *)a
{
    [a retain];
    [_authorization release];
    _authorization = a;
}

- (void)dealloc
{
    [_authorization release];
    [super dealloc];
}

/* ein Befehl mit den Rechten; die Genehmigung ist danach verbraucht */
- (BOOL)run:(NSArray *)command type:(NSInteger)type path:(NSString *)path error:(NSError **)error
{
    AuthorizationExternalForm form;
    posix_spawn_file_actions_t fa;
    const char *argv[16] = { TRAMPOLINE };
    int p[2], high, status = -1, n = 1;
    pid_t pid;
    BOOL ok = NO;

    if (_authorization->_used || _authorization->_type != type) {
        if (error != NULL)
            *error = cocoaError(67328, path);
        return NO;
    }
    _authorization->_used = YES;
    for (NSString *s in command)
        if (n < 15)
            argv[n++] = [s fileSystemRepresentation];
    if (SEC(AuthorizationMakeExternalForm)(_authorization->_ref, &form) == errAuthorizationSuccess && pipe(p) == 0) {
        fcntl(p[0], F_SETFD, FD_CLOEXEC);
        fcntl(p[1], F_SETFD, FD_CLOEXEC);
        high = fcntl(p[0], F_DUPFD_CLOEXEC, 32);
        close(p[0]);
        ok = high >= 0 && write(p[1], &form, sizeof form) == sizeof form;
        close(p[1]);
        posix_spawn_file_actions_init(&fa);
        posix_spawn_file_actions_adddup2(&fa, high, FORM);
        if (ok && (ok = posix_spawn(&pid, TRAMPOLINE, &fa, NULL, (char *const *)argv, environ) == 0)) {
            while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
                ;
            ok = WIFEXITED(status) && WEXITSTATUS(status) == 0;
        }
        posix_spawn_file_actions_destroy(&fa);
        if (high >= 0)
            close(high);
    }
    SEC(AuthorizationFree)(_authorization->_ref, kAuthorizationFlagDestroyRights);
    _authorization->_ref = NULL;
    if (!ok && error != NULL)
        *error = cocoaError(NSFileWriteNoPermissionError, path);
    return ok;
}

- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)to error:(NSError **)error
{
    if (![path isAbsolutePath] || [self fileExistsAtPath:path] || [super destinationOfSymbolicLinkAtPath:path error:NULL] != nil) {
        if (error != NULL)
            *error = cocoaError(NSFileWriteFileExistsError, path);
        return NO;
    }
    return [self run:[NSArray arrayWithObjects:@"/bin/ln", @"-sn", @"--", to, path, nil] type:0 path:path error:error];
}

- (BOOL)createSymbolicLinkAtURL:(NSURL *)url withDestinationURL:(NSURL *)to error:(NSError **)error
{
    return [self createSymbolicLinkAtPath:[url path] withDestinationPath:[to path] error:error];
}

/* Besitzer, Gruppe und Rechte, wie Apple es beschreibt */
- (BOOL)setAttributes:(NSDictionary *)attributes ofItemAtPath:(NSString *)path error:(NSError **)error
{
    id owner = [attributes objectForKey:NSFileOwnerAccountID] ?: [attributes objectForKey:NSFileOwnerAccountName];
    id group = [attributes objectForKey:NSFileGroupOwnerAccountID] ?: [attributes objectForKey:NSFileGroupOwnerAccountName];
    NSNumber *mode = [attributes objectForKey:NSFilePosixPermissions];
    NSString *who = [NSString stringWithFormat:@"%@%@%@", owner ?: @"", group != nil ? @":" : @"", group ?: @""];

    // die Werte sind Argumente, kein Skripttext
    return [self run:[NSArray arrayWithObjects:@"/bin/sh", @"-c",
                      @"[ -z \"$1\" ] || PATH=$PATH:/usr/sbin chown -- \"$1\" \"$3\" || exit 1; [ -z \"$2\" ] || chmod -- \"$2\" \"$3\"", @"sh",
                      who, mode != nil ? [NSString stringWithFormat:@"%lo", [mode unsignedLongValue] & 07777] : @"", path, nil]
                type:1 path:path error:error];
}

/* der Inhalt von neu tritt an die Stelle der alten Datei, deren Besitzer und Rechte bleiben */
- (BOOL)replaceItemAtURL:(NSURL *)old withItemAtURL:(NSURL *)new backupItemName:(NSString *)backup options:(NSFileManagerItemReplacementOptions)options
        resultingItemURL:(NSURL **)result error:(NSError **)error
{
    BOOL ok = [self run:[NSArray arrayWithObjects:@"/bin/sh", @"-c",
                         @"t=\"$2.cloke-$$\"; cp -p -- \"$2\" \"$t\" && cat < \"$1\" > \"$t\" && mv -f -- \"$t\" \"$2\" || { rm -f -- \"$t\"; exit 1; }",
                         @"sh", [new path], [old path], nil] type:2 path:[old path] error:error];

    if (ok) {
        [super removeItemAtPath:[new path] error:NULL];
        if (result != NULL)
            *result = old;
    }
    return ok;
}
@end

@implementation NSFileManager (ClokeAuthorization)
+ (NSFileManager *)fileManagerWithAuthorization:(NSWorkspaceAuthorization *)authorization
{
    ClokeAuthorizedFileManager *m = [[[ClokeAuthorizedFileManager alloc] init] autorelease];

    [m setAuthorization:authorization];
    return m;
}
@end
