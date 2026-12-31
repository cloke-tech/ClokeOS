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
cp "$here/../include/clokeawake.h" "$here/../include/cl_keyboards.h" "$here/../include/clokecolor.h" "$src/libswc/"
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

# Titelleisten für fremde Fenster (pd26/pddecor): ein AppKit-Programm, das zugleich mit dem Compositor spricht
P="$here/neuswc/protocol/pd-decoration-v1.xml"; g="$B/pddecor"; mkdir -p "$g"
"$B/host/wayland-scanner" client-header "$P" "$g/pd-decoration-v1-client-protocol.h"
"$B/host/wayland-scanner" private-code "$P" "$g/pd-decoration-v1.c"
arch="${CLOKEOS_ARCH:-x86_64}"; minv=10.15; [ "$arch" = x86_64 ] || minv=11.0
xcrun clang -arch "$arch" -mmacosx-version-min=$minv -O2 -I"$R/inc" -c "$g/pd-decoration-v1.c" -o "$g/protocol.o"
xcrun clang -arch "$arch" -mmacosx-version-min=$minv -O2 -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -Wno-objc-method-access -I"$here/../include" -I"$R/inc" -I"$g" "$here/../pddecor/main.m" "$here/../glass/CLAgent.m" "$g/protocol.o" \
  "$R/lib/libwayland-client.0.dylib" -Wl,-rpath,/usr/lib -Wl,-rpath,/lib -framework AppKit -framework Foundation -o "$out/pddecor"
echo "gebaut: $out/pddecor"
