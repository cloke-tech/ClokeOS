#!/bin/bash
# android/build.sh <arm64|x86_64> <ausgabe.so>: Vorlade-Bibliothek für den Android Translation Layer (musl) auf dem Mac bauen.
# Fremde Symbole bleiben offen, GTK und musl sind beim Laden schon da.
set -euo pipefail
cd "$(dirname "$0")"
case "$1" in x86_64) t=x86_64-linux-musl ;; *) t=aarch64-linux-musl ;; esac
lld="$(command -v ld.lld || echo /opt/homebrew/bin/ld.lld)"
o=$(mktemp -d)
for f in atl-window atl-native; do
  clang --target=$t -fPIC -O2 -Wall -Wextra -Wno-unused-parameter -ffreestanding -fno-stack-protector -c $f.c -o "$o/$f.o"
done
"$lld" -shared --hash-style=both -z now -z max-page-size=0x4000 -soname libclokeos-atl.so "$o"/*.o -o "$2"
rm -rf "$o"
