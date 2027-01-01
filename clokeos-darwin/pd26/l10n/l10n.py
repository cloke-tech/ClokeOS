#!/usr/bin/env python3
"""l10n.py - ClokeOS: eine Tabelle je Sprache für alle Programme.

l10n/<sprache>.strings enthält alle Texte ("englisch" = "übersetzt";), jeder nur einmal. Braucht ein Programm eine eigene
Fassung, steht sie unter "Programm|englisch". Eine neue Sprache: Datei anlegen, eine Zeile in LANGUAGES (cl_languages.h).

  l10n.py bau RESOURCES PROGRAMM QUELLE...   <sprache>.lproj/Localizable.strings mit den Texten, die in den Quellen vorkommen
  l10n.py flach ORDNER PROGRAMM              dasselbe als eine Datei je Sprache (ORDNER/<sprache>) für Werkzeuge ohne Bundle
  l10n.py fehlt [SPRACHE]                    was fehlt oder nicht zum Original passt (Platzhalter), Ende 1 wenn etwas offen ist
  l10n.py liste SPRACHE                      fehlende Texte, nummeriert, zum Übersetzen
  l10n.py nimm SPRACHE DATEI                 die übersetzten Zeilen (Nummer, Tab oder Leerzeichen, Text) in die Tabelle"""
import glob, os, re, sys
H = os.path.dirname(os.path.abspath(__file__)); P = os.path.dirname(H)
STR = r'"((?:[^"\\]|\\.)*)"'
CALL = re.compile(r'\b(?:NSLocalizedString|T|CLL|N_)\(\s*@?' + STR)
MARK = re.compile(r'%(?:\d+\$)?[-+ 0#]*[\d.]*(?:ll|l|z|h)?[@dufscxXg%]')
# Programm -> Ordner mit seinen Quellen; der Glas-Baukasten steckt in allen
APPS = {'Settings': ['Settings', 'MenuBar/wifi', 'loginwindow/pdaccounts.c', 'loginwindow/pdaccounts_client.c', 'loginwindow/fp_client.c', 'drivers', 'power', 'l10n/Settings.txt'], 'MenuBar': ['MenuBar'], 'Dock': ['Dock'], 'Launchpad': ['Launchpad'], 'App Store': ['Store'], 'loginwindow': ['loginwindow'], 'SecurityAgent': ['admin/SecurityAgent.m'],
        'Installer': ['Installer', 'MenuBar/wifi'], 'Web': ['Web'], 'open': ['macsys/open.m', 'macsys/OpenPanel.m'], 'Player': ['Player', 'media/CLMediaView.m'], 'QuickLook': ['QuickLook', 'preview', 'media/CLMediaView.m'], 'Calibration': ['Calibration'], 'Preview': ['PreviewApp', 'preview', 'media/CLMediaView.m', 'apps/UtilityKit']}
APPS.update({os.path.basename(d): ['apps/' + os.path.basename(d), 'apps/UtilityKit'] for d in glob.glob(P + '/apps/*') if os.path.isdir(d) and not d.endswith('UtilityKit')})

NAMES = ['Settings', 'Calculator', 'Preview', 'TextEditor', 'Activity', 'Disks', 'Logs', 'Screenshot', 'SystemInformation', 'Installer']     # die übrigen heißen überall gleich

def read(lang):
    p = '%s/%s.strings' % (H, lang)
    return dict(re.findall(r'^' + STR + r'\s*=\s*' + STR + r'\s*;', open(p, encoding='utf-8').read(), re.M)) if os.path.exists(p) else {}
def write(lang, t):
    with open('%s/%s.strings' % (H, lang), 'w', encoding='utf-8') as f:
        f.writelines('"%s" = "%s";\n' % kv for kv in sorted(t.items(), key=lambda kv: (kv[0].lower(), kv[0])))
def languages(): return sorted(os.path.basename(p)[:-8] for p in glob.glob(H + '/*.strings'))
def files(places):
    for d in places:
        d = d if os.path.isabs(d) else os.path.join(P, d)
        yield from [d] if os.path.isfile(d) else sorted(f for e in ('m', 'mm', 'h', 'c', 'cpp', 'js', 'html', 'py', 'sh', 'plist') for f in glob.glob('%s/**/*.%s' % (glob.escape(d), e), recursive=True))
