"""Prüft den Registerstand, den Signal-Handler unter tux-low bekommen (x86_64): tux-low -r /TUX /usr/bin/python3 test_sigctx.py"""
import ctypes, os, signal, struct

libc = ctypes.CDLL(None, use_errno=True)
seen = {}


def peek(a, f):
    return struct.unpack(f, ctypes.string_at(a, struct.calcsize(f)))


@ctypes.CFUNCTYPE(None, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)
def handler(sig, info, uc):
    g = peek(uc + 40, "<23Q")
    fp, = peek(uc + 224, "<Q")
    seen[sig] = {"rsp": g[15], "rip": g[16], "fcw": peek(fp, "<H")[0], "mxcsr": peek(fp + 24, "<I")[0]}


class sigaction(ctypes.Structure):            # musl und glibc: handler, Maske (128 Byte), flags, restorer
    _fields_ = [("handler", ctypes.c_void_p), ("mask", ctypes.c_ubyte * 128), ("flags", ctypes.c_int), ("restorer", ctypes.c_void_p)]


ok = True
for sig in (signal.SIGUSR1, 36):              # ein gewöhnliches und ein Echtzeitsignal
    sa = sigaction(ctypes.cast(handler, ctypes.c_void_p).value, (ctypes.c_ubyte * 128)(), 4, None)   # SA_SIGINFO
    assert libc.sigaction(int(sig), ctypes.byref(sa), None) == 0, ctypes.get_errno()
    x = 1.5
    signal.raise_signal(sig)
    s = seen.get(int(sig), {})
    good = s.get("fcw") == 0x37F and s.get("mxcsr", 0) & 0xFFC0 == 0x1F80 and s.get("rip", 0) > 4096 and x * 3 == 4.5
    print(int(sig), {k: hex(v) for k, v in s.items()}, "ok" if good else "FALSCH")
    ok &= good
raise SystemExit(0 if ok else 1)
