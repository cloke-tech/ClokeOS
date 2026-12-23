#!/bin/bash
# Baut die iOS-Frameworks für ClokeOS (docs/ios-apps.md): UIKitHost (Fenster, gegen AppKit), QuartzCore und UIKit.
#
#   CLOKEOS_ARCH=arm64 ios/build.sh          nach $CLOKEOS_WORK/out/ios-<arch>/IOSFrameworks
#
# Voraussetzung: macapps/foundation.sh und macapps/appkit.sh für dieselbe Architektur (die Frameworks werden gegen Darlings gelinkt).
# UIKit und QuartzCore werden mit den Headern für iOS übersetzt (ios/testsdk.py, aus den Command Line Tools; Xcode ist nicht nötig),
# laufen aber als macOS-Bibliotheken: PureDarwins Kern beendet Prozesse mit Plattform iOS.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export CLOKEOS_FLAVOR=desktop CLOKEOS_ARCH="${CLOKEOS_ARCH:-arm64}"
source "$here/../config.sh" >/dev/null
A="$CLOKE_ARCH"
sfx=""; [ "$A" = arm64 ] && sfx="-arm64"
mac="$WORK/out/macapps$sfx"; fw="$mac/root/Library/ClokeOS/MacFrameworks"; pd="$mac/pdlibs/usr/lib"
out="$WORK/out/ios-$A"; obj="$out/obj"; dst="$out/IOSFrameworks"; sdk="$WORK/sdk"
[ -f "$fw/AppKit.framework/AppKit" ] || { echo "Fehlt: $fw/AppKit.framework (macapps/appkit.sh)" >&2; exit 1; }
[ -d "$sdk/System" ] || python3 -I "$here/testsdk.py" "$sdk" >/dev/null
mkdir -p "$obj" "$dst"
W=(-Wno-incompatible-sysroot -Wno-deprecated-declarations -Wno-objc-property-implementation -Wno-deprecated-implementations -Wno-incomplete-implementation
   -Wno-protocol -Wno-objc-protocol-method-implementation -Wno-unguarded-availability-new -Wno-nullability-completeness -Wno-nonnull -Wno-arc-performSelector-leaks
   -Wno-objc-designated-initializers -Wno-undeclared-selector -Wno-property-attribute-mismatch -Wno-objc-property-synthesis)
# ohne feste Literale: Darlings CoreFoundation kennt __NSArray0 & Co. nur zum Teil
NOLIT=(-Xclang -fno-constant-nsarray-literals -Xclang -fno-constant-nsdictionary-literals -Xclang -fno-constant-nsnumber-literals)
simu=""; [ "$A" = x86_64 ] && simu="-simulator"
IOS=(clang -target "$A-apple-ios14.0$simu" -isysroot "$sdk" -I"$here/include" -I"$here/QuartzCore" -I"$here/UIKit" -I"$here/host"
     -fobjc-arc -O2 -g0 -fno-stack-check "${NOLIT[@]}" -ffile-prefix-map="$here/"= "${W[@]}")
MAC=(clang -target "$A-apple-macos11.0" -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -I"$here/host" -fobjc-arc -O2 -g0 -fno-stack-check
     "${NOLIT[@]}" -Wno-deprecated-declarations -Wno-unguarded-availability-new)
LD=(clang -target "$A-apple-macos11.0" -dynamiclib -nostdlib -Wl,-no_fixup_chains -Wl,-headerpad,0x1000)
sys=("$pd/libSystem.B.dylib" "$pd/libobjc.A.dylib" "$fw/Foundation.framework/Foundation" "$fw/CoreFoundation.framework/CoreFoundation"
     "$fw/CoreGraphics.framework/CoreGraphics" "$fw/CoreText.framework/CoreText")

compile() {   # <objektordner> <ios|mac> <quellen...>: nur, was neuer ist als sein Objekt; parallel
  local d="$obj/$1" kind="$2" s o p pids=() fail=0; shift 2; mkdir -p "$d"
  local cc=("${MAC[@]}"); [ "$kind" = ios ] && cc=("${IOS[@]}")
  local newest; newest=$(find "$here" -name '*.h' -print0 | xargs -0 ls -t | head -1)
  for s in "$@"; do
    o="$d/$(basename "$s").o"
    [ -f "$o" ] && [ "$o" -nt "$s" ] && [ "$o" -nt "$newest" ] && continue
    ( if "${cc[@]}" -c "$s" -o "$o.neu" 2>"$o.log"; then mv "$o.neu" "$o"; else grep -E -A2 "error:" "$o.log" | head -"${CLK_ERRS:-24}"; exit 1; fi ) &
    pids+=($!)
    while [ "$(jobs -rp | wc -l)" -ge "$(sysctl -n hw.ncpu)" ]; do sleep 0.05; done
  done
  for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || fail=1; done
  [ $fail = 0 ] || exit 1
  [ "$kind" != ios ] || python3 -I "$here/machoplat.py" "$d"/*.o
}
framework() {   # <name> <objektordner> <ld-argumente...>
  local n="$1" d="$obj/$2"; shift 2
  mkdir -p "$dst/$n.framework"
  "${LD[@]}" -o "$obj/$n" "$d"/*.o -install_name "/System/Library/Frameworks/$n.framework/$n" -compatibility_version 300 -current_version 9000 "$@" \
    > "$obj/$n.ld.log" 2>&1 || { grep -v "ld: warning" "$obj/$n.ld.log" | head -60; exit 1; }
  cp "$obj/$n" "$dst/$n.framework/$n"
  # Darlings AppKit verlangt QuartzCore über Versions/A: derselbe Pfad muss zu unserer Fassung führen, sonst lädt dyld beide
  if [ "$n" = QuartzCore ]; then mkdir -p "$dst/$n.framework/Versions/A"; ln -sfn ../../QuartzCore "$dst/$n.framework/Versions/A/QuartzCore"; fi
}
echo UIKitHost;  compile host mac "$here/host/CLKHost.m"
framework UIKitHost host "${sys[@]}" "$fw/AppKit.framework/AppKit"
echo QuartzCore; compile qc ios "$here"/QuartzCore/*.m "$here"/QuartzCore/*.c
framework QuartzCore qc "${sys[@]}"
if ls "$here"/UIKit/*.m >/dev/null 2>&1; then
  echo UIKit; compile uk ios "$here"/UIKit/*.m
  framework UIKit uk "${sys[@]}" "$dst/QuartzCore.framework/QuartzCore" "$dst/UIKitHost.framework/UIKitHost" @"$here/UIKit/ld.rsp"
fi