def text(f):    # "a" "b" ist ein Text, \uXXXX das Zeichen selbst
    s = re.sub(r'"\s*\n\s*@?"', '', open(f, encoding='utf-8', errors='replace').read()); return re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m[1], 16)), s)
def wanted():
    """alle Texte, die in Aufrufen stehen oder schon eine deutsche Fassung haben -> Programme"""
    w = {}
    for a, d in list(APPS.items()) + [('glass', ['glass'])]:
        for f in files(d):
            for k in filter(None, CALL.findall(text(f))): w.setdefault(k, set()).add(a)
    for k in list(read('de')) + ['name|' + n for n in NAMES]: w.setdefault(k, set())
    f = os.path.join(P, '../macapps/fundus'); sys.path.insert(0, f); sys.dont_write_bytecode = True
    import strings      # Fundus: eigene Schlüssel, für neue Sprachen zählt der englische Text
    for v in strings.T.values():
        if 'Fundus|' + v not in w: w.setdefault(v, set()).add('Fundus')
    return w
def fits(k, v): return sorted(MARK.findall(k.split('|')[-1])) == sorted(MARK.findall(v)) and k.endswith('…') == v.endswith('…')

def main(a):
    if a[0] == 'bau':
        out, app, src = a[1], a[2], a[3:] or APPS[a[2]]; lit = set()
        for f in files(src + ['glass']): lit.update(re.findall(STR, text(f)))
        for lang in languages():
            t = read(lang); own = {k: t.get(app + '|' + k, t.get(k)) for k in lit}; own = {k: v for k, v in own.items() if v is not None}
            os.makedirs('%s/%s.lproj' % (out, lang), exist_ok=True)
            with open('%s/%s.lproj/Localizable.strings' % (out, lang), 'w', encoding='utf-8') as f: f.writelines('"%s" = "%s";\n' % kv for kv in sorted(own.items()))
            if 'name|' + app in t:      # der Name des Programms in Dock, Launchpad und Menüleiste
                with open('%s/%s.lproj/InfoPlist.strings' % (out, lang), 'w', encoding='utf-8') as f: f.write(''.join('"%s" = "%s";\n' % (k, t['name|' + app]) for k in ('CFBundleDisplayName', 'CFBundleName')))
    elif a[0] == 'flach':       # flach ORDNER PROGRAMM: eine Datei je Sprache, für Werkzeuge ohne Bundle
        lit = {k for f in files(APPS[a[2]]) for k in re.findall(STR, text(f))}; os.makedirs(a[1], exist_ok=True)
        for lang in languages():
            t = read(lang)
            with open(os.path.join(a[1], lang), 'w', encoding='utf-8') as f: f.writelines('"%s" = "%s";\n' % (k, t[k]) for k in sorted(lit) if k in t)
    elif a[0] in ('fehlt', 'liste'):
        w = wanted(); bad = 0
        for lang in a[1:] or languages():
            t = read(lang); miss = [k for k in sorted(w, key=str.lower) if k not in t and not (lang == 'en')]; wrong = [k for k, v in t.items() if not fits(k, v)]
            if a[0] == 'liste': print('\n'.join('%d %s' % (i, k) for i, k in enumerate(miss)))
            else: print('%-8s %4d Texte, %d fehlen, %d Platzhalter falsch %s' % (lang, len(t), len(miss), len(wrong), wrong[:5])); bad |= bool(miss or wrong)
        return bad
    elif a[0] == 'nimm':
        lang = a[1]; t = read(lang); w = wanted(); miss = [k for k in sorted(w, key=str.lower) if k not in t]; new = {}
        for l in open(a[2], encoding='utf-8'):
            m = re.match(r'(\d+)[\t ](.*)', l.rstrip('\n'))
            if m: new[miss[int(m[1])]] = m[2]
        wrong = [k for k, v in new.items() if not fits(k, v)]; t.update({k: v for k, v in new.items() if k not in wrong}); write(lang, t)
        print('%d übernommen, %d noch offen, unpassend: %s' % (len(new) - len(wrong), len(miss) - len(new) + len(wrong), wrong))
if __name__ == '__main__': sys.exit(main(sys.argv[1:]))
