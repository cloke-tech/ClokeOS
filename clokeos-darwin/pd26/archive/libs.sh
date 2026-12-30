#!/bin/bash
# libarchive mit zlib, bzip2, xz und zstd als statische Bibliotheken, damit clokeos-archive (archive.c) ohne fremde
# Bibliotheken auskommt. Die Quellen kommen mit Prüfsumme aus nixpkgs, über die Linux-VM aus ../nix.sh (src.nix).
#   pd26/archive/libs.sh <x86_64|arm64>     druckt den Ordner mit lib/ und include/
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
A="${1:?x86_64 oder arm64}"; MINV=10.15; [ "$A" = arm64 ] && MINV=11.0
work="$HOME/ClokeOS-work/out/archive"
key="$(cat "$here/libs.sh" "$here/src.nix" | shasum | cut -c1-8)"
out="$work/$A-$key"
[ -f "$out/fertig" ] && { echo "$out"; exit 0; }
src="$work/src-$(shasum "$here/src.nix" | cut -c1-8)"
mkdir -p "$work"
until mkdir "$src.sperre" 2>/dev/null; do sleep 1; done     # beide Prozessorarten dürfen gleichzeitig gebaut werden
trap 'rmdir "$src.sperre" 2>/dev/null || true' EXIT
if [ ! -f "$src/VERSIONS" ]; then
  source "$here/../nix.sh"
  rm -rf "$src" "$src.neu"; mkdir -p "$src.neu"
  nix_vm "cat > archive-src.nix" < "$here/src.nix"
  nix_vm "nix build --impure -o clokeos-archive-src -f archive-src.nix --argstr pd git+file://\$HOME/$nixpd" >&2
  nix_vm "tar -C clokeos-archive-src/ -czf - ." | tar -C "$src.neu" -xzf -
  chmod -R u+w "$src.neu"     # aus dem Nix-Speicher kommt alles schreibgeschützt
  mv "$src.neu" "$src"
fi
rmdir "$src.sperre"; trap - EXIT
b="$work/build-$A"; rm -rf "$b" "$out"; mkdir -p "$b" "$out/lib" "$out/include" "$out/licenses"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
sdk="$(xcrun --show-sdk-path)"
(   # im Hintergrund, damit set -e darin gilt
  cm() { # <name> <quellordner> <ziel> [schalter...]
    local n="$1" s="$2" t="$3"; shift 3
    cmake -S "$s" -B "$b/$n" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$A" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MINV \
      -DCMAKE_OSX_SYSROOT="$sdk" -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCMAKE_FIND_FRAMEWORK=NEVER -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" "$@"
    ninja -C "$b/$n" -j "${CLOKEOS_JOBS:-4}" "$t"
  }
  cm zlib "$src/zlib" zlibstatic -DZLIB_BUILD_TESTING=OFF
  cp "$(find "$b/zlib" -name 'libz*.a' | head -1)" "$out/lib/libz.a"; cp "$src/zlib/zlib.h" "$out/include/"; cp "$(find "$b/zlib" "$src/zlib" -name zconf.h | head -1)" "$out/include/"
  for f in blocksort huffman crctable randtable compress decompress bzlib; do
    xcrun clang -arch "$A" -mmacosx-version-min=$MINV -O2 -D_FILE_OFFSET_BITS=64 -c "$src/bzip2/$f.c" -o "$b/bz-$f.o"
  done
  ar rcs "$out/lib/libbz2.a" "$b"/bz-*.o; cp "$src/bzip2/bzlib.h" "$out/include/"
  cm xz "$src/xz" liblzma -DXZ_NLS=OFF -DXZ_DOC=OFF -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF -DXZ_TOOL_LZMAINFO=OFF -DXZ_TOOL_SCRIPTS=OFF
  cp "$b/xz/liblzma.a" "$out/lib/"; cp -R "$src/xz/src/liblzma/api/lzma.h" "$src/xz/src/liblzma/api/lzma" "$out/include/"
  cm zstd "$src/zstd/build/cmake" libzstd_static -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_SHARED=OFF -DZSTD_BUILD_TESTS=OFF
  cp "$b/zstd/lib/libzstd.a" "$out/lib/"; cp "$src/zstd/lib/zstd.h" "$src/zstd/lib/zstd_errors.h" "$out/include/"
  cm libarchive "$src/libarchive" archive_static -DCMAKE_C_FLAGS="-DLZMA_API_STATIC -I$out/include" \
    -DZLIB_INCLUDE_DIR="$out/include" -DZLIB_LIBRARY="$out/lib/libz.a" -DBZIP2_INCLUDE_DIR="$out/include" -DBZIP2_LIBRARIES="$out/lib/libbz2.a" \
    -DLIBLZMA_INCLUDE_DIR="$out/include" -DLIBLZMA_LIBRARY="$out/lib/liblzma.a" -DZSTD_INCLUDE_DIR="$out/include" -DZSTD_LIBRARY="$out/lib/libzstd.a" \
    -DENABLE_OPENSSL=OFF -DENABLE_MBEDTLS=OFF -DENABLE_NETTLE=OFF -DENABLE_LIBB2=OFF -DENABLE_LZ4=OFF -DENABLE_LZO=OFF -DENABLE_ZSTD=ON \
    -DENABLE_LIBXML2=OFF -DENABLE_EXPAT=OFF -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF \
    -DENABLE_UNZIP=OFF -DENABLE_ACL=OFF -DENABLE_XATTR=OFF -DENABLE_ICONV=OFF -DENABLE_TEST=OFF -DENABLE_WERROR=OFF
  cp "$b/libarchive/libarchive/libarchive.a" "$out/lib/"; cp "$src/libarchive/libarchive/archive.h" "$src/libarchive/libarchive/archive_entry.h" "$out/include/"
  for l in zlib/LICENSE bzip2/LICENSE xz/COPYING.0BSD zstd/LICENSE libarchive/COPYING; do cp "$src/$l" "$out/licenses/$(dirname "$l")"; done
  cp "$src/VERSIONS" "$out/licenses/"
) > "$work/bau-$A.log" 2>&1 &
wait $! || { tail -30 "$work/bau-$A.log" >&2; exit 1; }
rm -rf "$b"
touch "$out/fertig"
echo "$out"
