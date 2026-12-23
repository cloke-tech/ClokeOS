#!/usr/bin/env python3
"""Alle farbigen Symbole von ClokeOS als Glasschichten: Programme, Ordner, Dateien, Laufwerke, Hinweise und Benutzerbilder.

  pd26/icons/clicons.py <symbole.json> [name ...]     dann: clicon <symbole.json> <ausgabeordner>

Raster 1024. Programme liegen auf der abgerundeten Grundform (824 breit, Ecken mit stetiger Krümmung), Ordner, Dateien und Geräte
stehen frei. Eine Schicht ist ein SVG-Stück: Form = Glas, Farbe = Tönung; o < 1 lässt die Schichten darunter unscharf durchscheinen.
Licht, Kanten, Brechung und Schatten rechnet clicon.m, deshalb steht hier nur, was zu sehen ist. Keine Schriften, keine Fremdlogos.
"""
import json
import os
import re
import sys

here = os.path.dirname(os.path.abspath(__file__))
_n = 0


def f(v):
    return ('%.2f' % v).rstrip('0').rstrip('.')


# ---- Formen ----------------------------------------------------------------------------------------------------------

def squircle(x, y, w, h, r):
    """Rechteck mit stetiger Krümmung in den Ecken, wie die Programmsymbole von macOS"""
    r = min(r, min(w, h) / 2 / 1.52866483)
    p = [('L', 1.52866471, 0), ('C', 1.08849323, 0, .86840689, 0, .66993427, .065496), ('L', .63149399, .074911),
         ('C', .37282392, .16905899, .16906013, .37282401, .07491176, .63149399), ('C', 0, .86840701, 0, 1.08849299, 0, 1.52866483)]
    corner = [lambda a, b: (x + w - a * r, y + b * r), lambda a, b: (x + w - b * r, y + h - a * r),
              lambda a, b: (x + a * r, y + h - b * r), lambda a, b: (x + b * r, y + a * r)]
    out = ['M%s %s' % (f(x + 1.52866483 * r), f(y))]
    for c in corner:
        for cmd, *v in p:
            pts = [c(v[i], v[i + 1]) for i in range(0, len(v), 2)]
            out.append(cmd + ' '.join('%s %s' % (f(a), f(b)) for a, b in pts))
    return ''.join(out) + 'Z'


APP = squircle(100, 100, 824, 824, 200)


def rr(x, y, w, h, r):
    r = min(r, w / 2, h / 2)
    return 'M%s %sH%sA%s %s 0 0 1 %s %sV%sA%s %s 0 0 1 %s %sH%sA%s %s 0 0 1 %s %sV%sA%s %s 0 0 1 %s %sZ' % tuple(
        f(v) for v in (x + r, y, x + w - r, r, r, x + w, y + r, y + h - r, r, r, x + w - r, y + h, x + r, r, r, x, y + h - r, y + r, r, r, x + r, y))


def poly(points, r=0):
    """Vieleck, Ecken mit Halbmesser r gerundet"""
    n, d = len(points), ''
    for i in range(n):
        a, b, c = points[i - 1], points[i], points[(i + 1) % n]
        l1, l2 = ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** .5, ((c[0] - b[0]) ** 2 + (c[1] - b[1]) ** 2) ** .5
        k = min(r, l1 / 2, l2 / 2)
        p = (b[0] + (a[0] - b[0]) / l1 * k, b[1] + (a[1] - b[1]) / l1 * k)
        q = (b[0] + (c[0] - b[0]) / l2 * k, b[1] + (c[1] - b[1]) / l2 * k)
        d += '%s%s %sQ%s %s %s %s' % ('L' if i else 'M', f(p[0]), f(p[1]), f(b[0]), f(b[1]), f(q[0]), f(q[1]))
    return d + 'Z'


def paint(c):
    """Farbe oder Verlauf (oben, unten[, Winkel: h = links nach rechts, d = schräg]) -> (defs, fill)"""
    global _n
    if isinstance(c, str):
        return '', c
    _n += 1
    x2, y2 = {'h': (1, 0), 'd': (1, 1)}.get(c[-1], (0, 1))
    stops = [s for s in c if s not in ('h', 'd')]
    s = ''.join('<stop offset="%s" stop-color="%s"/>' % (f(i / (len(stops) - 1)), v) for i, v in enumerate(stops))
    return '<defs><linearGradient id="g%d" x1="0" y1="0" x2="%d" y2="%d">%s</linearGradient></defs>' % (_n, x2, y2, s), 'url(#g%d)' % _n


def fill(d, c, extra=''):
    defs, p = paint(c)
    return defs + '<path d="%s" fill="%s" %s/>' % (d, p, extra)


def line(d, c, w, extra=''):
    defs, p = paint(c)
    return defs + '<path d="%s" fill="none" stroke="%s" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round" %s/>' % (d, p, f(w), extra)


def circle(cx, cy, r):
    return 'M%s %sa%s %s 0 1 1 %s 0a%s %s 0 1 1 %s 0Z' % tuple(f(v) for v in (cx - r, cy, r, r, 2 * r, r, r, -2 * r))


def turn(svg, a, cx=512, cy=512):
    return '<g transform="rotate(%s %s %s)">%s</g>' % (f(a), f(cx), f(cy), svg)


