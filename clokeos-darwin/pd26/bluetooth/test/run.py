# run.py - prüft pdbluetoothd gegen den simulierten Controller: run.py ORDNER [Abschnitt ...]
# die Programme liegen in $BIN (oder in ORDNER, von all.sh gebaut); in ORDNER landen Zustand, Protokoll, Mitschnitt und Ton
import asyncio, json, math, os, random, shutil, struct, subprocess, sys, time, array
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim import *

O = os.path.abspath(sys.argv[1]); BIN = os.environ.get('BIN', O); os.environ['PDAUDIO'] = 'org.clokeos.test.audio.%d' % os.getpid(); only = sys.argv[2:]; bad = []; good = 0
def check(ok, what, more=''):
    global good
    if ok: good += 1
    else: bad.append(what)
    print(('  ok      ' if ok else '  FALSCH  ') + what + (' ' + str(more) if more != '' else ''), flush=True)

class Api:
    """was Einstellungen und Kontrollzentrum tun"""
    async def open(self, path):
        for _ in range(100):
            try: self.r, self.w = await asyncio.open_unix_connection(path, limit=1 << 20); break
            except OSError: await asyncio.sleep(0.05)
        self.s = {}; self.n = 0; self.task = asyncio.create_task(self.read()); await asyncio.sleep(0.05); return self
    async def read(self):
        while l := await self.r.readline(): self.s = json.loads(l); self.n += 1
    def do(self, *a): self.w.write((' '.join(map(str, a)) + '\n').encode())
    def dev(self, a): return next((d for d in self.s.get('devices', []) if d['id'] == a), {})
    async def until(self, f, t=6):
        end = time.monotonic() + t
        while time.monotonic() < end:
            try:
                if f(self.s): return True
            except (KeyError, TypeError): pass
            await asyncio.sleep(0.01)
        return False

class Daemon:
    def __init__(self, port, sound=None, name='d'): self.port, self.sound, self.name = port, sound, name
    def start(self):
        a = [BIN + '/pdbluetoothd', '-H', 'tcp:127.0.0.1:%d' % self.port, '-S', O + '/api', '-b', O + '/%s.btsnoop' % self.name]
        if self.sound: a += ['-T', self.sound]
        if os.path.isdir(O + '/fw'): a += ['-F', O + '/fw']
        self.log = open(O + '/%s.log' % self.name, 'a'); self.p = subprocess.Popen(a, stdout=self.log, stderr=self.log, cwd=O); return self
    def stop(self):
        self.p.terminate(); self.p.wait(); self.log.close()
    def alive(self): return self.p.poll() is None
    def text(self): return open(O + '/%s.log' % self.name).read()

def sound(path, seconds, rate=48000):
    # Musikähnlich: Akkord, langsam wandernd, links und rechts verschieden, dazu leises Rauschen
    random.seed(7); a = array.array('f')
    for i in range(int(seconds * rate)):
        t = i / rate; l = .22 * math.sin(6.2832 * 220 * t) + .15 * math.sin(6.2832 * 554.4 * t + math.sin(3 * t)) + .05 * math.sin(6.2832 * 3000 * t); r = .22 * math.sin(6.2832 * 330 * t) + .12 * math.sin(6.2832 * 880 * t) + .04 * math.sin(6.2832 * 5000 * t)
        n = random.gauss(0, .01); a.append(l + n); a.append(r - n)
    a.tofile(open(path, 'wb'))

def snr(raw, sbc, rate=48000):
    open(O + '/got.sbc', 'wb').write(bytes(sbc)); subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'sbc', '-i', O + '/got.sbc', '-f', 'f32le', O + '/got.raw'], check=True)
    a = array.array('f', open(raw, 'rb').read()); b = array.array('f', open(O + '/got.raw', 'rb').read()); best = (-99, 0)
    # der Anfang fehlt, bis die Kopfhörer bereit sind: Versatz suchen, erst grob, dann genau
    la, lb = a[0::2], b[0::2]; off = 4000; win = 600; ref = lb[off:off + win]
    def err(s): return sum((la[s + i] - ref[i]) ** 2 for i in range(0, win, 3))
    s = min(range(0, max(1, min(len(la) - win, 60000))), key=err) if len(lb) > off + win else 0
    n = min(len(la) - s, len(lb) - off, 48000 * 4); e = sum((la[s + i] - lb[off + i]) ** 2 for i in range(n)); p = sum(la[s + i] ** 2 for i in range(n))
    e2 = sum((a[2 * (s + i) + 1] - b[2 * (off + i) + 1]) ** 2 for i in range(n)); p2 = sum(a[2 * (s + i) + 1] ** 2 for i in range(n))
    return 10 * math.log10(p / max(e, 1e-20)), 10 * math.log10(p2 / max(e2, 1e-20)), len(b) / 2 / rate, (s - off) / rate

async def world(port, shared=False, sound=None, name='d', fresh=True, peers=(), rtl=None):
    if fresh: shutil.rmtree(O + '/state', ignore_errors=True)
    sim = Sim(port, shared); sim.rtl = rtl; await sim.serve(); sim.peers = [f(sim) for f in peers]
    d = Daemon(port, sound, name).start(); api = await Api().open(O + '/api'); return sim, d, api

