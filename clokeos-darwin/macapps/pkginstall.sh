#!/bin/bash
# Baut clokeos-pkginstall (macapps/pkginstall.c) für ClokeOS.
#
#   macapps/pkginstall.sh                        x86_64, nach ~/ClokeOS-work/out/macapps/root/usr/sbin/
#   CLOKEOS_ARCH=arm64 macapps/pkginstall.sh     arm64, nach ~/ClokeOS-work/out/macapps-arm64/root/usr/sbin/
#   macapps/pkginstall.sh host <ziel>            für den Mac, auf dem gebaut wird (Tests)
#
# Braucht libSystem und libz (beide in PureDarwin); xz und bzip2 kommen statisch aus pd26/archive/libs.sh. Für PureDarwin 26.5 baut
# pd26/macsys.sh dieselbe Quelle. Prüfen: macapps/pkginstall-test.sh <programm> <arbeitsordner>
set -euo pipefail
source "$(dirname "$0")/../config.sh"
M="$HERE/macapps"
SDK="$(xcrun --show-sdk-path)"
if [ "${1:-}" = host ]; then
  ar="$("$HERE/pd26/archive/libs.sh" "$(uname -m)")"
  clang -O2 -Wall -Wno-parentheses -isysroot "$SDK" -I"$ar/include" -o "$2" "$M/pkginstall.c" "$ar"/lib/lib{lzma,bz2}.a -lz
  echo "Fertig: $2"; exit 0
fi
out="$WORK/out/macapps"; extra=()
[ "$CLOKE_ARCH" = arm64 ] && { out="$WORK/out/macapps-arm64"; extra=(-fno-stack-check -Wl,-no_fixup_chains "$HERE/libcompat/chkstk.S"); }   # bzip2 braucht ___chkstk_darwin
pd="$out/pdlibs"
[ -f "$pd/usr/lib/libz.1.dylib" ] || { echo "Fehlt: $pd/usr/lib/libz.1.dylib (zuerst macapps/foundation.sh)" >&2; exit 1; }
mkdir -p "$out/root/usr/sbin"; rm -f "$out/root/usr/sbin/clokeos-pkginstall"
ar="$("$HERE/pd26/archive/libs.sh" "$CLOKE_ARCH")"
clang -target "$CLOKE_ARCH-apple-macos11.0" -isysroot "$SDK" -O2 -Wall -Wno-parentheses ${extra[@]+"${extra[@]}"} \
  -nostdlib -Wl,-platform_version,macos,11.0,11.5 -Wl,-syslibroot,"$pd" \
  -o "$out/root/usr/sbin/clokeos-pkginstall" "$M/pkginstall.c" "$ar"/lib/lib{lzma,bz2}.a "$pd/usr/lib/libSystem.B.dylib" "$pd/usr/lib/libz.1.dylib" -I"$ar/include" -I"$SDK/usr/include" 2>&1 | grep -v '^ld: warning' || true
[ -x "$out/root/usr/sbin/clokeos-pkginstall" ] || exit 1
echo "Fertig: $out/root/usr/sbin/clokeos-pkginstall"
