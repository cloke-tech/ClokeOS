#!/bin/bash
# ClokeOS: baut wifiutil aus PureDarwins Stand neu, mit längerer Geduld beim Anmelden. Der Treiber (rtw88) wartet vor dem
# Wechsel in AUTH, bis ein laufender Scan fertig ist (am HP bis zu 9 s); upstream gibt nach 6 s auf (i >= 24) und trennt
# genau dann, wenn die Authentifizierung beginnt. 120 Viertelsekunden = 30 s.
#   pd26/wifiutil.sh <ausgabedatei>
set -euo pipefail
out="${1:?Ausgabedatei}"
pd="${CLOKEOS_PD26_SRC:-$HOME/ClokeOS-work/pd26/pd}"; ref="${CLOKEOS_PD26_WIFI_REF:-c4928364}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
git -C "$pd" archive "$ref" src/Userspace/wifiutil src/Kernel/Extensions/IO80211Family/apple80211_ioctl.h src/Libraries/CommonCrypto/include | tar -x -C "$t"
p="$t/src/Userspace/wifiutil/pdwifi.c"
grep -q "strongest && i >= 24 && furthest" "$p" || { echo "wifiutil.sh: Stelle in pdwifi.c nicht gefunden" >&2; exit 1; }
sed -i '' 's/strongest \&\& i >= 24 \&\& furthest/strongest \&\& i >= 120 \&\& furthest/' "$p"
clang -target x86_64-apple-macos11 -isysroot "$(xcrun --show-sdk-path)" -O2 -fno-stack-protector -Wl,-bind_at_load \
  -I"$t/src/Kernel/Extensions/IO80211Family" -I"$t/src/Libraries/CommonCrypto/include" -I"$t/src/Userspace/wifiutil" \
  "$t/src/Userspace/wifiutil/wifiutil.c" "$p" -o "$out" 2> >(grep -v warning >&2 || true)