PODS = lambda s: Headphones(s, 'aa:bb:cc:00:00:01', "Test’s AirPods", 0x2014)
BOX = lambda s: Headphones(s, 'aa:bb:cc:00:00:02', 'Loud Speaker', 1, airpods=False, eirname=False, caps=(0x2f, 0xff, 2, 35))
PHONE = lambda s: Peer(s, 'aa:bb:cc:00:00:03', 'Some Phone', 0x5a020c, iocap=1)
A, B, C = 'aa:bb:cc:00:00:01', 'aa:bb:cc:00:00:02', 'aa:bb:cc:00:00:03'

async def end(sim, d, api, what):
    check(d.alive(), what + ': Dienst läuft noch'); d.stop(); sim.server.close(); t = d.text()
    check('ERROR: AddressSanitizer' not in t and 'runtime error' not in t, what + ': keine Speicherfehler'); check('host: reset' not in t, what + ': NimBLE musste nichts zurücksetzen')
    check(not sim.faults, what + ': Controller ohne Beanstandung', sim.faults[:3] if sim.faults else ''); sim.unknown and print('  (unbekannte Befehle: %s)' % ' '.join(sorted(sim.unknown)))

async def pair(sim, api, a=A):
    api.do('scan on'); ok = await api.until(lambda s: api.dev(a).get('near')); api.do('pair', a); return ok and await api.until(lambda s: api.dev(a)['connected'])

async def t_pair():
    print('Suchen und Koppeln'); raw = O + '/tone.raw'; sound(raw, 7)
    sim, d, api = await world(9311, sound=raw, name='pair', peers=(PODS, BOX, PHONE)); p, q, r = sim.peers
    check(await api.until(lambda s: s['ready'] and s['controller'] and s['classic']), 'Controller bereit', api.s.get('address')); check(sim.pagescan == 0, 'ohne gekoppelte Geräte hört er nicht auf Rufe')
    check(sim.evmask and sim.evmask[7] & 0x20 and sim.evmask[1] & 0x20 and sim.evmask[0] & 1, 'Ereignismaske enthält beide Hosts', sim.evmask.hex())
    api.do('scan on'); check(await api.until(lambda s: api.dev(A) and api.dev(B) and any(x['le'] for x in s['devices'])), 'findet Kopfhörer, Lautsprecher und Tastatur')
    check(api.dev(B)['name'] == 'Loud Speaker' and sim.names >= 1, 'fragt fehlende Namen nach'); check(not api.dev(C), 'das Telefon steht nicht zur Auswahl'); check(api.dev(A)['name'] == "Test’s AirPods", 'Name mit Sonderzeichen', api.dev(A)['name'])
    await asyncio.sleep(1.5); n = api.n; await asyncio.sleep(2); check(api.n - n <= 1, 'schwankende Empfangsstärke allein ist keine Meldung', api.n - n)
    t = time.monotonic(); api.do('pair', A); check(await api.until(lambda s: api.dev(A)['connected']), 'koppelt', '%.1f s' % (time.monotonic() - t)); check(p.enc and p.key, 'verschlüsselt, Schlüssel ausgetauscht')
    st = open(O + '/state/classic').read(); check(p.key.hex() in st and os.stat(O + '/state/classic').st_mode & 0o777 == 0o600, 'Schlüssel gespeichert, nur für den Besitzer lesbar')
    check(await api.until(lambda s: api.dev(A)['kind'] == 'airpods' and api.dev(A)['model'] == 'AirPods Pro 2'), 'erkennt das Modell'); check(await api.until(lambda s: api.dev(A)['battery']['left'] == 80), 'Akkustände', api.dev(A).get('battery'))
    x = api.dev(A); check(x['battery'] == {'left': 80, 'right': 75, 'case': 40} and x['charging'] == ['right'], 'links, rechts und Etui richtig, rechts lädt'); check(x['mode'] == 2 and x['modes'] == 15 and x['conversation'] == 1, 'Geräuschmodus', x['mode'])
    check(x['number'] == 'A3048' and x['firmware'].startswith('81.'), 'Modellnummer und Firmware', x['firmware']); check(await api.until(lambda s: api.dev(A)['playing']), 'Ton läuft'); api.do('scan off')
    for m in (3, 4, 1, 2): api.do('set', A, 'mode', m); check(await api.until(lambda s: api.dev(A)['mode'] == m), 'Modus %d' % m)
    api.do('set', A, 'conversation', 0); check(await api.until(lambda s: api.dev(A)['conversation'] == 0), 'Konversationserkennung aus'); api.do('set', A, 'adaptive', 30); check(await api.until(lambda s: api.dev(A)['adaptive'] == 30), 'adaptive Stärke')
    n = len(p.commands); api.do('set', A, 'mode', 9); api.do('set', A, 'nonsense', 1); await asyncio.sleep(.2); check(len(p.commands) == n, 'unsinnige Werte gehen nicht hinaus')
    p.level[8] = (0, 4); p.level[4] = (79, 2); p.battery(); check(await api.until(lambda s: api.dev(A)['battery'] == {'left': 79, 'right': 75}), 'Etui zu: kein Stand mehr')
    api.do('rename', A, 'Küche "1"'); check(await api.until(lambda s: api.dev(A)['name'] == 'Küche "1"'), 'umbenannt'); check(p.commands[-1] == b'\x04\0\x04\0\x1a\0\x01' + bytes([len('Küche "1"'.encode()), 0]) + 'Küche "1"'.encode(), 'Umbenennen im richtigen Format', p.commands[-1][:9].hex())
    check(await api.until(lambda s: not api.dev(A)['playing'], 9), 'Ton zu Ende'); await asyncio.sleep(2); check(p.state == 'ready', 'Strom angehalten, wenn nichts spielt', p.state)
    l, r_, sec, late = snr(raw, p.sbc); check(l > 25 and r_ > 25, 'Ton kommt richtig an', 'Rauschabstand %.1f/%.1f dB, %.1f s' % (l, r_, sec)); check(p.lost == 0, 'kein Paket fehlt', '%d Pakete zu je %.1f Rahmen' % (p.packets, p.frames / max(1, p.packets)))
    gap = max(b - a for a, b in zip(p.times, p.times[1:])); check(gap < .06, 'gleichmäßig', 'größte Lücke %.0f ms' % (gap * 1000)); check(p.conf and p.conf[0] == 0x11 and p.conf[3] == 53, 'SBC 48 kHz, Bitpool 53', p.conf.hex() if p.conf else '')
    check(sim.pagescan == 2, 'jetzt dürfen gekoppelte Geräte rufen'); sim.linkdown(p, 0x13); check(await api.until(lambda s: not api.dev(A)['connected']), 'Kopfhörer weggelegt'); await asyncio.sleep(1.5); check(p.paged == 1, 'wird danach nicht zurückgerufen')
    check(sim.call(p) and await api.until(lambda s: api.dev(A)['connected']) and p.enc, 'meldet sich selbst wieder an'); check(await api.until(lambda s: 'battery' in api.dev(A)), 'Akkustände nach dem Wiederverbinden')
    sim.call(r); await asyncio.sleep(.3); check(('rejected', 0x0f) in r.log, 'fremdes Gerät abgewiesen'); check(sim.maxout <= 8, 'nie mehr Pakete als Puffer', sim.maxout)
    api.do('forget', A); check(await api.until(lambda s: not api.dev(A).get('paired')), 'entfernt'); await asyncio.sleep(.2); check(p.key.hex() not in open(O + '/state/classic').read(), 'Schlüssel gelöscht'); await end(sim, d, api, 'Koppeln')

