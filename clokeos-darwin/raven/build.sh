#!/bin/bash
# Baut Raven (https://github.com/mirkobrombin/raven, GPL-3.0) für ClokeOS (x86_64, oder arm64 mit Unicorn als CPU, GPL-2.0) auf dem Mac: Quellen holen, den Darwin-Port
# (raven-darwin.patch: Mach-Backend statt ptrace, Plattform-Shims) anwenden, mit CMake für x86_64-apple-macos11 bauen.
#
#   raven/build.sh <stage>     legt <stage>/usr/libexec/raven/{raven,raven-bootstrap} und die gepatchte libc++ ab
#
# Ohne Vulkan, OpenSSL, Skia, FreeType und libpng: 64-Bit-Konsolenprogramme und einfache Fenster über den X11-Desktop (xcb,
# xkbcommon, pixman); mit Skia (nur CPU) und Liberation-Schriften auch Text. Getestet: ein Konsolenprogramm, ein GDI-Fenster mit Text.
# x86_64: Raven führt x86-64-Code nativ aus (Mach-Backend). arm64 (CLOKEOS_ARCH=arm64): raven-arm64.patch kommt dazu, der x86-64-Code des
# Programms läuft in Unicorn ($WORK/download/unicorn, gebaut von xlat/build.sh), siehe docs/raven-port.md.
set -euo pipefail
source "$(dirname "$0")/../config.sh"
need "$DEBUGFS" clang cmake ninja git python3 nm curl brew x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc pkg-config
case "$CLOKE_ARCH" in
  x86_64) R="$WORK/raven"; triple=x86_64; skia_cpu=x64; meson_family=x86_64 ;;
  arm64) R="$WORK/raven-arm64"; triple=arm64; skia_cpu=arm64; meson_family=aarch64
    [ -f "$WORK/download/unicorn/src/CMakeLists.txt" ] || { echo "Raven (arm64) ohne Unicorn übersprungen: Quelle nach $WORK/download/unicorn/src klonen (siehe xlat/build.sh)" >&2; exit 0; } ;;
  *) echo "Raven gibt es nur für x86_64 und arm64" >&2; exit 0 ;;
esac

stage="$1"
# Basis-Image: das von config.sh (PureDarwin 20.5, X11-Desktop) oder RAVEN_BASE_IMG, z. B. das PureDarwin-26.5-Image von pd26/build.sh
# (Wayland, kein X11: Raven zeigt seine Fenster dann über den Wayland-Desktop, Sysroot und libc++ kommen aus diesem Image)
PD_IMG="${RAVEN_BASE_IMG:-$PD_IMG}"
pd26=0; case "$(basename "$PD_IMG")" in *-26.*|*wayland-2[6-9]*|*wayland-20[2-9][0-9]*) pd26=1 ;; esac
# x86_64: Upstream 013f61b mit raven-darwin-013f61b.patch (raven startet raven-runtime; Agent, Landlock und Warm-Host sind Linux-only und
# unter Darwin aus, Rust-Crates für x86_64-apple-darwin). arm64 bleibt bei 387c718, weil raven-arm64.patch (Unicorn) nur dort passt.
if [ "$CLOKE_ARCH" = x86_64 ]; then
  REV=013f61b876db94746fc8bb5d0c4150d6331ef047; patches="raven-darwin-013f61b.patch"
  command -v cargo >/dev/null || { echo "cargo fehlt (Raven baut Rust-Crates): rustup installieren" >&2; exit 1; }
  rustup target list --installed 2>/dev/null | grep -qx x86_64-apple-darwin || { echo "Rust-Ziel fehlt: rustup target add x86_64-apple-darwin" >&2; exit 1; }
else
  REV=387c718393777983d38a43d269df1ff13bfb5c04; patches="raven-darwin.patch raven-arm64.patch"
