#!/bin/bash
# Baut <Swift-Ordner>/run-<arch>/fo2.dylib: die ObjC-Schicht des Foundation-Overlays (NSArray/NSDictionary/NSSet/NSString, IndexSet, CharacterSet,
# Notification, NSError, NSNumber, KVO …) aus Apples altem, offenem Overlay (Swift 5.3, stdlib/public/Darwin/Foundation; ABI-stabil),
# dazu die Overlays ObjectiveC, CoreGraphics (CGFloat), Dispatch und Darwin (MachError) aus demselben Stand. Alles mit dem ABI-Namen des Moduls,
# gegen die Foundation-Header des SDK, und auf fo.dylib (swift/foundation-overlay.sh) gelinkt. Quellen: raw.githubusercontent.com/apple/swift (rund 2 MB).
#
#   swift/foundation-objc.sh [Swift-Ordner (swiftsrc)] [Ordner mit den FoundationEssentials-Objekten]   Standard: $CLOKEOS_WORK/swiftsrc
#
# SWIFT_ARCH und SWIFT_RT wie bei swift/foundation-overlay.sh. Bringt SWIFT_RT eigene ObjectiveC- und Dispatch-Overlays mit (PureDarwin 26.5),
# kommen die aus dem 5.3-Stand nicht in fo2.dylib, gelinkt wird gegen die vorhandenen. Ohne Logics Importliste (CLOKE_IMPORTS) nimmt der Alias-Schritt
# die Swift-Symbole aus Apples Foundation.tbd im SDK: was ein Programm aus Foundation importieren kann, hat dort seinen Namen.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sw="${1:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/swiftsrc}"
fb="${2:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/swift-foundation-build/swift-foundation/.build/release}"
fs="${fb%/.build/*}"   # swift-foundation-Ordner (Sources/_FoundationCShims)
a="${SWIFT_ARCH:-arm64}"; run="$sw/run-$a"; rt="${SWIFT_RT:-$run}"; w="$sw/fnov"; tag=swift-5.3-RELEASE
raw="https://raw.githubusercontent.com/apple/swift/$tag/stdlib/public"
sdk="$(xcrun --show-sdk-path)"
[ "$a" = arm64 ] || w="$sw/fnov-$a"   # eigene Ausgabe je Architektur (die Quellen werden mitgeladen, ~2 MB)
mkdir -p "$w/src" "$w/shims" "$w/out"
get() { [ -s "$w/$2" ] || curl -fsSL "$raw/$1" -o "$w/$2"; }
# Foundation-Overlay: nur diese Dateien (Rest steckt in FoundationEssentials oder braucht Combine/URLSession)
FILES="Boxing CharacterSet IndexSet NSIndexSet Notification NSArray NSDictionary NSSet NSString NSError NSObject NSNumber NSRange NSFastEnumeration ReferenceConvertible String NSURL Foundation Publishers+KeyValueObserving Publishers+Locking Publishers+NotificationCenter Publishers+Timer Schedulers+Date Schedulers+RunLoop Schedulers+OperationQueue CombineTypealiases"
for f in $FILES; do get "Darwin/Foundation/$f.swift" "src/$f.swift"; done
for h in CoreFoundationOverlayShims CoreFoundationShims FoundationOverlayShims FoundationShimSupport FoundationShims CFCharacterSetShims CFHashingShims NSCalendarShims NSCharacterSetShims NSCoderShims NSDataShims NSDictionaryShims NSErrorShims NSFileManagerShims NSIndexPathShims NSIndexSetShims NSKeyedArchiverShims NSLocaleShims NSTimeZoneShims NSUndoManagerShims ObjectiveCOverlayShims DispatchOverlayShims; do get "SwiftShims/$h.h" "shims/$h.h"; done
grep -q ClkComparisonResult "$w/shims/FoundationOverlayShims.h" || printf '\n#import <Foundation/Foundation.h>\ntypedef NSComparisonResult ClkComparisonResult;\nNSDictionary * _Nullable clk_url_resource_values(NSURL *url, NSArray *keys, NSError **err);\nBOOL clk_url_set_resource_values(NSURL *url, NSDictionary *values, NSError **err);\nNSDirectoryEnumerator * _Nullable clk_fm_enumerator(NSFileManager *fm, NSURL *url, NSArray * _Nullable keys, NSUInteger options, BOOL (^ _Nullable handler)(NSURL *, NSError *));\nNSData * _Nullable clk_url_bookmark(NSURL *url, NSUInteger options, NSArray * _Nullable keys, NSURL * _Nullable relative, NSError **err);\n' >> "$w/shims/FoundationOverlayShims.h"   # eindeutige Namen für SDK-Typen, die FoundationEssentials gleichnamig hat
cp "$here/overlay/shims.modulemap" "$w/shims/module.modulemap"
get Darwin/Foundation/NSValue.swift.gyb src/NSValue.swift.gyb
get Darwin/ObjectiveC/ObjectiveC.swift src/ObjectiveC.swift
get Darwin/CoreGraphics/CGFloat.swift.gyb src/CGFloat.swift.gyb
get Platform/MachError.swift src/MachError.swift
for n in Block Data Dispatch IO Queue Source Time Private Schedulers+DispatchQueue; do get "Darwin/Dispatch/$n.swift" "src/Disp$n.swift"; done
# Anpassungen für Swift 6.4 und das SDK 27 (Kommentare dort, wo sie nötig sind)
python3 -I - "$w/src" <<'PY'
import re, sys, os
d = sys.argv[1]
def sub(f, a, b, n=1):
    p = os.path.join(d, f); t = open(p).read()
    if a in t: open(p, "w").write(t.replace(a, b))
