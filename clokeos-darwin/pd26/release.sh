#!/bin/bash
# ClokeOS auf PureDarwin 26.5: Release-Image für x86_64 bauen (docs/pd26.md, "Release").
#   pd26/release.sh [ausgabeordner]     Standard: ~/ClokeOS-work/dist/pd26-<version>
# Das Image ist Live-System und Installer zugleich: es startet ohne Anmeldung mit „ClokeOS installieren“ (pdinstall),
# das installierte System zeigt beim ersten Start den Einrichtungsassistenten.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
base="${CLOKEOS_PD26_BASE:-$HOME/ClokeOS-work/download/pd-2026.12/puredarwin-wayland-2026.12.20261212.1945.24f0058-x86_64.img}"
version=4.0
export CLOKEOS_BUILD="${CLOKEOS_BUILD:-4A2}"   # zählt mit jedem veröffentlichten Bau weiter, clokeos-update vergleicht damit
out="${1:-$HOME/ClokeOS-work/dist/pd26-$version}"
mkdir -p "$out"
img="$out/clokeos-$version-x86_64.img"
upd="$out/clokeos-$version-update-x86_64.tar.xz"
# PureDarwins Basisabbild darf gepackt daliegen
[ -f "$base" ] || { [ -f "$base.zst" ] && echo "Basis entpacken" && zstd -q -d "$base.zst" -o "$base"; } || { echo "Basisabbild fehlt: $base" >&2; exit 1; }
# Kernel und Zusatztreiber mit ClokeOS' Korrekturen (Touchpad, WLAN, Grafik, NVIDIA)
echo "Kernel"
"$here/kernel.sh" "$out/kernel" | tail -1
CLOKEOS_KERNEL="$out/kernel" CLOKEOS_INSTALL_MEDIA=1 CLOKEOS_UPDATE_TAR="$upd" "$here/build.sh" "$base" "$img" 2>&1 | tee "$out/build.log"
# build.sh lässt Teile aus, deren Quellen fehlen; ein Release darf nicht unvollständig werden
if grep -q 'übersprungen' "$out/build.log"; then echo "Release unvollständig: $(grep 'übersprungen' "$out/build.log" | head -3)" >&2; exit 1; fi
rm "$out/build.log"
rm "$out/kernel" "$out/kernel.aux.kc"

# Pfade des Bauenden raus, Abbruch bei Apple-signiertem Inhalt
python3 "$here/scrub.py" "$img"

echo "Packen"
xz -T0 -6 -k -f "$img"
# FFmpeg steht unter der LGPL, MuPDF unter der AGPL: die Quelltexte liegen neben dem Abbild, eigene Änderungen stehen im Repository
dl="${CLOKEOS_DOWNLOAD:-$HOME/ClokeOS-work/download}"; src=(ffmpeg-9/ffmpeg-9.0.2.tar.xz dav1d/dav1d-1.5.4.tar.xz dav2d/dav2d-0.0.1.tar.bz2 mupdf/mupdf-1.28.1-source.tar.gz
  libdvdread/libdvdread-7.1.1.tar.xz libdvdnav/libdvdnav-7.0.0.tar.xz libudfread/libudfread-1.2.0.tar.xz libbluray/libbluray-1.5.0.tar.xz)
for f in "${src[@]}"; do cp "$dl/$f" "$out/"; done
(cd "$out" && shasum -a 256 "$(basename "$img").xz" "$(basename "$upd")" "${src[@]##*/}" > SHA256SUMS)
# Manifest für Softwareupdate (Schlüssel update= = Datei-Update des Systembaums). clokeos-<arch>.txt gehört ClokeOS 3.0: dessen
# Online-Installer und Wiederherstellung holen damit ihre Dateien aus dem neuesten Release, sie liegen deshalb weiter bei
rawsize=$(xz -l --robot "$upd" | awk '$1 == "totals" { print $5 }')
{
  echo "version=$version"; echo "build=$CLOKEOS_BUILD"; echo "codename=Venus"; echo "arch=x86_64"
  echo "update=$(basename "$upd") $rawsize $(stat -f %z "$upd") $(shasum -a 256 "$upd" | cut -d' ' -f1)"
} > "$out/clokeos4-x86_64.txt"
ls -la "$out"
