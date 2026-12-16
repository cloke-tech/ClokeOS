#!/bin/bash
# Baut SwiftTest.app (swift/swifttest.swift) wie ein heutiges Swift-Mac-Programm: Apples SDK, x86_64 (SWIFT_ARCH=arm64 für arm64), macOS 13. Prüft auf ClokeOS (PureDarwin 26.5)
# das Foundation-Swift-Overlay (swift/pd26-overlay.sh): JSONEncoder/-Decoder, URL(fileURLWithPath:), Data.write, String(contentsOf:) und ein
# NSWindow mit NSTextField und NSButton. Die Ausgabe landet in ~/Library/Logs/ClokeOS/swifttest.log (clokeos-macapp) oder auf stdout.
#
#   swift/swifttest.sh <zielordner>      ergibt <zielordner>/SwiftTest.app
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$1/SwiftTest.app/Contents"
rm -rf "$1/SwiftTest.app"; mkdir -p "$app/MacOS" "$app/Resources"
xcrun swiftc -target ${SWIFT_ARCH:-x86_64}-apple-macos13 -O "$here/swifttest.swift" -o "$app/MacOS/swifttest" 2>&1 | grep -v "libswiftCompatibilityPacks" || true
printf 'APPL????' > "$app/PkgInfo"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>swifttest</string>
	<key>CFBundleIdentifier</key><string>com.clokeos.swifttest</string>
	<key>CFBundleName</key><string>SwiftTest</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
echo "$1/SwiftTest.app"
