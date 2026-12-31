#!/bin/bash
# base.sh - macht aus PureDarwins arm64-Desktop für den ThinkPad X13s ein Basis-Abbild für virtuelle Maschinen (QEMU virt, UTM).
#
#   pd26/arm64/base.sh <puredarwin-arm64-x13s-...img> <puredarwin-...-arm64.img für virt> <kernel> <ausgabe.img>
#
# PureDarwin veröffentlicht für arm64-VMs nur ein kleines Abbild ohne Desktop; das volle gibt es für den X13s. Dessen System ist
# dasselbe, nur Lader, Kernel und Mesa gehören zum Gerät. Von der VM-Variante (nix: image-arm64-virt-wayland) kommen deshalb die
# Aufteilung der Platte, der Lader mit boot-args.txt und Mesa mit virgl; der Kernel ist die Sammlung für das Board "virt"
# (nix: kc.arm64.virt.release mit pd26/arm64/pd.patch). Ergebnis: Eingabe für pd26/build.sh, der Dateiname muss "-arm64.img" enden.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; top="$(cd "$here/../.." && pwd)"
source "$top/config.sh" >/dev/null
x13s="$1" virt="$2" kernel="$3" out="$4"
sbin="$(dirname "$DEBUGFS")"; tmp="$(mktemp -d "${TMPDIR:-/tmp}/base-arm64.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
read -r xs xn < <(gpt_part "$x13s" "$GUID_LINUX_FS"); read -r vs vn < <(gpt_part "$virt" "$GUID_LINUX_FS")

echo "Wurzel: $((xn / 2048)) MiB aus dem X13s-Abbild, wächst auf $((vn / 2048)) MiB"
python3 -I - "$x13s" $((xs * 512)) $((xn * 512)) "$tmp/root.ext4" $((vn * 512)) <<'PY'
import sys
src, off, n, dst, full = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], int(sys.argv[5])
with open(src, 'rb') as a, open(dst, 'wb') as b:
    a.seek(off)
    for i in range(0, n, 1 << 20):
        d = a.read(min(1 << 20, n - i))
        if d.strip(b'\0'): b.seek(i); b.write(d)
    b.truncate(full)
PY
"$sbin/e2fsck" -fy "$tmp/root.ext4" >/dev/null || [ $? = 1 ]
"$sbin/resize2fs" "$tmp/root.ext4" >/dev/null 2>&1
"$sbin/e2fsck" -fn "$tmp/root.ext4" >/dev/null || { echo "Dateisystem nach dem Vergrößern nicht sauber" >&2; exit 1; }

rm -f "$out"
python3 -I - "$virt" "$tmp/root.ext4" "$out" $((vs * 512)) $((vn * 512)) <<'PY'
import sys, os
virt, root, out, off, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
size = os.path.getsize(virt)
def copy(a, b, src, dst, n):
    a.seek(src)
    for i in range(0, n, 1 << 20):
        d = a.read(min(1 << 20, n - i))
        if d.strip(b'\0'): b.seek(dst + i); b.write(d)
with open(virt, 'rb') as a, open(root, 'rb') as r, open(out, 'wb') as b:
    copy(a, b, 0, 0, off)                                   # GPT und EFI-Partition
    copy(r, b, 0, off, n)                                   # die neue Wurzel
    copy(a, b, off + n, off + n, size - off - n)            # Sicherung der GPT
    b.truncate(size)
PY
mcopy -o -i "$out@@1048576" "$kernel" ::/EFI/BOOT/kernel
# slto_us/tlto_us: Hält der Wirt eine virtuelle CPU an, während sie eine Sperre hat, gibt der Kernel sonst nach 125 ms mit einer Panik auf
# (Mac unter Last); ml-timeout-lock-panic-scale verlängert dieselbe Frist der Mutexe von 0,5 auf 20 s. Ohne serial_video_mirror und vgpu_debug, sie bremsen nur (jede Protokollzeile auf den Bildschirm, jeder Bildwechsel ins Protokoll)
printf '%s' "debug=0x218 -nogzalloc_mode keepsyms=1 serial=3 gopconsole=1 -noprogress slto_us=10000000 tlto_us=10000000 ml-timeout-lock-panic-scale=40" > "$tmp/boot-args.txt"
mcopy -o -i "$out@@1048576" "$tmp/boot-args.txt" ::/EFI/BOOT/boot-args.txt

