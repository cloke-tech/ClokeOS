#!/bin/bash
# touchHLE (https://github.com/touchHLE/touchHLE, MPL-2.0) für ClokeOS: führt 32-Bit-iOS-Programme (iPhone OS 2 bis 4) aus.
#
#   CLOKEOS_ARCH=arm64|x86_64 ios/touchhle/build.sh      nach $WORK/out/touchhle-<arch>/touchhle, kommt ins Image als /TUX/usr/lib/touchhle
#
# Es läuft als Linux-Programm unter tux: PureDarwin hat kein OpenGL für Mac-Programme, tux bringt Mesa mit. Gebaut wird auf dem Mac gegen
# Header und Bibliotheken aus Alpine (sysroot.py), unverändert und auf einen Commit festgelegt. touchHLE nimmt keinen mit KI
# geschriebenen Code an: Änderungen an seinem Quelltext gibt es hier nicht und gehören nicht dorthin.
#
# Voraussetzungen: rustup, Homebrew llvm, lld, cmake.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export CLOKEOS_FLAVOR=desktop
source "$here/../../config.sh" >/dev/null
TAG=v0.3.0 REV=8eb3418b3343bc1e3d1a330b55cb1d708a015721
LLVMTAG=llvmorg-21.1.0 STDCXXTAG=libstdcxx-39 SDKTAG=v0.3.7 SDKSUM=16cedbc008841b8367037e36826385947d8a9aa4125b825707f7923bad834498
A=x86_64; [ "$CLOKE_ARCH" = arm64 ] && A=aarch64
L="${LLVM:-/opt/homebrew/opt/llvm}"; lld="$(command -v ld.lld || echo /opt/homebrew/bin/ld.lld)"
for t in "$L/bin/clang" "$lld" "$(command -v rustup || echo rustup)" "$(command -v cmake || echo cmake)"; do
  [ -x "$t" ] || { echo "touchHLE: $t fehlt" >&2; exit 1; }
