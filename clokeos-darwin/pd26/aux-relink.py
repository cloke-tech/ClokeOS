#!/usr/bin/env python3
"""Zusatz-Kernelsammlung (AuxiliaryKernelExtensions.kc) an einen neu gebauten Boot-Kernel anpassen.

  aux-relink.py <boot-kernel alt> <aux alt> <boot-kernel neu> <aux neu>

PureDarwin legt die großen Treiber (i915, amdgpu, nouveau, radeon, iwlwifi, ...) in eine zweite Sammlung. Sie ist gegen
genau einen Boot-Kernel gelinkt: seine Kennung steht als _BootKCID darin, und der Kernel lädt sie sonst nicht. Ersetzt
kernel.sh den Boot-Kernel, fehlen auf echter Hardware also alle diese Treiber. Die Verweise auf den Boot-Kernel stehen
vollständig in den Fixup-Ketten (Ebene 0). Hier wird jedes Ziel auf die Adresse im neuen Kernel umgerechnet:
  - unveränderte Treiber: gleiche Stelle im selben Segment (Segment byteweise gleich groß, Symboltabelle gleich)
  - neu gebaute Treiber: über den Symbolnamen, der dort genau an der Adresse stehen muss
Lässt sich ein Ziel nicht sicher zuordnen, bricht das Skript ab.
"""
import base64, bisect, collections, re, struct, sys

BASE = 0xffffff8000100000     # Anfang der x86_64-Sammlung (__HIB)
CHAINED, FILESET, SEGMENT, SYMTAB = 0x80000034, 0x80000035, 0x19, 2


def cmds(f, off):
    p = off + 32
    for _ in range(struct.unpack_from("<I", f, off + 16)[0]):
        c, s = struct.unpack_from("<II", f, p)
        yield c, s, p
        p += s


def segments(f, off):
    return [(bytes(f[p + 8:p + 24]).rstrip(b"\0").decode(),) + struct.unpack_from("<QQQQ", f, p + 24)
            for c, s, p in cmds(f, off) if c == SEGMENT]


def entries(f):
    r = {}
    for c, s, p in cmds(f, 0):
        if c == FILESET:
            _, off, name = struct.unpack_from("<QQI", f, p + 8)
            r[bytes(f[p + name:p + s]).split(b"\0")[0].decode()] = off
    return r


def symbols(f, off):
    """{name: (adresse, extern)} und {adresse: [namen]}; mehrdeutige lokale Namen fallen weg"""
    by, at, dup = {}, collections.defaultdict(list), set()
    le = next((s for s in segments(f, off) if s[0] == "__LINKEDIT"), None)
    for c, s, p in cmds(f, off):
        if c != SYMTAB:
            continue
        so, n, sto, sz = struct.unpack_from("<4I", f, p + 8)
        rel = 0 if off == 0 or so >= le[3] >= off else off     # Offsets der Treiber zählen ab ihrem eigenen Kopf
        for i in range(n):
            x, t, sect, desc, v = struct.unpack_from("<IBBHQ", f, rel + so + 16 * i)
            if t & 0xe0 or (t & 0xe) != 0xe:
                continue
            a = rel + sto + x
            nm = bytes(f[a:f.index(b"\0", a)]).decode()
            ext = t & 1
            if nm in by and by[nm] != (v, ext):
                if by[nm][1] and not ext:
                    continue
                if not (ext and not by[nm][1]):
                    dup.add(nm)
            by[nm] = (v, ext)
            at[v].append(nm)
    for d in dup:
        by.pop(d, None)
    return by, at


def bootid(f):
    for n, va, vs, fo, fs in segments(f, 0):
        if n == "__PRELINK_INFO":
            m = re.search(rb"<key>_PrelinkKCID</key>\s*<data>\s*([A-Za-z0-9+/=]+)\s*</data>", f[fo:fo + fs])
            return m.group(1)


