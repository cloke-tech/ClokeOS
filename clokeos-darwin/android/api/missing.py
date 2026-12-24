#!/usr/bin/env python3
"""Welche Klassen, Methoden und Felder von Android ruft eine App auf, die es in ATL samt den Ergänzungen nicht gibt?
  missing.py <app.apk> <api-impl.jar aus /TUX-android> [clokeos-api.dex] [Anfang des Klassennamens ...]
Zeigt nur, was fehlt; ob vorhandene Methoden etwas tun, sagt das nicht. Vieles davon ruft eine App nie auf (neuere Android-Fassungen)."""
import struct
import sys
import zipfile


def dex(data):
    n = lambda o: struct.unpack_from("<I", data, o)[0]

    def text(i):
        o = n(n(60) + i * 4)
        while data[o] & 128:
            o += 1
        return data[o + 1:data.index(b"\0", o + 1)].decode("utf-8", "replace")
    strings = [text(i) for i in range(n(56))]
    types = [strings[n(n(68) + i * 4)] for i in range(n(64))]

    def proto(i):
        _, ret, params = struct.unpack_from("<III", data, n(76) + i * 12)
        return "(" + "".join(types[struct.unpack_from("<H", data, params + 4 + k * 2)[0]] for k in range(n(params) if params else 0)) + ")" + types[ret]
    protos = [proto(i) for i in range(n(72))]
    fields = [(types[c], strings[s] + ":" + types[t]) for c, t, s in (struct.unpack_from("<HHI", data, n(84) + i * 8) for i in range(n(80)))]
    methods = [(types[c], strings[s] + protos[p]) for c, p, s in (struct.unpack_from("<HHI", data, n(92) + i * 8) for i in range(n(88)))]
    classes = {}
    for i in range(n(96)):
        c, _, sup, itf, _, _, body, _ = struct.unpack_from("<8I", data, n(100) + i * 32)
        parents = ([types[sup]] if sup != 0xffffffff else []) + [types[struct.unpack_from("<H", data, itf + 4 + k * 2)[0]] for k in range(n(itf) if itf else 0)]
        own = set()
        if body:
            at = [body]

            def leb():
                v = s = 0
                while True:
                    b = data[at[0]]
                    at[0] += 1
                    v |= (b & 127) << s
                    s += 7
                    if b < 128:
                        return v
            counts = [leb() for _ in range(4)]
            for kind, count in enumerate(counts):
                idx = 0
                for _ in range(count):
                    idx += leb()
                    leb()
                    if kind > 1:
                        leb()
                    own.add((fields if kind < 2 else methods)[idx][1])
        classes[types[c]] = (parents, own)
    return classes, methods + fields


def load(path):
    if path.endswith(".dex"):
        return [dex(open(path, "rb").read())]
    with zipfile.ZipFile(path) as z:
        return [dex(z.read(x)) for x in sorted(z.namelist()) if x.startswith("classes") and x.endswith(".dex")]


def main():
    args = sys.argv[1:]
    extra = [args.pop(2)] if len(args) > 2 and args[2].endswith(".dex") else []
    app, have = load(args[0]), {}
    for path in [args[1]] + extra:   # die Ergänzungen ersetzen ATLs Klassen
        for classes, _ in reversed(load(path)):
            have.update(classes)
    own = {c for classes, _ in app for c in classes}

    def found(c, member):
        if c not in have:   # java.lang.Object und andere Klassen der Laufzeit kennt nur ART
            return not c.startswith("Landroid/")
        parents, members = have[c]
        return member in members or any(found(p, member) for p in parents if p != "Ljava/lang/Object;") or \
            member.split("(")[0] in ("equals", "hashCode", "toString", "getClass", "wait", "notify", "notifyAll", "clone", "finalize")
    for c, member in sorted({r for _, refs in app for r in refs}):
        name = c[1:-1].replace("/", ".")
        if c.startswith("Landroid/") and c not in own and (len(args) < 3 or name.startswith(tuple(args[2:]))):
            if c not in have:
                print(name, "(Klasse)", member)
            elif not found(c, member):
                print(name, member)


if __name__ == "__main__":
    main()
