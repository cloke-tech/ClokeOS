#!/usr/bin/env python3
"""mkdvd.py <Ausgabeordner> - eine PAL-DVD zum Prüfen, ganz ohne dvdauthor (braucht ffmpeg, magick und für das Abbild mkisofs)

  Hauptmenü      bewegt, mit Ton, läuft im Kreis: Film, Kapitel, Winkel, Bilder
  Titel 1        20 s, 16:9, vier Kapitel, Ton Deutsch (tiefer Ton) und Englisch (hoher Ton), Untertitel in beiden Sprachen, danach ins Hauptmenü
  Kapitelmenü    Standbild, 16:9: vier Kapitel, Ton Deutsch oder Englisch, zurück in den Film, zum Hauptmenü
  Titel 2        zwei Winkel, je 6 s, Halbbilder (oben zuerst)
  Titel 3        zwei Standbilder: das erste 2 s, das zweite, bis jemand weiterschaltet

Aufbau der Dateien nach libdvdread (ifo_types.h, nav_types.h), Befehle nach libdvdnav (vm/decoder.c).
"""
import os, struct, subprocess, sys

OUT = sys.argv[1]
WORK = os.path.join(OUT, 'work')
DVD = os.path.join(OUT, 'disc', 'VIDEO_TS')
os.makedirs(WORK, exist_ok=True)
os.makedirs(DVD, exist_ok=True)
os.makedirs(os.path.join(OUT, 'disc', 'AUDIO_TS'), exist_ok=True)
W, H = 720, 576
FONT = '/System/Library/Fonts/Helvetica.ttc'
# Y, Cr, Cb: schwarz, weiß, gelb, blau, grün, grau
PALETTE = [(16, 128, 128), (235, 128, 128), (210, 146, 16), (41, 110, 240), (145, 34, 54), (125, 128, 128)] + [(16, 128, 128)] * 10


def run(*a):
    subprocess.run(a, check=True, stdin=subprocess.DEVNULL)


# ---- Bilder und Ströme ----

def png(name, back, texts, boxes=(), wide=False):
    """texts: (x, y, größe, farbe, text); ein 16:9-Bild ist auf der Disc schmaler, die Schrift also auch"""
    p = os.path.join(WORK, name + '.png')
    a = ['magick', '-size', '1024x576' if wide else '768x576', 'xc:' + back, '-font', FONT]
    k = (1024 if wide else 768) / W
    for x, y, w, h, c in boxes:
        a += ['-fill', c, '-draw', 'rectangle %d,%d %d,%d' % (x * k, y, (x + w) * k, y + h)]
    for x, y, s, c, t in texts:
        a += ['-fill', c, '-pointsize', str(s), '-annotate', '+%d+%d' % (x * k, y), t]
    run(*a, '-resize', '%dx%d!' % (W, H), p)
    return p


