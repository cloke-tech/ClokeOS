// tux – Linux-Programme auf ClokeOS (Darwin/XNU). Gemeinsame Deklarationen.
#ifndef TUX_H
#define TUX_H
#define _DARWIN_C_SOURCE 1
#include <stdint.h>
#include <sys/types.h>
#include <stddef.h>
#include <sys/ucontext.h>
#include <limits.h>
#include <signal.h>
#include <time.h>

#if defined(__aarch64__)
#define TUX_ARM64 1
#define TUX_EM 183
#define TUX_NAME "aarch64"
#elif defined(__x86_64__)
#define TUX_X86_64 1
#define TUX_EM 62
#define TUX_NAME "x86_64"
#else
#error "nur arm64 und x86_64"
#endif

// Seitengröße, die dem Linux-Programm gemeldet wird (AT_PAGESZ): die des Darwin-Kerns,
// 16 KiB auf arm64 und 4 KiB auf x86_64
extern size_t tux_page;
// tux-low (docs/android-apps.md) gibt es für beide Prozessoren: TUX_LOW steht für das, was ART immer braucht (Echtzeitsignale,
// Registerstand für Signal-Handler), TUX_P4K für die 4-KiB-Seiten, die nur auf arm64 nachgebildet werden müssen
#if defined(TUX_LOW) && defined(TUX_ARM64)
#define TUX_P4K
#endif
// Seitengröße aus Sicht des Linux-Programms: wie tux_page, außer in tux-low (page4k.c), das immer 4 KiB meldet
#ifdef TUX_P4K
#define TUX_GPAGE 4096UL
long tux_host_mmap(uint64_t addr, uint64_t len, int prot, int flags, int fd, int64_t off);   // sys.c: Darwin-Seiten
long tux_p4k_mmap(uint64_t addr, uint64_t len, int prot, int flags, int fd, int64_t off);
long tux_p4k_munmap(uint64_t a, uint64_t len);
long tux_p4k_mprotect(uint64_t a, uint64_t len, int prot);
long tux_p4k_mremap(uint64_t a, uint64_t os, uint64_t ns, int flags, uint64_t to);
long tux_p4k_dontneed(uint64_t a, uint64_t len);
int tux_p4k_mapped(uint64_t a, uint64_t len);
void tux_p4k_after_fork(void);
#else
#define TUX_GPAGE tux_page
#endif
void tux_touch(void *addr, size_t len, int prot);   // Seiten nach mprotect einmal anfassen (arm64: Seitenfehler löschen x18)

// Zustand des Linux-Prozesses
extern char tux_root[PATH_MAX];        // Wurzel, standardmäßig /TUX
extern char tux_cwd[PATH_MAX];         // Arbeitsordner aus Sicht von Linux
extern char tux_exe[PATH_MAX];         // Programm aus Sicht von Linux (für /proc/self/exe)
extern char tux_self[PATH_MAX];        // Pfad dieses Programms (für execve)
extern int tux_trace;

// Register der angehaltenen Stelle, an der das Linux-Programm einen Systemaufruf gemacht hat
typedef struct tux_regs {
	uint64_t nr, a[6];     // Nummer und Argumente (Linux-ABI)
	uint64_t *ret;         // hierhin kommt das Ergebnis
	uint64_t *sp, *pc;     // Stapelzeiger und Befehlszähler des Aufrufers (änderbar, z. B. clone)
	void *uc;              // Darwin-Kontext
} tux_regs;

long tux_syscall(tux_regs *r);
// mmap für das Linux-Programm: auf x86_64 ohne Adresswunsch unterhalb von 4 GiB (der FS-Zeiger geht nur über einen
// LDT-Eintrag mit 32-Bit-Basis)
void *tux_mmap(void *want, size_t len, int prot, int flags);
long tux_arch_prctl(tux_regs *r, long code, uint64_t addr);
void tux_sys_init(void);

