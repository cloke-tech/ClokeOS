#!/bin/bash
# MacLibs: Kopien von PureDarwins Swift-Bibliotheken für Mac-Programme (DYLD_LIBRARY_PATH=/Library/ClokeOS/MacLibs). Die Originale
# unter /usr/lib/swift bleiben unberührt. Zwei Fälle:
#  * Bibliotheken ohne Foundation bekommen zusätzlich einen Re-Export von /usr/lib/sov/<n>.dylib (Symbole aus Apples neuerem Swift,
#    die hier fehlen, als Trap-Marken).
#  * Was an PureDarwins Foundation hängt (libswiftFoundation, libswiftUniformTypeIdentifiers …), passt nicht zu Darlings Foundation,
#    mit der Mac-Programme laufen, und dyld bricht beim Start ab. Dafür gilt der Stub aus der Stage, sonst eine leere Bibliothek; die
#    Swift-Symbole von Foundation kommen aus unserem Foundation.framework.
#
#   macapps/maclibs.sh <pd-image> <stage>     nach macapps/install.sh; nach jedem Wechsel des Basisabbilds neu
set -euo pipefail
cd "$(dirname "$0")/.."
source ./config.sh
img=${1:?Image fehlt}; stage=${2:?Stage fehlt}
imports="$WORK/out/stubgen/imports.json"
[ -f "$imports" ] || { echo "keine Importliste ($imports), erst macapps/stubs.sh" >&2; exit 1; }
part="$img?offset=$(( $(gpt_part "$img" "$GUID_LINUX_FS" | cut -d' ' -f1) * 512 ))"
arch=$([ "$CLOKE_ARCH" = arm64 ] && echo arm64 || echo x86_64)
out="$stage/Library/ClokeOS/MacLibs"; mkdir -p "$out"
tmp=$(mktemp -d); trap 'rm -rf "${tmp:?}"' EXIT
"$DEBUGFS" -R "rdump /usr/lib/swift $tmp" "$part" 2>/dev/null
[ -s "$tmp/swift/libswiftCore.dylib" ] || { echo "FEHLER: /usr/lib/swift nicht im Image" >&2; exit 1; }
rm -f "$out"/libswift*.dylib "$out"/libFoundationEssentials.dylib

# Welche Bibliotheken hängen (auch über andere) an PureDarwins Foundation?
python3 -I - "$tmp/swift" > "$tmp/pdf" <<'PY'
import glob, os, subprocess, sys
libs = {}
for f in glob.glob(sys.argv[1] + '/*.dylib'):
    if not os.path.islink(f):
        o = subprocess.run(['otool', '-L', f], capture_output=True, text=True).stdout.splitlines()[1:]
        libs[os.path.basename(f)] = {os.path.basename(l.split(' (')[0].strip()) for l in o} - {os.path.basename(f)}
pdf = {'libFoundation.dylib', 'libFoundationEssentials.dylib'}
while True:
    neu = {n for n, d in libs.items() if n not in pdf and d & pdf}
    if not neu: break
    pdf |= neu
print('\n'.join(sorted(n for n in libs if n in pdf)))
PY
e=0; s=0
while read -r f; do
  if [ -f "$stage/usr/lib/swift/$f" ]; then cp "$stage/usr/lib/swift/$f" "$out/$f"; s=$((s + 1)); continue; fi
  echo "" | clang -arch "$arch" -mmacosx-version-min=11.0 -dynamiclib -x c - -o "$out/$f" -install_name "/usr/lib/swift/$f" \
    -compatibility_version 1.0 -current_version 1.0
  e=$((e + 1))
done < "$tmp/pdf"

n=0
while read -r idx name; do
  [ -f "$stage/usr/lib/sov/$idx.dylib" ] && [ -f "$tmp/swift/$name.dylib" ] && [ ! -e "$out/$name.dylib" ] || continue
  cp "$tmp/swift/$name.dylib" "$out/$name.dylib"; chmod 755 "$out/$name.dylib"
  r=$(python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import swiftov; print(swiftov.add_reexport(*sys.argv[2:]))' \
    macapps/stubgen "$out/$name.dylib" "/usr/lib/sov/$idx.dylib" "$arch")
  [ "$r" = ok ] || { echo "FEHLER: $name: $r" >&2; exit 1; }
  n=$((n + 1))
done < <(python3 -I -c 'import json, sys
for i, n in enumerate(sorted(json.load(open(sys.argv[1])))):
    if n.startswith("libswift"): print(i, n)' "$imports")
[ "$n" -gt 0 ] || { echo "FEHLER: keine Bibliothek gefunden" >&2; exit 1; }
echo "MacLibs: $n mit Re-Export, $s Stubs, $e leere in $out"
