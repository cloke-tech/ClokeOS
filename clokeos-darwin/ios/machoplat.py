#!/usr/bin/env python3
"""Setzt in 64-Bit-Mach-O-Dateien (auch .o) die Plattform auf macOS 11: für die eigenen iOS-Übersetzungen in ios/build.sh.
Programme aus .ipa-Dateien schreibt clokeos-ipa um (gleiches Prinzip)."""
import struct, sys
for f in sys.argv[1:]:
    b = bytearray(open(f, "rb").read())
    n, p, hit = struct.unpack_from("<I", b, 16)[0], 32, False
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", b, p)
        if cmd == 0x32 and struct.unpack_from("<I", b, p + 8)[0] != 1:   # LC_BUILD_VERSION
            struct.pack_into("<III", b, p + 8, 1, 0x000b0000, 0x000b0000)
            hit = True
        p += size
    if hit:
        open(f, "wb").write(b)
