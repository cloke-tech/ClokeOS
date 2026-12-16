#!/bin/bash
# Baut das Foundation-Swift-Overlay für ClokeOS auf PureDarwin 26.5 (x86_64 oder arm64, aus SWIFT_ARCH oder dem Image-Namen):
# combine.dylib, fo.dylib und fo2.dylib nach <Swift-Ordner>/run-<arch>, gelinkt gegen PureDarwins eigene Swift-Laufzeit (/usr/lib/swift des Basis-Images: libswiftCore,
# _Concurrency, Darwin, Dispatch, ObjectiveC, gleiche Installnamen). Danach legt macapps/install.sh die drei Dateien nach /usr/lib/sov
# und trägt in Darlings Foundation die Re-Exporte ein; pd26/build.sh spielt beides ins Image (docs/pd26.md, "Mac apps on PD 26.5").
#
#   swift/pd26-overlay.sh <puredarwin-wayland-…-x86_64.img> [Swift-Ordner] [Ordner mit den FoundationEssentials-Objekten]
#
# Standard: Swift-Ordner $CLOKEOS_WORK/swiftsrc. Voraussetzungen dort: swift/utils/gyb.py (Klon aus swift/build.sh, ein Link genügt),
# combine/OpenCombine (swift/combine.sh klont es), und FoundationEssentials für x86_64 aus `SWIFT_ARCH=x86_64 swift/foundation.sh`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../config.sh" > /dev/null
img="$1"
sw="${2:-$WORK/swiftsrc}"
a="${SWIFT_ARCH:-}"; [ -n "$a" ] || case "$img" in *arm64*) a=arm64 ;; *) a=x86_64 ;; esac
fb="${3:-$WORK/swift-foundation-build/swift-foundation/.build/release}"
rt="$sw/pd26-swift-$a"   # PureDarwins /usr/lib/swift, nur zum Linken
if [ ! -f "$rt/libswiftCore.dylib" ]; then
  read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
  mkdir -p "$rt"
  "$DEBUGFS" -R "rdump /usr/lib/swift $rt" "$img?offset=$((s * 512))" > /dev/null 2>&1
  mv "$rt"/swift/*.dylib "$rt/" && rmdir "$rt/swift"
  [ -f "$rt/libswiftCore.dylib" ] || { echo "keine Swift-Laufzeit in $img" >&2; exit 1; }
fi
export SWIFT_ARCH="$a" SWIFT_RT="$rt"
"$here/combine.sh" "$sw" 2>&1 | grep -E " error|Stack dump|combine.dylib$" || true
"$here/foundation-overlay.sh" "$sw" "$fb" | tail -1
"$here/foundation-objc.sh" "$sw" "$fb" | tail -1
ls -l "$sw/run-$a"/{combine,fo,fo2}.dylib
