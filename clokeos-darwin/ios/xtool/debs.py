#!/usr/bin/env python3
"""Ermittelt auf dem Mac die Ubuntu-Pakete, die Swift im xtool-Grundsystem zusätzlich braucht, und schreibt sie mit Prüfsummen auf.

    ios/xtool/debs.py <arm64|amd64> <ubuntu-base-….tar.gz>  > ios/xtool/debs-<arch>.txt

apt kann unter tux keine Signaturen prüfen (docs/ios-apps.md). Darum prüft dieses Programm Ubuntus Signatur hier (gpg, Schlüssel aus dem
Grundsystem), löst die Abhängigkeiten auf und hält die Summen fest; der Starter lädt nur Pakete, die dazu passen.
Die Adressen zeigen auf Launchpad: dort bleiben auch abgelöste Fassungen liegen."""
import hashlib, lzma, os, re, subprocess, sys, tarfile, tempfile, urllib.request

WANT = """binutils ca-certificates git libc6-dev libcurl4t64 libedit2 libgcc-13-dev libncurses6 libsqlite3-0 libstdc++-13-dev libxml2
 tzdata unzip zip zlib1g-dev""".split()
arch, base = sys.argv[1:3]
host = "http://ports.ubuntu.com/ubuntu-ports" if arch != "amd64" else "http://archive.ubuntu.com/ubuntu"
get = lambda u: urllib.request.urlopen(u, timeout=60).read()


def stanzas(text):
    for block in text.split("\n\n"):
        d = dict(re.findall(r"^([A-Za-z0-9-]+): *(.*)$", block, re.M))
        if "Package" in d:
            yield d


with tarfile.open(base) as t:
    read = lambda n: t.extractfile(next(m for m in t.getmembers() if m.name.lstrip("./") == n)).read()
    status, ring = read("var/lib/dpkg/status").decode(), read("usr/share/keyrings/ubuntu-archive-keyring.gpg")
have = {d["Package"]: d["Version"] for d in stanzas(status)}
provides = {p.split()[0] for d in stanzas(status) for p in d.get("Provides", "").split(",") if p.strip()}
pool = {}
with tempfile.TemporaryDirectory() as tmp:
    key = os.path.join(tmp, "k.gpg"); open(key, "wb").write(ring)
    for suite in ("noble", "noble-updates", "noble-security"):              # spätere Fassungen ersetzen frühere
        f = os.path.join(tmp, suite); open(f, "wb").write(get(f"{host}/dists/{suite}/InRelease"))
        plain = subprocess.run(["gpg", "--homedir", tmp, "--batch", "--quiet", "--no-default-keyring", "--keyring", key, "--decrypt", f],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout.decode()   # bricht bei falscher Signatur ab
        for comp in ("main", "universe"):
            name = f"{comp}/binary-{arch}/Packages.xz"
            want = re.search(r"^SHA256:\n(?: .*\n)*? ([0-9a-f]{64}) +\d+ " + re.escape(name) + "$", plain, re.M).group(1)
            data = get(f"{host}/dists/{suite}/{name}")
            assert hashlib.sha256(data).hexdigest() == want, name
            for d in stanzas(lzma.decompress(data).decode()):
                if d["Package"] not in pool or suite != "noble":
                    pool[d["Package"]] = d
take, todo = {}, [(w, None) for w in WANT]
while todo:
    name, exact = todo.pop()
    if name in take or (name in have and exact in (None, have[name])) or (name not in pool and name in provides):
        continue
    if name not in pool:
        alt = [p for p, d in pool.items() if re.search(r"(^|, )" + re.escape(name) + r"( |,|$)", d.get("Provides", ""))]
        if not alt:
            sys.exit(f"nicht gefunden: {name}")
        if any(a in have or a in take for a in alt):
            continue
        name = sorted(alt)[0]
    d = take[name] = pool[name]
    for dep in ", ".join(x for x in (d.get("Pre-Depends"), d.get("Depends")) if x).split(","):
        opts = [re.match(r"\s*([^\s:(]+)(?::\w+)?(?:\s*\(= ([^)]+)\))?", o) for o in dep.split("|") if o.strip()]
        if opts and not any(o.group(1) in have and o.group(2) in (None, have[o.group(1)]) for o in opts):
            todo.append((opts[0].group(1), opts[0].group(2)))
    # Bibliotheken aus derselben Quelle bleiben gleichauf (libc6 und libc-bin, gcc-14-base ...)
    todo += [(n, d["Version"]) for n in have if n in pool and pool[n].get("Source", n).split()[0] == d.get("Source", name).split()[0] and pool[n]["Version"] == d["Version"]]
print(f"# {len(take)} Pakete, {sum(int(d['Size']) for d in take.values()) // 1000000} MB, erzeugt von debs.py aus Ubuntu 24.04 ({arch})")
for n, d in sorted(take.items()):
    print(d["SHA256"], "https://launchpad.net/ubuntu/+archive/primary/+files/" + os.path.basename(d["Filename"]))
