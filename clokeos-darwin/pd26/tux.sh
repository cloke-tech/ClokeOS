#!/bin/bash
# tux (Linux-Programme) für PureDarwin 26.5: baut tux gegen die libSystem des Images und legt das Alpine-Wurzelverzeichnis
# an, das als /TUX ins Image kommt (docs/pd26.md, Abschnitt "Linux programs").
#
#   pd26/tux.sh <pd-image> <stage>     danach in <stage>/inject.args die Paare für pd26/inject.sh (eins pro Zeile)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
img="$1" st="$2"
export CLOKEOS_ARCH="${CLOKEOS_ARCH:-x86_64}" CLOKEOS_FLAVOR=desktop
source "$top/config.sh" >/dev/null
[ -f "$ALPINE_TGZ" ] || { echo "Fehlt: $ALPINE_TGZ (fetch.sh)" >&2; exit 1; }
bin=$(TUX_PD_IMG="$img" "$top/tux/build.sh" "$CLOKE_ARCH" | tail -1)
rm -rf "$st"; mkdir -p "$st/bin" "$st/root"
cp "$bin" "$top/tux/tux-run" "$top/tux/tux-open" "$top/tux/tux-app" "$top/tux/tux-session" "$st/bin/"
# Gamepads: Dienst für Linux-Programme und das HID-Plugin, das PureDarwins IOKit zum Öffnen der Geräte braucht (auch für Mac-Programme)
"$top/tux/input/build.sh" "$st/bin" >/dev/null 2>&1
"$here/iohidlib/build.sh" "$st" >/dev/null
# Ton der Linux-Programme an coreaudiod
"$top/tux/audio/build.sh" "$st/bin" >/dev/null
chmod 755 "$st/bin/"*
# Alpine-Wurzel; die Rechte von /tmp und /root setzt tar auf dem Mac nicht immer
tar -xzf "$ALPINE_TGZ" -C "$st/root"
chmod 1777 "$st/root/tmp"; chmod 700 "$st/root/root"
# Namensauflösung im Linux-Baum: tux liest /etc/resolv.conf des Gastes nicht um, darum ein fester Eintrag (QEMU-DNS und öffentliche)
printf 'nameserver 10.0.2.3\nnameserver 1.1.1.1\n' > "$st/root/etc/resolv.conf"
# D-Bus/GLib (Firefox, GTK) verlangen eine Maschinenkennung; je Image eine neue
od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > "$st/root/etc/machine-id"; echo >> "$st/root/etc/machine-id"
# Paketquellen: main und community (community hat foot, htop, firefox ...)
v="v${ALPINE_VERSION%.*}"
printf 'https://dl-cdn.alpinelinux.org/alpine/%s/main\nhttps://dl-cdn.alpinelinux.org/alpine/%s/community\n' "$v" "$v" > "$st/root/etc/apk/repositories"
# Ab Werk: gcompat (glibc-Programme) und bubblewrap, auf dem Mac in die Wurzel installiert (apk im Gast kennt sie),
# dazu die glibc-Probe für cloke doctor
apkarch=x86_64; [ "$CLOKE_ARCH" = arm64 ] && apkarch=aarch64
python3 "$top/tux/apkroot.py" "$st/root" "$apkarch" "$WORK/download/apk-cache" gcompat bubblewrap
# GTK-Programme im ClokeOS-Look: Thema mit Ampel-Knöpfen, die Knöpfe links (Firefox' Ampel schreibt tux-app)
mkdir -p "$st/root/usr/share/themes" "$st/root/etc/gtk-3.0" "$st/root/etc/gtk-4.0"
cp -R "$top/overlay-desktop/share/themes/ClokeOS" "$st/root/usr/share/themes/"
printf '[Settings]\ngtk-theme-name=ClokeOS\ngtk-decoration-layout=close,minimize,maximize:\ngtk-modules=appmenu-gtk-module\n' > "$st/root/etc/gtk-3.0/settings.ini"
printf '[Settings]\ngtk-decoration-layout=close,minimize,maximize:\n' > "$st/root/etc/gtk-4.0/settings.ini"
# dieselben Vorgaben für GSettings: sind GNOMEs Schemas installiert, gilt unter Wayland nur noch das (apk übersetzt den Ordner danach neu)
mkdir -p "$st/root/usr/share/glib-2.0/schemas"
printf '[org.gnome.desktop.interface]\ngtk-theme="ClokeOS"\n\n[org.gnome.desktop.wm.preferences]\nbutton-layout="close,minimize,maximize:"\n' > "$st/root/usr/share/glib-2.0/schemas/90_clokeos.gschema.override"
mkdir -p "$st/root/usr/lib/clokeos"
"$top/tux/probe/build.sh" "$CLOKE_ARCH" "$st/root/usr/lib/clokeos/glibc-probe"
# Menüs der GTK-3-Programme in der ClokeOS-Leiste (tux/menu)
"$top/tux/menu/build.sh" "$CLOKE_ARCH" "$st/menu" >/dev/null
mkdir -p "$st/root/usr/lib/gtk-3.0/modules"
cp "$st/menu/libappmenu-gtk-module.so" "$st/root/usr/lib/gtk-3.0/modules/"; cp "$st/menu/tux-appmenu" "$st/root/usr/lib/clokeos/"; cp "$st/menu/tux-menubar" "$st/bin/"
cat > "$st/inject.args" <<A
$st/bin/tux=/usr/bin/tux
$st/bin/tux-run=/usr/bin/tux-run
$st/bin/tux-open=/usr/bin/tux-open
$st/bin/tux-app=/usr/bin/tux-app
$st/bin/tux-session=/usr/bin/tux-session
$st/bin/tux-input=/usr/bin/tux-input
$st/bin/tux-audio=/usr/bin/tux-audio
$st/bin/tux-menubar=/usr/bin/tux-menubar
@$st/IOHIDLib.plugin=/System/Library/Extensions/IOHIDFamily.kext/Contents/PlugIns/IOHIDLib.plugin
$top/tux/tux.desktop=/share/applications/tux.desktop
@$st/root=/TUX
A
echo "tux: $(du -sh "$st/root" | cut -f1) Linux-Wurzel, $(wc -l < "$st/inject.args") Einträge"
