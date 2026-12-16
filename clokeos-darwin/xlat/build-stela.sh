#!/bin/bash
# Baut libclokestela.a (x86_64): stela-compiler aus https://github.com/garvitsurana271/stambha (GPL-2.0-or-later AND MIT, nach Stela von
# Tyler Smith) mit der C-Schnittstelle aus xlat/stela. Die fremden Quellen kommen in festem Stand nach $WORK/download/stambha und nicht
# ins Repository. Ohne Submodule holen (Linux, Mesa, LLVM werden nicht gebraucht).
#   xlat/build-stela.sh <Ausgabeordner>      braucht rustup mit $STELA_RUST (Ziel x86_64-apple-darwin)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$1"; mkdir -p "$out"; out="$(cd "$out" && pwd)"
WORK="${CLOKEOS_WORK:-$HOME/ClokeOS-work}"
rev=11dff1c086ab4c4555ad8a1b3fd3b2d33cb18811
rust="${STELA_RUST:-1.99.1}"
src="$WORK/download/stambha"
if [ "$(git -C "$src" rev-parse HEAD 2>/dev/null || true)" != "$rev" ]; then
  mkdir -p "$src"; git -C "$src" init -q
  git -C "$src" fetch -q --depth 1 https://github.com/garvitsurana271/stambha "$rev"
  git -C "$src" checkout -q FETCH_HEAD
fi
b="$out/stela-build"; mkdir -p "$b"
cp -R "$here/stela/Cargo.toml" "$here/stela/Cargo.lock" "$here/stela/src" "$b/"
# Gleitkomma-Befehle, die der übersetzte Code an die Laufzeit meldet, rechnet Stelas Modul aus stela-engine (ohne den Rest der Engine;
# der SVE-Teil braucht sie und entfällt)
rm -rf "$b/src/floating"; cp -R "$src/crates/stela-engine/src/floating" "$b/src/floating"
rm -f "$b/src/floating/scalable.rs"
# complete() wird sichtbar: ohne FPCR-Traps (der Normalfall) entfällt die Kopie des ganzen Zustands in execute()
sed -e '/mod scalable;/d' -e 's/^fn complete(/pub(crate) fn complete(/' "$src/crates/stela-engine/src/floating.rs" > "$b/src/floating/mod.rs"
# Cargo sucht den Arbeitsbereich vom Paketpfad aufwärts: der Pfad muss echt sein (kein Symlink im Bauordner)
sed -i '' "s|path = \"stambha/|path = \"$src/|" "$b/Cargo.toml"
rustup target add x86_64-apple-darwin --toolchain "$rust" >/dev/null 2>&1
(cd "$b" && MACOSX_DEPLOYMENT_TARGET=11.0 CARGO_TARGET_DIR="$b/target" cargo "+$rust" build --release --target x86_64-apple-darwin -q --locked)
cp "$b/target/x86_64-apple-darwin/release/libclokestela.a" "$out/"
cp "$src/LICENSE" "$out/stela-LICENSE"; cp "$src/NOTICE" "$out/stela-NOTICE"
