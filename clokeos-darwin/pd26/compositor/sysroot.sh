#!/bin/bash
# sysroot.sh <pd-image> - legt an, was build.sh braucht:
#   ~/ClokeOS-work/pd26/sysroot/{inc,lib,pkgconfig}  Header und Bibliotheken aus dem PD-26.5-Image (nur die nötigen,
#                                                     PDs CoreFoundation-Header würden sonst die des Apple-SDK überdecken)
#   ~/ClokeOS-work/pd26/build/host/wayland-scanner   aus PDs vendortem Wayland, für den Mac (expat aus Homebrew)
#   ~/ClokeOS-work/pd26/build/cross.ini              Meson-Cross-Datei: Apple-clang, <arch>-apple-macos26.0
# Mit CLOKEOS_ARCH=arm64 (arm64-Basis) liegt alles unter ~/ClokeOS-work/pd26-arm64, PDs Quellen werden von pd26/pd
# mitbenutzt, pixman kommt aus PIXMAN_SYSROOT (arm64: aus PDs Nix-Build, include/pixman-1 und lib/libpixman-1.a).
# Voraussetzungen: PDs Quellen in ~/ClokeOS-work/pd26/pd (sparse: src/ThirdParty/wayland, wayland-protocols),
# pixman für x86_64 in ~/ClokeOS-work/raven/sysroot (vom Raven-Port), Homebrew: e2fsprogs, expat, pkgconf, ninja.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
img="${1:?PD-Image angeben}"
A="${CLOKEOS_ARCH:-x86_64}"
if [ "$A" = arm64 ]; then
  W="${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26-arm64}"; PX="${PIXMAN_SYSROOT:-$W/pixman}"; CPUF=aarch64
  mkdir -p "$W"; [ -e "$W/pd" ] || ln -s "$HOME/ClokeOS-work/pd26/pd" "$W/pd"
else
  W="${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26}"; PX="${PIXMAN_SYSROOT:-$HOME/ClokeOS-work/raven/sysroot}"; CPUF=x86_64
fi
R="$W/sysroot"; B="$W/build"; PD="$W/pd/src/ThirdParty"
source "$here/../../config.sh" >/dev/null 2>&1
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS")
D() { "$DEBUGFS" -R "$1" "$img?offset=$((s * 512))" 2>/dev/null; }
I="$R/inc"; L="$R/lib"; P="$R/pkgconfig"
rm -rf "$I" "$L" "$P"; mkdir -p "$I" "$L" "$P" "$B/host"

D "rdump /include/xkbcommon /include/fontconfig /include/freetype2 /include/libdrm /usr/include/EGL /usr/include/GL /usr/include/GLES2 /usr/include/GLES3 /usr/include/KHR $I"
for f in wayland-client-core.h wayland-client-protocol.h wayland-client.h wayland-server-core.h wayland-server-protocol.h \
         wayland-server.h wayland-util.h wayland-version.h wayland-egl.h wayland-egl-core.h wayland-egl-backend.h xf86drm.h \
         xf86drmMode.h xf86drmPuredarwin.h pd_virgl_shim.h pd_virtgpu_drm.h IOVirtIOGPU3DShared.h swc.h; do
  D "dump /include/$f $I/$f"
done
# Symlinks im Image zeigen relativ auf /lib: dort direkt holen
for f in libxkbcommon.a libwayland-server.0.dylib libwayland-client.0.dylib libdrm.2.dylib libfontconfig.1.dylib libfreetype.6.20.6.dylib; do D "dump /lib/$f $L/$f"; done
for f in libEGL.1.dylib libGLESv2.2.dylib libGL.1.dylib libpd_virgl_shim.dylib; do D "dump /usr/lib/$f $L/$f"; done

pc() { cat > "$P/$1.pc"; }
pc wayland-server <<EOF
Name: wayland-server
Description: aus dem PD-Image
Version: 1.25.0
Cflags: -I$I
Libs: -L$L -lwayland-server.0
EOF
pc wayland-client <<EOF
Name: wayland-client
Description: nur Header
Version: 1.25.0
Cflags: -I$I
Libs:
EOF
pc wayland-scanner <<EOF
wayland_scanner=$B/host/wayland-scanner
Name: wayland-scanner
Description: für den Mac gebaut
Version: 1.25.0
EOF
pc wayland-protocols <<EOF
pkgdatadir=$PD/wayland-protocols/share/wayland-protocols
Name: wayland-protocols
Description: PDs vendorte Protokolle
Version: 1.45
EOF
pc pixman-1 <<EOF
Name: pixman-1
Description: $A ($PX)
Version: 0.46.4
Cflags: -I$PX/include/pixman-1
Libs: $PX/lib/libpixman-1.a
EOF
pc xkbcommon <<EOF
Name: xkbcommon
Description: aus dem PD-Image
Version: 1.11.0
Cflags: -I$I
Libs: $L/libxkbcommon.a
EOF
pc freetype2 <<EOF
Name: freetype2
Description: aus dem PD-Image
Version: 26.2.20
Cflags: -I$I/freetype2
Libs: -L$L -lfreetype.6.20.6
EOF
pc fontconfig <<EOF
Name: fontconfig
Description: aus dem PD-Image
Version: 2.16.0
Requires: freetype2
Cflags: -I$I
Libs: -L$L -lfontconfig.1
EOF
for g in egl:EGL.1 glesv2:GLESv2.2 gl:GL.1; do
  pc "${g%%:*}" <<EOF
Name: ${g%%:*}
Description: Mesa aus dem PD-Image
Version: 26.1
Cflags: -I$I
Libs: -L$L -l${g##*:}
EOF
done
pc libdrm <<EOF
Name: libdrm
Description: aus dem PD-Image
Version: 2.4.125
Cflags: -I$I -I$I/libdrm
Libs: -L$L -ldrm.2
EOF

cp "$I/wayland-version.h" "$B/host/"
clang -O2 -I"$B/host" -I"$PD/wayland/src" -I/opt/homebrew/opt/expat/include "$PD/wayland/src/scanner.c" "$PD/wayland/src/wayland-util.c" \
  -L/opt/homebrew/opt/expat/lib -lexpat -o "$B/host/wayland-scanner"

cat > "$B/cross.ini" <<EOF
[binaries]
c = ['xcrun', 'clang', '-target', '$A-apple-macos26.0']
ar = 'ar'
strip = 'strip'
pkg-config = '/opt/homebrew/bin/pkgconf'

[built-in options]
c_args = ['-D_DARWIN_C_SOURCE', '-D__PUREDARWIN__=1', '-I$I', '-Wno-error']
c_link_args = ['-L$L', '-Wl,-rpath,/usr/lib', '-Wl,-rpath,/lib']

[host_machine]
system = 'darwin'
subsystem = 'macos'
cpu_family = '$CPUF'
cpu = '$A'
endian = 'little'

[properties]
needs_exe_wrapper = true
EOF
rm -rf "$B/wld" "$B/neuwld" "$B/swc"
echo "Sysroot fertig: $R"
