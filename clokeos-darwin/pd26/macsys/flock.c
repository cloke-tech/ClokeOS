// flock [-n|-x|-s|-u] <fd>: sperrt einen offenen Dateideskriptor (wie util-linux flock, nur die fd-Form)
#include <sys/file.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
  int op = LOCK_EX, nb = 0, i = 1;
  for (; i < argc && argv[i][0] == '-'; i++) {
    if (!strcmp(argv[i], "-n")) nb = LOCK_NB;
    else if (!strcmp(argv[i], "-s")) op = LOCK_SH;
    else if (!strcmp(argv[i], "-u")) op = LOCK_UN;
    else if (strcmp(argv[i], "-x")) { fprintf(stderr, "flock: unbekannte Option %s\n", argv[i]); return 64; }
  }
  if (i != argc - 1) { fprintf(stderr, "usage: flock [-n] [-x|-s|-u] fd\n"); return 64; }
  if (flock(atoi(argv[i]), op | nb) != 0) { perror("flock"); return 1; }
  return 0;
}
