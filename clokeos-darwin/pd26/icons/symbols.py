#!/usr/bin/env python3
"""Einfarbige ClokeOS-Symbole (Seitenleisten, Menüleiste, Einstellungen, Knöpfe) als Pfade im 24er-Raster.

  pd26/icons/symbols.py <lucide-react/dist/esm/icons> > pd26/glass/cl_symbols.h

Die allgemeinen Zeichen stammen aus Lucide (ISC, LUCIDE-LICENSE), dazu kommen eigene (OWN). Der Build braucht nur die fertige
cl_symbols.h; dieses Skript läuft, wenn Zeichen dazukommen. CLSymbols.m zeichnet sie in jeder Größe, Farbe und Strichstärke.
Ein Eintrag: Teile durch | getrennt, davor o (offener Strich), f (geschlossene Form, im Duo-Stil zart gefüllt) oder s (immer gefüllt).
"""
import json
import os
import re
import sys

NAMES = '''wifi wifi-off wifi-low wifi-high wifi-zero battery battery-low battery-medium battery-full battery-charging battery-warning plug-zap
volume volume-1 volume-2 volume-x mic mic-off search settings sliders-horizontal toggle-left house monitor laptop smartphone tablet tv headphones headset ear
keyboard mouse touchpad gamepad-2 printer hard-drive usb disc-3 disc server network globe compass map map-pin lock lock-open shield shield-check key-round
fingerprint-pattern hand eye eye-off user users circle-user log-out log-in power moon sun sun-moon cloud cloud-download download upload share trash trash-2
folder folder-open file file-text file-code files image images film camera scan crop music list-music mic-vocal play pause skip-forward skip-back square circle
repeat repeat-1 shuffle heart star radio cast airplay bluetooth bluetooth-connected ethernet-port cable info triangle-alert octagon-alert circle-alert
circle-question-mark circle-check check x plus minus chevron-left chevron-right chevron-up chevron-down chevrons-up-down arrow-left arrow-right arrow-up arrow-down
ellipsis menu layout-grid grid-3x3 grid-2x2 list table columns-3 columns-2 panel-left panel-top app-window dock package package-open store shopping-bag puzzle cpu
memory-stick microchip terminal code type bold italic underline copy scissors clipboard undo-2 redo-2 rotate-cw rotate-ccw refresh-cw history clock calendar bell
languages text-cursor pencil square-pen highlighter eraser zoom-in zoom-out maximize-2 minimize-2 expand shrink external-link link bookmark book-open library landmark
archive file-archive wallpaper palette sparkles zap flame gauge activity chart-pie leaf flower mountain waves rocket cat bird feather orbit sunrise contrast droplet
thermometer fan user-plus user-cog screen-share speaker monitor-speaker audio-lines audio-waveform tag at-sign mail message-circle phone video captions inbox send
circle-play circle-pause circle-stop hourglass timer lightbulb life-buoy bug wrench hammer cog boxes box container database computer circuit-board scroll-text
notebook-text sticky-note newspaper align-left align-center align-right list-ordered list-checks move grab mouse-pointer-2 joystick crown gem gift target focus aperture
blend layers component diamond earth square-dashed square-dashed-mouse-pointer file-image file-music file-play file-type file-box file-terminal file-lock presentation vibrate ear-off'''.split()

ALIAS = {'home': 'house', 'help': 'circle-question-mark', 'fingerprint': 'fingerprint-pattern'}