// Threads (thr.c): ein Linux-Thread ist ein Darwin-pthread
#include <pthread.h>
typedef struct tux_thr {
	int tid;
	pthread_t pt;
	uint64_t clear_tid;          // CLONE_CHILD_CLEARTID / set_tid_address
	void *altstack;              // Signalstapel für tux' Handler (thr.c), NULL im Hauptthread und bei vfork-Kindern
	void *host_sp;               // Stapel des pthreads (zum Beenden, wenn der Gaststapel schon weg sein kann)
	int ldt_idx;                 // x86_64: LDT-Eintrag für FS
	uint64_t ldt_cur;
	uint64_t defer_addr, defer_len;   // eigener Stapel, dessen munmap erst auf dem pthread-Stapel passiert
	uint64_t rt_pend, rt_mask;   // TUX_LOW: anstehende und gesperrte Echtzeitsignale (Bit n-1 = Signal n, sig.c)
	struct tux_vfork *vf;        // gesetzt, solange dieser Thread ein vfork-Kind (CLONE_VM|CLONE_VFORK) ist (vfork.c)
	struct tux_thr *next;
	uint64_t as_sp, as_size; int as_on;     // sigaltstack: nur gemerkt, Handler laufen auf dem Stapel des Threads
} tux_thr;
tux_thr *tux_cur(void);
tux_thr *tux_thread_new(void);
void tux_thread_attach(tux_thr *t);
void tux_threads_init(void);
char tux_thread_state(int tid);
void tux_threads_after_fork(void);
// vfork.c: CLONE_VM|CLONE_VFORK als Thread im selben Speicher, execve über posix_spawn
long tux_vfork_clone(tux_regs *r, unsigned long fl, uint64_t stack, uint64_t ptid);
int tux_vfork_syscall(tux_regs *r, long *ret);
void tux_vfork_after(tux_regs *r, long v);
void tux_vfork_end(tux_thr *t);
void tux_vfork_altstack(tux_thr *t);
void tux_thread_altstack(tux_thr *t);
extern __thread struct tux_vfork *tux_pending_vf;
// PR_SET_PDEATHSIG: Signal, wenn der Elternprozess endet; gilt über execve hinweg (Option -P), nicht über fork (thr.c)
extern int tux_pdeath_sig;       // Linux-Nummer, 0 = aus
extern __thread int tux_pdeath_vf;   // dasselbe für ein vfork-Kind, das sich den Speicher mit dem Elternprozess teilt
extern int tux_forked;           // Kind von fork() ohne execve
long tux_pdeath_set(int sig);
void tux_pdeath_start(int sig, pid_t parent);
long tux_exec_argv(const char *path, char **argv, char **nargv, int max, char *canon);
uint64_t tux_cur_tls(void);
const char *tux_map_find(uint64_t a, uint64_t *off);
// gs.c: GS-Basis des Gastes (ARCH_SET_GS)
long tux_arch_gs(long code, uint64_t addr);
void tux_gs_guest_call(void (*fn)(void *), void *arg);
void tux_gs_thread_gone(void);
void tux_gs_before_fork(void);
void tux_gs_after_fork(void);
#ifdef TUX_X86_64
void tux_gs_guest(void);
void *tux_host_fxsave(ucontext_t *uc);
#endif
extern int tux_fork_child;   // gesetzt im Kind nach fork(), bis der Handler zurückkehrt
extern uint64_t tux_stack_lo;   // unteres Ende des Hauptstapels
void tux_thread_exit(int code) __attribute__((noreturn));
long tux_tgkill(long pid, long tid, long sig);
long tux_membarrier(long cmd, long flags);
int tux_rt_carrier(int sig);     // Darwin-Signal, das ein Echtzeitsignal trägt; 0 = kein Handler (sig.c)
void tux_rt_recheck(tux_thr *t);
long tux_futex(uint32_t *uaddr, int op, uint32_t val, const struct timespec *to, uint32_t *uaddr2, uint32_t val3);
long tux_thread_spawn(tux_regs *r, unsigned long fl, uint64_t stack, uint64_t ptid, uint64_t ctid, uint64_t tls);
void tux_tls_new(uint64_t tls);   // neuer Thread: Thread-Zeiger setzen (x86_64: eigener LDT-Eintrag)
void tux_tls_free(void);

// epoll, eventfd, timerfd, signalfd (fdx.c)
long tux_eventfd(unsigned initval, long flags);
long tux_epoll_create(long flags);
long tux_epoll_ctl(int epfd, int op, int fd, const void *ev);
long tux_epoll_wait(int epfd, void *out, int max, long timeout_ms, const uint64_t *sigmask);
long tux_timerfd_create(long clockid, long flags);
long tux_timerfd_settime(int fd, long flags, const int64_t *nv, int64_t *old);
long tux_timerfd_gettime(int fd, int64_t *cur);
long tux_signalfd(int fd, uint64_t mask, long flags);
int tux_fdx_read(int fd, void *buf, size_t n, long *ret);
int tux_fdx_write(int fd, const void *buf, size_t n, long *ret);
void tux_fdx_dup(int oldfd, int newfd);
int tux_fdx_kind(int fd);
void tux_fdx_mark_seqpkt(int fd);
void tux_fdx_mark_input(int fd);