def star(cx, cy, r, k=.30):
    """vierzackiger Stern mit eingezogenen Seiten"""
    p = []
    for i in range(4):
        import math
        a = math.pi / 2 * i - math.pi / 2
        p.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    d = 'M%s %s' % (f(p[0][0]), f(p[0][1]))
    for i in range(4):
        q = p[(i + 1) % 4]
        m = ((p[i][0] + q[0]) / 2, (p[i][1] + q[1]) / 2)
        c = (cx + (m[0] - cx) * k, cy + (m[1] - cy) * k)
        d += 'Q%s %s %s %s' % (f(c[0]), f(c[1]), f(q[0]), f(q[1]))
    return d + 'Z'


SYMBOLS = dict(re.findall(r'\{ "([\w-]+)", "([^"]*)" \}', open(os.path.join(here, '../glass/cl_symbols.h')).read()))


def symbol(name, cx, cy, size, c, w=2.0, solid=False):
    """ein Zeichen aus cl_symbols.h als Form"""
    defs, p = paint(c)
    k, out = size / 24, defs
    # der Verlauf gilt je Teil, darum bei Verläufen die mittlere Farbe
    for part in SYMBOLS[name].split('|'):
        kind, d = part[0], part[1:]
        fl = p if kind == 's' or (solid and kind == 'f') else 'none'
        out += '<path d="%s" fill="%s" stroke="%s" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round"/>' % (d, fl, p, f(w))
    return '<g transform="translate(%s %s) scale(%s)">%s</g>' % (f(cx - size / 2), f(cy - size / 2), f(k), out)


# Buchstaben als Striche (Breite, Punkte im Raster 0..10 x 0..14), für die Schilder der Dateisymbole
LETTERS = {
    'A': (10, 'M0 14L5 0L10 14M1.900 9H8.100'), 'C': (9.500, 'M9.300 2.800A5.500 7 0 1 0 9.300 11.200'), 'D': (9.500, 'M0 0H3.500A6 7 0 0 1 3.500 14H0Z'),
    'E': (7.500, 'M7.500 0H0V14H7.500M0 7H6.500'), 'F': (7.500, 'M7.500 0H0V14M0 7H6.500'), 'G': (10, 'M9.300 2.800A5.500 7 0 1 0 9.700 9V7.500H6.500'),
    'I': (0, 'M0 0V14'), 'K': (8.500, 'M0 0V14M8.500 0L0 8.500M3 6L8.500 14'), 'L': (7, 'M0 0V14H7'), 'M': (11, 'M0 14V0L5.500 8L11 0V14'),
    'P': (8, 'M0 14V0H4.500A3.800 3.900 0 0 1 4.500 7.800H0'), 'S': (8, 'M7.600 2.500C6.500 .3 .8 -.8 .8 3.400C.8 7.800 7.900 5.900 7.900 10.300C7.900 15 1.200 14.800 0 11.300'),
    'T': (9, 'M0 0H9M4.500 0V14'), 'X': (9, 'M0 0L9 14M9 0L0 14'), 'Z': (8.500, 'M0 0H8.500L0 14H8.500'),
}


def label(text, cx, cy, h, c, w=2.3):
    k, gap = h / 14, 4.4
    total = sum(LETTERS[t][0] for t in text) + gap * (len(text) - 1)
    x, out = cx - total * k / 2, ''
    for t in text:
        out += '<g transform="translate(%s %s) scale(%s)"><path d="%s" fill="none" stroke="%s" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round"/></g>' % (
            f(x), f(cy - h / 2), f(k), LETTERS[t][1], c, f(w))
        x += (LETTERS[t][0] + gap) * k
    return out


def L(svg, o=1.0, **kw):
    return dict(svg=svg, o=o, **kw)


FLAT = dict(rim=0, shadow=0, hair=0, grad=0)      # aufgedruckt statt aufgelegt
W = ('#ffffff', '#f1eefb')

apps, free, pictures = {}, {}, {}


def app(name, bg, *layers):
    apps[name] = dict(bg=bg, layers=list(layers))


# ---- Programme -------------------------------------------------------------------------------------------------------

app('files', ('#a894ff', '#5730e4'),
    L(fill('M250 372a50 50 0 0 1 50-50h118c19 0 36 8 48 23l26 32h232a50 50 0 0 1 50 50v250H250z', ('#efeaff', '#cfc2ff')), .62),
    L(fill(rr(306, 392, 412, 260, 26), W), .97, shadow=.18, rim=.5),
    L(fill(rr(230, 452, 564, 288, 62), ('#ffffff', '#ece6ff')), .74, blur=34),
    L(fill(rr(440, 582, 144, 28, 14), ('#7c5cff', '#6340ea')), .9, rim=.3, shadow=0))

app('web', ('#57cdfb', '#1f4df2'),
    L(fill(circle(512, 512, 282), ('#ffffff', '#d6ecff')), .26, blur=10),
    L(line('M512 246C404 330 404 694 512 778M512 246C620 330 620 694 512 778M246 512H778M286 370C400 420 624 420 738 370M286 654C400 604 624 604 738 654', '#ffffff', 15), .50, **FLAT),
    L(turn(fill('M512 268L574 512H450Z', ('#ff8a78', '#ff3d5e')), 42), 1, keep=1, shadow=.4),
    L(turn(fill('M512 756L450 512H574Z', ('#ffffff', '#dfe8ff')), 42), .98, shadow=.4),
    L(fill(circle(512, 512, 26), ('#ffffff', '#e9ecff')), 1, shadow=.35, sb=16, sy=8))

