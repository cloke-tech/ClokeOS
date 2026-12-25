# sim.py - ein Bluetooth-Controller und die Geräte in seiner Nähe, zum Prüfen von pdbluetoothd ohne Funk
#
# Spricht H4 über TCP (pdbluetoothd -H tcp:HOST:PORT). Der Controller ist streng: mehr als ein offener Befehl, zu viele ACL-Pakete oder
# ein falsch gebautes Feld landen in self.faults. Der Kopfhörer kann, was AirPods über Bluetooth zeigen (SDP, A2DP, AVRCP und ihren
# eigenen Kanal), nach der öffentlichen Beschreibung im Projekt librepods.
import asyncio, random, struct, sys, time

le16 = lambda v: struct.pack('<H', v)
be16 = lambda v: struct.pack('>H', v)
def addr(s): return bytes(int(x, 16) for x in s.split(':'))[::-1]
def text(a): return ':'.join('%02x' % b for b in a[::-1])

class Chan:
    def __init__(self, psm, lcid): self.psm, self.lcid, self.rcid, self.mtu, self.open, self.rx, self.tx = psm, lcid, 0, 672, False, False, False

class Peer:
    """ein Gerät mit klassischem Bluetooth: L2CAP und darüber, was es anbietet"""
    psms = (1,)
    def __init__(self, sim, a, name, cod, iocap=3, eirname=True):
        self.sim, self.addr, self.name, self.cod, self.iocap, self.eirname = sim, addr(a), name, cod, iocap, eirname
        self.key = None; self.handle = None; self.enc = False; self.keysize = 16; self.chans = {}; self.nextcid = 0x50; self.ident = 0
        self.buf = b''; self.frag = 0; self.log = []; self.paged = 0; self.want = None; self.reach = True; self.visible = True; self.initiator = False
    # ---- L2CAP ----
    def send(self, cid, data):
        b = le16(len(data)) + le16(cid) + data; first = True; size = self.frag or 1021
        while b:
            self.sim.to_host(b'\x02' + le16(self.handle | (0x2000 if first else 0x1000)) + le16(len(b[:size])) + b[:size]); b = b[size:]; first = False
    def tx(self, c, data):
        assert len(data) <= c.mtu, 'zu groß'
        self.send(c.rcid, data)
    def signal(self, code, ident, data): self.send(1, bytes([code, ident]) + le16(len(data)) + data)
    def acl(self, pb, data):
        if pb == 1: self.buf += data
        else:
            if self.buf: self.sim.fault('angefangenes L2CAP-Paket nicht beendet')
            self.buf = data
        if len(self.buf) >= 4:
            n = struct.unpack('<H', self.buf[:2])[0] + 4
            if len(self.buf) > n: self.sim.fault('ACL-Daten über das Paketende hinaus')
            if len(self.buf) >= n:
                b, self.buf = self.buf[:n], b''
                self.pdu(struct.unpack('<H', b[2:4])[0], b[4:])
    def pdu(self, cid, d):
        if cid == 1: return self.signalling(d)
        c = self.chans.get(cid)
        if not c or not c.open: return self.sim.fault('Daten auf geschlossenem Kanal %04x' % cid)
        if len(d) > 1691: self.sim.fault('mehr als unsere MTU')
        self.data(c, d)
    def newchan(self, psm):
        c = Chan(psm, self.nextcid); self.nextcid += 1; self.chans[c.lcid] = c
        return c
    def signalling(self, d):
        while len(d) >= 4:
            code, ident, n = d[0], d[1], struct.unpack('<H', d[2:4])[0]; v = d[4:4 + n]; d = d[4 + n:]
            if code == 2:
                psm, scid = struct.unpack('<HH', v)
                if psm not in self.psms: self.signal(3, ident, le16(0) + le16(scid) + le16(2) + le16(0)); continue
                if psm != 1 and not self.enc: self.sim.fault('Kanal %04x vor der Verschlüsselung' % psm)
                c = self.newchan(psm); c.rcid = scid
                self.signal(3, ident, le16(c.lcid) + le16(scid) + le16(1) + le16(0))   # erst "wartet", dann ja
                self.signal(3, ident, le16(c.lcid) + le16(scid) + le16(0) + le16(0)); self.config(c)
            elif code == 3:
                dcid, scid, res, st = struct.unpack('<HHHH', v); c = self.chans.get(scid)
                if c and res == 0: c.rcid = dcid; self.config(c)
                elif c and res != 1: del self.chans[scid]; self.log.append(('refused', c.psm, res))
            elif code == 4:
                c = self.chans[struct.unpack('<H', v[:2])[0]]; o = v[4:]
                while len(o) >= 2:
                    if o[0] == 1: c.mtu = struct.unpack('<H', o[2:4])[0]
                    o = o[2 + o[1]:]
                self.signal(5, ident, le16(c.rcid) + le16(0) + le16(0)); c.rx = True; self.maybe(c)
            elif code == 5:
                scid, fl, res = struct.unpack('<HHH', v[:6]); c = self.chans.get(scid)
                if res: self.log.append(('config', res, v[6:].hex()))
                if c and res == 0: c.tx = True; self.maybe(c)
                elif c and res == 1: self.config(c, plain=True)
            elif code == 6:
                dcid, scid = struct.unpack('<HH', v); self.signal(7, ident, v); c = self.chans.pop(dcid, None)
                if c: self.closed(c)
            elif code == 7: pass
            elif code == 0x0a: self.signal(0x0b, ident, v[:2] + le16(0) + (struct.pack('<I', 0x2b8) if v[0] == 2 else b'\x06' + bytes(7)))
            elif code == 0x0b: self.log.append(('info', v.hex()))
            elif code == 1: self.log.append(('reject', v.hex()))
            elif code == 9: self.log.append(('echo', v))
            else: self.sim.fault('Signal %02x' % code)
    ertm = False
    def config(self, c, plain=False):
        self.ident = self.ident % 255 + 1
        o = b'\x01\x02' + le16(1005)
        if self.ertm and not plain: o += b'\x04\x09\x03\x08\x03\xd0\x07\xe0\x2e\xf4\x03'
        self.signal(4, self.ident, le16(c.rcid) + le16(0) + o)
    def maybe(self, c):
        if c.rx and c.tx and not c.open: c.open = True; self.opened(c)
    def connect(self, psm):
        c = self.newchan(psm); self.ident = self.ident % 255 + 1; self.signal(2, self.ident, le16(psm) + le16(c.lcid)); return c
    def close(self, c):
        self.ident = self.ident % 255 + 1; self.signal(6, self.ident, le16(c.rcid) + le16(c.lcid)); self.chans.pop(c.lcid, None)
    def opened(self, c): pass
    def closed(self, c): pass
    def data(self, c, d):
        if c.psm == 1: self.sdp(c, d)
    def linked(self): pass
    def down(self): self.handle = None; self.enc = False; self.chans = {}; self.buf = b''
    # ---- SDP ----
    records = {}
    def sdp(self, c, d):
        pdu, tid, n = d[0], d[1:3], struct.unpack('>H', d[3:5])[0]; p = d[5:]
        if n != len(p): self.sim.fault('SDP-Länge')
        if pdu != 6:
            f = self.waits.pop(('sdp', tid), None) if hasattr(self, 'waits') else None
            if f: f.set_result(d)
            return
        uuid = struct.unpack('>H', p[3:5])[0]; cont = p[15:]; want = p[7:15]
        if p[:3] != b'\x35\x03\x19' or p[7:] [:3] != b'\x35\x05\x0a': self.sim.fault('SDP-Anfrage ' + p.hex())
        rec = self.records.get(uuid); body = (b'\x35' + bytes([len(rec)]) + rec) if rec else b''; full = b'\x36' + be16(len(body)) + body
        off = cont[1] if cont and cont[0] else 0; part = full[off:off + 40]; more = off + 40 < len(full)
        r = be16(len(part)) + part + (bytes([1, off + 40]) if more else b'\0')
        self.tx(c, b'\x07' + tid + be16(len(r)) + r)

