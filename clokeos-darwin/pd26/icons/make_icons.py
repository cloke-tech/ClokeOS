#!/usr/bin/env python3
"""ClokeOS-Symbole im Liquid-Glass-Stil (macOS 26) für das Dock auf PureDarwin 26.5.

  pd26/icons/make_icons.py <ausgabeordner>     schreibt <name>.svg

Aufbau jedes Symbols (Raster 1024, wie Apples App-Symbole): abgerundete Grundform 824 x 824 mit Farbverlauf,
eine helle Lichtkante innen am Rand (oben stark, unten schwach), darauf das Motiv aus Glasschichten: weiße
Glasflächen mit Verlauf (oben deckender), farbige halbdurchsichtige Schichten dahinter, eine Glanzlinie
oben an jeder Glasform und ein weicher Schatten darunter (gestapelte Flächen statt SVG-Filter, damit jeder
SVG-Leser sie zeichnet). Den Papierkorb behält PureDarwin.
"""
import os
import sys

S = 1024
X0, Y0, W, R = 100, 100, 824, 186   # Grundform und Eckenradius wie das macOS-Raster


def grad(gid, stops, x1=0, y1=0, x2=0, y2=1):
    s = ''.join('<stop offset="%g" stop-color="%s" stop-opacity="%g"/>' % (o, c, a) for o, c, a in stops)
    return '<linearGradient id="%s" x1="%g" y1="%g" x2="%g" y2="%g">%s</linearGradient>' % (gid, x1, y1, x2, y2, s)


def rgrad(gid, stops, cx=.5, cy=.35, r=.75):
    s = ''.join('<stop offset="%g" stop-color="%s" stop-opacity="%g"/>' % (o, c, a) for o, c, a in stops)
    return '<radialGradient id="%s" cx="%g" cy="%g" r="%g">%s</radialGradient>' % (gid, cx, cy, r, s)


def rrect(x, y, w, h, r, **a):
    attrs = ' '.join('%s="%s"' % (k.replace('_', '-'), v) for k, v in a.items())
    return '<rect x="%g" y="%g" width="%g" height="%g" rx="%g" %s/>' % (x, y, w, h, r, attrs)


def shadow(shape, dy=18, steps=6, alpha=.07):
    """weicher Schatten: dieselbe Form mehrfach versetzt und leicht vergrößert, sehr durchsichtig"""
    out = []
    for i in range(steps, 0, -1):
        out.append('<g transform="translate(0 %g)" opacity="%g">%s</g>' % (dy * i / steps, alpha, shape.replace('FILL', '#1b1030')))
    return ''.join(out)


def glass(shape_d, gid, extra=''):
    """eine Glasform: Füllung mit Verlauf, Glanzlinie oben (Kontur mit Verlauf), feine dunkle Kante"""
    return ('<path d="%s" fill="url(#%s)"/>'
            '<path d="%s" fill="none" stroke="url(#rimline)" stroke-width="7"/>'
            '<path d="%s" fill="none" stroke="#1b1030" stroke-opacity=".10" stroke-width="2"/>%s') % (shape_d, gid, shape_d, shape_d, extra)


def rr_d(x, y, w, h, r):
    return ('M%g %gH%gA%g %g 0 0 1 %g %gV%gA%g %g 0 0 1 %g %gH%gA%g %g 0 0 1 %g %gV%gA%g %g 0 0 1 %g %gZ'
            % (x + r, y, x + w - r, r, r, x + w, y + r, y + h - r, r, r, x + w - r, y + h, x + r, r, r, x, y + h - r, y + r, r, r, x + r, y))


def base(bg_top, bg_bottom, dark=False):
    defs = (grad('bg', [(0, bg_top, 1), (1, bg_bottom, 1)]) +
            # Licht von oben auf der Grundform
            rgrad('sheen', [(0, '#ffffff', .30 if not dark else .14), (.6, '#ffffff', 0)], .32, .08, .9) +
            # Lichtkante der Grundform: oben hell, an den Seiten klar, unten schwach
            grad('edge', [(0, '#ffffff', .85 if not dark else .45), (.35, '#ffffff', .12), (.8, '#ffffff', .05), (1, '#ffffff', .35 if not dark else .18)]) +
            # Glas des Motivs: oben fast weiß, unten durchsichtiger
            grad('glass', [(0, '#ffffff', .97), (1, '#ffffff', .70)]) +
            grad('glassdim', [(0, '#ffffff', .55), (1, '#ffffff', .30)]) +
            grad('rimline', [(0, '#ffffff', 1), (.3, '#ffffff', .2), (1, '#ffffff', .05)]))
    body = (rrect(X0, Y0 + 14, W, W, R, fill='#1b1030', fill_opacity='.18') +            # Schatten der Grundform
            rrect(X0, Y0, W, W, R, fill='url(#bg)') +
            rrect(X0, Y0, W, W, R, fill='url(#sheen)') +
            rrect(X0 + 5, Y0 + 5, W - 10, W - 10, R - 5, fill='none', stroke='url(#edge)', stroke_width='10') + BASE_END)
    return defs, body