def sdp_uuids(body):                              # Dienstklassen aus einer Antwort lesen
    out = []; i = 0
    while i + 9 <= len(body):
        if body[i:i + 5] == b'\x09\x00\x01\x35' + body[i + 4:i + 5]: out += [struct.unpack('>H', body[j + 1:j + 3])[0] for j in range(i + 5, i + 5 + body[i + 4], 3)]; i += 5
        i += 1
    return out

async def t_incoming():
    print('Der Kopfhörer meldet sich und richtet alles selbst ein'); raw = O + '/tone2.raw'; sound(raw, 5, 44100)
    sim, d, api = await world(9312, sound=raw, name='incoming', peers=(lambda s: Headphones(s, A, 'Pods', 0x2024, caps=(0x2f, 0xff, 2, 35)),)); p, = sim.peers; p.frag = 23; p.ertm = True
    check(await pair(sim, api), 'koppelt, Kopfhörer zerlegt seine Pakete in 23 Bytes und will zuerst ERTM'); await api.until(lambda s: api.dev(A)['playing']); api.do('scan off')
    check(p.conf and p.conf[0] == 0x21 and p.conf[3] == 35, 'nur 44,1 kHz und Bitpool 35: wird übernommen', p.conf.hex() if p.conf else ''); await asyncio.sleep(1)
    d.stop(); await asyncio.sleep(.3); d.start(); api = await Api().open(O + '/api'); check(await api.until(lambda s: s['ready'] and api.dev(A).get('paired')), 'Neustart: kennt das Gerät noch'); check(await api.until(lambda s: sim.pagescan == 2), 'und hört auf Rufe')
    p.sbc = bytearray(); p.frames = 0; seen = {}
    async def setup():
        c = await p.openchan(1); seen['records'] = await p.query(c, b'\x35\x03\x19\x01\x00', 700); seen['short'] = await p.query(c, b'\x35\x03\x19\x01\x00', 60)
        seen['source'] = await p.query(c, b'\x35\x05\x1a\x00\x00\x11\x0a', 700); seen['long'] = await p.query(c, b'\x35\x11\x1c' + bytes.fromhex('0000110c00001000800000805f9b34fb'), 700); seen['none'] = await p.query(c, b'\x35\x03\x19\x11\x1f', 700); p.close(c)
        await p.openchan(0x19); k, r = await p.ask(1); seen['discover'] = r; k, r = await p.ask(0x0c, b'\x04'); seen['caps'] = r
        k, r = await p.ask(3, b'\x04\x04\x01\x00\x07\x06\x00\x00\x31\x15\x02\x23'); seen['badset'] = (k, r)          # zwei Raten zugleich gibt es nicht
        k, r = await p.ask(3, b'\x04\x04\x01\x00\x07\x06\x00\x00\x11\x15\x02\x23'); seen['set'] = k; p.state = 'set'; p.conf = bytes.fromhex('11150223'); k, r = await p.ask(6, b'\x04'); p.state = 'open'; await p.openchan(0x19); seen['up'] = True
    p.secured = lambda: asyncio.create_task(setup()); sim.call(p); check(await api.until(lambda s: api.dev(A)['connected']), 'meldet sich an'); check(await api.until(lambda s: seen.get('up')), 'richtet den Ton selbst ein', seen if not seen.get('up') else '')
    check(sorted(sdp_uuids(seen.get('records', b''))) == [0x110a, 0x110c, 0x110e, 0x110f], 'unser Dienstverzeichnis', ' '.join('%04x' % u for u in sdp_uuids(seen.get('records', b'')))); check(seen.get('short') == seen.get('records'), 'auch in kleinen Stücken gelesen'); check(sdp_uuids(seen.get('source', b'')) == [0x110a] and sdp_uuids(seen.get('long', b'')) == [0x110c] and seen.get('none') == b'\x36\x00\x00', 'Suche nach einzelnen Diensten')
    check(seen.get('discover', b'')[:1] == b'\x04' and seen['discover'][1] & 0x08 == 0, 'Ein Ausgang, Rolle Quelle'); check(seen.get('badset', (0,))[0] == 3 and seen.get('set') == 2, 'unklare Einstellung abgelehnt, klare angenommen'); check(await api.until(lambda s: api.dev(A)['playing'] and len(p.sbc) > 119 * 900, 9), 'Ton läuft'); await asyncio.sleep(1)
    check(p.commands.count(bytes.fromhex('00000400010002000000000000000000')) == 2, 'AirPods-Kanal nach dem Neustart wieder offen'); await end(sim, d, api, 'Selbst eingerichtet')