app('calculator', ('#5a5664', '#211f29'),
    L(fill(rr(258, 244, 508, 128, 50), W), .17, blur=12, shadow=.12),
    L(line('M704 280a20 28 0 1 1 0 56a20 28 0 1 1 0-56z', '#ffffff', 13) + line('M622 280V336M602 296L622 280', '#ffffff', 13), .92, **FLAT),
    *[L(fill(circle(314 + 132 * c, 462 + 132 * r, 55), W), .30, blur=12) for r in range(3) for c in range(3)],
    *[L(fill(circle(710, 462 + 132 * r, 55), ('#a78fff', '#6d47f6')), 1, keep=1) for r in range(3)],
    L(line('M690 442L730 482M730 442L690 482M686 594H734M710 570V618M686 716H734M686 738H734', '#ffffff', 13), .96, **FLAT))

app('maps', ('#93ebaa', '#1fa758'),
    L(fill('M100 690C300 600 470 760 660 690S900 600 924 590V924H100Z', ('#6fd2ff', '#2f95f5')), .92, keep=1, shadow=.2),
    L(line('M150 900C330 800 300 640 470 590S820 480 900 170', '#ffffff', 74), .88),
    L(line('M150 900C330 800 300 640 470 590S820 480 900 170', '#ffc52e', 11, 'stroke-dasharray="34 40"'), 1, keep=1, **FLAT),
    L(fill('M500 700C396 566 360 498 360 418a140 140 0 0 1 280 0c0 80-36 148-140 282z', ('#ff8078', '#f3304f')), 1, keep=1, shadow=.45),
    L(fill(circle(500, 416, 54), W), 1, shadow=.2, sb=14, sy=6))

_gear = []
import math
for _i in range(10):
    _a = 2 * math.pi * _i / 10
    for _da, _r in ((-.215, 226), (-.135, 292), (.135, 292), (.215, 226)):
        _gear.append((512 + _r * math.sin(_a + _da), 512 - _r * math.cos(_a + _da)))
app('settings', ('#c9c7d6', '#676479'),
    L(fill(poly(_gear, 22) + circle(512, 512, 132), ('#ffffff', '#e6e3f1'), 'fill-rule="evenodd"'), .90, blur=30),
    L(fill(circle(512, 512, 78), ('#a78fff', '#6a43f4')), 1, keep=1))

app('terminal', ('#4a4658', '#121118'),
    L(fill(squircle(222, 268, 580, 488, 92), W), .11, blur=16, shadow=.3),
    L(line('M326 418L432 512L326 606', ('#9bf7c7', '#35d98a'), 54), 1, keep=1),
    L(line('M508 606H672', '#ffffff', 50), .95))

app('texteditor', ('#ffdb70', '#ff9415'),
    L(fill(rr(282, 226, 412, 572, 58), W), .95),
    L(line('M362 344H614M362 420H614M362 496H578M362 572H500', '#c9ae86', 24), .9, keep=1, **FLAT),
    L(turn(fill('M690 356h76v300l-38 84l-38-84z', ('#a78fff', '#6a43f4')), 40, 728, 540), 1, keep=1, shadow=.42),
    L(turn(fill('M690 300a24 24 0 0 1 24-24h28a24 24 0 0 1 24 24v44h-76z', ('#ffb3c8', '#ff7199')), 40, 728, 540), 1, keep=1, shadow=.2),
    L(turn(fill('M707 694h42l-21 46z', '#2c2440'), 40, 728, 540), 1, keep=1, **FLAT))

app('activity', ('#3d4a49', '#0c1413'),
    L(line('M224 380H800M224 512H800M224 644H800', '#ffffff', 8), .10, **FLAT),
    L(line('M214 548H352L430 356L532 704L618 452L660 548H810', ('#8dffc4', '#1fd584'), 50), 1, keep=1, shadow=.5))

app('logs', ('#9a96b0', '#47435a'),
    L(fill(rr(262, 224, 500, 576, 64), W), .94),
    L(line('M414 334H676M414 418H620M414 502H676M414 586H580M414 670H650', '#a9a5bb', 26), .95, keep=1, **FLAT),
    *[L(fill(circle(346, 334 + 84 * i, 21), c), 1, keep=1, shadow=.12, sb=10, sy=4, rim=.6) for i, c in enumerate(
        [('#a78fff', '#6a43f4'), ('#a78fff', '#6a43f4'), ('#ffc65c', '#ff9a1c'), ('#a78fff', '#6a43f4'), ('#ff8078', '#f3304f')])])

_photo = (fill(rr(282, 336, 460, 352, 30), ('#74cbff', '#d9f1ff')) + fill(circle(630, 428, 44), '#ffd24a') +
          '<clipPath id="ph"><path d="%s"/></clipPath><g clip-path="url(#ph)">%s%s</g>' % (
              rr(282, 336, 460, 352, 30), fill('M282 610L420 470L560 620L640 545L742 640V700H282Z', ('#4fcf83', '#1f9d5c')), fill('M282 660L390 580L520 690H282Z', '#167f49')))
