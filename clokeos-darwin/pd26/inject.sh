#!/bin/bash
# Schreibt Dateien in die ext4-Wurzel eines PureDarwin-26.5-Images (VM aus). Fehlende Ordner werden angelegt.
#   pd26/inject.sh <image> <quelle>=<ziel im image> [...]
set -euo pipefail
source "$(dirname "$0")/../config.sh" >/dev/null
img="$1"; shift
# Wurzelpartition "Darwin ext4 Root" (Linux-Dateisystem-GUID) suchen
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
cmds=$(mktemp)
for pair in "$@"; do
  src="${pair%%=*}" dst="${pair#*=}"
  [ -f "$src" ] || { echo "fehlt: $src" >&2; exit 1; }
  p=""; IFS=/ read -ra parts <<< "$(dirname "${dst#/}")"
  for part in "${parts[@]}"; do [ -n "$part" ] && p="$p/$part" && echo "mkdir \"$p\"" >> "$cmds"; done
  echo "rm \"$dst\"" >> "$cmds"
  echo "write \"$src\" \"$dst\"" >> "$cmds"
  # debugfs übernimmt die Rechte der Quelle nicht immer: ausführbare Dateien ausdrücklich 0755
  [ -x "$src" ] && echo "sif \"$dst\" mode 0100755" >> "$cmds"
done
"$DEBUGFS" -w -f "$cmds" "$img?offset=$((s * 512))" 2>&1 | grep -i -E "error|not found|no such" | grep -v -E "^rm|mkdir" || true
rm -f "$cmds"
echo "geschrieben: $# Datei(en) nach $img"
