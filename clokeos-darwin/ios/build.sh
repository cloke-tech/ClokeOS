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
IOS=(clang -target "$A-apple-ios14.0$simu" -isysroot "$sdk" -I"$here/include" -I"$here/QuartzCore" -I"$here/UIKit" -I"$here/host" -I"$here/../macapps/appkit"
     -fobjc-arc -O2 -g0 -fno-stack-check "${NOLIT[@]}" -ffile-prefix-map="$here/"= "${W[@]}")
MAC=(clang -target "$A-apple-macos11.0" -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -I"$here/host" -fobjc-arc -O2 -g0 -fno-stack-check
     "${NOLIT[@]}" -Wno-deprecated-declarations -Wno-unguarded-availability-new)
LD=(clang -target "$A-apple-macos11.0" -dynamiclib -nostdlib -Wl,-no_fixup_chains -Wl,-headerpad,0x1000)
sys=("$pd/libSystem.B.dylib" "$pd/libobjc.A.dylib" "$fw/Foundation.framework/Foundation" "$fw/CoreFoundation.framework/CoreFoundation"
     "$fw/CoreGraphics.framework/CoreGraphics" "$fw/CoreText.framework/CoreText")

compile() {   # <objektordner> <ios|mac> <quellen...>: nur, was neuer ist als sein Objekt; parallel
  local d="$obj/$1" kind="$2" s o p pids=() neu=() fail=0; shift 2; mkdir -p "$d"
  local cc=("${MAC[@]}"); [ "$kind" = ios ] && cc=("${IOS[@]}")
  local newest; newest=$(find "$here" -name '*.h' -print0 | xargs -0 ls -t | head -1)
  for s in "$@"; do
    o="$d/$(basename "$s").o"
    [ -f "$o" ] && [ "$o" -nt "$s" ] && [ "$o" -nt "$newest" ] && continue
    ( if "${cc[@]}" -c "$s" -o "$o.neu" 2>"$o.log"; then mv "$o.neu" "$o"; else grep -E -A2 "error:" "$o.log" | head -"${CLK_ERRS:-24}"; exit 1; fi ) &
    pids+=($!); neu+=("$o")
    while [ "$(jobs -rp | wc -l)" -ge "$(sysctl -n hw.ncpu)" ]; do sleep 0.05; done
  done
  for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || fail=1; done
  [ $fail = 0 ] || exit 1
  [ "$kind" != ios ] || [ ${#neu[@]} = 0 ] || python3 -I "$here/machoplat.py" "${neu[@]}"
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
echo UIKit
# Der Leser für Assets.car aus macapps/ kennt nur Mac-Fassungen; hier zusätzlich Telefon/Tablett (cloke_car_idiom: 1/2) und @3x
[ "$obj/carreader_ios.c" -nt "$here/../macapps/appkit/carreader.c" ] || python3 -I - "$here/../macapps/appkit/carreader.c" "$obj/carreader_ios.c" <<'PY'
import sys
s = open(sys.argv[1]).read()
def sub(a, b):
    global s
    if s.count(a) != 1: sys.exit(f"carreader.c hat sich geändert, Stelle nicht eindeutig: {a}")
    s = s.replace(a, b)
sub("if (a->attr[ATTR_IDIOM] != 0 || a->attr[ATTR_SUBTYPE] != 0)", "if (a->attr[ATTR_IDIOM] == cloke_car_idiom && a->attr[ATTR_IDIOM] && !a->attr[ATTR_SUBTYPE]) sc += 30;\n    else if (a->attr[ATTR_IDIOM] != 0 || a->attr[ATTR_SUBTYPE] != 0)")
sub("if (c.scale > 2)", "if (c.scale > 3)")
open(sys.argv[2], "w").write("extern int cloke_car_idiom;\n" + s)
PY
compile uk ios "$here"/UIKit/*.m "$obj/carreader_ios.c" "$here"/../macapps/appkit/{lzfsedec,alsolver}.c
# was die Header nennen und noch fehlt, ergänzt gen.py (erst nach dem Übersetzen bekannt)
gen="$obj/gen"; mkdir -p "$gen"
printf '#import <UIKit/UIKit.h>\n#import <UIKit/UIGestureRecognizerSubclass.h>\n' > "$gen/alle.m"
[ -s "$gen/alle.i" ] || "${IOS[@]}" -E "$gen/alle.m" -o "$gen/alle.i"
find "$obj/uk" -name '*.o' ! -name 'gen_*' -print0 | xargs -0 nm -gjU 2>/dev/null | grep -v ':$' | sort -u > "$gen/have.neu"
# nur neu erzeugen, wenn sich eigene Namen oder gen.py geändert haben (sonst entstünden die vier großen Dateien bei jedem Lauf neu)
if ! cmp -s "$gen/have.neu" "$gen/have.txt" || [ ! -f "$gen/fertig" ] || [ "$here/gen.py" -nt "$gen/fertig" ]; then
  mv "$gen/have.neu" "$gen/have.txt"; rm -f "$gen/fertig"
  python3 -I "$here/gen.py" "$gen/alle.i" "$gen/have.txt" "$gen"
  touch "$gen/fertig"
fi
compile uk ios "$gen"/gen_{const,class,table}.m "$gen/gen_func.c"
# Swift-Teil (ios/swift): gehört seit iOS 16 zu UIKit selbst. Die Swift-Laufzeit ist schwach gelinkt (Listen aus den benutzten Namen):
# in einem Image ohne sie laufen Objective-C-Programme weiter.
swo=()
if [ "$A" = arm64 ]; then
  echo "UIKit (Swift)"; csdk="$(cd "$(xcrun --sdk macosx --show-sdk-path)" && pwd -P)"; S="$obj/swift"; mkdir -p "$S"
  IOS+=(-I"$here/swift/include"); compile swift ios "$here/swift/UKSwift.m"
  if [ ! -f "$S/UIKit.o" ] || [ -n "$(find "$here/swift" -newer "$S/UIKit.o" -type f)" ]; then
    xcrun swiftc -parse-as-library -O -enable-library-evolution -module-name UIKit -import-underlying-module -I "$here/swift/include" \
      -target arm64-apple-ios14.0-macabi -sdk "$csdk" -Fsystem "$csdk/System/iOSSupport/System/Library/Frameworks" -runtime-compatibility-version none \
      -Xfrontend -disable-all-autolinking -file-prefix-map "$here/"= -c "$here/swift/UIKit.swift" -o "$S/UIKit.neu" 2> "$S/swift.log" \
      || { grep error: "$S/swift.log" >&2; exit 1; }
    mv "$S/UIKit.neu" "$S/UIKit.o"; python3 -I "$here/machoplat.py" "$S/UIKit.o"
  fi
  nm -u "$S/UIKit.o" | sed -n 's/^\(__swift_FORCE_LOAD_.*\)$/.globl "\1"\n.private_extern "\1"\n"\1":/p' > "$S/force.s"
  { echo .data; cat "$S/force.s"; echo .quad 0; } | clang -target arm64-apple-macos11.0 -c -x assembler - -o "$S/force.o"
  liste() {   # <Bibliothek> <Muster>: .tbd mit den von uns benutzten Namen
    { printf -- '--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos ]\ninstall-name: /usr/lib/swift/libswift%s.dylib\ncompatibility-version: 0\nexports:\n  - targets: [ arm64-macos ]\n    symbols: [ ' "$1"
      nm -u "$S/UIKit.o" | grep -v FORCE_LOAD | grep -E "$2" | sed "s/.*/'&'/" | paste -sd, -; printf ' ]\n...\n'; } > "$S/$1.tbd"
    swo+=("-Wl,-weak_library,$S/$1.tbd")
  }
  liste Core '^(__?swift|_\$s(SQ|Ss))'; liste Foundation '^_\$s(.*10Foundation|12CoreGraphics)'
  swo+=("$S/UIKit.o" "$S/UKSwift.m.o" "$S/force.o")
fi
framework UIKit uk "${sys[@]}" ${swo[@]+"${swo[@]}"} "$dst/QuartzCore.framework/QuartzCore" "$dst/UIKitHost.framework/UIKitHost" "$fw/ImageIO.framework/ImageIO" "$pd/libz.1.dylib" "$fw/Onyx2D.framework/Onyx2D" -Wl,-not_for_dyld_shared_cache
# IOSLibs: libobjc und libSystem mit Zusätzen; clokeos-ipa schreibt die Pfade der Programme darauf um (ios/shim)
echo IOSLibs; libs="$out/IOSLibs"; mkdir -p "$libs"
# Programme für iOS 13 bis 15 holen Swifts Foundation und UIKit aus eigenen Bibliotheken: beide reichen nur weiter
if [ "$A" = arm64 ]; then
  echo > "$obj/leer.c"; clang -target arm64-apple-macos11.0 -c "$obj/leer.c" -o "$obj/leer.o"
  "${LD[@]}" -o "$libs/libswiftFoundation.dylib" "$obj/leer.o" -install_name /usr/lib/swift/libswiftFoundation.dylib -compatibility_version 1 -current_version 1300 -Wl,-reexport_library,"$fw/Foundation.framework/Foundation" "$pd/libSystem.B.dylib"
  "${LD[@]}" -o "$libs/libswiftUIKit.dylib" "$obj/leer.o" -install_name /usr/lib/swift/libswiftUIKit.dylib -compatibility_version 1 -current_version 1300 -Wl,-reexport_library,"$dst/UIKit.framework/UIKit" "$pd/libSystem.B.dylib"
fi
[ "$A" != arm64 ] || clang -target arm64-apple-macos11.0 -c "$here/shim/objc.s" -o "$obj/objc_shim.o"
[ "$A" = arm64 ] || clang -target "$A-apple-macos11.0" -c -x c - -o "$obj/objc_shim.o" <<< 'void *objc_retainAutoreleasedReturnValue(void *); void *objc_claimAutoreleasedReturnValue(void *o) { return objc_retainAutoreleasedReturnValue(o); }'
"${LD[@]}" -o "$libs/libobjc.I.dylib" "$obj/objc_shim.o" -install_name /usr/lib/libobjc.I.dylib -compatibility_version 1 -current_version 900 -Wl,-reexport_library,"$pd/libobjc.A.dylib" "$pd/libSystem.B.dylib" 2>/dev/null
clang -target "$A-apple-macos11.0" -isysroot "$sdk" -O2 -c "$here/shim/system.c" -o "$obj/system_shim.o" -w
"${LD[@]}" -o "$libs/libSystem.I.dylib" "$obj/system_shim.o" -install_name /usr/lib/libSystem.I.dylib -compatibility_version 1 -current_version 2000 -Wl,-reexport_library,"$pd/libSystem.B.dylib" 2>/dev/null