app('imageviewer', ('#ffa6c9', '#ee3b80'),
    L(turn(fill(rr(258, 304, 508, 416, 54), W), 9), .50, blur=20),
    L(turn(fill(rr(250, 304, 524, 416, 54), W), -4), .97),
    L(turn(_photo, -4), 1, keep=1, rim=.35, shadow=0, hair=0, grad=0))

app('screenshot', ('#bda5ff', '#6435ec'),
    L(line('M244 376V318a74 74 0 0 1 74-74h58M648 244h58a74 74 0 0 1 74 74v58M780 648v58a74 74 0 0 1-74 74h-58M376 780h-58a74 74 0 0 1-74-74v-58', '#ffffff', 42), .92),
    L(fill('M340 446a56 56 0 0 1 56-56h34l26-38a40 40 0 0 1 33-18h46a40 40 0 0 1 33 18l26 38h34a56 56 0 0 1 56 56v168a56 56 0 0 1-56 56H396a56 56 0 0 1-56-56z', W), .90),
    L(fill(circle(512, 524, 84), ('#a78fff', '#5f39ea')), 1, keep=1, shadow=.25),
    L(fill(circle(512, 524, 40), W), .55, shadow=0))

app('disks', ('#cadcf2', '#53678a'),
    L(fill(poly([(330, 286), (694, 286), (792, 520), (232, 520)], 46), W), .55, blur=20),
    L(fill(rr(222, 478, 580, 234, 74), ('#ffffff', '#dfe6f1')), .93),
    L(line('M306 596H452', '#a9b6cc', 24), 1, keep=1, **FLAT),
    L(fill(circle(704, 596, 26), ('#7dfab0', '#22c767')), 1, keep=1, shadow=0, rim=.7))

app('launchpad', ('#544f63', '#191722'),
    *[L(fill(squircle(246 + 188 * c, 246 + 188 * r, 156, 156, 44), g), 1, keep=1) for (r, c), g in zip(
        [(r, c) for r in range(3) for c in range(3)],
        [('#ff9a92', '#f7455f'), ('#ffc27a', '#ff8a1f'), ('#ffe27a', '#ffbe14'), ('#8df0ac', '#2cc264'), ('#7fe9dd', '#17b5ae'), ('#84cdff', '#2b86f8'),
         ('#9fa8ff', '#5158ee'), ('#c0adff', '#7a4ff8'), ('#ffb0d6', '#f7509c')])])

app('appstore', ('#8aa4ff', '#7428ee'),
    L(line('M404 410V356a108 108 0 0 1 216 0v54', '#ffffff', 44), .95),
    L(fill('M286 432a50 50 0 0 1 50-47h352a50 50 0 0 1 50 47l20 292a66 66 0 0 1-66 70H332a66 66 0 0 1-66-70z', W), .92),
    L(fill(star(512, 594, 118), ('#8d86ff', '#7428ee')), 1, keep=1, shadow=.15))

app('sysinfo', ('#55e2d0', '#0c8399'),
    L(line(''.join('M%d 252V318M%d 706V772M252 %dH318M706 %dH772' % (p, p, p, p) for p in (404, 512, 620)), '#ffffff', 40), .80),
    L(fill(squircle(302, 302, 420, 420, 104), W), .93),
    L(fill(circle(512, 418, 32), ('#25b9bd', '#0c8399')) + line('M512 512V610', ('#1fb0b6', '#0c8399'), 54), 1, keep=1, shadow=0, rim=.4))

app('raven', ('#5a70bd', '#11163a'),
    L(fill('M774 232C590 226 416 322 352 494C326 566 326 634 338 704L470 700C520 698 548 676 570 640L508 632C590 610 640 570 668 520L600 512C690 474 752 376 774 232Z', ('#ffffff', '#b9c8ff')), .88, blur=26),
    L(line('M250 800C330 650 460 500 640 366', ('#8fa5f2', '#4f66bd'), 26), 1, keep=1, shadow=.12, rim=.4))

app('hallo', ('#ffc077', '#fb4f76'),
    L(fill('M512 262c166 0 292 102 292 236S678 734 512 734c-34 0-66-4-96-12L300 792c-18 10-38-6-33-26l22-92c-43-44-69-106-69-176 0-134 126-236 292-236z', W), .94),
    L(fill(circle(420, 460, 34), '#f4577c') + fill(circle(604, 460, 34), '#f4577c') + line('M404 556C460 624 564 624 620 556', '#f4577c', 40), 1, keep=1, **FLAT))

app('installer', ('#9d8aff', '#4319cf'),
    L(fill(rr(230, 560, 564, 220, 74), W), .90),
    L(fill(circle(702, 670, 24), ('#7dfab0', '#22c767')), 1, keep=1, shadow=0, rim=.6),
    L(line('M320 670H470', '#b3a6e4', 24), 1, keep=1, **FLAT),
    L(line('M512 232V486M400 384L512 496L624 384', '#ffffff', 64), .97, shadow=.42))

