#!/bin/bash
# Android-Apps für PureDarwin 26.5 (docs/android-apps.md): kleine Teile fürs Image; die Laufzeit selbst (Android Translation Layer und
# ART aus Alpine, rund 260 MB zu laden) holt cloke bei der ersten App nach /TUX-android.
#
#   pd26/android.sh <pd-image> <stage>     nach pd26/tux.sh; danach in <stage>/inject.args die Paare für pd26/inject.sh
#   pd26/android.sh --image <image>        Nacharbeit am fertigen Image: Ordner /TUX-android, arm64-Kernel (pd26/arm64/lowmem.py)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
if [ "$1" = --image ]; then
  img="$2"
  source "$top/config.sh" >/dev/null
  # ein gewöhnlicher Benutzer darf die Laufzeit installieren, wie er auch nach /Applications darf (root:staff 0775)
  read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
  printf 'mkdir /TUX-android\nsif /TUX-android mode 040775\nsif /TUX-android uid 0\nsif /TUX-android gid 20\n' > "$img.cmd"
  "$DEBUGFS" -w -f "$img.cmd" "$img?offset=$((s * 512))" >/dev/null 2>&1; rm -f "$img.cmd"
  # arm64: ART braucht Speicher unter 4 GiB, das lässt XNU erst mit diesem Patch zu
  if [ "${CLOKEOS_ARCH:-x86_64}" = arm64 ]; then
    read -r e _ < <(gpt_part "$img" "$GUID_ESP")
    k=$(mktemp); trap 'rm -f "$k"' EXIT
    mcopy -o -i "$img@@$((e * 512))" ::/EFI/BOOT/kernel "$k"
    python3 -I "$here/arm64/lowmem.py" "$k"
    mcopy -o -i "$img@@$((e * 512))" "$k" ::/EFI/BOOT/kernel
  fi
  exit
fi
img="$1" st="$2"
export CLOKEOS_ARCH="${CLOKEOS_ARCH:-x86_64}" CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
rm -rf "$st"; mkdir -p "$st/lib"
"$top/android/build.sh" "$CLOKE_ARCH" "$st/lib/libclokeos-atl.so"
cp "$top/android/android-run" "$top/android/apkfile.py" "$top/android/cloke_android.py" "$top/android/probe/clokeos-probe.jar" \
   "$top/android/clokeos-api.dex" "$top/android/clokeos-api.dex.txt" "$st/lib/"
chmod 755 "$st/lib/android-run" "$st/lib/libclokeos-atl.so"
echo "$st/lib=/usr/libexec/clokeos-android" > "$st/inject.args"
low="$(dirname "$(TUX_PD_IMG="$img" "$top/tux/build.sh" "$CLOKE_ARCH" | tail -1)")/tux-low"
[ -x "$low" ] || { echo "tux-low fehlt" >&2; exit 1; }
cp "$low" "$st/tux-low"
echo "$st/tux-low=/usr/bin/tux-low" >> "$st/inject.args"
echo "Android: $(du -sh "$st" | cut -f1), $(wc -l < "$st/inject.args") Einträge"