async def t_controls():
    print('Tasten, Lautstärke, Trageerkennung, Kopfbewegung'); raw = O + '/tone3.raw'; sound(raw, 9)
    keys = subprocess.Popen(['notifyutil', '-w', 'org.clokeos.media.pause', '-w', 'org.clokeos.media.play', '-w', 'org.clokeos.media.next', '-w', 'org.clokeos.media.previous', '-w', 'org.clokeos.media.duck', '-w', 'org.clokeos.media.unduck'], stdout=open(O + '/keys', 'w'))
    sim, d, api = await world(9313, sound=raw, name='controls', peers=(PODS,)); p, = sim.peers; check(await pair(sim, api) and await api.until(lambda s: api.dev(A)['playing']), 'verbunden, Ton läuft'); api.do('scan off'); await asyncio.sleep(.3)
    p.press(0x4b); p.press(0x4c); p.press(0x46); await asyncio.sleep(.2); check([p2 for p2 in (x[1] for x in p.log if x[0] == 'avrcp') if p2[2] == 0x7c and p2[0] == 9].__len__() == 6, 'jede Taste bestätigt, drücken und loslassen')
    p.ears = (1, 0); p.say(b'\x04\0\x04\0\x06\0\x01\0'); await asyncio.sleep(.1); p.say(b'\x04\0\x04\0\x06\0\0\0'); await asyncio.sleep(.1); check(await api.until(lambda s: api.dev(A)['ears'] == [0, 0]), 'Trageerkennung')
    api.do('set', A, 'autopause', 0); await asyncio.sleep(.1); p.say(b'\x04\0\x04\0\x06\0\x01\x01'); await asyncio.sleep(.1); p.say(b'\x04\0\x04\0\x4b\0\x02\0\x01\x01'); p.say(b'\x04\0\x04\0\x4b\0\x02\0\x01\x08'); await asyncio.sleep(.3)
    keys.terminate(); got = [l.split('.')[-1] for l in open(O + '/keys').read().split()]; want = ['next', 'previous', 'pause', 'pause', 'play']; told = [l.split()[-1] for l in d.text().split('\n') if 'avrcp: key' in l]; check(told == want and all(x in got for x in want + ['duck', 'unduck']), 'Tasten und Nachrichten an die Programme', ' '.join(told))
    p.turn(50); await asyncio.sleep(.1); p.turn(60); await asyncio.sleep(.1); check(p.volnote is not None and 'volume' not in [x[0] for x in p.log], 'Lautstärke am Kopfhörer geändert, Meldung wieder bestellt')
    api.do('set', A, 'spatial', 2); check(await api.until(lambda s: p.tracking), 'Kopfverfolgung eingeschaltet'); await asyncio.sleep(.5); p.yaw = 40; await asyncio.sleep(.6); mark = len(p.sbc); await asyncio.sleep(.8); p.yaw = -80; await asyncio.sleep(.6); mark2 = len(p.sbc); await asyncio.sleep(.8)
    def sides(x):
        open(O + '/h.sbc', 'wb').write(bytes(x[:119 * 250])); subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'sbc', '-i', O + '/h.sbc', '-f', 'f32le', O + '/h.raw'], check=True); a = array.array('f', open(O + '/h.raw', 'rb').read()); return [math.sqrt(sum(v * v for v in a[c::2]) / (len(a) / 2)) for c in (0, 1)]
    q, w = sides(p.sbc[mark:]), sides(p.sbc[mark2:]); check(abs(20 * math.log10(q[0] / q[1]) - 20 * math.log10(w[0] / w[1])) > 4, 'der Klang wandert mit dem Kopf', 'links/rechts %+.1f dB, dann %+.1f dB' % (20 * math.log10(q[0] / q[1]), 20 * math.log10(w[0] / w[1])))
    api.do('set', A, 'spatial', 1); check(await api.until(lambda s: p.tracking is None and api.dev(A)['spatial'] == 1), 'nur Raumklang: Sensoren wieder aus'); d.stop(); d.start(); api = await Api().open(O + '/api'); check(await api.until(lambda s: api.dev(A)['spatial'] == 1), 'Einstellung gemerkt'); await end(sim, d, api, 'Bedienung')

