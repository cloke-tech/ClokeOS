#!/bin/bash
# build.sh - baut ClokeOS' Compositor (PDs neuswc + pdwm, MIT) auf dem Mac für PureDarwin 26.5 (x86_64 oder arm64,
# CLOKEOS_ARCH; arm64 unter ~/ClokeOS-work/pd26-arm64, siehe sysroot.sh).
#
# Wie PDs nix/pkgs/wayland/neuswc.nix, aber mit Apple-clang statt PDs Cross-Toolchain: Header und Bibliotheken
# kommen aus dem PD-Image (pd26/compositor/sysroot.sh), pixman aus dem Raven-Sysroot, wld (neuwld) und
# wayland-scanner werden hier gebaut. Ergebnis: $out/neuswc, ersetzt /bin/neuswc im Image.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
W="${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26}"
[ "${CLOKEOS_ARCH:-x86_64}" = arm64 ] && W="${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26-arm64}"
R="$W/sysroot"; B="$W/build"; out="${1:-$B/out}"
MESON="${MESON:-$HOME/ClokeOS-work/raven/dl/mv/bin/meson}"
export PKG_CONFIG_LIBDIR="$R/pkgconfig:$B/prefix/lib/pkgconfig" PKG_CONFIG_PATH="$R/pkgconfig:$B/prefix/lib/pkgconfig"

# wld (neuwld, MIT) aus dem ClokeOS-Fork: Liquid Glass sitzt in seinem Unschärfe-Pfad. Wie neuswc aus einer Kopie gebaut: ein
# Bauordner, der am Arbeitsbaum hinge, der ihn angelegt hat, nähme aus einem anderen Arbeitsbaum die alte Quelle
rsync -a --delete "$here/neuwld/" "$B/neuwld-src/"
if [ ! -f "$B/neuwld/build.ninja" ]; then
  "$MESON" setup "$B/neuwld" "$B/neuwld-src" --cross-file "$B/cross.ini" --prefix="$B/prefix" --libdir=lib --buildtype=release \
    -Ddefault_library=static -Dauto_features=disabled -Dwayland=disabled -Ddrm=disabled -Dgpu=enabled -Ddoxygen=disabled
fi
ninja -C "$B/neuwld" install >/dev/null
# swc linkt libwld.a statisch: nach einer Änderung an wld neu linken
rm -f "$B/swc/pdwm/pdwm"

src="$B/neuswc-src"
rsync -a --delete "$here/neuswc/" "$src/"
mkdir -p "$src/pdwm"
cp "$here/pdwm.c" "$src/pdwm/pdwm.c"
echo "executable('pdwm', 'pdwm.c', dependencies: libswc)" > "$src/pdwm/meson.build"
grep -q "subdir('pdwm')" "$src/meson.build" || echo "subdir('pdwm')" >> "$src/meson.build"

sed -e "s|^c_args = \[|c_args = ['-DPD_VIRTIO_CURSOR=1', |" -e "s|^c_link_args = \[|c_link_args = ['-lpd_virgl_shim', '-framework', 'IOKit', '-framework', 'CoreFoundation', |" \
  "$B/cross.ini" > "$B/cross-swc.ini"
if [ ! -f "$B/swc/build.ninja" ]; then
  "$MESON" setup "$B/swc" "$src" --cross-file "$B/cross-swc.ini" --prefix="$B/prefix" --libdir=lib --buildtype=release \
    -Ddefault_library=static -Dauto_features=disabled -Dvideo=fb -Dfb=darwin -Dinput=darwin -Dxwayland=disabled \
    -Dudev=disabled -Dextra=true -Dexample=true
fi
ninja -C "$B/swc" pdwm/pdwm
mkdir -p "$out"
cp "$B/swc/pdwm/pdwm" "$out/neuswc"
echo "gebaut: $out/neuswc"
