#!/usr/bin/env python3
"""Vor der Veröffentlichung: Heimatordner des Bauenden aus Dateien, Ordnern oder einem Image entfernen und prüfen.

  scrub.py <datei|ordner> ...

/Users/<name> aus Debug- und assert-Pfaden wird durch einen gleich langen neutralen Namen ersetzt, ebenso der Name allein (mingw
macht aus Pfaden Symbolnamen wie _head__Users_<name>_…); Größen und Adressen bleiben gleich. Danach bricht das Skript ab, wenn der Name noch vorkommt oder eine von Apple signierte Datei dabei ist
(Zertifikat „Apple Code Signing Certification Authority“ als DER-Text; der bloße Name in Quelltext und Headern zählt nicht).
"""
import mmap, os, pwd, re, sys

home = pwd.getpwuid(os.getuid()).pw_dir.encode()     # nicht aus $HOME: der Bau kann mit einem eigenen laufen, die Pfade nennen das Konto
base, name = home.rsplit(b"/", 1)
new = base + b"/" + (b"clokeos-build" + b"_" * len(name))[:len(name)]
assert len(new) == len(home) and new != home
alone = (b"clokeos_build" + b"_" * len(name))[:len(name)]
assert len(name) >= 6, "Kontoname zu kurz, um ihn gefahrlos überall zu ersetzen"
# DER: UTF8String (0x0c) oder PrintableString (0x13) mit genau diesem Namen, wie im Zertifikat einer Apple-Signatur
CA = b"Apple Code Signing Certification Authority"
SIGNED = re.compile(rb"[\x0c\x13]" + re.escape(bytes([len(CA)])) + CA)


def files(p):
    if os.path.isdir(p):
        for r, _, fs in os.walk(p):
            for f in fs:
                q = os.path.join(r, f)
                if os.path.isfile(q) and not os.path.islink(q):
                    yield q
    else:
        yield p


total, bad = 0, []
for arg in sys.argv[1:]:
    for f in files(arg):
        if os.path.getsize(f) == 0:
            continue
        with open(f, "rb") as h, mmap.mmap(h.fileno(), 0, access=mmap.ACCESS_READ) as m:
            at, i = [], m.find(name)
            while i >= 0:
                j = i - len(base) - 1
                at.append((j, new) if j >= 0 and m[j:i] == base + b"/" else (i, alone))
                i = m.find(name, i + 1)
            if SIGNED.search(m):
                bad.append(f)
        if at:
            mode = os.stat(f).st_mode
            os.chmod(f, mode | 0o200)
            with open(f, "r+b") as h:
                for i, text in at:
                    h.seek(i)
                    h.write(text)
            os.chmod(f, mode)
            total += len(at)
if bad:
    sys.exit("scrub: von Apple signierter Inhalt, nicht veröffentlichen: " + ", ".join(bad))
print(f"scrub: {total} Pfade neutralisiert, keine Apple-Signatur")
