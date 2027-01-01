#!/bin/bash
# media/media.sh <arch> <ordner>: alles, was nach /Library/ClokeOS/Media kommt: FFmpeg (ffmpeg.sh) und die Disc-Bibliotheken (discs.sh, java.sh, alles einmal
# gebaut), darüber libclmedia, libcldisc für Discs, das Werkzeug cmedia und die kurzen Filme, an denen es die Grafikkarte prüft
#   CLOKEOS_MEDIA   Arbeitsordner    CLOKEOS_VULKAN   Vulkan-Header
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; A="$1"; out="$2"; md="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; ff="$md/ffmpeg-$A" di="$md/disc-$A"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
case $A in arm64) min=11.0;; *) min=10.15;; esac
bash "$here/ffmpeg.sh" $A; bash "$here/discs.sh" $A; bash "$here/java.sh" $A
mkdir -p "$out/test"; cp "$here"/test/* "$out/test/"
rm -rf "$out/Java"; [ ! -d "$di/java" ] || cp -Rp "$di"/java/{*.jar,Jav[a]} "$out/" 2>/dev/null || cp "$di"/java/*.jar "$out/"       # Java-Menüs von Blu-rays (java.sh)
for l in "$ff"/lib/*.dylib "$di"/lib/*.dylib; do case "$(basename "$l")" in *.[0-9].dylib|*.[0-9][0-9].dylib) cp -L "$l" "$out/"; strip -x "$out/$(basename "$l")" 2>/dev/null;; esac; done
cc=(xcrun clang -arch $A -mmacosx-version-min=$min -O2 -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Wno-sign-compare -Wno-deprecated-declarations -fno-stack-check ${CLOKEOS_CFLAGS:-}
  -I"$ff/include" -I"$di/include" -I"${CLOKEOS_VULKAN:-/opt/homebrew/opt/vulkan-headers/include}" -L"$ff/lib")
"${cc[@]}" -dynamiclib -install_name /Library/ClokeOS/Media/libclmedia.dylib "$here"/{clmedia,hardware,tone}.c -lavformat -lavcodec -lavfilter -lswresample -lswscale -lavutil -framework AudioToolbox -framework CoreAudio -o "$out/libclmedia.dylib" & p=$!
"${cc[@]}" -dynamiclib -install_name /Library/ClokeOS/Media/libcldisc.dylib "$here"/disc/{flow,kind,cd,dvd,bluray}.c -lavcodec -lavutil "$di"/lib/*.dylib -framework CoreFoundation -framework IOKit -o "$out/libcldisc.dylib"
wait $p
"${cc[@]}" "$here/cmedia.c" "$out/libclmedia.dylib" -lavformat -lavcodec -lavutil -lz -o "$out/cmedia"
