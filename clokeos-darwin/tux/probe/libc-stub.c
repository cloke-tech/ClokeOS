// Attrappe von glibcs libc.so.6 nur zum Linken von glibc-probe (kommt nicht ins Image)
int printf(const char *f, ...) { (void)f; return 0; }
const char *gnu_get_libc_version(void) { return ""; }
int __libc_start_main(void *m, int c, char **v, void *i, void *f, void *r, void *s) { (void)m; (void)c; (void)v; (void)i; (void)f; (void)r; (void)s; return 0; }
