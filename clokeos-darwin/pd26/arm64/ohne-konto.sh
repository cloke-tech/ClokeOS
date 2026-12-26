#!/bin/bash
# ohne-konto.sh <arm64-abbild>: nimmt PureDarwins Konto "user" aus einem Abbild (VM aus) und meldet den Einrichtungsassistenten an,
# dasselbe wie Installer/pdinstall beim Installieren.
set -euo pipefail
source "$(dirname "$0")/../../config.sh" >/dev/null
read -r s _ < <(gpt_part "$1" "$GUID_LINUX_FS"); fs="$1?offset=$((s * 512))"
q() { "$DEBUGFS" -R "$1" "$fs" 2>/dev/null; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; c="$t/cmds"; : > "$c"
db=/private/var/db
baum() { # Befehle zum Löschen eines Ordners samt Inhalt
  local d="$1" m n
  while IFS=/ read -r _ _ m _ _ n _; do
    case "$n" in ""|.|..) continue ;; esac
    if [ "${m:0:3}" = 040 ]; then baum "$d/$n"; else echo "rm \"$d/$n\"" >> "$c"; fi
  done < <(q "ls -p \"$d\"")
  echo "rmdir \"$d\"" >> "$c"
}
neu() { # <pfad> <sed-ausdruck>: Datei ohne die Zeile zurückschreiben, Rechte bleiben
  local n m; n="$t/$(basename "$1")"
  q "cat $1" > "$n.alt"; [ -s "$n.alt" ] || return 0
  sed "$2" "$n.alt" > "$n"; cmp -s "$n" "$n.alt" && return 0
  m=$(q "stat $1" | grep -o 'Mode: *[0-7]*' | grep -o '[0-7]*$')
  printf 'rm "%s"\nwrite "%s" "%s"\nsif "%s" mode 010%s\nsif "%s" uid 0\nsif "%s" gid 0\n' "$1" "$n" "$1" "$1" "$m" "$1" "$1" >> "$c"
}
ds=$db/dslocal/nodes/Default
for g in $(q "ls -p $ds/groups" | cut -d/ -f6 | grep '\.plist$'); do neu "$ds/groups/$g" '/<string>user<\/string>/d'; done
neu "$ds/users.passwd" '/^user:/d'
echo "rm $ds/users/user.plist" >> "$c"; echo "rm $db/.AppleSetupDone" >> "$c"
[ -z "$(q 'ls -p /Users/user')" ] || baum /Users/user
: > "$t/marke"; printf 'rm "%s"\nwrite "%s" "%s"\n' "$db/.RunClokeOSSetup" "$t/marke" "$db/.RunClokeOSSetup" >> "$c"
"$DEBUGFS" -w -f "$c" "$fs" > "$t/aus" 2>&1 || true
# nachsehen statt glauben
[ -z "$(q "cat $ds/users/user.plist")" ] && ! q "cat $ds/users.passwd" | grep -q '^user:' && ! q "cat $ds/groups/admin.plist" | grep -q '<string>user<' \
  && [ -z "$(q 'ls -p /Users/user')" ] && q "stat $db/.RunClokeOSSetup" | grep -q 'Type: regular' \
  || { echo "FEHLER: das Konto der Basis ist noch im Abbild" >&2; tail -5 "$t/aus" >&2; exit 1; }
echo "ohne Konto: $1"
