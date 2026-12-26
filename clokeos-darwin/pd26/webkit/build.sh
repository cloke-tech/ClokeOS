#!/bin/bash
# build.sh - WebKitGTK 2.54 für PureDarwin 26.5 arm64, gebaut auf dem Mac mit Apples clang.
#
#   pd26/webkit/build.sh sysroot <basis-arm64.img>    Header und Bibliotheken aus dem Abbild
#   pd26/webkit/build.sh gpg-error <quellbaum>        Quellbaum = libgpg-error-1.59 (webkit/gpgerror.sh holt ihn)
#   pd26/webkit/build.sh cmake   <quellbaum>          Quellbaum = webkitgtk-2.54.2 mit PDs webkitgtk-gtk-port-on-darwin.patch und clokeos.patch
#   pd26/webkit/build.sh bau     [-jN]
#   pd26/webkit/build.sh tls     <quellbaum>          Quellbaum = glib-networking 2.80; ohne dieses Modul gibt es kein https
#   pd26/webkit/build.sh ablage                       fertige Dateien nach $W/stage (pd26/build.sh nimmt sie von dort)
#
# PureDarwin baut WebKitGTK nur für x86_64 (nix/pkgs/apps/webkitgtk.nix); der arm64-Desktop kommt ohne Browser. Schalter und Patch
# sind dieselben wie dort (GTK 3, Wayland, C-Schleife statt JIT). Der Bau braucht rund eine Stunde und 3 GB Platz.
# Voraussetzungen: Command Line Tools, cmake, ninja, ruby, gperf, unifdef, glib (glib-mkenums ...), pkgconf, e2fsprogs.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; top="$(cd "$here/../.." && pwd)"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
W="${CLOKEOS_WEBKIT:-$HOME/ClokeOS-work/pd26-webkit-arm64}"; SR="$W/sysroot"; B="$W/build"
SDK="$(xcrun --show-sdk-path)"; T=arm64-apple-macos26.0
mkdir -p "$W"