async def t_trouble():
    print('Störungen und Angriffe'); raw = O + '/tone4.raw'; sound(raw, 12)
    sim, d, api = await world(9314, shared=True, sound=raw, name='trouble', peers=(PODS, BOX)); p, q = sim.peers; check(await api.until(lambda s: s['classic'] and s['ready']), 'Controller mit gemeinsamen Puffern'); check('6 buffers' in d.text(), 'der klassische Teil lässt LE zwei Puffer')
    q.keysize = 1; api.do('scan on'); await api.until(lambda s: api.dev(B)); api.do('pair', B); check(await api.until(lambda s: 'weak' in api.dev(B).get('error', '')) and await api.until(lambda s: not q.handle), 'Schlüssel mit 8 Bit abgelehnt'); q.keysize = 16
    p.reach = False; q.reach = True; api.do('pair', A); check(await api.until(lambda s: api.dev(A).get('error') == 'unreachable' and api.dev(A)['state'] == 'idle'), 'nicht erreichbar: wird gesagt'); p.reach = True; check(await pair(sim, api) and await api.until(lambda s: api.dev(A)['playing']), 'koppelt trotzdem mit dem anderen'); await asyncio.sleep(.5)
    n0 = p.packets; sim.hold = True; await asyncio.sleep(1.5); sim.hold = False; await asyncio.sleep(1); check(p.packets > n0 + 20 and 'sound dropped' in d.text(), 'Funkstau: alter Ton verworfen, danach geht es weiter', '%d Pakete ausgelassen' % p.lost)
    lag = len(p.sbc); sim.event(0x31, q.addr); await asyncio.sleep(.2); check(('nopair', 0x18) in q.log, 'unaufgeforderte Kopplung abgelehnt')
    p.reach = False; sim.linkdown(p, 8); t = p.paged; await asyncio.sleep(2); check(p.paged == t + 1, 'nach einem Abriss ruft er nach'); p.reach = True; check(await api.until(lambda s: api.dev(A)['connected'], 12), 'und findet den Kopfhörer wieder'); await api.until(lambda s: api.dev(A)['playing'])
    p.key = bytes(16); sim.linkdown(p, 0x13); await asyncio.sleep(.2); sim.call(p); check(await api.until(lambda s: api.dev(A).get('error') == 'pair again'), 'falscher Schlüssel: neu koppeln verlangt', api.dev(A).get('error')); check(not p.enc and p.sig is None, 'nichts läuft über die unverschlüsselte Verbindung'); await asyncio.sleep(.5)
    check(await pair(sim, api) and await api.until(lambda s: api.dev(A)['playing']), 'neu gekoppelt'); api.do('scan on'); await asyncio.sleep(2); lost = p.lost; check(sim.names >= 0 and d.alive(), 'Suche während der Musik', '%d Pakete ausgelassen' % lost)
    api.do('power off'); check(await api.until(lambda s: not s['power'] and not api.dev(A)['connected']) and await api.until(lambda s: sim.pagescan == 0), 'ausgeschaltet: getrennt und taub'); api.do('power on'); check(await api.until(lambda s: sim.pagescan == 2), 'wieder an'); await end(sim, d, api, 'Störungen')

class Audio:
    """coreaudiod aus ../coreaudiod, für den Mac gebaut, und play als Programm, das Ton abspielt"""
    last = None
    def __init__(self): self.start()
    async def ready(self):
        for _ in range(100):
            await self.play()
            if self.code == 0: return self
            await asyncio.sleep(.1)
        return self
    def start(self): self.log = open(O + '/coreaudiod.log', 'a'); self.p = subprocess.Popen([BIN + '/coreaudiod'], stderr=self.log, cwd=O)
    def stop(self): self.p.terminate(); self.p.wait()
    async def play(self, *a):
        p = await asyncio.create_subprocess_exec(BIN + '/play', *map(str, a), stdout=subprocess.PIPE); self.last = p if len(a) == 1 else self.last; t, _ = await p.communicate(); self.code = p.returncode
        return {f[0].lstrip(' *'): dict(default=f[0][0] == '*', name=f[1], rate=int(f[2]), volume=float(f[3]), state=f[4]) for f in (l.split('|') for l in t.decode().split('\n')) if len(f) == 5}
    async def until(self, f, t=5):
        end = time.monotonic() + t
        while time.monotonic() < end:
            try:
                if f(await self.play()): return True
            except KeyError: pass
            await asyncio.sleep(.05)
        return False
    def end(self):
        self.stop(); t = open(O + '/coreaudiod.log').read(); check('ERROR: Address' not in t and 'runtime error' not in t, 'coreaudiod ohne Speicherfehler', [l for l in t.split('\n') if 'ERROR' in l or 'runtime' in l][:2])
    def times(self): return subprocess.run(['ps', '-o', 'cputime=', '-p', str(self.p.pid)], capture_output=True, text=True).stdout.strip()

