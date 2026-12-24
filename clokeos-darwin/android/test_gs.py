"""Prüft die GS-Basis des Gastes (x86_64) mit echten %gs-Zugriffen, auch nach Signalen: tux-low -r /TUX /usr/bin/python3 test_gs.py low
(mit dem normalen tux ohne "low")"""
import ctypes, mmap, os, signal, sys, threading, time

libc = ctypes.CDLL(None, use_errno=True)
code = mmap.mmap(-1, 4096, prot=mmap.PROT_READ | mmap.PROT_WRITE | mmap.PROT_EXEC)
code.write(bytes.fromhex("65488b042500000000c3"))                                  # mov %gs:0, %rax; ret
gs0 = ctypes.CFUNCTYPE(ctypes.c_uint64)(ctypes.addressof(ctypes.c_char.from_buffer(code)))
size = ctypes.c_uint64()
bad, seen, keep = [], [], []
RT = [36] if "low" in sys.argv else []                                              # Echtzeitsignale kennt nur tux-low


def check(where, want):
    if gs0() != want:
        bad.append(where)


def run(want, usr1):
    buf = ctypes.create_string_buffer(want.to_bytes(8, "little"), 4096)
    keep.append(buf)                                                                # GS zeigt bis zum Ende darauf
    assert libc.syscall(158, 0x1001, ctypes.c_void_p(ctypes.addressof(buf))) == 0   # arch_prctl(ARCH_SET_GS)
    check("nach dem Setzen", want)
    if usr1:
        def handler(sig, frame):
            seen.append(sig)
            check("im Handler", want)
        for sig in (signal.SIGUSR1, signal.SIGALRM, *RT):
            signal.signal(sig, handler)
        for sig in (signal.SIGUSR1, *RT):
            signal.raise_signal(sig)
            check("nach Signal %d" % sig, want)
        signal.setitimer(signal.ITIMER_REAL, 0.002, 0.002)                         # mitten im Rechnen und in Systemaufrufen unterbrechen
    end = time.time() + 2
    while time.time() < end:
        for _ in range(500):
            check("beim Rechnen", want)
        os.getppid()
        check("nach Systemaufruf", want)
    signal.setitimer(signal.ITIMER_REAL, 0) if usr1 else None


def child():                                                                       # fork: Basis und Signale auch im Kind
    pid = os.fork()
    if pid == 0:
        n = len(seen)
        check("im Kind", 0x99AABBCCDDEEFF00)
        signal.raise_signal(signal.SIGUSR1)
        check("im Kind nach Signal", 0x99AABBCCDDEEFF00)
        os._exit(1 if len(seen) != n + 1 or any("Kind" in b for b in bad) else 0)
    if os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) != 0:
        bad.append("Kind")


t = threading.Thread(target=run, args=(0x1122334455667788, False))
t.start()
run(0x99AABBCCDDEEFF00, True)
t.join()
child()
print("Signale:", len(seen), "Fehler:", sorted(set(bad)) or "keine")
sys.exit(1 if bad or len(seen) < 20 else 0)
