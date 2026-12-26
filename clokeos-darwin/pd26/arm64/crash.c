// crash.c - Absturzstelle ausgeben, solange crashreporterd auf arm64 nicht läuft: als dylib bauen und mit DYLD_INSERT_LIBRARIES laden.
// Zeilen "F <Rahmen> <Bibliothek> <Versatz> <Symbol>"; mit atos -o <ungestrippte Bibliothek> <Versatz> kommen die Funktionsnamen
//   xcrun clang -arch arm64 -mmacosx-version-min=11.0 -fno-stack-check -O1 -dynamiclib crash.c -o crash.dylib
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ucontext.h>
#include <unistd.h>
static void zeile(const char *w, unsigned long a) {
    Dl_info i; char b[600]; int n;
    if (a && dladdr((void *)a, &i) && i.dli_fname) { const char *k = strrchr(i.dli_fname, '/');
        n = snprintf(b, sizeof b, "F %s %s 0x%lx %.90s\n", w, k ? k + 1 : i.dli_fname, a - (unsigned long)i.dli_fbase, i.dli_sname ? i.dli_sname : "?"); }
    else n = snprintf(b, sizeof b, "F %s ? 0x%lx ?\n", w, a);
    write(2, b, n);
}
static void h(int s, siginfo_t *si, void *u) {
    ucontext_t *c = u; unsigned long pc = c->uc_mcontext->__ss.__pc, lr = c->uc_mcontext->__ss.__lr, fp = c->uc_mcontext->__ss.__fp; char b[300];
    write(2, b, snprintf(b, sizeof b, "\nSIGNAL %d adr %p x0=%llx x1=%llx x8=%llx sp=%llx pid %d\n", s, si->si_addr, c->uc_mcontext->__ss.__x[0], c->uc_mcontext->__ss.__x[1], c->uc_mcontext->__ss.__x[8], c->uc_mcontext->__ss.__sp, getpid()));
    zeile("pc", pc); zeile("lr", lr);
    for (int k = 0; k < 30 && fp > 0x1000 && !(fp & 7); k++) { unsigned long *f = (unsigned long *)fp, r = f[1], n = f[0]; zeile("..", r); if (n <= fp) break; fp = n; }
    _exit(99);
}
__attribute__((constructor)) static void an(void) {
    static char st[131072]; stack_t t = { .ss_sp = st, .ss_size = sizeof st }; sigaltstack(&t, 0);
    struct sigaction a; memset(&a, 0, sizeof a); a.sa_sigaction = h; a.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &a, 0); sigaction(SIGBUS, &a, 0); sigaction(SIGTRAP, &a, 0); sigaction(SIGILL, &a, 0); sigaction(SIGABRT, &a, 0);
}
