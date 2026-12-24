#!/usr/bin/env python3
"""Welche Klassen, Methoden und Felder verlangt eine App, die es in ATL und ART nicht gibt?

    luecken.py <app.apk> <api-impl.jar> [weitere jars: core-all_classes.jar ...]

Löst jeden Verweis im Dex-Code der App über die Klassenhierarchie auf. Verweise, die eine App nur hinter einer Abfrage der
Android-Version benutzt, stehen auch hier; die Liste ist also eine Obergrenze."""
import collections, struct, sys, zipfile


def uleb(b, p):
    r = s = 0
    while True:
        c = b[p]; p += 1; r |= (c & 127) << s; s += 7
        if c < 128: return r, p


class Dex:
    def __init__(self, b):
        self.b = b
        n = struct.unpack_from("<14I", b, 56)                     # string, type, proto, field, method, class: Anzahl, Abstand
        so, to, po, fo, mo = n[1], n[3], n[5], n[7], n[9]
        self.str = []
        for i in range(n[0]):
            _, p = uleb(b, struct.unpack_from("<I", b, so + 4 * i)[0])
            self.str.append(b[p:b.index(0, p)].decode("utf-8", "replace"))
        self.type = [self.str[struct.unpack_from("<I", b, to + 4 * i)[0]] for i in range(n[2])]
        self.proto = []
        for i in range(n[4]):
            _, r, a = struct.unpack_from("<3I", b, po + 12 * i)
            args = struct.unpack_from("<%dH" % struct.unpack_from("<I", b, a)[0], b, a + 4) if a else ()
            self.proto.append("(%s)%s" % ("".join(self.type[x] for x in args), self.type[r]))
        self.field, self.method = [], []
        for i in range(n[6]):
            c, t, s = struct.unpack_from("<HHI", b, fo + 8 * i); self.field.append((self.type[c], self.str[s], self.type[t]))
        for i in range(n[8]):
            c, t, s = struct.unpack_from("<HHI", b, mo + 8 * i); self.method.append((self.type[c], self.str[s], self.proto[t]))
        self.classes = {}
        for i in range(n[10]):
            c, _, sup, ifs, _, _, data, _ = struct.unpack_from("<8I", b, n[11] + 32 * i)
            up = [self.type[sup]] if sup != 0xFFFFFFFF else []
            if ifs: up += [self.type[x] for x in struct.unpack_from("<%dH" % struct.unpack_from("<I", b, ifs)[0], b, ifs + 4)]
            mem = set()
            if data:
                cnt, p = [], data
                for _ in range(4): v, p = uleb(b, p); cnt.append(v)
                for k, num in enumerate(cnt):
                    idx = 0
                    for _ in range(num):
                        d, p = uleb(b, p); idx += d; _, p = uleb(b, p)
                        if k > 1: _, p = uleb(b, p)
                        mem.add((self.field if k < 2 else self.method)[idx][1:])
            self.classes[self.type[c]] = (up, mem)


def load(path):
    z = zipfile.ZipFile(path)
    return [Dex(z.read(n)) for n in sorted(z.namelist()) if n.startswith("classes") and n.endswith(".dex")]


def missing(app, libs):
    """{Klasse: None (fehlt ganz) oder Menge fehlender (Name, Art)}"""
    app, world = load(app), {}
    for d in [x for p in reversed(libs) for x in reversed(load(p))] + app[::-1]: world.update(d.classes)
    own = {c for d in app for c in d.classes}

    def has(c, m, seen):
        if c in seen: return False
        seen.add(c)
        if c not in world: return c.startswith("[")
        up, mem = world[c]
        return m in mem or any(has(u, m, seen) for u in up)

    out = collections.defaultdict(set)
    for d in app:
        for c in d.type:
            if c[0] == "L" and c not in world: out[c] = None
        for c, *m in d.field + d.method:
            if c[0] != "L" or out.get(c, 0) is None: continue
            if not has(c, tuple(m), set()): out[c].add(tuple(m))
        for c, (up, _) in d.classes.items():
            for u in up:
                if u not in world: out[u] = None
    return {c: v for c, v in out.items() if v is None or v}


if __name__ == "__main__":
    for c, v in sorted(missing(sys.argv[1], sys.argv[2:]).items()):
        print(c[1:-1].replace("/", ".") + (": fehlt" if v is None else ""))
        for n, t in sorted(v or ()): print("    %s %s" % (n, t))
