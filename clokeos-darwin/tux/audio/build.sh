#!/bin/bash
# Baut tux-audio (Ton der Linux-Programme an coreaudiod), x86_64 + arm64.
#   tux/audio/build.sh <Zielordner>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; out="${1:?Zielordner}"; mkdir -p "$out"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -Wall -Wno-deprecated-declarations -fno-stack-check -Wl,-no_fixup_chains \
  -ffile-prefix-map="$here/"= -framework AudioToolbox -framework CoreAudio -o "$out/tux-audio" "$here/tux-audio.c"
codesign -f -s - "$out/tux-audio" 2>/dev/null
echo "$out/tux-audio"
