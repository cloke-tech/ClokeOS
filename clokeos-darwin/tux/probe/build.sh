#!/bin/bash
# Baut glibc-probe für x86_64 oder arm64 (aarch64) mit clang + ld.lld (Homebrew lld).   tux/probe/build.sh <x86_64|arm64> <ausgabe>
set -euo pipefail
cd "$(dirname "$0")"
arch="$1" out="$2"
case "$arch" in x86_64) t=x86_64-linux-gnu; ld=/lib64/ld-linux-x86-64.so.2 ;; *) t=aarch64-linux-gnu; ld=/lib/ld-linux-aarch64.so.1 ;; esac
lld="$(command -v ld.lld || echo /opt/homebrew/bin/ld.lld)"
tmp=$(mktemp -d)
clang --target=$t -fPIC -O2 -c libc-stub.c -o "$tmp/stub.o"
"$lld" -shared -soname libc.so.6 --version-script libc-stub.map "$tmp/stub.o" -o "$tmp/libc.so.6"
clang --target=$t -fPIE -O2 -fno-stack-protector -c glibc-probe.c -o "$tmp/probe.o"
"$lld" -pie --dynamic-linker "$ld" --hash-style=both -z now "$tmp/probe.o" "$tmp/libc.so.6" -o "$out"
rm -rf "$tmp"
