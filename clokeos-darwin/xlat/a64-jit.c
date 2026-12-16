// a64-jit.c – zur Laufzeit erzeugter Code (wie ein JIT): schreiben, sys_icache_invalidate, ausführen, an derselben Adresse neu erzeugen.
// Ein Übersetzer muss die alte Übersetzung dabei verwerfen. Dynamisch gegen libSystem.
#include <libkern/OSCacheControl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
int main(void) {
	uint32_t *code = mmap(0, 0x4000, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (code == MAP_FAILED) { puts("a64-jit: mmap FEHLER"); return 1; }
	int bad = 0;
	for (int i = 0; i < 2000; i++) {
		code[0] = 0x52800000 | ((uint32_t)i << 5);  // mov w0, #i
		code[1] = 0xd65f03c0;                       // ret
		sys_icache_invalidate(code, 8);
		if (((int (*)(void))code)() != i) bad++;
	}
	printf("a64-jit: %s (%d falsch)\n", bad ? "FEHLER" : "ok", bad);
	return bad != 0;
}
