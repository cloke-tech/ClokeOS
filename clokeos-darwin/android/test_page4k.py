#!/usr/bin/env python3
"""Prüft tux/page4k.c im Gast: tux-low /usr/bin/python3 test_page4k.py (Linux-Python aus /TUX)."""
import ctypes, os, sys
c = ctypes.CDLL(None, use_errno=True)
c.mmap.restype = c.mremap.restype = ctypes.c_void_p
c.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
c.mprotect.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
c.munmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
c.madvise.argtypes = c.msync.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
c.mremap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_size_t, ctypes.c_int]
K = 4096
bad = 0
def ok(n, v):
    global bad
    print(("ok   " if v else "FEHLER ") + n); bad += not v
def mm(a, n, p=3, f=0x22, fd=-1, o=0): return c.mmap(a, n, p, f, fd, o)
def mapped(a, n=K): return c.msync(a, n, 1) == 0
rd = lambda a, n=1: ctypes.string_at(a, n)
wr = lambda a, b: ctypes.memmove(a, b, len(b))
ok("Seitengröße 4096", os.sysconf("SC_PAGESIZE") == K)
a = mm(None, 5 * K); ok("mmap 5 Seiten", mapped(a, 5 * K) and not mapped(a + 5 * K))
wr(a, b"x" * 5 * K)
ok("munmap Mitte", c.munmap(a + K, K) == 0 and mapped(a) and not mapped(a + K) and rd(a + 2 * K) == b"x")
ok("NOREPLACE in die Lücke", mm(a + K, K, 3, 0x100022) == a + K and rd(a + K, 4) == b"\0" * 4 and rd(a) == b"x")
ok("NOREPLACE auf Belegtes", mm(a + K, K, 3, 0x100022) in (None, 2**64 - 1) or ctypes.get_errno() == 17)
low = mm(0x20003000, 6 * K, 3, 0x32); ok("fest bei 0x20003000", low == 0x20003000 and mapped(low, 6 * K) and not mapped(0x20002000) and not mapped(0x20009000))
wr(low, b"A" * 6 * K)
open("/tmp/p4k.bin", "wb").write(b"".join(bytes([65 + i]) * K for i in range(12)))
fd = os.open("/tmp/p4k.bin", os.O_RDONLY)
r = mm(low + K, 2 * K, 1, 0x12, fd, 3 * K); ok("Datei fest bei 4-KiB-Versatz", r == low + K and rd(low) == b"A" and rd(low + K) == b"D" and rd(low + 2 * K) == b"E" and rd(low + 3 * K) == b"A")
r = mm(low, 6 * K, 3, 0x12, fd, K); ok("Datei über Rand und Mitte", [rd(low + i * K) for i in range(6)] == [bytes([66 + i]) for i in range(6)])
code = bytes.fromhex("40058052c0035fd6")   # mov w0,#42; ret
x = mm(None, 4 * K); wr(x, code); wr(x + K, b"daten")
ok("ausführbar neben beschreibbar", c.mprotect(x, K, 5) == 0 and ctypes.CFUNCTYPE(ctypes.c_int)(x)() == 42)
wr(x + K, b"neu"); ok("Daten daneben beschreibbar, Code bleibt", rd(x + K, 5) == b"neuen" and ctypes.CFUNCTYPE(ctypes.c_int)(x)() == 42)
z = mm(None, 64 * K); wr(z, b"y" * 64 * K)
ok("DONTNEED leert", c.madvise(z + K, 40 * K, 4) == 0 and rd(z) == b"y" and rd(z + K, 40 * K) == b"\0" * 40 * K and rd(z + 41 * K) == b"y")
m = c.mremap(z, 3 * K, 20 * K, 1); ok("mremap wächst", rd(m) == b"y" and rd(m + 19 * K) == b"\0")
ok("alles weg", c.munmap(a, 5 * K) == 0 and not mapped(a) and c.munmap(low, 6 * K) == 0 and not mapped(low, K))
pid = os.fork()
if pid == 0: q = mm(None, 3 * K); wr(q, b"k"); os._exit(0 if c.munmap(q, K) == 0 and mapped(q + K) else 1)
ok("nach fork", os.waitpid(pid, 0)[1] == 0)
print("Fehler:", bad); sys.exit(bad != 0)
