// Kleines Linux-Programm wie ein echtes glibc-Programm: Lader /lib64/ld-linux-x86-64.so.2 (bzw. aarch64), braucht
// libc.so.6 mit glibc-Symbolversionen und startet über __libc_start_main. cloke doctor führt es für "linux-glibc" aus.
// Gebaut ohne glibc-Kopfdateien gegen eine Attrappe von libc.so.6 (libc-stub.c), siehe build.sh.
extern int printf(const char *, ...);
extern const char *gnu_get_libc_version(void);
extern int __libc_start_main(int (*)(int, char **, char **), int, char **, void (*)(void), void (*)(void), void (*)(void), void *);

__attribute__((used)) int real_main(int argc, char **argv, char **envp)
{
	(void)argc; (void)argv; (void)envp;
	printf("glibc programs run (libc %s)\n", gnu_get_libc_version());
	return 0;
}

// Einsprung wie glibcs crt1.o: argc/argv vom Stapel, rdx/x0 = rtld_fini
#if defined(__x86_64__)
__asm__(".text\n.globl _start\n_start:\n	xor %ebp, %ebp\n	mov %rdx, %r9\n	pop %rsi\n	mov %rsp, %rdx\n	and $-16, %rsp\n"
	"	push %rax\n	push %rsp\n	xor %r8d, %r8d\n	xor %ecx, %ecx\n	lea real_main(%rip), %rdi\n	call __libc_start_main@PLT\n	hlt\n");
#else
__asm__(".text\n.globl _start\n_start:\n	mov x29, #0\n	mov x30, #0\n	mov x5, x0\n	ldr x1, [sp]\n	add x2, sp, #8\n	mov x6, sp\n"
	"	adr x0, real_main\n	mov x3, #0\n	mov x4, #0\n	bl __libc_start_main\n	brk #0\n");
#endif