class Headphones(Peer):
    psms = (1, 0x19, 0x17, 0x1001)
    def __init__(self, sim, a, name, pid=0x2014, caps=(0x3f, 0xff, 2, 53), airpods=True, **k):
        super().__init__(sim, a, name, 0x240418, **k)
        self.pid, self.caps, self.airpods = pid, caps, airpods
        if not airpods: self.psms = (1, 0x19, 0x17)
        did = b'\x09\x02\x00\x09\x01\x02\x09\x02\x01\x09' + be16(0x4c if airpods else 0x9e) + b'\x09\x02\x02\x09' + be16(pid) + b'\x09\x02\x03\x09\x01\x00\x09\x02\x04\x28\x01\x09\x02\x05\x09\x00\x01'
        cls = lambda u: b'\x09\x00\x01\x35\x03\x19' + be16(u)
        self.records = {0x1200: did, 0x110b: cls(0x110b), 0x110e: cls(0x110e)}
        self.state = 'idle'; self.sbc = bytearray(); self.seq = None; self.ts = None; self.packets = 0; self.lost = 0; self.times = []; self.conf = None
        self.volume = 90; self.volnote = None; self.commands = []; self.mode = 2; self.level = {4: (80, 2), 2: (75, 1), 8: (40, 2)}; self.ears = (0, 0)
        self.tracking = None; self.shaken = False; self.playnote = None; self.tid = 0; self.mute_ack = False; self.absvol = True; self.novol = False; self.waits = {}; self.frames = 0
    def down(self):
        super().down(); self.state = 'idle'; self.volnote = None; self.shaken = False; self.sig = self.media = self.av = self.ap = None
        if self.tracking: self.tracking.cancel(); self.tracking = None
    sig = media = av = ap = None
    def opened(self, c):
        if c.psm == 0x19:
            if not self.sig: self.sig = c
            else:
                self.media = c
                if self.state != 'open': self.sim.fault('Tonkanal im Zustand ' + self.state)
                self.state = 'ready'; self.seq = None
        elif c.psm == 0x17: self.av = c
        elif c.psm == 0x1001: self.ap = c
        if c.lcid in self.waits: self.waits.pop(c.lcid).set_result(True)
    def closed(self, c):
        if c is self.media: self.media = None; self.state = 'idle'
        if c is self.sig: self.sig = None
    def data(self, c, d):
        if c.psm == 1: self.sdp(c, d)
        elif c is self.sig: self.avdtp(c, d)
        elif c is self.media: self.rtp(d)
        elif c is self.av: self.avctp(c, d)
        elif c is self.ap: self.aap(c, d)
    # ---- Ton ----
    def avdtp(self, c, d):
        tid, kind, sig, p = d[0] >> 4, d[0] & 3, d[1] & 63, d[2:]
        if d[0] & 0x0c: self.sim.fault('AVDTP zerlegt')
        if kind: self.log.append(('avdtp', sig, kind, p)); f = self.waits.pop(('sig', tid), None); f and f.set_result((kind, p)); return
        ok = lambda b=b'': self.tx(c, bytes([tid << 4 | 2, sig]) + b)
        no = lambda e, b=b'': self.tx(c, bytes([tid << 4 | 3, sig]) + b + bytes([e]))
        self.log.append(('ask', sig))
        if sig == 1: ok(bytes([2 << 2, 0x08, 1 << 2, 0x08]))                     # zuerst ein Empfänger für AAC
        elif sig == 2:
            seid = p[0] >> 2
            ok(b'\x01\x00\x07\x08\x00\x02\x80\x01\x04\x83\xe8\x00' if seid == 2 else b'\x01\x00\x07\x06\x00\x00' + bytes(self.caps) + b'\x08\x00')
        elif sig == 3:
            acp, intr, o = p[0] >> 2, p[1] >> 2, p[2:]
            if acp != 1 or o[:6] != b'\x01\x00\x07\x06\x00\x00' or len(o) != 10: self.sim.fault('SetConfiguration ' + p.hex()); no(0x29, b'\x07'); return
            f, b, lo, hi = o[6:]
            one = lambda x: x and not x & x - 1
            if not (one(f & 0xf0) and one(f & 15) and one(b & 0xf0) and one(b & 12) and one(b & 3)): self.sim.fault('SBC-Einstellung nicht eindeutig %02x %02x' % (f, b))
            if f & ~self.caps[0] or b & ~self.caps[1] or lo < self.caps[2] or hi > self.caps[3]: self.sim.fault('SBC-Einstellung außerhalb der Fähigkeiten')
            self.conf = o[6:]; self.state = 'set'; ok()
            self.tid = (self.tid + 1) & 15; self.tx(c, bytes([self.tid << 4, 13, intr << 2]) + be16(1500))   # Verzögerung 150 ms
        elif sig == 6:
            if self.state != 'set': self.sim.fault('Open im Zustand ' + self.state)
            self.state = 'open'; ok()
        elif sig == 7:
            if self.state != 'ready': self.sim.fault('Start im Zustand ' + self.state); no(0x31, p[:1]); return
            self.state = 'streaming'; ok()
        elif sig == 9:
            if self.state != 'streaming': self.sim.fault('Suspend im Zustand ' + self.state)
            self.state = 'ready'; self.seq = None; ok()
        elif sig in (8, 10): self.state = 'idle'; ok()
        else: self.tx(c, bytes([tid << 4 | 1, sig]))
    def rtp(self, d):
        if self.state != 'streaming': self.sim.fault('Ton im Zustand ' + self.state)
        v, pt, seq, ts, ssrc = struct.unpack('>BBHII', d[:12]); n = d[12]; pay = d[13:]
        if v != 0x80 or pt & 0x7f < 96: self.sim.fault('RTP-Kopf')
        size = len(pay) // n if n else 0
        if not 1 <= n <= 15 or size * n != len(pay) or any(pay[i * size] != 0x9c for i in range(n)): self.sim.fault('SBC-Paket mit %d Rahmen' % n); return
        if self.seq is not None and seq != self.seq: self.lost += (seq - self.seq) & 0xffff
        if self.ts is not None and self.seq == seq and ts != self.ts: self.sim.fault('Zeitstempel springt um %d' % (ts - self.ts))
        self.seq = (seq + 1) & 0xffff; self.ts = (ts + 128 * n) & 0xffffffff
        self.sbc += pay; self.packets += 1; self.frames += n; self.times.append(time.monotonic())
    async def ask(self, sig, p=b''):
        self.tid = (self.tid + 1) & 15; f = asyncio.get_running_loop().create_future(); self.waits[('sig', self.tid)] = f
        self.tx(self.sig, bytes([self.tid << 4, sig]) + p)
        return await asyncio.wait_for(f, 3)
    async def openchan(self, psm):
        c = self.connect(psm); f = asyncio.get_running_loop().create_future(); self.waits[c.lcid] = f; await asyncio.wait_for(f, 3); return c
    async def query(self, c, pattern, most):
        """das Dienstverzeichnis des Rechners lesen, wenn nötig in mehreren Stücken"""
        out = b''; cont = b'\0'; k = 0
        while k < 40:
            k += 1; tid = be16(0x700 + k); f = asyncio.get_running_loop().create_future(); self.waits[('sdp', tid)] = f; q = pattern + be16(most) + b'\x35\x05\x0a\x00\x00\xff\xff' + cont
            self.tx(c, b'\x06' + tid + be16(len(q)) + q); r = await asyncio.wait_for(f, 2)
            if r[0] != 7: return r
            n = struct.unpack('>H', r[5:7])[0]; out += r[7:7 + n]; cont = r[7 + n:]
            if n > most or struct.unpack('>H', r[3:5])[0] != len(r) - 5 or len(cont) != cont[0] + 1: self.sim.fault('SDP-Antwort')
            if cont[0] == 0: return out
    # ---- Fernbedienung ----
    def avctp(self, c, d):
        tid, cr, pid, p = d[0] >> 4, d[0] >> 1 & 1, struct.unpack('>H', d[1:3])[0], d[3:]
        if pid != 0x110e or d[0] & 0x0d: self.sim.fault('AVCTP-Kopf ' + d[:3].hex())
        if cr: self.log.append(('avrcp', p)); return
        if p[1] != 0x48 or p[2] != 0 or p[3:6] != b'\x00\x19\x58': self.sim.fault('AV/C ' + p.hex()); return
        pdu, n, q = p[6], struct.unpack('>H', p[8:10])[0], p[10:]
        if n != len(q): self.sim.fault('AVRCP-Länge')
        rsp = lambda t, b: self.tx(c, bytes([tid << 4 | 2]) + be16(0x110e) + bytes([t]) + p[1:8] + be16(len(b)) + b)
        if pdu == 0x31 and q[0] == 0x0d:
            if p[0] != 3 or n != 5: self.sim.fault('RegisterNotification')
            if not self.absvol: rsp(8, b''); return
            self.volnote = (tid, p[1:8]); rsp(15, bytes([0x0d, self.volume]))
        elif pdu == 0x50:
            if p[0] != 0: self.sim.fault('SetAbsoluteVolume ist ein Control-Befehl')
            if self.novol: rsp(10, b'\x01'); return
            self.volume = q[0]; self.log.append(('volume', q[0])); rsp(9, q)
        else: self.sim.fault('AVRCP-Befehl %02x' % pdu)
    def turn(self, v):
        self.volume = v
        if self.volnote:
            tid, h = self.volnote; self.volnote = None; self.tx(self.av, bytes([tid << 4 | 2]) + be16(0x110e) + b'\x0d' + h + be16(2) + bytes([0x0d, v]))
    def press(self, key):
        for up in (0, 0x80): self.tx(self.av, b'\x50' + be16(0x110e) + bytes([0, 0x48, 0x7c, key | up, 0]))
    # ---- AirPods ----
    def say(self, h): self.ap and self.tx(self.ap, bytes.fromhex(h.replace(' ', '')) if isinstance(h, str) else h)
    def battery(self): self.say(b'\x04\0\x04\0\x04\0' + bytes([len(self.level)]) + b''.join(bytes([k, 1, v[0], v[1], 1]) for k, v in self.level.items()))
    def aap(self, c, d):
        self.commands.append(d)
        if d == bytes.fromhex('00000400010002000000000000000000'): self.shaken = True; self.say('01000400 00000100 02000000 00000000 0000'); return
        if not self.shaken or d[:4] != b'\x04\0\x04\0': self.sim.fault('AirPods-Paket ' + d.hex()); return
        op = struct.unpack('<H', d[4:6])[0]
        if op == 0x0f:
            self.battery(); self.say(b'\x04\0\x04\0\x06\0' + bytes(self.ears)); self.say('040004000900 0d%02x000000' % self.mode); self.say('040004000900 2801000000')
            self.say(bytes.fromhex('040004001d0002d5000400') + b'\0'.join([self.name.encode(), b'A3048', b'Apple Inc.', b'SERIAL0000', b'81.2675000075000000.6814', b'81.2675000075000000.6814', b'1.0.0']) + b'\0')
        elif op == 0x09:
            if len(d) != 11: self.sim.fault('Steuerbefehl mit %d Bytes' % len(d))
            if d[6] == 0x0d: self.mode = d[7]
            self.say(d)
        elif op == 0x17:
            on = d[10] == 0x10
            if self.tracking: self.tracking.cancel(); self.tracking = None
            if on: self.tracking = asyncio.get_running_loop().create_task(self.head())
    yaw = pitch = 0.0
    async def head(self):
        while True:
            v = self.pitch / 180 * 32000; w = self.yaw / 180 * 32000
            b = bytearray(72); b[:12] = bytes.fromhex('040004001700000010004500'); struct.pack_into('<hhh', b, 43, 120, int(500 + v + w), int(-300 + v - w))
            self.say(bytes(b)); await asyncio.sleep(0.02)