def chains(f):
    for c, s, p in cmds(f, 0):
        if c != CHAINED:
            continue
        o = struct.unpack_from("<I", f, p + 8)[0]
        st = o + struct.unpack_from("<I", f, o + 4)[0]
        for so in struct.unpack_from("<%dI" % struct.unpack_from("<I", f, st)[0], f, st + 4):
            if not so:
                continue
            _, ps, fmt, seg, _, pages = struct.unpack_from("<IHHQIH", f, st + so)
            if fmt not in (8, 11):
                sys.exit(f"aux-relink: unbekanntes Fixup-Format {fmt}")
            for i, first in enumerate(struct.unpack_from("<%dH" % pages, f, st + so + 22)):
                a = seg + i * ps + first
                while first != 0xffff:
                    v = struct.unpack_from("<Q", f, a)[0]
                    yield a, v
                    nxt = (v >> 51) & 0xfff
                    if not nxt:
                        break
                    a += nxt * (4 if fmt == 8 else 1)


def main():
    old, aux, new = (open(p, "rb").read() for p in sys.argv[1:4])
    out = bytearray(aux)
    oid, nid = bootid(old), bootid(new)
    want = re.search(rb"<key>_BootKCID</key>\s*<data>\s*([A-Za-z0-9+/=]+)\s*</data>", aux)
    if not want or want.group(1) != oid:
        sys.exit("aux-relink: die Zusatzsammlung gehört nicht zum alten Boot-Kernel")
    eo, en = entries(old), entries(new)
    info, ranges = {}, []
    for n, off in eo.items():
        for s in segments(old, off):
            if s[2] and s[0] != "__LINKEDIT":
                ranges.append((s[1], s[1] + s[2], n, s[0]))
    ranges.sort()
    starts = [r[0] for r in ranges]

    def load(n):
        if n not in en:
            sys.exit(f"aux-relink: {n} fehlt im neuen Kernel")
        so, sn = ({s[0]: s for s in segments(f, off)} for f, off in ((old, eo[n]), (new, en[n])))
        bo, ao = symbols(old, eo[n])
        bn, an = symbols(new, en[n])
        delta = {k: sn[k][1] - so[k][1] for k in so if k in sn}
        same = all(k in sn and sn[k][2] == so[k][2] for k in so if k != "__LINKEDIT") and bo.keys() == bn.keys() and \
            all(any(bn[k][0] - bo[k][0] == d for d in delta.values()) for k in bo)
        info[n] = (same, delta, bo, ao, bn)

    where, stat = {}, collections.Counter()

    def move(t):
        a = BASE + t
        i = bisect.bisect_right(starts, a) - 1
        if i < 0 or a >= ranges[i][1]:
            sys.exit(f"aux-relink: Ziel {a:#x} liegt in keinem Treiber")
        n, seg = ranges[i][2:]
        if n not in info:
            load(n)
        same, delta, bo, ao, bn = info[n]
        cand = {bn[x][0] for x in ao.get(a, []) if x in bn and x in bo}
        if len(cand) == 1:
            r = cand.pop()
            if same and r != a + delta[seg]:
                sys.exit(f"aux-relink: Widerspruch bei {ao[a]} in {n}")
        elif same:
            r = a + delta[seg]
        else:
            sys.exit(f"aux-relink: {n}: Ziel {a:#x} ({ao.get(a)}) nicht eindeutig im neu gebauten Treiber")
        stat[(n, "gleich" if same else "neu gebaut")] += 1
        return r - BASE

    fix = 0
    for a, v in chains(aux):
        if (v >> 30) & 3:
            continue
        t = v & 0x3fffffff
        if t not in where:
            where[t] = move(t)
        if not 0 <= where[t] < 1 << 30:
            sys.exit("aux-relink: Adresse passt nicht in das Fixup")
        struct.pack_into("<Q", out, a, v & ~0x3fffffff | where[t])
        fix += 1
    if len(nid) != len(oid):
        sys.exit("aux-relink: Kennung hat eine andere Länge")
    out[want.start(1):want.end(1)] = nid
    open(sys.argv[4], "wb").write(out)
    neu = {n: c for (n, k), c in stat.items() if k == "neu gebaut"}
    print(f"aux-relink: {fix} Verweise auf {len(where)} Ziele in {len(info)} Treibern umgerechnet, "
          f"neu gebaute Ziele: {neu or 'keine'}, Boot-Kennung {base64.b64decode(nid).hex()}")


main()
