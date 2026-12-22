#!/usr/bin/env python3
"""Ton-Empfänger auf dem Mac für die ClokeOS-VM (CLOKEOS_VM_AUDIO=1 in run.sh startet ihn).

Die VM schickt rohes PCM (s16le, 48000 Hz, 2 Kanäle) an 10.0.2.2:8733, also an 127.0.0.1:8733 des Macs.
Das spielt hier ffplay (Homebrew ffmpeg) ab; fehlt es, wird nur gezählt, damit man den Datenfluss sieht.
"""
import array, shutil, socket, subprocess, sys, threading

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8733
FFPLAY = shutil.which("ffplay") or "/opt/homebrew/bin/ffplay"


def serve(conn):
    total = 0
    peak = 0
    player = None
    if shutil.which(FFPLAY) or FFPLAY.startswith("/"):
        try:
            player = subprocess.Popen(
                [FFPLAY, "-nodisp", "-autoexit", "-loglevel", "quiet", "-fflags", "nobuffer", "-flags", "low_delay",
                 "-probesize", "32", "-analyzeduration", "0", "-f", "s16le", "-ar", "48000", "-ch_layout", "stereo", "-i", "-"],
                stdin=subprocess.PIPE)
        except OSError as e:
            print("ffplay fehlt:", e, file=sys.stderr)
    try:
        while True:
            d = conn.recv(8192)
            if not d:
                break
            total += len(d)
            a = array.array('h', d[:len(d) // 2 * 2])
            if a: peak = max(peak, max(a), -min(a))
            if player:
                player.stdin.write(d)
                player.stdin.flush()
    except (OSError, ValueError):
        pass
    finally:
        print("Verbindung zu, %d Bytes (%.1f s), Spitze %d von 32767" % (total, total / 192000.0, peak), flush=True)
        if player:
            try: player.stdin.close()
            except OSError: pass
            try: player.wait(timeout=5)
            except subprocess.TimeoutExpired: player.kill(); player.wait()
        conn.close()


s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", PORT))
s.listen(2)
print("Ton-Empfänger auf 127.0.0.1:%d" % PORT, flush=True)
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
