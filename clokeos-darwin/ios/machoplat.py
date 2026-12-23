#!/usr/bin/env python3
"""Setzt in 64-Bit-Mach-O-Dateien (auch .o) die Plattform auf macOS 11: für die eigenen iOS-Übersetzungen in ios/build.sh.
Programme aus .ipa-Dateien schreibt clokeos-ipa um (gleiches Prinzip).

Selbst definierte Klassen mit Namen NS... (NSLayoutConstraint, NSParagraphStyle ...) heißen zur Laufzeit UK...: AppKit im selben Prozess
hat Klassen mit denselben Namen. Die Symbole (_OBJC_CLASS_$_NS...), gegen die Programme linken, bleiben."""
import struct, sys
for f in sys.argv[1:]:
    b = bytearray(open(f, "rb").read())
    n, p, hit = struct.unpack_from("<I", b, 16)[0], 32, False
    names, own = None, []
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", b, p)
        if cmd == 0x32 and struct.unpack_from("<I", b, p + 8)[0] != 1:   # LC_BUILD_VERSION
            struct.pack_into("<III", b, p + 8, 1, 0x000b0000, 0x000b0000)
            hit = True
        if cmd == 0x19:   # LC_SEGMENT_64
            for i in range(struct.unpack_from("<I", b, p + 64)[0]):
                q = p + 72 + i * 80
                if b[q:q + 16].rstrip(b"\0") == b"__objc_classname":
                    names = struct.unpack_from("<QI", b, q + 40)   # Größe, Versatz
        if cmd == 2:      # LC_SYMTAB
            so, ns, st, sl = struct.unpack_from("<IIII", b, p + 8)
            for i in range(ns):
                x, t, sect = struct.unpack_from("<IBB", b, so + i * 16)
                if sect and b.startswith(b"_OBJC_CLASS_$_NS", st + x):
                    own.append(bytes(b[st + x + 14:b.index(b"\0", st + x)]))
        p += size
    for c in own if names else []:
        a, e = names[1], names[1] + names[0]
        while (k := b.find(c + b"\0", a, e)) >= 0:
            if k == names[1] or b[k - 1] == 0:
                b[k:k + 2] = b"UK"
                hit = True
            a = k + 1
    if hit:
        open(f, "wb").write(b)