sysroot() {
  source "$top/config.sh" >/dev/null 2>&1
  local img="$1" s fs n; read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS"); fs="$img?offset=$((s * 512))"
  D() { "$DEBUGFS" -R "$1" "$fs" >/dev/null 2>&1 || true; }
  rm -rf "$SR"; mkdir -p "$SR/usr/include/c++" "$SR/usr/lib" "$SR/glinc"
  D "rdump /include /share/pkgconfig $SR"; D "rdump /lib/pkgconfig /lib/glib-2.0 $SR"; mkdir -p "$SR/lib"
  D "rdump /usr/include/c++/v1 $SR/usr/include/c++"; for n in cxxabi.h __cxxabi_config.h; do D "dump /usr/include/$n $SR/usr/include/c++/v1/$n"; done
  for n in EGL GL GLES2 GLES3 KHR; do D "rdump /usr/include/$n $SR/glinc"; done
  # /lib und /usr/lib: nur Bibliotheken, ohne LLVM, Python und Swift
  for n in lib usr/lib; do
    "$DEBUGFS" -R "ls -p /$n" "$fs" 2>/dev/null | grep -E '\.(a|dylib)/' | grep -v -i -e LLVM -e clang -e '/libLTO' -e swift -e wine -e '/libgallium' > "$W/liste"
    grep -v '^/[0-9]*/120' "$W/liste" | cut -d/ -f6 | sed "s#.*#dump /$n/& $SR/$n/&#" > "$W/befehle"; "$DEBUGFS" -f "$W/befehle" "$fs" >/dev/null 2>&1 || true
    # Verweise (libglib-2.0.dylib -> libglib-2.0.0.dylib): nur der Name zählt, das Ziel liegt in /lib oder /usr/lib
    grep '^/[0-9]*/120' "$W/liste" | cut -d/ -f6 | sed "s#.*#stat /$n/&#" > "$W/befehle"
    "$DEBUGFS" -f "$W/befehle" "$fs" 2>/dev/null | awk -v p="/$n/" '/^debugfs: stat /{l=substr($3,length(p)+1)} /^Fast link dest: /{z=$4; gsub(/"/,"",z); print l, z}' > "$W/verweise-${n%/lib}"
  done
  for _ in 1 2 3; do for n in lib usr/lib; do while read -r l z; do
    z="$(basename "$z")"; [ -e "$SR/$n/$l" ] || { for d in "$SR/$n" "$SR/lib" "$SR/usr/lib"; do [ -f "$d/$z" ] && [ "$d/$z" != "$SR/$n/$l" ] && { ln -sf "$d/$z" "$SR/$n/$l"; break; }; done; }
  done < "$W/verweise-${n%/lib}"; done; done
  [ -d "$SR/pkgconfig" ] && mv "$SR/pkgconfig" "$SR/lib/pkgconfig"; [ -d "$SR/glib-2.0" ] && mv "$SR/glib-2.0" "$SR/lib/glib-2.0"
  D "rdump /usr/lib/system $SR/usr/lib"
  find "$SR" -type f -size 0 -delete
  # die .pc-Dateien nennen /nix/store/<hash>-<paket>, im Sysroot liegt alles flach
  for n in "$SR"/lib/pkgconfig/*.pc; do [ -L "$n" ] || sed -i '' -E 's#/nix/store/[^/ ]+##g' "$n"; done
  # PDs C-Header bleiben draußen (die des SDK sind vollständiger), CoreFoundation & Co. liegen flach in /include: weg damit
  find "$SR/include" -maxdepth 1 -type f \( -name 'CF*.h' -o -name 'NS*.h' \) -delete
  sed -i '' 's/^#elif defined(__unix__)$/#elif defined(__unix__) || defined(__APPLE__)/' "$SR/glinc/EGL/eglplatform.h"
  # wayland-protocols: die Beschreibungen (XML) aus PDs Quellen, im Abbild fehlen sie
  local wp="${WAYLAND_PROTOCOLS:-$HOME/ClokeOS-work/pd26/pd/src/ThirdParty/wayland-protocols/share/wayland-protocols}"
  rm -rf "$W/wayland-protocols"; cp -R "$wp" "$W/wayland-protocols"
  printf 'pkgdatadir=/../wayland-protocols\nName: wayland-protocols\nDescription: aus PDs Quellen\nVersion: 1.45\n' > "$SR/lib/pkgconfig/wayland-protocols.pc"
  # Pakete, die in Requires.private stehen, aber nicht im Abbild liegen
  export PKG_CONFIG_LIBDIR="$SR/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$SR"
  for _ in 1 2 3 4 5 6; do
    miss=$(for f in "$SR"/lib/pkgconfig/*.pc; do pkg-config --cflags "$(basename "$f" .pc)" 2>&1 | grep -o "Package '[^']*', required" | sed "s/Package '//;s/', required//"; done | sort -u) || true
    [ -z "$miss" ] && break
    for m in $miss; do echo "  Platzhalter: $m"; printf 'Name: %s\nDescription: nicht im Abbild\nVersion: 99.0\n' "$m" > "$SR/lib/pkgconfig/$m.pc"; done
  done
  du -sh "$SR"
}

# libgpg-error (libgcrypt braucht es) fehlt im Abbild; Quellen wie bei webkit/gpgerror.sh
gpgerror() {
  local src="$1" b="$W/gpg-error"; rm -rf "$b"; mkdir -p "$b"; cd "$b"
  "$src/configure" --host=aarch64-apple-darwin --build=aarch64-apple-darwin --prefix=/ --disable-shared --enable-static --disable-nls --disable-doc \
    --disable-tests --disable-languages CC="clang -target $T -isysroot $SDK" CFLAGS="-O2 -fPIC -fno-stack-check -include sys/stat.h" \
    LDFLAGS="-nostdlib -L$SR/usr/lib -Wl,-no_fixup_chains" LIBS="-lSystem" >"$b.log" 2>&1
  make -j8 >>"$b.log" 2>&1; make install DESTDIR="$b/inst" >>"$b.log" 2>&1
  cp inst/lib/libgpg-error.a "$SR/lib/"; cp inst/include/*.h "$SR/include/"; cp inst/lib/pkgconfig/gpg-error.pc "$SR/lib/pkgconfig/"; cd "$here"
  echo "libgpg-error im Sysroot"
}

konfig() {
  local src="$1"; mkdir -p "$B"   # für einen ganz neuen Bau vorher $W/build löschen
  # kleine Lücken zwischen Apples Headern und PDs libSystem
  xcrun clang -target $T -isysroot "$SDK" -O2 -fno-builtin -c "$here/luecken.c" -o "$W/luecken.o"
  local c="-DKERN_NOT_FOUND=56 -DUSE_TZONE_MALLOC=0 -DWL_EGL_PLATFORM=1 -fno-stack-check -Qunused-arguments -w -isystem $SR/glinc"
  local l="-nostdlib -L$SR/usr/lib -L$SR/lib -Wl,-no_fixup_chains -Wl,-dead_strip_dylibs -Wl,-not_for_dyld_shared_cache -Wl,-U,__NSConcreteStackBlock $W/luecken.o"
  export PKG_CONFIG_LIBDIR="$SR/lib/pkgconfig:$SR/share/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$SR"; unset PKG_CONFIG_PATH
  cmake -S "$src" -B "$B" -G Ninja \
    -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_CROSSCOMPILING=ON -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_OSX_SYSROOT="$SDK" \
    -DCMAKE_C_COMPILER="$(xcrun -f clang)" -DCMAKE_CXX_COMPILER="$(xcrun -f clang++)" \
    -DCMAKE_C_FLAGS="$c -isystem $SR/include" -DCMAKE_CXX_FLAGS="$c -nostdinc++ -isystem $SR/usr/include/c++/v1 -isystem $SR/include" \
    -DCMAKE_EXE_LINKER_FLAGS="$l" -DCMAKE_SHARED_LINKER_FLAGS="$l" -DCMAKE_MODULE_LINKER_FLAGS="$l" \
    -DCMAKE_C_STANDARD_LIBRARIES="-lSystem" -DCMAKE_CXX_STANDARD_LIBRARIES="-lsharpyuv -lc++ -lc++abi -lSystem" \
    -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_NAME_DIR=/usr/lib -DCMAKE_INSTALL_RPATH=/usr/lib -DCMAKE_SKIP_BUILD_RPATH=ON -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON \
    -DCMAKE_PREFIX_PATH="$SR;$SR/usr" -DCMAKE_LIBRARY_PATH="$SR/lib;$SR/usr/lib" -DCMAKE_INCLUDE_PATH="$SR/include" -DCMAKE_FIND_ROOT_PATH="$SR;$SR/usr" -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_USE_CMAKE_SYSTEM_PATH=OFF -DCMAKE_FIND_FRAMEWORK=NEVER \
    -DPython_EXECUTABLE=/opt/homebrew/bin/python3 -DPORT=GTK -DWAYLAND_SCANNER="${WAYLAND_SCANNER:?Pfad zu wayland-scanner (pd26/compositor/sysroot.sh baut ihn)}" \
    -DUSE_APPLE_ICU=OFF -DUSE_GTK4=OFF -DENABLE_X11_TARGET=OFF -DENABLE_WAYLAND_TARGET=ON -DENABLE_INTROSPECTION=OFF -DENABLE_JOURNALD_LOG=OFF \
    -DENABLE_DOCUMENTATION=OFF -DENABLE_BUBBLEWRAP_SANDBOX=OFF -DENABLE_JIT=OFF -DENABLE_C_LOOP=ON -DENABLE_SAMPLING_PROFILER=OFF -DENABLE_WEBASSEMBLY=OFF \
    -DUSE_GSTREAMER=OFF -DENABLE_VIDEO=OFF -DENABLE_WEB_AUDIO=OFF -DENABLE_WEB_CODECS=OFF -DENABLE_SPEECH_SYNTHESIS=OFF -DENABLE_MEDIA_STREAM=OFF \
    -DENABLE_WEB_RTC=OFF -DENABLE_GAMEPAD=OFF -DENABLE_SPELLCHECK=OFF -DENABLE_WEBGL=OFF -DENABLE_XSLT=OFF -DENABLE_GPU_PROCESS=OFF -DENABLE_WEBXR=OFF \
    -DENABLE_WK_WEB_EXTENSIONS=OFF -DUSE_AVIF=OFF -DUSE_JPEGXL=OFF -DUSE_LCMS=OFF -DUSE_WOFF2=OFF -DUSE_GBM=OFF -DUSE_LIBDRM=OFF -DUSE_LIBBACKTRACE=OFF \
    -DUSE_LIBSECRET=OFF -DUSE_LIBHYPHEN=OFF -DUSE_LIBRICE=OFF -DUSE_SYSPROF_CAPTURE=OFF -DENABLE_API_TESTS=OFF -DENABLE_LAYOUT_TESTS=OFF -DENABLE_MINIBROWSER=OFF
}

# GIO-Modul für https (GnuTLS liegt im Abbild), wie nix/pkgs/gtk/glib-networking.nix; GLib sucht es in /lib/gio/modules
tls() {
  local src="$1" b="$W/tls"; rm -rf "$b"; mkdir -p "$b" "$SR/bin"
  printf '#!/bin/sh\nexit 0\n' > "$SR/bin/gio-querymodules"; chmod +x "$SR/bin/gio-querymodules"   # wird nur genannt, nie gebraucht
  cat > "$b/cross.ini" <<EOT
[binaries]
c = ['$(xcrun -f clang)', '-target', '$T', '-isysroot', '$SDK', '-fno-stack-check', '-isystem', '$SR/include']
ar = '$(xcrun -f ar)'
strip = '$(xcrun -f strip)'
pkg-config = '$(command -v pkg-config)'
[built-in options]
c_link_args = ['-nostdlib', '-L$SR/usr/lib', '-L$SR/lib', '-Wl,-no_fixup_chains', '-Wl,-dead_strip_dylibs', '-lSystem']
[properties]
needs_exe_wrapper = true
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOT
  export PKG_CONFIG_LIBDIR="$SR/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$SR"; unset PKG_CONFIG_PATH
  local meson="${MESON:-$HOME/ClokeOS-work/raven/dl/mv/bin/meson}"
  "$meson" setup "$b/bau" "$src" --cross-file "$b/cross.ini" --prefix=/ --libdir=lib -Dgnutls=enabled -Dopenssl=disabled -Dlibproxy=disabled \
    -Dgnome_proxy=disabled -Dinstalled_tests=false > "$b/setup.log" 2>&1 || { tail -5 "$b/setup.log" >&2; return 1; }
  "$meson" compile -C "$b/bau" > "$b/bau.log" 2>&1 || { grep -m8 -E 'error|FAILED|Undefined' -A3 "$b/bau.log" >&2; return 1; }
  cp "$(find "$b/bau/tls/gnutls" -name 'libgiognutls.*' -type f | grep -E '\.(so|dylib)$' | head -1)" "$b/libgiognutls.so"
  xcrun strip -x "$b/libgiognutls.so"; codesign -f -s - "$b/libgiognutls.so" 2>/dev/null; ls -la "$b/libgiognutls.so"
}

case "${1:?sysroot, cmake, bau oder ablage}" in
  sysroot) sysroot "$2" ;;
  gpg-error) gpgerror "$2" ;;
  cmake) konfig "$2" ;;
  bau) shift; ninja -C "$B" "${@:--j9}" ;;
  tls) tls "$2" ;;
  ablage) rm -rf "$W/stage"; DESTDIR="$W/stage" ninja -C "$B" install >/dev/null
    # pd26/build.sh holt libwebkit2gtk-4.1.0.dylib mit debugfs aus dem Basis-Image, und das folgt keinen Verweisen: Die echten Dateien
    # tragen deshalb den Installationsnamen. libwayland liegt bei PD in /lib
    for n in webkit2gtk javascriptcoregtk; do f="$W/stage/usr/lib/lib$n-4.1.0.dylib"; [ ! -L "$f" ] || { r=$(readlink "$f"); rm "$f"; mv "${f%/*}/${r##*/}" "$f"; }; done
    find "$W/stage/usr/lib" "$W/stage/usr/libexec" -type f \( -name '*.dylib' -o -name '*.so' -o -name 'WebKit*Process' \) | while read -r f; do
      xcrun strip -x "$f"; for w in client server; do install_name_tool -change "@rpath/libwayland-$w.0.dylib" "/lib/libwayland-$w.0.dylib" "$f"; done; codesign -f -s - "$f"; done
    du -sh "$W/stage" ;;
esac
