#!/bin/bash
# fetch.sh - holt Apache NimBLE (Apache-2.0) und Mbed TLS (Apache-2.0 OR GPL-2.0-or-later) genau in den Fassungen, die PureDarwin nutzt
# Die Commit-Nummern sind zugleich die Prüfsummen: git lehnt anderen Inhalt ab
set -euo pipefail
BT_SRC=${BT_SRC:-$HOME/ClokeOS-work/pd26/bt-src}
get() {   # Name Adresse Commit Teile...
    local n=$1 u=$2 c=$3 t; shift 3
    [ "$(cat "$BT_SRC/$n/.commit" 2>/dev/null)" = "$c" ] && return
    t=$(mktemp -d); git -C "$t" init -q; git -C "$t" fetch -q --depth 1 "$u" "$c"; git -C "$t" checkout -q FETCH_HEAD
    [ "$(git -C "$t" rev-parse HEAD)" = "$c" ]
    mkdir -p "$BT_SRC/$n"; (cd "$t" && tar cf - "$@") | tar xf - -C "$BT_SRC/$n"; echo "$c" > "$BT_SRC/$n/.commit"
}
get nimble https://github.com/apache/mynewt-nimble 3a0c45411138c852bfc80f20ee54947e369b89b2 LICENSE NOTICE nimble/include nimble/host nimble/transport porting/nimble
get mbedtls https://github.com/Mbed-TLS/mbedtls 82e69999f91126589a28b70dd75b69fbcabe2711 LICENSE include library
