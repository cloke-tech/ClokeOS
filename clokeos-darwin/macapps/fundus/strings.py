#!/usr/bin/env python3
"""Übersetzungen von Fundus/FundusKit. strings.py <Resources-Ordner> schreibt <lang>.lproj/Localizable.strings
(XML-Plist, das liest Darlings Foundation sicher). T nennt je Schlüssel den englischen Text, die Sprachen stehen in pd26/l10n."""
import os, plistlib, sys

T = {
    'sidebar.favorites': 'Favorites',
    'sidebar.locations': 'Locations',
    'sidebar.home': 'Home',
    'sidebar.desktop': 'Desktop',
    'sidebar.documents': 'Documents',
    'sidebar.downloads': 'Downloads',
    'sidebar.movies': 'Movies',
    'sidebar.music': 'Music',
    'sidebar.pictures': 'Pictures',
    'sidebar.public': 'Public',
    'sidebar.library': 'Library',
    'sidebar.applications': 'Applications',
    'sidebar.trash': 'Trash',
    'sidebar.root': 'Cloke HD',
    'sidebar.volumes': 'Volumes',
    'sidebar.nt': 'Windows (C:)',
    'sidebar.disc': 'Disc',
    'sidebar.tux': 'Linux',
    'kind.folder': 'Folder',
    'kind.app': 'Application',
    'kind.image': 'Image',
    'kind.audio': 'Audio',
    'kind.video': 'Movie',
    'kind.text': 'Plain Text',
    'kind.code': 'Source Code',
    'kind.pdf': 'PDF Document',
    'kind.archive': 'Archive',
    'kind.diskimage': 'Disk Image',
    'kind.exe': 'Windows Program',
    'kind.document': 'Document',
    'kind.package': 'Package',
    'kind.alias': 'Alias',
    'kind.executable': 'Unix Executable',
    'kind.font': 'Font',
    'kind.model': '3D Model',
    'kind.file': 'Document',
    'column.name': 'Name',
    'column.date': 'Date Modified',
    'column.size': 'Size',
    'column.kind': 'Kind',
    'status.empty': 'This folder is empty',
    'status.item': '1 item',
    'status.items': '%lu items',
    'status.selected': '%lu of %lu selected',
    'status.available': '%@, %@ available',
    'search.placeholder': 'Search',
    'newfolder.name': 'untitled folder',
    'menu.about': 'About Fundus',
    'menu.emptytrash': 'Empty Trash',
    'menu.hide': 'Hide Fundus',
    'menu.quit': 'Quit Fundus',
    'menu.file': 'File',
    'menu.newwindow': 'New Fundus Window',
    'menu.newfolder': 'New Folder',
    'menu.open': 'Open',
    'menu.close': 'Close Window',
    'menu.quicklook': 'Quick Look',
    'menu.rename': 'Rename',
    'menu.duplicate': 'Duplicate',
    'menu.compress': 'Compress',
    'menu.trash': 'Move to Trash',
    'menu.terminal': 'Open in Terminal',
    'menu.find': 'Find',
    'menu.edit': 'Edit',
    'menu.cut': 'Cut',
    'menu.copy': 'Copy',
    'menu.paste': 'Paste Item',
    'menu.selectall': 'Select All',
    'menu.pathbar': 'Show/Hide Path Bar',
    'menu.statusbar': 'Show/Hide Status Bar',
    'date.today': 'Today at %@',
    'date.yesterday': 'Yesterday at %@',
    'menu.view': 'View',
    'menu.asicons': 'as Icons',
    'menu.aslist': 'as List',
    'menu.hidden': 'Show Hidden Files',
    'menu.reload': 'Reload',
    'menu.go': 'Go',
    'menu.back': 'Back',
    'menu.forward': 'Forward',
    'menu.enclosing': 'Enclosing Folder',
    'menu.gotofolder': 'Go to Folder…',
    'menu.window': 'Window',
    'menu.minimize': 'Minimize',
    'panel.open': 'Open',
    'panel.save': 'Save',
    'panel.saveas': 'Save As:',
    'panel.untitled': 'Untitled',
    'panel.cancel': 'Cancel',
    'panel.savebutton': 'Save',
    'panel.openbutton': 'Open',
    'panel.exists': '“%@” already exists. Do you want to replace it?',
    'panel.existstext': 'A file with the same name is already in the folder “%@”. Replacing it overwrites its contents.',
    'panel.replace': 'Replace',
    'panel.go': 'Go',
    'panel.exists': '“%@” already exists. Do you want to replace it?',
    'panel.existstext': 'A file with the same name is already in the folder “%@”. Replacing it overwrites its contents.',
    'panel.replace': 'Replace',
}

def tables():
    """Sprache -> Texte: die Übersetzungen stehen in pd26/l10n/<lang>.strings unter dem englischen Text ("Fundus|…", wo Fundus eigene braucht)"""
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'pd26', 'l10n')); sys.dont_write_bytecode = True
    import l10n
    out = {'en': dict(T)}
    for lang in l10n.languages():
        t = l10n.read(lang)
        out[lang] = {k: t.get('Fundus|' + k, t.get('Fundus|' + en, t.get(en, en))) for k, en in T.items()} if lang != 'en' else dict(T)
    return out

def main(res):
    out = tables()
    for lang, texts in out.items():
        d = os.path.join(res, f'{lang}.lproj')
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, 'Localizable.strings'), 'wb') as f:
            plistlib.dump(texts, f)
    print(len(T), 'Texte in', len(out), 'Sprachen')

if __name__ == '__main__':
    main(sys.argv[1])
