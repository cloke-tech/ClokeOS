#!/bin/bash
# Baut tux (Linux-Programme auf ClokeOS) für Darwin 20 (macOS 11) auf x86_64 oder arm64.
#
#   tux/build.sh <x86_64|arm64>      Ergebnis: $WORK/out/tux-<arch>/tux
#
# -fno-stack-check: PureDarwins libSystem hat kein ___chkstk_darwin. Am Ende werden die Symbole mit
# `nm -u` aufgelistet, damit man sie mit den Exporten der libSystem im Gast vergleichen kann.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
arch="${1:?x86_64 oder arm64}"
export CLOKEOS_ARCH="$arch" CLOKEOS_FLAVOR=desktop
source "$here/config.sh"
need "$DEBUGFS" clang xcrun
out="$WORK/out/tux-$arch"
mkdir -p "$out"

# Gelinkt wird gegen die libSystem aus dem PureDarwin-Image (wie tools/build.sh), damit jedes Symbol, das
# tux braucht, im Gast auch da ist; ohne -no_fixup_chains fände dyld im Gast die Bindungen nicht.
# TUX_PD_IMG wählt ein anderes Basis-Image (PureDarwin 26.5: pd26/tux.sh), sonst das aus config.sh.
img="${TUX_PD_IMG:-$PD_IMG}"
if [ -n "${TUX_PD_IMG:-}" ]; then
  libs="$WORK/sysroot/tools-$CLOKE_ARCH-$(basename "$img" .img)"
  out="$WORK/out/tux-$arch-$(basename "$img" .img | cut -d- -f1-3)"; mkdir -p "$out"
else
  libs="$WORK/sysroot/tools-$CLOKE_ARCH-${PD_SHA256:0:12}"
fi
if [ ! -f "$libs/.fertig" ]; then
  read -r root_start _ < <(gpt_part "$img" "$GUID_LINUX_FS")
  fs="$img?offset=$((root_start * 512))"
  rm -rf "$libs"
  mkdir -p "$libs"
  for f in /usr/lib/libSystem.B.dylib /usr/lib/libIOKitCF.dylib /usr/lib/libCoreFoundation.dylib; do
    "$DEBUGFS" -R "dump $f $libs/$(basename "$f")" "$fs" >/dev/null 2>&1 || true
    [ -s "$libs/$(basename "$f")" ] || { echo "Nicht aus dem Image geholt: $f" >&2; exit 1; }
  done
  touch "$libs/.fertig"
fi
target=x86_64-apple-macos11.0
[ "$arch" = arm64 ] && target=arm64-apple-macos11.0
# x86_64: wenig Platz ab Adresse 0 (kleine Seite 0), damit Linux-Programme mit Adressen unter 4 GiB laden können
extra=()
[ "$arch" = x86_64 ] && extra=(-Wl,-pagezero_size,0x1000 -Wl,-no_pie)
cd "$here/tux"
clang -target "$target" -isysroot "$(xcrun --show-sdk-path)" -std=gnu11 -O2 -fno-stack-check -Wall -Wno-unused-function \
  -Wno-deprecated-declarations -nostdlib -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains ${extra[@]+"${extra[@]}"} \
  -o "$out/tux" tux.c sys.c sig.c thr.c fdx.c sock.c proc.c inotify.c vfork.c gs.c input.c gpu.c "$libs/libSystem.B.dylib"
strip -x "$out/tux" 2>/dev/null || true
# tux-low: dasselbe Programm für Androids ART (docs/android-apps.md), mit Echtzeitsignalen und dem Registerstand für Signal-Handler.
# Auf arm64 dazu mit freiem Speicher unter 4 GiB und 4-KiB-Seiten; ein Kernel ohne pd26/arm64/lowmem.py beendet es dort sofort
# mit SIGKILL. x86_64 hat den Platz ohnehin.
clang -target "$target" -isysroot "$(xcrun --show-sdk-path)" -std=gnu11 -O2 -fno-stack-check -Wall -Wno-unused-function -DTUX_LOW \
  -Wno-deprecated-declarations -nostdlib -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains ${extra[@]+"${extra[@]}"} \
  -o "$out/tux-low" page4k.c tux.c sys.c sig.c thr.c fdx.c sock.c proc.c inotify.c vfork.c gs.c input.c gpu.c "$libs/libSystem.B.dylib"
strip -x "$out/tux-low" 2>/dev/null || true
if [ "$arch" = arm64 ]; then
  # Seite 0 wird erst nach dem Binden verkleinert: Mit -pagezero_size läge das Programm selbst im freien Bereich, und -segaddr
  # scheitert in ld an den Thread-Variablen.
  python3 - "$out/tux-low" <<'PY'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
seg = d.index(b"__PAGEZERO\0") + 24          # segment_command_64: segname[16], vmaddr, vmsize
assert struct.unpack_from("<Q", d, seg)[0] == 1 << 32
struct.pack_into("<Q", d, seg, 0x4000)
open(sys.argv[1], "wb").write(d)
PY
  codesign -f -s - "$out/tux-low" 2>/dev/null
fi
nm -u "$out/tux" | sort > "$out/tux.undefined"
file "$out/tux"
echo "Undefinierte Symbole: $(wc -l < "$out/tux.undefined") ($out/tux.undefined)"
echo "$out/tux"