app('application', ('#f6f4fd', '#c6c1dc'),
    L(line('M512 160V864M160 512H864M262 262L762 762M762 262L262 762', '#8b7ad6', 5) + line(circle(512, 512, 250) + circle(512, 512, 128), '#8b7ad6', 5), .34, keep=1, **FLAT),
    L(fill(star(512, 512, 206, .34), ('#b19bff', '#6a43f4')), .95, keep=1))

app('music', ('#ff8fb0', '#7c2ff0'),
    L(fill('M414 338L700 268a24 24 0 0 1 30 23V622a84 74 0 1 1-62-71V398L476 445V690a84 74 0 1 1-62-71z', W), .95))

app('player', ('#4b5a86', '#0e1020'),
    L(line(circle(512, 512, 244), ('#7fd0ff', '#8b5cff'), 58), 1, keep=1),
    L(fill(poly([(436, 380), (664, 512), (436, 644)], 34), W), .96))

app('preview', ('#9fdcff', '#2f66ee'),
    L(turn(fill(rr(236, 262, 470, 380, 52), W), -6), .96),
    L(turn('<g transform="translate(-11 -58) scale(.94)">%s</g>' % _photo, -6), 1, keep=1, rim=.35, shadow=0, hair=0, grad=0),
    L(line('M710 710L800 800', ('#a78fff', '#5f39ea'), 72), 1, keep=1, shadow=.4),
    L(fill(circle(608, 608, 140), '#dff1ff'), .22, blur=6, lens=70, shadow=.35),
    L(line(circle(608, 608, 146), '#ffffff', 38), .96, shadow=.2))

app('package', ('#c8b3ff', '#6a3fe6'),
    L(fill(poly([(512, 232), (780, 366), (512, 500), (244, 366)], 30), ('#ffffff', '#f4efff')), .97),
    L(fill(poly([(244, 392), (496, 518), (496, 806), (244, 674)], 26), ('#ffffff', '#ddd2ff')), .80),
    L(fill(poly([(780, 392), (528, 518), (528, 806), (780, 674)], 26), ('#efe8ff', '#b8a4fb')), .80),
    L(line('M378 299L646 433V540', '#8b6dff', 34), .85, keep=1, shadow=0, rim=.4))

app('security', ('#c9c7d6', '#676479'),
    L(line('M388 470V396a124 124 0 0 1 248 0v74', '#ffffff', 58), .95),
    L(fill(squircle(292, 446, 440, 344, 92), ('#a78fff', '#5f39ea')), .96, keep=1),
    L(fill(circle(512, 592, 38) + rr(494, 600, 36, 92, 18), W), .95, shadow=.15, rim=.4))

# leere Platte: darauf kommen Symbole fremder Programme, die nicht die Grundform haben (CLIcons.m)
app('plate', ('#fbfaff', '#dcd8ea'))

# ---- Papierkorb, Ordner ----------------------------------------------------------------------------------------------


def trash(full):
    body = 'M236 250H788L736 838a84 84 0 0 1-84 78H372a84 84 0 0 1-84-78Z'
    papers = []
    if full:
        for (x, y, r, a) in ((392, 300, 150, 12), (636, 292, 158, -18), (512, 214, 150, 30), (420, 560, 170, -8), (610, 560, 176, 24), (512, 760, 170, 5)):
            p = [(x + r * k * math.cos(2 * math.pi * i / 9), y + r * k * math.sin(2 * math.pi * i / 9)) for i, k in enumerate((1, .84, 1.02, .88, .98, .82, 1, .86, .95))]
            # im Eimer nur innerhalb seiner Wände, darüber frei
            papers.append(L('<clipPath id="bin"><path d="M180 0H844V262H774L722 830a66 66 0 0 1-66 62H368a66 66 0 0 1-66-62L250 262H180Z"/></clipPath><g clip-path="url(#bin)">%s</g>'
                            % turn(fill(poly(p, 24), ('#ffffff', '#dcd7ee')), a, x, y), 1, free=1, shadow=.22, rim=.5))
    return papers + [
        L(fill(body, ('#f3f0ff', '#c9c1ec')), .46 if full else .52, blur=14, lens=46, shadow=.30, free=1, hair=.16),
        L(line('M392 340L416 820M512 340V820M632 340L608 820', '#ffffff', 26), .55, shadow=.0, rim=.5, free=1),
        L(fill(rr(196, 206, 632, 92, 46), ('#ffffff', '#d9d2f3')), .88, blur=14, shadow=.26, free=1, hair=.16)]


free['trash'] = trash(False)
free['trash-full'] = trash(True)


def folder(glyph=None):
    out = [
        L(fill('M88 262a84 84 0 0 1 84-84h176c30 0 58 13 77 36l36 44h391a84 84 0 0 1 84 84v440a84 84 0 0 1-84 84H172a84 84 0 0 1-84-84z', ('#9179f6', '#6440de')), 1, shadow=.28, sb=40, sy=18, hair=.1),
        L(fill(rr(80, 346, 864, 520, 88), ('#cabdff', '#8f72fb')), .93, blur=30, shadow=.30, sb=30, sy=-6, hair=.1),
    ]
    if glyph:
        out.append(L(symbol(glyph, 512, 610, 286, '#4d29c4', 2.0), .52, press=1, shadow=0, sat=1.1))
    return out


