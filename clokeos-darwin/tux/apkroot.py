#!/usr/bin/env python3
# Installiert Alpine-Pakete auf dem Mac in ein Alpine-Wurzelverzeichnis (für das Image, /TUX), so wie "apk add" es täte:
# Abhängigkeiten über APKINDEX auflösen, .apk-Dateien laden, Daten auspacken und /lib/apk/db/installed sowie
# /etc/apk/world fortschreiben, damit apk im Gast die Pakete kennt (Aktualisieren, Entfernen).
#
#   tux/apkroot.py <wurzel> <x86_64|aarch64> <cache-ordner> <paket> [...]
#
# Pakete mit Installationsskripten werden abgelehnt (die liefen ohne tux nicht); deren Trigger bleiben aus.
# APKROOT_SYSROOT=1: nur Header und Bibliotheken zum Bauen auf dem Mac (tux/menu/build.sh): ohne Abhängigkeiten, Skripte sind egal.
import base64, hashlib, io, os, re, sys, tarfile, time, urllib.request, zlib

SYSROOT = bool(os.environ.get("APKROOT_SYSROOT"))

root, arch, cache = sys.argv[1], sys.argv[2], sys.argv[3]
wanted = sys.argv[4:]
os.makedirs(cache, exist_ok=True)


def fetch(url, name):
    path = os.path.join(cache, name)
    if not os.path.exists(path):
        with urllib.request.urlopen(url, timeout=120) as r, open(path + ".part", "wb") as f:
            f.write(r.read())
        os.rename(path + ".part", path)
    with open(path, "rb") as f:
        return f.read()


def gz_members(data):
    """Eine .apk besteht aus mehreren aneinandergehängten gzip-Strömen (Signatur, Steuerdaten, Daten)."""
    out = []
    while data:
        d = zlib.decompressobj(16 + zlib.MAX_WBITS)
        out.append(d.decompress(data) + d.flush())
        data = d.unused_data
    return out


def parse_records(text):
    recs, cur = [], {}
    for line in text.splitlines():
        if not line.strip():
            if cur:
                recs.append(cur)
            cur = {}
            continue
        k, _, v = line.partition(":")
        cur.setdefault(k, []).append(v)
    if cur:
        recs.append(cur)
    return recs


def dep_name(d):
    return re.split(r"[<>=~]", d, maxsplit=1)[0]


# Paketquellen und Index
repos = [l.strip() for l in open(os.path.join(root, "etc/apk/repositories")) if l.strip() and not l.startswith("#")]
index, provides = {}, {}
for repo in repos:
    tag = re.sub(r"[^A-Za-z0-9]+", "_", repo)
    if SYSROOT and os.path.exists(old := os.path.join(cache, f"APKINDEX-{tag}-{arch}.tar.gz")) and time.time() - os.path.getmtime(old) > 86400:
        os.remove(old)   # Alpine löscht alte Paketstände, mit einem alten Index gäbe es 404
    blob = fetch(f"{repo}/{arch}/APKINDEX.tar.gz", f"APKINDEX-{tag}-{arch}.tar.gz")
    for member in gz_members(blob):
        with tarfile.open(fileobj=io.BytesIO(member)) as t:
            for m in t:
                if m.name == "APKINDEX":
                    for r in parse_records(t.extractfile(m).read().decode()):
                        r["_repo"] = repo
                        index.setdefault(r["P"][0], r)
                        for p in (r.get("p", [""])[0].split() if "p" in r else []):
                            provides.setdefault(dep_name(p), r["P"][0])

dbp = os.path.join(root, "lib/apk/db/installed")
installed = {r["P"][0]: r for r in parse_records(open(dbp).read())}
have = set(installed)
for r in installed.values():
    for p in r.get("p", [""])[0].split():
        have.add(dep_name(p))

# Abhängigkeiten auflösen (Reihenfolge: Abhängigkeiten zuerst)
order, seen = [], set()


def resolve(name):
    if name.startswith("!") or name in have:
        return
    pkg = name if name in index else provides.get(name)
    if not pkg:
        sys.exit(f"apkroot: {name} nicht im Index")
    if pkg in seen or pkg in have:
        return
    seen.add(pkg)
    for d in [] if SYSROOT else index[pkg].get("D", [""])[0].split():
        resolve(dep_name(d))
    order.append(pkg)


for w in wanted:
    resolve(w)

entries = []
for pkg in order:
    r = index[pkg]
    ver = r["V"][0]
    data = fetch(f"{r['_repo']}/{arch}/{pkg}-{ver}.apk", f"{pkg}-{ver}-{arch}.apk")
    parts = gz_members(data)
    ctl, payload = (parts[1], parts[2]) if len(parts) >= 3 else (parts[0], parts[1])
    with tarfile.open(fileobj=io.BytesIO(ctl)) as t:
        scripts = [m.name for m in t if m.name.startswith(".") and m.name != ".PKGINFO"]
    if scripts and not SYSROOT:
        sys.exit(f"apkroot: {pkg} hat Skripte {scripts}; im Gast mit apk installieren")
    files = {}   # Ordner -> [(name, Prüfsumme, Rechte)]
    dirs = []
    with tarfile.open(fileobj=io.BytesIO(payload)) as t:
        for m in t:
            if m.name.startswith(".SIGN") or m.name == ".PKGINFO":
                continue
            t.extract(m, root, set_attrs=True, filter="fully_trusted") if sys.version_info >= (3, 12) else t.extract(m, root)
            d, n = os.path.split(m.name)
            if m.isdir():
                dirs.append(m.name)
                continue
            ck = m.pax_headers.get("APK-TOOLS.checksum.SHA1")
            z = "Q1" + base64.b64encode(bytes.fromhex(ck)).decode() if ck else ""
            files.setdefault(d, []).append((n, z, m.mode))
    lines = ["C:" + r["C"][0]] if "C" in r else []
    for k in ("P", "V", "A", "S", "I", "T", "U", "L", "o", "m", "t", "c", "D", "p", "i", "k"):
        if k in r:
            lines.append(f"{k}:{r[k][0]}")
    for d in sorted(set(dirs) | set(files)):
        if not d:
            continue
        lines.append("F:" + d)
        for n, z, mode in files.get(d, []):
            lines.append("R:" + n)
            if mode & 0o7777 not in (0o644, 0o777):
                lines.append(f"a:0:0:{mode & 0o7777:o}")
            if z:
                lines.append("Z:" + z)
    entries.append("\n".join(lines) + "\n")
    print(f"apkroot: {pkg}-{ver}")

if entries:
    with open(dbp, "a") as f:
        if not open(dbp).read().endswith("\n\n"):
            f.write("\n")
        f.write("\n".join(entries) + "\n")
    wp = os.path.join(root, "etc/apk/world")
    world = open(wp).read().split()
    with open(wp, "w") as f:
        f.write("\n".join(sorted(set(world) | set(wanted))) + "\n")
