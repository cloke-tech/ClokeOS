"""Zeichnet das Symbol der Test-App: icon.py <ziel.png> <kante>"""
import struct, sys, zlib
out, n = sys.argv[1], int(sys.argv[2]); S = 3
def at(x, y):   # Verlauf mit weißer Kreisscheibe und Ring
    d = ((x - .5) ** 2 + (y - .5) ** 2) ** .5
    if d < .17 or .25 < d < .32: return (255, 255, 255)
    return (int(90 + 60 * y), int(80 + 90 * (1 - y)), int(235 - 30 * y))
rows = b""
for j in range(n):
    r = bytearray([0])
    for i in range(n):
        p = [at((i + (a + .5) / S) / n, (j + (b + .5) / S) / n) for a in range(S) for b in range(S)]
        r += bytes(sum(c[k] for c in p) // len(p) for k in range(3))
    rows += r
ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(rows, 9)) + ch(b"IEND", b""))