# eigene Zeichen, gleiche Strichart
OWN = {
    # Vorschau: Werkzeuge zum Beschriften (strikethrough nach Lucide)
    'strikethrough': ['o:M16 4H9a3 3 0 0 0-2.830 4', 'o:M14 12a4 4 0 0 1 0 8H6', 'o:M4 12h16'],
    'signature': ['o:M3 16.500c2.400-5.500 4.800-11 6.700-11 2.300 0 .400 7.200-1.500 10.500 1.700-3.300 3-4.900 4.200-4.900 1.500 0-.200 3.900.900 3.900.900 0 1.500-1.800 2.500-1.800 1 0 .8 1.800 1.800 1.800.8 0 1.300-.500 1.900-1.200', 'o:M3 20.500h18'],
    'redact': ['s:M3.500 8.500h17a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-17a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1z', 'o:M4 4.500h11', 'o:M4 19.500h14'],
    'line': ['o:M5 19 19 5'],
    'arrow-line': ['o:M5 19 19 5', 'o:M10 5h9v9'],
    'flip': ['f:M9 5v14H3z', 's:M15 5v14h6z', 'o:M12 3v18'],
    # Neustart/Neu laden und Ausschalten: gleicher Kreis (Mitte 12/13,2, Radius 8), der Pfeil sitzt gerade am oberen Ende
    'rotate-cw': ['o:M20 13.200a8 8 0 1 1-8-8h2.800', 'o:M11.400 1.700l3.500 3.500-3.500 3.500'],
    'rotate-ccw': ['o:M4 13.200a8 8 0 1 0 8-8h-2.800', 'o:M12.600 1.700l-3.500 3.500 3.500 3.500'],
    'power': ['o:M12 2.200v9.600', 'o:M17.660 7.540a8 8 0 1 1-11.320 0'],
    # Bedienungshilfen: Figur mit ausgestreckten Armen im Kreis
    'accessibility': ['f:M12 2.200a9.800 9.800 0 1 1 0 19.600 9.800 9.800 0 0 1 0-19.600z', 's:M12 5.200a1.650 1.650 0 1 1 0 3.300 1.650 1.650 0 0 1 0-3.300z', 'o:M7.100 9.800c1.700.6 3.200.85 4.900.85s3.200-.25 4.900-.85', 's:M10.300 10.300h3.400l-.300 3.900h-2.800z', 'o:M9.700 17.800l1.300-3.700', 'o:M14.300 17.800l-1.300-3.700'],
    'eject': ['f:M12 4.5 20 14H4z', 'o:M4.5 19h15'],
    'display': ['f:M4 3.5h16a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2z', 'o:M12 16.5V21', 'o:M8 21h8'],
    # Kontrollzentrum: zwei Schalter
    'control-center': ['f:M6.5 3.5h11a3.5 3.5 0 0 1 0 7h-11a3.5 3.5 0 0 1 0-7z', 's:M17.5 5.4a1.6 1.6 0 1 1 0 3.2 1.6 1.6 0 0 1 0-3.2z',
                       'f:M6.5 13.5h11a3.5 3.5 0 0 1 0 7h-11a3.5 3.5 0 0 1 0-7z', 's:M6.5 15.4a1.6 1.6 0 1 1 0 3.2 1.6 1.6 0 0 1 0-3.2z'],
    # kabellose Ohrhörer mit Stiel, Ladeschale
    'circle-off': ['o:M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18z', 'o:M5.8 5.8l12.4 12.4'],
    'earbud-left': ['f:M12.7 4.2c2 0 3.3 1.5 3.3 3.4 0 2-1.4 3-2.6 3.3V18a1.6 1.6 0 0 1-3.2 0V9.8C8.8 9.2 8 8.2 8 6.9 8 5.2 9.7 4.2 12.7 4.2z'],
    'earbud-right': ['f:M11.3 4.2c-2 0-3.300 1.500-3.300 3.400 0 2 1.400 3 2.600 3.300V18a1.600 1.600 0 0 0 3.200 0V9.800c1.400-.6 2.200-1.600 2.200-2.900 0-1.700-1.700-2.700-4.700-2.700z'],
    'earbuds': ['f:M8.2 4.2c2 0 3.3 1.5 3.3 3.4 0 2-1.4 3-2.6 3.3V18a1.6 1.6 0 0 1-3.2 0V9.8C4.300 9.200 3.500 8.200 3.500 6.900 3.500 5.200 5.200 4.200 8.200 4.200z',
                'f:M15.8 4.200c-2 0-3.300 1.500-3.300 3.400 0 2 1.400 3 2.600 3.300V18a1.600 1.600 0 0 0 3.200 0V9.800c1.400-.6 2.200-1.600 2.200-2.900 0-1.700-1.700-2.700-4.700-2.700z'],
    'earbuds-case': ['f:M8 5h8a5 5 0 0 1 5 5v5a5 5 0 0 1-5 5H8a5 5 0 0 1-5-5v-5a5 5 0 0 1 5-5z', 'o:M3 10.500h18', 's:M12 13.300a1 1 0 1 1 0 2 1 1 0 0 1 0-2z'],
    # Geräuschmodi: Kopf mit Wellen
    'noise-cancel': ['f:M12 7.500a4.500 4.500 0 1 1 0 9 4.500 4.500 0 0 1 0-9z', 'o:M3.500 9.500v5', 'o:M20.500 9.500v5', 'o:M12 3.500v.5', 'o:M12 20v.5'],
    'transparency': ['f:M12 7.500a4.500 4.500 0 1 1 0 9 4.500 4.500 0 0 1 0-9z', 'o:M5.600 5.600a9 9 0 0 0 0 12.800', 'o:M18.400 5.600a9 9 0 0 1 0 12.800'],
    'spatial-audio': ['f:M12 9.200a2.800 2.800 0 1 1 0 5.600 2.800 2.800 0 0 1 0-5.600z', 'o:M7.400 16.600a6.500 6.500 0 1 1 9.200 0', 'o:M4.600 19.400a10.500 10.500 0 1 1 14.800 0'],
    # Kacheln des Launchpads
    'apps': ['f:M5.500 3h2A2.500 2.500 0 0 1 10 5.500v2A2.500 2.500 0 0 1 7.500 10h-2A2.500 2.500 0 0 1 3 7.500v-2A2.500 2.500 0 0 1 5.500 3z',
             'f:M16.500 3h2A2.500 2.500 0 0 1 21 5.500v2a2.500 2.500 0 0 1-2.500 2.500h-2A2.500 2.500 0 0 1 14 7.500v-2A2.500 2.500 0 0 1 16.500 3z',
             'f:M5.500 14h2a2.500 2.500 0 0 1 2.500 2.500v2A2.500 2.500 0 0 1 7.500 21h-2A2.500 2.500 0 0 1 3 18.500v-2A2.500 2.500 0 0 1 5.500 14z',
             'f:M17.500 14a3.500 3.500 0 1 1 0 7 3.500 3.500 0 0 1 0-7z'],
    'external-drive': ['f:M5 7h14a3 3 0 0 1 3 3v4a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3v-4a3 3 0 0 1 3-3z', 's:M17.600 11a1 1 0 1 1 0 2 1 1 0 0 1 0-2z', 'o:M6 12h5'],
    'windows-app': ['f:M5 3.500h14a2 2 0 0 1 2 2v13a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-13a2 2 0 0 1 2-2z', 'o:M3 12h18', 'o:M12 3.500v17'],
    'clokeos': ['f:M12 6.500a5.500 5.500 0 1 1 0 11 5.500 5.500 0 0 1 0-11z', 'o:M6.900 14.100C3.700 16.100 1.700 17.900 2.200 18.900c.8 1.500 6.900-.4 12.300-3.900 4.700-3 7.900-6.300 7.200-7.700-.5-1-2.600-.9-5.400.1'],
    'side-left': ['f:M5 3.500h14a3 3 0 0 1 3 3v11a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3v-11a3 3 0 0 1 3-3z', 'o:M9 3.500v17', 'o:M5 7.500h1', 'o:M5 10.500h1', 'o:M5 13.500h1'],
}


