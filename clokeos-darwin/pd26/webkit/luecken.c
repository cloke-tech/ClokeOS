// luecken.c - was Apples SDK-Header versprechen, PureDarwins libSystem auf arm64 aber nicht hat (pd26/webkit/build.sh bindet es ein)
#include <stddef.h>

__attribute__((visibility("hidden"))) int timingsafe_bcmp(const void *a, const void *b, size_t n)
{
    const volatile unsigned char *p = a, *q = b;
    unsigned char r = 0;
    while (n--) r |= *p++ ^ *q++;
    return r != 0;
}

// macOS 15: os_unfair_lock_lock mit Hinweisen an den Kernel (adaptives Warten). libpas nimmt sie gleich beim Start; ohne die Hinweise ist
// es dieselbe Sperre. Namen über asm, damit es nicht darauf ankommt, was der SDK-Header schon deklariert
extern void sperre(void *l) __asm("_os_unfair_lock_lock");
void sperre_mit_hinweis(void *l, unsigned hinweis) __asm("_os_unfair_lock_lock_with_flags");
void sperre_mit_hinweis(void *l, unsigned hinweis) { (void)hinweis; sperre(l); }
