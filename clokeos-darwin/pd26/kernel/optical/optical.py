#!/usr/bin/env python3
# Optische Laufwerke in einen PureDarwin-Checkout einbauen:  optical.py <pd-checkout> [--test]
# Kopiert ClokeOptical und seine Schnittstelle an ihre Plätze und trägt die Kexte in PureDarwins Listen ein, für Intel und
# ARM. PureDarwin baut seine Familien für CD, DVD und Blu-ray zwar, nimmt sie aber nicht in die Startsammlung auf: Es gab
# kein Laufwerk, das sie braucht. Die USB-Treiber ändert kernel/usb-optical.patch.
# --test nimmt das Testlaufwerk mit auf (test/), niemals für ein Release.
# Ein zweiter Lauf ändert nichts mehr.
import pathlib, shutil, sys

here = pathlib.Path(__file__).resolve().parent
pd = pathlib.Path(sys.argv[1]).resolve()
test = '--test' in sys.argv
ext = pd / 'src/Kernel/Extensions'
header = here / 'ClokeSCSICommand.h'
mine = [('ClokeOptical', here / 'ClokeOptical')] + ([('ClokeTestDrive', here / 'test/ClokeTestDrive')] if test else [])
families = ['IOCDStorageFamily', 'IODVDStorageFamily', 'IOBDStorageFamily']

for name, folder in mine:
    shutil.copytree(folder, ext / 'Storage' / name, dirs_exist_ok=True)
    shutil.copy(header, ext / 'Storage' / name)
shutil.copy(header, ext / 'USB/IOUSBFamily/IOUSBMassStorage')
shutil.copy(header, ext / 'USB/RavynXHCIPort')
for f in (here / 'RavynXHCIPort').iterdir():
    shutil.copy(f, ext / 'USB/RavynXHCIPort')


def edit(name, old, new, times=1):
    f = pd / name
    s = f.read_text()
    if s.count(new) == times:
        return
    if s.count(old) != times:
        sys.exit(f'{name}: "{old.strip()[:60]}" steht {s.count(old)}-mal da, erwartet {times}')
    f.write_text(s.replace(old, new))


lists = 'src/Kernel/Extensions/CMakeLists.txt'
line = 'add_subdirectory(Storage/IOBDStorageFamily)\n'
edit(lists, line, line + ''.join(f'add_subdirectory(Storage/{n})\n' for n, _ in mine))
line = 'IODVDStorageFamily.kext IOBDStorageFamily.kext IONVMEFamily.kext'
edit(lists, line, line + ''.join(f' {n}.kext' for n, _ in mine))

# Intel: ein Bau je Kext, dann die Startsammlung in dieser Reihenfolge
line = '    headers = [ "IOCDStorageFamily" "IODVDStorageFamily" "IOStorageFamily" ]; arches = all; }\n'
entry = '  {{ name = "{0}.kext"; dir = "{0}"; headers = [ {1} ]; arches = x86arm; }}\n'
edit('nix/lib/kexts.nix', line, line + ''.join(
    entry.format(n, '"IOBDStorageFamily" "IOCDStorageFamily" "IODVDStorageFamily" "IOStorageFamily"') for n, _ in mine))
line = '  corecrypto = "Core";\n'
edit('nix/lib/kext-groups.nix', line, ''.join(f'  {n} = "Storage";\n' for n, _ in mine) + line)
line = '    "IOStorageFamily.kext"\n'
edit('nix/lib/kc-kexts.nix', line, line + ''.join(f'    "{n}.kext"\n' for n in families + [n for n, _ in mine]))

# ARM: ein Bau für alle Kexte, die Listen stehen darin, was gebaut und was mitgenommen wird
line = '"IODVDStorageFamily.kext" "IOBDStorageFamily.kext" '
edit('nix/arm64.nix', line, line + ''.join(f'"{n}.kext" ' for n, _ in mine) + '"cd9660.kext" ', 2)
line = '    "IOStorageFamily"\n'
edit('nix/pkgs/toolchain/kc-arm64.nix', line, line + ''.join(f'    "{n}"\n' for n in families + [n for n, _ in mine]))
line = '    "msdosfs"\n'
edit('nix/pkgs/toolchain/kc-arm64.nix', line, line + '    "cd9660"\n')
print('Optische Laufwerke: ' + ', '.join(n for n, _ in mine))
