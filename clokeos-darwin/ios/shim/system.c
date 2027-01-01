// libSystem.I.dylib: PureDarwins libSystem plus Abweichungen für iOS-Programme
#include <stdbool.h>
#include <stdint.h>
// @available(iOS …) fragt hierüber (compiler-rt): eine feste iOS-Version, passend zu dem, was ios/UIKit kennt und UIDevice meldet
typedef struct { uint32_t platform, version; } cloke_ver;
bool _availability_version_check(uint32_t n, const cloke_ver *v);
bool _availability_version_check(uint32_t n, const cloke_ver *v) {
    for (uint32_t i = 0; i < n; i++) if ((v[i].platform == 2 || v[i].platform == 6 || v[i].platform == 7) && v[i].version > 0x110000) return false;
    return true;
}
#ifdef __x86_64__
// Simulator-Programme (x86_64) meinen mit _stat, _readdir ... die Fassungen mit 64-Bit-Inodes; in der libSystem des Macs heißen sie
// ..$INODE64, und unter dem einfachen Namen liegt die alte Fassung mit anderem Aufbau der Strukturen
#define I64(n) __asm__(".text\n.globl _" #n "\n_" #n ": jmp \"_" #n "$INODE64\"\n");
I64(stat) I64(lstat) I64(fstat) I64(fstatat) I64(statfs) I64(fstatfs) I64(getfsstat) I64(getmntinfo) I64(glob) I64(nftw)
I64(opendir) I64(fdopendir) I64(readdir) I64(readdir_r) I64(rewinddir) I64(scandir) I64(alphasort)
#endif