for f in ("Foundation.swift", "NSNumber.swift"):
    p = os.path.join(d, f)
    if os.path.exists(p):
        s = open(p).read().replace("import CoreGraphics", "import CoreFoundation")
        open(p, "w").write(s)
sub("NSNumber.swift", "AnyHashable(nsDecimalNumber.decimalValue)", "AnyHashable(nsDecimalNumber)")
for f, l in (("NSArray.swift", "extension Array: CVarArg {}"), ("NSDictionary.swift", "extension Dictionary: CVarArg {}"),
             ("NSSet.swift", "extension Set: CVarArg {}"), ("String.swift", "extension String: CVarArg {}")):
    sub(f, l + "\n", "")     # die Konformanz liefert das SDK-Stdlib-Interface schon
sub("String.swift", "self = String(_cocoaString: cocoaString)", 'self = cocoaString.utf8String.map { String(cString: $0) } ?? ""')
sub("CharacterSet.swift", "CFCharacterSetCreateBitmapRepresentation(nil, cs) as Data", "_clkData(unsafeBitCast(CFCharacterSetCreateBitmapRepresentation(nil, cs), to: NSData.self))")
sub("CharacterSet.swift", "data as CFData", "_clkCFData(data)")
p = os.path.join(d, "CharacterSet.swift"); t = open(p).read()
if "_clkData(_" not in t:
    open(p, "w").write(t + """
// Hilfen ohne Apples NSData-Brücke (Data kommt aus FoundationEssentials)
fileprivate func _clkData(_ d: NSData) -> Data { return Data(bytes: d.bytes, count: d.length) }
fileprivate func _clkCFData(_ d: Data) -> CFData {
    return d.withUnsafeBytes { unsafeBitCast(NSData(bytes: $0.baseAddress, length: $0.count), to: CFData.self) }
}
""")
sub("CharacterSet.swift", "options: .mappedIfSafe)", "options: NSData.ReadingOptions.mappedIfSafe)")
sub("IndexSet.swift", "__NSIndexSetIndexOfRangeContainingIndex($0, integer)", "__NSIndexSetIndexOfRangeContainingIndex($0, UInt(integer))")
sub("IndexSet.swift", "__NSIndexSetRangeAtIndex($0, index,", "__NSIndexSetRangeAtIndex($0, UInt(index),")
for a in ("__NSDictionaryGetObjects(d, objectVals, objectKeys, numElems)", "__NSDictionaryGetObjects(x, objectVals, objectKeys, numElems)",
          "__NSDictionaryGetObjects(otherDictionary, buffer, buffer2, numElems)"):
    sub("NSDictionary.swift", a, a[:-9] + "UInt(numElems))")
