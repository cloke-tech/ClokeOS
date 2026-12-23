#!/bin/bash
# Zeichnet den Symbolsatz von ClokeOS (clicons.py -> clicon.m) in einen Ordner:
#   pd26/icons/build.sh <ausgabeordner>
#     apps, apps-dark, apps-clear, apps-mono   Programme in den vier Stilen (256)
#     items                                    Ordner, Dateien, Laufwerke, Papierkorb, Hinweise (256)
#     pictures                                 Benutzerbilder (256, randlos)
# Rechnet nur, wenn sich eine Quelle geändert hat; fertige Sätze liegen unter ~/ClokeOS-work/out/clicons/<prüfsumme>.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$1"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
key=$(cat "$here/clicon.m" "$here/clicons.py" "$here/../glass/cl_symbols.h" | shasum -a 256 | cut -c1-16)
store="$HOME/ClokeOS-work/out/clicons/$key"
if [ ! -f "$store/ok" ]; then
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/clicons.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
  xcrun clang -O2 -fobjc-arc -Wall -Wno-deprecated-declarations "$here/clicon.m" -framework AppKit -o "$tmp/clicon"
  python3 "$here/clicons.py" "$tmp/all.json" >/dev/null
  # vier Teile zugleich: jedes Symbol steht für sich
  python3 - "$tmp" <<'P'
import json, sys
a = json.load(open(sys.argv[1] + '/all.json'))
for i in range(4):
    json.dump(a[i::4], open('%s/%d.json' % (sys.argv[1], i), 'w'))
P
  mkdir -p "$store"; pids=()
  for i in 0 1 2 3; do "$tmp/clicon" "$tmp/$i.json" "$store" >/dev/null & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p"; done
  : > "$store/ok"
fi
rm -rf "$out"; mkdir -p "$out"
for d in apps apps-dark apps-clear apps-mono items pictures; do cp -R "$store/$d" "$out/$d"; done
echo "$(find "$out" -name '*.png' | wc -l | tr -d ' ') Symbole in $out"
