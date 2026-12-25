# sound.py - prüft den SBC-Encoder gegen ffmpegs Decoder und den Raumklang (Laufzeit, Pegel, Klangfarbe, Drehen ohne Knacken): sound.py ORDNER
import array, math, random, subprocess, sys
O = sys.argv[1]; bad = good = 0; R = 48000
def check(ok, what):
    global bad, good
    good += bool(ok); bad += not ok; print(('  ok      ' if ok else '  FALSCH  ') + what, flush=True)
def floats(b): a = array.array('f'); a.frombytes(b[:len(b) & ~3]); return a
def pipe(a, x): return subprocess.run(a, input=x, stdout=subprocess.PIPE, check=True).stdout
def ff(a, x): return pipe(['ffmpeg', '-v', 'error'] + a, x)
db = lambda a, b: 20 * math.log10(max(a, 1e-12) / max(b, 1e-12)); rms = lambda v: math.sqrt(sum(x * x for x in v) / len(v))

print('Klang'); random.seed(1)
for rate in (48000, 44100):
    lp = [0, 0]; ref = array.array('f')
    for i in range(rate):
        t = i / rate
        for c in (0, 1):
            lp[c] += .2 * (random.uniform(-.2, .2) - lp[c])
            ref.append(.25 * math.sin(6.28318 * 440 * t + c) + .12 * math.sin(6.28318 * (1200 + 300 * c) * t) + .05 * math.sin(6.28318 * 7000 * t) + lp[c])
    for pool, least in ((53, 28), (35, 23.5)):
        sbc = pipe([O + '/sbc_test', str(rate), str(pool)], ref.tobytes()); d = floats(ff(['-f', 'sbc', '-i', '-', '-f', 'f32le', '-ac', '2', '-'], sbc)); s = e = 0
        for i in range(4000, len(d) - 4146): s += ref[i] ** 2; e += (ref[i] - d[i + 146]) ** 2        # 73 Werte Verzug hat das Filter
        n = 10 * math.log10(s / e); check(n > least and len(d) > len(ref) - 256, 'SBC %d Hz, Bitpool %d: %.1f dB Rauschabstand' % (rate, pool, n))

def room(l, r, *a):
    x = array.array('f', bytes(8 * len(l))); x[0::2] = array.array('f', l); x[1::2] = array.array('f', r)
    o = floats(pipe([O + '/spatial_test', str(R)] + [str(v) for v in a], x.tobytes())); return o[0::2], o[1::2]
def band(sig, f):
    w = 2 * math.pi * f / R; al = math.sin(w) / 2; a0, a1, a2 = 1 + al, -2 * math.cos(w), 1 - al; x1 = x2 = y1 = y2 = e = 0
    for i, x in enumerate(sig):
        y = (al * x - al * x2 - a1 * y1 - a2 * y2) / a0; x2, x1, y2, y1 = x1, x, y1, y
        if i > 2000: e += y * y
    return math.sqrt(e / len(sig))
one = [0.0] * 4096; one[100] = 1.0; none = [0.0] * 4096
# der linke Lautsprecher steht 30 Grad links: Vorsprung des linken Ohrs in ms, wie viel lauter in dB
for yaw, ms, louder in ((0, .27, 11.2), (30, 0, 0), (-60, .67, 15), (-90, .48, 14), (90, -.48, -14), (180, -.27, -11.2)):
    l, r = room(one, none, yaw, 0); at = lambda v: max(range(100, 200), key=lambda i: abs(v[i])); p = lambda v: math.sqrt(sum(x * x for x in v[100:220]))
    t = (at(r) - at(l)) / R * 1000; v = db(p(l), p(r)); check(abs(t - ms) < .05 and abs(v - louder) < 1.5, 'Kopf %4d Grad: linkes Ohr %+.2f ms, %+.1f dB' % (yaw, t, v))
a = [random.gauss(0, .1) for _ in range(R // 2)]; b = [random.gauss(0, .1) for _ in range(R // 2)]
l, r = room(a, b, 0, 0); check(abs(db(rms(l), rms(a))) < 2 and abs(db(rms(r), rms(b))) < 2, 'Lautheit bleibt: %+.1f / %+.1f dB' % (db(rms(l), rms(a)), db(rms(r), rms(b))))
c = [db(band(l, f), band(a, f)) for f in (60, 250, 1000, 4000, 14000)]; check(max(c) - min(c) < 2.5, 'Klangfarbe bleibt: ' + ' '.join('%+.1f' % x for x in c))
l, r = room(a, a, 0, 0); check(abs(db(rms(l), rms(r))) < .2, 'Mono bleibt in der Mitte: %+.2f dB' % db(rms(l), rms(r)))
s = [.5 * math.sin(2 * math.pi * 1000 * i / R) for i in range(R)]; l, r = room(s, s, 0, 0, 200)
k = max(abs(l[i + 1] - 2 * l[i] + l[i - 1]) for i in range(3000, len(l) - 1)); check(k < .5 * (2 * math.pi * 1000 / R) ** 2 * 1.6, 'Drehen mit 200 Grad je Sekunde ohne Knacken: Knick %.4f' % k)
s = [.99 * math.sin(2 * math.pi * 200 * i / R) for i in range(R // 2)]; l, r = room(s, s, 0, 0); m = max(max(map(abs, l)), max(map(abs, r))); check(m <= 1, 'übersteuert nicht: %.3f' % m)
print('\n%d Prüfungen gut, %d schlecht' % (good, bad)); sys.exit(bad > 0)
