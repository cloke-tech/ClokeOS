#!/bin/bash
# Baut die Test-App als gewöhnliches iOS-Programm (arm64, Plattform iOS) und packt sie als .ipa.
#   ios/demo/build.sh [ausgabe.ipa]     (Voreinstellung: $CLOKEOS_WORK/out/ios-demo.ipa)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../config.sh" >/dev/null
sdk="$WORK/sdk"; out="${1:-$WORK/out/ios-demo.ipa}"; d="$WORK/out/demo"
[ -d "$sdk/System" ] || python3 -I "$here/../testsdk.py" "$sdk" >/dev/null
rm -rf "$d"; app="$d/Payload/ClokeDemo.app"; mkdir -p "$app"
clang -target arm64-apple-ios15.0 -isysroot "$sdk" -I"$here/../include" -fobjc-arc -O2 -g0 -Wno-incompatible-sysroot -Wno-deprecated-declarations \
  "$here/main.m" -o "$app/ClokeDemo" -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -Wl,-w
cat > "$app/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>de</string><key>CFBundleExecutable</key><string>ClokeDemo</string><key>CFBundleIdentifier</key><string>tech.cloke.ios-demo</string>
<key>CFBundleName</key><string>ClokeDemo</string><key>CFBundleDisplayName</key><string>Cloke Demo</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string><key>LSRequiresIPhoneOS</key><true/><key>MinimumOSVersion</key><string>15.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>UILaunchScreen</key><dict/>
<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict><key>CFBundleIconFiles</key><array><string>AppIcon60x60</string></array></dict></dict>
</dict></plist>
P
python3 -I "$here/icon.py" "$app/AppIcon60x60@2x.png" 120
python3 -I "$here/icon.py" "$app/AppIcon60x60@3x.png" 180
codesign -s - -f "$app" >/dev/null 2>&1
rm -f "$out"; (cd "$d" && zip -qr -X "$out" Payload)
echo "$out"
