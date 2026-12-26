// luecken.c - was Apples SDK-Header versprechen, PureDarwins libSystem auf arm64 aber nicht hat (pd26/webkit/build.sh bindet es ein)
#include <stddef.h>

__attribute__((visibility("hidden"))) int timingsafe_bcmp(const void *a, const void *b, size_t n)
{
    const volatile unsigned char *p = a, *q = b;
    unsigned char r = 0;
    while (n--) r |= *p++ ^ *q++;
    return r != 0;
}
