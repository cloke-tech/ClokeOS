#!/bin/bash
# ClokeOS auf PureDarwin 26.5: Release-Image für x86_64 bauen (docs/pd26.md, "Release").
#   pd26/release.sh [ausgabeordner]     Standard: ~/ClokeOS-work/dist/pd26-<version>
# Das Image ist Live-System und Installer zugleich: es startet ohne Anmeldung mit „ClokeOS installieren“ (pdinstall),
# das installierte System zeigt beim ersten Start den Einrichtungsassistenten.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
base="${CLOKEOS_PD26_BASE:-$HOME/ClokeOS-work/download/pd-2026.12/puredarwin-wayland-2026.12.20261212.1945.24f0058-x86_64.img}"
version=4.0
out="${1:-$HOME/ClokeOS-work/dist/pd26-$version}"
mkdir -p "$out"
img="$out/clokeos-$version-x86_64.img"
upd="$out/clokeos-$version-update-x86_64.tar.xz"
CLOKEOS_INSTALL_MEDIA=1 CLOKEOS_UPDATE_TAR="$upd" "$here/build.sh" "$base" "$img"
# Kernel Collection mit ClokeOS-Korrekturen (pd26/kernel.sh, Touchpad). Nur auf Wunsch:
# in der VM startet er, auf echter Hardware ist er noch ungeprüft (docs/pd26.md)
if [ -n "${CLOKEOS_KERNEL:-}" ]; then
  echo "Kernel"
  # ohne die Diagnose des WLAN-Treibers
  CLOKEOS_WIFI_DEBUG="${CLOKEOS_WIFI_DEBUG:-0}" "$here/kernel.sh" "$out/kernel" | tail -1
  mcopy -o -i "$img@@1048576" "$out/kernel" ::/EFI/BOOT/kernel
  # die Zusatzsammlung (Grafik, Intel-WLAN) muss zu genau diesem Kernel passen
  "$here/inject.sh" "$img" "$out/kernel.aux.kc=/Library/KernelCollections/AuxiliaryKernelExtensions.kc" | tail -1
  rm "$out/kernel" "$out/kernel.aux.kc"
fi

# Pfade des Bauenden raus, Abbruch bei Apple-signiertem Inhalt
python3 "$here/scrub.py" "$img"

echo "Packen"
xz -T0 -6 -k -f "$img"
(cd "$out" && shasum -a 256 "$(basename "$img").xz" > SHA256SUMS)
# Manifest für Softwareupdate und Wiederherstellung (ein Format, Schlüssel update= = Datei-Update des Systembaums)
rawsize=$(xz -l --robot "$upd" | awk '$1 == "totals" { print $5 }')
{
  echo "version=$version"; echo "build=${CLOKEOS_BUILD:-4A1}"; echo "codename=Venus"; echo "arch=x86_64"
  echo "update=$(basename "$upd") $rawsize $(stat -f %z "$upd") $(shasum -a 256 "$upd" | cut -d' ' -f1)"
} > "$out/clokeos-x86_64.txt"
ls -la "$out"
