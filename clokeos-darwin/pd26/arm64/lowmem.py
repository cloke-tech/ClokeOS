#!/usr/bin/env python3
"""Erlaubt arm64-Programmen eine kleine Seite 0 (Speicher unter 4 GiB), im fertigen Kernel Collection (EFI/BOOT/kernel).

  lowmem.py <kernel>      patcht die Datei an Ort und Stelle (ein zweiter Aufruf ändert nichts)

XNU beendet auf arm64 jedes 64-Bit-Programm, dessen __PAGEZERO kleiner als 4 GiB ist (load_machfile in mach_loader.c);
auf x86_64 gibt es diese Regel nicht. Androids Laufzeit ART speichert Objektverweise in 32 Bit und braucht ihren Heap deshalb
unter 4 GiB. Die Korrektur senkt nur diese zweite Grenze von 4 GiB auf 4 KiB: Eine Seite 0 bleibt Pflicht (die Prüfung davor),
und ein Programm bekommt niedrige Adressen nur, wenn es selbst mit -pagezero_size gebunden ist. Alle übrigen behalten ihre 4 GiB.

    vorher  mov w1,#0x1000 ; bl vm_map_has_hard_pagezero ; ... ; mov x1,#0x100000000 ; bl vm_map_has_hard_pagezero
    nachher derselbe Ablauf mit mov x1,#0x1000 an der zweiten Stelle

Im Quelltext (für den nächsten Bau mit Nix) steht dieselbe Änderung in pd.patch."""
import struct
import sys

OLD, NEW = 0xD2C00021, 0xD2820001          # mov x1,#0x100000000 / mov x1,#0x1000
FIRST = (0x52820001, 0xD2820001)           # mov w1,#0x1000 (oder x1) der ersten Prüfung


def bl_target(word, pos):
    if word >> 26 != 0b100101:
        return None
    off = word & 0x3FFFFFF
    return pos + ((off ^ 0x2000000) - 0x2000000) * 4


def main(path):
    data = bytearray(open(path, "rb").read())
    if data[:8] != bytes.fromhex("cffaedfe0c000001"):
        sys.exit("lowmem: kein arm64-Kernel")
    words = struct.unpack_from("<%dI" % (len(data) // 4), data)
    hits, done = [], []
    for i, w in enumerate(words[:-1]):
        if w not in (OLD, NEW):
            continue
        t = bl_target(words[i + 1], (i + 1) * 4)
        if t is None:
            continue
        for j in range(max(0, i - 24), i - 1):
            if words[j] in FIRST and bl_target(words[j + 1], (j + 1) * 4) == t:
                (hits if w == OLD else done).append(i)
                break
    if not hits and done:
        print("lowmem: schon erledigt")
        return
    if len(hits) != 1:
        sys.exit(f"lowmem: Prüfung nicht eindeutig gefunden ({len(hits)} Stellen), Kernel unverändert")
    i = hits[0]
    struct.pack_into("<I", data, i * 4, NEW)
    open(path, "wb").write(data)
    print(f"lowmem: Grenze für __PAGEZERO bei Dateiversatz {i * 4:#x} auf 4 KiB gesetzt")


if __name__ == "__main__":
    main(sys.argv[1])
