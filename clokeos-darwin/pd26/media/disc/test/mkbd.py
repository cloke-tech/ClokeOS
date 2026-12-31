#!/usr/bin/env python3
"""mkbd.py <Ausgabeordner> [uhd] - eine Blu-ray mit HDMV-Menüs zum Prüfen (braucht ffmpeg, magick und für das Abbild mkisofs)

  Vorspann     2 s, danach das Hauptmenü
  Hauptmenü    bewegt, mit Ton, läuft im Kreis; der gewählte Knopf pulsiert. Seite 0: Film, Kapitel, Sprache, Winkel, Bilder;
               Seite 1 (blendet ein): fünf Kapitel und zurück; Seite 2: Ton Deutsch oder Englisch, Untertitel an oder aus, zurück
  Titel 1      30 s aus drei Clips, deren Zeitstempel nichts miteinander zu tun haben; fünf Kapitel (0, 5, 10, 18, 25 s), vier Tonspuren
               (AC-3 de 220 Hz, PCM en 880 Hz, TrueHD en 660 Hz, DTS fr 440 Hz), Untertitel de und en, dazu ein Popup-Menü über dem Film
  Titel 2      3 s, dann 6 s mit zwei Winkeln, dann noch einmal 3 s
  Titel 3      zwei Standbilder: das erste 2 s, das zweite, bis jemand "Weiter" drückt
  Titel 4      6 s MPEG-2 in Halbbildern

Mit "uhd" ist der Film HEVC in 4K mit HDR10 und der Index der einer 4K-Disc.
Aufbau der Dateien so, wie libbluray sie liest (bdnav/*_parse.c, decoders/{ig,pg}_decode.c, hdmv/mobj_parse.c).
"""
import os, struct, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

OUT = sys.argv[1]
UHD = len(sys.argv) > 2 and sys.argv[2] == 'uhd'
WORK, BD = os.path.join(OUT, 'work'), os.path.join(OUT, 'disc', 'BDMV')
for d in ('STREAM', 'PLAYLIST', 'CLIPINF', 'AUXDATA', 'META/DL', 'BDJO', 'JAR', 'BACKUP/PLAYLIST', 'BACKUP/CLIPINF'):
    os.makedirs(os.path.join(BD, d), exist_ok=True)
os.makedirs(WORK, exist_ok=True)
os.makedirs(os.path.join(OUT, 'disc', 'CERTIFICATE'), exist_ok=True)
W, H = 1920, 1080
FONT = '/System/Library/Fonts/Helvetica.ttc'
VIDEO, AUDIO, PG, IG = 0x1011, 0x1100, 0x1200, 0x1400
be16, be32 = (lambda v: struct.pack('>H', v)), (lambda v: struct.pack('>I', v))
be24 = lambda v: be32(v)[1:]


def run(*a, **k):
    return subprocess.run(a, check=True, stdin=subprocess.DEVNULL, **k).stdout


# ---- Clips ----

