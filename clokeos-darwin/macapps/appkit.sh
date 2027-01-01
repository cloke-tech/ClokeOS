#!/bin/bash
# AppKit-Probe (Phase 3): baut Darlings Grafik-Frameworks aus darling-cocotron als Mac-Frameworks
# für ClokeOS, auf den CoreFoundation und Foundation aus foundation.sh.
#
#   macapps/appkit.sh        bauen nach ~/ClokeOS-work/out/macapps/root/
#   CLOKEOS_ARCH=arm64 macapps/appkit.sh      arm64, nach ~/ClokeOS-work/out/macapps-arm64/root/
#
# Gleiches Vorgehen wie foundation.sh: Apples clang und SDK-Header, gelinkt gegen die echten
# Bibliotheken aus PureDarwins Image (libSystem, libobjc, libX11, Xext, Xrandr, Xcursor,
# fontconfig, FreeType, libpng und libjpeg statisch), mit Apples Install-Namen, Versionen und
# Re-Exporten. Es entstehen unter /Library/ClokeOS/MacFrameworks:
#
#   Onyx2D            Software-Renderer (Darlings Fassung, privat)
#   CoreGraphics      + Resources/Backends/X11.backend (CGS über X11)
#   CoreText, CoreImage, QuartzCore (re-exportiert CoreImage), CoreData
#   ImageIO           CGImageSource/CGImageDestination über Onyx2D (appkit/imageio.m)
#   ApplicationServices  re-exportiert CoreGraphics, CoreText, ImageIO
#   AppKit            Versions/C, compat 45, re-exportiert Foundation und ApplicationServices,
#                     + Resources/Backends/X11.backend (X11Display, X11Window …)
#   Cocoa             re-exportiert AppKit und CoreData
#   AppKit …/Backends/WS.backend   PureDarwin 26.5: Fenster über PDs libWindowServer (Wayland) statt X11 (appkit/ws/)
#
# Beide Backends liegen im selben AppKit: Darlings NSDisplay lädt alle und nimmt das erste, das sich verbindet. Unter
# CloakServer (PD 20.5) fehlt libWindowServer, das WS-Backend lädt nicht; unter PD 26.5 fehlt Xlib, das X11-Backend lädt
# nicht. Für das WS-Backend und HarfBuzz (Hindi, Thai, Emoji) braucht der Bau ein PD-26.5-Image (CLOKEOS_PD26_BASE, sonst das neueste unter
# ~/ClokeOS-work/download/pd-26.5/); ohne eines bleibt beides weg.
#
# PureDarwins eigenes Onyx2D und CoreGraphics bleiben im System. Programme bekommen diese
# Fassungen nur über DYLD_FRAMEWORK_PATH=/Library/ClokeOS/MacFrameworks.
#
# AppKit zeichnet ohne OpenGL: X11Window kopiert das Onyx2D-Bild per XShmPutImage oder XPutImage
# ins Fenster (appkit/x11present.m, eingebunden über patches/darling-cocotron/…/X11Window.*.sed).
# Das Hauptmenü steht in CloakServers Menüleiste statt im Fenster (appkit/clokemenu.m).
# libxkbfile fehlt in PureDarwin; die eine Funktion daraus steht in appkit/xkbrules.c. Gegen
# OpenGL und IOKit wird nicht gelinkt (Mesa mit LLVM beim Start, zweite CoreFoundation); die
# wenigen Aufrufe bekommen Platzhalter ohne Export (appkit/sysstubs.c).
#
# arm64: Im arm64-Image gibt es Xlib und die X-Erweiterungen nur als statische Archive. Die beiden
# X11.backend-Bundles bekommen deshalb je eine eigene statische Xlib (wie CloakServer); jedes
# öffnet ohnehin seine eigene X-Verbindung.
#
# Quelle (Download nach Rückfrage am 20.10.2026, git clone --depth 1, Commit d89d7aa):
#   ~/ClokeOS-work/download/darling/darling-cocotron   github.com/darlinghq/darling-cocotron
set -euo pipefail
source "$(dirname "$0")/../config.sh"
CLOKEOS_FLAVOR=desktop
source "$(dirname "$0")/../config.sh"
need "$DEBUGFS" clang xcrun

M="$HERE/macapps"
COC="$WORK/download/darling/darling-cocotron"
CF="$WORK/download/darling/darling-corefoundation"
FND="$WORK/download/darling/darling-foundation"
[ -d "$COC" ] || { echo "Fehlt: $COC (git clone --depth 1 https://github.com/darlinghq/darling-cocotron)" >&2; exit 1; }
SDK="$(xcrun --show-sdk-path)"
# Ausgabe, Sysroot und Schalter je Architektur wie in foundation.sh
TARGET="$CLOKE_ARCH-apple-macos11.0"
out="$WORK/out/macapps"
ARCHCC=() ARCHLD=()
if [ "$CLOKE_ARCH" = arm64 ]; then
  out="$WORK/out/macapps-arm64"
  ARCHCC=(-fno-stack-check) ARCHLD=(-Wl,-no_fixup_chains)
