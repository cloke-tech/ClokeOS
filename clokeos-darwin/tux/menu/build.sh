#!/bin/bash
# Menüs der Linux-Programme in der ClokeOS-Leiste (docs/pd26.md, "Menus of Linux programs"):
#
#   tux/menu/build.sh <x86_64|arm64> <ausgabe>
#     <ausgabe>/tux-menubar                   Mac-Seite, x86_64 + arm64
#     <ausgabe>/tux-appmenu                   Linux-Seite (musl), kommt nach /TUX/usr/lib/clokeos
#     <ausgabe>/libappmenu-gtk-module.so      GTK-3-Modul (musl), kommt nach /TUX/usr/lib/gtk-3.0/modules
#
# Das Modul ist appmenu-gtk-module aus vala-panel-appmenu (LGPL-3) mit platform.c von hier und zwei Patches. Header und Bibliotheken
# kommen aus Alpines Paketen (tux/apkroot.py, nur die nötigen, nicht deren Abhängigkeiten).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; top="$(cd "$here/../.." && pwd)"
arch="${1:?x86_64 oder arm64}"; out="${2:?Ausgabe}"; mkdir -p "$out"
export CLOKEOS_ARCH="$arch" CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
for f in "$APPMENU_TGZ" "$ALPINE_TGZ"; do [ -f "$f" ] || { echo "Fehlt: $f (CLOKEOS_FLAVOR=desktop ./fetch.sh)" >&2; exit 1; }; done
lld="$(command -v ld.lld || echo /opt/homebrew/bin/ld.lld)"
alpine=x86_64; [ "$arch" = arm64 ] && alpine=aarch64

sys="$WORK/sysroot/alpine-gtk3-$alpine-$ALPINE_VERSION"
if [ ! -f "$sys/.fertig" ]; then
  rm -rf "$sys"; mkdir -p "$sys"
  tar -xzf "$ALPINE_TGZ" -C "$sys"
  v="v${ALPINE_VERSION%.*}"
  printf 'https://dl-cdn.alpinelinux.org/alpine/%s/main\nhttps://dl-cdn.alpinelinux.org/alpine/%s/community\n' "$v" "$v" > "$sys/etc/apk/repositories"
  APKROOT_SYSROOT=1 python3 "$top/tux/apkroot.py" "$sys" "$alpine" "$WORK/download/apk-cache" musl-dev glib glib-dev gtk+3.0-dev \
    pango-dev harfbuzz-dev cairo-dev gdk-pixbuf-dev at-spi2-core-dev fribidi-dev freetype-dev libx11-dev xorgproto wayland-dev >/dev/null
  touch "$sys/.fertig"
fi

b="$WORK/tmp/tuxmenu-$arch"; rm -rf "$b"; mkdir -p "$b"
tar -xzf "$APPMENU_TGZ" -C "$b"
m="$b/vala-panel-appmenu-$APPMENU_VERSION/subprojects/appmenu-gtk-module"
patch -s -d "$m" -p1 < "$top/menubar/appmenu-clokeos.patch"   # Kürzel aus GtkAccelLabel (Xfce-Programme)
patch -s -d "$m" -p1 < "$here/appmenu-tux.patch"
cp "$here/platform.c" "$m/src/platform.c"

i="$sys/usr/include"
cc=(clang --target=$alpine-alpine-linux-musl --sysroot="$sys" -std=gnu11 -O2 -fno-stack-protector -ffile-prefix-map="$b/"= -ffile-prefix-map="$top/"=
    -nostdinc -isystem "$(clang -print-resource-dir)/include" -isystem "$i" -I"$i/glib-2.0" -I"$sys/usr/lib/glib-2.0/include" -I"$i/gio-unix-2.0")
gtk=(-I"$i/gtk-3.0" -I"$i/pango-1.0" -I"$i/harfbuzz" -I"$i/cairo" -I"$i/gdk-pixbuf-2.0" -I"$i/atk-1.0" -I"$i/fribidi" -I"$i/freetype2" -I"$m/lib" -I"$m/src")
o=()
for f in "$m"/lib/*.c "$m"/src/*.c; do   # Fremdcode ohne Warnungen, das eigene mit
  w=-w; [ "$(basename "$f")" = platform.c ] && w="-Wall -Wno-unused-parameter"
  "${cc[@]}" $w -fPIC -DG_LOG_DOMAIN=\"appmenu-gtk-module\" "${gtk[@]}" -c "$f" -o "$b/$(basename "$f" .c).o"; o+=("$b/$(basename "$f" .c).o")
done
# GTK und GLib sind im Programm schon geladen: das Modul nennt keine Bibliotheken, die Namen bindet der Lader
"$lld" -shared -soname libappmenu-gtk-module.so --hash-style=both -s "${o[@]}" -o "$out/libappmenu-gtk-module.so"

"${cc[@]}" -Wall -Wno-unused-parameter -fPIE -c "$here/tux-appmenu.c" -o "$b/tux-appmenu.o"
l="$sys/usr/lib"
"$lld" -pie --dynamic-linker "/lib/ld-musl-$alpine.so.1" --hash-style=both -z now --allow-shlib-undefined -s "$l/Scrt1.o" "$l/crti.o" "$b/tux-appmenu.o" \
  "$l/libgio-2.0.so.0" "$l/libgobject-2.0.so.0" "$l/libglib-2.0.so.0" "$sys/lib/ld-musl-$alpine.so.1" "$l/crtn.o" -o "$out/tux-appmenu"

xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -fobjc-arc -fno-stack-check -Wall -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -Wl,-no_fixup_chains -ffile-prefix-map="$here/"= -I"$top/pd26/include" -include "$top/pd26/include/pdprivate.h" "$here/tux-menubar.m" -framework Foundation -o "$out/tux-menubar"
chmod 755 "$out"/*
echo "$out"
