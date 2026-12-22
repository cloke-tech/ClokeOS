#!/bin/bash
# ClokeOS auf PureDarwin 26.5: Kernel Collection (EFI/BOOT/kernel) mit ClokeOS-Korrekturen an PDs Treibern.
#   pd26/kernel.sh [ausgabe]     Standard: ~/ClokeOS-work/out/pd26/kernel
# Wie kext/build.sh (3.0): Header, Kernel, Treiber, kc-builder und pd-rebuild-kc kommen aus dem PD-26.5-Image,
# PDs Quellen aus dem Checkout ~/ClokeOS-work/pd26/pd (src/Kernel/Extensions). Neu gebaut wird:
#   PDACPIPlatform mit kernel/pdacpi-i2c-pci.patch: I2C-Controller als PCI-Geräte (Touchpad des HP 15s)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
source "$top/config.sh" >/dev/null
img="${CLOKEOS_PD26_BASE:-$HOME/ClokeOS-work/download/pd-2026.12/puredarwin-wayland-2026.12.20261212.1945.24f0058-x86_64.img}"
pd="${CLOKEOS_PD26_SRC:-$HOME/ClokeOS-work/pd26/pd}"
# Quellenstand des Basis-Images (v2026.12): Treiber und Header müssen zum Kernel darin passen
ref="${CLOKEOS_PD26_REF:-24f00589e84cc911d6961633c03e34043744c4e5}"
out="${1:-$HOME/ClokeOS-work/out/pd26/kernel}"
b="$HOME/ClokeOS-work/sysroot/kc-pd26-$(basename "$img" .img | tail -c 20)"
if [ ! -f "$b/.fertig2" ]; then
  rm -rf "$b"; mkdir -p "$b/headers" "$b/root" "$b/avail"
  read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS"); fs="$img?offset=$((s * 512))"
  "$DEBUGFS" -R "rdump /System/Library/Frameworks/Kernel.framework/Versions/A/Headers $b/headers" "$fs" >/dev/null 2>&1
  # private Header: damit baut PureDarwin seine Treiber (getypte OSObject-Allokation), die öffentlichen passen nicht
  "$DEBUGFS" -R "rdump /System/Library/Frameworks/Kernel.framework/Versions/A/PrivateHeaders $b/headers" "$fs" >/dev/null 2>&1
  "$DEBUGFS" -R "rdump /System/Library/Extensions $b/root" "$fs" >/dev/null 2>&1
  "$DEBUGFS" -R "rdump /System/Library/Kernels $b/root" "$fs" >/dev/null 2>&1
  for f in /usr/bin/kc-builder /usr/sbin/pd-rebuild-kc /usr/lib/libSystem.B.dylib; do
    "$DEBUGFS" -R "dump $f $b/$(basename "$f")" "$fs" >/dev/null 2>&1; done
  for h in Availability.h AvailabilityInternal.h AvailabilityInternalLegacy.h AvailabilityMacros.h AvailabilityVersions.h TargetConditionals.h; do
    "$DEBUGFS" -R "dump /usr/include/$h $b/avail/$h" "$fs" >/dev/null 2>&1; done
  chmod +x "$b/kc-builder"
  [ -s "$b/headers/Headers/IOKit/IOService.h" ] && [ -s "$b/kc-builder" ] || { echo "Nicht aus dem Image geholt" >&2; exit 1; }
  touch "$b/.fertig2"
fi
tmp="$HOME/ClokeOS-work/tmp/pd26-kernel"; rm -rf "$tmp"; mkdir -p "$tmp" "$(dirname "$out")"
sdk=$(xcrun --show-sdk-path)
cflags=(-target x86_64-apple-macos11 -mkernel -mno-red-zone -fno-builtin -fno-common -nostdinc -I"$b/headers/PrivateHeaders" -I"$b/headers/Headers" -idirafter "$b/avail"
        -isystem "$(clang -print-resource-dir)/include" -DKERNEL -DKERNEL_PRIVATE -fno-stack-protector -O2 -Wno-everything)

