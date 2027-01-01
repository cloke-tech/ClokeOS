#!/usr/bin/env python3
"""bididata.py <UNIDATA-Ordner>: C-Tabellen für Text von rechts nach links aus UnicodeData.txt und BidiMirroring.txt (Darlings Quellen).

kBidi    Bereiche { Anfang, Klasse | 32 für gespiegelte Zeichen }, jeder gilt bis zum nächsten
kMirror  Spiegelpaare
kBrackets  Klammerpaare { auf, zu }
kArabic  { Buchstabe, allein, am Ende, am Anfang, in der Mitte } (Darstellungsformen, 0 = gibt es nicht)
kLamAlef { Alef, Ligatur allein, Ligatur am Ende }

Cocotrons NSBidiHelper las die beiden Textdateien beim ersten Text aus dem Bundle; sie werden nicht mitgeliefert (1,9 MB, und das
Einlesen kostet Sekunden), damit war die ganze Umordnung abgeschaltet."""
import sys

KIND = {k: i for i, k in enumerate("ON L R AN EN AL NSM CS ES ET BN S WS B RLO RLE LRO LRE PDF".split())}  # enum bidi_class
for k in ("LRI", "RLI", "FSI", "PDI"):
    KIND[k] = KIND["BN"]
info = [KIND["L"]] * 0x10000
for a, b, k in ((0x590, 0x5FF, "R"), (0x7C0, 0x85F, "R"), (0xFB1D, 0xFB4F, "R"), (0x600, 0x7BF, "AL"), (0x860, 0x8FF, "AL"),
                (0xFB50, 0xFDCF, "AL"), (0xFDF0, 0xFDFF, "AL"), (0xFE70, 0xFEFF, "AL")):   # Vorgaben für unbelegte Stellen
    info[a:b + 1] = [KIND[k]] * (b + 1 - a)
forms, lam, first, cat = {}, {}, None, {}
for line in open(sys.argv[1] + "/UnicodeData.txt", encoding="ascii"):
    f = line.split(";")
    if len(f) != 15:   # Darlings Datei hat eine zerrissene Zeile (01CD bis 01D2); dort gilt die Vorgabe
        continue
    c = int(f[0], 16)
    if c > 0xFFFF:
        break
    cat[c] = f[2]
    v = KIND[f[4]] | (32 if f[9] == "Y" else 0)
    if f[1].endswith("First>"):
        first = c
    a = first if f[1].endswith("Last>") else c
    info[a:c + 1] = [v] * (c + 1 - a)
    if (0xFB50 <= c <= 0xFDFF or 0xFE70 <= c <= 0xFEFF) and f[5].startswith("<"):
        kind, *to = f[5].split()
        kind = {"<isolated>": 0, "<final>": 1, "<initial>": 2, "<medial>": 3}.get(kind)
        to = [int(x, 16) for x in to]
        if kind is not None and len(to) == 1:
            forms.setdefault(to[0], [0] * 4)[kind] = c
        elif kind in (0, 1) and len(to) == 2 and to[0] == 0x644 and c >= 0xFEF5:
            lam.setdefault(to[1], [0] * 2)[kind] = c
pairs = []
for line in open(sys.argv[1] + "/BidiMirroring.txt", encoding="utf-8"):
    f = line.split("#")[0].split(";")
    if len(f) == 2:
        pairs.append((int(f[0], 16), int(f[1], 16)))


def table(name, width, rows):
    print("static const unsigned short %s[][%d] = {" % (name, width))
    rows = ["{" + ",".join("0x%x" % x for x in r) + "}" for r in rows]
    for i in range(0, len(rows), 8):
        print("    " + ", ".join(rows[i:i + 8]) + ",")
    print("};")


print("/* erzeugt von macapps/bididata.py */")
info[0xD800:0xE000] = [KIND["ON"]] * 0x800   # Hälften von Zeichen über U+FFFF: hier nur Emoji
table("kBidi", 2, [(c, v) for c, v in enumerate(info) if c == 0 or v != info[c - 1]])
table("kMirror", 2, sorted(p for p in pairs if max(p) < 0x10000))
table("kBrackets", 2, sorted(p for p in pairs if cat.get(p[0]) == "Ps" and cat.get(p[1]) == "Pe"))
table("kArabic", 5, [(c, *f) for c, f in sorted(forms.items())])
table("kLamAlef", 3, [(c, *f) for c, f in sorted(lam.items())])
