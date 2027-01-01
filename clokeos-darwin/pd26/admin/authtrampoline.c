// security_authtrampoline - ClokeOS: startet ein Programm als root, wenn ein Administrator es mit seinem Passwort erlaubt hat
//
// setuid root. Aufruf: security_authtrampoline <Programm, absoluter Pfad> [Argumente...]; auf Dateinummer 9 liegt die Berechtigung in
// ihrer äußeren Form (AuthorizationMakeExternalForm). Ob sie gilt, sagt allein pdauthd. Genutzt von admin/CLAdmin.c und von
// AuthorizationExecuteWithPrivileges der Mac-Programme.
#include <Security/Authorization.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define FORM 9

int main(int argc, char **argv)
{
    AuthorizationExternalForm form;
    AuthorizationRef auth = NULL;
    AuthorizationItem item = { "system.privilege.admin", 0, NULL, 0 };
    AuthorizationRights rights = { 1, &item };
    char *env[] = { "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/var/root", "USER=root", "LOGNAME=root", NULL };
    size_t got = 0;
    ssize_t n;

    if (argc < 2 || argv[1][0] != '/' || geteuid() != 0)
        return 64;
    while (got < sizeof form && (n = read(FORM, (char *)&form + got, sizeof form - got)) != 0) {
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0)
            break;
        got += (size_t)n;
    }
    close(FORM);
    if (got != sizeof form)
        return 64;
    // ganz root: Shells geben geliehene Rechte sonst wieder ab, und pdauthd sieht denselben Benutzer
    if (setgid(0) != 0 || setuid(0) != 0)
        return 77;
    if (AuthorizationCreateFromExternalForm(&form, &auth) != errAuthorizationSuccess
        || AuthorizationCopyRights(auth, &rights, NULL, kAuthorizationFlagDefaults, NULL) != errAuthorizationSuccess) {
        fprintf(stderr, "security_authtrampoline: not authorized\n");
        return 77;
    }
    memset(&form, 0, sizeof form);
    for (int fd = 3, max = getdtablesize(); fd < max; fd++)
        fcntl(fd, F_SETFD, FD_CLOEXEC);
    execve(argv[1], argv + 1, env);
    fprintf(stderr, "security_authtrampoline: %s: %s\n", argv[1], strerror(errno));
    return 127;
}
