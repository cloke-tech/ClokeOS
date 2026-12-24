#!/usr/bin/env python3
"""undeb.py <root> <deb>...: packt Debian-Pakete nach <root> aus (dpkg stürzt unter tux ab). ar liest Python, zstd kommt aus /TUX."""
import subprocess, sys

root = sys.argv[1]
for f in sys.argv[2:]:
    b, p = open(f, "rb").read(), 8
    while p < len(b):
        name, size = b[p:p + 16].decode().strip().rstrip("/"), int(b[p + 48:p + 58])
        if name.startswith("data.tar"):
            d = b[p + 60:p + 60 + size]
            if name.endswith(".zst"):
                d = subprocess.run(["tux", "-r", "/TUX", "-C", "/", "/usr/bin/zstd", "-dcq"], input=d, stdout=subprocess.PIPE, check=True).stdout
            elif not name.endswith((".tar", ".gz")):
                sys.exit(f"{f}: {name} is not supported")
            subprocess.run(["tar", "xpf", "-", "-C", root], input=d, check=True)
        p += 60 + size + (size & 1)