def level(sbc):                                  # Effektivwert links und rechts
    open(O + '/lv.sbc', 'wb').write(bytes(sbc)); subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'sbc', '-i', O + '/lv.sbc', '-f', 'f32le', O + '/lv.raw'], check=True)
    a = array.array('f', open(O + '/lv.raw', 'rb').read()); return [math.sqrt(sum(v * v for v in a[c::2]) / (len(a) / 2)) for c in (0, 1)]

async def t_output():
    print('Ausgang in coreaudiod'); raw = O + '/tone5.raw'; sound(raw, 5); shutil.rmtree(O + '/prefs', ignore_errors=True); os.makedirs(O + '/prefs', exist_ok=True)
    au = await Audio().ready(); check(await au.play() == {} and au.code == 0, 'ohne Kopfhörer kein Ausgang')
    sim, d, api = await world(9317, name='output', peers=(PODS,)); p, = sim.peers; a = 'bluetooth:' + A
    check(await pair(sim, api) and await au.until(lambda s: s[a]['default']), 'Kopfhörer erscheint und ist der Ausgang', await au.play()); check((await au.play())[a]['name'] == "Test’s AirPods", 'mit seinem Namen'); api.do('scan off')
    check(await au.until(lambda s: abs(s[a]['volume'] - 90 / 127) < .01) and 'volume' not in [x[0] for x in p.log], 'Lautstärke der Kopfhörer übernommen, nicht verstellt'); await asyncio.sleep(1); check(p.packets == 0, 'solange nichts spielt, wird nichts gesendet')
    t = time.monotonic(); await au.play(raw); took = time.monotonic() - t; check(au.code == 0 and 4.5 < took < 6, 'ein Programm spielt 5 s ab', '%.2f s' % took); check(await au.until(lambda s: s[a]['state'] == 'still') and await api.until(lambda s: not api.dev(A)['playing'], 3), 'danach still')
    l, r, sec, late = snr(raw, p.sbc); check(l > 25 and r > 25, 'Ton unverändert, die Lautstärke regelt der Kopfhörer', 'Rauschabstand %.1f/%.1f dB, %.1f s' % (l, r, sec)); gap = max(y - x for x, y in zip(p.times, p.times[1:])); check(p.lost == 0 and gap < .06, 'lückenlos', 'größte Lücke %.0f ms' % (gap * 1000))
    await au.play('-', .6); check(await api.until(lambda s: p.volume == 76), 'Regler am Rechner stellt den Kopfhörer', p.volume); p.turn(50); check(await au.until(lambda s: abs(s[a]['volume'] - 50 / 127) < .01), 'Drehen am Kopfhörer stellt den Regler am Rechner')
    c0 = au.times(); await asyncio.sleep(1.5); check(au.times() == c0, 'ohne Programm keine Rechenzeit', '%s, %s' % (c0, au.times()))
    au.stop(); await asyncio.sleep(.3); check(d.alive() and api.dev(A)['connected'], 'coreaudiod beendet: Verbindung bleibt'); au.start(); check(await au.until(lambda s: s[a]['default'], 8), 'neu gestartet: Ausgang meldet sich von selbst'); check(abs((await au.play())[a]['volume'] - 50 / 127) < .01, 'mit der letzten Lautstärke')
    p.sbc = bytearray(); p.times = []; p.lost = 0; p.seq = None; await au.play(raw); await asyncio.sleep(.3); l, r, sec, late = snr(raw, p.sbc); check(l > 25, 'und spielt', 'Rauschabstand %.1f dB' % l)
    await end(sim, d, api, 'Ausgang'); check(await au.until(lambda s: s == {}), 'Bluetooth-Dienst beendet: Ausgang weg'); au.end()

