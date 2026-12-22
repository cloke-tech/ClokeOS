// Regressionstest für a64run: vm_allocate/vm_map ohne ANYWHERE scheitern bei belegtem Bereich (sonst zerstört realloc großer Blöcke Nachbarn), task_threads.
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void) {
	int bad = 0; mach_vm_address_t a = 0, b;
	if (mach_vm_allocate(mach_task_self(), &a, 0x40000, VM_FLAGS_ANYWHERE)) return 2;
	mach_vm_deallocate(mach_task_self(), a + 0x20000, 0x20000);
	memset((void *)a, 0x5a, 0x20000);
	b = a; kern_return_t r = mach_vm_allocate(mach_task_self(), &b, 0x8000, VM_FLAGS_FIXED); printf("belegt: r=%d (soll 3) erstes Byte %#x (soll 0x5a)\n", r, *(unsigned char *)a); bad += r != 3 || *(unsigned char *)a != 0x5a;
	b = a + 0x20000; r = mach_vm_allocate(mach_task_self(), &b, 0x8000, VM_FLAGS_FIXED); printf("frei: r=%d (soll 0) gleich %d\n", r, b == a + 0x20000); bad += r != 0 || b != a + 0x20000;
	b = a; r = mach_vm_map(mach_task_self(), &b, 0x8000, 0, VM_FLAGS_FIXED, 0, 0, 0, 3, 7, 1); printf("vm_map belegt: r=%d (soll 3)\n", r); bad += r != 3;
	b = a; r = mach_vm_map(mach_task_self(), &b, 0x8000, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, 0, 0, 0, 3, 7, 1); printf("vm_map overwrite: r=%d gleich %d Byte %#x (soll 0)\n", r, b == a, *(unsigned char *)a); bad += r || b != a || *(unsigned char *)a;
	enum { N = 40 }; unsigned char *p[N]; size_t n[N];
	for (int i = 0; i < N; i++) { n[i] = 0x30000 + i * 0x1000; p[i] = malloc(n[i]); memset(p[i], i + 1, n[i]); }
	for (int k = 0; k < 6; k++) for (int i = 0; i < N; i++) { size_t m = n[i] + 0x14000; p[i] = realloc(p[i], m); memset(p[i] + n[i], i + 1, m - n[i]); n[i] = m; }
	int k = 0; for (int i = 0; i < N; i++) for (size_t o = 0; o < n[i]; o += 0x800) k += p[i][o] != i + 1;
	printf("realloc: %d falsch\n", k); bad += k != 0;
	thread_act_array_t l; mach_msg_type_number_t cnt = 99; r = task_threads(mach_task_self(), &l, &cnt); printf("task_threads r=%d (soll 0)\n", r); bad += r != 0;
	printf("a64-vm: %s\n", bad ? "FEHLER" : "ok"); return bad != 0;
}
