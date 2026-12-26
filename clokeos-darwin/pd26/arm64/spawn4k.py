#!/usr/bin/env python3
"""spawn4k.py <libsystem_kernel.dylib>: posix_spawnattr_init soll auch psa_4k auf null setzen (arm64).

PDs __posix_spawnattr_init setzt psa_no_smt (Versatz 104) und psa_tecs (106), aber nicht psa_4k (105), und der Speicher kommt
ungelöscht aus malloc. Ist das unterste Bit zufällig gesetzt, startet der Kernel das Programm mit 4-KiB-Seiten und lehnt es mit
EBADMACHO ("Malformed Mach-o file") ab: Programme gehen dann manchmal nicht auf, und Homebrews Sandbox stirbt mit SIGKILL.
Auf macOS fällt es nicht auf, weil free dort den Speicher löscht. Aus "strb wzr, [xN, #104]" wird "strh wzr, [xN, #104]".
Danach neu signieren (codesign -f -s -)."""
import struct
import sys

p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
if struct.unpack_from('<II', d)[:2] != (0xfeedfacf, 0x100000c):
    sys.exit(f'{p}: kein arm64-Mach-O')
w = struct.unpack(f'<{len(d) // 4}I', d[:len(d) // 4 * 4])
alt = {0x3901a01f | n << 5: n for n in range(31)}
fertig = {0x7900d01f | n << 5: n for n in range(31)}
def nahe(i, n):  # strb wzr, [xN, #106] in der Nähe: dieselbe Funktion
    return (0x3901a81f | n << 5) in w[max(0, i - 48):i + 48]
treffer = [i for i, x in enumerate(w) if x in alt and nahe(i, alt[x])]
schon = [i for i, x in enumerate(w) if x in fertig and nahe(i, fertig[x])]
if not treffer and schon:
    print(f'spawn4k: schon geändert ({len(schon)} Stelle(n))'); sys.exit(0)
if not 1 <= len(treffer) <= 3:
    sys.exit(f'spawn4k: {len(treffer)} Stellen gefunden, erwartet 1 bis 3; __posix_spawnattr_init hat sich geändert')
for i in treffer:
    struct.pack_into('<I', d, i * 4, 0x7900d01f | alt[w[i]] << 5)
open(p, 'wb').write(d)
print(f'spawn4k: {len(treffer)} Stelle(n) geändert')
