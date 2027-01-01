#!/bin/bash
# media/discs.sh [arch]: was der Player für DVD, Blu-ray und HD DVD braucht, alles von VideoLAN: libdvdread und libdvdnav (GPL-2.0-or-later),
# libbluray und libudfread (LGPL-2.1-or-later). Eigene Bibliotheken unter /Library/ClokeOS/Media, geladen erst, wenn eine Disc im Spiel ist.
# Kein Teil davon hebt einen Kopierschutz auf; was der Nutzer dafür selbst installiert hat, finden sie über disc/search.c.
#   CLOKEOS_DOWNLOAD   Ordner der Quellarchive    CLOKEOS_MEDIA   Arbeitsordner, Ergebnis in disc-<arch>/{lib,include}
#   CLOKEOS_MUPDF      Quellen von MuPDF: daraus kommt FreeType für die Schrift in Blu-ray-Menüs
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; A="${1:-x86_64}"
work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; dl="${CLOKEOS_DOWNLOAD:-$HOME/ClokeOS-work/download}"; out="$work/disc-$A"
ft="${CLOKEOS_MUPDF:-$dl/mupdf/mupdf-1.28.1-source}/thirdparty/freetype"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
site=https://download.videolan.org
list="libdvdread 7.1.1 a0d47876548bec806774bbf8dbf20bb19ba139464383156b32eb8e59915b90a9 $site/pub/videolan/libdvdread/7.1.1
libdvdnav 7.0.0 a2a18f5ad36d133c74bf9106b6445806fa253b09141a46392550394b647b221e $site/pub/videolan/libdvdnav/7.0.0
libudfread 1.2.0 bb477cbd4cfbfc7787d9d05b71ee5e70430f5cfebf1297497f7e83547958050f $site/videolan/libudfread
libbluray 1.5.0 f676408e91a5d321abf8b8d4dfdae36205c297dab5c54c3ec519639025f474a2 $site/videolan/libbluray/1.5.0"
mark="$(cat "$0" "$here"/disc/{search,ahead}.c "$here"/libbluray-*.patch | shasum -a 256 | cut -c1-16)"; [ "$(cat "$out/mark" 2>/dev/null)" != "$mark" ] || exit 0
while read -r n v sum url; do
  t="$dl/$n/$n-$v.tar.xz"; mkdir -p "$dl/$n"
  [ -f "$t" ] || curl -fsSL -o "$t" "$url/$n-$v.tar.xz"
  echo "$sum  $t" | shasum -a 256 -c - >/dev/null; [ -d "$dl/$n/$n-$v/src" ] || tar -xf "$t" -C "$dl/$n"
