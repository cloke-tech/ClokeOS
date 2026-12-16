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
CLOKEOS_INSTALL_MEDIA=1 "$here/build.sh" "$base" "$img"
# Kernel Collection mit ClokeOS-Korrekturen (pd26/kernel.sh, Touchpad). Nur auf Wunsch: auf der Basis v2026.12
# stürzt der nachgebaute PDACPIPlatform noch beim Start ab (docs/pd26.md)
if [ -n "${CLOKEOS_KERNEL:-}" ]; then
  echo "Kernel"
  "$here/kernel.sh" "$out/kernel" | tail -1
  mcopy -o -i "$img@@1048576" "$out/kernel" ::/EFI/BOOT/kernel
  rm "$out/kernel"
fi

echo "Packen"
xz -T0 -6 -k -f "$img"
(cd "$out" && shasum -a 256 "$(basename "$img").xz" > SHA256SUMS)
ls -la "$out"
