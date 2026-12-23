#!/bin/bash
# Baut tux-input (Gamepads für Linux-Programme) und vpad (simulierter Gamepad für Tests), x86_64 + arm64.
#   tux/input/build.sh <Zielordner>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; out="${1:?Zielordner}"; mkdir -p "$out"
CC=(clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -Wall -Wno-deprecated-declarations -fno-stack-check -Wl,-no_fixup_chains
    -ffile-prefix-map="$here/"= -framework IOKit -framework CoreFoundation)
"${CC[@]}" -o "$out/tux-input" "$here/tux-input.c"
"${CC[@]}" -o "$out/vpad" "$here/vpad.c"
# tux-input soll auch laufen, wenn loginwindow dem Kern keinen Benutzer gemeldet hat (root-Sitzung, älteres Image)
codesign -f -s - --entitlements "$here/tux-input.entitlements" "$out/tux-input"
codesign -f -s - --entitlements "$here/vpad.entitlements" "$out/vpad"
echo "$out/tux-input $out/vpad"
