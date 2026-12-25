#!/bin/bash
# media/ffmpeg.sh [arch]: die Decoder für Player, Vorschau und Musik: FFmpeg (LGPL-2.1-or-later), unverändert, ohne GPL-Teile, Encoder,
# Netzwerk und Programme. Eigene Bibliotheken unter /Library/ClokeOS/Media, damit sie sich austauschen lassen.
#   CLOKEOS_FFMPEG   Quellen (sonst wird der Stand unten geholt)    CLOKEOS_MEDIA   Arbeitsordner, Ergebnis in <arch>/
set -euo pipefail
url=https://git.ffmpeg.org/ffmpeg.git commit=b37bf81a7a9782438e4fe06a249329e279694494     # release/6.0 (6.0.2)
A="${1:-x86_64}"; work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; src="${CLOKEOS_FFMPEG:-$work/ffmpeg}"; b="$work/build-$A"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
if [ ! -f "$src/configure" ]; then
  git init -q "$src"; git -C "$src" fetch -q --depth 1 "$url" $commit; git -C "$src" checkout -q FETCH_HEAD
fi
case $A in arm64) min=11.0 ff=aarch64;; *) min=10.15 ff=x86_64;; esac
mkdir -p "$b" "$work/weg"; cd "$b"
# configure probiert xmllint (nur für die Dokumentation); auf manchen Macs bleibt der Aufruf stehen
ln -sf /usr/bin/false "$work/weg/xmllint"; export PATH="$work/weg:$PATH"
# -fno-stack-check: PDs libSystem kennt ___chkstk_darwin auf arm64 nicht
[ -f config.h ] || "$src/configure" --prefix="$work/$A" --install-name-dir=/Library/ClokeOS/Media --arch=$ff --target-os=darwin --enable-cross-compile \
  --cc="$(xcrun --find clang) -arch $A -isysroot $(xcrun --show-sdk-path)" --extra-cflags="-mmacosx-version-min=$min -fno-stack-check" --extra-ldflags="-mmacosx-version-min=$min" \
  --enable-shared --disable-static --disable-programs --disable-doc --disable-debug --disable-autodetect --enable-zlib \
  --disable-avdevice --disable-avfilter --disable-postproc --disable-network --disable-encoders --disable-muxers --disable-hwaccels --disable-protocols --enable-protocol=file > configure.log
make -j"${JOBS:-6}" > make.log 2>&1; make install > /dev/null
echo "FFmpeg $A: $(ls "$work/$A/lib"/*.dylib | wc -l | tr -d ' ') Dateien, $(du -shL "$work/$A/lib" | cut -f1)"
