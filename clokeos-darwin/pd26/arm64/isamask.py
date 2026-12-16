#!/usr/bin/env python3
"""isamask.py <dylib>...: PDs Swift-Laufzeit (arm64) ist mit macOS' isa-Maske 0x7ffffffffff8 gebaut, PDs libobjc packt den
isa aber wie iOS (Maske 0x0000000ffffffff8, swift/patches/isa-mask-old-objc.patch). Ersetzt im Ausgabeordner die Maske in
AND/ANDS-Instruktionen und in _swift_isaMask; ändert nur die Datei, danach neu signieren."""
import struct, subprocess, sys

OLD, NEW = 0x7ffffffffff8, 0x0000000ffffffff8
# AND/ANDS (64 Bit, sofortig): N=1, immr=61; imms = Anzahl Einsen - 1 (44 -> 33 Einsen ab Bit 3)
def patch(path):
    d = bytearray(open(path, 'rb').read())
    n = 0
    for o in range(0, len(d) - 3, 4):
        w = struct.unpack_from('<I', d, o)[0]
        if w & 0xFFFFFC00 & ~0x60000000 == (0x92400000 | 61 << 16 | 43 << 10):
            struct.pack_into('<I', d, o, (w & ~(0x3F << 10)) | 32 << 10)
            n += 1
    for line in subprocess.run(['nm', '-gU', path], capture_output=True, text=True).stdout.splitlines():
        f = line.split()
        if len(f) == 3 and f[2] == '_swift_isaMask':
            # Dateiadresse der Variable aus den Segmenten
            addr = int(f[0], 16)
            off = 32
            for _ in range(struct.unpack_from('<I', d, 16)[0]):
                cmd, size = struct.unpack_from('<II', d, off)
                if cmd == 0x19:
                    vm, vmsize, fo = struct.unpack_from('<QQQ', d, off + 24)
                    if vm <= addr < vm + vmsize:
                        p = fo + addr - vm
                        if struct.unpack_from('<Q', d, p)[0] == OLD:
                            struct.pack_into('<Q', d, p, NEW)
                            n += 1
                off += size
    if n:
        open(path, 'wb').write(d)
    return n

for p in sys.argv[1:]:
    print(f'{patch(p):4d} {p.rsplit("/", 1)[-1]}')