class Realtek:
    """was ein Baustein wie der im RTL8821CE vor dem Zurücksetzen annimmt: Firmware in Stücken, gezählt 0 bis 127 und dann ab 1"""
    def __init__(self, rom=1, loaded=False, refuse=None): self.rom, self.loaded, self.refuse, self.got, self.next, self.drops = rom, loaded, refuse, bytearray(), 0, 0
    def version(self): return b'\x08' + le16(0xf098 if self.loaded else 0x0c) + b'\x08\x5d\0' + le16(0x75b8 if self.loaded else 0x8821)
    def command(self, sim, op, p):
        if op == 0xfc6d: sim.done(op, b'\0' + bytes([self.rom]))
        elif op == 0xfc66: self.loaded = False; self.drops += 1; self.got.clear(); self.next = 0; sim.busy = None      # darauf antwortet er nicht
        elif op == 0xfc20:
            if p[0] & 0x7f != self.next: sim.fault('Firmware-Stück %d statt %d' % (p[0] & 0x7f, self.next))
            if len(p) != 253 and not p[0] & 0x80: sim.fault('kurzes Firmware-Stück mittendrin')
            if self.refuse is not None and len(self.got) // 252 == self.refuse: sim.done(op, b'\x12' + p[:1]); return
            self.got += p[1:]; self.next = 1 if self.next == 0x7f else self.next + 1; self.loaded = bool(p[0] & 0x80); sim.done(op, b'\0' + p[:1])
        else: sim.done(op, b'\x01')

