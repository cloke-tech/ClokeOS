#!/bin/bash
# ClokeOS auf PureDarwin 26.5 (docs/pd26.md): baut die ClokeOS-Teile auf dem Mac und spielt sie in eine Kopie des
# PureDarwin-Images (wayland, x86_64) ein.
#
#   pd26/build.sh <puredarwin-wayland-...-x86_64.img> <ausgabe.img>
#
# Programme werden mit Apples SDK gebaut: PureDarwins AppKit führt Mac-Programme unverändert aus.
# Was entsteht:
#   Dock (pd26/Dock, ClokeOS-Fassung von PureDarwins Dock, ARC)   -> /System/Library/CoreServices/Dock.app
#   Dock-Symbole im Liquid-Glass-Stil (pd26/icons)                  -> Dock.app/Contents/Resources/<name>.png
#   ClokeOS-Hintergründe (overlay-desktop/Library/ClokeOS/Wallpapers) -> /System/Library/Desktop Pictures/ClokeOS *.jpg
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
base="$1" out="$2"
stage="${CLOKEOS_PD26_STAGE:-$HOME/ClokeOS-work/pd26/stage}"
mkdir -p "$stage/bin"

cc_mac() {   # <ausgabe> <quellen...>: Objective-C mit ARC für x86_64, Mindestsystem 11 wie die übrigen macapps
  local o="$1"; shift
  xcrun clang -arch x86_64 -mmacosx-version-min=11.0 -fobjc-arc -Wno-deprecated-declarations \
    -I"$here/include" -include "$here/include/pdprivate.h" "$@" -framework AppKit -framework Foundation -o "$o"
}

echo "Dock"
cc_mac "$stage/bin/Dock" "$here/Dock/main.m"

echo "Symbole"
rm -rf "$stage/icons"
python3 "$here/icons/make_icons.py" "$stage/icons/svg" >/dev/null
swift "$here/icons/render.swift" "$stage/icons/svg" "$stage/icons/png" 256

echo "Hintergründe"
pics="$stage/pictures"
mkdir -p "$pics"
W="$top/overlay-desktop/Library/ClokeOS/Wallpapers"
conv() { [ -f "$2" ] && [ "$2" -nt "$1" ] || sips -s format jpeg -s formatOptions 88 "$1" --out "$2" >/dev/null; }
conv "$W/light.png" "$pics/ClokeOS Light.jpg"
conv "$W/dark.png" "$pics/ClokeOS Dark.jpg"
for f in "$W"/art[0-9][0-9].png; do n=$(basename "$f" .png); conv "$f" "$pics/ClokeOS Art ${n#art}.jpg"; done

echo "Image"
cp -c "$base" "$out" 2>/dev/null || cp "$base" "$out"
args=("$stage/bin/Dock=/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")
for f in "$stage/icons/png"/*.png; do args+=("$f=/System/Library/CoreServices/Dock.app/Contents/Resources/$(basename "$f")"); done
for f in "$pics"/*.jpg; do args+=("$f=/System/Library/Desktop Pictures/$(basename "$f")"); done
"$here/inject.sh" "$out" "${args[@]}"
