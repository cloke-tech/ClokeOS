#!/usr/bin/env python3
# Regressionstest für tux, läuft in der Linux-Wurzel im Gast (dort: apk add python3):
#   cp tuxtest.py /TUX/root/ && tux -r /TUX /usr/bin/python3 /root/tuxtest.py [Teil eines Testnamens]
# LIM=<Sekunden> je Test, voreingestellt 25; ein x86_64-Gast unter TCG braucht LIM=120.
# Kindprozesse (vfork), close_range, epoll, sendfile, getdents64, /proc, netlink, Namensauflösung
import os, sys, subprocess, select, socket, struct, threading, time, tempfile, ctypes, signal
bad = 0
LIM = int(os.environ.get("LIM", 25))
def t(name, f):
    global bad
    if len(sys.argv) > 1 and sys.argv[1] not in name: return
    signal.alarm(LIM); s0 = time.time()
    try: r = f(); ok = r is True or r is None
    except BaseException as e: ok, r = False, repr(e)
    signal.alarm(0)
    bad += not ok; print(("ok   " if ok else "FEHLER"), name, f"({time.time() - s0:.1f} s)", "" if ok else r, flush=True)
def onalarm(*a): raise TimeoutError("haengt")
signal.signal(signal.SIGALRM, onalarm)
sh = lambda c, **k: subprocess.run(["/bin/sh", "-c", c], capture_output=True, timeout=LIM, **k)
def fds(): return sorted(int(x) for x in os.listdir("/proc/self/fd"))
def eq(a, b): return True if a == b else f"{a!r} statt {b!r}"
t("echo über Pipe", lambda: eq(sh("echo hallo").stdout, b"hallo\n"))
t("Rückgabewert", lambda: eq(sh("exit 7").returncode, 7))
t("cat stdin", lambda: eq(subprocess.run(["cat"], input=b"x"*200000, stdout=subprocess.PIPE).stdout, b"x"*200000))
def parent_open():
    fs = [open("/etc/passwd") for _ in range(20)]; os.set_inheritable(fs[3].fileno(), True); eps = select.epoll(); os.set_inheritable(eps.fileno(), True)
    r = subprocess.run(["/bin/echo", "x"], stdout=subprocess.PIPE, close_fds=True).stdout
    for f in fs: f.read()
    eps.poll(0); return eq(r, b"x\n")
t("close_fds: Dateien und epoll des Elternprozesses bleiben offen", parent_open)
def notleak():
    r, w = os.pipe(); os.set_inheritable(w, True)
    p = subprocess.Popen(["/bin/sleep", "3"], close_fds=True); os.close(w); s = time.time(); d = os.read(r, 1); p.kill(); p.wait(); os.close(r)
    return True if d == b"" and time.time() - s < 2 else "Pipe blieb im Kind offen"
t("close_fds: Pipe leckt nicht ins Kind", notleak)
def passfd():
    r, w = os.pipe(); p = subprocess.Popen(["/bin/sh", "-c", f"echo da >&{w}"], pass_fds=[w]); os.close(w); p.wait(); return eq(os.read(r, 9), b"da\n")
