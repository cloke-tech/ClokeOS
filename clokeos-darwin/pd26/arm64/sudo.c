// sudo.c - ClokeOS: kleines sudo für das arm64-Abbild, dessen Basis weder sudo noch su mitbringt.
//
// Gleiche Regel wie auf x86_64 (/etc/sudoers.d/admin: "%admin ALL=(ALL) NOPASSWD: ALL"): Wer zur Gruppe admin gehört, darf ohne
// Kennwort jeden Befehl starten, alle anderen keinen. Versteht -n -S -E -H -b -k -K -v -p -u <konto> -i -s -- und VAR=wert.
// Der Befehl bekommt eine neue Umgebung und nur die drei Standardkanäle.

#include <ctype.h>
#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define ADMIN 80
static const char PATHS[] = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/sbin";
extern char **environ;

static void die(const char *what, const char *arg)
{
    fprintf(stderr, "sudo: %s%s%s\n", what, arg ? ": " : "", arg ? arg : "");
    exit(1);
}

static int isAdmin(const struct passwd *p)
{
    int groups[256], n = 256;

    if (p->pw_uid == 0)
        return 1;
    if (getgrouplist(p->pw_name, (int)p->pw_gid, groups, &n) < 0)
        n = 256;
    for (int i = 0; i < n; i++)
        if (groups[i] == ADMIN)
            return 1;
    return 0;
}

// Befehl ohne Schrägstrich nur in den Systemordnern suchen, nie im PATH des Aufrufers
static const char *find(const char *name)
{
    static char full[1024];
    char list[sizeof PATHS];
    struct stat st;

    if (strchr(name, '/'))
        return name;
    strcpy(list, PATHS);
    for (char *d = strtok(list, ":"); d; d = strtok(NULL, ":")) {
        if (snprintf(full, sizeof full, "%s/%s", d, name) < (int)sizeof full && stat(full, &st) == 0 && S_ISREG(st.st_mode) && (st.st_mode & 0111))
            return full;
    }
    return NULL;
}

int main(int argc, char **argv)
{
    static const char *const keep[] = { "TERM", "COLORTERM", "LANG", "LC_ALL", "LC_CTYPE", "DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR" };
    enum { KEEP = sizeof keep / sizeof *keep };
    char *kept[KEEP], num[32], shell[1024], *args[4];
    const char *target = "root", *file;
    int i = 1, login = 0, sh = 0, background = 0, idle = 0;
    uid_t uid = getuid();
    gid_t gid = getgid();
    struct passwd *p;
    char *name;

    if (geteuid() != 0)
        die("not installed setuid root", NULL);
    for (; i < argc && argv[i][0] == '-'; i++) {
        if (!strcmp(argv[i], "--")) {
            i++;
            break;
        }
        for (const char *c = argv[i] + 1; *c; c++) {
            if (*c == 'u' || *c == 'p') {
                const char *value = c[1] ? c + 1 : ++i < argc ? argv[i] : NULL;

                if (!value)
                    die("option needs a value", *c == 'u' ? "-u" : "-p");
                if (*c == 'u')
                    target = value;
                break;
            }
            if (*c == 'i') login = 1;
            else if (*c == 's') sh = 1;
            else if (*c == 'b') background = 1;
            else if (*c == 'k' || *c == 'K' || *c == 'v') idle = 1;
            else if (!strchr("nSEH", *c)) die("unknown option", argv[i]);
        }
    }
    if (!(p = getpwuid(uid)))
        die("unknown user", NULL);
    if (!isAdmin(p)) {
        fprintf(stderr, "sudo: %s is not an administrator of this computer\n", p->pw_name);
        return 1;
    }
    name = strdup(p->pw_name);
    if (!(p = getpwnam(target)))
        die("unknown user", target);

    // neue Umgebung: wenige Werte des Aufrufers, der Rest vom Zielkonto
    for (int k = 0; k < KEEP; k++) {
        const char *v = getenv(keep[k]);

        kept[k] = v ? strdup(v) : NULL;
    }
    if (!(environ = calloc(1, sizeof *environ)))
        die("out of memory", NULL);
    for (int k = 0; k < KEEP; k++)
        if (kept[k])
            setenv(keep[k], kept[k], 1);
    setenv("PATH", PATHS, 1);
    setenv("HOME", p->pw_dir, 1);
    setenv("USER", p->pw_name, 1);
    setenv("LOGNAME", p->pw_name, 1);
    setenv("SHELL", p->pw_shell && *p->pw_shell ? p->pw_shell : "/bin/sh", 1);
    setenv("SUDO_USER", name, 1);
    snprintf(num, sizeof num, "%u", uid);
    setenv("SUDO_UID", num, 1);
    snprintf(num, sizeof num, "%u", gid);
    setenv("SUDO_GID", num, 1);
    for (; i < argc && (isalpha((unsigned char)argv[i][0]) || argv[i][0] == '_') && strchr(argv[i], '=') && !memchr(argv[i], '/', strcspn(argv[i], "=")); i++) {
        char *eq = strchr(argv[i], '=');

        *eq = 0;
        setenv(argv[i], eq + 1, 1);
        *eq = '=';
    }

    if (i >= argc && !login && !sh) {
        if (idle)
            return 0;
        fprintf(stderr, "usage: sudo [-nEHbis] [-u user] [VAR=value] command [arguments]\n");
        return 1;
    }
    for (int fd = getdtablesize() - 1; fd > 2; fd--)
        close(fd);
    if (setgid(p->pw_gid) || initgroups(p->pw_name, (int)p->pw_gid) || setuid(p->pw_uid))
        die("cannot switch user", strerror(errno));
    if (p->pw_uid != 0 && setuid(0) == 0)
        die("cannot give up root", NULL);
    umask(022);

    if (login || sh) {
        const char *base = getenv("SHELL"), *slash = strrchr(base, '/');
        int n = 0;

        if (login && chdir(p->pw_dir))
            chdir("/");
        snprintf(shell, sizeof shell, "%s%s", login ? "-" : "", slash ? slash + 1 : base);
        if (i >= argc) {
            args[n++] = shell;
            args[n] = NULL;
            execv(base, args);
            die(base, strerror(errno));
        }
        // Befehl in der Shell: Argumente bleiben getrennt
        char **v = calloc((size_t)(argc - i) + 5, sizeof *v);

        v[n++] = shell;
        v[n++] = "-c";
        v[n++] = "\"$@\"";
        v[n++] = shell;
        while (i < argc)
            v[n++] = argv[i++];
        execv(base, v);
        die(base, strerror(errno));
    }
    if (!(file = find(argv[i])))
        die("command not found", argv[i]);
    if (background) {
        pid_t child = fork();

        if (child < 0)
            die("fork", strerror(errno));
        if (child > 0)
            return 0;
        signal(SIGINT, SIG_IGN);
    }
    execv(file, argv + i);
    die(file, strerror(errno));
}
