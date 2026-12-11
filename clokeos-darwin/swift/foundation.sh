#!/bin/bash
# Baut apple/swift-foundation (FoundationEssentials) mit dem ABI-Namen "Foundation" für das Foundation-Swift-Overlay von Logic Pro
# (docs/logic-launch.md, Runde 18). Quellen: swift-foundation (swift-6.4.0-RELEASE) und per SwiftPM swift-collections 1.1.6, swift-foundation-icu
# und swift-syntax (release/6.4.x): zusammen rund 490 MB auf der Platte mit Git-Verlauf. Dauer: etwa 4 Minuten für FoundationEssentials.
#
#   swift/foundation.sh [Arbeitsordner]      Ergebnis: <Arbeitsordner>/swift-foundation/.build/release/FoundationEssentials.o (+ Collections-Objekte)
#   SWIFT_ARCH=x86_64 swift/foundation.sh     dasselbe für Intel (ClokeOS auf PureDarwin 26.5), ersetzt die arm64-Objekte in .build/release
#
# -enable-library-evolution wie bei Apple (docs/logic-launch.md, Runde 23: sonst passen die Aufrufe resilienter Typen nicht), nur für die
# Foundation-Ziele in Package.swift: mit -Xswiftc für alles entstehen die Makros (swift-syntax, für den Mac selbst) beim x86_64-Bau nicht.
#
# DATA_LEGACY_ABI ist im Paket für Apple-Plattformen schon gesetzt (Apples ältere Data-Anordnung, die Logics übersetzter Code erwartet);
# -module-abi-name Foundation lässt die Symbole $s10Foundation… heißen statt $s20FoundationEssentials….
set -euo pipefail
w="${1:-${CLOKEOS_WORK:-$HOME/ClokeOS-work}/swift-foundation-build}"
mkdir -p "$w"; cd "$w"
[ -d swift-foundation ] || git clone -q --depth 1 --branch swift-6.4.0-RELEASE https://github.com/swiftlang/swift-foundation.git
cd swift-foundation
python3 -I - <<'PY'
p = "Package.swift"
t = open(p).read()
if "module-abi-name" not in t:
    abi = '.unsafeFlags(["-Xfrontend", "-module-abi-name", "-Xfrontend", "Foundation", "-enable-library-evolution"])'
    a = '''            .define("DATA_LEGACY_ABI", .when(platforms: [.macOS, .iOS, .tvOS, .watchOS, .visionOS]))
          ] + availabilityMacros + featureSettings,
          linkerSettings'''
    assert a in t
    t = t.replace(a, a.replace("featureSettings,", "featureSettings + [" + abi + "],"), 1)
    open(p, "w").write(t)
if "-enable-library-evolution" not in t:   # älterer Klon, schon ohne den Schalter angepasst
    open(p, "w").write(t.replace('"-Xfrontend", "Foundation"])', '"-Xfrontend", "Foundation", "-enable-library-evolution"])'))
PY
swift package resolve
if [ "${SWIFT_ARCH:-arm64}" = arm64 ]; then
  swift build -c release --product FoundationEssentials
  echo "$w/swift-foundation/.build/release/FoundationEssentials.o"
else
  # erst für den Mac selbst: nur so entsteht das Makro-Programm FoundationMacros, das der Bau für die andere Architektur aufruft
  # (der ersetzt danach die Objekte in .build/release)
  swift build -c release --product FoundationEssentials
  swift build -c release --product FoundationEssentials --arch "$SWIFT_ARCH"
  echo "$w/swift-foundation/.build/release/FoundationEssentials.o"
fi