FOLDERS = {'folder': None, 'user-home': 'house', 'user-desktop': 'display', 'folder-documents': 'file-text', 'folder-download': 'download', 'folder-music': 'music',
           'folder-pictures': 'image', 'folder-videos': 'film', 'folder-applications': 'apps', 'folder-library': 'landmark', 'folder-public': 'users',
           'folder-utilities': 'wrench', 'folder-developer': 'hammer', 'folder-cloud': 'cloud', 'folder-network': 'network', 'folder-fonts': 'type'}
for n, g in FOLDERS.items():
    free[n] = folder(g)

# ---- Dateien ---------------------------------------------------------------------------------------------------------


def page(glyph=None, color=None, text=None, w=1.9):
    out = [
        L(fill('M264 56H604L836 288V884a84 84 0 0 1-84 84H264a84 84 0 0 1-84-84V140a84 84 0 0 1 84-84z', ('#ffffff', '#ebe8f5')), 1, shadow=.30, sb=40, sy=18, rim=.35, hair=.22, grad=0),
        L(fill('M604 56L836 288H688a84 84 0 0 1-84-84z', ('#f4f1ff', '#cfc8e6')), 1, shadow=.22, sb=24, sy=12, rim=.5),
    ]
    c = color or ('#a5a0b8', '#7f7a94')
    if glyph:
        out.append(L(symbol(glyph, 508, 500 if text else 580, 330, c[1] if isinstance(c, tuple) else c, w), .92, keep=1, shadow=.10, sb=16, sy=8, rim=.55))
    if text:
        out.append(L(fill(rr(270, 742, 476, 142, 71), c), 1, keep=1, shadow=.18, sb=18, sy=8))
        out.append(L(label(text, 508, 813, 60, '#ffffff', 2.6), .98, keep=1, **FLAT))
    return out


GRAY, BLUE, PINK, VIOLET = ('#aaa5bc', '#7f7a94'), ('#6db2ff', '#2f7df0'), ('#ff94bf', '#ee4687'), ('#a78fff', '#6a43f4')
GREEN, AMBER, RED, TEAL, INDIGO, DARK = ('#76e29a', '#25ad5b'), ('#ffc766', '#f3920f'), ('#ff8078', '#ea3249'), ('#6fe3d6', '#13a19d'), ('#949cff', '#4f55e6'), ('#6a6678', '#33303f')
FILES = {
    'document': (None, None, None), 'text': ('align-left', GRAY, 'TXT'), 'code': ('code', INDIGO, None), 'image': ('image', PINK, None), 'audio': ('music', VIOLET, None),
    'video': ('film', INDIGO, None), 'pdf': ('book-open', RED, 'PDF'), 'archive': ('archive', AMBER, 'ZIP'), 'diskimage': ('external-drive', GRAY, 'DMG'),
    'exe': ('windows-app', BLUE, 'EXE'), 'richtext': ('file-text', BLUE, None), 'package': ('package', VIOLET, None), 'executable': ('terminal', DARK, None),
    'font': ('type', DARK, None), 'table': ('table', GREEN, None), 'slides': ('presentation', AMBER, None), 'webpage': ('globe', BLUE, None), 'settings': ('settings', GRAY, None),
    'contact': ('circle-user', TEAL, None), 'calendar': ('calendar', RED, None), 'key': ('key-round', AMBER, None), 'book': ('book-open', TEAL, None), 'alias': ('external-link', GRAY, None),
    'score': ('music', DARK, None), 'model': ('box', TEAL, None), 'library': ('library', GRAY, None),
}
for n, (g, c, t) in FILES.items():
    free['document' if n == 'document' else 'document-' + n] = page(g, c, t)

# ---- Laufwerke und Geräte --------------------------------------------------------------------------------------------


def drive(top, front, glyph=None, led=('#7dfab0', '#22c767')):
    out = [L(fill(poly([(236, 250), (788, 250), (940, 590), (84, 590)], 70), top), .82, blur=24, shadow=.24, sb=40, sy=20, hair=.14)]
    if glyph:
        out.append(L('<g transform="translate(0 180) scale(1 .62)">%s</g>' % symbol(glyph, 512, 390, 250, '#6f6888', 1.9), .6, press=1, shadow=0))
    out += [L(fill(rr(72, 520, 880, 270, 92), front), 1, shadow=.30, sb=40, sy=20, hair=.14),
            L(line('M190 655H430', '#8f89a6', 26), .55, press=1, shadow=0),
            L(fill(circle(816, 655, 30), led), 1, shadow=0, rim=.7)]
    return out


free['volume'] = drive(('#ffffff', '#d5d0e6'), ('#f6f4fc', '#b9b3cf'))
free['volume-external'] = drive(('#ffe6bd', '#ffc069'), ('#ffd793', '#ef9a2a'), 'usb')
free['volume-image'] = drive(('#ffffff', '#ece8fa'), ('#ffffff', '#d2cbea'), 'download', ('#a78fff', '#6a43f4'))
free['volume-network'] = drive(('#d6ecff', '#8fc6ff'), ('#bfe0ff', '#4a94ee'), 'globe')
free['volume-usb'] = [
    L(fill(rr(376, 80, 272, 220, 34), ('#f3f1fa', '#b4aec8')), 1, shadow=.24, hair=.16),
    L(fill(rr(438, 150, 52, 66, 10) + rr(534, 150, 52, 66, 10), '#6f6888'), .7, press=1, shadow=0),
    L(fill(rr(300, 262, 424, 660, 96), ('#b9a7ff', '#6a43f4')), .96, shadow=.30, sb=40, sy=18),
    L(symbol('usb', 512, 600, 250, '#ffffff', 1.9), .85, shadow=.12)]