fi
obj="$out/obj/appkit"
root="$out/root"
fwdir="/Library/ClokeOS/MacFrameworks"
fw="$root$fwdir"
sysroot="$WORK/sysroot/$CLOKE_ARCH-${PD_SHA256:0:12}"
pd="$out/pdlibs"
JOBS="$(sysctl -n hw.ncpu)"
for f in CoreFoundation.framework/Versions/A/CoreFoundation Foundation.framework/Versions/C/Foundation; do
  [ -f "$fw/$f" ] || { echo "Fehlt: $fw/$f (zuerst macapps/foundation.sh)" >&2; exit 1; }
done
[ -f "$sysroot/include/X11/Xlib.h" ] || { echo "Fehlt: $sysroot (zuerst cloakserver/build.sh)" >&2; exit 1; }

# --- Bibliotheken aus dem Image ----------------------------------------------------------------
# Das Image wird nur gelesen, wenn noch eine Bibliothek fehlt (der Ordner pdlibs bleibt zwischen Bauten stehen)
fs=""
pd_fs() { [ -n "$fs" ] && return; read -r root_start _ < <(gpt_part "$PD_IMG" "$GUID_LINUX_FS"); fs="$PD_IMG?offset=$((root_start * 512))"; }
mkdir -p "$pd/usr/lib/system" "$pd/lib" "$obj"
xlibs=(/lib/libX11.6.dylib /lib/libXext.6.dylib /lib/libXrandr.2.dylib /lib/libXcursor.1.dylib)
[ "$CLOKE_ARCH" = arm64 ] && xlibs=(/lib/libXcursor.a /lib/libXrandr.a /lib/libXrender.a /lib/libXfixes.a /lib/libXext.a
                                    /lib/libX11.a /lib/libxcb.a /lib/libXau.a /lib/libXdmcp.a)
for p in /usr/lib/libSystem.B.dylib /usr/lib/system/libdyld.dylib /usr/lib/libobjc.A.dylib /usr/lib/libz.1.dylib \
         "${xlibs[@]}" \
         /lib/libfontconfig.1.dylib /lib/libfreetype.6.20.6.dylib /lib/libpng16.a /lib/libjpeg.a; do  # libfreetype.6.dylib ist ein Symlink
  [ -s "$pd$p" ] || { pd_fs; "$DEBUGFS" -R "dump $p $pd$p" "$fs" >/dev/null 2>&1 || true; }
  [ -s "$pd$p" ] || { echo "Nicht aus dem Image geholt: $p" >&2; exit 1; }
done
# HarfBuzz (Hindi, Thai, Emoji: appkit/clusterglyphs.c) gibt es erst ab PD 26.5, es kommt aus demselben Image wie libWindowServer unten
if [ ! -s "$pd/lib/libharfbuzz.a" ]; then
  hb="${CLOKEOS_PD26_BASE:-$(ls -t "$WORK"/download/pd-26.5/puredarwin-*-"$CLOKE_ARCH".img 2>/dev/null | head -1 || true)}"
  if [ -f "$hb" ]; then
    read -r hb_start _ < <(gpt_part "$hb" "$GUID_LINUX_FS")
    "$DEBUGFS" -R "dump /lib/libharfbuzz.a $pd/lib/libharfbuzz.a" "$hb?offset=$((hb_start * 512))" >/dev/null 2>&1 || true
    [ -s "$pd/lib/libharfbuzz.a" ] || { echo "Nicht aus $hb geholt: /lib/libharfbuzz.a" >&2; exit 1; }
  else echo "Kein PD-26.5-Image (CLOKEOS_PD26_BASE): Hindi, Thai und Emoji ohne Formung"; fi
fi
if [ -s "$pd/lib/libharfbuzz.a" ]; then hblib=("$pd/lib/libharfbuzz.a") hbflag=-DCLK_HARFBUZZ=1; else hblib=() hbflag=-DCLK_HARFBUZZ=0; fi
sys=("$pd/usr/lib/libSystem.B.dylib" "$pd/usr/lib/system/libdyld.dylib" "$pd/usr/lib/libobjc.A.dylib")
cf="$fw/CoreFoundation.framework/Versions/A/CoreFoundation"
fnd="$fw/Foundation.framework/Versions/C/Foundation"
x11=()
for p in "${xlibs[@]}"; do x11+=("$pd$p"); done
x11+=("$pd/lib/libfontconfig.1.dylib")