t("pass_fds", passfd)
t("stderr nach stdout", lambda: eq(subprocess.run(["/bin/sh", "-c", "echo a; echo b >&2"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout, b"a\nb\n"))
t("cwd und Umgebung", lambda: eq(sh("pwd; echo $Q", cwd="/usr/bin", env={"Q": "1", "PATH": "/bin"}).stdout, b"/usr/bin\n1\n"))
t("neue Sitzung", lambda: eq(subprocess.run(["/bin/sh", "-c", "ps -o sid= -p $$ 2>/dev/null | wc -l"], start_new_session=True, stdout=subprocess.PIPE).returncode, 0))
def nofile():
    try: subprocess.run(["/gibt/es/nicht"])
    except FileNotFoundError: return True
    return "kein Fehler"
t("fehlendes Programm meldet ENOENT", nofile)
t("Kette mit |", lambda: eq(sh("seq 1 2000 | sort -rn | head -1 | tr 0 9").stdout, b"2999\n"))
# musls posix_spawn gibt dem Kind einen eigenen Stapel: der Weg über vfork.c, den subprocess hier nicht nimmt
def spawn(args, act=()): return os.waitstatus_to_exitcode(os.waitpid(os.posix_spawn(args[0], args, os.environ, file_actions=act), 0)[1])
def sp_out(cmd, act=lambda r, w: []):
    r, w = os.pipe(); rc = spawn(["/bin/sh", "-c", cmd], [(os.POSIX_SPAWN_DUP2, w, 1)] + act(r, w)); os.close(w); d = os.read(r, 4096); os.close(r); return rc, d
t("posix_spawn: Ausgabe und Rückgabewert", lambda: eq(sp_out("echo x; exit 3"), (3, b"x\n")))
def sp_epoll():   # close auf epoll (kqueue), auf eine mit O_CLOEXEC und eine schon geschlossene Kennung
    ep, f = select.epoll(), os.open("/etc/passwd", 0); os.set_inheritable(ep.fileno(), True)
    r = sp_out("echo x", lambda r, w: [(os.POSIX_SPAWN_CLOSE, ep.fileno()), (os.POSIX_SPAWN_CLOSE, f), (os.POSIX_SPAWN_CLOSE, r), (os.POSIX_SPAWN_CLOSE, w)])
    ep.poll(0); os.fstat(f); os.close(f); return eq(r, (0, b"x\n"))
t("posix_spawn: close auf epoll, Elternprozess behält alles", sp_epoll)
def sp_dup():   # dup2 auf eine Kennung, dann schließen; Reihenfolge zählt. 8 und 9 dürfen im Elternprozess nicht offen sein
    for x in (8, 9):
        try: os.close(x)
        except OSError: pass
    f = os.open("/etc/passwd", 0); os.set_inheritable(f, True)
    r = sp_out("echo a >&8; (echo b >&9) 2>/dev/null || echo zu", lambda r, w: [(os.POSIX_SPAWN_DUP2, w, 8), (os.POSIX_SPAWN_DUP2, w, 9), (os.POSIX_SPAWN_CLOSE, 9), (os.POSIX_SPAWN_CLOSE, f)]); os.close(f); return eq(r, (0, b"a\nzu\n"))
t("posix_spawn: dup2 und close in Reihenfolge", sp_dup)
def sp_open():
    d = tempfile.mkdtemp() + "/o"; rc = spawn(["/bin/echo", "datei"], [(os.POSIX_SPAWN_OPEN, 1, d, os.O_WRONLY | os.O_CREAT, 0o600)]); return eq((rc, open(d).read()), (0, "datei\n"))
t("posix_spawn: open", sp_open)
def sp_many():
    err = []
    def w():
        for _ in range(6):
            f = os.open("/etc/passwd", 0); x = spawn(["/bin/true"]); os.close(f); x and err.append(x)
    T = [threading.Thread(target=w) for _ in range(6)]; [x.start() for x in T]; [x.join() for x in T]; return eq(err, [])
t("posix_spawn: 36 Kinder aus 6 Threads", sp_many)
t("os.fork + exec", lambda: eq(os.waitstatus_to_exitcode(os.waitpid(os.spawnv(os.P_NOWAIT, "/bin/sh", ["sh", "-c", "exit 4"]), 0)[1]), 4))
def many():
    err = []
    def w(i):
        try:
            for k in range(6):
                f = open("/etc/passwd"); r = subprocess.run(["/bin/echo", f"{i}.{k}"], stdout=subprocess.PIPE, timeout=LIM).stdout; f.close()
                if r != f"{i}.{k}\n".encode(): err.append(r)
        except Exception as e: err.append(repr(e))
    T = [threading.Thread(target=w, args=(i,)) for i in range(6)]; [x.start() for x in T]; [x.join() for x in T]
    return eq(err, [])
t("36 Kinder aus 6 Threads", many)
n0 = fds(); [sh("true") for _ in range(5)]
t("keine Descriptor-Lecks im Elternprozess", lambda: eq(fds(), n0))
def crange():
    libc = ctypes.CDLL(None); a = os.open("/etc/passwd", 0); b = os.dup(a); pid = os.fork()
    if pid == 0:
        try: libc.close_range(a, b, 0); os.fstat(a); os._exit(1)
        except OSError: os._exit(0)
        except AttributeError: os._exit(0)
    rc = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]); os.fstat(a); os.close(a); os.close(b); return eq(rc, 0)
t("close_range nach fork", crange)
data = os.urandom(300000); d = tempfile.mkdtemp(); src = d + "/a"; open(src, "wb").write(data)
def sf(off):
    i, o = os.open(src, 0), os.open(d + "/b", os.O_RDWR | os.O_CREAT | os.O_TRUNC); p, tot = off or 0, 0
    for _ in range(100):
        n = os.sendfile(o, i, off if off is None else p, 1 << 17)
        if not n: break
        p += n
    else: return "endet nie"
    pos = os.lseek(i, 0, 1); os.close(i); os.close(o); r = open(d + "/b", "rb").read()
    return True if r == data[off or 0:] and pos == (len(data) if off is None else 0) else f"{len(r)} Bytes, Position {pos}"