// Eingabegeräte über den Dienst tux-input (input.c)
struct stat;
int tux_input_dir(const char *guest, char *host);
int tux_input_guest(const char *host, char *guest);
int tux_input_open(const char *host, int flags, long *ret);
int tux_input_fdpath(int dirfd);
long tux_input_read(int fd, void *buf, size_t n);
void tux_input_stat(const char *host, int fd, struct stat *s);
long tux_input_ioctl(int fd, uint32_t req, void *arg);

// Grafikkarte über /dev/dri (gpu.c)
void tux_gpu_rdev(mode_t mode, unsigned *ma, unsigned *mi);
int tux_gpu_ioctl(int fd, uint32_t req, void *arg, long *ret);
int tux_gpu_usable(const char *runtime);
int tux_uevent_is(int fd);
void tux_uevent_close(int fd);
long tux_uevent_socket(long type);
long tux_uevent_bind(int fd);
int tux_uevent_from(const void *sa, unsigned l);
int tux_seq_read(int fd, void *buf, size_t n, long *ret);
int tux_seq_write(int fd, const void *buf, size_t n, long *ret);
void tux_seq_scan(void);
void tux_sock_after_fork(void);
extern int tux_trace_nr_on;
extern uint8_t tux_trace_nr[512];
void tux_seq_adopt(int fd);
void tux_host_to_guest(const char *h, char *g);

long tux_inotify_init(long flags);
long tux_inotify_add(int fd, const char *guest_path, uint32_t mask);
long tux_inotify_rm(int fd, int wd);
int tux_ino_read(int fd, void *buf, size_t n, long *ret);
void tux_ino_dup(int oldfd, int newfd);
int tux_ino_pending(int fd);
void tux_ino_close(int fd);
long tux_memfd_create(const char *name, unsigned flags);

// /proc (proc.c)
int tux_proc_prepare(const char *rest, char *rootout);
void tux_proc_setargs(char **argv, char **envp);

// Sockets (sock.c)
long tux_socket(long domain, long type, long proto);
long tux_socketpair(long domain, long type, long proto, int *sv);
long tux_bind(int fd, const void *a, uint32_t al);
long tux_connect(int fd, const void *a, uint32_t al);
long tux_listen(int fd, int backlog);
long tux_accept(int fd, void *a, uint32_t *alp, long flags);
long tux_getsockname(int fd, void *a, uint32_t *alp);
long tux_getpeername(int fd, void *a, uint32_t *alp);
long tux_shutdown(int fd, int how);
long tux_sendto(int fd, const void *buf, size_t n, long flags, const void *a, uint32_t al);
long tux_recvfrom(int fd, void *buf, size_t n, long flags, void *a, uint32_t *alp);
long tux_sendmsg(int fd, void *lm, long flags);
long tux_recvmsg(int fd, void *lm, long flags);
long tux_sendmmsg(int fd, void *vec, unsigned vlen, long flags);
long tux_recvmmsg(int fd, void *vec, unsigned vlen, long flags);
long tux_setsockopt(int fd, long level, long name, const void *val, uint32_t len);
long tux_getsockopt(int fd, long level, long name, void *val, uint32_t *len);
void tux_fdx_close(int fd);

// Thread-Zeiger des Linux-Programms (TLS), pro Thread
void tux_set_tp(uint64_t tp);
uint64_t tux_get_tp(void);

// Signale
void tux_signals_init(void);
long tux_sigaction(long sig, const void *act, void *old, size_t size);
long tux_sigtimedwait(const uint64_t *set, void *info, const struct timespec *to, size_t size);   // sig.c
long tux_sigprocmask(long how, const uint64_t *set, uint64_t *old, size_t size);
int tux_sig_l2d(int s);
int tux_sig_d2l(int s);
void tux_guest_to_host_sigset(uint64_t l, sigset_t *d);

// Pfade
void tux_guest_to_host(const char *g, char *h);
int tux_resolve(int dirfd, const char *path, int follow, char *host, char *guest);
const char *tux_errstr(int e);

// Fehlernummern Darwin -> Linux
int tux_errno(int e);

// ELF laden und starten
int tux_exec(const char *guest_path, char **argv, char **envp, int depth);
void tux_patch_range(void *addr, size_t len);
void tux_patch_file(int fd, uint64_t off, void *addr, size_t len);

#endif