BASE_END = '<!--base-->'


def svg(defs, body):
    """alles nach der Grundform (das Motiv) wird auf die Grundform zugeschnitten, wie bei Apples Symbolen"""
    head, _, motif = body.partition(BASE_END)
    defs += '<clipPath id="squircle">%s</clipPath>' % rrect(X0, Y0, W, W, R)
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d"><defs>%s</defs>%s'
            '<g clip-path="url(#squircle)">%s</g></svg>\n' % (S, S, S, S, defs, head, motif))


def icon_files():
    d, b = base('#8f7bff', '#5a3fe0')
    d += grad('tab', [(0, '#ffffff', .75), (1, '#ffffff', .45)])
    back = rr_d(240, 300, 544, 420, 56)
    tab = 'M240 356A56 56 0 0 1 296 300H430L478 352H728A56 56 0 0 1 784 408V420H240Z'
    front = rr_d(240, 400, 544, 360, 56)
    b += '<path d="%s" fill="url(#tab)"/>' % back + '<path d="%s" fill="url(#tab)"/>' % tab
    b += shadow('<path d="%s" fill="FILL"/>' % front, 14, 5, .05)
    b += glass(front, 'glass')
    b += rrect(420, 520, 184, 22, 11, fill='#5a3fe0', fill_opacity='.35')
    return svg(d, b)


def icon_web():
    d, b = base('#4cc3ff', '#2a6bff')
    d += grad('needle', [(0, '#ff5f8a', 1), (1, '#e0305a', 1)])
    ring = 'M512 236A276 276 0 1 1 511.9 236Z'
    b += shadow('<path d="%s" fill="FILL"/>' % ring, 16, 5, .05)
    b += glass(ring, 'glassdim')
    inner = 'M512 286A226 226 0 1 1 511.9 286Z'
    b += '<path d="%s" fill="url(#glass)" fill-opacity=".55"/>' % inner
    for a in range(0, 360, 30):
        import math
        x1, y1 = 512 + 200 * math.sin(math.radians(a)), 512 - 200 * math.cos(math.radians(a))
        x2, y2 = 512 + 222 * math.sin(math.radians(a)), 512 - 222 * math.cos(math.radians(a))
        b += '<line x1="%g" y1="%g" x2="%g" y2="%g" stroke="#2a6bff" stroke-opacity=".55" stroke-width="10" stroke-linecap="round"/>' % (x1, y1, x2, y2)
    b += '<path d="M512 512L620 300L548 530Z" fill="url(#needle)"/><path d="M512 512L404 724L476 494Z" fill="#ffffff" fill-opacity=".9"/>'
    b += '<circle cx="512" cy="512" r="24" fill="#ffffff"/>'
    return svg(d, b)


def icon_calculator():
    d, b = base('#5b5866', '#2b2833', dark=True)
    d += grad('key', [(0, '#ffffff', .30), (1, '#ffffff', .14)]) + grad('orange', [(0, '#ffb340', 1), (1, '#ff8a00', 1)])
    b += glass(rr_d(250, 220, 524, 150, 40), 'glassdim')
    b += '<text x="740" y="330" text-anchor="end" font-family="Helvetica Neue,Arial" font-weight="300" font-size="110" fill="#ffffff">42</text>'
    for r in range(3):
        for c in range(4):
            x, y = 250 + c * 136, 420 + r * 120
            fill = 'url(#orange)' if c == 3 else 'url(#key)'
            b += rrect(x, y, 116, 100, 30, fill=fill)
            b += rrect(x + 3, y + 3, 110, 30, 15, fill='#ffffff', fill_opacity='.18')
    return svg(d, b)


def icon_maps():
    d, b = base('#7ee0a0', '#2fb56a')
    d += grad('road', [(0, '#ffffff', .9), (1, '#ffffff', .6)]) + grad('pin', [(0, '#ff6b6b', 1), (1, '#e0304a', 1)])
    b += '<path d="M100 640C300 560 420 700 560 600S860 520 924 560V924H100Z" fill="#1f8f55" fill-opacity=".35"/>'
    b += '<path d="M150 820C330 700 480 760 620 640S800 420 900 300" fill="none" stroke="url(#road)" stroke-width="46" stroke-linecap="round"/>'
    b += '<path d="M150 820C330 700 480 760 620 640S800 420 900 300" fill="none" stroke="#ffd34d" stroke-width="8" stroke-dasharray="30 26" stroke-linecap="round"/>'
    pin = 'M512 210C610 210 680 282 680 372C680 486 512 640 512 640C512 640 344 486 344 372C344 282 414 210 512 210Z'
    b += shadow('<path d="%s" fill="FILL"/>' % pin, 18, 6, .06)
    b += glass(pin, 'pin')
    b += '<circle cx="512" cy="372" r="62" fill="url(#glass)"/>'
    return svg(d, b)


