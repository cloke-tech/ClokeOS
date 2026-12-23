#!/bin/bash
# Baut IOHIDLib.plugin (x86_64 + arm64) für PureDarwin 26.5. IOHIDDeviceCreate lädt dieses Plugin; im Image fehlt es, darum kann
# dort kein Programm ein HID-Gerät öffnen (Gamepads, SDL, tux-input). Quelltext: Apples IOHIDFamily-1446.140.2 (APSL 2.0), dieselbe
# Fassung wie PureDarwins IOHIDFamily.kext (IOHIDLibUserClient.cpp ist gleich); die Kopfdateien kommen aus dem PureDarwin-Baum, weil
# dessen struct IOHIDElementValue ein Feld mehr hat.
#   pd26/iohidlib/build.sh <Zielordner>      ergibt <Zielordner>/IOHIDLib.plugin
# Installiert wird nach /System/Library/Extensions/IOHIDFamily.kext/Contents/PlugIns/. PureDarwin-Quelltext: $PD_SRC oder ein eigener Klon.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:?Zielordner}"
work="${CLOKEOS_WORK:-$HOME/ClokeOS-work}"
rev=0e59641d2b3c676192195c5d7a1b332f41ff1288   # PureDarwin, nur die Kopfdateien
pd="${PD_SRC:-$HOME/ClokeOS-work/pd26/pd}"
if ! git -C "$pd" cat-file -e "$rev" 2>/dev/null; then
  pd="$work/src/PureDarwin.git"
  [ -d "$pd" ] || git clone -q --bare --filter=blob:none https://github.com/PureDarwin/PureDarwin.git "$pd"
fi
tag=IOHIDFamily-1446.140.2
src="$work/src/$tag"
[ -d "$src/IOHIDLib" ] || git -c advice.detachedHead=false clone -q --depth 1 -b "$tag" https://github.com/apple-oss-distributions/IOHIDFamily.git "$src"
b="$work/tmp/iohidlib"; rm -rf "$b"; mkdir -p "$b/pd" "$b/inc/IOKit/hid" "$b/inc/CoreFoundation" "$b/inc/os"
iokit=src/Libraries/IOKit/iokituser/include kext=src/Kernel/Extensions/IOHIDFamily
git -C "$pd" archive "$rev" "$iokit" "$kext/include" "$kext/IOHIDFamily" | tar -x -C "$b/pd"
for f in "$b/pd/$kext"/include/IOKit/hid/*.h; do   # IOKitUsers eigene Fassungen gehen vor
  [ -e "$b/pd/$iokit/IOKit/hid/$(basename "$f")" ] || cp "$f" "$b/inc/IOKit/hid/"
done
cat > "$b/inc/CoreFoundation/CFRuntime.h" <<'H'
#pragma once
#include <CoreFoundation/CoreFoundation.h>
typedef struct __CFRuntimeBase { uintptr_t _cfisa; uint64_t _cfinfoa; } CFRuntimeBase;
typedef struct { CFIndex version; const char *className; void *f[11]; } CFRuntimeClass;
H
cat > "$b/inc/os/assumes.h" <<'H'
#pragma once
#define os_assumes(e) (e)
#define os_assumes_zero(e) (e)
#define os_assert(e) do { if (!(e)) __builtin_trap(); } while (0)
#define os_assert_zero(e) do { if (e) __builtin_trap(); } while (0)
H
printf '#define IOHIDFAMILY_HID_TRACE_ENABLED() 0\n#define IOHIDFAMILY_HID_TRACE(...) ((void)0)\n' > "$b/inc/IOHIDFamilyProbe.h"
p="$out/IOHIDLib.plugin/Contents"; rm -rf "$out/IOHIDLib.plugin"; mkdir -p "$p/MacOS"
bins=()
for a in arm64 x86_64; do
  CC=(clang -arch "$a" -mmacosx-version-min=11.0 -O2 -w -fobjc-arc -fno-stack-check -fvisibility=hidden -ffile-prefix-map="$work/"=
      -D__ASSERT_MACROS_DEFINE_VERSIONS_WITHOUT_UNDERSCORES=1 '-DkIOHIDRequiresTCCAuthorizationKey="RequiresTCCAuthorization"'
      -I"$b/inc" -I"$b/pd/$iokit" -I"$src/IOHIDLib" -I"$b/pd/$kext/IOHIDFamily" -I"$src/IOHIDSystem/IOKit/hidsystem")
  objs=()
  for f in "$src"/IOHIDLib/{HIDLibElement.m,IOHIDDeviceClass.m,IOHIDIUnknown2.m,IOHIDObsoleteDeviceClass.m,IOHIDQueueClass.mm,IOHIDTransactionClass.m} "$here/factory.m"; do
    o="$b/$(basename "$f").$a.o"; std=(); [ "${f##*.}" = mm ] && std=(-std=gnu++17)
    "${CC[@]}" ${std[@]+"${std[@]}"} -c "$f" -o "$o"; objs+=("$o")
  done
  clang -arch "$a" -mmacosx-version-min=11.0 -bundle -Wl,-no_fixup_chains -framework Foundation -framework CoreFoundation -framework IOKit \
    -Wl,-undefined,dynamic_lookup -lc++ -o "$b/IOHIDLib.$a" "${objs[@]}"
  bins+=("$b/IOHIDLib.$a")
done
lipo -create "${bins[@]}" -output "$p/MacOS/IOHIDLib"
sed -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.apple.iokit.IOHIDLib/; s/\$(IOHIDFAMILY_VERSION)/1446.140.2/; s/\$(IOHIDFAMILY_COPYRIGHT)/Copyright Apple Inc., APSL 2.0/' \
  "$src/IOHIDLib/Info-IOHIDLib.plist" > "$p/Info.plist"
codesign -f -s - "$out/IOHIDLib.plugin" 2>/dev/null
echo "$out/IOHIDLib.plugin"