async def t_outputs():
    print('Zwei Ausgänge'); raw, raw44 = O + '/tone5.raw', O + '/tone6.raw'; sound(raw, 5); sound(raw44, 3, 44100); shutil.rmtree(O + '/prefs', ignore_errors=True); os.makedirs(O + '/prefs', exist_ok=True)
    au = await Audio().ready(); sim, d, api = await world(9318, name='outputs', peers=(PODS, BOX)); p, q = sim.peers; q.absvol = False; a, b = 'bluetooth:' + A, 'bluetooth:' + B
    check(await pair(sim, api) and await au.until(lambda s: s[a]['default']), 'Kopfhörer da'); check(await api.until(lambda s: api.dev(B)), 'Lautsprecher gefunden')
    api.do('pair', B); check(await au.until(lambda s: s[b]['default'] and s[b]['rate'] == 44100), 'Lautsprecher kommt dazu und übernimmt, 44,1 kHz'); check(abs((await au.play())[b]['volume'] - .4) < .01, 'neues Gerät beginnt leise'); api.do('scan off')
    await au.play(raw44, .5); await asyncio.sleep(.3); x, y = level(q.sbc[83 * 100:83 * 700]), array.array('f', open(raw44, 'rb').read()); full = [math.sqrt(sum(v * v for v in y[c::2]) / (len(y) / 2)) for c in (0, 1)]; db = [20 * math.log10(m / n) for m, n in zip(x, full)]
    check(all(-13 < v < -11 for v in db), 'Gerät ohne eigene Lautstärke: der Rechner regelt', 'halb = %.1f/%.1f dB' % tuple(db)); n = q.packets
    await au.play('-', -1, a); check(await au.until(lambda s: s[a]['default']), 'anderen Ausgang gewählt'); await au.play(raw44); check(p.packets > 100 and q.packets == n, 'Ton geht nur dorthin', '%d Pakete' % p.packets)
    f = asyncio.create_task(au.play(raw)); await asyncio.sleep(1); n = q.packets; await au.play('-', -1, b); check(await api.until(lambda s: q.packets > n + 20) and await api.until(lambda s: not api.dev(A)['playing']), 'mitten im Ton gewechselt: spielt auf dem anderen weiter')
    api.do('disconnect', B); check(await au.until(lambda s: b not in s and s[a]['default']), 'Lautsprecher getrennt: Ausgang weg, Kopfhörer übernimmt'); n = p.packets; check(await api.until(lambda s: p.packets > n + 5), 'der Ton zieht mit um')
    api.do('disconnect', A); check(await au.until(lambda s: s == {}), 'Kopfhörer weg, während Ton läuft'); f.cancel(); au.last.terminate(); p.novol = True; p.volume = 64; api.do('connect', A); check(await au.until(lambda s: s[a]['default'], 8), 'wieder da')
    await au.play('-', .5); check(await api.until(lambda s: 'do not take a volume' in d.text()), 'lehnt eine Lautstärke ab: der Rechner übernimmt'); p.sbc = bytearray(); await au.play(raw44); await asyncio.sleep(.2); x = level(p.sbc[119 * 100:119 * 700]); check(-13 < 20 * math.log10(x[0] / full[0]) < -11, 'und regelt selbst', '%.1f dB' % (20 * math.log10(x[0] / full[0])))
    await end(sim, d, api, 'Zwei Ausgänge'); au.end()

async def t_garbage():
    print('Datenmüll auf allen Kanälen'); random.seed(int(os.environ.get('SEED', '5'))); sim, d, api = await world(9315 + int(os.environ.get('SEED', '5')), sound=None, name='garbage', peers=(PODS,)); p, = sim.peers; n = 0; rounds = int(os.environ.get('RUNDEN', '12'))
    fault = sim.fault; sim.fault = lambda s: None                          # was wir hier schicken, ist absichtlich falsch
    for k in range(rounds):
        if not d.alive(): break
        if not p.handle: api.do('disconnect', A); await asyncio.sleep(.05); (await pair(sim, api)) if not api.dev(A).get('paired') else (sim.call(p), await api.until(lambda s: api.dev(A)['connected'])); await api.until(lambda s: 'battery' in api.dev(A), 3)
        for _ in range(250):
            if not p.handle: break
            n += 1; kind = random.randrange(7); junk = bytes(random.randrange(256) for _ in range(random.choice((0, 1, 2, 3, 5, 9, 14, 20, 48, 200))))
            if kind == 0: p.send(1, bytes([random.choice((1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 99)), random.randrange(4)]) + le16(random.choice((0, 2, 4, 6, 8, len(junk)))) + junk)
            elif kind == 1: p.sig and p.send(p.sig.rcid, bytes([random.randrange(256), random.randrange(20)]) + junk)
            elif kind == 2: p.av and p.send(p.av.rcid, b'\x00\x11\x0e' + bytes([random.randrange(16), 0x48, random.choice((0, 0, 0, 0x7c, 0x30)), 0, 0x19, 0x58, random.choice((0x10, 0x20, 0x30, 0x31, 0x50))]) + junk if random.random() < .7 else junk)
            elif kind == 3: p.ap and p.send(p.ap.rcid, b'\x04\0\x04\0' + bytes([random.choice((4, 6, 9, 0x17, 0x1d, 0x4b, 0x31)), 0]) + junk)
            elif kind == 4: sim.to_host(b'\x02' + le16(p.handle | random.choice((0, 0x1000, 0x2000))) + le16(len(junk)) + junk)
            elif kind == 5: c = p.newchan(1); p.signal(2, 9, le16(1) + le16(c.lcid)); p.send(random.randrange(0x40, 0x60), bytes([random.choice((2, 4, 6, 7)), 0, 1]) + be16(len(junk)) + junk)
            else:
                code = random.choice((1, 2, 5, 6, 7, 8, 0x0c, 0x13, 0x14, 0x16, 0x17, 0x18, 0x22, 0x2f, 0x30, 0x31, 0x32, 0x33, 0x34, 0x36, 0x3b)); b = (random.choice((b'', p.addr, b'\0' + le16(p.handle), b'\x03' + p.addr)) + junk)[:255]; sim.event(code, b)
            if n % 40 == 0: await asyncio.sleep(.01)
        await asyncio.sleep(.1)
    await asyncio.sleep(.5); check(d.alive(), 'übersteht %d sinnlose Pakete' % n); t = d.text(); check('ERROR: AddressSanitizer' not in t and 'runtime error' not in t, 'keine Speicherfehler', [l for l in t.split('\n') if 'ERROR' in l or 'runtime error' in l][:2]); sim.linkdown(p, 0x13); d.stop(); sim.server.close()