fi
src="$R/src"
build="$R/build"
mkdir -p "$R"
if [ "$CLOKE_ARCH" = arm64 ]; then
  # Unicorn mit unicorn-fast.patch (Stores ohne Nachschlagen der Speicherabbildung, pause als nop): eine eigene Kopie, damit xlat's
  # ucrun bei seiner Version bleibt
  uni="$R/unicorn"
  if [ ! -f "$uni/build-arm64/libunicorn-static.a" ] || [ "$(cat "$uni/.patch" 2>/dev/null)" != "$(shasum "$HERE/raven/unicorn-fast.patch" | cut -d' ' -f1)" ]; then
    rm -rf "$uni"; mkdir -p "$uni/build-arm64"
    cp -R "$WORK/download/unicorn/src" "$uni/src"
    (cd "$uni/src" && patch -p1 -s < "$HERE/raven/unicorn-fast.patch")
    (cd "$uni/build-arm64" && cmake ../src -DCMAKE_BUILD_TYPE=Release -DUNICORN_ARCH="x86;aarch64" -DBUILD_SHARED_LIBS=OFF \
      -DUNICORN_BUILD_TESTS=OFF -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 \
      -DCMAKE_OSX_SYSROOT="$(xcrun --show-sdk-path)" -DCMAKE_C_FLAGS=-fno-stack-check >/dev/null && make -j6 unicorn >/dev/null)
    shasum "$HERE/raven/unicorn-fast.patch" | cut -d' ' -f1 > "$uni/.patch"
  fi
fi
if [ ! -d "$src/.git" ]; then
  git clone -q https://github.com/mirkobrombin/raven.git "$src"
fi
want=$(cd "$HERE/raven" && cat $patches | shasum | cut -d' ' -f1)$CLOKE_ARCH
if [ "$(cat "$src/.clokeos-patch" 2>/dev/null)" != "$want" ]; then
  # ein älterer Klon kennt den Stand noch nicht
  git -C "$src" cat-file -e "$REV^{commit}" 2>/dev/null || git -C "$src" fetch -q origin
  git -C "$src" checkout -q -f "$REV"
  git -C "$src" clean -fdq -- native scripts CMakeLists.txt
  for p in $patches; do git -C "$src" apply --whitespace=nowarn "$HERE/raven/$p"; done
  echo "$want" > "$src/.clokeos-patch"
fi
# Sysroot für den X11-Desktop: Header und Bibliotheken (xcb, xkbcommon, freetype, png) kommen aus dem PureDarwin-Image, pixman
# wird aus dem Quelltext gebaut (meson aus einer venv)
sys="$R/sysroot"
sysid="$(basename "$PD_IMG") pd26=$pd26"     # Abbild und Desktop-Art: mit der falschen Art gebaut fehlt Raven die Fensterausgabe
[ "$(cat "$sys/.image" 2>/dev/null)" = "$sysid" ] || rm -rf "$sys"
if [ ! -f "$sys/lib/libpixman-1.a" ]; then
  rm -rf "$sys"; mkdir -p "$sys/lib/pkgconfig"
  read -r root_start _ < <(gpt_part "$PD_IMG" "$GUID_LINUX_FS")
  fs0="$PD_IMG?offset=$((root_start * 512))"
  if [ "$pd26" = 1 ]; then
    # PD 26.5: nur die nötigen Header (PDs CoreFoundation-Header würden die des Apple-SDK überdecken), Wayland statt X11.
    # wayland-client und epoll-shim als dylib aus /lib (dort liegen sie im Image), xkbcommon statisch.
    mkdir -p "$sys/include"
    "$DEBUGFS" -R "rdump /include/xkbcommon /include/freetype2 /include/libpng16 /include/libepoll-shim $sys/include" "$fs0" >/dev/null 2>&1
    for f in png.h pngconf.h pnglibconf.h zlib.h zconf.h wayland-client-core.h wayland-client-protocol.h wayland-client.h wayland-util.h \
             wayland-version.h wayland-cursor.h wayland-egl.h wayland-egl-core.h; do
      "$DEBUGFS" -R "dump /include/$f $sys/include/$f" "$fs0" >/dev/null 2>&1
    done
    for f in libxkbcommon.a libwayland-client.0.dylib libfreetype.6.20.6.dylib libcrypto.a libssl.a; do
      "$DEBUGFS" -R "dump /lib/$f $sys/lib/$f" "$fs0" >/dev/null 2>&1
    done
    ln -sf libfreetype.6.20.6.dylib "$sys/lib/libfreetype.dylib"
    scanner="${WAYLAND_SCANNER:-${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26}/build/host/wayland-scanner}"
    protocols="${WAYLAND_PROTOCOLS_DIR:-${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26}/pd/src/ThirdParty/wayland-protocols/share/wayland-protocols}"
    [ -x "$scanner" ] && [ -f "$protocols/stable/xdg-shell/xdg-shell.xml" ] || { echo "wayland-scanner/wayland-protocols fehlen: erst pd26/compositor/sysroot.sh laufen lassen" >&2; exit 1; }
    mkdir -p "$sys/bin"; ln -sf "$scanner" "$sys/bin/wayland-scanner"
    cat > "$sys/lib/pkgconfig/wayland-client.pc" <<PC