def clip(name, seconds, label, color, tones, start=600, moving=True, interlaced=False, hdr=False):
    """tones: (Codec, Frequenz); start: Zeitstempel des ersten Bildes in Sekunden"""
    pic, out = os.path.join(WORK, name + '.png'), os.path.join(WORK, name + ('-4k' if hdr else '') + '.m2ts')
    if os.path.exists(out):         # die Clips selbst ändern sich selten; zum Erneuern löschen
        return out
    w, h = (3840, 2160) if hdr else (W, H)
    run('magick', '-size', '1920x1080', 'xc:none', '-fill', color, '-draw', 'rectangle 60,60 1860,220', '-font', FONT, '-fill', 'white', '-pointsize', '90', '-annotate', '+100+170', label, pic)
    rate = '50' if interlaced else '24'
    a = ['ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', ('testsrc2=s=1920x1080:r=%s' if moving else 'color=c=0x203040:s=1920x1080:r=%s') % rate, '-loop', '1', '-framerate', rate, '-i', pic]
    for _, f in tones:
        a += ['-f', 'lavfi', '-i', 'sine=f=%d:r=48000' % f]
    chain = '[0:v][1:v]overlay,drawbox=x=0:y=1060:w=1920:h=20:color=black:t=fill'
    if interlaced:
        chain += ',interlace=scan=tff:lowpass=0'
    if hdr:         # so, wie es ein HDR-Film speichert: Weiß bei 203 cd/m²
        chain += ',scale=3840:2160:in_transfer=bt709:in_primaries=bt709:out_transfer=smpte2084:out_primaries=bt2020:out_color_matrix=bt2020nc:out_range=tv,format=yuv420p10le'
    else:
        chain += ',scale=out_color_matrix=bt709:out_range=tv,format=yuv420p'
    a += ['-filter_complex', chain + '[v]', '-map', '[v]']
    for i, (c, _) in enumerate(tones):
        a += ['-map', '%d:a' % (i + 2), '-c:a:%d' % i, c]
        a += {'ac3': ['-ac:a:%d' % i, '6', '-b:a:%d' % i, '640k'], 'pcm_bluray': ['-ac:a:%d' % i, '2', '-sample_fmt:a:%d' % i, 's32'], 'dca': ['-ac:a:%d' % i, '2', '-b:a:%d' % i, '768k'], 'truehd': ['-ac:a:%d' % i, '2']}[c]
    if interlaced:
        a += ['-c:v', 'mpeg2video', '-flags', '+ildct+ilme', '-b:v', '20M', '-maxrate', '30M', '-bufsize', '9M', '-g', '12', '-bf', '2']
    elif hdr:
        a += ['-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params', 'log-level=error:keyint=24:min-keyint=24:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400']
    else:
        a += ['-c:v', 'libx264', '-preset', 'veryfast', '-bluray-compat', '1', '-level', '4.1', '-b:v', '12M', '-maxrate', '30M', '-bufsize', '30M', '-g', '24', '-bf', '2', '-x264-params', 'open-gop=0:slices=4:aud=1:scenecut=0']
    a += ['-color_primaries', 'bt2020' if hdr else 'bt709', '-color_trc', 'smpte2084' if hdr else 'bt709', '-colorspace', 'bt2020nc' if hdr else 'bt709', '-strict', '-2', '-t', str(seconds),
          '-f', 'mpegts', '-mpegts_m2ts_mode', '1', '-muxdelay', '0', '-muxpreload', '0', '-output_ts_offset', str(start), out + '.neu']
    run(*a)
    os.rename(out + '.neu', out)
    return out


def stamp(b):
    return (b[0] & 0x0e) << 29 | (b[1] << 8 | b[2]) >> 1 << 15 | (b[3] << 8 | b[4]) >> 1


def pes(pts, data):
    def ts(prefix, v):
        return bytes([prefix << 4 | (v >> 30 & 7) << 1 | 1, v >> 22 & 255, (v >> 15 & 127) << 1 | 1, v >> 7 & 255, (v & 127) << 1 | 1])
    return b'\0\0\1\xbd' + be16(len(data) + 8) + b'\x81\x80\x05' + ts(2, pts) + data


def packets(pid, data, counter, arrival):
    out = []
    for i in range(0, len(data), 184):
        part = data[i:i + 184]
        head = bytes([0x47, (0x40 if i == 0 else 0) | pid >> 8, pid & 255])
        if len(part) < 184:
            pad = 183 - len(part)
            part = bytes([0x30 | counter[pid] & 15, pad]) + (b'\0' + b'\xff' * (pad - 1) if pad else b'') + part
        else:
            part = bytes([0x10 | counter[pid] & 15]) + part
        counter[pid] += 1
        out.append(arrival + head + part)
    return out