def epatch(project, roms, version=0x75b8f098):
    # Aufbau wie Realteks Dateien, Inhalt erfunden: roms = {Fassung des Bausteins: Länge}
    d = [bytes(random.randrange(256) for _ in range(n)) for n in roms.values()]; at = 14 + 8 * len(d); w = []
    for b in d: w.append(at); at += len(b)
    return b'Realtech' + struct.pack('<IH', version, len(d)) + b''.join(map(le16, roms)) + b''.join(le16(len(b)) for b in d) + b''.join(struct.pack('<I', x) for x in w) + b''.join(d) + \
        bytes([project, 1, 0]) + b'\xaa\xbb\x02\x01' + b'\x51\x04\xfd\x77', dict(zip(roms, d))

async def t_firmware():
    print('Firmware für Realtek'); random.seed(3); F = O + '/fw/rtl_bt/'; shutil.rmtree(O + '/fw', ignore_errors=True); os.makedirs(F); tail = struct.pack('<I', 0x75b8f098)
    async def run(rtl, port, name, more=None):
        sim, d, api = await world(port, name=name, rtl=rtl, peers=(PODS,)); ok = await api.until(lambda s: s['classic'] and s['ready']); s = api.s
        if more: await more(sim, d, api)
        await end(sim, d, api, name); return ok, s, d.text()
    says = lambda d: [l.split('antenna ')[1] for l in d.text().split('\n') if 'antenna ' in l]
    async def alone(sim, d, api): api.do('scan on'); await asyncio.sleep(.4); check(says(d) == [], 'Antenne ohne Firmware nie geteilt', says(d))
    async def shared(sim, d, api):
        check(says(d) == [], 'Antenne bleibt beim WLAN, solange nichts gekoppelt ist', says(d)); api.do('scan on'); await asyncio.sleep(.4); api.do('scan off'); await asyncio.sleep(.4)
        check(says(d) == ['shared with Wi-Fi', 'left to Wi-Fi'], 'geteilt nur während der Suche', says(d)); await pair(sim, api); await asyncio.sleep(.3); check(says(d)[2:] == ['shared with Wi-Fi'], 'geteilt mit gekoppeltem Gerät', says(d)[2:])
        api.do('power off'); await asyncio.sleep(.5); check(says(d)[3:] == ['left to Wi-Fi'], 'Bluetooth aus: Antenne zurück', says(d)[3:])
    r = Realtek(); ok, s, t = await run(r, 9330, 'ohne Datei', alone); check(ok and s.get('missing') == 'rtl_bt/rtl8821c_fw.bin' and not r.got, 'läuft ohne Datei und nennt sie', s.get('missing'))
    f, d = epatch(10, {1: 5000, 2: 40000, 3: 6000}); open(F + 'rtl8821c_fw.bin', 'wb').write(f); open(F + 'rtl8821c_config.bin', 'wb').write(b'\x55\xab\x23\x87\0\0')
    r = Realtek(rom=1); ok, s, t = await run(r, 9331, 'geladen', shared); check(ok and 'missing' not in s and bytes(r.got) == d[2][:-4] + tail + b'\x55\xab\x23\x87\0\0', 'richtige Verbesserung mit Einstellungen übertragen', len(r.got))
    r = Realtek(rom=1, loaded=True); ok, s, t = await run(r, 9332, 'schon geladen'); check(ok and r.drops == 1 and bytes(r.got[:-10]) == d[2][:-4], 'nach einem Neustart des Dienstes noch einmal')
    r = Realtek(rom=6); ok, s, t = await run(r, 9333, 'fremdes ROM'); check(ok and not r.got and 'nothing for ROM' in t, 'unbekannte ROM-Fassung: läuft ohne')
    r = Realtek(rom=1, refuse=20); ok, s, t = await run(r, 9334, 'abgelehnt'); check(ok and 'refused' in t, 'abgelehntes Stück: läuft ohne')
    os.remove(F + 'rtl8821c_config.bin'); f, d = epatch(10, {2: 252 * 9}); open(F + 'rtl8821c_fw.bin', 'wb').write(f)
    r = Realtek(rom=1); ok, s, t = await run(r, 9335, 'glatte Länge'); check(ok and r.loaded and bytes(r.got) == d[2][:-4] + tail, 'Länge ein Vielfaches von 252: leeres letztes Stück')
    open(F + 'rtl8821c_fw.bin', 'wb').write(epatch(14, {2: 900})[0]); r = Realtek(rom=1); ok, s, t = await run(r, 9336, 'andere Baureihe'); check(ok and not r.got, 'Datei einer anderen Baureihe abgewiesen')

async def main():
    tests = {k[2:]: v for k, v in globals().items() if k.startswith('t_')}
    for k, f in tests.items():
        if only and k not in only: continue
        try: await f()
        except Exception as e: import traceback; traceback.print_exc(); bad.append(k + ' abgebrochen')
    print('\n%d Prüfungen gut, %d schlecht%s' % (good, len(bad), ''.join('\n  - ' + b for b in bad)))
if __name__ == '__main__': asyncio.run(main()); sys.exit(bool(bad))