# leere NSDictionary: mit der Stdlib von Swift 6 hat ein Wörterbuch mit Kapazität 0 keinen Puffer (baseAddress nil), und das 5.3-Overlay
# entpackte ihn ungeprüft ("Unexpectedly found nil", Logic Pros Session-Player-Datenbank). Leeres Ergebnis vorab liefern.
sub("NSDictionary.swift", "      result = native\n      return\n    }\n", "      result = native\n      return\n    }\n    if d.count == 0 { result = [:]; return }\n")
sub("NSDictionary.swift", "      result = native\n      return true\n    }\n", "      result = native\n      return true\n    }\n    if x.count == 0 { result = [:]; return true }\n")
import re as _re
p = os.path.join(d, "Publishers+NotificationCenter.swift")
if os.path.exists(p):   # FoundationEssentials hat ein gleichnamiges NotificationCenter; gemeint ist das ObjC-NSNotificationCenter
    pass
sub("Schedulers+RunLoop.swift", "Timer(fire: date.date,", "Timer(fire: date.date._bridgeToObjectiveC(),")
# der Compiler stürzt bei NSNotification.userInfo ab (IRGen): Umweg über die Laufzeit
sub("Notification.swift", "userInfo: x.userInfo)", "userInfo: _clkUserInfo(x))")
sub("Notification.swift", "userInfo: src.userInfo)", "userInfo: _clkUserInfo(src))")
p = os.path.join(d, "Notification.swift"); t = open(p).read()
if "_clkUserInfo(_" not in t:
    open(p, "w").write(t + """
fileprivate func _clkUserInfo(_ n: NSNotification) -> [AnyHashable: Any]? {
    return n.perform(Selector(("userInfo")))?.takeUnretainedValue() as? [AnyHashable: Any]
}
""")
PY
cp "$here/overlay/Bridging.swift" "$w/src/Bridging.swift"
cp "$here/overlay/FileManagerEnum.swift" "$here/overlay/FoundationMore.swift" "$w/src/"
for n in $FILES Bridging; do f="$w/src/$n.swift"   # FoundationEssentials je Datei einbinden, außer in der NotificationCenter-Datei (dort wäre NotificationCenter doppeldeutig)
  case "$f" in */Publishers+NotificationCenter.swift) continue ;; esac
  grep -q '^import FoundationEssentials' "$f" || { printf 'import FoundationEssentials\n' | cat - "$f" > "$f.tmp" && mv "$f.tmp" "$f"; }
done
gyb="$sw/swift/utils/gyb.py"
python3 "$gyb" --line-directive '' -o "$w/src/NSValue.swift" "$w/src/NSValue.swift.gyb"
python3 "$gyb" -DCMAKE_SIZEOF_VOID_P=8 --line-directive '' -o "$w/src/CGFloat.swift" "$w/src/CGFloat.swift.gyb"
sed -i '' 's/^import CoreGraphics/import CoreFoundation/' "$w/src/NSValue.swift"
ocinc="$sw/combine/OpenCombine/Sources/COpenCombineHelpers/include"   # Clang-Modul, von dem das Combine-Modul abhängt
cmb="$sw/combine/out"; [ "$a" = arm64 ] || cmb="$sw/combine/out-$a"   # Combine.swiftmodule aus swift/combine.sh
common=(-Xcc "-fmodule-map-file=$ocinc/module.modulemap" -Xcc "-I$ocinc" -c -Onone -wmo -parse-as-library -swift-version 5 -enable-library-evolution -target $a-apple-macos26.0 -sdk "$sdk" -Xcc "-I$w/shims" -I "$w/shims"
        -Xfrontend -disable-implicit-concurrency-module-import -Xfrontend -disable-implicit-string-processing-module-import)
fo=(); for f in $FILES Bridging FileManagerEnum FoundationMore; do fo+=("$w/src/$f.swift"); done
# NSValue/NSNumber brauchen CGFloat aus dem SDK; NSValue wird mit übersetzt, wenn es sich übersetzen lässt
swiftc "${common[@]}" -module-name Foundation -Xfrontend -import-underlying-module -I "$fb" -I "$cmb" \
  -Xcc "-I$fs/Sources/_FoundationCShims/include" "${fo[@]}" -o "$w/out/fnov.o"
