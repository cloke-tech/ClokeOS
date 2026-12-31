#!/bin/bash
# Baut ClokeOSEmoji.ttf (glass.py) nach $1. Das Ergebnis bleibt im Arbeitsordner liegen, bis sich Vorlage oder Skript ändern; neu etwa zwei Minuten.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../config.sh"
src="$WORK/download/fonts/NotoColorEmoji.ttf"
key="$(cat "$here/glass.py" "$here/build.sh" <(echo "$EMOJI_SHA256") | shasum -a 256 | cut -c1-16)"
made="$WORK/download/fonts/ClokeOSEmoji-$key.ttf"
if [ ! -s "$made" ]; then
  fetch_file "$EMOJI_URL" "$EMOJI_SHA256" "$src"
  venv="$WORK/tmp/emoji-venv"
  [ -x "$venv/bin/pip" ] || python3 -m venv "$venv"
  "$venv/bin/pip" -q install --disable-pip-version-check fonttools==4.69.1 numpy==2.6.0 pillow==13.0.0 scipy==1.18.1 imagequant==1.1.6
  "$venv/bin/python" "$here/glass.py" "$src" "$made.neu"
  mv "$made.neu" "$made"
fi
cp "$made" "$1"