# PDACPIPlatform mit Patch; interne IOKit-Header (IOCPU.h) aus PDs xnu, alles aus dem festen Stand $ref
git -C "$pd" cat-file -e "$ref^{commit}" 2>/dev/null || git -C "$pd" fetch -q --depth 1 origin "$ref"
git -C "$pd" archive "$ref" src/Kernel/Extensions/PDACPIPlatform src/Kernel/Extensions/IOACPIFamily/include \
  src/Kernel/Extensions/AppleAPIC src/Kernel/Extensions/PDSPIFamily/include | (mkdir -p "$tmp/pd" && tar -x -C "$tmp/pd")
mkdir -p "$tmp/inc/IOKit" "$tmp/inc/i386"
for h in iokit/IOKit/IOCPU.h iokit/IOKit/IOPlatformActions.h osfmk/i386/pal_routines.h; do
  git -C "$pd" show "$ref:src/Kernel/xnu/$h" > "$tmp/inc/${h#*/}"; done
src="$tmp/PDACPIPlatform"; cp -R "$tmp/pd/src/Kernel/Extensions/PDACPIPlatform" "$src"
patch -s -p1 -d "$src" < "$here/kernel/pdacpi-i2c-pci.patch"
# ClokeOS: der Controller des HP (Alder Lake, über PCI gefunden) hat keine ACPI-Kennung und hieße nur "i2c";
# PDDesignWareI2C bindet sich aber nur an Intel-/AMD-Namen. INT33C3 ist ein DesignWare-Kern von Intel, der Treiber
# nimmt die Takt-Zähler aus dem, was die Firmware gesetzt hat.
python3 - "$src/PDACPII2C.cpp" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
a = '        uacpi_free_id_string(hid);\n    }\n'
assert s.count(a) == 1, "PDACPII2C: Stelle für den Namen nicht gefunden"
s = s.replace(a, a + '    if (strcmp(name, "i2c") == 0)\n        strlcpy(name, "INT33C3", sizeof(name));\n')
open(p, 'w').write(s)
PY
pf=("${cflags[@]}" -I"$src/uacpi/include" -I"$tmp/pd/src/Kernel/Extensions/IOACPIFamily/include" -I"$tmp/pd/src/Kernel/Extensions/AppleAPIC" -I"$tmp/pd/src/Kernel/Extensions/PDSPIFamily/include" -I"$tmp/inc" -include "$top/kext/pdacpi/ipi_handler_t.h")
objs=()
for c in "$src"/*.cpp; do o="$tmp/$(basename "$c" .cpp).o"
  clang++ "${pf[@]}" -fapple-kext -std=gnu++17 -fno-exceptions -fno-rtti -nostdinc++ -c "$c" -o "$o"; objs+=("$o"); done
for c in "$src"/uacpi/source/*.c; do o="$tmp/uacpi-$(basename "$c" .c).o"
  clang "${pf[@]}" -std=c11 -ffreestanding -c "$c" -o "$o"; objs+=("$o"); done
cat > "$tmp/info.c" <<'C'
extern kern_return_t _start(kmod_info_t *ki, void *data);
extern kern_return_t _stop(kmod_info_t *ki, void *data);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(org.puredarwin.driver.PDACPIPlatform, "1.0.0", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
C
clang "${cflags[@]}" -include "$b/headers/Headers/mach/kmod.h" -c "$tmp/info.c" -o "$tmp/info.o"
ext="$tmp/Extensions"; mkdir -p "$ext"
for k in "$b"/root/Extensions/*.kext; do ln -s "$k" "$ext/"; done
rm "$ext/PDACPIPlatform.kext"; k="$ext/PDACPIPlatform.kext"; mkdir -p "$k/Contents/MacOS"
cp "$b/root/Extensions/PDACPIPlatform.kext/Contents/Info.plist" "$k/Contents/"
clang++ -target x86_64-apple-macos11 -bundle -undefined dynamic_lookup -nostdlib -Wl,-no_fixup_chains \
  -L"$sdk/usr/lib" "${objs[@]}" "$tmp/info.o" -lkmodc++ -lkmod "$b/libSystem.B.dylib" \
  -o "$k/Contents/MacOS/PDACPIPlatform" 2> >(grep -v 'built for newer' >&2)
! nm -u "$k/Contents/MacOS/PDACPIPlatform" | grep -q chkstk_darwin || { echo "PDACPIPlatform ruft ___chkstk_darwin" >&2; exit 1; }

# WLAN-Treiber rtw88 (pd26/wifi.sh)
source "$here/wifi.sh"

# Kernel Collection mit PDs eigener Liste (pd-rebuild-kc), kc-builder über Rosetta
runner=(); [ "$(uname -m)" = arm64 ] && runner=(arch -x86_64)
sed -e "s|^KEXTS=/System/Library/Extensions|KEXTS=$ext|" -e "s|/System/Library/Kernels/kernel\*|$b/root/Kernels/kernel*|" \
    -e "s|^/usr/bin/kc-builder|${runner[*]} $b/kc-builder|" "$b/pd-rebuild-kc" > "$tmp/rebuild.sh"
# Wie PDs Bau (nix/pkgs/toolchain/kc.nix): die codelosen KPI-Pakete aus System.kext mitgeben. pd-rebuild-kc im
# Image lässt sie weg, die so gebaute Sammlung stürzt beim Start ab
git -C "$pd" archive "$ref" src/Kernel/xnu/config/System.kext | tar -x -C "$tmp/pd"
codeless=""
for p in "$tmp/pd/src/Kernel/xnu/config/System.kext/PlugIns"/*.kext; do
  n="$tmp/codeless/$(basename "$p")"; mkdir -p "$n"
  sed -e 's/###KERNEL_VERSION_LONG###/25.5.0/g' -e 's/###KERNEL_VERSION_SHORT###/25.5/g' "$p/Info.plist" > "$n/Info.plist"
  codeless="$codeless -codeless $n"
done
sed -i '' "s|/kc-builder \"\$@\"|/kc-builder \"\$@\" $codeless|" "$tmp/rebuild.sh"
awk '{ print } /-kext "\$KEXTS\/PDFBSDrtw89.kext"/ { sub(/rtw89/, "rtw88"); print }' "$tmp/rebuild.sh" > "$tmp/rebuild.tmp" && mv "$tmp/rebuild.tmp" "$tmp/rebuild.sh"
grep -q "PDFBSDrtw88.kext" "$tmp/rebuild.sh" || { echo "rtw88 nicht in der Liste" >&2; exit 1; }
grep -q -- "-codeless" "$tmp/rebuild.sh" || { echo "pd-rebuild-kc sieht anders aus als erwartet" >&2; exit 1; }
bash "$tmp/rebuild.sh" "$out" > "$tmp/kc.log" 2>&1 || { tail -20 "$tmp/kc.log" >&2; exit 1; }
# Die Zusatzsammlung des Basis-Images (i915, amdgpu, nouveau, radeon, iwlwifi, ...) gehört fest zu PDs Boot-Kernel. An den neuen
# anpassen, sonst lädt der Kernel sie nicht. Ausgabe: <ausgabe>.aux.kc, im Image /Library/KernelCollections/AuxiliaryKernelExtensions.kc
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
"$DEBUGFS" -R "dump /Library/KernelCollections/AuxiliaryKernelExtensions.kc $tmp/aux.kc" "$img?offset=$((s * 512))" >/dev/null 2>&1
mcopy -o -i "$img@@1048576" ::/EFI/BOOT/kernel "$tmp/kernel.base"
python3 "$here/aux-relink.py" "$tmp/kernel.base" "$tmp/aux.kc" "$out" "$out.aux.kc"
echo "Kernel Collection: $out"