def finish(number, source, extra, streams, hdr=False):
    """extra: (Zeit im Clip, Vorlauf, PID, Segmente) hineinmischen, dann die Suchtabelle dazu schreiben; gibt (Anfang, Ende) in 45 kHz zurück"""
    raw = open(source, 'rb').read()
    pk = [raw[i:i + 192] for i in range(0, len(raw) - 191, 192)]
    times = []                      # (Paket, PTS) jedes Bildes
    for i, p in enumerate(pk):
        pid = (p[5] & 31) << 8 | p[6]
        if pid == VIDEO and p[5] & 0x40:
            at = 8 + (1 + p[8] if p[7] & 0x20 else 0)
            times.append((i, stamp(p[at + 9:]), bool(p[7] & 0x20 and p[8] and p[9] & 0x40)))
    first, last = min(t for _, t, _ in times), max(t for _, t, _ in times)
    frame = sorted(t for _, t, _ in times)
    frame = frame[1] - frame[0] if len(frame) > 1 else 3750
    counter, more = {PG: 0, PG + 1: 0, IG: 0}, []
    for at, lead, pid, segments in extra:
        pts = first + int(at * 90000)
        place = next((i for i, t, _ in reversed(times) if t <= max(first, pts - int(lead * 90000))), 0)
        new = []
        for s in segments:
            new += packets(pid, pes(pts, s), counter, pk[place][:4])
        more.append((place + 1, new))
    for place, new in sorted(more, key=lambda m: -m[0]):
        pk[place:place] = new
    while len(pk) % 32:
        pk.append(pk[-1][:4] + b'\x47\x1f\xff\x10' + b'\xff' * 184)
    open(os.path.join(BD, 'STREAM', number + '.m2ts'), 'wb').write(b''.join(pk))

    entries = []                    # jedes Bild, bei dem man einsteigen kann
    for i, p in enumerate(pk):
        if (p[5] & 31) << 8 | p[6] == VIDEO and p[5] & 0x40 and p[7] & 0x20 and p[8] and p[9] & 0x40:
            entries.append((stamp(p[8 + 1 + p[8] + 9:]) >> 1, i))
    coarse, fine = b'', b''
    before = None
    for n, (t, spn) in enumerate(entries):
        if before != (t >> 19, spn >> 17):
            before = (t >> 19, spn >> 17)
            coarse += be32(n << 14 | t >> 18 & 0x3fff) + be32(spn)
        fine += be32(1 << 28 | (t >> 8 & 0x7ff) << 17 | spn & 0x1ffff)
    table = be32(4 + len(coarse)) + coarse + fine
    cpi = be16(1) + b'\0\1' + be16(VIDEO) + ((1 << 34 | len(coarse) // 8 << 18 | len(fine) // 4).to_bytes(6, 'big')) + be32(14) + table
    a, b = first >> 1, (last + frame) >> 1

    def attributes(s):
        pid, kind, fmt, rate, lang = s
        if kind in (0x01, 0x02, 0x1b, 0x24):
            v = bytes([kind, fmt << 4 | rate, 3 << 4]) + (bytes([1 << 4 | 2, 0]) if kind == 0x24 else b'\0\0')
        elif kind in (0x90, 0x91):
            v = bytes([kind]) + lang.encode() + b'\0'
        else:
            v = bytes([kind, fmt << 4 | rate]) + lang.encode()
        return be16(pid) + b'\x15' + v.ljust(21, b'\0')
    info = b'\0\0\1\1' + be32(0) + be32(6000000) + be32(len(pk)) + bytes(128) + be16(30) + b'\x80HDMV' + bytes(25)
    sequence = b'\0\1' + be32(0) + b'\1\0' + be16(0x1001) + be32(0) + be32(a) + be32(b)
    program = b'\0\1' + be32(0) + be16(0x100) + bytes([len(streams), 0]) + b''.join(attributes(s) for s in streams)
    parts, at, where = b'', 40, []
    for x in (info, sequence, program, cpi, b''):
        if len(where):
            where[-1:] = [where[-1]]
        where.append(at)
        x = be32(len(x)) + x
        parts += x
        at += len(x)
    data = (b'HDMV0300' if UHD else b'HDMV0200') + b''.join(be32(w) for w in where[1:]) + be32(0) + bytes(12) + parts
    for d in ('', 'BACKUP/'):
        open(os.path.join(BD, d + 'CLIPINF', number + '.clpi'), 'wb').write(data)
    return a, b


# ---- Grafik: Untertitel und Menüs ----

STEPS = 6


def rle(w, h, px):
    out = bytearray()
    for y in range(h):
        line, i = px[y * w:(y + 1) * w], 0
        while i < w:
            j = i
            while j < w and line[j] == line[i]:
                j += 1
            n, c = j - i, line[i]
            if c == 0:
                out += bytes([0, n]) if n < 64 else bytes([0, 0x40 | n >> 8, n & 255])
            elif n < 3:
                out += bytes([c]) * n
            else:
                out += bytes([0, 0x80 | n, c]) if n < 64 else bytes([0, 0xc0 | n >> 8, n & 255, c])
            i = j
        out += b'\0\0'
    return bytes(out)


def segment(kind, data):
    return bytes([kind]) + be16(len(data)) + data


def picture(number, w, h, px):
    data = be16(w) + be16(h) + rle(w, h, px)
    data = be24(len(data)) + data
    out = []
    for i in range(0, len(data), 65000):
        out.append(segment(0x15, be16(number) + b'\0' + bytes([(0x80 if i == 0 else 0) | (0x40 if i + 65000 >= len(data) else 0)]) + data[i:i + 65000]))
    return out


def written(text, w, h, size, base, round_=0):
    """weiße Schrift auf einem Knopf: jeder Punkt ist base + Helligkeitsstufe"""
    shape = ['-draw', 'roundrectangle 0,0 %d,%d %d,%d' % (w - 1, h - 1, round_, round_)]
    mask = run('magick', '-size', '%dx%d' % (w, h), 'xc:black', '-fill', 'white', *shape, '-depth', '8', 'gray:-', capture_output=True) if round_ else b'\xff' * (w * h)
    ink = run('magick', '-size', '%dx%d' % (w, h), 'xc:black', '-font', FONT, '-pointsize', str(size), '-fill', 'white', '-gravity', 'center', '-annotate', '0', text, '-depth', '8', 'gray:-', capture_output=True)
    return [base + min(STEPS - 1, a * STEPS // 256) if m > 127 else 0 for a, m in zip(ink, mask)]


def pq(v):
    y = (v * 203 / 10000) ** .1593017578125
    return ((.8359375 + 18.8515625 * y) / (1 + 18.6875 * y)) ** 78.84375


def entry(rgb, alpha, hdr):
    """wie der Film darunter gemessen: BT.709, über einem HDR-Film BT.2020 mit PQ"""
    r, g, b = [c / 255 for c in rgb]
    kr, kb = .2126, .0722
    if hdr:
        r, g, b = [c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4 for c in (r, g, b)]
        r, g, b = .6274 * r + .3293 * g + .0433 * b, .0691 * r + .9195 * g + .0114 * b, .0164 * r + .0880 * g + .8956 * b
        r, g, b = pq(r), pq(g), pq(b)
        kr, kb = .2627, .0593
    y = kr * r + (1 - kr - kb) * g + kb * b
    return bytes([round(16 + 219 * y), round(128 + 112 * (r - y) / (1 - kr)), round(128 + 112 * (b - y) / (1 - kb)), alpha])


def palette(number, styles, hdr):
    """styles: Index → (Füllung, Deckkraft); darüber je STEPS Stufen bis Weiß"""
    out = bytes([number, 0])
    for base, (fill, alpha) in styles.items():
        for i in range(STEPS):
            k = i / (STEPS - 1)
            out += bytes([base + i]) + entry([c + (255 - c) * k for c in fill], round(alpha + (255 - alpha) * k), hdr)
    return segment(0x14, out)


VIDEO_HEAD = be16(W) + be16(H) + b'\x20'


def subtitle(text, n):
    """zwei Sätze Segmente: zeigen und wieder weg"""
    w, h = 1100, 90
    window = segment(0x17, b'\1\0' + be16((W - w) // 2) + be16(930) + be16(w) + be16(h))
    show = [segment(0x16, VIDEO_HEAD + be16(n * 2) + b'\x80\0\0\1' + be16(0) + b'\0\0' + be16((W - w) // 2) + be16(930)), window, palette(0, {1: ((0, 0, 0), 150)}, UHD)]
    show += picture(0, w, h, written(text, w, h, 60, 1)) + [segment(0x80, b'')]
    return show, [segment(0x16, VIDEO_HEAD + be16(n * 2 + 1) + b'\0\0\0\0'), window, segment(0x80, b'')]


def command(group, sub, branch=0, set_=0, dst=0, src=0, one=1, two=1, count=2):
    return bytes([count << 5 | group << 3 | sub, one << 7 | two << 6 | branch, 0, set_]) + be32(dst) + be32(src)


JUMP_OBJECT = lambda n: command(0, 1, 0, dst=n, count=1)
JUMP_TITLE = lambda n: command(0, 1, 1, dst=n, count=1)
PLAY = lambda pl: command(0, 2, 0, dst=pl, count=1)
PLAY_MARK = lambda pl, m: command(0, 2, 2, dst=pl, src=m)
PLAY_MARK_GPR = lambda pl, r: command(0, 2, 2, dst=pl, src=r, two=0)
LINK_ITEM = lambda n: command(0, 2, 4, dst=n, count=1)
LINK_MARK = lambda n: command(0, 2, 5, dst=n, count=1)
MOVE = lambda r, v: command(2, 0, set_=1, dst=r, src=v, one=0)
STREAM = lambda audio=None, sub=None, show=False: command(2, 1, set_=1, dst=(0x80000000 | audio << 16 if audio else 0) | (0x8000 | sub if sub else 0) | (0x4000 if show else 0), src=0)
PAGE = lambda page, button: command(2, 1, set_=3, dst=0x80000000 | button, src=0x80000000 | page)
POPUP_OFF = command(2, 1, set_=7, count=0)

BLUE, GREEN = (30, 90, 220), (40, 170, 80)
STYLES = {1: ((30, 30, 34), 190), 7: (BLUE, 235), 13: ((60, 120, 240), 240), 19: ((95, 150, 255), 245), 25: ((60, 120, 240), 240), 31: (GREEN, 255)}


class Menu:
    """Knöpfe sammeln, Bilder dazu malen, alles als ein Satz Segmente"""

    def __init__(self, popup=False, timeout=0):
        self.popup, self.timeout, self.pages, self.pictures, self.count = popup, timeout, [], [], 0

    def draw(self, text, w, h, size, base):
        self.pictures += picture(self.count, w, h, written(text, w, h, size, base, 18))
        self.count += 1
        return self.count - 1

    def page(self, buttons, effect=False, pulse=True):
        """buttons: (Nummer, x, y, w, h, Text, Befehle, oben, unten, links, rechts, auto)"""
        first, body = buttons[0][0], b''
        for n, x, y, w, h, text, cmds, up, down, left, right, *auto in buttons:
            size = int(h * .5)
            normal = self.draw(text, w, h, size, 1)
            chosen = [self.draw(text, w, h, size, b) for b in ((7, 13, 19, 25) if pulse else (7,))]
            pressed = self.draw(text, w, h, size, 31)
            b = be16(n) + be16(n) + (b'\x80' if auto else b'\0') + be16(x) + be16(y) + be16(up) + be16(down) + be16(left) + be16(right)
            b += be16(normal) + be16(normal) + b'\0' + b'\0' + be16(chosen[0]) + be16(chosen[-1]) + (b'\x80' if pulse else b'\0') + b'\1' + be16(pressed) + be16(pressed)
            body += be16(n) + b'\1' + b + be16(len(cmds)) + b''.join(cmds)
        fade = b'\0\0'
        if effect:                      # ein Knopf fliegt in drei Schritten herein
            n = self.draw('Kapitel', 500, 90, 45, 13)
            fade = b'\1\0' + be16(0) + be16(0) + be16(W) + be16(H) + b'\3'
            for k in range(3):
                fade += be24(9000) + b'\0\1' + be16(n) + b'\0\0' + be16(100 + 300 * k) + be16(300)
        self.pages.append(bytes([len(self.pages), 0]) + bytes(8) + fade + b'\0\0' + b'\2' + be16(first) + be16(0xffff) + b'\0' + bytes([len(buttons)]) + body)

    def segments(self):
        comp = bytes([0x40 if self.popup else 0]) + bytes(10) + be24(self.timeout * 90000) + bytes([len(self.pages)]) + b''.join(self.pages)
        out, data = [], be24(len(comp)) + comp
        for i in range(0, len(data), 60000):
            out.append(segment(0x18, VIDEO_HEAD + be16(0) + b'\x80' + bytes([(0x80 if i == 0 else 0) | (0x40 if i + 60000 >= len(data) else 0)]) + data[i:i + 60000]))
        # nur das Popup liegt über dem HDR-Film
        return out + [palette(0, STYLES, UHD and self.popup)] + self.pictures + [segment(0x80, b'')]


# ---- Playlists, Programme, Index ----

def playlist(number, items, marks=(0,)):
    """items: (Clip, (Anfang, Ende), Ströme, Extras); Extras: still = Sekunden (0 = endlos), angles = [Clip …]; marks: Sekunden im Titel"""
    def stream(s):
        pid, kind, fmt, rate, lang = s
        if kind in (0x01, 0x02, 0x1b, 0x24):
            v = bytes([kind, fmt << 4 | rate]) + (bytes([1 << 4 | 2, 0, 0]) if kind == 0x24 else b'\0\0\0')
        elif kind in (0x90, 0x91):
            v = bytes([kind]) + lang.encode() + b'\0'
        else:
            v = bytes([kind, fmt << 4 | rate]) + lang.encode()
        return b'\x09\1' + be16(pid) + bytes(6) + bytes([len(v)]) + v
    body, length = b'', []
    for n, (c, (a, b), streams, more) in enumerate(items):
        still, angles = more.get('still'), more.get('angles', [])
        kinds = [sum(1 for s in streams if lo <= s[0] < hi) for lo, hi in ((0x1000, 0x1100), (AUDIO, PG), (PG, IG), (IG, 0x1500))]
        stn = b'\0\0' + bytes(kinds) + bytes(8) + b''.join(stream(s) for s in streams)
        x = c.encode() + b'M2TS' + bytes([0, (0x10 if angles else 0) | (1 if n == 0 else 5), 0]) + be32(a) + be32(b) + bytes(8) + b'\0'
        x += b'\0\0\0' if still is None else b'\2\0\0' if still == 0 else b'\1' + be16(still)
        if angles:
            x += bytes([1 + len(angles), 1]) + b''.join(o.encode() + b'M2TS\0' for o in angles)
        x += be16(len(stn)) + stn
        body += be16(len(x)) + x
        length.append((a, b))
    body = b'\0\0' + be16(len(items)) + be16(0) + body
    mark = b''
    for t in marks:
        t, n = int(t * 45000), 0
        while n + 1 < len(length) and t >= length[n][1] - length[n][0]:
            t -= length[n][1] - length[n][0]
            n += 1
        mark += b'\0\1' + be16(n) + be32(length[n][0] + t) + b'\xff\xff' + be32(0)
    mark = be16(len(marks)) + mark
    app = b'\0\1\0\0' + bytes(8) + b'\x40\0'
    parts = [be32(len(p)) + p for p in (app, body, mark)]
    data = (b'MPLS0300' if UHD else b'MPLS0200') + be32(40 + len(parts[0])) + be32(40 + len(parts[0]) + len(parts[1])) + be32(0) + bytes(20) + b''.join(parts)
    for d in ('', 'BACKUP/'):
        open(os.path.join(BD, d + 'PLAYLIST', '%05d.mpls' % number), 'wb').write(data)


def write(name, data):
    for d in ('', 'BACKUP/'):
        os.makedirs(os.path.dirname(os.path.join(BD, d + name)), exist_ok=True)
        open(os.path.join(BD, d + name), 'wb').write(data)


def objects(programs):
    body = bytes(4) + be16(len(programs)) + b''.join(b'\x80\0' + be16(len(p)) + b''.join(p) for p in programs)
    write('MovieObject.bdmv', (b'MOBJ0300' if UHD else b'MOBJ0200') + bytes(32) + be32(len(body)) + body)


def index(first, top, titles):
    thing = lambda n: b'\0\0' + be16(n) + bytes(4)
    body = b'\x40\0\0\0' + thing(first) + b'\x40\0\0\0' + thing(top) + be16(len(titles)) + b''.join(b'\x40\0\0\0' + thing(t) for t in titles)
    app = b'\0' + bytes([(8 if UHD else 6) << 4 | 2]) + bytes(32)
    write('index.bdmv', (b'INDX0300' if UHD else b'INDX0200') + be32(40 + 4 + len(app)) + be32(0) + bytes(24) + be32(len(app)) + app + be32(len(body)) + body)


def sounds():
    import math
    tones = []
    for f, ms in ((1200, 60), (1800, 140)):
        n = 48 * ms
        tones.append(b''.join(struct.pack('>h', int(9000 * math.sin(2 * math.pi * f * i / 48000) * (1 - i / n))) for i in range(n)))
    head = b''
    for i, t in enumerate(tones):
        head += b'\x11\x40' + be32(sum(map(len, tones[:i]))) + be32(len(t))
    body = b'\0' + bytes([len(tones)]) + head
    write('AUXDATA/sound.bdmv', b'BCLK0200' + be32(44 + len(body)) + be32(0) + bytes(24) + be32(len(body) + sum(map(len, tones))) + body + b''.join(tones))


# ---- die Disc ----

FILM = ['ac3', 'pcm_bluray', 'truehd', 'dca']
TONES = [220, 880, 660, 440]
sound = list(zip(FILM, TONES))
with ThreadPoolExecutor(5) as pool:
    todo = {
        '00000': pool.submit(clip, '00000', 2, 'Vorspann', '#806010', [('ac3', 300)], 50),
        '00001': pool.submit(clip, '00001', 6, 'Hauptmenü', '#202060', [('ac3', 330)], 4000),
        '00002': pool.submit(clip, '00002', 10, 'Film, Clip 1', '#601010', sound, 600, hdr=UHD),
        '00003': pool.submit(clip, '00003', 10, 'Film, Clip 2', '#106010', sound, 100, hdr=UHD),
        '00004': pool.submit(clip, '00004', 10, 'Film, Clip 3', '#101060', sound, 3600, hdr=UHD),
        '00005': pool.submit(clip, '00005', 3, 'vor und nach den Winkeln', '#404040', [('ac3', 500)], 10),
        '00006': pool.submit(clip, '00006', 6, 'Winkel 1', '#a02020', [('ac3', 550)], 1000),
        '00007': pool.submit(clip, '00007', 6, 'Winkel 2', '#2020a0', [('ac3', 600)], 1000),
        '00008': pool.submit(clip, '00008', 1, 'Standbild 1, zwei Sekunden', '#207070', [('ac3', 20)], 20, False),
        '00009': pool.submit(clip, '00009', 1, 'Standbild 2, wartet', '#702070', [('ac3', 20)], 20, False),
        '00010': pool.submit(clip, '00010', 6, 'Halbbilder', '#505020', [('ac3', 700)], 30, True, True),
    }
    files = {k: v.result() for k, v in todo.items()}

KIND = {'ac3': 0x81, 'pcm_bluray': 0x80, 'truehd': 0x83, 'dca': 0x82}
v24, v4k, v50 = (VIDEO, 0x1b, 6, 2, ''), (VIDEO, 0x24, 8, 2, ''), (VIDEO, 0x02, 4, 3, '')
one = [(AUDIO, 0x81, 6, 1, 'deu')]
film = [v4k if UHD else v24] + [(AUDIO + i, KIND[c], 6 if c == 'ac3' else 3, 1, l) for i, (c, l) in enumerate(zip(FILM, ('deu', 'eng', 'eng', 'fra')))]
film += [(PG, 0x90, 0, 0, 'deu'), (PG + 1, 0x90, 0, 0, 'eng'), (IG, 0x91, 0, 0, 'deu')]
menu = [v24] + one + [(IG, 0x91, 0, 0, 'deu')]

main = Menu()
row = lambda n, i, text, cmds, last: (n, 660, 330 + 120 * i, 600, 95, text, cmds, n - 1 if i else n + last, n + 1 if i < last else n - last, n, n)
main.page([row(1, 0, 'Film', [JUMP_TITLE(1)], 4), row(2, 1, 'Kapitel', [PAGE(1, 11)], 4), row(3, 2, 'Sprache', [PAGE(2, 21)], 4), row(4, 3, 'Winkel', [JUMP_TITLE(2)], 4), row(5, 4, 'Bilder', [JUMP_TITLE(3)], 4)])
main.page([row(11 + i, i, 'Kapitel %d' % (i + 1), [MOVE(0, i), JUMP_OBJECT(6)], 5) for i in range(5)] + [row(16, 5, 'Zurück', [PAGE(0, 2)], 5)], effect=True)
main.page([row(21, 0, 'Deutsch', [STREAM(1), PAGE(0, 1)], 4), row(22, 1, 'Englisch', [STREAM(2), PAGE(0, 1)], 4), row(23, 2, 'Untertitel an', [STREAM(None, 1, True), PAGE(0, 1)], 4),
           row(24, 3, 'Untertitel aus', [STREAM(None, 1, False), PAGE(0, 1)], 4), row(25, 4, 'Zurück', [PAGE(0, 3)], 4)], pulse=False)
over = Menu(popup=True)
cell = lambda n, i, text, cmds: (n, 80 + 445 * i, 780, 425, 90, text, cmds, n, n, n - 1 if i else n + 3, n + 1 if i < 3 else n - 3)
over.page([cell(1, 0, 'Kapitel 4', [LINK_MARK(3)]), cell(2, 1, 'Englisch', [STREAM(2, 2, True), POPUP_OFF]), cell(3, 2, 'Hauptmenü', [JUMP_TITLE(0)]), cell(4, 3, 'Schließen', [POPUP_OFF])])
wait = Menu()
wait.page([(1, 660, 800, 600, 95, 'Weiter', [JUMP_TITLE(0)], 1, 1, 1, 1)])

span = {}
for k in ('00000', '00005', '00006', '00007'):
    span[k] = finish(k, files[k], [], [v24] + one)
span['00001'] = finish('00001', files['00001'], [(0, 0, IG, main.segments())], menu)
for c, k in enumerate(('00002', '00003', '00004')):
    extra = [(0, 0, IG, over.segments())]
    for i in range(4):              # je Clip vier Untertitel zu 1,5 s
        for pid, text in ((PG, 'Untertitel %d'), (PG + 1, 'Subtitle %d')):
            show, clear = subtitle(text % (c * 4 + i + 1), i)
            extra += [(.5 + 2.4 * i, .4, pid, show), (2 + 2.4 * i, .4, pid, clear)]
    span[k] = finish(k, files[k], extra, film)
span['00008'] = finish('00008', files['00008'], [], [v24] + one)
span['00009'] = finish('00009', files['00009'], [(0, 0, IG, wait.segments())], menu)
span['00010'] = finish('00010', files['00010'], [], [v50] + one)

playlist(100, [('00000', span['00000'], [v24] + one, {})])
playlist(0, [('00001', span['00001'], menu, {})])
playlist(1, [(k, span[k], film, {}) for k in ('00002', '00003', '00004')], (0, 5, 10, 18, 25))
playlist(2, [('00005', span['00005'], [v24] + one, {}), ('00006', span['00006'], [v24] + one, {'angles': ['00007']}), ('00005', span['00005'], [v24] + one, {})], (0, 3, 9))
playlist(3, [('00008', span['00008'], [v24] + one, {'still': 2}), ('00009', span['00009'], menu, {'still': 0})])
playlist(4, [('00010', span['00010'], [v50] + one, {})])
objects([
    [PLAY(100), JUMP_TITLE(0)],             # Einlegen
    [PLAY(0), JUMP_OBJECT(1)],              # Hauptmenü
    [PLAY(1), JUMP_TITLE(0)],               # Titel 1 bis 4
    [PLAY(2), JUMP_TITLE(0)],
    [PLAY(3), JUMP_TITLE(0)],
    [PLAY(4), JUMP_TITLE(0)],
    [PLAY_MARK_GPR(1, 0), JUMP_TITLE(0)],   # der Film ab dem Kapitel in Register 0
])
index(0, 1, [2, 3, 4, 5])
sounds()
open(os.path.join(BD, 'META/DL/bdmt_deu.xml'), 'w').write('<?xml version="1.0" encoding="utf-8"?>\n<disclib xmlns="urn:BDA:bdmv;disclib"><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>Kleine Blu-ray &amp; Menüs</di:name></di:title></di:discinfo></disclib>\n')
if os.path.exists('/opt/homebrew/bin/mkisofs'):
    run('mkisofs', '-quiet', '-udf', '-iso-level', '3', '-V', 'KLEINE_4K_DISC' if UHD else 'KLEINE_BLURAY', '-o', os.path.join(OUT, 'bd.iso'), os.path.join(OUT, 'disc'))
print('fertig', OUT)
