#!/bin/bash
# Passwort-Abfrage für Administratoren: pdauthd (Fork), SecurityAgent (Dialog), security_authtrampoline (setuid root, startet das Programm)
#   admin/build.sh <arm64|x86_64> <macOS-Mindestversion> <CLGlass.a> <chkstk.o oder leer> <Zielordner>
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"; A=$1 glass=$3 stk=$4 out=$5
rm -rf "$out"; mkdir -p "$out/su"
m=(xcrun clang -arch "$A" "-mmacosx-version-min=$2" -fno-stack-check)
"${m[@]}" -std=gnu11 -Wall -I"$here/loginwindow" "$here/admin/pdauthd.c" "$here"/loginwindow/{pdaccounts,pdaccounts_client}.c \
  -framework CoreFoundation -o "$out/pdauthd"
"${m[@]}" -std=gnu11 -Wall -Wno-deprecated-declarations -Wl,-sectcreate,__RESTRICT,__restrict,/dev/null "$here/admin/authtrampoline.c" \
  -framework Security -o "$out/su/security_authtrampoline"
chmod 4755 "$out/su/security_authtrampoline"
app="$out/SecurityAgent.app/Contents"; mkdir -p "$app/MacOS" "$app/Resources"
"${m[@]}" -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new -Wno-objc-method-access \
  -I"$here/include" -I"$here/glass" -I"$here/loginwindow" -include "$here/include/pdprivate.h" "$here/admin/SecurityAgent.m" "$here/loginwindow/l10n.m" \
  -Wl,-force_load,"$glass" $stk -framework AppKit -framework Foundation -o "$app/MacOS/SecurityAgent"
cp "$here/admin/Info.plist" "$app/"; python3 "$here/l10n/l10n.py" bau "$app/Resources" SecurityAgent
