#!/bin/bash
# a64run (arm64-Mac-Programme auf x86_64, docs/pd26.md) in ein fertiges x86_64-Image einbauen: Übersetzer, exec-Haken, die
# arm64-Systembibliotheken unter /Library/ClokeOS/arm64, Lizenzhinweise und der Haken in /etc/profile und /etc/zshrc.
#
#   pd26/a64run.sh <pd-basisimage> <image> <stage>
#
# Braucht rustup (xlat/build-stela.sh) und ein arm64-Image von PureDarwin 26.5 für die Gast-Bibliotheken (A64_IMG). Fehlt eins,
# wird nichts eingebaut; CLOKEOS_NO_A64=1 lässt es weg.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
base="$1" img="$2" st="$3"
[ -z "${CLOKEOS_NO_A64:-}" ] || exit 0
export CLOKEOS_ARCH=x86_64 CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
# das Argon-Image hat auch die Swift-Laufzeit, das Wayland-Image nicht
# die Abbilder dürfen gepackt daliegen
d="$WORK/download/pd-26.5"
if [ -z "${A64_IMG:-}" ] && ! compgen -G "$d/puredarwin-argon-26.5.*-arm64.img" >/dev/null && ! compgen -G "$d/puredarwin-wayland-26.5.*-arm64.img" >/dev/null; then
  z="$(ls "$d"/puredarwin-argon-26.5.*-arm64.img.zst 2>/dev/null | tail -1 || true)"
  [ -z "$z" ] || zstd -q -d "$z" -o "${z%.zst}"
fi
arm="${A64_IMG:-$(ls "$WORK"/download/pd-26.5/puredarwin-argon-26.5.*-arm64.img 2>/dev/null | tail -1 || true)}"
[ -n "$arm" ] || arm="$(ls "$WORK"/download/pd-26.5/puredarwin-wayland-26.5.*-arm64.img 2>/dev/null | tail -1 || true)"
if ! command -v rustup >/dev/null || [ ! -f "$arm" ]; then
  echo "a64run: übersprungen (rustup oder arm64-Image fehlt: ${arm:-$WORK/download/pd-26.5/...-arm64.img})" >&2
  exit 0
fi
rm -rf "$st"; mkdir -p "$st/x86lib" "$st/stage/etc"
# gegen die libSystem des Basis-Images linken; /etc aus dem fertigen Image (pd26/macsys.sh hat profile und zshrc schon geändert)
read -r s _ < <(gpt_part "$base" "$GUID_LINUX_FS")
"$DEBUGFS" -R "dump /usr/lib/libSystem.B.dylib $st/x86lib/libSystem.B.dylib" "$base?offset=$((s * 512))" >/dev/null 2>&1
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
for f in profile zshrc; do
  "$DEBUGFS" -R "dump /etc/$f $st/stage/etc/$f" "$img?offset=$((s * 512))" >/dev/null 2>&1
  [ -s "$st/stage/etc/$f" ] || { echo "a64run: /etc/$f fehlt im Image" >&2; exit 1; }
done
[ -s "$st/x86lib/libSystem.B.dylib" ] || { echo "a64run: keine libSystem im Basis-Image" >&2; exit 1; }
A64_IMG="$arm" A64_LIBS="$st/x86lib" "$top/xlat/image.sh" "$st/stage" "$st/unused.cmds"
[ -x "$st/stage/usr/bin/a64run" ] || { echo "a64run: nicht gebaut" >&2; exit 1; }
printf '\n# arm64-Programme: exec-Haken laden (xlat/image.sh)\n[ -r /etc/clokeos-xlat.zsh ] && . /etc/clokeos-xlat.zsh\n' >> "$st/stage/etc/zshrc"
s="$st/stage"
# libSystem des Gastes mit libclokeos_compat wie im arm64-Image (pd26/macsys.sh): PDs eigene hat ein falsches ___chkstk_darwin, an dem jedes
# Programm mit Stapelrahmen über 4 KiB scheitert (Swifts JSONEncoder), und ihr fehlen Funktionen, die Mac-Programme binden
CLOKEOS_ARCH=arm64 "$top/libcompat/build.sh" "$s/Library/ClokeOS/arm64" "$arm" 2>&1 | grep -v -E "warning|^ld: " | tail -1
[ -s "$s/Library/ClokeOS/arm64/usr/lib/system/libclokeos_compat.dylib" ] || { echo "a64run: libclokeos_compat (arm64) fehlt" >&2; exit 1; }
# arm64-Mac-Frameworks für Cocoa-Programme ohne x86_64-Teil; CLOKEOS_NO_A64_MACFW=1 lässt sie weg (dann nur Konsolenprogramme)
[ -n "${CLOKEOS_NO_A64_MACFW:-}" ] || "$here/a64-macfw.sh" "$arm" "$s/Library/ClokeOS/arm64" || { echo "a64run: arm64-Mac-Frameworks fehlen" >&2; exit 1; }
# MIME- und .desktop-Dateien aus image.sh braucht die Mac-Oberfläche von pd26 nicht
"$here/inject.sh" "$img" "$s/usr/bin/a64run=/usr/bin/a64run" "$s/usr/lib/libxlat-exec.dylib=/usr/lib/libxlat-exec.dylib" \
  "@$s/Library/ClokeOS/arm64=/Library/ClokeOS/arm64" "$s/share/licenses/a64run=/share/licenses/a64run" \
  "$s/etc/profile=/etc/profile" "$s/etc/zshrc=/etc/zshrc" "$s/etc/clokeos-xlat.zsh=/etc/clokeos-xlat.zsh" | tail -1