_disc = circle(512, 512, 420) + circle(512, 512, 66)
free['disc'] = [
    L(fill(_disc, ('#ffd9ec', '#d9d2ff', '#bfe6ff', '#c9ffe6', '#fff3c4', 'd'), 'fill-rule="evenodd"'), 1, shadow=.30, sb=40, sy=18, hair=.14),
    L(fill(circle(512, 512, 150) + circle(512, 512, 66), W, 'fill-rule="evenodd"'), .55, shadow=.10),
    L('<clipPath id="dc"><path d="%s" clip-rule="evenodd"/></clipPath><g clip-path="url(#dc)">%s</g>' % (
        circle(512, 512, 416), fill('M512 512L250 60H470ZM512 512L774 964H554Z', '#ffffff')), .26, **FLAT)]
free['computer'] = [
    L(fill(squircle(170, 170, 684, 500, 80), ('#56516a', '#221f2e')), 1, shadow=.26, hair=.16),
    L(fill(squircle(206, 206, 612, 428, 52), ('#a78fff', '#4319cf')), 1, keep=1, shadow=0, rim=.4),
    L(fill(star(512, 420, 130), W), .85, shadow=.2),
    L(fill('M60 700H964L936 786a60 60 0 0 1-57 42H145a60 60 0 0 1-57-42Z', ('#f3f1fa', '#aca6c0')), 1, shadow=.30, sb=36, sy=18, hair=.14)]
free['network'] = [
    L(fill(circle(512, 512, 410), ('#8fd4ff', '#2a62ee')), 1, shadow=.30, sb=40, sy=18, hair=.1),
    L(line('M512 128C330 260 330 764 512 896M512 128C694 260 694 764 512 896M118 512H906M176 316C350 390 674 390 848 316M176 708C350 634 674 634 848 708', '#ffffff', 24), .75, shadow=.12, rim=.5)]

# ---- Hinweise --------------------------------------------------------------------------------------------------------

_mark = fill(rr(476, 340, 72, 270, 36) + circle(512, 706, 44), '#ffffff')
free['caution'] = [L(fill(poly([(512, 66), (972, 884), (52, 884)], 150), ('#ffd05e', '#f7890c')), 1, shadow=.30, sb=40, sy=18), L(_mark, .97, shadow=.22, sb=16, sy=8, rim=.4)]
free['stop'] = [L(fill(poly([(332, 78), (692, 78), (946, 332), (946, 692), (692, 946), (332, 946), (78, 692), (78, 332)], 70), ('#ff8a80', '#e3263f')), 1, shadow=.30, sb=40, sy=18),
                L(line('M372 372L652 652M652 372L372 652', '#ffffff', 84), .97, shadow=.22, sb=16, sy=8, rim=.4)]
free['note'] = [L(fill(circle(512, 512, 430), ('#a78fff', '#5a34e4')), 1, shadow=.30, sb=40, sy=18),
                L(fill(circle(512, 316, 50) + rr(470, 420, 84, 330, 42), '#ffffff'), .97, shadow=.22, sb=16, sy=8, rim=.4)]

# ---- Benutzerbilder (randlos, die Programme schneiden sie rund) ------------------------------------------------------


def picture(name, bg, *layers):
    pictures[name] = dict(bg=bg, layers=list(layers))


picture('Venus', ('#ffb37a', '#8a2be0'),
        L(line('M250 690C120 770 60 836 78 868c30 54 268-22 480-150S870 442 846 398c-16-30-92-28-196-2', '#ffe3c9', 40), .85, shadow=.2),
        L(fill(circle(512, 520, 236), ('#fff1dc', '#ff9d6b')), .97, shadow=.35),
        L(line('M700 600C600 690 440 780 300 840', '#ffe3c9', 40), .92, shadow=.3))
picture('Orbit', ('#5b4bd6', '#150f3a'),
        L(line(circle(512, 512, 330), '#ffffff', 14), .30, **FLAT), L(line(circle(512, 512, 210), '#ffffff', 14), .42, **FLAT),
        L(fill(circle(512, 512, 104), ('#ffe08a', '#ff9a2b')), 1, shadow=.3), L(fill(circle(745, 279, 62), ('#9be0ff', '#3b82f6')), 1, shadow=.3),
        L(fill(circle(364, 660, 46), ('#ff9fb8', '#ee4687')), 1, shadow=.3))
picture('Mond', ('#6d7bd8', '#1a1c46'),
        L(fill('M600 226A300 300 0 1 0 800 640A250 250 0 0 1 600 226Z', ('#fff7dd', '#f3cf8a')), .97, shadow=.35),
        L(fill(star(716, 330, 74) + star(824, 470, 44) + star(300, 214, 50), '#ffffff'), .9, shadow=.1))