def num(v):
    return ('%g' % round(float(v), 3))


def convert(tag, a):
    g = lambda k, d=0: float(a.get(k, d))
    if tag == 'path':
        return a['d']
    if tag == 'line':
        return 'M%s %sL%s %s' % tuple(num(g(k)) for k in ('x1', 'y1', 'x2', 'y2'))
    if tag in ('polyline', 'polygon'):
        p = re.findall(r'-?[\d.]+', a['points'])
        d = 'M' + 'L'.join('%s %s' % (p[i], p[i + 1]) for i in range(0, len(p), 2))
        return d + ('z' if tag == 'polygon' else '')
    if tag in ('circle', 'ellipse'):
        rx, ry = (g('r'), g('r')) if tag == 'circle' else (g('rx'), g('ry'))
        cx, cy = g('cx'), g('cy')
        return 'M%s %sa%s %s 0 1 1 %s 0a%s %s 0 1 1 %s 0z' % tuple(num(v) for v in (cx - rx, cy, rx, ry, 2 * rx, rx, ry, -2 * rx))
    if tag == 'rect':
        x, y, w, h = g('x'), g('y'), g('width'), g('height')
        r = float(a.get('rx', a.get('ry', 0)))
        r = min(r, w / 2, h / 2)
        if r == 0:
            return 'M%s %sh%sv%sh%sz' % tuple(num(v) for v in (x, y, w, h, -w))
        return 'M%s %sh%sa%s %s 0 0 1 %s %sv%sa%s %s 0 0 1 %s %sh%sa%s %s 0 0 1 %s %sv%sa%s %s 0 0 1 %s %sz' % tuple(num(v) for v in (
            x + r, y, w - 2 * r, r, r, r, r, h - 2 * r, r, r, -r, r, -(w - 2 * r), r, r, -r, -r, -(h - 2 * r), r, r, r, -r))
    raise SystemExit('unbekannt: ' + tag)


def read(path):
    s = open(path).read()
    other = re.search(r"from '\./([\w-]+)\.mjs'", s)
    if '__iconNode = ' not in s and other:      # Zweitname, zeigt auf die eigentliche Datei
        return read(os.path.join(os.path.dirname(path), other.group(1) + '.mjs'))
    body = re.search(r'const __iconNode = (\[.*?\]);\s*\n', s, re.S).group(1)
    out = []
    for tag, attrs in re.findall(r'\[\s*"(\w+)",\s*\{(.*?)\}\s*\]', body, re.S):
        a = dict(re.findall(r'(\w+):\s*"([^"]*)"', attrs))
        d = convert(tag, a)
        out.append(('f:' if re.search(r'z\s*$', d, re.I) else 'o:') + d)
    return out


def main(folder):
    table = {}
    for n in NAMES:
        f = os.path.join(folder, n + '.mjs')
        if not os.path.exists(f):
            print('fehlt: ' + n, file=sys.stderr)
            continue
        table[n] = read(f)
    for a, n in ALIAS.items():
        table[a] = table[n]
    table.update(OWN)
    print('// erzeugt von pd26/icons/symbols.py, nicht von Hand ändern. Allgemeine Zeichen: Lucide 1.30 (ISC, siehe LUCIDE-LICENSE)')
    print('static const struct { const char *name, *parts; } cl_symbols[] = {')
    for n in sorted(table):
        print('    { %s, %s },' % (json.dumps(n), json.dumps('|'.join(p[0] + p[2:] for p in table[n]))))
    print('};')
    print('%d Zeichen' % len(table), file=sys.stderr)


if __name__ == '__main__':
    main(sys.argv[1])
