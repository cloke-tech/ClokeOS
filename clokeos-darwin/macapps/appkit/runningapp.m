/* NSRunningApplication: das Programm selbst und andere Prozesse mit Namen und Pfad.
 * Darlings AppKit hat die Klasse nicht (Logic Pro fragt +currentApplication schon beim Laden einer Nib);
 * es genügt, was Programme beim Start brauchen: Kennung, Name, Pfade, Zustand. Aktivieren, Verstecken und
 * Beenden gibt es hier nicht (Rückgabe NO), die Fenster verwaltet der Compositor. */
#import <Foundation/Foundation.h>
#import <AppKit/NSWorkspace.h>
#include <libproc.h>
#include <dispatch/dispatch.h>
#include <notify.h>
#include <unistd.h>

@interface NSRunningApplication : NSObject
{
    pid_t _pid;
    NSString *_name;
    NSURL *_bundleURL;
    NSURL *_executableURL;
    NSString *_bundleID;
    NSDate *_launchDate;
}
+ (NSRunningApplication *)currentApplication;
+ (NSRunningApplication *)runningApplicationWithProcessIdentifier:(pid_t)pid;
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)bundleIdentifier;
@property (readonly) pid_t processIdentifier;
@property (readonly, copy) NSString *bundleIdentifier;
@property (readonly, copy) NSString *localizedName;
@property (readonly, copy) NSURL *bundleURL;
@property (readonly, copy) NSURL *executableURL;
@property (readonly, copy) NSDate *launchDate;
@property (readonly, getter=isActive) BOOL active;
@property (readonly, getter=isHidden) BOOL hidden;
@property (readonly, getter=isTerminated) BOOL terminated;
@property (readonly, getter=isFinishedLaunching) BOOL finishedLaunching;
@property (readonly) NSInteger activationPolicy;
@property (readonly) NSInteger executableArchitecture;
@property (readonly) NSInteger ownsMenuBar;
- (BOOL)activateWithOptions:(NSUInteger)options;
- (BOOL)hide;
- (BOOL)unhide;
- (BOOL)terminate;
- (BOOL)forceTerminate;
@end

@implementation NSRunningApplication

- (instancetype)initWithPid:(pid_t)pid
{
    self = [super init];
    if (!self) return nil;
    _pid = pid;
    char path[4096] = "";
    if (proc_pidpath(pid, path, sizeof path) > 0) {
        _executableURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
        // …/Foo.app/Contents/MacOS/Foo -> Bundle
        NSString *p = [NSString stringWithUTF8String:path];
        NSRange r = [p rangeOfString:@".app/Contents/MacOS/" options:NSBackwardsSearch];
        if (r.location != NSNotFound) {
            NSString *bp = [p substringToIndex:r.location + 4];
            _bundleURL = [NSURL fileURLWithPath:bp];
            NSBundle *b = [NSBundle bundleWithPath:bp];
            _bundleID = [[b bundleIdentifier] copy];
            NSString *n = [b objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [b objectForInfoDictionaryKey:@"CFBundleName"];
            _name = [n copy];
        }
        if (!_name) _name = [[p lastPathComponent] copy];
    }
    return self;
}

+ (NSRunningApplication *)currentApplication
{
    static NSRunningApplication *me;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        me = [[NSRunningApplication alloc] initWithPid:getpid()];
        me->_launchDate = [NSDate date];
    });
    return me;
}

+ (NSRunningApplication *)runningApplicationWithProcessIdentifier:(pid_t)pid
{
    if (pid == getpid()) return [self currentApplication];
    if (kill(pid, 0) != 0 && errno != EPERM) return nil;
    return [[NSRunningApplication alloc] initWithPid:pid];
}

+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)bundleIdentifier
{
    NSRunningApplication *me = [self currentApplication];
    return [me.bundleIdentifier isEqualToString:bundleIdentifier] ? @[ me ] : @[];
}

- (pid_t)processIdentifier { return _pid; }
- (NSString *)bundleIdentifier { return _bundleID; }
- (NSString *)localizedName { return _name; }
- (NSURL *)bundleURL { return _bundleURL; }
- (NSURL *)executableURL { return _executableURL; }
- (NSDate *)launchDate { return _launchDate; }
- (BOOL)isActive { return _pid == getpid(); }
- (BOOL)isHidden { return NO; }
- (BOOL)isTerminated { return NO; }
- (BOOL)isFinishedLaunching { return YES; }
- (NSInteger)activationPolicy { return 0; }                 // NSApplicationActivationPolicyRegular
- (NSInteger)executableArchitecture { return 0x0100000C; }  // NSBundleExecutableArchitectureARM64
- (NSInteger)ownsMenuBar { return _pid == getpid(); }
- (BOOL)activateWithOptions:(NSUInteger)options { return NO; }
- (BOOL)hide { return NO; }
- (BOOL)unhide { return NO; }
- (BOOL)terminate { return kill(_pid, SIGTERM) == 0; }
- (BOOL)forceTerminate { return kill(_pid, SIGKILL) == 0; }

@end

/* "Beenden" aus dem Dock und vor Neustart oder Abmelden (pd26/Dock, pd26/MenuBar/EndSession.m) heißt org.clokeos.app.quit.<pid>.
 * Es gilt wie der Eintrag im Menü: das Programm darf noch nach dem Sichern fragen. Für PDs AppKit tut das pd26/theme/CLTheme.m. */
@interface NSObject (ClkQuit)
+ (id)sharedApplication;
- (void)terminate:(id)sender;
@end

__attribute__((constructor)) static void clk_listen_for_quit(void)
{
    char name[64];
    int token;

    snprintf(name, sizeof name, "org.clokeos.app.quit.%d", getpid());
    notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(int t) {
        [[NSClassFromString(@"NSApplication") sharedApplication] terminate:nil];
    });
}