picture('Welle', ('#a5f0f2', '#2b8bd6'),
        L(fill('M0 560C170 460 300 620 512 560S860 460 1024 560V1024H0Z', ('#e6ffff', '#7fd6ee')), .70), L(fill('M0 690C190 590 330 760 540 690S880 600 1024 690V1024H0Z', ('#8fe0f5', '#2f8fdc')), .85),
        L(fill('M0 830C180 740 350 880 560 830S900 750 1024 820V1024H0Z', ('#4fa9ea', '#1b5fc0')), .95), L(fill(circle(700, 300, 110), ('#fff6c9', '#ffd35c')), 1, shadow=.15))
picture('Blatt', ('#c9f2a0', '#2f9e5c'),
        L(fill('M790 214C470 200 236 350 232 618c0 120 78 196 192 196 268 0 400-280 366-600z', ('#f3ffe0', '#8fdc7a')), .92, shadow=.35), L(line('M250 806C360 640 500 480 660 350', '#3fa565', 30), .8, **FLAT))
picture('Gipfel', ('#b8d8ff', '#6d8fe0'),
        L(fill(circle(730, 280, 90), ('#fff6c9', '#ffd35c')), 1, shadow=.12), L(fill(poly([(330, 330), (760, 900), (-100, 900)], 40), ('#ffffff', '#8aa2d8')), .92, shadow=.3),
        L(fill(poly([(680, 460), (1120, 1000), (300, 1000)], 40), ('#f0f4ff', '#5c74bd')), .94, shadow=.35), L(fill('M0 860C240 790 480 900 700 850S960 820 1024 850V1024H0Z', ('#5fbf86', '#2b8a56')), 1, shadow=.3))
picture('Blüte', ('#ffd3e6', '#e0559c'),
        *[L(turn(fill('M512 500C410 430 404 262 512 210C620 262 614 430 512 500Z', ('#ffffff', '#ffc2dc')), 60 * i), .86, shadow=.18) for i in range(6)],
        L(fill(circle(512, 512, 84), ('#ffe58a', '#ffab2b')), 1, shadow=.3))
picture('Stern', ('#bda5ff', '#4a1fd0'), L(fill(star(512, 512, 340, .30), ('#ffffff', '#dccfff')), .94, shadow=.38), L(fill(star(774, 270, 92), '#ffffff'), .75, shadow=.1), L(fill(star(262, 762, 66), '#ffffff'), .65, shadow=.1))
picture('Rakete', ('#7f8dff', '#241a72'),
        L(turn(fill('M512 170C620 270 650 420 634 600H390C374 420 404 270 512 170Z', W) , 38), .97, shadow=.38), L(turn(fill(circle(512, 390, 56), ('#7fd0ff', '#2f7df0')), 38), 1, shadow=.12),
        L(turn(fill('M390 470L300 600V690L402 640ZM634 470L724 600V690L622 640Z', ('#ff8fb0', '#ee4687')), 38), 1, shadow=.25), L(turn(fill('M440 640H584L512 830Z', ('#ffd35c', '#ff7a1f')), 38), .95, shadow=.15))
picture('Katze', ('#ffd9a0', '#f08a3c'),
        L(fill('M250 260L410 372C476 350 548 350 614 372L774 260C800 244 826 262 822 292L800 560C800 720 672 812 512 812S224 720 224 560L202 292C198 262 224 244 250 260Z', ('#fffaf2', '#ffdcae')), .97, shadow=.35),
        L(fill(circle(400, 552, 34) + circle(624, 552, 34), '#4a2c1a') + fill(poly([(474, 630), (550, 630), (512, 672)], 14), '#ee6b6b') + line('M512 672C500 716 452 722 436 700M512 672C524 716 572 722 588 700', '#4a2c1a', 18), 1, **FLAT))
picture('Ton', ('#ff9ac2', '#6b2be0'), L(fill('M396 322L690 250a26 26 0 0 1 32 25V640a96 84 0 1 1-70-80V400L466 446V706a96 84 0 1 1-70-80z', W), .96, shadow=.38))
picture('Graphit', ('#b4b0c4', '#3c394a'), L(line(circle(512, 512, 330), '#ffffff', 40), .35, shadow=.1), L(line(circle(512, 512, 210), '#ffffff', 40), .55, shadow=.15), L(fill(circle(512, 512, 96), W), .92, shadow=.3))


def main(out, only):
    icons = []
    for n, d in apps.items():
        icons.append(dict(name=n, kind='app', shape=APP, bg=d['bg'], layers=d['layers'],
                          out={s: [dict(size=256, file='%s/%s.png' % (o, n))] for s, o in (('light', 'apps'), ('dark', 'apps-dark'), ('clear', 'apps-clear'), ('mono', 'apps-mono'))}))
    for n, layers in free.items():
        icons.append(dict(name=n, kind='free', layers=layers, out={'light': [dict(size=256, file='items/%s.png' % n), dict(size=32, file='items-32/%s.png' % n)]}))
    for n, d in pictures.items():
        icons.append(dict(name=n, kind='square', shape='M0 0H1024V1024H0Z', bg=d['bg'], layers=d['layers'], out={'light': [dict(size=256, file='pictures/%s.png' % n)]}))
    if only:
        icons = [i for i in icons if i['name'] in only]
    json.dump(icons, open(out, 'w'))
    print('%d Symbole beschrieben' % len(icons))


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2:])