# --- Quellen: APFS-Klon von darling-cocotron mit den Korrekturen aus patches/ -------------------
# Ein Klon statt einzelner Kopien, weil auch Header korrigiert werden (X11Window.h), die andere
# Dateien mit "…" relativ zu sich selbst einbinden. Die heruntergeladenen Quellen bleiben
# unverändert. Korrigierte Dateien werden nur neu geschrieben, wenn sich der Inhalt ändert.
# Korrekturen aus patches/darling-cocotron/ und patches/arm64/darling-cocotron/ (gibt es für eine
# Datei beide, gelten beide).
src="$obj/src"
# $COC kann ein Symlink sein (eigene WORK-Ordner verweisen auf die gemeinsamen Quellen): -H kopiert den Inhalt, sonst
# würden die Korrekturen in die gemeinsamen Quellen geschrieben
[ -L "$src" ] && rm "$src"
[ -d "$src" ] || cp -cRH "$COC" "$src"
touch "$obj/patched.list"
P1="$M/patches/darling-cocotron" P2="$M/patches/arm64/darling-cocotron"
# Ändert eine Korrektur einen Header, werden alle Objekte neu übersetzt (compile_all vergleicht sonst nur mit der eigenen Quelle)
HSTAMP="$obj/patched-headers.stamp"; [ -f "$HSTAMP" ] || touch "$HSTAMP"; export HSTAMP
while read -r f; do   # Korrekturen, die es nicht mehr gibt, zurücknehmen
  # zurückgenommen: neu datieren, sonst bleibt das alte (korrigierte) Objekt stehen
  if [ ! -f "$P1/$f.sed" ] && [ ! -f "$P2/$f.sed" ] && ! cmp -s "$COC/$f" "$src/$f"; then
    cp "$COC/$f" "$src/$f"; case "$f" in *.h) touch "$HSTAMP" ;; esac
  fi
done < "$obj/patched.list"
for d in "$P1" "$P2"; do
  [ -d "$d" ] && (cd "$d" && find . -name '*.sed' | sed -e 's|^\./||' -e 's|\.sed$||')
done | { cat; (cd "$COC" && ls CoreGraphics/CG*.m); } | sort -u > "$obj/patched.list"   # CoreGraphics geht ganz durch cgnull.py (NULL-Abfragen)
while read -r f; do
  p=(-e '') flt=(cat)
  case "$f" in CoreGraphics/CG*.m) flt=(python3 -I "$M/cgnull.py") ;; esac
  [ -f "$P1/$f.sed" ] && p+=(-f "$P1/$f.sed")
  [ -f "$P2/$f.sed" ] && p+=(-f "$P2/$f.sed")
  sed -E "${p[@]}" "$COC/$f" | "${flt[@]}" > "$src/$f.neu"
  if cmp -s "$src/$f.neu" "$src/$f"; then rm "$src/$f.neu"; else mv "$src/$f.neu" "$src/$f"; case "$f" in *.h) touch "$HSTAMP" ;; esac; fi
done < "$obj/patched.list"
# Unicode-Tabellen für NSBidiHelper.m
python3 -I -B "$M/bididata.py" "$COC/AppKit/UNIDATA" > "$obj/bididata.neu"
cmp -s "$obj/bididata.neu" "$src/AppKit/NSTextView.subproj/bididata.h" || cp "$obj/bididata.neu" "$src/AppKit/NSTextView.subproj/bididata.h"

# --- Übersetzen ---------------------------------------------------------------------------------
# Darlings Framework-Header (-I) gehen Apples SDK-Frameworks vor. appkit/include ersetzt Darlings
# private Header (OpenGL/CGLInternal.h, X11/extensions/XKBrules.h), nimmt aus Apples CFCGTypes.h
# und ApplicationServices.h heraus, was mit Darling oder X11 kollidiert, und ergänzt OpenGL.h,
# ImageIO.h und Onyx2Ds Schalter für libtiff.
# -ffile-prefix-map: keine Pfade dieses Macs (__FILE__ in Assertions) in den Frameworks
CC=(clang -target "$TARGET" -isysroot "$SDK" -O2 -g0 -w -ffile-prefix-map="$WORK/"= -ffile-prefix-map="$HERE/"= -fblocks -fexceptions -fobjc-exceptions
    -fconstant-cfstrings -Xclang -fno-constant-nsarray-literals -Xclang -fno-constant-nsdictionary-literals
    -Xclang -fno-constant-nsnumber-literals
    -include math.h -include stdlib.h -include CoreFoundation/CoreFoundation.h -include Foundation/Foundation.h
    -I"$M/appkit/include"
    -I"$src/Onyx2D/include" -I"$src/CoreGraphics/include" -I"$src/CoreText/include" -I"$src/QuartzCore/include"
    -I"$src/AppKit/include" -I"$src/AppKit/private-include" -I"$src/Cocoa/include" -I"$src/CoreData/include"
    -I"$M/include" -I"$FND/include" -I"$CF/include" -I"$src"
    -iframework "$SDK/System/Library/Frameworks/CoreServices.framework/Frameworks"
    -iframework "$SDK/System/Library/Frameworks/ApplicationServices.framework/Frameworks"
    -iframework "$SDK/System/Library/Frameworks/Carbon.framework/Frameworks"
    -idirafter "$sysroot/include/freetype2" -idirafter "$sysroot/include" -idirafter "$sysroot/include/libpng16"
    -DDARLING=1 -DOBJC_OLD_DISPATCH_PROTOTYPES=1 -D__CONSTANT_CFSTRINGS__=1 ${ARCHCC[@]+"${ARCHCC[@]}"})
# Ohne -dead_strip_dylibs: ld-1230 wirft damit Re-Exporte weg, deren Symbole das Framework selbst
# nicht benutzt (Cocoa verlöre AppKit und CoreData).
LD=(clang -target "$TARGET" -dynamiclib -nostdlib -Wl,-platform_version,macos,11.0,11.5
    -Wl,-syslibroot,"$pd" -Wl,-unexported_symbols_list,"$M/appkit/sysstubs.unexp" ${ARCHLD[@]+"${ARCHLD[@]}"})