done <<< "$list"
case $A in arm64) min=11.0;; *) min=10.15;; esac
b="$work/build-disc-$A"; mkdir -p "$b" "$out/lib" "$out/include/"{dvdread,dvdnav,libbluray,udfread}
# -fno-stack-check: PDs libSystem kennt ___chkstk_darwin auf arm64 nicht
# -DNDEBUG: libdvdnav beendet sonst das ganze Programm, wenn eine Disc etwas Unerwartetes tut, statt es zu übergehen
cc=(xcrun clang -arch $A -mmacosx-version-min=$min -O2 -DNDEBUG -fvisibility=hidden -fno-stack-check -w -DHAVE_CONFIG_H=1 -Ddlopen=cloke_disc_dlopen)
lib() {         # <name> <kompatibel> <Objekte und Schalter…>
  local n="$1" c="$2"; shift 2
  "${cc[@]}" -dynamiclib -install_name "/Library/ClokeOS/Media/$n.dylib" -compatibility_version "$c" -current_version "$c" -L"$out/lib" "$@" -o "$out/lib/$n.dylib"
  strip -x "$out/lib/$n.dylib" 2>/dev/null || true
}
many() {        # <Ordner> <Schalter…> -- <Dateien…>: gleichzeitig übersetzen
  local d="$b/$1" f o=() p=(); shift; mkdir -p "$d"; while [ "$1" != -- ]; do o+=("$1"); shift; done; shift; objs=()
  for f in "$@"; do local x="$d/$(echo "$f" | sed 's/.*src.//; s|/|_|g; s/\.c$//').o"; objs+=("$x"); "${cc[@]}" "${o[@]}" -c "$f" -o "$x" & p+=($!); [ $(( ${#p[@]} % 8 )) != 0 ] || wait "${p[@]: -8:1}"; done
  for f in "${p[@]}"; do wait "$f"; done
}

s="$dl/libdvdread/libdvdread-7.1.1"; mkdir -p "$b/dvdread/dvdread"
cat > "$b/dvdread/config.h" <<'C'
#define PACKAGE_VERSION "7.1.1"
#define HAVE_SYS_PARAM_H 1
#define HAVE_LIMITS_H 1
#define HAVE_DIRENT_H 1
#define HAVE_DLFCN_H 1
#define HAVE_STRERROR_R 1
#define HAVE_DECL_STRERROR_R 1
#define HAVE_STATIC_ASSERT 1
#define UNUSED __attribute__((unused))
C
version() { sed "s/@$1_MAJOR@/$2/g; s/@$1_MINOR@/$3/g; s/@$1_MICRO@/$4/g" "$5" > "$6"; }
version DVDREAD_VERSION 7 1 1 "$s/src/dvdread/version.h.in" "$out/include/dvdread/version.h"
cp "$s"/src/dvdread/*.h "$out/include/dvdread/"
many dvdread -std=c11 -D_DEFAULT_SOURCE -D_LARGEFILE64_SOURCE -D_DARWIN_C_SOURCE -DDVDREAD_API_EXPORT -I"$b/dvdread" -I"$out/include" -I"$out/include/dvdread" -I"$s/src" -- "$s"/src/{bitreader,dvd_input,dvd_reader,dvd_udf,ifo_print,ifo_read,logger,md5,nav_print,nav_read,file/file_posix}.c "$here/disc/search.c"
lib libdvdread.8 8 "${objs[@]}"

s="$dl/libdvdnav/libdvdnav-7.0.0"; mkdir -p "$b/dvdnav"
{ echo '#define VERSION "7.0.0"'; for h in DLFCN INTTYPES MEMORY STDINT STDLIB STRINGS STRING SYS_STAT SYS_TYPES UNISTD; do echo "#define HAVE_${h}_H 1"; done; echo '#define HAVE_GETTIMEOFDAY 1'; } > "$b/dvdnav/config.h"
sed 's/@DVDNAV_MAJOR@/7/g; s/@DVDNAV_MINOR@/0/g; s/@DVDNAV_SUB@/0/g' "$s/src/dvdnav/version.h.in" > "$out/include/dvdnav/version.h"
cp "$s"/src/dvdnav/*.h "$out/include/dvdnav/"
many dvdnav -std=c17 -D_DEFAULT_SOURCE -D_DARWIN_C_SOURCE -DDVDNAV_API_EXPORT -I"$b/dvdnav" -I"$out/include" -I"$out/include/dvdnav" -I"$s/src" -I"$s/src/vm" -- "$s"/src/{dvdnav,highlight,logger,navigation,read_cache,searching,settings,vm/decoder,vm/getset,vm/play,vm/vm,vm/vmcmd,vm/vmget}.c
lib libdvdnav.4 4 "${objs[@]}" "$out/lib/libdvdread.8.dylib"

s="$dl/libudfread/libudfread-1.2.0"; mkdir -p "$b/udfread"
{ echo '#define HAVE_UDFREAD_VERSION_H 1'; for h in FCNTL PTHREAD STDINT STRING UNISTD INTTYPES STDLIB SYS_TYPES; do echo "#define HAVE_${h}_H 1"; done; } > "$b/udfread/config.h"
version UDFREAD_VERSION 1 2 0 "$s/src/udfread-version.h.in" "$out/include/udfread/udfread-version.h"
cp "$s"/src/*.h "$out/include/udfread/"
many udfread -std=c11 -D_DARWIN_C_SOURCE -DUDFREAD_API_EXPORT -I"$b/udfread" -I"$out/include/udfread" -I"$s/src" -- "$here/disc/ahead.c" "$s"/src/{ecma167,udfread,udfread-version}.c      # ahead.c statt default_blockinput.c: liest auf Laufwerken voraus
lib libudfread.3 3 "${objs[@]}"

# FreeType für die Schrift in Menüs und Textuntertiteln, nur die Teile für OpenType, fest in libbluray
mkdir -p "$b/freetype"
sed -E 's!^#define FT_CONFIG_OPTION_USE_(LZW|ZLIB)!// &!' "$ft/include/freetype/config/ftoption.h" > "$b/freetype/disc-ftoption.h"
cat > "$b/freetype/disc-ftmodule.h" <<'C'
FT_USE_MODULE(FT_Module_Class, autofit_module_class)
FT_USE_MODULE(FT_Driver_ClassRec, tt_driver_class)
FT_USE_MODULE(FT_Driver_ClassRec, cff_driver_class)
FT_USE_MODULE(FT_Module_Class, psaux_module_class)
FT_USE_MODULE(FT_Module_Class, psnames_module_class)
FT_USE_MODULE(FT_Module_Class, pshinter_module_class)
FT_USE_MODULE(FT_Module_Class, sfnt_module_class)
FT_USE_MODULE(FT_Renderer_Class, ft_smooth_renderer_class)
FT_USE_MODULE(FT_Renderer_Class, ft_raster1_renderer_class)
C
many freetype -std=c11 -DFT2_BUILD_LIBRARY '-DFT_CONFIG_OPTIONS_H=<disc-ftoption.h>' '-DFT_CONFIG_MODULES_H=<disc-ftmodule.h>' -I"$b/freetype" -I"$ft/include" -- \
  "$ft"/src/{base/ftbase,base/ftinit,base/ftsystem,base/ftdebug,base/ftglyph,base/ftbitmap,base/ftsynth,base/ftmm,autofit/autofit,truetype/truetype,cff/cff,sfnt/sfnt,psnames/psnames,pshinter/pshinter,psaux/psaux,raster/raster,smooth/smooth}.c
fto=("${objs[@]}")

s="$dl/libbluray/libbluray-1.5.0"; mkdir -p "$b/bluray"
{ echo '#define VERSION "1.5.0"'; echo '#define JDK_HOME ""'; echo "#define JAVA_ARCH \"$([ $A = arm64 ] && echo arm || echo amd64)\""; for h in DIRENT_H DLFCN_H STRINGS_H SYS_TIME_H PTHREAD_H DLADDR FT2 LIBUDFREAD; do echo "#define HAVE_$h 1"; done; } > "$b/bluray/config.h"
version BLURAY_VERSION 1 5 0 "$s/src/libbluray/bluray-version.h.in" "$out/include/libbluray/bluray-version.h"
cp "$s"/src/libbluray/{bluray,keys,player_settings}.h "$s"/src/libbluray/decoders/overlay.h "$s"/src/file/filesystem.h "$s"/src/util/log_control.h "$out/include/libbluray/"
l="$s/src/libbluray"
patch -s -o "$b/bluray/bluray.c" "$l/bluray.c" "$here/libbluray-menus.patch"        # Menüs auch im zweiten Clip und in selbst gewählten Titeln
patch -s -o "$b/bluray/java_awt_BDFontMetrics.c" "$l/bdj/native/java_awt_BDFontMetrics.c" "$here/libbluray-fonts.patch"         # Schriften des Systems für Java-Menüs
many bluray -std=c99 -D_DARWIN_C_SOURCE -DBLURAY_API_EXPORT -DCLOKEOS_FONTS '-DFT_CONFIG_OPTIONS_H=<disc-ftoption.h>' -I"$b/bluray" -I"$b/freetype" -I"$out/include/libbluray" -I"$s/src" -I"$l" -I"$l/disc" -I"$l/bdj/native" -I"$s/jni" -I"$s/jni/darwin" -I"$out/include" -I"$ft/include" -- \
  "$b/bluray/bluray.c" "$l"/{register,bdj/bdj,bdj/bdjo_parse}.c "$b/bluray/java_awt_BDFontMetrics.c" "$l"/bdj/native/{bdjo,java_awt_BDGraphics,org_videolan_Libbluray,org_videolan_Logger,register_native,util}.c "$l"/bdnav/*.c "$l"/decoders/*.c "$l"/disc/*.c "$l"/hdmv/*.c "$s"/src/util/*.c \
  "$s"/src/file/{file,filesystem,dir_posix,dirs_darwin,dl_posix,file_posix,mount_darwin}.c "$here/disc/search.c"
lib libbluray.4 4 "${objs[@]}" "${fto[@]}" "$out/lib/libudfread.3.dylib" -Wl,-unexported_symbol,_FT_* -framework CoreFoundation -framework DiskArbitration
mkdir -p "$out/doc"; for n in dvdread:7.1.1 dvdnav:7.0.0 udfread:1.2.0 bluray:1.5.0; do cp "$dl/lib${n%:*}/lib${n/:/-}/COPYING" "$out/doc/COPYING.lib${n%:*}"; done
cat > "$out/doc/README" <<'DOC'
The Player reads discs with VideoLAN's libraries (https://www.videolan.org). They are separate files in /Library/ClokeOS/Media,
where you may replace them with your own builds: libdvdread 7.1.1 and libdvdnav 7.0.0 (GNU General Public License 2 or later),
libudfread 1.2.0 and libbluray 1.5.0 (GNU Lesser General Public License 2.1 or later). See the COPYING files.
None of them removes copy protection. If you have installed libdvdcss, libaacs or libbdplus yourself, they are found and used.
Source: libdvdread-7.1.1.tar.xz, libdvdnav-7.0.0.tar.xz, libudfread-1.2.0.tar.xz and libbluray-1.5.0.tar.xz next to the ClokeOS
download, or from the project. Build scripts: clokeos-darwin/pd26/media/discs.sh and java.sh in the ClokeOS repository. The changes are
in the same folder: libbluray-menus.patch (menus that start in a later clip, and pop-up menus in titles chosen in the Player),
libbluray-fonts.patch (system fonts for menus that are Java programs), in java.sh no network access for such programs, and
disc/ahead.c instead of libudfread's default_blockinput.c (reads ahead on drives).
DOC
echo "$mark" > "$out/mark"
echo "Discs $A: $(ls "$out/lib" | tr '\n' ' ')"
