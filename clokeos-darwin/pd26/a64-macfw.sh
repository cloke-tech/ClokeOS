#!/bin/bash
# Sammelt die arm64-Fassung der Mac-Frameworks für a64run (arm64-Cocoa-Programme auf x86_64, docs/pd26.md):
# Darlings Frameworks (macapps/install.sh für arm64) und alle Bibliotheken aus dem arm64-Image von PureDarwin 26.5, die sie brauchen.
#
#   pd26/a64-macfw.sh <arm64-basisimage> <zielordner>     (wird im Image zu /Library/ClokeOS/arm64)
#
# Die Frameworks baut macapps/install.sh aus dem aktuellen Quellstand (nur Geändertes neu). A64_MACFW nennt einen fertigen Ordner. Ohne
# Darling-Quellen gilt die Ablage des letzten arm64-Baus (pd26/build.sh); sie kann älter sein als der Quellstand. Aus ihr kommt auch das
# Swift-Foundation-Overlay, wenn swift/pd26-overlay.sh hier nicht gebaut wurde.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
arm="$1" out="$2"
mac="${A64_MACFW:-}"
work="${CLOKEOS_WORK:-$HOME/ClokeOS-work}"
old=; for d in "$work" "$HOME/ClokeOS-work"; do
  if [ -d "$d/pd26/stage-arm64/mac/Library/ClokeOS/MacFrameworks/AppKit.framework" ]; then old="$d/pd26/stage-arm64/mac"; break; fi