t("sendfile mit Offset", lambda: sf(0)); t("sendfile ab 1000", lambda: sf(1000)); t("sendfile ohne Offset", lambda: sf(None))
def sfsock():   # nicht blockierender Socket: nichts darf verloren gehen
    a, b = socket.socketpair(); a.setblocking(False); i = os.open(src, 0); got = []
    def rd():
        while (x := b.recv(7000)): got.append(x); time.sleep(0.0005)
    th = threading.Thread(target=rd); th.start()
    while True:
        try:
            if not os.sendfile(a.fileno(), i, None, 1 << 17): break
        except BlockingIOError: select.select([], [a], [], 5)
    a.close(); th.join(); os.close(i); return True if b"".join(got) == data else f"{len(b''.join(got))} statt {len(data)} Bytes"
t("sendfile an vollen Socket", sfsock)
def small(path):   # 280-Byte-Puffer wie in Pythons _posixsubprocess
    libc = ctypes.CDLL(None, use_errno=True); nr = 217 if os.uname().machine == "x86_64" else 61; f = os.open(path, os.O_DIRECTORY); b = ctypes.create_string_buffer(280); L = []
    while True:
        n = libc.syscall(nr, f, b, 280)
        if n < 0: return os.strerror(ctypes.get_errno())
        if n == 0: break
        o = 0
        while o < n: rl = struct.unpack_from("=H", b, o + 16)[0]; L.append(b.raw[o + 19:o + rl].split(b"\0")[0].decode()); o += rl
        if len(L) > 5000: return "endet nie"
    os.close(f); return eq(sorted(x for x in L if x not in (".", "..")), sorted(os.listdir(path)))
t("getdents64 mit kleinem Puffer", lambda: small("/usr/bin")); t("getdents64 klein, /etc", lambda: small("/etc")); t("getdents64 klein, tmp", lambda: small(d))
ev = threading.Event(); th = threading.Thread(target=ev.wait); th.start()
def ps(p, want): s = open(p).read(); f = s[s.rindex(")") + 2:].split(); return True if s.startswith(f"{want} (") and f[0] in "RS" else s[:80]
t("/proc/self/stat", lambda: ps("/proc/self/stat", os.getpid()))
t("/proc/self/task/<tid>/stat", lambda: ps(f"/proc/self/task/{th.native_id}/stat", th.native_id))
def tidstat():
    try: os.kill(th.native_id, 0); return None   # Nummer gehört gerade einem anderen Prozess
    except ProcessLookupError: return ps(f"/proc/{th.native_id}/stat", th.native_id)
t("/proc/<tid>/stat", tidstat)
def child_proc():   # Kindprozess, dessen Nummer zugleich die eines eigenen Threads ist
    T = []
    for _ in range(60): x = threading.Thread(target=ev.wait); x.start(); T.append(x)
    p = subprocess.Popen(["/bin/sleep", "20"]); time.sleep(0.5); same = p.pid in [x.native_id for x in T]
    try: c = open(f"/proc/{p.pid}/cmdline", "rb").read(); s = open(f"/proc/{p.pid}/stat").read()
    finally: p.kill(); p.wait()
    print("      Nummer", p.pid, "auch Thread:", same); return True if b"sleep" in c and s.startswith(f"{p.pid} (") else repr((c, s[:60]))
t("/proc/<Kind> trotz vieler Threads", child_proc)
ev.set()
def nl():
    s = socket.socket(socket.AF_NETLINK, socket.SOCK_RAW, 0); s.bind((0, 0)); me = s.getsockname()[0]
    s.send(struct.pack("=IHHIIB3x", 20, 22, 0x301, 5, 0, 0)); r = s.recv(65536); ln, ty, fl, sq, pid = struct.unpack("=IHHII", r[:16]); return eq((sq, pid), (5, me))
t("netlink: Kennung der Antwort", nl)
t("IP_RECVERR", lambda: socket.socket(socket.AF_INET, socket.SOCK_DGRAM).setsockopt(0, 11, 1))
t("Name auflösen", lambda: bool(socket.getaddrinfo("dl-cdn.alpinelinux.org", 443)))
# inotify: was poll() lesbar nennt, muss read() auch liefern (GLib bricht sonst ab)
def ino(mask, act):
    C = ctypes.CDLL(None, use_errno=True); d = tempfile.mkdtemp(); os.mkdir(d + "/da"); f = C.inotify_init1(0o4000)
    try:
        wd = C.inotify_add_watch(f, d.encode(), mask); p = select.poll(); p.register(f, select.POLLIN)
        if p.poll(50): return "ohne Ereignis lesbar"
        act(d); got = []
        while p.poll(400):
            n = ctypes.c_int(); C.ioctl(f, 0x541B, ctypes.byref(n)); b = os.read(f, 4096)   # EAGAIN hier wäre der Fehler
            while b:
                w, m, c, l = struct.unpack("iIII", b[:16]); b = b[16 + l:] if (nm := b[16:16 + l].rstrip(b"\0").decode()) or True else b
                if w == wd: got.append((m & 0xfff, nm))
        C.inotify_rm_watch(f, wd)
        if not p.poll(400) or struct.unpack("iIII", os.read(f, 4096)[:16])[1] != 0x8000: return "kein IN_IGNORED nach rm_watch"
        return got
    finally: os.close(f)
