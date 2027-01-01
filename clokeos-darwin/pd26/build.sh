#!/bin/bash
# ClokeOS auf PureDarwin 26.5 (docs/pd26.md): baut die ClokeOS-Teile auf dem Mac und spielt sie in eine Kopie des
# PureDarwin-Images (wayland, x86_64 oder arm64) ein.
#
#   pd26/build.sh <puredarwin-wayland-...-x86_64.img> <ausgabe.img>
#   pd26/build.sh <puredarwin-wayland-...-arm64.img> <ausgabe.img>    (arm64-Basis mit Argon, docs/pd26.md "arm64 base")
#
# Die Architektur kommt aus CLOKEOS_ARCH oder aus dem Namen des Basis-Images (...-arm64.img).
# CLOKEOS_KERNEL=<datei> ersetzt Kernel und Zusatztreiber durch das Paar aus pd26/kernel.sh (<datei> und <datei>.aux.kc).
#
# Programme werden mit Apples SDK gebaut: PureDarwins AppKit führt Mac-Programme unverändert aus.
# Was entsteht:
#   Thema (pd26/theme, Liquid Glass für PDs AppKit)                -> /System/Library/Themes/Default.theme
#   Programme (pd26/apps, PDs Dienstprogramme in ClokeOS-Fassung)   -> /Applications, /Applications/Utilities
#   Dock (pd26/Dock, ClokeOS-Fassung von PureDarwins Dock, ARC)   -> /System/Library/CoreServices/Dock.app
#   Symbole im Liquid-Glass-Stil für alle Programme (pd26/icons)     -> /System/Library/ClokeOS/Icons, Benutzerbilder -> /Library/User Pictures/ClokeOS
#   ClokeOS-Hintergründe (overlay-desktop/Library/ClokeOS/Wallpapers) -> /System/Library/Desktop Pictures/ClokeOS *.jpg
#   Fundus + FundusKit (macapps/fundus.sh) statt PureDarwins "Files" (Finder.app)
#   MenuBar (pd26/MenuBar, ClokeOS-Systemleiste auf PureDarwins MenuBar.app, ARC) + ClokeOS-Logo, Lupe, Kontrollzentrum
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
base="$1" out="$2"
stage="${CLOKEOS_PD26_STAGE:-$HOME/ClokeOS-work/pd26/stage}"
A="${CLOKEOS_ARCH:-}"
[ -n "$A" ] || case "$base" in *arm64*) A=arm64 ;; *) A=x86_64 ;; esac
export CLOKEOS_ARCH="$A"
# x86_64: Mindestsystem 10.15, sonst Verweise auf CF-Symbole, die PD 26.5 nicht hat; arm64 gibt es erst ab 11.0
MINV=10.15; [ "$A" = arm64 ] && MINV=11.0
# Raven (Windows-Programme) gibt es auf PD 26.5 erst für x86_64
[ "$A" = arm64 ] && CLOKEOS_NO_RAVEN=1
# eigene Ablage je Architektur, damit sich x86_64- und arm64-Bauten nicht überschreiben
[ "$A" = arm64 ] && [ -z "${CLOKEOS_PD26_STAGE:-}" ] && stage="$stage-arm64"
export CLOKEOS_PD26_STAGE="$stage"   # macsys.sh und tux.sh legen ihre Teile dort ab
mkdir -p "$stage/bin"

cc_mac() {   # <ausgabe> <quellen...>: Objective-C mit ARC für die Architektur des Images
  local o="$1"; shift
  xcrun clang -arch $A -mmacosx-version-min=$MINV -fobjc-arc -Wno-deprecated-declarations \
    -Wno-unguarded-availability-new -I"$here/include" -I"$here/glass" -include "$here/include/pdprivate.h" "$@" -framework AppKit -framework Foundation -o "$o"
}

# PDs libSystem hat ___chkstk_darwin für arm64 nicht: große Stapelrahmen (WLAN-Listen, Einstellungen) würden ins Leere springen
xcrun clang -arch $A -mmacosx-version-min=$MINV -c "$top/libcompat/chkstk.S" -o "$stage/chkstk.o"
# Knöpfe, Felder und Flächen aus Liquid Glass, Zeichen und farbige Symbole (pd26/glass) für die selbst gezeichneten Programme, ohne ARC
for g in CLGlass CLSymbols CLIcons CLAgent CLField CLAsk CLBluetooth CLRegion; do
  xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-objc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new \
    -I"$here/include" -include "$here/include/pdprivate.h" -c "$here/glass/$g.m" -o "$stage/glass-$g.o"
done
# als Archiv, nicht mit "ld -r": Apples Linker verwechselt dabei auf x86_64 Texte mit Umlauten und Sonderzeichen (alle zeigen auf den ersten)
xcrun libtool -static -o "$stage/CLGlass.a" "$stage"/glass-CL{Glass,Symbols,Icons,Agent,Field,Ask,Bluetooth,Region}.o

echo "Thema"
# Liquid Glass für alle Programme mit PDs AppKit (pd26/theme). Als Default.theme gilt es ohne Voreinstellung, auch nach einem Update.
th="$stage/Default.theme"; rm -rf "$th"; mkdir -p "$th/Glass.bundle/Contents/MacOS"
# an diesen Dateien sehen alle Programme, welche Sprachen es gibt (glass/CLRegion.m, CLLanguages); darin die Texte von /usr/bin/open
rm -rf "$th/Languages"; python3 "$here/l10n/l10n.py" flach "$th/Languages" open
cp "$here/theme/Info.plist" "$th/"; cp "$here/theme/Glass-Info.plist" "$th/Glass.bundle/Contents/Info.plist"
# das Thema wird in jedes Programm geladen, auch in die mit eigenem Baukasten: seine Klassen heißen darum anders
# authorization.m: PureDarwins AppKit kennt die Abfrage nach Administratorrechten nicht, so bekommt sie jedes Programm
own=(-DCLBackdrop=CLThemeBackdrop -DCLSubmenu=CLThemeSubmenu -DCLLookObserver=CLThemeLookObserver -DCLOKE_SDK_APPKIT)
xcrun clang -arch $A -mmacosx-version-min=$MINV -bundle -O2 -fno-objc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new "${own[@]}" \
  -I"$here/include" -I"$here/glass" -include "$here/include/pdprivate.h" "$here/theme/CLTheme.m" "$here/theme/CLSubmenu.m" "$top/macapps/appkit/authorization.m" "$here/glass/CLGlass.m" "$stage/glass-CLSymbols.o" "$stage/glass-CLIcons.o" "$stage/chkstk.o" \
  -framework AppKit -framework Foundation -o "$th/Glass.bundle/Contents/MacOS/Glass"

echo "Dock"
rm -rf "$stage/l10n/Dock"; python3 "$here/l10n/l10n.py" bau "$stage/l10n/Dock" Dock
cc_mac "$stage/bin/Dock" "$here/Dock/main.m" -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o"