ovc() { m=$1; shift; swiftc "${common[@]}" -module-name "$m" -Xfrontend -import-underlying-module -I "$cmb" "$@" -o "$w/out/ov$m.o"; }
ovc CoreGraphics "$w/src/CGFloat.swift" "$here/overlay/CoreGraphicsMore.swift"
ovc AppKit "$here/overlay/AppKitMore.swift"
own=()   # ObjectiveC/Dispatch/Darwin aus dem 5.3-Stand nur, wenn die Laufzeit sie nicht selbst hat (sonst doppelte Typen und Konformanzen)
if [ -f "$rt/libswiftDispatch.dylib" ] && [ "$rt" != "$run" ]; then
  own=("$rt/libswiftObjectiveC.dylib" "$rt/libswiftDispatch.dylib")
else
  ovc ObjectiveC "$w/src/ObjectiveC.swift"
  ovc Dispatch "$w"/src/Disp*.swift
  ovc Darwin "$w/src/MachError.swift"
  own=("$w/out/ovObjectiveC.o" "$w/out/ovDispatch.o" "$w/out/ovDarwin.o")
fi
# SwiftUI-Platzhalter (nur Typen mit Metadaten, swift/swiftui-gen.py aus den SDK-Schnittstellen und der Importliste)
swiftui_obj=()
if [ -f "${CLOKE_IMPORTS:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/out/stubgen/imports.json}" ]; then
  python3 -I "$here/swiftui-gen.py" "${CLOKE_IMPORTS:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/out/stubgen/imports.json}" "$w/src/SwiftUIPlaceholders.swift" 2>/dev/null
  swiftc -c -O -wmo -parse-as-library -swift-version 5 -enable-library-evolution -module-name SwiftUI -target $a-apple-macos11.0 -sdk "$sdk" \
    "$w/src/SwiftUIPlaceholders.swift" "$here/overlay/SwiftUIFuncs.swift" -o "$w/out/ovSwiftUI.o" && swiftui_obj=("$w/out/ovSwiftUI.o")
fi
cp "$here/overlay/CoreData.swift" "$w/src/CoreData.swift"
ovc CoreData "$w/src/CoreData.swift"
# Logics Code importiert z. B. URL._bridgeToObjectiveC unter dem Namen der Typ-eigenen Methode; meine Fassung steht als Erweiterung ("10FoundationE")
# in einem anderen Modul und heißt deshalb anders. Aliase (ld -alias, gilt auch für Deskriptoren und Metadaten): dieselben Namen zeigen auf meine Fassung.
imports="${CLOKE_IMPORTS:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/out/stubgen/imports.json}"
if [ ! -f "$imports" ]; then   # ohne Logics Importliste: alle Swift-Symbole aus Apples Foundation.tbd (Form wie imports.json)
  imports="$w/out/sdk-imports.json"
  python3 -I -c 'import json, re, sys
syms = sorted(set(re.findall(r"(\$s[A-Za-z0-9_]+)", open(sys.argv[1]).read())))
json.dump({"Foundation": {"symbols": ["_" + s for s in syms]}}, open(sys.argv[2], "w"))' "$sdk/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation.tbd" "$imports"
fi
if [ -f "$imports" ]; then
python3 -I - "$imports" "$w/out/fnov.o" "$w/out/alias.s" "$run/fo.dylib" <<'PY'
import json, subprocess, sys
imp, obj, out, fo = sys.argv[1:5]
def demangle(names):
    r = subprocess.run(["xcrun", "swift-demangle", "--simplified"][:2] if False else ["xcrun", "swift-demangle"], input="\n".join(names), capture_output=True, text=True).stdout.splitlines()
    return [l.replace("__shared ", "").replace("static ", "") for l in r]   # der Teil nach " for " gehört dazu ("type metadata accessor for X"), sonst träfe jeder Typ jeden
norm = lambda s: s.replace("(extension in Foundation):", "").replace("NSURLResourceKey", "NSString")   # NSURLResourceKey ist eine Hülle um NSString (gleiche Darstellung)
mine = [l.split()[-1] for l in subprocess.run(["nm", "-gU", obj], capture_output=True, text=True).stdout.splitlines()]
mine = [m for m in mine if m.startswith("_$s")]
dm = dict(zip((norm(d) for d in demangle(mine)), mine))
have = set(mine) | {l.split()[-1] for l in subprocess.run(["nm", "-gU", fo], capture_output=True, text=True).stdout.splitlines()}   # was fo.dylib schon liefert, nicht doppeln
want = [s for s in json.load(open(imp)).get("Foundation", {}).get("symbols", []) if s.startswith("_$s") and s not in have]
n = 0
with open(out, "w") as f:
    for s, d in zip(want, demangle(want)):
        m = dm.get(norm(d))
        if m and m != s and not d.startswith("(extension in Foundation)"):
            f.write("%s %s\n" % (m, s)); n += 1