def ino_dir():
    r = ino(0xfc6, lambda d: (os.mkdir(d + "/neu"), os.rmdir(d + "/da"))); return True if isinstance(r, list) and (0x100, "neu") in r and (0x200, "da") in r else repr(r)
t("inotify: Unterordner anlegen und löschen", ino_dir)
t("inotify: nichts Überwachtes passiert", lambda: eq(ino(0x800, lambda d: (os.mkdir(d + "/neu"), os.chmod(d, 0o700))), []))
t("inotify: nur IN_MOVED_TO", lambda: eq(ino(0x80, lambda d: os.rename(d + "/da", d + "/x")), [(0x80, "x")]))
# geteilte Abbildung ohne Schreibrecht zeigt, was eine zweite, schreibbare später ändert; mit Ausführrecht so benutzt von orc (GStreamer)
def shared(prot, data, use):
    C = ctypes.CDLL(None, use_errno=True); C.mmap.restype = ctypes.c_void_p; C.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t] + [ctypes.c_int] * 3 + [ctypes.c_long]
    with tempfile.TemporaryFile() as f:
        f.truncate(65536); w, r = (C.mmap(None, 65536, p, 1, f.fileno(), 0) for p in (3, prot))
        if ctypes.c_void_p(-1).value in (w, r): return f"mmap: Fehler {ctypes.get_errno()}"
        ctypes.memmove(w, data, len(data)); return use(r)
CODE = {"aarch64": bytes.fromhex("40058052c0035fd6"), "x86_64": bytes.fromhex("b82a000000c3")}[os.uname().machine]   # return 42
t("geteilter Speicher, nur lesbar", lambda: eq(shared(1, b"hallo", lambda p: ctypes.string_at(p, 5)), b"hallo"))
t("geteilter Speicher, ausführbar", lambda: eq(shared(5, CODE, lambda p: ctypes.CFUNCTYPE(ctypes.c_int)(p)()), 42))
# Futex zwischen zwei Prozessen, die denselben Speicher an verschiedenen Stellen abbilden: DRI3 (OpenGL unter X11) hängt sonst für immer
def futex2(flag):
    C = ctypes.CDLL(None, use_errno=True); C.mmap.restype = ctypes.c_void_p; C.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t] + [ctypes.c_int] * 3 + [ctypes.c_long]
    nr = {"aarch64": 98, "x86_64": 202}[os.uname().machine]
    def fx(a, op, v, sec=None):
        ts = struct.pack("qq", int(sec), int(sec % 1 * 1e9)) if sec is not None else None
        r = C.syscall(ctypes.c_long(nr), ctypes.c_void_p(a), ctypes.c_long(op | flag), ctypes.c_long(v), ts, None, ctypes.c_long(0)); return r if r >= 0 else -ctypes.get_errno()
    with tempfile.TemporaryFile() as f:
        f.truncate(65536); a = C.mmap(None, 65536, 3, 1, f.fileno(), 0); w = ctypes.c_uint32.from_address(a)
        if (r := fx(a, 0, 7)) != -11: return f"falscher Wert: {r} statt EAGAIN"
        t0 = time.time(); r = fx(a, 0, 0, 0.2)
        if r != -110 or not 0.15 < time.time() - t0 < 3: return f"Zeitablauf: {r} nach {time.time() - t0:.2f} s"
        pid = os.fork()
        if not pid:
            b = C.mmap(None, 65536, 3, 1, f.fileno(), 0); ctypes.c_uint32.from_address(b + 4).value = 1; r = fx(b, 0, 0, 10); os._exit(0 if r in (0, -11) and ctypes.c_uint32.from_address(b).value == 1 else 1)
        while not ctypes.c_uint32.from_address(a + 4).value: time.sleep(0.01)
        time.sleep(0.3); t0 = time.time(); w.value = 1; n = fx(a, 1, 1); st = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]); C.munmap(ctypes.c_void_p(a), ctypes.c_size_t(65536))
        return True if (n, st) == (1, 0) and time.time() - t0 < 5 else f"geweckt {n}, Kind {st}, {time.time() - t0:.1f} s"
t("Futex zwischen zwei Prozessen", lambda: futex2(0))
print("Fehler:", bad)