def icon_settings():
    import math
    d, b = base('#a7a3b3', '#6c6878')
    pts = []
    n, ro, ri = 12, 300, 252
    for i in range(n * 2):
        a = math.pi * i / n
        r = ro if i % 2 == 0 else ri
        for off in (-.11, .11):
            pts.append((512 + r * math.cos(a + off), 512 + r * math.sin(a + off)))
    gear = 'M' + 'L'.join('%g %g' % p for p in pts) + 'Z'
    b += shadow('<path d="%s" fill="FILL"/>' % gear, 16, 5, .06)
    b += glass(gear, 'glass')
    b += '<circle cx="512" cy="512" r="150" fill="#6c6878" fill-opacity=".55"/>'
    b += '<circle cx="512" cy="512" r="150" fill="none" stroke="url(#rimline)" stroke-width="6"/>'
    b += '<circle cx="512" cy="512" r="70" fill="url(#glass)"/>'
    return svg(d, b)


def icon_terminal():
    d, b = base('#3a3446', '#14111c', dark=True)
    win = rr_d(210, 250, 604, 524, 48)
    b += glass(win, 'glassdim')
    b += rrect(214, 254, 596, 70, 44, fill='#ffffff', fill_opacity='.16')
    for i, c in enumerate(('#ff5f57', '#febc2e', '#28c840')):
        b += '<circle cx="%d" cy="289" r="14" fill="%s"/>' % (262 + i * 44, c)
    b += '<path d="M300 430L400 510L300 590" fill="none" stroke="#7cf0a8" stroke-width="40" stroke-linecap="round" stroke-linejoin="round"/>'
    b += rrect(440, 570, 160, 34, 17, fill='#ffffff', fill_opacity='.9')
    return svg(d, b)


def icon_texteditor():
    d, b = base('#ffd86b', '#ffa53d')
    page = rr_d(270, 200, 420, 600, 40)
    b += shadow('<path d="%s" fill="FILL"/>' % page, 16, 5, .06)
    b += glass(page, 'glass')
    for i in range(7):
        w = 300 if i % 3 != 2 else 200
        b += rrect(330, 290 + i * 66, w, 20, 10, fill='#b0702a', fill_opacity='.35')
    d += grad('shaft', [(0, '#9d85ff', 1), (1, '#6b4ff0', 1)])
    shaft = 'M790 330L840 380L600 620L550 570Z'
    b += shadow('<path d="%s" fill="FILL"/>' % shaft, 12, 4, .07)
    b += glass(shaft, 'shaft')
    b += '<path d="M550 570L600 620L520 650Z" fill="#ffe0b0"/><path d="M533 622L547 636L520 650Z" fill="#3a3446"/>'
    b += '<path d="M790 330L840 380L812 408L762 358Z" fill="#ff8fb0"/>'
    return svg(d, b)


def icon_activity():
    d, b = base('#3a3446', '#14111c', dark=True)
    panel = rr_d(200, 230, 624, 564, 52)
    b += glass(panel, 'glassdim')
    for i in range(1, 4):
        b += '<line x1="240" x2="784" y1="%d" y2="%d" stroke="#ffffff" stroke-opacity=".14" stroke-width="4"/>' % (230 + i * 141, 230 + i * 141)
    b += ('<path d="M240 560H360L410 420L480 680L560 360L620 560H784" fill="none" stroke="#7cf0a8" stroke-width="30" '
          'stroke-linecap="round" stroke-linejoin="round"/>')
    return svg(d, b)


def icon_logs():
    d, b = base('#8c8899', '#4e4a5a')
    page = rr_d(250, 210, 524, 600, 44)
    b += shadow('<path d="%s" fill="FILL"/>' % page, 16, 5, .06)
    b += glass(page, 'glass')
    colors = ('#7c5cff', '#7c5cff', '#ff9f0a', '#7c5cff', '#ff453a', '#7c5cff', '#7c5cff')
    for i, c in enumerate(colors):
        b += '<circle cx="320" cy="%d" r="14" fill="%s"/>' % (300 + i * 72, c)
        b += rrect(360, 290 + i * 72, 340 - (i % 3) * 60, 22, 11, fill='#4e4a5a', fill_opacity='.35')
    return svg(d, b)