print("Aliase:", n, file=sys.stderr)
PY
else : > "$w/out/alias.s"; fi
aliasargs=(); while read -r x y; do aliasargs+=(-alias "$x" "$y"); done < "$w/out/alias.s"
clang -arch $a -c "$here/overlay/dstub.c" -o "$w/out/dstub.o"
dflags=(); [ "$rt" != "$run" ] && dflags=(-DCLOKE_PD_DISPATCH=1)   # PD 26.5: OS_dispatch_*-Klassen aus PDs libdispatch
clang -arch $a -fno-objc-arc -Wno-objc-property-synthesis -c -x objective-c -isysroot "$sdk" ${dflags[@]+"${dflags[@]}"} "$here/overlay/dstub.m" -o "$w/out/dstub2.o"
cat > "$w/out/sys.tbd" <<'T'
--- !tapi-tbd
tbd-version: 4
targets: [ x86_64-macos, arm64-macos ]
install-name: '/usr/lib/libSystemX.B.dylib'
current-version: 1292
compatibility-version: 1
exports:
  - targets: [ x86_64-macos, arm64-macos ]
    symbols: [ dummy_sym ]
...
T
ld -arch $a -dylib -o "$run/fo2.dylib" "$w"/out/fnov.o "$w"/out/ovCoreGraphics.o "$w"/out/ovAppKit.o "${own[@]}" "$w"/out/ovCoreData.o ${swiftui_obj[@]+"${swiftui_obj[@]}"} \
  "$w"/out/dstub.o "$w"/out/dstub2.o "${aliasargs[@]}" "$run/fo.dylib" "$rt/libswiftCore.dylib" "$rt/libswift_Concurrency.dylib" "$rt/libswiftDarwin.dylib" "$w/out/sys.tbd" \
  -platform_version macos 11.0 11.0 -install_name /usr/lib/sov/fo2.dylib -rpath /usr/lib/swift -not_for_dyld_shared_cache -undefined dynamic_lookup \
  -L"$sdk/usr/lib" -lobjc 2>&1 | grep -v warning || true
install_name_tool -change /usr/lib/libSystemX.B.dylib /usr/lib/libSystem.B.dylib "$run/fo2.dylib"
# Apples Combine-Anbindung von DispatchQueue (SchedulerOptions, SchedulerTimeType, Scheduler-Konformanz): PDs Dispatch-Overlay hat sie nicht (Logic importiert sie).
# Das ganze Dispatch-Overlay aus dem 5.3-Stand übersetzen, aber nur diese Symbole ausführen: fo3.dylib (macapps/install.sh re-exportiert sie über libswiftDispatch).
if [ -f "$rt/libswiftDispatch.dylib" ] && [ "$rt" != "$run" ]; then
  ovc Dispatch "$w"/src/Disp*.swift
  printf '%s\n' '_$sSo17OS_dispatch_queueC8DispatchE*Scheduler*' '_$sSo17OS_dispatch_queueC8DispatchE3now*' '_$sSo17OS_dispatch_queueC8DispatchE8schedule*' \
    '_$sSo17OS_dispatch_queueC8DispatchE16minimumTolerance*' '_$sSo17OS_dispatch_queueC7Combine9Scheduler8DispatchM*' > "$w/out/fo3.exports"
  ld -arch $a -dylib -o "$run/fo3.dylib" "$w/out/ovDispatch.o" "$run/fo.dylib" "$run/combine.dylib" "$rt/libswiftCore.dylib" "$rt/libswiftDispatch.dylib" "$rt/libswiftDarwin.dylib" "$w/out/sys.tbd" \
    -exported_symbols_list "$w/out/fo3.exports" -platform_version macos 11.0 11.0 -install_name /usr/lib/sov/fo3.dylib -rpath /usr/lib/swift -not_for_dyld_shared_cache -undefined dynamic_lookup \
    -L"$sdk/usr/lib" -lobjc 2>&1 | grep -v warning || true
  install_name_tool -change /usr/lib/libSystemX.B.dylib /usr/lib/libSystem.B.dylib "$run/fo3.dylib" 2>/dev/null || true
fi
echo "$run/fo2.dylib"