# Hilfsfunktionen des Compilers, die -nostdlib weglässt (x86_64: __fp16 in swmetal.m); statisch, nur was gebraucht wird
CLANGRT="$(clang -print-resource-dir)/lib/darwin/libclang_rt.osx.a"

# compile_all <objdir> <quellordner> <liste> <flags…>: wie in foundation.sh. Übersetzt die Liste
# parallel (.c als Objective-C, wie Darling), neu nur, was fehlt, sich geändert hat oder andere
# Flags bekommt. Bricht beim ersten Fehler ab und zeigt dessen Meldungen.
compile_all() {
  local objdir="$1" base="$2" list="$3"; shift 3
  mkdir -p "$objdir"
  local flags; flags="$(printf '%q ' "${CC[@]}" "$@")"
  [ -f "$objdir/.flags" ] && [ "$(cat "$objdir/.flags")" = "$flags" ] || printf '%s' "$flags" > "$objdir/.flags"
  OBJDIR="$objdir" BASE="$base" M="$M" xargs -P "$JOBS" -n 1 bash -c '
    s="$0"; src="$s"; case "$s" in /*) ;; *) src="$BASE/$s" ;; esac
    o="$OBJDIR/$(basename "$s").o"
    [ -f "$o" ] && [ "$o" -nt "$src" ] && [ "$o" -nt "$OBJDIR/.flags" ] && [ "$o" -nt "$HSTAMP" ] && [ -z "$(find "$M/appkit/include" -newer "$o" -print -quit)" ] && exit 0
    eval "flags=($(cat "$OBJDIR/.flags"))"
    case "$s" in *.c) flags+=(-x objective-c) ;; esac
    "${flags[@]}" -c "$src" -o "$o" 2> "$o.log" || { echo "FEHLER: $s" >&2; grep -m 8 -E "error" "$o.log" >&2; exit 255; }
  ' < "$list"
  # Objekte von Quellen, die nicht (mehr) in der Liste stehen, wegräumen: gelinkt wird alles in objdir, und ein
  # übrig gebliebenes Objekt einer früheren Fassung (z. B. carreader.c.o mit offenem inflate) bricht das Linken
  local keep f
  keep="$(sed -E 's#.*/##; s#$#.o#' "$list")"
  for f in "$objdir"/*.o; do
    [ -e "$f" ] || continue
    # ohne Groß-/Kleinschreibung wie APFS: appkit/cggradient.m schreibt in ein altes CGGradient.m.o (Darlings Fassung)
    grep -qixF "$(basename "$f")" <<< "$keep" || rm -f "$f" "$f.log"
  done
}

# sources <Framework> <CMake-Liste> [ausgelassen…]: Quelldateien aus Darlings CMakeLists.txt
sources() {
  local name="$1" var="$2"; shift 2
  sed -n "/^set($var/,/^)/p" "$src/$name/CMakeLists.txt" | grep -vE '^[[:space:]]*#' |
    grep -oE '^[[:space:]]+[A-Za-z0-9_+/.-]+\.(c|m|mm)' | sed -E 's/^[[:space:]]+//' |
    { if [ $# -gt 0 ]; then grep -vxF -f <(printf '%s\n' "$@"); else cat; fi; } | sort -u
}

# plist <Name> <Bundle-ID> <Version> <Typ> <Datei> [Hauptklasse]
plist() {
  cat > "$5" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>English</string>
	<key>CFBundleExecutable</key><string>$1</string>
	<key>CFBundleIdentifier</key><string>$2</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>$1</string>
	<key>CFBundlePackageType</key><string>$4</string>
	<key>CFBundleShortVersionString</key><string>$3</string>
	<key>CFBundleVersion</key><string>$3</string>${6:+
	<key>NSPrincipalClass</key><string>$6</string>
	<key>NSPriority</key><integer>200</integer>}
</dict>
</plist>
EOF
}

# framework <Name> <Version> <compat> <current> <objdir> <ld-Argumente…>: linkt und legt das
# Framework-Bundle wie bei Apple an (Versions/<V>/<Name>, Resources, Symlinks).
framework() {
  local name="$1" ver="$2" compat="$3" cur="$4" o="$5"; shift 5
  local d="$fw/$name.framework" inst="/System/Library/Frameworks/$name.framework/Versions/$ver/$name"
  [ "$name" = Onyx2D ] && inst="/System/Library/PrivateFrameworks/$name.framework/Versions/$ver/$name"
  echo "Linke $name"
  rm -f "$obj/$name"
  "${LD[@]}" -o "$obj/$name" "$o"/*.o -install_name "$inst" -compatibility_version "$compat" -current_version "$cur" \
    "$@" "$CLANGRT" 2>&1 | grep -v '^ld: warning' || true
  [ -f "$obj/$name" ] || exit 1
  rm -rf "$d"
  mkdir -p "$d/Versions/$ver/Resources"
  cp "$obj/$name" "$d/Versions/$ver/$name"
  plist "$name" "com.apple.$name" "$cur" FMWK "$d/Versions/$ver/Resources/Info.plist"
  ln -s "$ver" "$d/Versions/Current"
  ln -s "Versions/Current/$name" "$d/$name"
  ln -s "Versions/Current/Resources" "$d/Resources"
}

# backend <Framework> <Version> <objdir> <ld-Argumente…>: Resources/Backends/X11.backend, das
# Darlings NSDisplay (AppKit) und CGS (CoreGraphics) beim Start mit NSBundle laden.
# Mit BK=WS (Umgebung) entsteht stattdessen WS.backend mit der Hauptklasse WSDisplay.
backend() {
  local name="$1" ver="$2" o="$3"; shift 3
  local bk="${BK:-X11}"
  local d="$fw/$name.framework/Versions/$ver/Resources/Backends/$bk.backend/Contents"
  local principal=X11Display; [ "$name" = CoreGraphics ] && principal=CGSConnectionX11
  [ "$bk" = WS ] && principal=WSDisplay
  local bid="org.darlinghq.backends.X11"; [ "$bk" = WS ] && bid="org.clokeos.backends.WS"
  echo "Linke $name $bk.backend"
  rm -f "$obj/$bk-$name"
  "${LD[@]}" -o "$obj/$bk-$name" "$o"/*.o \
    -install_name "/System/Library/Frameworks/$name.framework/Versions/$ver/Resources/Backends/$bk.backend/Contents/MacOS/$bk" \
    "$@" 2>&1 | grep -v '^ld: warning' || true
  [ -f "$obj/$bk-$name" ] || exit 1
  mkdir -p "$d/MacOS"
  cp "$obj/$bk-$name" "$d/MacOS/$bk"
  plist "$bk" "$bid" 1.0 BNDL "$d/Info.plist" "$principal"
}

fwlib() { echo "$obj/$1"; }   # frisch gelinktes Framework zum Linken der nächsten

# --- Onyx2D ------------------------------------------------------------------------------------
# Ohne GIF (giflib fehlt in PureDarwin), TIFF mit Cocotrons eigenem Decoder statt libtiff.
echo "Baue Onyx2D"
sources Onyx2D Onyx2D_sources O2ImageSource_GIF.m > "$obj/o2.list"
printf '%s\n' "$M/appkit/shadows.m" "$M/appkit/blending.m" "$M/appkit/tiffpixels.m" "$M/appkit/imageformats.m" "$M/appkit/imagescale.m" "$M/appkit/sysfontmetrics.m" "$M/appkit/clusterglyphs.c" >> "$obj/o2.list"
compile_all "$obj/o2" "$src/Onyx2D" "$obj/o2.list" -I"$src/Onyx2D" -I"$src/CoreText" $hbflag
framework Onyx2D A 1 1 "$obj/o2" "$cf" "$fnd" "${sys[@]}" "$pd/usr/lib/libz.1.dylib" "$pd/lib/libpng16.a" "$pd/lib/libjpeg.a" ${hblib[@]+"${hblib[@]}"} \
  "$pd/lib/libfreetype.6.20.6.dylib" "$pd/lib/libfontconfig.1.dylib"

# --- CoreGraphics ------------------------------------------------------------------------------
echo "Baue CoreGraphics"
# CGGradient.m ist ein Platzhalter (NULL); appkit/cggradient.m setzt CGGradient und die Verlaufs-/Kachelfunktionen um. CGGeometry.m ersetzt cggeometry.m
sources CoreGraphics CoreGraphics_sources | grep -vE '(^|/)CG(Gradient|Geometry)\.m$' > "$obj/cg.list"
printf "%s\n" "$M/appkit/sysstubs.c" "$M/appkit/cgsprivate.c" "$M/appkit/cggradient.m" "$M/appkit/cgdirect_pd.c" "$M/appkit/typeids.m" "$M/appkit/cgmore.m" "$M/appkit/cggeometry.m" >> "$obj/cg.list"
compile_all "$obj/cg" "$src/CoreGraphics" "$obj/cg.list" -I"$src/CoreGraphics" -I"$src/CoreText"
framework CoreGraphics A 64 1070.22 "$obj/cg" "$(fwlib Onyx2D)" "$cf" "$fnd" "${sys[@]}"

# --- CoreText ----------------------------------------------------------------------------------
echo "Baue CoreText"
# CTLine.m/CTRun.m/CTFrame.m/CTFrameSetter.m/CTParagraphStyle.m/stubs.c sind nur Platzhalter (NULL-Ergebnisse); appkit/ctline.m und ctstyles.m setzen sie um
sources CoreText CoreText_sources | grep -vE '(^|/)(CT(Line|Run|Frame|FrameSetter|ParagraphStyle)\.m|stubs\.c)$' > "$obj/ct.list"
printf "%s\n" "$M/appkit/ctline.m" "$M/appkit/ctstyles.m" "$M/appkit/typeids_ct.m" >> "$obj/ct.list"
compile_all "$obj/ct" "$src/CoreText" "$obj/ct.list" -I"$src/CoreText"
framework CoreText A 1 1 "$obj/ct" "$(fwlib CoreGraphics)" "$(fwlib Onyx2D)" "$cf" "$fnd" "${sys[@]}" \
  "$pd/lib/libfreetype.6.20.6.dylib"

# --- ImageIO (über Onyx2D) und ApplicationServices (nur Re-Exporte) ---------------------------
echo "Baue ImageIO"
echo "$M/appkit/imageio.m" > "$obj/iio.list"
compile_all "$obj/iio" / "$obj/iio.list"
framework ImageIO A 1 1 "$obj/iio" "$(fwlib Onyx2D)" "$(fwlib CoreGraphics)" "$cf" "$fnd" "${sys[@]}"
echo "Baue ApplicationServices"
mkdir -p "$obj/as"
printf 'static const char cloke_as[] __attribute__((used)) = "ClokeOS ApplicationServices";\n' > "$obj/as/as.c"
clang -target "$TARGET" -isysroot "$SDK" -c "$obj/as/as.c" -o "$obj/as/as.o"
framework ApplicationServices A 1 66 "$obj/as" -Wl,-reexport_library,"$(fwlib CoreGraphics)" \
  -Wl,-reexport_library,"$(fwlib CoreText)" -Wl,-reexport_library,"$(fwlib ImageIO)" "${sys[@]}"

# --- CoreImage (die CI-Dateien aus Darlings QuartzCore-Ordner) und QuartzCore -----------------
# Wie bei Apple liegen CIContext, CIImage usw. in CoreImage, und QuartzCore re-exportiert es.
echo "Baue CoreImage"
(cd "$src/QuartzCore" && ls CI*.m) > "$obj/ci.list"
compile_all "$obj/ci" "$src/QuartzCore" "$obj/ci.list" -I"$src/QuartzCore" -I"$src/QuartzCore/private-include"
framework CoreImage A 1 1 "$obj/ci" "$(fwlib CoreGraphics)" "$cf" "$fnd" "${sys[@]}"
# QuartzCore ohne CAMetalLayer/CAMetalDrawable (kein Metal). Apple re-exportiert auch libobjc.
echo "Baue QuartzCore"
sources QuartzCore QuartzCore_sources CAMetalLayer.mm CAMetalDrawable.mm > "$obj/qc.list"
printf '%s\n' "$M/appkit/sysstubs.c" "$M/appkit/transform3d.m" >> "$obj/qc.list"
compile_all "$obj/qc" "$src/QuartzCore" "$obj/qc.list" -I"$src/QuartzCore" -I"$src/QuartzCore/private-include"
# libobjc darf dafür nicht zusätzlich als normale Abhängigkeit dastehen (${sys[@]}).
framework QuartzCore A 1.2 1.11 "$obj/qc" "$(fwlib CoreGraphics)" "$(fwlib Onyx2D)" "$cf" "$fnd" \
  -Wl,-reexport_library,"$(fwlib CoreImage)" -Wl,-reexport_library,"$pd/usr/lib/libobjc.A.dylib" \
  "$pd/usr/lib/libSystem.B.dylib" "$pd/usr/lib/system/libdyld.dylib"

# --- CoreData ----------------------------------------------------------------------------------
# Eigene Fassung (coredata/) statt der von Cocotron: liest und schreibt die Ablageformate des Mac. SQLite kommt aus libs.sh.
echo "Baue CoreData"
[ -f "$out/root/usr/lib/libsqlite3.dylib" ] && [ -f "$out/libs-include/sqlite3.h" ] || CLOKEOS_WORK="$WORK" bash "$M/libs.sh" >/dev/null
printf '%s\n' "$M"/coredata/*.m > "$obj/cd.list"
[ -z "$(find "$M/coredata/CD.h" -newer "$obj/cd/.flags" 2>/dev/null)" ] || rm -f "$obj/cd"/*.o
compile_all "$obj/cd" "$M/coredata" "$obj/cd.list" -idirafter "$out/libs-include"
# die beiden Aufrufe fehlen der libSystem aus PureDarwin 20.5, gegen die x86_64 linkt; auf PD 26.5 bringt libdispatch sie mit
framework CoreData A 1 1 "$obj/cd" "$cf" "$fnd" "$out/root/usr/lib/libsqlite3.dylib" "${sys[@]}" \
  -Wl,-U,_dispatch_get_specific -Wl,-U,_dispatch_queue_set_specific -Wl,-not_for_dyld_shared_cache

# --- AppKit ------------------------------------------------------------------------------------
echo "Baue AppKit"
ak=(-I"$src/AppKit")
for d in nib.subproj NSColorPicker.subproj NSMenu.subproj NSTextView.subproj NSEvent.subproj NSColor.subproj \
         RTF.subproj NSToolbar.subproj NSDrawer.subproj X11.backend; do ak+=(-I"$src/AppKit/$d"); done
# NSGridView.m und NSLayoutGuide.m sind Platzhalter; appkit/gridview.m und appkit/autolayout.m (Auto Layout mit dem Löser
# appkit/alsolver.c) setzen sie um. NSTableCellView.m/NSTableRowView.m ebenso; appkit/tableviews.m (ansichtsbasierte Tabellen),
# NSStoryboard.m, NSSplitView{Controller,Item}.m (appkit/storyboard.m), NSStackView.m (appkit/stackview.m) und NSCollectionView*.m (appkit/collectionview.m)
sources AppKit AppKit_sources NSGridView.m NSLayoutGuide.m NSTableCellView.m NSTableRowView.m NSRunningApplication.m \
  NSStackView.m NSStoryboard.m NSSplitViewController.m NSSplitViewItem.m NSCollectionView/NSCollectionView.m NSCollectionView/NSCollectionViewItem.m \
  NSPopover.m NSGestureRecognizer.m NSClickGestureRecognizer.m NSPanGestureRecognizer.m NSPressGestureRecognizer.m NSSwitch.m NSPasteboardItem.m NSDraggingItem.m \
  NSAnimation/NSAnimation.m NSAnimation/NSViewAnimation.m NSAnimation/NSAnimationContext.m NSCollectionViewLayout.m NSCollectionViewFlowLayout.m NSCollectionViewLayoutAttributes.m NSCollectionViewLayoutInvalidationContext.m > "$obj/ak.list"
printf '%s\n' "$M/appkit/sysstubs.c" "$M/appkit/nibarchive.m" "$M/appkit/modern.m" "$M/appkit/autolayout.m" "$M/appkit/alsolver.c" "$M/appkit/animation.m" "$M/appkit/tracking.m" "$M/appkit/viewalpha.m" "$M/appkit/tablehead.m" "$M/appkit/sysimages.m" \
  "$M/appkit/symbols.m" "$M/appkit/symshapes.m" "$M/appkit/softlayers.m" "$M/appkit/swmetal.m" "$M/appkit/fontnames.m" "$M/appkit/clusters.m" "$M/appkit/alert.m" "$M/appkit/documents.m" "$M/appkit/toolbar.m" "$M/appkit/gaps.m" "$M/appkit/gaps2.m" "$M/appkit/caanim.m" "$M/appkit/gridview.m" "$M/appkit/viewcache.m" "$M/appkit/docicon.m" "$M/appkit/appearance.m" "$M/appkit/tableviews.m" "$M/appkit/storyboard.m" "$M/appkit/stackview.m" "$M/appkit/filetypes.m" "$M/appkit/collectionview.m" "$M/appkit/sheets.m" "$M/appkit/gestures.m" "$M/appkit/browser.m" "$M/appkit/searchfield.m" "$M/appkit/weakrefs.m" "$M/appkit/glass.m" "$M/appkit/classic.m" "$M/appkit/popup.m" "$M/appkit/menus.m" "$M/appkit/pasteitems.m" "$M/appkit/modernviews.m" \
  "$M/appkit/akcompat.m" "$M/appkit/runningapp.m" "$M/appkit/authorization.m" "$M/appkit/customview.m" "$M/appkit/carreader.c" "$M/appkit/lzfsedec.c" >> "$obj/ak.list"
compile_all "$obj/ak" "$src/AppKit" "$obj/ak.list" "${ak[@]}"
framework AppKit C 45 1499.11 "$obj/ak" -Wl,-reexport_library,"$fnd" -Wl,-reexport_library,"$(fwlib ApplicationServices)" \
  "$(fwlib Onyx2D)" "$(fwlib CoreGraphics)" "$(fwlib CoreText)" "$(fwlib ImageIO)" "$(fwlib QuartzCore)" \
  "$(fwlib CoreData)" "$(fwlib CoreImage)" "$cf" "${sys[@]}" "$pd/usr/lib/libz.1.dylib" "$pd/lib/libfreetype.6.20.6.dylib" "$pd/lib/libfontconfig.1.dylib"
# Bilder, Nibs und Tastenbelegung wie in Darlings CMakeLists.txt (Ziel Quelle)
sed -n '/^set(AppKit_resources/,/^)/p' "$src/AppKit/CMakeLists.txt" | grep -E '^[[:space:]]+[^[:space:]#]+[[:space:]]+[^[:space:]]+[[:space:]]*$' |
  while read -r dst s; do
    mkdir -p "$(dirname "$fw/AppKit.framework/Versions/C/Resources/$dst")"
    cp "$src/AppKit/$s" "$fw/AppKit.framework/Versions/C/Resources/$dst"
  done

# --- Cocoa -------------------------------------------------------------------------------------
echo "Baue Cocoa"
sources Cocoa Cocoa_sources > "$obj/cc.list"
compile_all "$obj/cc" "$src/Cocoa" "$obj/cc.list"
framework Cocoa A 1 22 "$obj/cc" -Wl,-reexport_library,"$(fwlib AppKit)" -Wl,-reexport_library,"$(fwlib CoreData)" \
  "$fnd" "${sys[@]}"

# --- X11-Backends ------------------------------------------------------------------------------
echo "Baue X11-Backends"
sed -n '/^add_backend(X11/,/INFO_PLIST/p' "$src/AppKit/CMakeLists.txt" | grep -oE 'X11\.backend/[A-Za-z0-9_]+\.m' > "$obj/akx.list"
printf '%s\n' "$M/appkit/x11present.m" "$M/appkit/clokemenu.m" "$M/appkit/nsbundle_images.m" "$M/appkit/lenient.m" "$M/appkit/layout.m" "$M/appkit/accessibility.m" "$M/appkit/scrollinsets.m" "$M/appkit/overlayscrollers.m" "$M/appkit/recttrace.m" "$M/appkit/titlebar.m" "$M/appkit/fundusbridge.m" "$M/appkit/ordering.m" "$M/appkit/xdnd.m" "$M/appkit/xkbrules.c" "$M/appkit/sysstubs.c" >> "$obj/akx.list"
compile_all "$obj/akx" "$src/AppKit" "$obj/akx.list" "${ak[@]}"
backend AppKit C "$obj/akx" "$(fwlib AppKit)" "$(fwlib Onyx2D)" "$(fwlib CoreGraphics)" "$(fwlib QuartzCore)" \
  "$fnd" "$cf" "${sys[@]}" "${x11[@]}"
sed -n '/^add_backend(X11/,/INFO_PLIST/p' "$src/CoreGraphics/X11.backend/CMakeLists.txt" | grep -oE '[A-Za-z0-9_]+\.m' |
  sed 's|^|X11.backend/|' > "$obj/cgx.list"
echo "$M/appkit/xkbrules.c" >> "$obj/cgx.list"
compile_all "$obj/cgx" "$src/CoreGraphics" "$obj/cgx.list" -I"$src/CoreGraphics" -I"$src/CoreGraphics/X11.backend"
backend CoreGraphics A "$obj/cgx" "$(fwlib CoreGraphics)" "$fnd" "$cf" "${sys[@]}" "${x11[@]}"

# --- WS-Backend (PureDarwin 26.5) ----------------------------------------------------------------
# PDs libWindowServer (Wayland-Client im Prozess, MPL-2.0 OR BSD-2-Clause) kommt als Kopie ins Backend: in der Kopie zeigt
# der Verweis auf /usr/lib/libCoreFoundation.dylib (PDs eigene CF, eine zweite im Prozess) auf Darlings CoreFoundation;
# CoreGraphics ist Darlings (die CGDirectDisplaySet…-Funktionen aus appkit/cgdirect_pd.c); seit PureDarwin 2026.12 heißt PDs eigene
# libCoreGraphicsObjC, ohne Umleitung ruft sie in Darlings Onyx2D Funktionen auf, die es dort nicht gibt (Absturz beim Start). libwayland-client/-cursor findet sie über @rpath in /usr/lib.
pd26="${CLOKEOS_PD26_BASE:-}"
[ -n "$pd26" ] || pd26="$(ls -t "$WORK"/download/pd-26.5/puredarwin-wayland-*-"$CLOKE_ARCH".img 2>/dev/null | head -1 || true)"
if [ -n "$pd26" ] && [ -f "$pd26" ]; then
  echo "Baue WS-Backend (libWindowServer aus $(basename "$pd26"))"
  read -r ws_start _ < <(gpt_part "$pd26" "$GUID_LINUX_FS")
  wsl="$obj/ws-libWindowServer.dylib"
  rm -f "$wsl"
  "$DEBUGFS" -R "dump /usr/lib/libWindowServer.dylib $wsl" "$pd26?offset=$((ws_start * 512))" >/dev/null 2>&1 || true
  [ -s "$wsl" ] || { echo "Nicht aus $pd26 geholt: /usr/lib/libWindowServer.dylib" >&2; exit 1; }
  install_name_tool -id @loader_path/libWindowServer.dylib \
    -change /usr/lib/libCoreFoundation.dylib /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation \
    -change /usr/lib/libCoreGraphicsObjC.dylib /System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics "$wsl" 2>/dev/null
  printf '%s\n' "$M/appkit/ws/WSDisplay.m" "$M/appkit/ws/WSWindow.m" "$M/appkit/ws/WSMenu.m" "$M/appkit/ws/WSPasteboard.m" "$M/appkit/titlebar.m" "$M/appkit/nsbundle_images.m" \
    "$M/appkit/lenient.m" "$M/appkit/layout.m" "$M/appkit/accessibility.m" \
    "$M/appkit/scrollinsets.m" "$M/appkit/overlayscrollers.m" "$M/appkit/recttrace.m" "$M/appkit/fundusbridge.m" "$M/appkit/sysstubs.c" > "$obj/akw.list"
  compile_all "$obj/akw" "$src/AppKit" "$obj/akw.list" "${ak[@]}" -I"$M/appkit/ws" -DCLOKE_WS=1
  BK=WS backend AppKit C "$obj/akw" "$(fwlib AppKit)" "$(fwlib Onyx2D)" "$(fwlib CoreGraphics)" "$(fwlib QuartzCore)" \
    "$fnd" "$cf" "${sys[@]}" "$pd/lib/libfontconfig.1.dylib" "$wsl" -Wl,-rpath,/usr/lib -Wl,-not_for_dyld_shared_cache
  cp "$wsl" "$fw/AppKit.framework/Versions/C/Resources/Backends/WS.backend/Contents/MacOS/libWindowServer.dylib"
else
  echo "Kein PD-26.5-Image (CLOKEOS_PD26_BASE): WS-Backend übersprungen"
fi

echo "Fertig: $fw"
for n in Onyx2D CoreGraphics CoreText ImageIO ApplicationServices CoreImage QuartzCore CoreData AppKit Cocoa; do
  printf '%9s  %s\n' "$(stat -f %z "$obj/$n")" "$n"
done
