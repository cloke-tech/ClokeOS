// EndSession.m - siehe EndSession.h
#import "EndSession.h"
#import "CLAsk.h"
#include <notify.h>
#include <libproc.h>
#include <signal.h>

#define SECONDS 60      // so lange bleibt Zeit, dann geschieht es von selbst
#define PATIENCE 45     // so lange darf ein Programm auf eine Antwort warten

static const char *const listenNames[] = { "org.clokeos.end.logout", "org.clokeos.end.restart", "org.clokeos.end.shutdown", "org.clokeos.end.recovery" };
static const char *const powerNames[] = { NULL, "org.puredarwin.loginwindow.restart", "org.puredarwin.loginwindow.shutdown", "org.clokeos.loginwindow.recovery" };

static uint64_t sessionKey(void)
{
    const char *k = getenv("PD_LOGIN_SESSION");

    return k != NULL ? strtoull(k, NULL, 16) : 0;
}

static void postState(const char *name, uint64_t state)
{
    int token;

    if (notify_register_check(name, &token) != NOTIFY_STATUS_OK)
        return;
    notify_set_state(token, state);
    notify_post(name);
    notify_cancel(token);
}

// ein Zombie hat keinen Pfad mehr
static BOOL alive(pid_t pid)
{
    char path[PROC_PIDPATHINFO_MAXSIZE];

    return pid > 0 && proc_pidpath(pid, path, sizeof(path)) > 0;
}

@implementation EndSession {
    CLAsk *_ask;
    NSTimer *_timer;
    EndKind _kind;
    int _left;
    NSArray *_running;
    NSMutableArray *_linux;     // diese bittet der Compositor, eins nach dem anderen (seine Nachricht trägt nur eins)
    CFAbsoluteTime _since;
}

+ (EndSession *)shared
{
    static EndSession *one;

    if (one == nil)
        one = [[EndSession alloc] init];
    return one;
}

- (void)listen
{
    int token;

    for (int i = EndLogOut; i <= EndRecovery; i++)
        notify_register_dispatch(listenNames[i], &token, dispatch_get_main_queue(), ^(int t) {
            uint64_t state = 0;

            notify_get_state(t, &state);
            [self begin:(EndKind)i ask:state == 0 || state != sessionKey()];
        });
    // ein Programm, das nach dem Sichern gefragt hat, bekam „Abbrechen“ zur Antwort
    notify_register_dispatch("org.clokeos.quit.refused", &token, dispatch_get_main_queue(), ^(int t) {
        if (_running != nil)
            [self stop];
    });
}

- (NSString *)message
{
    NSString *format = _kind == EndLogOut ? NSLocalizedString(@"If you do nothing, you will be logged out automatically in %d seconds.", @"")
                     : _kind == EndShutDown ? NSLocalizedString(@"If you do nothing, the computer will shut down automatically in %d seconds.", @"")
                     : NSLocalizedString(@"If you do nothing, the computer will restart automatically in %d seconds.", @"");

    return [NSString stringWithFormat:format, _left];
}

- (NSString *)verb
{
    return _kind == EndLogOut ? NSLocalizedString(@"Log Out", @"") : _kind == EndShutDown ? NSLocalizedString(@"Shut Down", @"")
                                                                                         : NSLocalizedString(@"Restart", @"");
}

- (void)begin:(EndKind)kind ask:(BOOL)ask
{
    static NSString *const symbols[] = { @"log-out", @"rotate-cw", @"power", @"life-buoy" }, *const colors[] = { @"graphite", @"orange", @"red", @"orange" };
    NSString *question;

    if (_ask != nil || _running != nil)
        return;
    _kind = kind;
    if (!ask) {
        [self quitPrograms];
        return;
    }
    question = kind == EndLogOut ? NSLocalizedString(@"Are you sure you want to quit all apps and log out now?", @"")
             : kind == EndShutDown ? NSLocalizedString(@"Are you sure you want to shut down your computer now?", @"")
             : kind == EndRecovery ? NSLocalizedString(@"Are you sure you want to restart your computer in Recovery now?", @"")
             : NSLocalizedString(@"Are you sure you want to restart your computer now?", @"");
    _left = SECONDS;
    _ask = [CLAsk ask:question message:[self message] symbol:symbols[kind] color:colors[kind] go:[self verb] destructive:NO
               cancel:NSLocalizedString(@"Cancel", @"") done:^(BOOL yes) {
        [self stop];
        if (yes)
            [self quitPrograms];
    }];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(count:) userInfo:nil repeats:YES];
}

- (void)count:(NSTimer *)t
{
    if (--_left > 0) {
        [_ask setMessage:[self message]];
        return;
    }
    [self stop];
    [self quitPrograms];
}

- (void)stop
{
    [_timer invalidate];
    _timer = nil;
    [_ask dismiss];
    _ask = nil;
    _running = nil;
}

- (void)quitPrograms
{
    _running = self.programs != nil ? self.programs() : @[];
    _linux = [NSMutableArray array];
    for (NSDictionary *program in _running) {
        if ([program[@"linux"] boolValue])
            [_linux addObject:program[@"pid"]];
        else
            notify_post([[NSString stringWithFormat:@"org.clokeos.app.quit.%@", program[@"pid"]] UTF8String]);    // CLTheme.m
    }
    _since = CFAbsoluteTimeGetCurrent();
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(step:) userInfo:nil repeats:YES];
}

- (void)step:(NSTimer *)t
{
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    if ([_linux count] > 0) {
        if (now - _since > 0.25) {
            postState("com.clokeos.app.close", [_linux[0] unsignedLongLongValue]);
            [_linux removeObjectAtIndex:0];
            _since = now;
        }
        return;
    }
    for (NSDictionary *program in _running) {
        if (!alive([program[@"pid"] intValue]))
            continue;
        if (now - _since > PATIENCE)
            [self stuck:program[@"name"]];
        return;
    }
    [self finish];
}

- (void)stuck:(NSString *)name
{
    [_timer invalidate];
    _timer = nil;
    _ask = [CLAsk ask:[NSString stringWithFormat:NSLocalizedString(@"\u201c%@\u201d has not quit.", @""), name]
              message:NSLocalizedString(@"It may be waiting for an answer, for example whether to save a document. Unsaved changes are lost if you continue.", @"")
               symbol:@"octagon-alert" color:@"orange" go:[NSString stringWithFormat:NSLocalizedString(@"%@ Anyway", @""), [self verb]]
          destructive:YES cancel:NSLocalizedString(@"Cancel", @"") done:^(BOOL yes) {
        [self stop];
        if (yes)
            [self finish];
    }];
}

- (void)finish
{
    [self stop];
    // die Sitzung ist eine Prozessgruppe: mit ihr endet jedes Programm darin, und die Anmeldung kommt zurück
    if (_kind == EndLogOut)
        kill(0, SIGTERM);
    else
        postState(powerNames[_kind], sessionKey());
}

@end
