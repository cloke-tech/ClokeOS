// CLAdmin.c - siehe CLAdmin.h
#include "CLAdmin.h"
#include <Security/Authorization.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

#define TRAMPOLINE "/usr/libexec/security_authtrampoline"
#define FORM 9

extern char **environ;
static AuthorizationRef authorization;      // nur auf der Warteschlange unten angelegt, danach unverändert

static CLAdminAnswer ask(void)
{
    AuthorizationItem item = { "system.privilege.admin", 0, NULL, 0 };
    AuthorizationRights rights = { 1, &item };
    OSStatus e;

    if (authorization == NULL && AuthorizationCreate(NULL, NULL, kAuthorizationFlagDefaults, &authorization) != errAuthorizationSuccess)
        return CLAdminDenied;
    e = AuthorizationCopyRights(authorization, &rights, NULL, kAuthorizationFlagInteractionAllowed | kAuthorizationFlagExtendRights, NULL);
    return e == errAuthorizationSuccess ? CLAdminGranted : e == errAuthorizationCanceled ? CLAdminCancelled : CLAdminDenied;
}

void CLAdminAsk(void (^done)(CLAdminAnswer))
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;

    if (getuid() == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(CLAdminGranted); });
        return;
    }
    dispatch_once(&once, ^{ queue = dispatch_queue_create("org.clokeos.admin", NULL); });
    dispatch_async(queue, ^{
        CLAdminAnswer a = ask();

        dispatch_async(dispatch_get_main_queue(), ^{ done(a); });
    });
}

int CLAdminSpawn(pid_t *pid, const posix_spawn_file_actions_t *fa, char *const argv[])
{
    AuthorizationExternalForm form;
    posix_spawn_file_actions_t own;
    char **args;
    int n = 0, p[2], high, e;

    if (getuid() == 0)
        return posix_spawn(pid, argv[0], fa, NULL, argv, environ);
    if (authorization == NULL || AuthorizationMakeExternalForm(authorization, &form) != errAuthorizationSuccess)
        return EPERM;
    if (pipe(p) != 0)
        return errno;
    // kein anderer Kindprozess darf die Berechtigung erben; auf 9 kommt sie erst im Helfer selbst
    fcntl(p[0], F_SETFD, FD_CLOEXEC);
    fcntl(p[1], F_SETFD, FD_CLOEXEC);
    high = fcntl(p[0], F_DUPFD_CLOEXEC, 32);
    close(p[0]);
    e = high < 0 || write(p[1], &form, sizeof form) != sizeof form ? EIO : 0;
    close(p[1]);
    while (argv[n] != NULL)
        n++;
    args = calloc((size_t)n + 2, sizeof *args);
    if (e == 0 && args != NULL) {
        args[0] = TRAMPOLINE;
        for (int i = 0; i < n; i++)
            args[i + 1] = argv[i];
        if (fa != NULL)
            own = *fa;
        else
            posix_spawn_file_actions_init(&own);
        posix_spawn_file_actions_adddup2(&own, high, FORM);
        e = posix_spawn(pid, TRAMPOLINE, &own, NULL, args, environ);
        if (fa == NULL)
            posix_spawn_file_actions_destroy(&own);
        else
            *(posix_spawn_file_actions_t *)fa = own;    // adddup2 kann den Speicher verlegt haben; der Aufrufer gibt ihn frei
    }
    free(args);
    if (high >= 0)
        close(high);
    return e;
}