def mpg(name, seconds, pic, tones=(440,), wide=False, moving=True, fields=False):
    """ein Stück Film mit eingeblendetem Bild, dahinter bewegt sich etwas"""
    p = os.path.join(WORK, name + '.mpg')
    rate = 50 if fields else 25
    a = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y']
    if moving:
        a += ['-f', 'lavfi', '-i', 'testsrc2=s=%dx%d:r=%d' % (W, H, rate), '-loop', '1', '-framerate', str(rate), '-i', pic]
        chain = '[0:v][1:v]overlay' + (',interlace=scan=tff:lowpass=0' if fields else '') + '[v]'
    else:
        a += ['-loop', '1', '-framerate', '25', '-i', pic]
        chain = '[0:v]null[v]'
    first = 2 if moving else 1
    for t in tones:
        a += ['-f', 'lavfi', '-i', 'sine=f=%d:r=48000' % t]
    a += ['-filter_complex', chain, '-map', '[v]']
    for i in range(len(tones)):
        a += ['-map', '%d:a' % (first + i)]
    a += ['-t', str(seconds), '-target', 'pal-dvd', '-aspect', '16:9' if wide else '4:3', '-flags', '+cgop' + ('+ilme+ildct' if fields else ''), '-sc_threshold', '1000000000', p]
    run(*a)
    data = open(p, 'rb').read()
    return [bytearray(data[i:i + 2048]) for i in range(0, len(data) // 2048 * 2048, 2048)]


def ptsOf(b, o):
    return (b[o] >> 1 & 7) << 30 | b[o + 1] << 22 | (b[o + 2] >> 1) << 15 | b[o + 3] << 7 | b[o + 4] >> 1


def isNav(p):
    return p[0x26:0x2a] == b'\0\0\1\xbf'


def videoTime(p):
    o = 14
    while o + 9 < 2048 and p[o:o + 3] == b'\0\0\1':
        if p[o + 3] == 0xe0 and p[o + 7] & 0x80:
            return ptsOf(p, o + 9)
        o += 6 + (p[o + 4] << 8 | p[o + 5])
    return None


# ---- Unterbilder ----

def lines(px, w, h):
    """Lauflängen: px[y][x] ist 0…3; erst die geraden, dann die ungeraden Zeilen"""
    out, starts = bytearray(), []
    for field in (0, 1):
        starts.append(len(out))
        for y in range(field, h, 2):
            row, n, half = px[y], 0, []
            while n < w:
                c, e = row[n], n
                while e < w and row[e] == c:
                    e += 1
                run_, n = e - n, e
                while run_:
                    if n == w and run_ >= 64:
                        half += [0, 0, 0, c]
                        break
                    k = min(run_, 255)
                    v = k << 2 | c
                    half += [v] if k < 4 else [v >> 4, v & 15] if k < 16 else [0, v >> 4, v & 15] if k < 64 else [0, v >> 8, v >> 4 & 15, v & 15]
                    run_ -= k
            if len(half) & 1:
                half.append(0)
            out += bytes(half[i] << 4 | half[i + 1] for i in range(0, len(half), 2))
    return out, starts


def spu(px, x, y, colors, alphas, forced, start, end=None):
    """colors, alphas: für die Werte 0…3; start und end in Sekunden ab dem Zeitstempel"""
    h, w = len(px), len(px[0])
    data, st = lines(px, w, h)
    nib = lambda v: bytes([v[3] << 4 | v[2], v[1] << 4 | v[0]])
    area = (x << 12 | x + w - 1).to_bytes(3, 'big') + (y << 12 | y + h - 1).to_bytes(3, 'big')
    ctrl = 4 + len(data)
    one = b'\x03' + nib(colors) + b'\x04' + nib(alphas) + b'\x05' + area + b'\x06' + struct.pack('>HH', 4 + st[0], 4 + st[1]) + (b'\0' if forced else b'\1') + b'\xff'
    second = ctrl + 4 + len(one)
    seq = struct.pack('>HH', int(start * 90000 / 1024), second if end else ctrl) + one
    if end:
        seq += struct.pack('>HH', int(end * 90000 / 1024), second) + b'\2\xff'
    s = data + seq
    if len(s) & 1:
        s += b'\xff'
    return struct.pack('>HH', len(s) + 4, ctrl) + s


def packs(unit, stream, pts, head):
    """das Unterbild in Pakete zu 2048 Bytes; head: der Kopf des Pakets davor, damit die Systemzeit stimmt"""
    out, first = [], True
    while unit:
        opt = b'\x81\x80\x05' + bytes([0x21 | pts >> 29 & 14, pts >> 22 & 255, pts >> 14 & 254 | 1, pts >> 7 & 255, pts << 1 & 254 | 1]) if first else b'\x81\0\0'
        room = 2048 - 14 - 6 - len(opt) - 1
        part, unit = unit[:room], unit[room:]
        pad = room - len(part)
        if 0 < pad < 7:                         # für ein Füllpaket zu wenig: mehr Kopf
            opt = opt[:2] + bytes([opt[2] + pad]) + opt[3:] + b'\xff' * pad
            pad = 0
        body = opt + bytes([0x20 + stream]) + part
        p = bytearray(head[:14]) + b'\0\0\1\xbd' + struct.pack('>H', len(body)) + body
        if pad:
            p += b'\0\0\1\xbe' + struct.pack('>H', pad - 6) + b'\xff' * (pad - 6)
        assert len(p) == 2048, len(p)
        out.append(p)
        first = False
    return out


def addSpu(cell, unit, stream, at):
    """nach dem Navigationspaket einsetzen, in dessen Abschnitt die Zeit at (Sekunden ab Anfang) fällt"""
    base = min(t for t in map(videoTime, cell) if t is not None)
    pos = 0
    for i, p in enumerate(cell):
        t = videoTime(p)
        if isNav(p):
            nav = i
        if t is not None and t <= base + at * 90000:
            pos = nav
    cell[pos + 1:pos + 1] = packs(unit, stream, int(base + at * 90000), cell[pos])


# ---- Befehle ----
B = bytes
jumpTitle = lambda n: B([0x30, 2, 0, 0, 0, n, 0, 0])
jumpVtsTitle = lambda n: B([0x30, 3, 0, 0, 0, n, 0, 0])
jumpChapter = lambda n, c: B([0x30, 5, 0, c, 0, n, 0, 0])
jumpMain = lambda m=2: B([0x30, 6, 0, 0, 0, 0x40 | m, 0, 0])
jumpRoot = lambda vts, m=3: B([0x30, 6, 0, 1, vts, 0x80 | m, 0, 0])
callMain = lambda cell=0, m=2: B([0x30, 8, 0, 0, cell, 0x40 | m, 0, 0])
linkPgc = lambda n: B([0x20, 4, 0, 0, 0, 0, 0, n])
link = lambda op, button=0: B([0x20, 1, 0, 0, 0, 0, button << 2, op])
RSM = link(16)
setAudio = lambda a, button: B([0x51, 1, 0, 0x80 | a, 0, 0, button << 2, 1])       # und die Zelle von vorn, derselbe Knopf bleibt gewählt


# ---- Menüknöpfe ----

def highlight(buttons, first, last, status, wide, forcedSelect=0):
    """buttons: (x, y, w, h, oben, unten, links, rechts, befehl); Farben: gewählt gelb, gedrückt grün"""
    sel, act = 0x2220 << 16 | 0xfff0, 0x4440 << 16 | 0xfff0
    g = struct.pack('>HIII', status, first, last, last) + B([1 << 4 | (1 if wide else 0), 0, 0, len(buttons), 0, 0, forcedSelect, 0])
    c = struct.pack('>6I', sel, act, 0, 0, 0, 0)
    t = b''
    for x, y, w, h, up, down, left, right, cmd in buttons:
        x1, y1 = x + w - 1, y + h - 1
        t += B([1 << 6 | x >> 4, (x & 15) << 4 | x1 >> 8, x1 & 255, y >> 4, (y & 15) << 4 | y1 >> 8, y1 & 255, up, down, left, right]) + cmd
    return (g + c + t).ljust(694, b'\0')


def frames(px, buttons, thick=4):
    """Rahmen um jeden Knopf (Wert 1), sonst durchsichtig (Wert 0)"""
    for x, y, w, h, *_ in buttons:
        for j in range(y, y + h):
            for i in range(x, x + w):
                if j < y + thick or j >= y + h - thick or i < x + thick or i >= x + w - thick:
                    px[j][i] = 1
    return px


# ---- Zellen, Programmketten, Dateien ----
bcd = lambda n: n // 10 << 4 | n % 10


def clock(t):
    f = int(round(t * 25))
    return B([bcd(f // 90000), bcd(f // 1500 % 60), bcd(f // 25 % 60), 0x40 | bcd(f % 25)])


class Cell:
    def __init__(self, vob, idn, data, still=0, buttons=None, wide=False, block=0, cut=True, cmd=0):
        self.vob, self.idn, self.data, self.still, self.buttons, self.wide, self.block, self.cut, self.cmd = vob, idn, data, still, buttons, wide, block, cut, cmd
        navs = [i for i, p in enumerate(data) if isNav(p)]
        assert navs[0] == 0
        self.navs = navs
        self.times = []
        for i, a in enumerate(navs):
            e = navs[i + 1] if i + 1 < len(navs) else len(data)
            self.times.append(min(t for t in map(videoTime, data[a:e]) if t is not None))
        self.end = 0

    def seconds(self):
        return (self.end - self.times[0]) / 90000


def split(vob, data, ends, **kw):
    """ein Film in Zellen, jede beginnt mit einem Navigationspaket; ends: Sekunden, an denen die nächste anfängt"""
    whole = Cell(vob, 1, data)
    base, cuts = whole.times[0], [0]
    for e in ends:
        cuts.append(next(n for n, t in zip(whole.navs, whole.times) if t >= base + e * 90000 - 10))
    cells = [Cell(vob, i + 1, data[a:b], cut=not i, **kw) for i, (a, b) in enumerate(zip(cuts, cuts[1:] + [len(data)]))]
    return cells


def place(cells, durations):
    """Sektoren vergeben und die Navigationspakete ausfüllen; durations: Länge jedes VOBs in Sekunden. Winkel liegen verschränkt: von jedem
    zwei Abschnitte, dann wieder vom ersten. Gibt die Pakete in der Reihenfolge der Disc zurück"""
    order = []
    for i, c in enumerate(cells):
        c.units = [c.data[a:b] for a, b in zip(c.navs, c.navs[1:] + [len(c.data)])]
        c.lbn = [0] * len(c.units)
        if not c.block:
            order += [(c, n) for n in range(len(c.units))]
        elif c.block == 1:
            group = [x for x in cells if x.block]
            for g in group:
                g.units = [g.data[a:b] for a, b in zip(g.navs, g.navs[1:] + [len(g.data)])]
            order += [(g, n) for k in range(0, max(len(g.units) for g in group), 2) for g in group for n in (k, k + 1) if n < len(g.units)]
    at = 0
    for c, n in order:
        c.lbn[n:n + 1] = [at]
        at += len(c.units[n])
    for i, c in enumerate(cells):
        more = i + 1 < len(cells) and cells[i + 1].vob == c.vob
        c.end = cells[i + 1].times[0] if more else [x for x in cells if x.vob == c.vob][0].times[0] + int(durations[c.vob] * 90000)
        c.start, c.last = c.lbn[0], c.lbn[-1] + len(c.units[-1]) - 1
    for c in cells:
        angles = [x for x in cells if x.block] if c.block else []
        for i, unit in enumerate(c.units):
            lbn, size, final = c.lbn[i], len(unit), i + 1 == len(c.units)
            s, e = c.times[i], c.end if final else c.times[i + 1]
            elapsed = clock((s - c.times[0]) / 90000)
            far = lambda x, j: 0x7fffffff if j >= len(x.lbn) else abs(x.lbn[j] - lbn) | (0x80000000 if x.lbn[j] < lbn else 0)
            pair = i // 2 * 2 + 2                       # hier fängt der nächste Doppelabschnitt an: nur dort wird der Winkel gewechselt
            agl = b''.join(struct.pack('>I', far(x, pair)) for x in angles)
            close = c.lbn[min(pair, len(c.units)) - 1] + len(c.units[min(pair, len(c.units)) - 1]) - 1 - lbn
            hli = bytes(694)
            if c.buttons:
                hli = highlight(c.buttons, c.times[0], 0xffffffff if c.still == 255 else c.end, 1 if i == 0 else 2, c.wide)
            pci = struct.pack('>IHHIIII', lbn, 0, 0, 0, s, e, 0) + elapsed + bytes(32) + agl.ljust(36, b'\0') + hli + bytes(189)
            nxt = 0x3fffffff if final else 0x80000000 | c.lbn[i + 1] - lbn
            prv = 0x80000000 | lbn - c.lbn[i - 1] if i else 0x3fffffff
            sri = struct.pack('>I', nxt) + b'\x3f\xff\xff\xff' * 19 + struct.pack('>II', nxt, prv) + b'\x3f\xff\xff\xff' * 19 + struct.pack('>I', prv)
            dsi = struct.pack('>IIIIIIHBB', 0, lbn, size - 1, size - 1, size - 1, size - 1, c.vob, 0, c.idn) + elapsed
            dsi += struct.pack('>HIIHII', (0x5000 if i % 2 or final else 0x6000) if c.block else 0, close if c.block else 0, far(c, pair) if c.block else 0, 0, c.times[0], c.end)
            dsi += bytes(128) + bytes(54) + sri + bytes(144) + bytes(471)
            assert len(pci) == 979 and len(dsi) == 1017, (len(pci), len(dsi))
            unit[0][0x2d:0x2d + 979] = pci
            unit[0][0x407:0x407 + 1017] = dsi
    return [p for c, n in order for p in c.units[n]]


def pgc(cells, pre=(), post=(), cellCmds=(), programs=None, audio=1, subs=0, wide=False, nxt=0, prv=0, up=0, still=0):
    programs = programs or list(range(1, len(cells) + 1))
    total = sum(c.seconds() for c in cells if c.block in (0, 1))
    h = B([0, 0, len(programs) if cells else 0, len(cells)]) + clock(total) + bytes(4)
    h += b''.join(struct.pack('>H', 0x8000 | i << 8 if i < audio else 0) for i in range(8))
    h += b''.join(struct.pack('>I', 0x80000000 | i << 24 | i << 16 | i << 8 | i if i < subs else 0) for i in range(32))
    h += struct.pack('>HHH', nxt, prv, up) + B([0, still]) + b''.join(B([0, y, r, b]) for y, r, b in PALETTE)
    at = 0xec
    tables, offs = b'', []
    if pre or post or cellCmds:
        cmds = b''.join(pre) + b''.join(post) + b''.join(cellCmds)
        t = struct.pack('>HHHH', len(pre), len(post), len(cellCmds), 8 + len(cmds) - 1) + cmds
        offs.append(at)
        tables += t
        at += len(t)
    else:
        offs.append(0)
    if cells:
        t = B(programs) + bytes(len(programs) & 1)
        offs.append(at)
        tables += t
        at += len(t)
        t = b''
        for c in cells:
            block = {0: 0, 1: 0x50, 2: 0x90, 3: 0xd0}[c.block]
            t += B([block | (0x02 if c.cut else 0x08) | (0x04 if c.block else 0), 0, c.still, c.cmd]) + clock(c.seconds())
            t += struct.pack('>IIII', c.start, c.lbn[1] + len(c.units[1]) - 1 if c.block else 0, c.lbn[-1], c.last)
        offs.append(at)
        tables += t
        at += len(t)
        offs.append(at)
        tables += b''.join(struct.pack('>HBB', c.vob, 0, c.idn) for c in cells)
    else:
        offs += [0, 0, 0]
    return h + struct.pack('>HHHH', *offs) + tables


def chainTable(entries):
    """entries: (kennung, pgc)"""
    head, body, at = b'', b'', 8 + 8 * len(entries)
    for idn, p in entries:
        p += bytes(-len(p) % 4)
        head += struct.pack('>BBHI', idn, 0, 0, at + len(body))
        body += p
    return struct.pack('>HHI', len(entries), 0, at + len(body) - 1) + head + body


def menuTable(entries, exists):
    t = chainTable(entries)
    return struct.pack('>HHI', 1, 0, 16 + len(t) - 1) + b'en' + B([0, exists]) + struct.pack('>I', 16) + t


def cellTable(cells):
    t = b''.join(struct.pack('>HBBII', c.vob, c.idn, 0, a, z) for c in cells
                 for a, z in ([(l, l + len(u) - 1) for l, u in zip(c.lbn, c.units)] if c.block else [(c.start, c.last)]))
    return struct.pack('>HHI', len({c.vob for c in cells}), 0, 8 + len(t) - 1) + t


def unitTable(cells):
    s = sorted(l for c in cells for l in c.lbn)
    return struct.pack('>I', 4 + 4 * len(s) - 1) + b''.join(struct.pack('>I', x) for x in s)


def timeTable(chains, unit=2):
    """für jede Programmkette: der Sektor des Abschnitts zu jeder vollen Zeiteinheit"""
    maps = []
    for cells in chains:
        points, t = [], 0
        for c in cells:
            if c.block in (0, 1):
                points += [(t + (x - c.times[0]) / 90000, l) for x, l in zip(c.times, c.lbn)]
                t += c.seconds()
        e = [max((p for p in points if p[0] <= k * unit + .001), default=points[0])[1] for k in range(1, int(t / unit) + 1)]
        maps.append(struct.pack('>BBH', unit, 0, len(e)) + b''.join(struct.pack('>I', x) for x in e))
    at, off = 8 + 4 * len(maps), b''
    for m in maps:
        off += struct.pack('>I', at)
        at += len(m)
    return struct.pack('>HHI', len(maps), 0, at - 1) + off + b''.join(maps)


videoAttr = lambda wide: B([1 << 6 | 1 << 4 | (3 << 2 | 1 if wide else 0), 0])
audioAttr = lambda lang: B([0 << 5 | (1 << 2 if lang else 0), 1]) + (lang.encode() if lang else b'\0\0') + B([0, 1 if lang else 0, 0, 0])
subAttr = lambda lang: B([1 if lang else 0, 0]) + (lang.encode() if lang else b'\0\0') + B([0, 1 if lang else 0])


def attributes(wide, langs, subs, room):
    a = videoAttr(wide) + struct.pack('>H', len(langs)) + b''.join(map(audioAttr, langs)).ljust(64, b'\0') + bytes(16)
    return (a + struct.pack('>H', len(subs)) + b''.join(map(subAttr, subs))).ljust(room, b'\0')


def write(name, kind, tables, fields, menu, title, attrs, extra):
    """tables: {Stelle im Kopf: Tabelle}; jede beginnt auf einem Sektor. Gibt die Zahl der Sektoren von IFO und VOBs zurück"""
    head = bytearray(2048)
    head[:12] = kind
    body, at = b'', 1
    for off, t in tables:
        struct.pack_into('>I', head, off, at)
        t += bytes(-len(t) % 2048)
        body += t
        at += len(t) // 2048
    m, t = len(menu), len(title)
    struct.pack_into('>I', head, 0x0c, 2 * at + m + t - 1)
    struct.pack_into('>I', head, 0x1c, at - 1)
    struct.pack_into('>H', head, 0x20, 0x11)
    for off, fmt, v in fields:
        struct.pack_into(fmt, head, off, v)
    if m:
        struct.pack_into('>I', head, 0xc0, at)
    if t:
        struct.pack_into('>I', head, 0xc4, at + m)
    head[0x100:0x100 + len(attrs)] = attrs
    head[extra[0]:extra[0] + len(extra[1])] = extra[1]
    data = bytes(head) + body
    base = os.path.join(DVD, name)
    for end in ('.IFO', '.BUP') if name == 'VIDEO_TS' else ('_0.IFO', '_0.BUP'):
        open(base + end, 'wb').write(data)
    if m:
        open(base + ('.VOB' if name == 'VIDEO_TS' else '_0.VOB'), 'wb').write(b''.join(map(bytes, menu)))
    if t:
        open(base + '_1.VOB', 'wb').write(b''.join(map(bytes, title)))
    return 2 * at + m + t


empty = lambda: [bytearray(W) for _ in range(H)]

# ---- Hauptmenü ----
names = ['Film', 'Kapitel', 'Winkel', 'Bilder']
cmds = [jumpTitle(1), jumpRoot(1), jumpTitle(2), jumpTitle(3)]
main = [(180, 170 + 90 * i, 360, 64, (i - 1) % 4 + 1, (i + 1) % 4 + 1, i + 1, i + 1, cmds[i]) for i in range(4)]
pic = png('haupt', '#00000090', [(190, 110, 56, 'white', 'Hauptmenü')] + [(210, 215 + 90 * i, 42, 'white', n) for i, n in enumerate(names)], [(x, y, w, h, '#203080') for x, y, w, h, *_ in main])
menu = mpg('haupt', 6, pic, (330,))
addSpu(menu, spu(frames(empty(), main), 0, 0, (0, 5, 0, 0), (0, 15, 0, 0), True, 0), 0, 0)
mainCells = [Cell(1, 1, menu, buttons=main)]
mainPacks = place(mainCells, {1: 6})

# ---- Kapitelmenü ----
names = ['1', '2', '3', '4', 'Deutsch', 'Englisch', 'Zurück in den Film', 'Hauptmenü']
cmds = [jumpChapter(1, i + 1) for i in range(4)] + [setAudio(0, 5), setAudio(1, 6), RSM, jumpMain()]
spots = [(90 + 140 * i, 180, 110, 70) for i in range(4)] + [(90, 300, 240, 64), (370, 300, 240, 64), (90, 420, 330, 64), (440, 420, 230, 64)]
moves = [(7, 5, 4, 2), (7, 5, 1, 3), (8, 6, 2, 4), (8, 6, 3, 1), (1, 7, 6, 6), (3, 8, 5, 5), (5, 1, 8, 8), (6, 3, 7, 7)]
root = [s + m + (c,) for s, m, c in zip(spots, moves, cmds)]
pic = png('kapitel', '#401830', [(90, 110, 56, 'white', 'Kapitel und Sprache')] + [(s[0] + 20, s[1] + 46, 34, 'white', n) for s, n in zip(spots, names)], [s + ('#803060',) for s in spots], wide=True)
still = mpg('kapitel', .48, pic, (), wide=True, moving=False)
addSpu(still, spu(frames(empty(), root), 0, 0, (0, 5, 0, 0), (0, 15, 0, 0), True, 0), 0, 0)
rootCells = [Cell(1, 1, still, still=255, buttons=root, wide=True)]
rootPacks = place(rootCells, {1: .48})

# ---- Titel ----
over = lambda name, text, color, wide=True: png(name, 'none', [(60, 120, 60, color, text)], [(40, 50, 420, 100, '#000000c0')], wide)
film = mpg('film', 20, over('film', 'Titel 1', 'white'), (220, 880), wide=True)
for stream, word in enumerate(('Untertitel deutsch', 'Subtitle English')):
    for n in range(4):
        p = os.path.join(WORK, 'u%d%d.png' % (stream, n))
        run('magick', '-size', '460x44', 'xc:black', '-font', FONT, '-pointsize', '34', '-fill', 'white', '-gravity', 'center', '-annotate', '0', '%s %d' % (word, n + 1), '-depth', '8', 'gray:' + p + '.raw')
        raw = open(p + '.raw', 'rb').read()
        px = [bytearray(1 if v > 150 else 2 if v > 60 else 0 for v in raw[y * 460:(y + 1) * 460]) for y in range(44)]
        addSpu(film, spu(px, 130, 490, (0, 1, 5, 0), (6, 15, 15, 0), False, 0, 2.5), stream, 1 + 5 * n)
one = split(1, film, (5, 10, 15))
two = [Cell(2 + i, 1, mpg('winkel%d' % (i + 1), 6, over('winkel%d' % (i + 1), 'Winkel %d' % (i + 1), c), (300 + 200 * i,), wide=True, fields=True), block=(1, 3)[i]) for i, c in enumerate(('yellow', 'cyan'))]
three = [Cell(4 + i, 1, mpg('bild%d' % (i + 1), .48, png('bild%d' % (i + 1), ('#205030', '#503020')[i], [(200, 300, 90, 'white', 'Bild %d' % (i + 1))], wide=True), (), wide=True, moving=False), still=(2, 255)[i]) for i in range(2)]
cells = one + two + three
filmPacks = place(cells, {1: 20, 2: 6, 3: 6, 4: .48, 5: .48})

chains = [pgc(one, post=[callMain()], audio=2, subs=2, wide=True), pgc(two, post=[callMain()], programs=[1], wide=True), pgc(three, post=[callMain()], audio=0, wide=True)]
ptt = [(1, n + 1) for n in range(4)], [(2, 1)], [(3, 1), (3, 2)]
off, at = b'', 8 + 4 * len(ptt)
for t in ptt:
    off += struct.pack('>I', at)
    at += 4 * len(t)
search = struct.pack('>HHI', len(ptt), 0, at - 1) + off + b''.join(struct.pack('>HH', *x) for t in ptt for x in t)
menuAttr = attributes(True, [], [''], 0x100)
filmAttr = attributes(True, ['de', 'en'], ['de', 'en'], 0x100)
size = write('VTS_01', b'DVDVIDEO-VTS', [
    (0xc8, search), (0xcc, chainTable([(0x81 + i, p) for i, p in enumerate(chains)])),
    (0xd0, menuTable([(0x83, pgc(rootCells, audio=0, subs=1, wide=True))], 0x80)), (0xd4, timeTable([one, two, three])),
    (0xd8, cellTable(rootCells)), (0xdc, unitTable(rootCells)), (0xe0, cellTable(cells)), (0xe4, unitTable(cells))],
    [(0x80, '>I', 0x3d7)], rootPacks, filmPacks, menuAttr + filmAttr, (0x3e0, b''))

first = pgc([], pre=[jumpMain()])
titles = [(0x3c, 1, 4, 1), (0x3c, 2, 1, 2), (0x3c, 1, 2, 3)]
mainMenu = menuTable([(0x82, pgc(mainCells, post=[linkPgc(1)], subs=1))], 0)
atr = struct.pack('>II', 0x307, 0) + (menuAttr + filmAttr).ljust(0x300, b'\0')
atrt = struct.pack('>HHI', 1, 0, 12 + len(atr) - 1) + struct.pack('>I', 12) + atr
# der Titelsatz beginnt hinter allen Dateien von VIDEO_TS: einmal mit falschem Anfang schreiben, um die Größe zu kennen
for start in (0, None):
    begin = 0 if start == 0 else vmg
    srpt = struct.pack('>HHI', len(titles), 0, 8 + 12 * len(titles) - 1) + b''.join(struct.pack('>BBHHBBI', t, a, c, 0, 1, n, begin) for t, a, c, n in titles)
    vmg = write('VIDEO_TS', b'DVDVIDEO-VMG', [(0xc4, srpt), (0xc8, mainMenu), (0xd0, atrt), (0xd8, cellTable(mainCells)), (0xdc, unitTable(mainCells))],
                [(0x26, '>H', 1), (0x28, '>H', 1), (0x2a, '>B', 1), (0x3e, '>H', 1), (0x80, '>I', 0x400 + len(first) - 1), (0x84, '>I', 0x400)],
                mainPacks, [], attributes(False, [''], [''], 0x100), (0x400, first))
if len(sys.argv) > 2:
    run('mkisofs', '-quiet', '-dvd-video', '-V', 'KLEINE_TESTDISC', '-o', sys.argv[2], os.path.join(OUT, 'disc'))
print('fertig')