def icon_imageviewer():
    d, b = base('#ff9ec4', '#e0507a')
    d += grad('sky', [(0, '#7fd4ff', 1), (1, '#c9ecff', 1)]) + grad('hill', [(0, '#4fd18b', 1), (1, '#249a5c', 1)])
    back = rr_d(300, 230, 470, 400, 40)
    b += '<g transform="rotate(8 535 430)">%s</g>' % ('<path d="%s" fill="url(#glassdim)"/>' % back)
    photo = rr_d(230, 300, 520, 440, 44)
    b += shadow('<path d="%s" fill="FILL"/>' % photo, 16, 5, .06)
    b += glass(photo, 'glass')
    b += rrect(266, 336, 448, 368, 24, fill='url(#sky)')
    b += '<path d="M266 640L400 500L500 600L590 520L714 640V680A24 24 0 0 1 690 704H290A24 24 0 0 1 266 680Z" fill="url(#hill)"/>'
    b += '<circle cx="620" cy="430" r="44" fill="#ffd34d"/>'
    return svg(d, b)


def icon_screenshot():
    d, b = base('#a594ff', '#6b4ff0')
    b += ('<rect x="230" y="260" width="564" height="460" rx="40" fill="url(#glassdim)"/>'
          '<rect x="230" y="260" width="564" height="460" rx="40" fill="none" stroke="#ffffff" stroke-width="14" stroke-dasharray="44 30"/>')
    body = rr_d(352, 400, 320, 230, 46)
    b += shadow('<path d="%s" fill="FILL"/>' % body, 14, 5, .06)
    b += glass(body, 'glass')
    b += rrect(450, 370, 124, 46, 20, fill='#ffffff', fill_opacity='.85')
    b += '<circle cx="512" cy="515" r="70" fill="#6b4ff0" fill-opacity=".75"/><circle cx="512" cy="515" r="36" fill="#ffffff" fill-opacity=".85"/>'
    return svg(d, b)


def icon_disks():
    d, b = base('#b7b3c2', '#77738a')
    drive = rr_d(220, 330, 584, 360, 64)
    b += shadow('<path d="%s" fill="FILL"/>' % drive, 16, 5, .07)
    b += glass(drive, 'glass')
    b += rrect(270, 560, 484, 80, 30, fill='#77738a', fill_opacity='.25')
    b += '<circle cx="700" cy="600" r="16" fill="#28c840"/>'
    for i in range(4):
        b += rrect(300 + i * 60, 585, 36, 30, 10, fill='#77738a', fill_opacity='.4')
    return svg(d, b)


def icon_launchpad():
    d, b = base('#5b5866', '#2b2833', dark=True)
    cols = ('#ff6b8b', '#ffb340', '#ffd84d', '#4cd18b', '#4cc3ff', '#2a6bff', '#7c5cff', '#c06bff', '#ff8fd0')
    for i, c in enumerate(cols):
        x, y = 250 + (i % 3) * 186, 250 + (i // 3) * 186
        gid = 'tile%d' % i
        d += grad(gid, [(0, c, 1), (1, c, .78)])
        tile = rr_d(x, y, 152, 152, 40)
        b += glass(tile, gid)
    return svg(d, b)


def icon_appstore():
    # Einkaufstasche aus Glas mit Henkel und einem Stern: Programme holen
    d, b = base('#5ec8ff', '#3a5cff')
    handle = 'M392 380V330A120 120 0 0 1 632 330V380'
    b += '<path d="%s" fill="none" stroke="#ffffff" stroke-opacity=".85" stroke-width="40" stroke-linecap="round"/>' % handle
    bag = 'M290 380H734L760 742A50 50 0 0 1 710 796H314A50 50 0 0 1 264 742Z'
    b += shadow('<path d="%s" fill="FILL"/>' % bag, 16, 5, .06)
    b += glass(bag, 'glass')
    star = ' '.join('%s%g %g' % ('M' if i == 0 else 'L', 512 + (92 if i % 2 == 0 else 38) * __import__('math').sin(i * 3.14159265 / 4),
                                    590 - (92 if i % 2 == 0 else 38) * __import__('math').cos(i * 3.14159265 / 4)) for i in range(8)) + 'Z'
    d += grad('star', [(0, '#5ec8ff', 1), (1, '#3a5cff', 1)])
    b += '<path d="%s" fill="url(#star)"/>' % star
    return svg(d, b)


ICONS = {
    'files': icon_files, 'web': icon_web, 'calculator': icon_calculator, 'maps': icon_maps, 'settings': icon_settings,
    'terminal': icon_terminal, 'texteditor': icon_texteditor, 'activity': icon_activity, 'logs': icon_logs,
    'imageviewer': icon_imageviewer, 'screenshot': icon_screenshot, 'disks': icon_disks, 'launchpad': icon_launchpad,
    'appstore': icon_appstore,
}

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for name, fn in ICONS.items():
        with open(os.path.join(out, name + '.svg'), 'w') as f:
            f.write(fn())
    print('%d Symbole' % len(ICONS))
