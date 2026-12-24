#!/bin/bash
# Ergänzungen zu ATLs Java-Klassen übersetzen: Aktionsleiste mit Menü, Einstellungsseiten, Fragmente mit Ansicht, eigene Dialoge ...
# (docs/android-apps.md). Ergebnis: ../clokeos-api.dex, liegt im Repo, damit der Bau des Images kein Java braucht.
#
#   android/api/build.sh
#
# src/        neue oder ganz ersetzte Klassen
# atl.patch   Änderungen an ATLs Klassen (Stand COMMIT; ATL steht unter GPL-3.0, Teile daraus unter Apache-2.0)
# cloke setzt die Klassen auf dem Gerät vor die von ATL (cloke_android.py, merge_api) und nur, wenn ATLs api-impl.jar genau das ist,
# wofür sie gebaut sind (Prüfsummen in clokeos-api.dex.txt).
# Braucht javac, d8, curl; core-all_classes.jar kommt aus Alpines Paket art_standalone-dev.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
COMMIT=d658957d9fc45cabc2584eecdba1156dbb7ecc95          # Alpines android-translation-layer 0_git20261019-r1
ALPINE=https://dl-cdn.alpinelinux.org/alpine/edge/testing/aarch64
w="${CLOKEOS_WORK:-$HOME/ClokeOS-work}/android-api"; mkdir -p "$w"
if [ ! -d "$w/atl" ]; then
  mkdir -p "$w/atl.neu"
  curl -fsSL "https://gitlab.com/android_translation_layer/android_translation_layer/-/archive/$COMMIT/atl.tar.gz" | tar -xz --strip-components 1 -C "$w/atl.neu"
  mv "$w/atl.neu" "$w/atl"
fi
core="$w/usr/lib/java/core-all_classes.jar"
if [ ! -f "$core" ]; then
  p=$(curl -fsSL $ALPINE/ | grep -o '"art_standalone-dev-[^"]*\.apk"' | tr -d '"' | head -1)
  curl -fsSL "$ALPINE/$p" | tar -xz -C "$w" usr/lib/java/core-all_classes.jar 2>/dev/null
fi
rm -rf "$w/src" "$w/out"; mkdir -p "$w/out" "$w/dex"
cp -R "$w/atl/src/api-impl" "$w/src"
(cd "$w/src" && patch -s -p3 < "$here/atl.patch")
cp -R "$here/src/." "$w/src/"
# nur diese Dateien kommen in die dex-Datei; alles andere liest javac als Quelle mit
{ (cd "$here/src" && find . -name '*.java'); sed -n 's,^+++ b/src/api-impl/,./,p' "$here/atl.patch"; } | sort -u > "$w/files"
(cd "$w/src" && javac -nowarn -g:source,lines -encoding UTF-8 -source 8 -target 8 -Xlint:none -bootclasspath "$core" -sourcepath . -d "$w/out" @"$w/files" 2>&1 | grep -v '^Note:\|^warning\|^[0-9]* warning' || true)
sed 's/\.java$//' "$w/files" | while read -r f; do find "$w/out/$(dirname "$f")" -maxdepth 1 \( -name "$(basename "$f").class" -o -name "$(basename "$f")\$*.class" \); done | sort > "$w/classes"
[ "$(grep -vc '\$' "$w/classes")" = "$(wc -l < "$w/files" | tr -d ' ')" ] || { echo "Übersetzung fehlgeschlagen" >&2; exit 1; }
d8 --release --min-api 24 --lib "$core" --classpath "$w/out" --output "$w/dex" @"$w/classes" 2>&1 | grep -v '^Warning\|^  *\|^$' || true
cp "$w/dex/classes.dex" "$here/../clokeos-api.dex"
echo "$(wc -l < "$w/files" | tr -d ' ') Dateien, $(wc -l < "$w/classes" | tr -d ' ') Klassen, $(wc -c < "$here/../clokeos-api.dex" | tr -d ' ') Byte"
