"""ClokeOS Emoji: macht aus Googles Noto Color Emoji (SIL Open Font License 1.1) Emoji aus Glas. Aufruf: glass.py <NotoColorEmoji.ttf> <Ziel.ttf>

glass() formt ein Bild um: Der Umriss wird zum gewölbten, leicht durchscheinenden Glaskörper mit zwei Lichtkanten (oben links, schwächer unten rechts),
Glanzfläche, gesammeltem Licht unten rechts und farbigem Schatten. Die Zeichnung selbst bleibt an ihrem Platz."""
import io
import os
import sys
from multiprocessing import Pool

import imagequant
import numpy as np
from fontTools.ttLib import TTFont
from PIL import Image
from scipy.ndimage import distance_transform_edt as edt, gaussian_filter as gf, map_coordinates as mc


def glass(im, out=None, N=384, pad=8):
    im = im.convert('RGBA'); f = N / 256; k = (N - 2 * pad) / max(im.size)
    im = im.resize((max(1, round(im.width * k)), max(1, round(im.height * k))), Image.LANCZOS)
    c = Image.new('RGBA', (N, N)); c.paste(im, ((N - im.width) // 2, (N - im.height) // 2)); p = np.asarray(c, np.float32) / 255
    a = p[..., 3]; near = edt(a < .5, return_distances=False, return_indices=True); rgb = p[near[0], near[1], :3]   # Farbe bis über den Rand fortgesetzt
    d = gf(edt(np.pad(a > .5, 1))[1:-1, 1:-1], .8 * f) / f; thick = max(6., min(20., d.max() * .55)); t = np.clip(d / thick, 0, 1)
    h = gf(np.sqrt(1 - (1 - t) ** 2) * thick * f, 1.6 * f)
    lum = rgb @ [.3, .59, .11]; h2 = h + gf(lum, 1.5 * f) * 5 * f   # Farbflächen innen bekommen eine feine Kante
    gy, gx = np.gradient(h2); nz = 1 / np.sqrt(1 + gx * gx + gy * gy); nx, ny = -gx * nz, -gy * nz
    by, bx = np.gradient(h); y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    q = np.stack([mc(rgb[..., i], [y + by * 1.2 * f, x + bx * 1.2 * f], order=1, mode='nearest') for i in range(3)], -1)
    g = q @ [.3, .59, .11]; q = np.clip(g[..., None] + (q - g[..., None]) * 1.22, 0, 1)
    ys = np.where(a > .5)[0]; top, bot = (ys.min(), ys.max()) if len(ys) else (0, N); v = np.clip((y - top) / max(1, bot - top), 0, 1)
    q = q * (1.04 - .16 * v[..., None])
    glow = np.clip(1 - d / (thick * 1.5), 0, 1) ** 1.6
    q += (1 - q) * (glow * (.12 + .38 * np.clip(nx * .5 + ny * .86, 0, 1)))[..., None]     # Licht sammelt sich unten rechts
    q *= (1 - .20 * glow * np.clip(-ny, 0, 1))[..., None]
    gloss = gf((d > thick * .42).astype(np.float32), 2.2 * f) * np.clip(1 - v / .5, 0, 1) ** 1.1 * .42
    rim = np.exp(-((d - 2.6) / 1.7) ** 2); L = nx * -.55 + ny * -.83
    spec = rim * (np.clip(L, 0, 1) ** 1.3 * 1.15 + np.clip(-L, 0, 1) ** 2 * .75)
    inner = np.clip((nx * -.45 + ny * -.62 + nz * .64), 0, 1) ** 40 * .30
    s = np.clip(gloss + spec + inner, 0, 1)[..., None]; q = q + (1 - q) * s
    body = a * np.clip(.84 + .16 * np.maximum(glow, np.clip(1.4 - lum * 3, 0, 1)) + s[..., 0] * .2, 0, 1)
    sh = gf(np.roll(a, int(4 * f), 0), 4.5 * f) * .22; o = body + sh * (1 - body)
    tint = rgb * .35; col = (q * body[..., None] + tint * (sh * (1 - body))[..., None]) / np.maximum(o, 1e-4)[..., None]
    r = Image.fromarray((np.clip(np.dstack([col, o]), 0, 1) * 255 + .5).astype(np.uint8), 'RGBA')
    return r.resize(out, Image.LANCZOS) if out else r


def convert(png):
    im = Image.open(io.BytesIO(png)).convert('RGBA')
    if im.getchannel('A').getextrema()[1] == 0: return png
    side = max(im.size); sq = Image.new('RGBA', (side, side)); at = ((side - im.width) // 2, (side - im.height) // 2); sq.paste(im, at)
    r = glass(sq, (side, side)).crop((at[0], at[1], at[0] + im.width, at[1] + im.height)); o = io.BytesIO()
    imagequant.quantize_pil_image(r, dithering_level=.4, max_colors=256).save(o, 'PNG', optimize=True)   # ein Viertel der Größe
    return o.getvalue()


if __name__ == '__main__':
    font = TTFont(sys.argv[1]); glyphs = font['CBDT'].strikeData[0]; names = list(glyphs)
    with Pool(max(1, (os.cpu_count() or 2) * 3 // 4)) as pool:
        for n, png in zip(names, pool.map(convert, [glyphs[n].imageData for n in names], 16)): glyphs[n].imageData = png
    for r in font['name'].names:
        if r.nameID in (1, 3, 4): r.string = 'ClokeOS Emoji'
        if r.nameID == 6: r.string = 'ClokeOSEmoji'
        if r.nameID == 10: r.string = 'Glass emoji for ClokeOS, derived from Noto Color Emoji.'
    font['name'].names = [r for r in font['name'].names if r.nameID not in (7, 8, 9, 11, 12)]   # Marke und Hersteller gehören zum Original
    font.save(sys.argv[2])
