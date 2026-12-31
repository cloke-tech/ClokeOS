#!/usr/bin/env python3
"""mkcd.py <ordner> - eine Audio-CD als Abbild (cue und bin) zum Prüfen: drei Titel mit 440, 660 und 880 Hz, ohne Pause dazwischen"""
import math, os, struct, sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
songs = [('Kammerton', 440, 7), ('Quinte höher', 660, 5.52), ('Oktave', 880, 6)]
at, text = 0, 'PERFORMER "Die Prüfer"\nTITLE "Drei Töne"\nFILE "Probe CD.bin" BINARY\n'
with open(os.path.join(out, 'Probe CD.bin'), 'wb') as f:
    for n, (name, hertz, seconds) in enumerate(songs, 1):
        text += '  TRACK %02d AUDIO\n    TITLE "%s"\n    INDEX 01 %02d:%02d:%02d\n' % (n, name, at // 4500, at // 75 % 60, at % 75)
        sectors = round(seconds * 75)
        f.write(b''.join(struct.pack('<hh', v, v) for v in (int(9000 * math.sin(2 * math.pi * hertz * i / 44100)) for i in range(sectors * 588))))
        at += sectors
open(os.path.join(out, 'Probe CD.cue'), 'w', encoding='utf-8').write(text)
