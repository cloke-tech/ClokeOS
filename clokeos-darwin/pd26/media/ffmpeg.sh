#!/bin/bash
# media/ffmpeg.sh [arch]: die Decoder für Player, Vorschau und Musik: FFmpeg (LGPL-2.1-or-later), ohne GPL-Teile, Encoder, Netzwerk und
# Programme, dazu dav1d (AV1) und dav2d (AV2, ffmpeg-av2.patch). Eigene Bibliotheken unter /Library/ClokeOS/Media, damit sie sich
# austauschen lassen. Hardware: Vulkan Video (AMD, Intel) und VideoToolbox (NVIDIA über PDs pdvideod); beides wird erst zur Laufzeit
# gesucht, ohne passende Karte rechnet die CPU. Von den Filtern ist nur bwdif dabei: er macht aus Halbbildern (DVD, Fernsehen) ganze.
#   CLOKEOS_FFMPEG   Quellen (sonst wird die Fassung unten geholt)    CLOKEOS_MEDIA   Arbeitsordner, Ergebnis in <arch>/
#   CLOKEOS_VULKAN   Vulkan-Header (Homebrew vulkan-headers)
set -euo pipefail
v=9.0.2 sum=8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e
here="$(cd "$(dirname "$0")" && pwd)"
A="${1:-x86_64}"; work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; dl="${CLOKEOS_DOWNLOAD:-$HOME/ClokeOS-work/download}"
src="${CLOKEOS_FFMPEG:-$work/ffmpeg-$v}"; b="$work/build-ffmpeg-$A"; vk="${CLOKEOS_VULKAN:-/opt/homebrew/opt/vulkan-headers/include}"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
[ -f "$vk/vulkan/vulkan.h" ] || { echo "Vulkan-Header fehlen: brew install vulkan-headers" >&2; exit 1; }
if [ ! -f "$src/configure" ]; then
  t="$dl/ffmpeg-9/ffmpeg-$v.tar.xz"; mkdir -p "$dl/ffmpeg-9" "$work"
  [ -f "$t" ] || curl -fsSL -o "$t" "https://ffmpeg.org/releases/ffmpeg-$v.tar.xz"
  echo "$sum  $t" | shasum -a 256 -c - >/dev/null; tar -xf "$t" -C "$work"
  [ ! -f "$here/ffmpeg-av2.patch" ] || patch -s -p1 -d "$src" < "$here/ffmpeg-av2.patch"
fi
for n in dav1d dav2d; do [ -f "$work/dav-$A/lib/lib$n.a" ] || "$here/dav.sh" $n "$A"; done
case $A in arm64) min=11.0 ff=aarch64;; *) min=10.15 ff=x86_64;; esac
mark="$(cat "$0" "$here/dav.sh" "$here"/*.patch | shasum -a 256 | cut -c1-16)"; [ "$(cat "$work/ffmpeg-$A/mark" 2>/dev/null)" != "$mark" ] || exit 0
mkdir -p "$b" "$work/weg"; cd "$b"
# configure probiert xmllint (nur für die Dokumentation); auf manchen Macs bleibt der Aufruf stehen
ln -sf /usr/bin/false "$work/weg/xmllint"; export PATH="$work/weg:$PATH" PKG_CONFIG_PATH="$work/dav-$A/lib/pkgconfig" PKG_CONFIG_LIBDIR="$work/dav-$A/lib/pkgconfig"
av2=(); ! grep -q libdav2d "$src/configure" || av2=(--enable-libdav2d)
hw=; for c in h264 hevc av1 vp9; do hw="$hw,${c}_vulkan,${c}_videotoolbox"; done; for c in mpeg1 mpeg2 mpeg4; do hw="$hw,${c}_videotoolbox"; done
# -fno-stack-check: PDs libSystem kennt ___chkstk_darwin auf arm64 nicht
[ "$(cat mark 2>/dev/null)" = "$mark" ] || "$src/configure" --prefix="$work/ffmpeg-$A" --install-name-dir=/Library/ClokeOS/Media --arch=$ff --target-os=darwin --enable-cross-compile --pkg-config=pkg-config \
  --cc="$(xcrun --find clang) -arch $A -isysroot $(xcrun --show-sdk-path)" --extra-cflags="-mmacosx-version-min=$min -fno-stack-check -I$vk" --extra-ldflags="-mmacosx-version-min=$min" \
  --enable-shared --disable-static --disable-programs --disable-doc --disable-debug --disable-autodetect --enable-zlib --enable-libdav1d ${av2[@]+"${av2[@]}"} --enable-vulkan --enable-videotoolbox \
  --disable-avdevice --disable-filters --enable-filter=bwdif --disable-network --disable-encoders --disable-muxers --disable-hwaccels --enable-hwaccel="${hw#,}" --disable-protocols --enable-protocol=file > configure.log
echo "$mark" > mark
make -j"${JOBS:-6}" > make.log 2>&1; make install > /dev/null; echo "$mark" > "$work/ffmpeg-$A/mark"
echo "FFmpeg $v $A: $(ls "$work/ffmpeg-$A/lib"/*.dylib | wc -l | tr -d ' ') Dateien, $(du -shL "$work/ffmpeg-$A/lib" | cut -f1)"
