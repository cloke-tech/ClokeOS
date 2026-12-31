#!/bin/bash
# iOS-Programme für PureDarwin 26.5 (docs/ios-apps.md): baut UIKit & Co. (ios/build.sh) und nennt die Dateien fürs Image.
#
#   pd26/ios.sh <stage>     danach in <stage>/inject.args die Paare für pd26/inject.sh (eins pro Zeile)
#
# Braucht Darlings Frameworks für dieselbe Architektur (macapps/). Auf x86_64 führen diese Frameworks Programme aus, die für den
# Simulator gebaut sind; die arm64-Fassung für den Übersetzer a64run legt pd26/a64-macfw.sh dazu.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
st="$1"
export CLOKEOS_ARCH="${CLOKEOS_ARCH:-x86_64}" CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
rm -rf "$st"; mkdir -p "$st"
echo "$top/ios/install/clokeos-ipa=/usr/libexec/clokeos-ipa" > "$st/inject.args"
mkdir -p "$st/store"; cp "$top/ios/store/cloke_ios.py" "$st/store/"
echo "@$st/store=/usr/libexec/clokeos-ios" >> "$st/inject.args"
"$top/ios/build.sh" > "$st/build.log" 2>&1 || { tail -30 "$st/build.log" >&2; exit 1; }
cp -R "$WORK/out/ios-$CLOKE_ARCH/IOSFrameworks" "$WORK/out/ios-$CLOKE_ARCH/IOSLibs" "$st/"
[ -n "${CLOKEOS_IOS_SYMBOLS:-}" ] || strip -x "$st"/IOSFrameworks/*.framework/{UIKit,QuartzCore,UIKitHost} "$st"/IOSLibs/*.dylib 2>/dev/null || true
printf '@%s=/Library/ClokeOS/%s\n' "$st/IOSFrameworks" IOSFrameworks "$st/IOSLibs" IOSLibs >> "$st/inject.args"
# xtool (SwiftPM-Projekte zu iOS-Programmen bauen): nur der Starter, der sich auf Wunsch selbst einrichtet; braucht tux
[ -n "${CLOKEOS_NO_TUX:-}" ] || {
  mkdir -p "$st/xtool"; cp "$top"/ios/xtool/{undeb.py,llvm-lib,ld64.lld,debs-arm64.txt,debs-amd64.txt} "$st/xtool/"; chmod 755 "$st"/xtool/{llvm-lib,ld64.lld}
  printf '%s\n' "$top/ios/xtool/xtool=/usr/bin/xtool" "@$st/xtool=/usr/libexec/clokeos-xtool" >> "$st/inject.args"
}
# 32-Bit-iOS-Programme: touchHLE als Linux-Programm in /TUX (nur mit tux im Image; CLOKEOS_NO_TOUCHHLE=1 lässt es weg)
if [ -z "${CLOKEOS_NO_TUX:-}${CLOKEOS_NO_TOUCHHLE:-}" ]; then
  if "$top/ios/touchhle/build.sh" > "$st/touchhle.log" 2>&1; then
    printf '@%s=/TUX/usr/lib/touchhle\n' "$WORK/out/touchhle-$CLOKE_ARCH/touchhle" >> "$st/inject.args"
  else
    echo "touchHLE nicht gebaut: $(tail -1 "$st/touchhle.log")" >&2
  fi
fi
echo "ios: $(du -sh "$st" | cut -f1), $(wc -l < "$st/inject.args") Einträge"