done
if [ -z "$mac" ]; then
  mac="$(dirname "$out")/mac-arm64"; rm -rf "$mac"
  CLOKEOS_ARCH=arm64 CLOKEOS_PD26_BASE="$arm" "$top/macapps/install.sh" "$mac" | tail -1
  if [ ! -d "$mac/Library/ClokeOS/MacFrameworks/AppKit.framework" ]; then
    [ -n "$old" ] || { echo "a64-macfw: keine arm64-Frameworks" >&2; exit 1; }
    echo "a64-macfw: Frameworks aus der Ablage $old" >&2; mac="$old"
  elif [ ! -d "$mac/usr/lib/sov" ] && [ -n "$old" ] && [ -d "$old/usr/lib/sov" ]; then
    mkdir -p "$mac/usr/lib/swift"; cp -R "$old/usr/lib/sov" "$mac/usr/lib/"; cp "$old"/usr/lib/swift/*.dylib "$mac/usr/lib/swift/"
    f="$mac/Library/ClokeOS/MacFrameworks/Foundation.framework/Versions/C/Foundation"
    for o in fo fo2; do   # wie in macapps/install.sh
      python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import swiftov; swiftov.add_reexport(*sys.argv[2:])' \
        "$top/macapps/stubgen" "$f" "/usr/lib/sov/$o.dylib" arm64
    done
    codesign -f -s - "$f" 2>/dev/null
  fi
fi
export CLOKEOS_ARCH=arm64 CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
read -r s _ < <(gpt_part "$arm" "$GUID_LINUX_FS"); fs="$arm?offset=$((s * 512))"
mkdir -p "$out/usr/lib" "$out/Library/ClokeOS"; rm -rf "$out/usr/lib/swift"   # rdump legt swift selbst an
rsync -a --exclude '._*' --exclude .DS_Store "$mac/Library/ClokeOS/MacFrameworks" "$mac/Library/ClokeOS/MacLibs" "$out/Library/ClokeOS/"
# C-Bibliotheken, Swift-Foundation-Overlay und fehlende Swift-Module, dieselbe Auswahl wie in pd26/build.sh
for f in "$mac/usr/lib"/lib{sqlite3,xml2,xml2.2,bz2,bz2.1.0,pcre,pcre.0,xar,xar.1}.dylib "$mac/usr/lib/sov"; do
  if [ -e "$f" ]; then rsync -a --exclude '._*' "$f" "$out/usr/lib/"; fi
done
# Swift-Laufzeit komplett, weil Programme sie direkt linken; fehlende Module aus dem Overlay darüber
"$DEBUGFS" -R "rdump /usr/lib/swift $out/usr/lib" "$fs" >/dev/null 2>&1 || true
if [ -s "$out/usr/lib/swift/libswiftCore.dylib" ]; then
  find "$out/usr/lib/swift" -mindepth 1 -maxdepth 1 ! -name '*.dylib' -exec rm -rf {} +
else echo "a64-macfw: keine Swift-Laufzeit im arm64-Image, Swift-Programme laufen nicht" >&2; fi
mkdir -p "$out/usr/lib/swift"
for l in Synchronization Observation _StringProcessing _RegexParser RegexBuilder CompatibilitySpan; do
  f="$mac/usr/lib/swift/libswift$l.dylib"; if [ -f "$f" ]; then cp "$f" "$out/usr/lib/swift/"; fi
done
macho() { [ "$(head -c 4 "$1" | xxd -p)" = cffaedfe ] || [ "$(head -c 4 "$1" | xxd -p)" = cafebabe ]; }
needs() { # /usr/lib-Verweise aller Mach-O-Dateien unter $@
  local f
  find "$@" -type f | while IFS= read -r f; do if macho "$f"; then otool -arch arm64 -L "$f" 2>/dev/null | awk 'NR > 1 && $1 ~ /^\/usr\/lib\// { print $1 }'; fi; done | sort -u
}
missing=
fetch() { # Datei aus dem Image holen, symbolische Links als Links
  local l="$1" t
  [ -e "$out$l" ] || [ -L "$out$l" ] && return 0
  mkdir -p "$out$(dirname "$l")"
  t=$("$DEBUGFS" -R "stat $l" "$fs" 2>/dev/null | sed -n 's/.*Fast link dest: "\(.*\)".*/\1/p')
  if [ -n "$t" ]; then
    case "$t" in /*) fetch "$t"; t="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], os.path.dirname(sys.argv[2])))' "$t" "$l")" ;; *) fetch "$(dirname "$l")/$t" ;; esac
    ln -s "$t" "$out$l"
  else
    "$DEBUGFS" -R "dump $l $out$l" "$fs" >/dev/null 2>&1 || true
    [ -s "$out$l" ] || { rm -f "$out$l"; case " $missing " in *" $l "*) ;; *) missing="$missing $l" ;; esac; }
  fi
}
# UIKit und QuartzCore für iOS-Programme (docs/ios-apps.md), gegen dieselben Frameworks gebaut; CLOKEOS_NO_IOS=1 lässt sie weg
if [ -z "${CLOKEOS_NO_IOS:-}" ]; then
  "$top/ios/build.sh" > "$(dirname "$out")/ios-arm64.log" 2>&1 || { tail -20 "$(dirname "$out")/ios-arm64.log" >&2; exit 1; }
  cp -R "$work/out/ios-arm64/IOSFrameworks" "$out/Library/ClokeOS/"
fi
# WS.backend lädt libwayland mit dlopen
for l in /usr/lib/libwayland-client.0.dylib /usr/lib/libwayland-cursor.0.dylib /usr/lib/libFoundation.dylib /usr/lib/libCoreFoundation.dylib; do fetch "$l"; done
n=-1
while c=$(find "$out/usr/lib" | wc -l); [ "$c" != "$n" ]; do
  n=$c; for l in $(needs "$out/Library" "$out/usr/lib"); do fetch "$l"; done
done
if [ -z "${CLOKEOS_NO_IOS:-}" ]; then   # erst jetzt: ihre eigenen Namen (/usr/lib/libobjc.I.dylib ...) gibt es im arm64-Image nicht
  cp -R "$work/out/ios-arm64/IOSLibs" "$out/Library/ClokeOS/"
  [ -n "${CLOKEOS_IOS_SYMBOLS:-}" ] || strip -x "$out"/Library/ClokeOS/IOSFrameworks/*.framework/{UIKit,QuartzCore,UIKitHost} "$out"/Library/ClokeOS/IOSLibs/*.dylib 2>/dev/null || true
fi
for f in "$out/usr/lib/swift"/*.dylib; do  # isa-Maske wie im arm64-Image (pd26/build.sh)
  if python3 -I "$here/arm64/isamask.py" "$f" | grep -q "^ *[1-9]"; then codesign -f -s - "$f" 2>/dev/null; fi
done
[ -z "$missing" ] || echo "a64-macfw: nicht im arm64-Image:$missing" >&2
# keine Apple-Binärdateien ins Image
bad=$(find "$out/Library" "$out/usr/lib" -type f | while IFS= read -r f; do if macho "$f" && codesign -dvv "$f" 2>&1 | grep -q "^Authority=.*Apple"; then echo "$f"; fi; done)
[ -z "$bad" ] || { echo "a64-macfw: von Apple signiert: $bad" >&2; exit 1; }
du -sh "$out" | cut -f1
