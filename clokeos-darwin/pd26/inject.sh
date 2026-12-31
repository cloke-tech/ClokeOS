#!/bin/bash
# Schreibt Dateien in die ext4-Wurzel eines PureDarwin-26.5-Images (VM aus). Fehlende Ordner werden angelegt.
#   pd26/inject.sh <image> <quelle>=<ziel im image> [...]
# Ist die Quelle ein Ordner, kommt er ganz hinein (Dateien und Unterordner, symbolische Links als Kopie ihres Ziels).
# Mit "@" vor dem Ordner (@<ordner>=<ziel>) kommt er als echter Baum hinein: symbolische Links bleiben Links, Rechte
# (auch setuid) bleiben, Besitzer root. So kommt z. B. das Alpine-Wurzelverzeichnis für tux (/TUX) ins Image.
# "-=<ordner im image>" entfernt einen Ordner mit allem darin, z. B. Bilder oder Programme aus dem Basis-Image, die ClokeOS ersetzt.
# CLOKEOS_INJECT_LIST=<datei> hängt die Paare dort an; pd26/build.sh macht daraus das Update-Archiv.
set -euo pipefail
source "$(dirname "$0")/../config.sh" >/dev/null
img="$1"; shift
[ -z "${CLOKEOS_INJECT_LIST:-}" ] || printf '%s\n' "$@" >> "$CLOKEOS_INJECT_LIST"
# Wurzelpartition "Darwin ext4 Root" (Linux-Dateisystem-GUID) suchen
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
cmds=$(mktemp)
# Ordner in einzelne Dateien auflösen
pairs=()
tree() { # <ordner> <ziel>: Baum mit Links, Rechten, Besitzer 0
  local src="$1" dst="$2" f m
  echo "mkdir \"$dst\"" >> "$cmds"
  while IFS= read -r f; do
    f="${f#./}"; [ "$f" = . ] && continue
    m=$(stat -f %p "$src/$f")
    if [ -L "$src/$f" ]; then
      echo "rm \"$dst/$f\"" >> "$cmds"; echo "symlink \"$dst/$f\" \"$(readlink "$src/$f")\"" >> "$cmds"
    elif [ -d "$src/$f" ]; then
      echo "mkdir \"$dst/$f\"" >> "$cmds"; echo "sif \"$dst/$f\" mode 0$m" >> "$cmds"
    else
      echo "rm \"$dst/$f\"" >> "$cmds"; echo "write \"$src/$f\" \"$dst/$f\"" >> "$cmds"; echo "sif \"$dst/$f\" mode 0$m" >> "$cmds"
    fi
    [ -L "$src/$f" ] || { echo "sif \"$dst/$f\" uid 0" >> "$cmds"; echo "sif \"$dst/$f\" gid 0" >> "$cmds"; }
  done < <(cd "$src" && find . ! -name '._*' ! -name .DS_Store)
}
weg() { # <ordner im image>: mit Unterordnern
  local m f
  while IFS=/ read -r _ _ m _ _ f _; do
    case "$f" in ""|.|..) continue ;; esac
    case "$m" in 04*) weg "$1/$f" ;; *) echo "rm \"$1/$f\"" >> "$cmds" ;; esac
  done < <("$DEBUGFS" -R "ls -p \"$1\"" "$img?offset=$((s * 512))" 2>/dev/null)
  echo "rmdir \"$1\"" >> "$cmds"
}
for pair in "$@"; do
  case "$pair" in -=*) weg "${pair#-=}"; continue ;; esac
  case "$pair" in @*) src="${pair%%=*}"; src="${src#@}"; dst="${pair#*=}"
    p=""; IFS=/ read -ra parts <<< "$(dirname "${dst#/}")"
    for part in "${parts[@]}"; do [ -n "$part" ] && p="$p/$part" && echo "mkdir \"$p\"" >> "$cmds"; done
    tree "$src" "$dst"; continue ;; esac
  src="${pair%%=*}" dst="${pair#*=}"
  if [ -d "$src" ]; then
    while IFS= read -r f; do pairs+=("$src/$f=$dst/$f"); done < <(cd "$src" && find -L . -type f ! -name '._*' ! -name .DS_Store | sed 's|^\./||')
  else
    pairs+=("$pair")
  fi
done
set -- ${pairs[@]+"${pairs[@]}"}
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