Name: wayland-client
Description: aus dem PD-26.5-Image
Version: 1.25.0
Cflags: -I$sys/include
Libs: -L$sys/lib -lwayland-client.0
PC
    cat > "$sys/lib/pkgconfig/wayland-protocols.pc" <<PC
pkgdatadir=$protocols
Name: wayland-protocols
Description: PDs vendorte Protokolle
Version: 1.45
PC
    cat > "$sys/lib/pkgconfig/xkbcommon.pc" <<PC
Name: xkbcommon
Description: aus dem PD-26.5-Image (statisch)
Version: 1.7.0
Cflags: -I$sys/include
Libs: -L$sys/lib -lxkbcommon
PC
    cat > "$sys/lib/pkgconfig/freetype2.pc" <<PC
Name: FreeType 2
Description: aus dem PD-26.5-Image
Version: 26.2.20
Cflags: -I$sys/include/freetype2
Libs: -L$sys/lib -lfreetype
PC
  else
  "$DEBUGFS" -R "rdump /include $sys" "$fs0" >/dev/null 2>&1
  for f in $("$DEBUGFS" -R "ls -l /lib" "$fs0" 2>/dev/null | awk '{print $NF}' | grep -E "^lib(xcb|xkbcommon|freetype|png|X11|Xau|Xdmcp|fontconfig|expat)[^/]*\.(a|dylib)$"); do
    "$DEBUGFS" -R "dump /lib/$f $sys/lib/$f" "$fs0" >/dev/null 2>&1
  done
  for f in xcb xcb-xkb xcb-xfixes xcb-xinput xkbcommon xkbcommon-x11 freetype2 xproto xau xdmcp pthread-stubs; do
    "$DEBUGFS" -R "dump /lib/pkgconfig/$f.pc $sys/lib/pkgconfig/$f.pc" "$fs0" >/dev/null 2>&1
  done
  fi
  echo "$sysid" > "$sys/.image"
  # Verknüpfungen kommen aus dem Image als leere Dateien: durch die versionierte Bibliothek ersetzen
  for f in "$sys"/lib/*.dylib; do
    [ -s "$f" ] && continue
    b=${f%.dylib}; t=$(ls -S "$b".*.dylib 2>/dev/null | head -1)
    [ -n "$t" ] && [ -s "$t" ] && cp "$t" "$f"
  done
  for f in "$sys"/lib/pkgconfig/*.pc; do
    [ -f "$f" ] || continue
    sed -i '' -e "s#^prefix=.*#prefix=$sys#" -e '/^Requires.private/d' -e '/^Libs.private/d' -e "s#/nix/store/[a-z0-9]*-[A-Za-z0-9._-]*#$sys#g" "$f"
  done
  # OpenSSL (Zertifikate in crypt32): Bibliotheken aus dem Image, Header von Homebrews openssl@3 (gleiche Hauptversion)
  mkdir -p "$sys/ssl/include" "$R/dl"
  cp -R "$(brew --prefix openssl@3)/include/openssl" "$sys/ssl/include/"
  for f in libcrypto.a libssl.a; do "$DEBUGFS" -R "dump /lib/$f $sys/lib/$f" "$fs0" >/dev/null 2>&1; done
  # libpng 1.6.59 (Raven verlangt mindestens diese Version, das Image hat 1.6.58)
  png=1.6.59
  [ -d "$R/dl/libpng-$png" ] || { curl -sL "https://download.sourceforge.net/libpng/libpng-$png.tar.xz" | tar xJ -C "$R/dl"; }
  cmake -G Ninja -S "$R/dl/libpng-$png" -B "$R/dl/libpng-build" -DCMAKE_TOOLCHAIN_FILE="$HERE/raven/toolchain-$CLOKE_ARCH.cmake" -DCMAKE_BUILD_TYPE=Release \
    -DPNG_SHARED=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_INSTALL_PREFIX="$sys/png" >/dev/null
  ninja -C "$R/dl/libpng-build" install >/dev/null
  pixman=0.46.4
  mkdir -p "$R/dl"
  [ -d "$R/dl/pixman-$pixman" ] || { curl -sL "https://www.cairographics.org/releases/pixman-$pixman.tar.gz" | tar xz -C "$R/dl"; }
  python3 -m venv "$R/dl/mv" >/dev/null && "$R/dl/mv/bin/pip" -q install meson >/dev/null 2>&1
  cat > "$R/dl/cross.ini" <<INI
[binaries]
c = ['clang', '-target', '$triple-apple-macos11.0']
cpp = ['clang++', '-target', '$triple-apple-macos11.0']
ar = 'ar'
strip = 'strip'
[host_machine]
system = 'darwin'
cpu_family = '$meson_family'
cpu = '$meson_family'
endian = 'little'
[built-in options]
c_args = ['-fPIC']
INI
  PATH="$R/dl/mv/bin:$PATH" meson setup "$R/dl/pixman-build" "$R/dl/pixman-$pixman" --cross-file "$R/dl/cross.ini" \
    --default-library=static -Dopenmp=disabled -Dgtk=disabled -Dlibpng=disabled -Dtests=disabled -Ddemos=disabled -Dprefix="$sys" -Dbuildtype=release >/dev/null
  PATH="$R/dl/mv/bin:$PATH" ninja -C "$R/dl/pixman-build" install >/dev/null
fi
export PKG_CONFIG_LIBDIR="$sys/lib/pkgconfig" PKG_CONFIG_PATH="$sys/lib/pkgconfig"
# Text in Fenstern: Skia (nur CPU, ohne CoreText) und die Schriften. Von Skia wird nur FreeType gebraucht; git-sync-deps holt
# dagegen 7 GB, deshalb wird FreeType allein geholt.
text="$R/text"
mkdir -p "$text/pnginc"
cp "$sys/include/png.h" "$sys/include/pngconf.h" "$sys/include/pnglibconf.h" "$text/pnginc/"
if [ ! -f "$text/cpu-fonts/libskia.a" ]; then
  skia_rev=a21aae83d6e4e3da284100a30f0a5eafc443b60f
  if [ ! -d "$text/skia/.git" ]; then
    git init -q "$text/skia"
    git -C "$text/skia" fetch -q --depth=1 https://skia.googlesource.com/skia.git "$skia_rev"
    git -C "$text/skia" checkout -q FETCH_HEAD
  fi
  if [ ! -f "$text/skia/third_party/externals/freetype/include/freetype/freetype.h" ]; then
    ft_rev=$(sed -n 's#.*"third_party/externals/freetype" *: *"[^"]*@\([0-9a-f]*\)".*#\1#p' "$text/skia/DEPS")
    mkdir -p "$text/skia/third_party/externals/freetype"
    git -C "$text/skia/third_party/externals/freetype" init -q
    git -C "$text/skia/third_party/externals/freetype" fetch -q --depth=1 https://chromium.googlesource.com/chromium/src/third_party/freetype2.git "$ft_rev"
    git -C "$text/skia/third_party/externals/freetype" checkout -q FETCH_HEAD
  fi
  python3 "$text/skia/bin/fetch-gn" >/dev/null
  mkdir -p "$text/cpu-fonts"
  python3 - "$src/scripts/provision-text.py" "$text" "$skia_cpu" <<'PY'
import re, sys
args = re.search(r'SKIA_ARGUMENTS = """(.*?)"""', open(sys.argv[1]).read(), re.S).group(1)
args += 'target_os = "mac"\ntarget_cpu = "%s"\nskia_use_system_freetype2 = false\nskia_use_fonthost_mac = false\n' % sys.argv[3]
args += 'extra_cflags = ["-mmacosx-version-min=11.0", "-fPIC", "-isystem", "%s/pnginc"]\n' % sys.argv[2]
open(sys.argv[2] + "/cpu-fonts/args.gn", "w").write(args)
PY
  (cd "$text/skia" && ./bin/gn gen "$text/cpu-fonts" >/dev/null)
  ninja -C "$text/cpu-fonts" skia >/dev/null
fi
if [ ! -f "$text/fonts/RavenSans-Regular.ttf" ]; then
  # macOS-tar kennt --wildcards nicht; fontTools aus einer venv
  mkdir -p "$text/shim"
  printf '#!/bin/bash\nargs=(); for a in "$@"; do [ "$a" = --wildcards ] || args+=("$a"); done\nexec /usr/bin/tar "${args[@]}"\n' > "$text/shim/tar"
  chmod +x "$text/shim/tar"
  [ -x "$R/dl/mv/bin/pip" ] || python3 -m venv "$R/dl/mv" >/dev/null
  "$R/dl/mv/bin/pip" -q install fonttools >/dev/null 2>&1
  PATH="$text/shim:$PATH" "$R/dl/mv/bin/python" "$src/scripts/provision-text.py" --output "$text" --fonts-only >/dev/null
fi
# die Gast-Komponenten (RTL, ucrtbase, Controls) baut Raven mit MinGW aus den eigenen Quellen; ein anderer Upstream-Stand baut sie neu
# (die Laufzeit verlangt Komponenten ihres Stands, z. B. raven-picker.exe ab 013f61b). Die Installer-Komponenten (ReactOS) bleiben.
[ "$(cat "$R/components/.rev" 2>/dev/null)" = "$REV" ] || { rm -rf "$R/components/rtl" "$R/components/controls" "$R/components/controls32"; mkdir -p "$R/components"; echo "$REV" > "$R/components/.rev"; }
[ -f "$R/components/rtl/raven-rtl.dll" ] || python3 "$src/scripts/provision-rtl.py" --output "$R/components/rtl" >/dev/null
[ -f "$R/components/controls/ucrtbase.dll" ] && grep -aq SHGetImageList "$R/components/controls/raven-shell.dll" || python3 "$src/scripts/provision-controls.py" --output "$R/components/controls" >/dev/null
# 32-Bit-Komponenten (MinGW i686): Controls und ucrtbase32 (die CMake-Regel dafür hängt an Bedingungen, die hier nicht gelten)
[ -f "$R/components/controls32/comctl32.dll" ] && grep -aq SHGetImageList "$R/components/controls32/raven-shell.dll" || python3 "$src/scripts/provision-controls.py" --arch x86 --output "$R/components/controls32" >/dev/null
# Installer-Komponenten (msiexec, regsvr32, msxml3, oleaut32, windowscodecs ...): bauen aus den ReactOS-Quellen (ca. 150 MB Archiv),
# brauchen widl (MinGW, pro Architektur) und bison >= 3.8 (brew)
bisonbin="$(brew --prefix bison 2>/dev/null)/bin"
[ -x "$bisonbin/bison" ] || { echo "bison fehlt: brew install bison" >&2; exit 1; }
for a in x86_64:x64:installer i686:x86:installer32; do
  triple="${a%%:*}"; rest="${a#*:}"; arch="${rest%%:*}"; dir="${rest#*:}"
  mkdir -p "$R/shim-$arch"; ln -sf "$(command -v $triple-w64-mingw32-widl)" "$R/shim-$arch/widl"
  [ -f "$R/components/$dir/msi.dll" ] || PATH="$R/shim-$arch:$bisonbin:$PATH" python3 "$src/scripts/provision-installer.py" --arch "$arch" --output "$R/components/$dir" >/dev/null
done
crt="$src/native/upstream/raven-crt"
# ucrtbase32.dll: ab 013f61b baut CMake sie selbst (native/guest/raven-crt)
[ ! -f "$crt/ucrtbase.c" ] || {
i686-w64-mingw32-gcc -c -O2 -w -ffreestanding -fno-builtin "$crt/ucrtbase.c" -o "$R/ucrtbase32.o"
i686-w64-mingw32-gcc -shared -nostdlib -Wl,--entry,_DllMain@12,--image-base,0x1fc00000,--no-insert-timestamp -o "$R/ucrtbase32.dll" \
  "$R/ucrtbase32.o" "$crt/ucrtbase32.def" -lkernel32 -lgcc
}
rm -f "$build/CMakeCache.txt"
toolchain_args="-DCMAKE_TOOLCHAIN_FILE=$HERE/raven/toolchain-$CLOKE_ARCH.cmake"
unicorn_args=-DCMAKE_ASM_COMPILER_TARGET=x86_64-apple-macos11.0
link_args=()
desktop_args=-DRAVEN_DESKTOP_WAYLAND=OFF
if [ "$pd26" = 1 ]; then
  # PD 26.5: Wayland-Desktop (neuswc), libwayland-client liegt im Image als @rpath-Bibliothek in /usr/lib
  desktop_args="-DRAVEN_DESKTOP_WAYLAND=ON -DRAVEN_DESKTOP_X11=OFF -DWAYLAND_SCANNER=$sys/bin/wayland-scanner"
  link_args=("-DCMAKE_EXE_LINKER_FLAGS=-Wl,-rpath,/usr/lib")
fi
if [ "$CLOKE_ARCH" = arm64 ]; then
  # arm64 läuft auf dem Mac selbst: ohne Toolchain-Datei (als Cross-Build fänden die Werkzeuge der Regeln ihren Pfad nicht)
  toolchain_args="-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0"
  # das Image liefert libxcb statisch: die Authentifizierungsbibliotheken kommen dazu
  unicorn_args="-DRAVEN_UNICORN=ON -DRAVEN_UNICORN_DIR=$R/unicorn -DRAVEN_JIT_DIR=$HERE/xlat/jit"   # RAVEN_JIT=1 at runtime selects the block JIT (xlat/jit) for 64-bit guests
  link_args=("-DCMAKE_EXE_LINKER_FLAGS=$sys/lib/libXau.a $sys/lib/libXdmcp.a")
fi
cmake -G Ninja -S "$src" -B "$build" $toolchain_args -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_DISABLE_FIND_PACKAGE_Vulkan=ON \
  -DFREETYPE_INCLUDE_DIR_freetype2="$sys/include/freetype2" -DFREETYPE_INCLUDE_DIR_ft2build="$sys/include/freetype2" \
  -DFREETYPE_LIBRARY_RELEASE="$sys/lib/libfreetype.dylib" -DRAVEN_SKIA_SOURCE="$text/skia" -DRAVEN_SKIA_LIBRARY="$text/cpu-fonts/libskia.a" \
  -DRAVEN_FONT_DIRECTORY="$text/fonts" -DOPENSSL_INCLUDE_DIR="$sys/ssl/include" -DOPENSSL_CRYPTO_LIBRARY="$sys/lib/libcrypto.a" -DOPENSSL_SSL_LIBRARY="$sys/lib/libssl.a" \
  -DPNG_LIBRARY_RELEASE="$sys/png/lib/libpng16.a" -DPNG_PNG_INCLUDE_DIR="$sys/png/include" $desktop_args -DCMAKE_FIND_ROOT_PATH="$sys" \
  $unicorn_args ${link_args[@]+"${link_args[@]}"} -DRAVEN_RTL_COMPONENT_PATH="$R/components/rtl/raven-rtl.dll" \
  -DRAVEN_CONTROLS_COMPONENT_DIR="$R/components/controls" -DRAVEN_CONTROLS32_COMPONENT_DIR="$R/components/controls32" \
  -DRAVEN_INSTALLER_COMPONENT_DIR="$R/components/installer" -DRAVEN_INSTALLER32_COMPONENT_DIR="$R/components/installer32" >/dev/null
runtime=; [ "$CLOKE_ARCH" = x86_64 ] && runtime=raven-runtime
# ab 013f61b hat jede Gast-DLL (winmm, d3d11, icu, mscoree, ucrtbase32 ...) ihr eigenes *_component-Ziel; "all" baute dazu ~700 Testprogramme
components=$(ninja -C "$build" -t targets all 2>/dev/null | sed -n 's#^\(native/\)\{0,1\}\([A-Za-z0-9_]*\): phony$#\2#p' |
  grep -E '_components?$|_components?_(32|64)$|^intl_nls$|^windows_winmd$|^raven_cmd$' | sort -u)
ninja -C "$build" raven $runtime raven-bootstrap installer_components_64 installer_components_32 $components >/dev/null

# PureDarwins libc++ (20.5) bricht bei std::uncaught_exceptions ab: die Bibliothek wird im Image ersetzt. Die von PD 26.5 ruft
# __cxa_uncaught_exceptions der libc++abi und bleibt, wie sie ist.
if [ "$pd26" = 0 ]; then
read -r root_start _ < <(gpt_part "$PD_IMG" "$GUID_LINUX_FS")
fs="$PD_IMG?offset=$((root_start * 512))"
mkdir -p "$WORK/tmp/raven"
"$DEBUGFS" -R "dump /usr/lib/libc++.1.dylib $WORK/tmp/raven/libc++.1.dylib" "$fs" >/dev/null 2>&1
[ -s "$WORK/tmp/raven/libc++.1.dylib" ] || { echo "libc++.1.dylib nicht aus dem Image geholt" >&2; exit 1; }
python3 -I "$src/native/platform/patch_libcxx.py" "$WORK/tmp/raven/libc++.1.dylib" "$WORK/tmp/raven/libc++.1.dylib.patched"
fi

mkdir -p "$stage/usr/libexec/raven" "$stage/usr/lib"
cp "$build/native/raven" "$build/native/raven-bootstrap" "$stage/usr/libexec/raven/"
[ ! -f "$build/native/raven-runtime" ] || { cp "$build/native/raven-runtime" "$stage/usr/libexec/raven/"; chmod 755 "$stage/usr/libexec/raven/raven-runtime"; }
cp -R "$text/fonts" "$stage/usr/libexec/raven/fonts"
# Stand für "raven --version" und die Upstream-Prüfung von cloke (cloke doctor / cloke update)
{ echo "upstream=$REV"; echo "upstream_date=$(git -C "$src" show -s --format=%cI "$REV")"
  echo "patch=$(cd "$HERE/raven" && cat $patches | shasum | cut -c1-12)"; echo "repo=mirkobrombin/raven"; } > "$stage/usr/libexec/raven/VERSION"
[ ! -f "$crt/ucrtbase.c" ] || cp "$R/ucrtbase32.dll" "$stage/usr/libexec/raven/"
[ ! -d "$build/native/x86" ] || cp -R "$build/native/x86" "$stage/usr/libexec/raven/x86"
[ ! -d "$build/native/WinMetadata" ] || cp -R "$build/native/WinMetadata" "$stage/usr/libexec/raven/WinMetadata"
# die Komponenten liegen neben dem Programm: Raven sucht sie dort
# (ab 013f61b liegen dort auch ~700 Testprogramme und Test-DLLs: Programme nur, wenn es sie auch für 32 Bit in x86/ gibt, also mitgeliefert)
for f in "$build"/native/*.dll "$build"/native/*.exe "$build"/native/*.com "$build"/native/*.nls "$build"/native/*.ocx; do
  [ -f "$f" ] || continue
  n=$(basename "$f")
  case "$n" in class-module.dll|module-path-library.dll|rundll32-fixture.dll|x64-missing-import.dll|x86-missing-import.dll) continue ;; esac
  case "$n" in *.dll) ;; *) [ ! -d "$build/native/x86" ] || [ -f "$build/native/x86/$n" ] || continue ;; esac
  cp "$f" "$stage/usr/libexec/raven/"
done
chmod 755 "$stage/usr/libexec/raven/raven" "$stage/usr/libexec/raven/raven-bootstrap"
# ClokeOS: raven-menubar bringt die Menüs der Windows-Fenster in die Menüleiste von PD 26.5 (Distributed Objects, pd26/include/PDMenuServer.h)
if [ "$CLOKE_ARCH" = x86_64 ]; then
  xcrun clang -arch x86_64 -mmacosx-version-min=10.15 -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new \
    -I"$HERE/pd26/include" -include "$HERE/pd26/include/pdprivate.h" "$HERE/raven/menubar/raven-menubar.m" -framework Foundation \
    -o "$stage/usr/libexec/raven/raven-menubar"
  chmod 755 "$stage/usr/libexec/raven/raven-menubar"
  # Raven.app: öffnet .exe/.msi/.lnk (Doppelklick in Fundus), ohne Datei Ravens Systemsteuerung; Symbol ist Ravens Logo
  app="$stage/Applications/Raven.app/Contents"
  rm -rf "$stage/Applications/Raven.app"; mkdir -p "$app/MacOS" "$app/Resources"
  cp "$HERE/raven/app/Info.plist" "$app/Info.plist"
  cp "$HERE/raven/app/Raven" "$app/MacOS/Raven"; chmod 755 "$app/MacOS/Raven"
  sips -Z 256 "$src/docs/logo.png" --out "$app/Resources/icon.png" >/dev/null
fi
if [ "$pd26" = 0 ]; then
  cp "$WORK/tmp/raven/libc++.1.dylib.patched" "$stage/usr/lib/libc++.1.dylib"
  chmod 755 "$stage/usr/lib/libc++.1.dylib"
fi
echo "Fertig: Raven für $CLOKE_ARCH ($(wc -c < "$build/native/raven" | tr -d ' ') Bytes)"