done
src="$WORK/download/touchhle"; out="$WORK/out/touchhle-$CLOKE_ARCH"; R="$out/sysroot"; T="$out/tools"; t="$A-unknown-linux-musl"
mkdir -p "$out" "$T" "$R"
if [ ! -d "$src/.git" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --branch $TAG https://github.com/touchHLE/touchHLE.git "$src"
fi
[ "$(git -C "$src" rev-parse HEAD)" = $REV ] || { echo "touchHLE: $src ist nicht $REV" >&2; exit 1; }
git -C "$src" submodule --quiet update --init --depth 1 vendor/dynarmic vendor/stb
# Bibliotheken für die iOS-Programme: touchHLEs Ordner touchHLE_dylibs enthält libgcc_s und libstdc++ aus Apples iPhoneOS-SDK, die
# kommen nicht ins Image. libgcc_s baut libgcc.sh aus LLVMs Quellen,
# libstdc++ baut libstdcxx.sh aus GCC 4.2.1, mit Headern und Linker aus touchHLEs quelloffenem SDK.
sdk="$WORK/download/common-3.0.sdk-$SDKTAG.tar.gz"
[ -f "$sdk" ] || curl -fsSL -o "$sdk" "https://github.com/touchHLE/common-3.0-sdk/releases/download/$SDKTAG/common-3.0.sdk-macOS-universal.tar.gz"
echo "$SDKSUM  $sdk" | shasum -a 256 -c - >/dev/null
tar -xzf "$sdk" -C "$out"
llvm="$WORK/download/llvm-builtins"
if [ ! -d "$llvm/libunwind" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --filter=blob:none --sparse --branch $LLVMTAG https://github.com/llvm/llvm-project.git "$llvm"
  git -C "$llvm" sparse-checkout set compiler-rt/lib/builtins libunwind
fi
if [ ! -f "$R/.fertig" ]; then
  python3 -I "$here/sysroot.py" "$R" "$A" "$WORK/download/apk-dev" "v${ALPINE_VERSION%.*}" musl musl-dev gcc libgcc-static libgcc libstdc++ libstdc++-dev \
    sdl2 sdl2-dev openal-soft-libs openal-soft-dev boost1.84-dev
  touch "$R/.fertig"
fi
cxx="$(ls -d "$R"/usr/include/c++/*/"$A-alpine-linux-musl")"
for c in clang clang++; do
  cat > "$T/$c" <<X
#!/bin/sh
exec env -u SDKROOT -u MACOSX_DEPLOYMENT_TARGET "$L/bin/$c" --target=$A-alpine-linux-musl --sysroot="$R" --gcc-toolchain="$R/usr" $([ $c = clang ] || echo "-isystem '$cxx'") --ld-path="$lld" -Wno-unused-command-line-argument "\$@"
X
  chmod 755 "$T/$c"
done
cat > "$T/linux.cmake" <<X
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR $A)
set(CMAKE_C_COMPILER "$T/clang")
set(CMAKE_CXX_COMPILER "$T/clang++")
set(CMAKE_AR "$L/bin/llvm-ar" CACHE FILEPATH "")
set(CMAKE_RANLIB "$L/bin/llvm-ranlib" CACHE FILEPATH "")
set(CMAKE_SYSROOT "$R")
set(CMAKE_FIND_ROOT_PATH "$R")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
X
rustup target list --installed | grep -qx "$t" || rustup target add "$t"
u="${t//-/_}"; U="$(echo "$u" | tr a-z A-Z)"
export "CC_$u=$T/clang" "CXX_$u=$T/clang++" "AR_$u=$L/bin/llvm-ar" "CMAKE_TOOLCHAIN_FILE_$u=$T/linux.cmake" "CXXSTDLIB_$u=stdc++"
export "CARGO_TARGET_${U}_LINKER=$T/clang" "CARGO_TARGET_${U}_RUSTFLAGS=-C target-feature=-crt-static -L native=$R/usr/lib"
export CARGO_TARGET_DIR="$out/target"
# SDL2 und OpenAL kommen zur Laufzeit aus Alpine (ohne das Merkmal "static")
(cd "$src" && cargo build --release --locked --target "$t" --no-default-features ${CLOKEOS_JOBS:+-j $CLOKEOS_JOBS})

d="$out/touchhle"; rm -rf "$d"; mkdir -p "$d/touchHLE_dylibs"
"$L/bin/llvm-strip" -o "$d/touchHLE" "$out/target/$t/release/touchHLE"
cp -R "$src/touchHLE_fonts" "$src/touchHLE_default_options.txt" "$src/OPTIONS_HELP.txt" "$src/LICENSE" "$here/run" "$d/"
cp "$src"/touchHLE_dylibs/{libz.1.2.3,libsqlite3,libxml2.2}.dylib "$src"/touchHLE_dylibs/COPYING.{libz,libsqlite3,libxml2} "$d/touchHLE_dylibs/"
stdcxx="$WORK/download/libstdcxx"
if [ ! -f "$stdcxx/gcc-4.2.1.tar.bz2" ]; then
  git -c advice.detachedHead=false clone -q --depth 1 --filter=blob:none --no-checkout --branch $STDCXXTAG https://github.com/apple-oss-distributions/libstdcxx.git "$stdcxx"
  git -C "$stdcxx" checkout -q $STDCXXTAG -- gcc-4.2.1.tar.bz2 patches-4.2.1
fi
# ein Bau dauert eine Minute; neu nur, wenn sich eins der Skripte geändert hat
if [ ! -f "$out/libstdc++.6.0.9.dylib" ] || [ "$here/libstdcxx.sh" -nt "$out/libstdc++.6.0.9.dylib" ] || [ "$here/libgcc.sh" -nt "$out/libstdc++.6.0.9.dylib" ]; then
  "$here/libgcc.sh" "$llvm" "$out/common-3.0.sdk" "$out/libgcc_s.1.dylib"
  "$here/libstdcxx.sh" "$stdcxx" "$out/common-3.0.sdk" "$out/libgcc_s.1.dylib" "$out/libstdc++.6.0.9.dylib"
fi
cp "$out/libgcc_s.1.dylib" "$out/libstdc++.6.0.9.dylib" "$d/touchHLE_dylibs/"
tar -xjOf "$stdcxx/gcc-4.2.1.tar.bz2" gcc-4.2.1/COPYING > "$d/touchHLE_dylibs/COPYING.libstdc++"
cp "$llvm/libunwind/LICENSE.TXT" "$d/touchHLE_dylibs/COPYING.libgcc"
echo "touchHLE $TAG, unmodified: https://github.com/touchHLE/touchHLE/tree/$REV (MPL-2.0)" > "$d/SOURCE.txt"
cat > "$d/touchHLE_dylibs/README.md" <<X
# Library binaries

* libgcc_s.1.dylib: built for ClokeOS from LLVM $LLVMTAG, compiler-rt builtins and libunwind (Apache-2.0 with LLVM exception, see COPYING.libgcc)
* libstdc++.6.0.9.dylib: built for ClokeOS from GCC 4.2.1 with Apple's published patches,
  https://github.com/apple-oss-distributions/libstdcxx/tree/$STDCXXTAG (GPL-2.0 with the libstdc++ runtime exception, see COPYING.libstdc++;
  build script: ios/touchhle/libstdcxx.sh in ClokeOS)
* libz, libsqlite3, libxml2: built from source by the touchHLE project, see
  https://github.com/touchHLE/touchHLE/blob/$REV/touchHLE_dylibs/README.md
X
chmod 755 "$d/touchHLE" "$d/run"
echo "touchHLE: $(du -sh "$d" | cut -f1) in $d"