echo "Mesa mit virgl"
fs="$virt?offset=$((vs * 512))"; args=()
for f in $("$DEBUGFS" -R "ls -p /usr/lib" "$fs" 2>/dev/null | cut -d/ -f6 | grep -E '^lib(EGL|GL|GLESv2|gallium|gbm|drm|drm_etnaviv|drm_freedreno|pd_virgl_shim)[.-]' | grep -v '^libGLU'); do
  "$DEBUGFS" -R "dump /usr/lib/$f $tmp/$f" "$fs" >/dev/null 2>&1
  [ -s "$tmp/$f" ] && args+=("$tmp/$f=/usr/lib/$f")
done
# und die Header dazu, gegen die pd26/compositor/sysroot.sh und macapps bauen
mkdir -p "$tmp/inc"
for d in /usr/include/EGL /usr/include/GL /usr/include/GLES2 /usr/include/GLES3 /usr/include/KHR /include/libdrm /include/X11; do
  mkdir -p "$tmp/inc$(dirname $d)"; "$DEBUGFS" -R "rdump $d $tmp/inc$(dirname $d)" "$fs" >/dev/null 2>&1 || true
  [ -d "$tmp/inc$d" ] && args+=("$tmp/inc$d=$d")
done
for f in xf86drm.h xf86drmMode.h xf86drmPuredarwin.h pd_virgl_shim.h; do
  "$DEBUGFS" -R "dump /include/$f $tmp/inc/include/$f" "$fs" >/dev/null 2>&1; [ -s "$tmp/inc/include/$f" ] && args+=("$tmp/inc/include/$f=/include/$f")
done
echo "  ${#args[@]} Bibliotheken und Header"
"$top/pd26/inject.sh" "$out" "${args[@]}" | tail -1
fs="$out?offset=$((vs * 512))"
# Vulkan für Adreno gehört zum Gerät, in der VM bliebe es ein toter Treiber
for f in /usr/lib/libvulkan_freedreno.dylib; do "$DEBUGFS" -w -R "rm $f" "$fs" 2>&1 | grep -v "^debugfs " || true; done
# Zugaben, die PureDarwin für arm64 (noch) nicht baut: ein Ordner mit dem Aufbau des Abbilds, z. B. bin/bash (arm64/bash.sh),
# WebKitGTK (webkit/build.sh ablage) und lib/gio/modules/libgiognutls.so (webkit/build.sh tls)
if [ -n "${CLOKEOS_ARM64_EXTRA:-}" ]; then
  echo "Zugaben"; args=(); while IFS= read -r f; do args+=("@$CLOKEOS_ARM64_EXTRA/$f=/$f"); done < <(cd "$CLOKEOS_ARM64_EXTRA" && find . -mindepth 1 -maxdepth 1 -type d | sed 's|^\./||')
  "$top/pd26/inject.sh" "$out" "${args[@]}" >/dev/null
fi
# PDs posix_spawnattr_init lässt psa_4k ungesetzt, Programmstarts scheitern dann zufällig (arm64/spawn4k.py)
k="$tmp/libsystem_kernel.dylib"; "$DEBUGFS" -R "dump /usr/lib/system/libsystem_kernel.dylib $k" "$fs" >/dev/null 2>&1
python3 -I "$top/pd26/arm64/spawn4k.py" "$k"; codesign -f -s - "$k" 2>/dev/null
"$top/pd26/inject.sh" "$out" "$k=/usr/lib/system/libsystem_kernel.dylib" >/dev/null
# libepoxy (GTK, WebKit) öffnet libEGL.dylib ohne Versionsnummer
for v in EGL.1 GLESv2.2; do
  "$DEBUGFS" -R "stat /usr/lib/lib${v%.*}.dylib" "$fs" 2>/dev/null | grep -q 'Type:' || "$DEBUGFS" -w -R "symlink /usr/lib/lib${v%.*}.dylib lib$v.dylib" "$fs" >/dev/null 2>&1
done
"$sbin/e2fsck" -fn "$fs" >/dev/null 2>&1 || "$sbin/e2fsck" -fy "$fs" >/dev/null 2>&1 || true
echo "fertig: $out"