echo "MenuBar"
# PureDarwins WLAN-Teile (wifiutil, PDWiFiUI.m, pdwifi.c) aus demselben Stand wie der Kernel (nix.sh), wie dort in die Leiste gebaut; ohne ARC
w="$here/MenuBar/wifi"; rm -rf "$stage/l10n/MenuBar"; python3 "$here/l10n/l10n.py" bau "$stage/l10n/MenuBar" MenuBar
xcrun clang -arch $A -mmacosx-version-min=$MINV -fno-objc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -I"$here/include" -I"$w" -I"$here/glass" -include "$here/include/pdprivate.h" -c "$w/PDWiFiUI.m" -o "$stage/PDWiFiUI.o"
xcrun clang -arch $A -mmacosx-version-min=$MINV -I"$w" -c "$w/pdwifi.c" -o "$stage/pdwifi.o"
# wifiutil verbindet auch beim Start (LaunchDaemon wifi-autojoin) und teilt sich mit der Leiste die gemerkten Netze: beide aus einer Quelle
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-stack-protector -Wl,-bind_at_load -I"$w" "$w/wifiutil.c" "$w/pdwifi.c" "$stage/chkstk.o" -o "$stage/bin/wifiutil"
# Untermenüs neben dem Menü (sonst im Thema, das es mit dem AppKit der arm64-Basis noch nicht gibt), ohne ARC
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-objc-arc -Wno-deprecated-declarations -c "$here/theme/CLSubmenu.m" -o "$stage/CLSubmenu.o"
cc_mac "$stage/bin/MenuBar" "$here"/MenuBar/*.m -Wl,-force_load,"$stage/CLGlass.a" "$stage/CLSubmenu.o" "$stage/PDWiFiUI.o" "$stage/pdwifi.o" "$stage/chkstk.o" -I"$w" -framework IOKit -framework CoreAudio
mb="$stage/menubar"; rm -rf "$mb"; mkdir -p "$mb"
r() { swift "$here/MenuBar/art/render.swift" "$here/MenuBar/art/$1.svg" "$mb/$2" "$3"; }
r logo beak.png 16; r logo beak@2x.png 32; r logo-light beak-light.png 16; r logo-light beak-light@2x.png 32; r spot search.png 16; r spot search@2x.png 32; r cc cc.png 16; r cc cc@2x.png 32
r logo-gradient beak-large.png 192; r spot search-large.png 44

echo "Launchpad"
lp="$stage/Launchpad.app/Contents"; rm -rf "$stage/Launchpad.app"; mkdir -p "$lp/MacOS" "$lp/Resources"
cc_mac "$lp/MacOS/Launchpad" "$here/Launchpad/main.m" -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o"
cp "$here/Launchpad/Info.plist" "$lp/"; python3 "$here/l10n/l10n.py" bau "$lp/Resources" Launchpad

echo "App Store"
st="$stage/App Store.app/Contents"; rm -rf "$stage/App Store.app"; mkdir -p "$st/MacOS" "$st/Resources"
cc_mac "$st/MacOS/App Store" "$here/Store/main.m" -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o"
cp "$here/Store/Info.plist" "$st/"; python3 "$here/l10n/l10n.py" bau "$st/Resources" "App Store"

echo "Anmeldung"
# Anmeldefenster mit Einrichtungsassistent (pd26/loginwindow, Fork von PDs loginwindow, ohne ARC wie das Original)
lw="$stage/loginwindow.app/Contents"; rm -rf "$stage/loginwindow.app"; mkdir -p "$lw/MacOS" "$lw/Resources"
xcrun clang -arch $A -mmacosx-version-min=$MINV -c "$here/loginwindow/pdaccounts.c" -o "$stage/pdaccounts.o"
for c in pdaccounts_client fp_client; do xcrun clang -arch $A -mmacosx-version-min=$MINV -c "$here/loginwindow/$c.c" -o "$stage/$c.o"; done
xcrun clang -arch $A -mmacosx-version-min=$MINV -Wno-deprecated-declarations -c "$here/MenuBar/wifi/pdwifi.c" -o "$stage/lw-pdwifi.o"
xcrun clang -arch $A -mmacosx-version-min=$MINV -fobjc-arc -Wno-deprecated-declarations -I"$here/glass" -include "$here/include/pdprivate.h" -c "$here/MenuBar/Battery.m" -o "$stage/lw-battery.o"
xcrun clang -arch $A -mmacosx-version-min=$MINV -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -Wno-objc-method-access -I"$here/include" -I"$here/glass" -I"$here/MenuBar" -I"$here/MenuBar/wifi" -include "$here/include/pdprivate.h" "$stage/lw-pdwifi.o" "$stage/lw-battery.o" "$here"/loginwindow/{main,setup,l10n}.m -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o" "$stage/pdaccounts.o" "$stage/pdaccounts_client.o" "$stage/fp_client.o" \
  -framework AppKit -framework Foundation -framework SystemConfiguration -framework IOKit -o "$lw/MacOS/loginwindow"
cp "$here/loginwindow/Info.plist" "$lw/"; python3 "$here/l10n/l10n.py" bau "$lw/Resources" loginwindow
# Passwort-Abfrage, wenn ein Programm Administratorrechte braucht (pd26/admin)
"$here/admin/build.sh" "$A" "$MINV" "$stage/CLGlass.a" "$stage/chkstk.o" "$stage/admin"
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fblocks -Wall -c "$here/admin/CLAdmin.c" -o "$stage/CLAdmin.o"

echo "Energie"
# Deckel, Ein/Aus-Taste, Untätigkeit, Schlaf (pd26/power): ersetzt PDs pdpowerd
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -Wall -Wno-deprecated-declarations -I"$here/include" "$here/power/cloke-powerd.c" -framework IOKit -framework CoreFoundation -o "$stage/cloke-powerd"
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -Wall -I"$here/include" "$here/power/caffeinate.c" -o "$stage/caffeinate"
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -Wall -I"$here/MenuBar/wifi" "$here/power/cloke-netwatch.c" "$here/MenuBar/wifi/pdwifi.c" -o "$stage/cloke-netwatch"

echo "Bluetooth"
# Kopfhörer und AirPods (pd26/bluetooth, Fork von PureDarwins pdbluetoothd) und der Tondienst, der sie als Ausgang führt (pd26/coreaudiod)
bluetooth_parts() {
  local cc="xcrun clang -arch $A -mmacosx-version-min=$MINV" o="$stage/bluetooth"
  mkdir -p "$o"; rm -f "$o/pdbluetoothd"
  xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -Wall -Wno-deprecated-declarations -Wno-unguarded-availability-new "$here/coreaudiod/coreaudiod.c" "$stage/chkstk.o" -framework IOKit -framework CoreFoundation -o "$o/coreaudiod"
  codesign -f -s - --entitlements "$here/coreaudiod/coreaudiod.entitlements" "$o/coreaudiod" 2>/dev/null
  if ! "$here/bluetooth/fetch.sh"; then echo "  übersprungen: NimBLE und Mbed TLS nicht erreichbar, PureDarwins Dienst bleibt"; return 0; fi
  CLOKEOS_BT_CC="$cc" "$here/bluetooth/build.sh" "$o" -Wno-unguarded-availability-new
  codesign -f -s - --entitlements "$here/bluetooth/pdbluetoothd.entitlements" "$o/pdbluetoothd" 2>/dev/null
  mkdir -p "$o/licenses"; cp "${BT_SRC:-$HOME/ClokeOS-work/pd26/bt-src}/nimble/LICENSE" "$o/licenses/NimBLE-LICENSE"
  cp "${BT_SRC:-$HOME/ClokeOS-work/pd26/bt-src}/nimble/NOTICE" "$o/licenses/NimBLE-NOTICE"; cp "${BT_SRC:-$HOME/ClokeOS-work/pd26/bt-src}/mbedtls/LICENSE" "$o/licenses/MbedTLS-LICENSE"
}
bluetooth_parts

echo "Einstellungen"
# ClokeOS-Fassung von PureDarwins Settings (pd26/Settings, ohne ARC wie das Original): ersetzt /Applications/Settings.app
se="$stage/Settings.app/Contents"; rm -rf "$stage/Settings.app"; mkdir -p "$se/MacOS" "$se/Resources"
xcrun clang -arch $A -mmacosx-version-min=$MINV -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -Wno-objc-method-access -I"$here/Settings" -I"$here/include" -I"$here/glass" -I"$here/loginwindow" -I"$here/MenuBar/wifi" -include "$here/include/pdprivate.h" \
  "$here"/Settings/{main,SettingsView,Kit,PowerPanes,LookPanes,InputPanes,GeneralPanes,RegionPane,SettingsData,AccountSheet,SoundPane,GraphicsPane,BluetoothPane,ColorPane,DiscPane,RunTool}.m -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o" "$stage/PDWiFiUI.o" "$stage/pdwifi.o" "$stage/pdaccounts_client.o" "$stage/fp_client.o" \
  -framework AppKit -framework Foundation -framework IOKit -framework CoreAudio -framework SystemConfiguration -framework Carbon -Wl,-bind_at_load -o "$se/MacOS/Settings"
cp "$here/Settings/Info.plist" "$se/"
python3 "$here/l10n/l10n.py" bau "$se/Resources" Settings

echo "Web"
# Browser (pd26/Web, Fork von PureDarwins Web): GTK-Oberfläche in C, Menüs und Hell/Dunkel über Foundation. Die Köpfe kommen aus Homebrew
# (gtk+3), gebunden wird gegen die Bibliotheken des Basis-Images. Fehlt eins davon, bleibt PureDarwins Fassung im Image
web_app() {
  we="$stage/Web.app/Contents" wl="$stage/weblib"; rm -rf "$stage/Web.app"
  if [ ! -s "$wl/libwebkit2gtk-4.1.0.dylib" ] && [ -n "${base:-}" ]; then
    mkdir -p "$wl"
    ( source "$top/config.sh" >/dev/null; read -r s _ < <(gpt_part "$base" "$GUID_LINUX_FS")
      for l in gtk-3.0 gdk-3.0 pango-1.0.0 gio-2.0.0 gobject-2.0.0 glib-2.0.0 cairo.2 webkit2gtk-4.1.0; do for d in /lib /usr/lib; do
        [ -s "$wl/lib$l.dylib" ] || "$DEBUGFS" -R "dump $d/lib$l.dylib $wl/lib$l.dylib" "$base?offset=$((s * 512))" >/dev/null 2>&1 || true; done; done )
  fi
  gtk=$(PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" pkg-config --cflags gtk+-3.0 gio-unix-2.0 2>/dev/null) || gtk=""
  if [ -n "$gtk" ] && [ -s "$wl/libwebkit2gtk-4.1.0.dylib" ]; then
    mkdir -p "$we/MacOS" "$we/Resources"
    xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fobjc-arc -Wno-deprecated-declarations -Wno-unused-command-line-argument $gtk -I"$here/include" \
      "$here"/Web/*.c "$here/Web/system.m" "$wl"/lib{gtk-3.0,gdk-3.0,pango-1.0.0,gio-2.0.0,gobject-2.0.0,glib-2.0.0,cairo.2,webkit2gtk-4.1.0}.dylib \
      -framework Foundation -Wl,-w -o "$we/MacOS/Web"
    cp "$here/Web/Info.plist" "$we/"; cp -R "$here/Web/Resources/." "$we/Resources/"; python3 "$here/l10n/l10n.py" bau "$we/Resources" Web
  else
    echo "  übersprungen: braucht 'brew install gtk+3' und ein Basis-Image mit WebKitGTK"
  fi
}
web_app

echo "Programme"
# PDs Dienstprogramme in ClokeOS-Fassung (pd26/apps, ohne ARC wie das Original): Bündel, Symbole und Texte bleiben die aus dem
# Basis-Image, ersetzt wird nur das Programm darin. Das Terminal braucht libvterm (MIT, apps/Terminal/vterm, Fassung 0.3.3 wie PD)
rm -rf "$stage/apps"; mkdir -p "$stage/apps"
vt="$here/apps/Terminal/vterm"
xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -I"$here/include" -I"$here/glass" -include "$here/include/pdprivate.h" -c "$here/apps/UtilityKit/PDUtility.m" -o "$stage/PDUtility.o"
app_mac() {   # <ordner> <name des Programms> [weitere Quellen und Schalter...]
  local d="$1" n="$2"; shift 2
  xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
    -Wno-objc-method-access -I"$here/include" -I"$here/glass" -I"$here/apps/UtilityKit" -include "$here/include/pdprivate.h" "$here/apps/$d"/*.m "$@" \
    "$stage/PDUtility.o" -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o" -framework AppKit -framework Foundation -framework CoreText -framework IOKit -o "$stage/apps/$n"
}
pids=()
for a in Activity Calculator Disks Logs Screenshot TextEditor; do app_mac $a $a & pids+=($!); done
for a in Activity Calculator Disks Logs Screenshot TextEditor SystemInformation Terminal; do rm -rf "$stage/l10n/$a"; python3 "$here/l10n/l10n.py" bau "$stage/l10n/$a" $a & pids+=($!); done
app_mac SystemInformation "System Information" & pids+=($!)
mkdir -p "$stage/vterm"
for f in "$vt"/src/*.c; do xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -std=c99 -w -I"$vt/include" -c "$f" -o "$stage/vterm/$(basename "$f" .c).o"; done
app_mac Terminal Terminal -I"$vt/include" "$stage/vterm"/*.o & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done

echo "Medien"
# Filme, Musik und Discs (media/media.sh): FFmpeg, die Disc-Bibliotheken von VideoLAN, darüber libclmedia und libcldisc, das Werkzeug cmedia
# (Vorschaubilder), der Player
md="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; ff="$md/ffmpeg-$A"; ffs="${CLOKEOS_FFMPEG:-$md/ffmpeg-9.0.2}"
ml="$stage/media"; rm -rf "$ml" "$stage/Player.app"; mkdir -p "$stage/Player.app/Contents/MacOS" "$stage/Player.app/Contents/Resources"
bash "$here/media/media.sh" $A "$ml"
mc=(xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -Wno-deprecated-declarations -fno-stack-check -I"$ff/include")
gui_media() {   # <ausgabe> <quellen...>
  local o="$1"; shift
  xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new -Wno-objc-method-access \
    -I"$here/include" -I"$here/glass" -I"$here/media" -I"$here/preview" -I"$here/apps/UtilityKit" -include "$here/include/pdprivate.h" "$@" "$here/media/CLMediaView.m" "$here/media/CLFloat.m" "$stage/PDUtility.o" \
    "$ml/libclmedia.dylib" -Wl,-force_load,"$stage/CLGlass.a" "$stage/chkstk.o" -framework AppKit -framework Foundation -framework CoreText -framework IOKit -framework SystemConfiguration -framework Carbon -o "$o"
}
rm -rf "$stage/doc"; mkdir -p "$stage/doc"/{ffmpeg,dav1d,dav2d,mupdf,discs}
cp "$md/disc-$A"/doc/* "$stage/doc/discs/"
cp "$ffs/COPYING.LGPLv2.1" "$ffs/LICENSE.md" "$stage/doc/ffmpeg/"; for n in dav1d dav2d; do cp "$md/dav-$A/$n-COPYING" "$stage/doc/$n/COPYING"; done
cat > "$stage/doc/ffmpeg/README" <<'DOC'
/Library/ClokeOS/Media holds FFmpeg 9.0.2 (https://ffmpeg.org), built as shared libraries under the GNU Lesser General Public
License 2.1 or later, see COPYING.LGPLv2.1. You may replace them with your own build. AV1 and AV2 are decoded by VideoLAN's
dav1d 1.5.4 and dav2d 0.0.1 (BSD-2-Clause), which are part of libavcodec here.
Source: ffmpeg-9.0.2.tar.xz, dav1d-1.5.4.tar.xz and dav2d-0.0.1.tar.bz2 next to the ClokeOS download, or from the projects.
Changes and build scripts: clokeos-darwin/pd26/media (ffmpeg.sh, dav.sh, *.patch) in the ClokeOS repository.
DOC
cp "$here/Player/Info.plist" "$stage/Player.app/Contents/"
gui_media "$stage/Player.app/Contents/MacOS/Player" "$here"/Player/*.m -framework DiskArbitration
python3 "$here/l10n/l10n.py" bau "$stage/Player.app/Contents/Resources" Player

echo "Vorschau"
# Leertaste, Symbolvorschau und die App Vorschau (pd26/preview, QuickLook, PreviewApp). PDF, EPUB und Verwandtes liest MuPDF (AGPL) in einem eigenen
# Programm, clokeos-pdf, 3D-Modelle rechnet clokeos-model: eine kaputte Datei trifft nur diese beiden
mu="$md/mupdf-$A" mus="${CLOKEOS_MUPDF:-$HOME/ClokeOS-work/download/mupdf/mupdf-1.28.1-source}"; [ -f "$mu/libmupdf.a" ] && [ -d "$mus/include" ] || bash "$here/preview/mupdf.sh" $A
pv="$stage/preview"; rm -rf "$pv" "$stage/QuickLook.app" "$stage/Preview.app"; mkdir -p "$pv/bin" "$pv/o"
pids=()
"${mc[@]}" -I"$mus/include" "$here"/preview/{clpdf,clsession,cledit,clwrite,clhtml}.c "$mu/libmupdf.a" "$mu/libmupdf-third.a" -Wl,-dead_strip -o "$pv/bin/clokeos-pdf" & pids+=($!)
"${mc[@]}" "$here"/preview/{cmodel,clmodel}.c "$ml/libclmedia.dylib" -lz -o "$pv/bin/clokeos-model" & pids+=($!)
for c in clmodel clthumb clquick clexif; do "${mc[@]}" -c "$here/preview/$c.c" -o "$pv/o/$c.o" & pids+=($!); done
"${mc[@]}" -c "$here/PreviewApp/pvpixels.c" -o "$pv/pvpixels.o" & pids+=($!)
for c in chart phone profile qr; do "${mc[@]}" -fblocks -I"$here/include" -c "$here/Calibration/$c.c" -o "$pv/cal-$c.o" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done; pids=()
strip -x "$pv"/bin/* 2>/dev/null
preview_app() {   # <name> <quellordner> [weitere Teile...]
  local n="$1" d="$2" b="$stage/$1.app/Contents"; shift 2; mkdir -p "$b/MacOS" "$b/Resources"
  gui_media "$b/MacOS/$n" "$here/$d"/*.m "$here"/preview/*.m "$pv"/o/*.o "$@" -lz
  cp "$here/$d/Info.plist" "$b/"; python3 "$here/l10n/l10n.py" bau "$b/Resources" "$n"
}
preview_app QuickLook QuickLook & pids+=($!); preview_app Preview PreviewApp "$pv/pvpixels.o" & pids+=($!)
# Bildschirm kalibrieren, bedient vom Handy (pd26/Calibration); Einstellungen, „Bildschirme“, startet es
ca="$stage/Calibration.app/Contents"; rm -rf "$stage/Calibration.app"; mkdir -p "$ca/MacOS" "$ca/Resources"
gui_media "$ca/MacOS/Calibration" "$here/Calibration/main.m" "$pv"/cal-*.o & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done
cp "$here/Calibration/Info.plist" "$ca/"; cp "$here/Calibration/page.html" "$ca/Resources/"; python3 "$here/l10n/l10n.py" bau "$ca/Resources" Calibration
cp "$mus/COPYING" "$stage/doc/mupdf/"
cat > "$stage/doc/mupdf/README" <<'DOC'
/Library/ClokeOS/Preview/clokeos-pdf reads PDF, EPUB, XPS, comic books, Word files and fonts with unmodified MuPDF 1.28.1
(https://mupdf.com, Copyright Artifex Software, Inc.). MuPDF, and with it this program, is under the GNU Affero General Public
License 3 or later, see COPYING. The rest of ClokeOS only starts it and talks to it over a pipe.
Source: mupdf-1.28.1-source.tar.gz next to the ClokeOS download, or from the project; the program itself and its build script
are in clokeos-darwin/pd26/preview (clpdf.c, clsession.c, cledit.c, clwrite.c, clhtml.c, mupdf.sh) in the ClokeOS repository.
DOC

# Installer (pdinstall, e2fsprogs, Release-Image) gibt es bisher nur für x86_64
if [ "$A" != arm64 ]; then
echo "Installer"
# „ClokeOS installieren“ (pd26/Installer, PDs Installer umbenannt) über pdinstall; startet auf dem Installationsmedium
ins="$stage/Install ClokeOS.app/Contents"; rm -rf "$stage/Install ClokeOS.app"; mkdir -p "$ins/MacOS" "$ins/Resources"
xcrun clang -arch x86_64 -mmacosx-version-min=10.15 -fno-objc-arc -fblocks -Wno-deprecated-declarations -Wno-unguarded-availability-new \
  -Wno-objc-method-access -I"$here/include" -I"$here/glass" -I"$here/MenuBar/wifi" -include "$here/include/pdprivate.h" -I"$here/admin" "$here/Installer/main.m" "$stage/CLAdmin.o" -Wl,-force_load,"$stage/CLGlass.a" \
  "$stage/PDWiFiUI.o" "$stage/pdwifi.o" -framework AppKit -framework Foundation -framework IOKit -framework Security -o "$ins/MacOS/Installer"
cp "$here/Installer/Info.plist" "$ins/"; python3 "$here/l10n/l10n.py" bau "$ins/Resources" Installer
for n in beak-white beak-mark beak-grey; do cp "$stage/menubar/beak-large.png" "$ins/Resources/$n.png"; done
fi

echo "Compositor"
# eigener neuswc (PDs neuswc + pdwm mit ClokeOS-Änderungen), gebaut gegen Header und Bibliotheken aus dem Image
# arm64: Header/Bibliotheken einmal aus dem Basis-Image holen (x86_64 richtet sie pd26/compositor/sysroot.sh von Hand ein)
[ "$A" != arm64 ] || [ -f "${CLOKEOS_PD26:-$HOME/ClokeOS-work/pd26-arm64}/build/cross.ini" ] || "$here/compositor/sysroot.sh" "$base" | tail -1
"$here/compositor/build.sh" "$stage/compositor" | tail -1

echo "Symbole"
# ein Satz farbiger Glas-Symbole für Dock, Launchpad, Leiste, Fundus, Einstellungen, Dienstprogramme und das Thema (pd26/icons, glass/CLIcons)
"$here/icons/build.sh" "$stage/icons" | tail -1

echo "Hintergründe"
pics="$stage/pictures"
mkdir -p "$pics"
W="$top/overlay-desktop/Library/ClokeOS/Wallpapers"
conv() { [ -f "$2" ] && [ "$2" -nt "$1" ] || sips -s format jpeg -s formatOptions 88 "$1" --out "$2" >/dev/null; }
conv "$W/light.png" "$pics/ClokeOS Light.jpg"
conv "$W/dark.png" "$pics/ClokeOS Dark.jpg"
for f in "$W"/art[0-9][0-9].png; do n=$(basename "$f" .png); conv "$f" "$pics/ClokeOS Art ${n#art}.jpg"; done

echo "Fundus"
rm -rf "$stage/fundus" && mkdir -p "$stage/fundus"
CLOKEOS_WORK="${CLOKEOS_WORK:-$HOME/ClokeOS-work/wd}" "$top/macapps/fundus.sh" "$stage/fundus" >/dev/null

echo "Mac-Frameworks"
# Darlings Foundation/AppKit mit WS-Backend (Wayland) für Mac-Programme aus Apples SDK (macapps/install.sh; das WS-Backend
# braucht das Basis-Image). Gestartet werden sie über /usr/libexec/clokeos-macapp (Dock, Launchpad, Fundus); CLOKEOS_NO_MACFW=1
# lässt sie weg. Die C-Bibliotheken (libsqlite3, libxml2, libbz2, libpcre, libxar) hat PD 26.5 nicht, sie kommen nach /usr/lib.
if [ -z "${CLOKEOS_NO_MACFW:-}" ]; then
  rm -rf "$stage/mac"
  CLOKEOS_PD26_BASE="$base" "$top/macapps/install.sh" "$stage/mac" | tail -1
fi

echo "Raven"
# Windows-Programme (docs/raven-port.md): Raven mit Wayland-Desktop, Sysroot aus dem Basis-Image; CLOKEOS_NO_RAVEN=1 lässt es weg
if [ -z "${CLOKEOS_NO_RAVEN:-}" ]; then
  rm -rf "$stage/raven"
  env -u CLOKEOS_ARCH RAVEN_BASE_IMG="$base" "$top/raven/build.sh" "$stage/raven" | tail -1
fi

echo "Linux (tux)"
# Linux-Programme (docs/pd26.md): tux gegen die libSystem des Basis-Images, Alpine-Wurzel /TUX mit gcompat und bubblewrap;
# CLOKEOS_NO_TUX=1 lässt es weg
[ -n "${CLOKEOS_NO_TUX:-}" ] || "$here/tux.sh" "$base" "$stage/tux" | tail -1
# Android-Apps (docs/android-apps.md) laufen im Android Translation Layer unter tux
[ -n "${CLOKEOS_NO_TUX:-}" ] || "$here/android.sh" "$base" "$stage/android" | tail -1
# iOS-Programme (docs/ios-apps.md): UIKit auf Darlings Frameworks, Werkzeug für .ipa; CLOKEOS_NO_IOS=1 lässt es weg
[ -n "${CLOKEOS_NO_IOS:-}" ] || "$here/ios.sh" "$stage/ios" | tail -1

echo "Treiber"
# Treiberwächter, cloke-graphics, NVIDIA auf Wunsch und die Firmware, die dem Basis-Image fehlt; CLOKEOS_NO_PARTS=1 kommt ohne Linux-VM aus
"$here/drivers/build.sh" "$stage/drivers" | tail -1

echo "Image"
cp -c "$base" "$out" 2>/dev/null || cp "$base" "$out"
args=("$stage/bin/Dock=/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")
ic="$stage/icons" sl=/System/Library/ClokeOS/Icons
for d in apps apps-dark apps-clear apps-mono items; do args+=("$ic/$d=$sl/$d"); done
args+=("$ic/pictures=/Library/User Pictures/ClokeOS" "-=/Library/User Pictures/PureDarwin" "$here/glass/LUCIDE-LICENSE=/System/Library/ClokeOS/LUCIDE-LICENSE")
# auch die Bilder in den Bündeln aus PureDarwin ersetzen, falls ein Programm sie dort sucht
old="$stage/pdicons"; rm -rf "$old"; mkdir -p "$old"
icon() { local px="$1" from="$2" to="$3"; shift 3   # <seite> <bild> <ziel im image>: verkleinert ablegen
  mkdir -p "$old$(dirname "$to")"; sips -Z "$px" "$from" --out "$old$to" >/dev/null; args+=("$old$to=$to"); }
for n in activity calculator disks files logs maps screenshot settings terminal texteditor web; do
  icon 128 "$ic/apps/$n.png" "/System/Library/CoreServices/Dock.app/Contents/Resources/$n.png"; done
icon 128 "$ic/items/trash.png" /System/Library/CoreServices/Dock.app/Contents/Resources/trash.png
icon 128 "$ic/apps/preview.png" /System/Library/CoreServices/Dock.app/Contents/Resources/imageviewer.png
fr=/System/Library/CoreServices/Finder.app/Contents/Resources
for n in folder folder-documents folder-download folder-music folder-pictures folder-videos user-desktop user-home volume; do
  icon 96 "$ic/items/$n.png" "$fr/$n.png"; icon 32 "$ic/items/$n.png" "$fr/$n-small.png"; done
for n in files settings terminal; do icon 96 "$ic/apps/$n.png" "$fr/$n.png"; icon 32 "$ic/apps/$n.png" "$fr/$n-small.png"; done
while read -r n b; do
  # die arm64-Basis hat kein WebKitGTK und damit kein Web: keine leere Hülle mit Symbol anlegen
  if [ "$A" = arm64 ] && [ "$n" = web ] && [ ! -d "$stage/Web.app" ]; then continue; fi
  icon 256 "$ic/apps/$n.png" "$b/Contents/Resources/AppIcon.png"; done <<'APPS'
files /System/Library/CoreServices/Finder.app
calculator /Applications/Calculator.app
texteditor /Applications/Text Editor.app
web /Applications/Web.app
activity /Applications/Utilities/Activity.app
disks /Applications/Utilities/Disks.app
logs /Applications/Utilities/Logs.app
screenshot /Applications/Utilities/Screenshot.app
sysinfo /Applications/Utilities/System Information.app
terminal /Applications/Utilities/Terminal.app
APPS
cp "$ic/apps/player.png" "$stage/Player.app/Contents/Resources/AppIcon.png"; for n in QuickLook Preview; do cp "$ic/apps/preview.png" "$stage/$n.app/Contents/Resources/AppIcon.png"; done; for r in "$se" "$ca"; do cp "$ic/apps/settings.png" "$r/Resources/AppIcon.png"; done; cp "$ic/apps/launchpad.png" "$lp/Resources/AppIcon.png"
[ "$A" = arm64 ] || cp "$ic/apps/installer.png" "$ins/Resources/AppIcon.png"
[ ! -d "$stage/Web.app" ] || args+=("$stage/Web.app=/Applications/Web.app")
args+=("$stage/bluetooth/coreaudiod=/usr/sbin/coreaudiod")
[ ! -x "$stage/bluetooth/pdbluetoothd" ] || args+=("$stage/bluetooth/pdbluetoothd=/usr/sbin/pdbluetoothd" "$stage/bluetooth/btutil=/usr/bin/btutil" "$stage/bluetooth/licenses=/usr/share/doc/pdbluetoothd")
args+=("$here/session/gtk-3.0.ini=/etc/gtk-3.0/settings.ini")
args+=("$stage/Launchpad.app=/System/Applications/Launchpad.app" "$stage/Settings.app=/Applications/Settings.app")
args+=("$stage/compositor/neuswc=/bin/neuswc" "$stage/compositor/pddecor=/System/Library/CoreServices/pddecor.app/Contents/MacOS/pddecor")
cp "$ic/apps/appstore.png" "$st/Resources/AppIcon.png"
args+=("$stage/App Store.app=/System/Applications/App Store.app")
# Paketmanager cloke (Python 3 aus dem Image), der App Store ruft ihn auf
args+=("$top/overlay-desktop/usr/bin/cloke=/usr/bin/cloke")
# Homebrew-Einrichtung für "cloke bootstrap brew" (läuft als root, legt den Benutzer _homebrew an)
args+=("$top/overlay-desktop/usr/bin/clokeos-install-homebrew=/usr/bin/clokeos-install-homebrew")
[ ! -x "$stage/raven/usr/libexec/raven/raven" ] || args+=("$stage/raven/usr/libexec/raven=/usr/libexec/raven" "$top/overlay-desktop/usr/bin/raven=/usr/bin/raven")
if [ -d "$stage/raven/Applications/Raven.app" ]; then
  sips -Z 256 "$ic/apps/raven.png" --out "$stage/raven/Applications/Raven.app/Contents/Resources/icon.png" >/dev/null
  args+=("$stage/raven/Applications/Raven.app=/Applications/Raven.app")
fi
for f in "$pics"/*.jpg; do args+=("$f=/System/Library/Desktop Pictures/$(basename "$f")"); done
# kleine Vorschaubilder für Einstellungen (320 px), "ClokeOS" zeigt das helle Bild
rm -rf "$stage/thumbs"; mkdir -p "$stage/thumbs"
for f in "$pics"/*.jpg; do sips -s format jpeg -s formatOptions 70 -Z 320 "$f" --out "$stage/thumbs/$(basename "$f")" >/dev/null; done
cp "$stage/thumbs/ClokeOS Light.jpg" "$stage/thumbs/ClokeOS.jpg"
for f in "$stage/thumbs"/*.jpg; do args+=("$f=/System/Library/Desktop Pictures/.thumbnails/$(basename "$f")"); done
# Thailändisch und Devanagari fehlen dem Basis-Image (config.sh)
( source "$top/config.sh" >/dev/null
  rm -rf "$stage/notofonts"
  for f in "${NOTO_FONTS[@]}"; do
    n="${f%%:*}" d="${f%%-*}"
    fetch_file "$NOTO_URL/$d/hinted/ttf/$n.ttf" "${f#*:}" "$WORK/download/fonts/$n.ttf"
    mkdir -p "$stage/notofonts/$d"
    cp "$WORK/download/fonts/$n.ttf" "$here/fonts/Noto-OFL.txt" "$stage/notofonts/$d/"
  done )
"$top/macapps/emoji/build.sh" "$stage/ClokeOSEmoji.ttf"
args+=("$stage/ClokeOSEmoji.ttf=/Library/ClokeOS/Emoji/ClokeOSEmoji.ttf" "$here/fonts/Emoji-OFL.txt=/Library/ClokeOS/Emoji/OFL.txt")
for f in "$stage"/notofonts/*/*; do args+=("$f=/System/Library/Fonts/${f#"$stage"/notofonts/}"); done
args+=("$stage/bin/MenuBar=/System/Library/CoreServices/MenuBar.app/Contents/MacOS/MenuBar" "$stage/bin/wifiutil=/usr/sbin/wifiutil")
for f in "$mb"/*.png; do args+=("$f=/System/Library/CoreServices/MenuBar.app/Contents/Resources/$(basename "$f")"); done
if [ -d "$stage/mac/Library/ClokeOS/MacFrameworks/AppKit.framework" ]; then
  # Vorgabesymbol und Warnzeichen der Mac-Programme aus demselben Satz, in den Größen, mit denen Darlings AppKit rechnet
  mr="$stage/mac/Library/ClokeOS/MacFrameworks/AppKit.framework/Versions/C/Resources"
  sips -Z 64 -s format tiff "$ic/apps/application.png" --out "$mr/NSApplicationIcon.tiff" >/dev/null
  sips -Z 32 -s format tiff "$ic/items/caution.png" --out "$mr/NSAlertPanelExclamation.tiff" >/dev/null
  args+=("@$stage/mac/Library/ClokeOS/MacFrameworks=/Library/ClokeOS/MacFrameworks" "@$stage/mac/Library/ClokeOS/MacLibs=/Library/ClokeOS/MacLibs"
         "$stage/mac/Applications/Hallo.app=/Library/ClokeOS/Examples/Hallo.app")   # Prüfprogramm für cloke doctor, nicht im Launchpad
  for f in "$stage/mac/usr/lib"/lib{sqlite3,xml2,xml2.2,bz2,bz2.1.0,pcre,pcre.0,xar,xar.1}.dylib; do [ -e "$f" ] && args+=("$f=/usr/lib/$(basename "$f")"); done
  # Swift-Foundation-Overlay (swift/pd26-overlay.sh): fo.dylib, fo2.dylib, combine.dylib, Darlings Foundation re-exportiert sie; dazu die
  # Swift-Module, die PD 26.5 nicht hat (nur neue Dateien in /usr/lib/swift, PDs eigene Laufzeit bleibt)
  if [ -f "$stage/mac/usr/lib/sov/fo.dylib" ]; then
    args+=("$stage/mac/usr/lib/sov=/usr/lib/sov")
    for l in Synchronization Observation _StringProcessing _RegexParser RegexBuilder CompatibilitySpan; do
      f="$stage/mac/usr/lib/swift/libswift$l.dylib"; [ -f "$f" ] && args+=("$f=/usr/lib/swift/libswift$l.dylib")
    done
  fi
fi
args+=("$stage/fundus/System/Library/CoreServices/Fundus.app=/System/Library/CoreServices/Fundus.app"
       "$stage/fundus/Library/ClokeOS/MacFrameworks/FundusKit.framework/Versions/A=/Library/ClokeOS/MacFrameworks/FundusKit.framework/Versions/A")
# ClokeOS-Release: Name, Version und Codename an einer Stelle (About-Fenster, Startmenü, Skripte lesen das)
cat > "$stage/ClokeOSVersion.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>ProductName</key><string>ClokeOS</string>
	<key>ProductVersion</key><string>4.0</string>
	<key>ProductCodename</key><string>Venus</string>
</dict></plist>
PLIST
args+=("$stage/ClokeOSVersion.plist=/System/Library/CoreServices/ClokeOSVersion.plist")
# Lila als Akzentfarbe für alle Programme, solange der Benutzer keine wählt; PureDarwins AppKit nähme sonst Blau (Menüs, Listen, Knöpfe)
cat > "$stage/GlobalPreferences.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>AppleAccentColor</key><integer>5</integer>
</dict></plist>
PLIST
args+=("$stage/GlobalPreferences.plist=/Library/Preferences/.GlobalPreferences.plist" "$stage/Default.theme=/System/Library/Themes/Default.theme")
args+=("$stage/apps/Calculator=/Applications/Calculator.app/Contents/MacOS/Calculator" "$stage/apps/TextEditor=/Applications/Text Editor.app/Contents/MacOS/TextEditor")
for a in Activity Disks Logs Screenshot "System Information" Terminal; do args+=("$stage/apps/$a=/Applications/Utilities/$a.app/Contents/MacOS/$a"); done
# arm64: eigenes sudo mit derselben Regel wie auf x86_64 (Gruppe admin ohne Kennwort), setuid am Ende gesetzt; das der Basis kennt nur root
if [ "$A" = arm64 ]; then
  xcrun clang -arch arm64 -mmacosx-version-min=$MINV -Wall -O2 -fno-stack-check -Wl,-sectcreate,__RESTRICT,__restrict,/dev/null "$here/arm64/sudo.c" -o "$stage/sudo"
  chmod 4755 "$stage/sudo"     # so steht es auch im Update-Archiv
  args+=("$stage/sudo=/usr/bin/sudo")
fi
# ihre Texte in allen Sprachen, auch die von Dock und Menüleiste, deren Bündel aus dem Basis-Image kommen
while read -r a b; do for l in "$stage/l10n/$a"/*.lproj; do args+=("$l=$b/Contents/Resources/$(basename "$l")"); done; done <<'APPS'
Dock /System/Library/CoreServices/Dock.app
MenuBar /System/Library/CoreServices/MenuBar.app
Calculator /Applications/Calculator.app
TextEditor /Applications/Text Editor.app
Activity /Applications/Utilities/Activity.app
Disks /Applications/Utilities/Disks.app
Logs /Applications/Utilities/Logs.app
Screenshot /Applications/Utilities/Screenshot.app
SystemInformation /Applications/Utilities/System Information.app
Terminal /Applications/Utilities/Terminal.app
APPS
# Anmeldung, Einrichtung und Branding: loginwindow mit Assistent, Sitzungsskripte, Rechnername, clokefetch,
# Zeitzonen vom Mac (PD hat keine; der Assistent verlinkt /etc/localtime)
# Zonen wie bei macOS unter /var/db/timezone/zoneinfo (dort sucht PDs CFTimeZone), /usr/share/zoneinfo als Link dorthin
rm -rf "$stage/tzshare"; mkdir -p "$stage/tzshare"; ln -s /var/db/timezone/zoneinfo "$stage/tzshare/zoneinfo"
cat > "$stage/clokeos-release" <<REL
NAME=ClokeOS
VERSION=4.0
CODENAME=Venus
BUILD=${CLOKEOS_BUILD:-}
BASE="PureDarwin 26.5"
REL
args+=("$ml=/Library/ClokeOS/Media" "$stage/doc=/usr/share/doc" "$stage/Player.app=/Applications/Player.app")
# die Vorschau löst PureDarwins Image Viewer ab
args+=("$pv/bin=/Library/ClokeOS/Preview" "$stage/QuickLook.app=/System/Library/CoreServices/QuickLook.app" "$stage/Calibration.app=/System/Library/CoreServices/Calibration.app" "$stage/Preview.app=/Applications/Preview.app" "-=/Applications/Image Viewer.app")
if [ "$A" != arm64 ]; then
# PD 26.5 hat weder newfs_msdos noch e2fsprogs: FAT32 schreibt clokeos-installer (recovery/installer.c aus 3.0),
# ext4 die statischen e2fsprogs aus recovery/e2fsprogs.sh
lz="$HOME/ClokeOS-work/sysroot/x86_64-5970582305ef"; mkdir -p "$stage/lzinc"; cp -R "$lz/include/lzma.h" "$lz/include/lzma" "$stage/lzinc/"
xcrun clang -arch x86_64 -mmacosx-version-min=10.15 -DPLATFORM_MacOSX=1 -DRELEASES_REPO="\"cloke-tech/ClokeOS\"" -std=gnu11 -O2 -w \
  -I"$stage/lzinc" "$top/recovery/installer.c" -lcurl "$lz/libs/liblzma.a" -o "$stage/clokeos-installer"
e2="$HOME/ClokeOS-work/out/e2fsprogs-x86_64"; [ -x "$e2/mke2fs" ] || "$top/recovery/e2fsprogs.sh" x86_64
args+=("$stage/Install ClokeOS.app=/Applications/Install ClokeOS.app" "$here/Installer/pdinstall=/sbin/pdinstall"
       "$stage/clokeos-installer=/usr/libexec/clokeos-installer" "$stage/clokeos-installer=/sbin/clokeos-installer")
for t in mke2fs e2fsck tune2fs resize2fs; do args+=("$e2/$t=/sbin/$t"); done
# Installationsmedium (pd26/release.sh): CLOKEOS_INSTALL_MEDIA=1 legt /.pd-install-media an, dann startet der Installer
if [ -n "${CLOKEOS_INSTALL_MEDIA:-}" ]; then : > "$stage/install-media"; args+=("$stage/install-media=/.pd-install-media"); fi
fi
args+=("$stage/admin/SecurityAgent.app=/System/Library/CoreServices/SecurityAgent.app" "$stage/admin/pdauthd=/usr/libexec/pdauthd" "@$stage/admin/su=/usr/libexec")
args+=("$stage/loginwindow.app=/System/Library/CoreServices/loginwindow.app" "$here/session/clokeos-update=/usr/bin/clokeos-update" "$here/session/sshd_config=/etc/ssh/sshd_config" "$here/session/org.clokeos.update-apply.plist=/System/Library/LaunchDaemons/org.clokeos.update-apply.plist"
       "$stage/cloke-powerd=/usr/libexec/cloke-powerd" "$stage/cloke-netwatch=/usr/libexec/cloke-netwatch"
       "$stage/caffeinate=/usr/bin/caffeinate"
       "$here/session/argon-session=/usr/libexec/argon-session" "$here/session/pd-user-session=/usr/libexec/pd-user-session"
       "$here/session/pd-set-hostname=/usr/libexec/pd-set-hostname" "$here/session/pd-sshd=/usr/libexec/pd-sshd" "$here/session/org.puredarwin.sshd.plist=/System/Library/LaunchDaemons/org.puredarwin.sshd.plist" "$here/session/hosts=/etc/hosts"
       "$here/session/network-time=/usr/libexec/network-time" "$here/session/org.ntp.ntpd.plist=/System/Library/LaunchDaemons/org.ntp.ntpd.plist"
       "$stage/clokeos-release=/etc/clokeos-release" "$top/overlay/usr/bin/clokefetch=/usr/bin/clokefetch"
       "@/usr/share/zoneinfo=/var/db/timezone/zoneinfo" "@$stage/tzshare=/usr/share")
for d in pdpowerd net-hotplug wifi-autojoin; do args+=("$here/power/org.puredarwin.$d.plist=/System/Library/LaunchDaemons/org.puredarwin.$d.plist"); done
[ -n "${CLOKEOS_NO_TUX:-}" ] || while IFS= read -r a; do args+=("$a"); done < <(cat "$stage/tux/inject.args" "$stage/android/inject.args")
while IFS= read -r a; do args+=("$a"); done < "$stage/drivers/inject.args"
auxkc=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
[ -z "${CLOKEOS_KERNEL:-}" ] || [ ! -f "$CLOKEOS_KERNEL.aux.kc" ] || args+=("$CLOKEOS_KERNEL.aux.kc=$auxkc")   # arm64 hat nur den Kernel
[ -n "${CLOKEOS_NO_IOS:-}" ] || while IFS= read -r a; do args+=("$a"); done < "$stage/ios/inject.args"
# arm64: PDs Swift-Laufzeit maskiert den isa wie macOS, PDs libobjc packt ihn wie iOS (pd26/arm64/isamask.py)
if [ "$A" = arm64 ]; then
  rm -rf "$stage/swiftrt"; mkdir -p "$stage/swiftrt"
  ( source "$top/config.sh" >/dev/null; read -r s _ < <(gpt_part "$base" "$GUID_LINUX_FS")
    "$DEBUGFS" -R "rdump /usr/lib/swift $stage/swiftrt" "$base?offset=$((s * 512))" >/dev/null 2>&1 )
  [ -f "$stage/swiftrt/swift/libswiftCore.dylib" ] || { echo "keine Swift-Laufzeit im Basis-Image" >&2; exit 1; }
  for f in "$stage/swiftrt/swift"/*.dylib; do
    if python3 -I "$here/arm64/isamask.py" "$f" | grep -q "^ *[1-9]"; then
      codesign -f -s - "$f" 2>/dev/null; args+=("$f=/usr/lib/swift/$(basename "$f")")
    fi
  done
fi
export CLOKEOS_INJECT_LIST="$stage/inject.list"; rm -f "$CLOKEOS_INJECT_LIST"   # alles, was ab hier ins Image kommt
"$here/inject.sh" "$out" "${args[@]}"
[ -z "${CLOKEOS_KERNEL:-}" ] || mcopy -o -i "$out@@1048576" "$CLOKEOS_KERNEL" ::/EFI/BOOT/kernel
[ -n "${CLOKEOS_NO_TUX:-}" ] || "$here/android.sh" --image "$out"
# Mac-Programme (Homebrew, Bottles): Compat-libSystem, git über https, macOS-Pfade, flock, codesign (pd26/macsys.sh)
"$here/macsys.sh" "$base" "$out"
# arm64-Mac-Programme auf x86_64 (a64run); nach macsys.sh, das /etc/profile und /etc/zshrc ändert
if [ "$A" != arm64 ]; then echo "a64run"; "$here/a64run.sh" "$base" "$out" "$stage/a64"; fi
# Schriften-Cache: fontconfig prüft einen nicht beschreibbaren Ordner mit chmod(ordner, 0755). Hat er diese Rechte schon, meldet
# der Kernel auch Fremden Erfolg; fontconfig nimmt dann /var/cache/fontconfig, kann dort nicht schreiben und liest als normaler
# Benutzer bei jedem Programmstart alle Schriften neu. Mit 0775 weicht es auf ~/.cache/fontconfig aus.
( source "$top/config.sh" >/dev/null; read -r s _ < <(gpt_part "$out" "$GUID_LINUX_FS")
  "$DEBUGFS" -w -R "sif /var/cache/fontconfig mode 040775" "$out?offset=$((s * 512))" 2>&1 | grep -v "^debugfs " || true )
# Kontodateien und sudoers nur für root lesbar, das Basis-Image lässt sie für alle offen (PureDarwin ebenso seit e90f9812). Konten aus dem
# Einrichtungsassistenten sind ohnehin 0600
( source "$top/config.sh" >/dev/null; read -r s _ < <(gpt_part "$out" "$GUID_LINUX_FS"); fs="$out?offset=$((s * 512))"; u=/var/db/dslocal/nodes/Default/users
  { echo "sif /etc/master.passwd mode 0100600"; echo "sif /etc/sudoers mode 0100440"
    "$DEBUGFS" -R "ls -p $u" "$fs" 2>/dev/null | cut -d/ -f6 | { grep '\.plist$' || true; } | sed "s|.*|sif \"$u/&\" mode 0100600|"; } > "$stage/rechte.txt"
  "$DEBUGFS" -w -f "$stage/rechte.txt" "$fs" 2>&1 | grep -v "^debugfs" || true )
# arm64: das Abbild ist schon die fertige Platte. PDs Konto "user" muss heraus, damit der Einrichtungsassistent kommt; auf x86_64
# macht das der Installer (Installer/pdinstall). CLOKEOS_KEEP_USER=1 lässt es für Prüfungen über die serielle Konsole drin.
if [ "$A" = arm64 ] && [ -z "${CLOKEOS_KEEP_USER:-}" ]; then echo "Konto der Basis entfernen"; "$here/arm64/ohne-konto.sh" "$out"; fi
# debugfs lässt beim Wachsen des Wurzelordners einen leeren, verwaisten Ordner zurück: Dateisystem prüfen und in Ordnung bringen
echo "Dateisystem"
( source "$top/config.sh" >/dev/null; read -r s _ < <(gpt_part "$out" "$GUID_LINUX_FS"); fs="$out?offset=$((s * 512))"; fsck="$(dirname "$DEBUGFS")/e2fsck"
  [ "$A" != arm64 ] || "$DEBUGFS" -w -R "sif /usr/bin/sudo mode 0104755" "$fs" 2>&1 | grep -v "^debugfs " || true
  if ! "$fsck" -f -n "$fs" >/dev/null 2>&1; then
    "$fsck" -f -y "$fs" >/dev/null 2>&1 || true
    "$DEBUGFS" -R "ls -p /lost+found" "$fs" 2>/dev/null | cut -d/ -f6 | grep '^#' | sed 's|.*|rmdir "/lost+found/&"|' > "$stage/lost.txt" || true
    [ ! -s "$stage/lost.txt" ] || "$DEBUGFS" -w -f "$stage/lost.txt" "$fs" >/dev/null 2>&1
    "$fsck" -f -n "$fs" >/dev/null 2>&1 || { echo "FEHLER: Dateisystem im Abbild ist nicht in Ordnung"; exit 1; }
  fi )
# Update-Archiv (CLOKEOS_UPDATE_TAR=<datei.tar.xz>): dieselben Dateien als Update für "clokeos-update", ohne Medium-Marke
# und ohne Dateien, die auf dem installierten System schon Eigenes enthalten (hosts, Voreinstellungen).
# Kernel und Zusatztreiber liegen darin unter /usr/standalone/ClokeOS, clokeos-update setzt sie gemeinsam ein
if [ -n "${CLOKEOS_UPDATE_TAR:-}" ]; then
  echo "Update-Archiv"
  ur="$stage/updroot"; rm -rf "$ur"; mkdir -p "$ur"
  # was es nicht mehr gibt, räumt clokeos-update nach dem Einspielen weg: Teile früherer ClokeOS-Fassungen (session/removed) und Ersetztes aus PureDarwin
  mkdir -p "$ur/usr/standalone/ClokeOS"; grep -v '^#' "$here/session/removed" > "$ur/usr/standalone/ClokeOS/removed"
  while IFS= read -r pair; do
    case "$pair" in -=*) echo "${pair#-=}" >> "$ur/usr/standalone/ClokeOS/removed"; continue ;; esac
    src="${pair%%=*}" dst="${pair#*=}" links=L
    case "$src" in @*) src="${src#@}" links="" ;; esac   # wie inject.sh: nur "@"-Bäume behalten ihre Links
    case "$dst" in /.pd-install-media|/etc/hosts|/Library/Preferences/*) continue ;; "$auxkc") dst=/usr/standalone/ClokeOS/aux.kc ;; esac
    mkdir -p "$ur$(dirname "$dst")"
    if [ -d "$src" ]; then mkdir -p "$ur$dst"; rsync -a$links --exclude '._*' --exclude .DS_Store "$src"/ "$ur$dst"/
    else cp -pf "$src" "$ur$dst"; fi
  done < "$CLOKEOS_INJECT_LIST"
  [ -z "${CLOKEOS_KERNEL:-}" ] || cp "$CLOKEOS_KERNEL" "$ur/usr/standalone/ClokeOS/kernel"
  python3 "$here/scrub.py" "$ur"
  COPYFILE_DISABLE=1 tar -C "$ur" --uid 0 --gid 0 --uname root --gname wheel -cf - . | xz -T0 -6 > "$CLOKEOS_UPDATE_TAR"
fi