class Sim:
    def __init__(self, port, shared=False):
        self.port, self.shared = port, shared; self.peers = []; self.faults = []; self.w = None; self.busy = None; self.count = {}; self.out = 0; self.maxout = 0
        self.keyboard = True; self.lescan = None; self.inq = None; self.next = 0x40; self.pagescan = 0; self.lepend = False; self.resets = 0; self.rate = 0.0012; self.hold = False
        self.loop = asyncio.get_running_loop(); self.unknown = set(); self.queue = []; self.names = 0; self.air = 0; self.evmask = b''
    def fault(self, s):
        self.faults.append(s); print('  FEHLER:', s, flush=True)
    def to_host(self, b): self.w and self.w.write(b)
    def event(self, code, p): self.to_host(bytes([4, code, len(p)]) + p)
    def done(self, op, ret=b'\0'):
        self.busy = None; self.event(0x0e, b'\x01' + le16(op) + ret)
    def status(self, op, st=0): self.busy = None; self.event(0x0f, bytes([st, 1]) + le16(op))
    def later(self, s, fn, *a): return self.loop.call_later(s, fn, *a)
    def peer(self, a): return next((p for p in self.peers if p.addr == a), None) or Peer(self, text(a), 'niemand', 0)
    def by_handle(self, h): return next((p for p in self.peers if p.handle == h), None)
    async def serve(self):
        self.server = await asyncio.start_server(self.client, '127.0.0.1', self.port)
    async def client(self, r, w):
        self.w = w; self.busy = None; self.out = 0
        for p in self.peers: p.down()
        try:
            while True:
                t = (await r.readexactly(1))[0]
                if t == 1:
                    op, n = struct.unpack('<HB', await r.readexactly(3)); p = await r.readexactly(n)
                    if self.busy is not None: self.fault('Befehl %04x, während %04x offen ist' % (op, self.busy))
                    self.busy = op; self.count[op] = self.count.get(op, 0) + 1
                    self.later(random.uniform(0.0002, 0.003), self.command, op, p)
                elif t == 2:
                    h, n = struct.unpack('<HH', await r.readexactly(4)); d = await r.readexactly(n); self.acl(h, d)
                else: self.fault('H4-Typ %d' % t); return
        except (asyncio.IncompleteReadError, ConnectionError): pass
        if self.w is w: self.w = None
    # ---- Daten: der Funk braucht je Paket etwas Zeit und meldet es dann fertig ----
    def acl(self, h, d):
        p = self.by_handle(h & 0xfff); self.out += 1; self.maxout = max(self.maxout, self.out)
        if self.out > 8: self.fault('%d ACL-Pakete auf einmal' % self.out)
        if len(d) > 1021: self.fault('ACL-Paket mit %d Bytes' % len(d))
        if not p: self.out -= 1; return
        if h >> 12 & 3 not in (1, 2): self.fault('ACL-Kennzeichen')
        p.acl(h >> 12 & 3, d); self.air = max(self.air, self.loop.time()) + self.rate; self.loop.call_at(self.air, self.complete, h & 0xfff)
    def complete(self, h):
        if self.hold: self.later(0.05, self.complete, h); return
        if self.out > 0: self.out -= 1
        if self.by_handle(h): self.event(0x13, b'\x01' + le16(h) + le16(1))
    # ---- Verbindungen ----
    def linkup(self, p, incoming=False):
        p.handle = self.next; self.next += 1; p.enc = False; self.event(3, b'\0' + le16(p.handle) + p.addr + b'\x01\0'); p.initiator = incoming; self.later(0.01, p.linked)
    def linkdown(self, p, reason):
        if p.handle is None: return
        h = p.handle; p.down(); self.out = 0; self.event(5, b'\0' + le16(h) + bytes([reason]))
    def call(self, p):                              # ein Gerät ruft den Rechner
        if not self.pagescan & 2: self.log = 'taub'; return False
        self.calling = p; self.event(4, p.addr + p.cod.to_bytes(3, 'little') + b'\x01'); return True
    def rejected(self, p, why): p.log.append(('rejected', why))
    def secure(self, p, st=0): p.handle is not None and self.event(6, bytes([st]) + le16(p.handle))
    def authenticate(self, p): p.want = 'auth'; self.event(0x17, p.addr)
    log = ''; rtl = None
    def command(self, op, p):
        ok = b'\0'
        if op == 0x0c03:
            self.resets += 1; self.pagescan = 0; self.out = 0
            for q in self.peers: q.down()
            for t in ('lescan', 'inq'):
                if getattr(self, t): getattr(self, t).cancel(); setattr(self, t, None)
            self.done(op)
        elif op == 0x1001: self.done(op, ok + (self.rtl.version() if self.rtl else b'\x0a\0\0\x0a\x0f\0\0\0'))
        elif op >> 10 == 0x3f and self.rtl: self.rtl.command(self, op, p)
        elif op == 0x1002: self.done(op, ok + b'\xff' * 64)
        elif op == 0x1003: self.done(op, ok + bytes([0xff, 0xff, 0x8f, 0xfe, 0xdb, 0xff, 0x5b, 0x87]))
        elif op == 0x1005: self.done(op, ok + le16(1021) + b'\x40' + le16(8) + le16(8))
        elif op == 0x1009: self.done(op, ok + addr('02:00:00:00:00:01'))
        elif op == 0x2002: self.done(op, ok + (le16(0) + b'\0' if self.shared else le16(251) + b'\x08'))
        elif op == 0x2003: self.done(op, ok + b'\x01' + bytes(7))
        elif op == 0x2018: self.done(op, ok + bytes(random.randrange(256) for _ in range(8)))
        elif op == 0x200f: self.done(op, ok + b'\x10')
        elif op == 0x201c: self.done(op, ok + b'\xff' * 8)
        elif op == 0x0c01: self.evmask = p; self.done(op)
        elif op == 0x200c:
            on = p[0]
            if self.lescan: self.lescan.cancel(); self.lescan = None
            self.done(op)
            if on: self.lescan = self.later(0.1, self.adverts)
        elif op == 0x200d: self.lepend = True; self.status(op)
        elif op == 0x200e:
            self.done(op)
            if self.lepend: self.lepend = False; self.event(0x3e, b'\x01\x02' + bytes(17))
        elif op == 0x0401:
            if p[:3] != b'\x33\x8b\x9e' or not 1 <= p[3] <= 0x30: self.fault('Inquiry')
            self.status(op); self.inq = self.loop.create_task(self.inquiry(p[3]))
        elif op == 0x0402:
            if self.inq: self.inq.cancel(); self.inq = None
            self.done(op)
        elif op == 0x0419:
            q = self.peer(p[:6]); self.status(op); self.names += 1
            self.later(0.05, self.event, 7, (b'\0' + p[:6] + q.name.encode().ljust(248, b'\0')) if q in self.peers and q.reach else b'\x04' + p[:6] + bytes(248))
        elif op == 0x041a: self.done(op, ok + p[:6])
        elif op == 0x0405:
            q = self.peer(p[:6]); q = q if q in self.peers else None; self.status(op)
            if p[12] != 1 or not p[6] | p[7] << 8 & 0xcc18: self.fault('Create Connection')
            if q: q.paged += 1
            if q and q.reach: self.later(0.05, self.linkup, q)
            else: self.later(0.3, self.event, 3, b'\x04\0\0' + p[:6] + b'\x01\0')
        elif op == 0x0408: self.done(op, ok + p[:6]); self.event(3, b'\x02\0\0' + p[:6] + b'\x01\0')
        elif op == 0x0409: self.status(op); q = self.peer(p[:6]); q in self.peers and self.later(0.02, self.linkup, q, True)
        elif op == 0x040a: self.status(op); self.rejected(self.peer(p[:6]), p[6]); self.event(3, bytes([p[6], 0, 0]) + p[:6] + b'\x01\0')
        elif op == 0x0406:
            q = self.by_handle(struct.unpack('<H', p[:2])[0]); self.status(op)
            if q: self.later(0.01, self.linkdown, q, 0x16)
        elif op == 0x0411:
            q = self.by_handle(struct.unpack('<H', p[:2])[0]); self.status(op, 0 if q else 2)
            if q: self.later(0.005, self.authenticate, q)
        elif op == 0x040b:
            q = self.peer(p[:6]); self.done(op, ok + p[:6])
            if q.want == 'encrypt': q.want = None; q.keyok = q.key == p[6:22]; self.later(0.005, self.encrypt, q) if q.keyok else self.later(0.005, self.linkdown, q, 5)
            else: self.later(0.005, self.secure, q, 0 if q.key == p[6:22] else (6 if q.key is None else 5))
        elif op == 0x040c:
            q = self.peer(p[:6]); self.done(op, ok + p[:6]); self.later(0.005, self.event, 0x31, q.addr)
        elif op == 0x042b:
            q = self.peer(p[:6]); self.done(op, ok + p[:6]); q.auth = p[8]
            if p[6] != 1 or p[7] != 0 or p[8] not in (4, 5): self.fault('IO Capability ' + p[6:].hex())
            self.event(0x32, q.addr + bytes([q.iocap, 0, 4])); q.code = random.randrange(1000000)
            self.later(0.01, self.event, 0x33, q.addr + struct.pack('<I', q.code))
        elif op == 0x0434: q = self.peer(p[:6]); self.done(op, ok + p[:6]); q.log.append(('nopair', p[6])); self.later(0.005, self.linkdown, q, 5) if q.want != 'auth' else self.secure(q, 0x18)
        elif op == 0x042c:
            q = self.peer(p[:6]); self.done(op, ok + p[:6]); q.key = bytes(random.randrange(256) for _ in range(16))
            self.event(0x36, b'\0' + q.addr); self.event(0x18, q.addr + q.key + b'\x04'); self.secure(q)
        elif op == 0x042d: q = self.peer(p[:6]); self.done(op, ok + p[:6]); self.event(0x36, b'\x05' + q.addr); self.secure(q, 5)
        elif op == 0x0413:
            q = self.by_handle(struct.unpack('<H', p[:2])[0]); self.status(op); self.later(0.01, self.encrypt, q)
        elif op == 0x1408: q = self.by_handle(struct.unpack('<H', p[:2])[0]); self.done(op, ok + p[:2] + bytes([q.keysize if q else 0]))
        elif op == 0x0c1a: self.pagescan = p[0]; self.done(op)
        elif op in (0x080d, 0x0c37): self.done(op, ok + p[:2])
        elif op in (0x0c13, 0x0c24, 0x0c56, 0x0c45, 0x0c6d, 0x0c7a, 0x0c18, 0x080f, 0x0c63, 0x0c05, 0x2001, 0x2005, 0x200b, 0x2010, 0x2011, 0x2012, 0x2029, 0x202d, 0x202e, 0x2022, 0x2024, 0x2027, 0x2028, 0x204e, 0x2006, 0x2008, 0x2009, 0x200a):
            if op == 0x0c13: self.hostname = p.split(b'\0')[0].decode()
            self.done(op)
        else: self.unknown.add('%04x' % op); self.done(op, b'\x01')
    def encrypt(self, q):
        if q.handle is None: return
        q.enc = True; self.event(8, b'\0' + le16(q.handle) + b'\x01')
        if q.initiator: self.later(0.02, q.secured) if hasattr(q, 'secured') else None
    def adverts(self):
        if not self.w: return
        ad = b'\x02\x01\x06\x03\x03\x12\x18\x03\x19\xc1\x03'; nm = b'\x0eSim Keyboard X'; a = addr('c2:11:22:33:44:55'); far = lambda: bytes([random.randrange(170, 220)])
        if self.keyboard:
            self.event(0x3e, b'\x02\x01\x00\x01' + a + bytes([len(ad)]) + ad + far()); self.event(0x3e, b'\x02\x01\x04\x01' + a + bytes([len(nm)]) + nm + far())
        self.event(0x3e, b'\x02\x01\x03\x01' + addr('55:00:11:22:33:44') + b'\x07\x06\xff\x4c\x00\x10\x01\x02\xb0')
        self.lescan = self.later(0.12, self.adverts)
    async def inquiry(self, n):
        end = self.loop.time() + n * 1.28 * self.speed
        while self.loop.time() < end:
            for q in self.peers:
                if not (q.reach and q.visible) or q.handle is not None: continue
                eir = (bytes([len(q.name.encode()) + 1, 9]) + q.name.encode() if q.eirname else b'') + (b'\x03\x03\x0b\x11' if isinstance(q, Headphones) else b'')
                self.event(0x2f, b'\x01' + q.addr + b'\x01\0' + q.cod.to_bytes(3, 'little') + b'\x34\x12' + bytes([random.randrange(170, 220)]) + eir.ljust(240, b'\0'))
            await asyncio.sleep(0.3)
        self.inq = None; self.event(1, b'\0')
    speed = 0.2
