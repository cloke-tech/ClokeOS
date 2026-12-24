#!/usr/bin/env python3
"""Alpine-Pakete (Header, Bibliotheken, crt-Dateien) als Sysroot für den Kreuzbau auf dem Mac auspacken.

    sysroot.py <Ordner> <aarch64|x86_64> <Zwischenspeicher> <Alpine, z. B. v3.24> <Paket> [...]

Nur zum Bauen: ohne Abhängigkeiten, ohne Programme, ohne Skripte. Die SHA-256 der Pakete steht nicht im APKINDEX; geprüft wird die
Prüfsumme der Steuerdaten, die dort steht (C:, SHA-1), und mit ihr die SHA-256 der Daten (datahash)."""
import base64, hashlib, io, os, re, sys, tarfile, urllib.request, zlib

root, arch, cache, rel = sys.argv[1:5]
MIRROR = f"https://dl-cdn.alpinelinux.org/alpine/{rel}"
SKIP = re.compile(r"\.|(usr/)?s?bin/|usr/share/|usr/libexec/")
os.makedirs(cache, exist_ok=True)


def get(url, name):
    path = os.path.join(cache, name)
    if not os.path.exists(path):
        with urllib.request.urlopen(url, timeout=120) as r, open(path + ".teil", "wb") as f:
            f.write(r.read())
        os.replace(path + ".teil", path)
    with open(path, "rb") as f:
        return f.read()


def members(d):
    """aneinandergehängte gzip-Ströme einzeln: [(roh, ausgepackt)]"""
    out = []
    while d:
        z = zlib.decompressobj(31)
        t = z.decompress(d) + z.flush()
        out.append((d[:len(d) - len(z.unused_data)], t))
        d = z.unused_data
    return out


index = {}
for repo in ("community", "main"):
    raw = b"".join(t for _, t in members(get(f"{MIRROR}/{repo}/{arch}/APKINDEX.tar.gz", f"{rel}-{repo}-{arch}.idx")))
    with tarfile.open(fileobj=io.BytesIO(raw), ignore_zeros=True) as t:
        for rec in t.extractfile("APKINDEX").read().decode().split("\n\n"):
            k = dict(l.split(":", 1) for l in rec.splitlines() if l[1:2] == ":")
            if "P" in k:
                index[k["P"]] = (repo, k)
for want in sys.argv[5:]:
    repo, k = index[want]
    name = f"{want}-{k['V']}.apk"
    parts = members(get(f"{MIRROR}/{repo}/{arch}/{name}", f"{arch}-{name}"))
    control, data = parts[-2], parts[-1]
    info = tarfile.open(fileobj=io.BytesIO(control[1]), ignore_zeros=True).extractfile(".PKGINFO").read().decode()
    if "Q1" + base64.b64encode(hashlib.sha1(control[0]).digest()).decode() != k["C"] or \
            re.search(r"^datahash = (\w+)", info, re.M)[1] != hashlib.sha256(data[0]).hexdigest():
        sys.exit(f"{name}: Prüfsumme falsch")
    with tarfile.open(fileobj=io.BytesIO(data[1]), ignore_zeros=True) as t:
        for m in t:
            if not SKIP.match(m.name) and not (m.issym() and m.linkname.startswith("/")):
                t.extract(m, root, filter="tar")
