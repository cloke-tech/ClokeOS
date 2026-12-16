#!/bin/sh
# Bildvergleich lokalisierter Fassungen auf dem Mac (macapps/loctest.m), je Programm und Sprache.
# CoreUI wählt die Sprache nach den .lproj-Ordnern des Hauptprogramms; deshalb läuft loctest hier
# in einem Bundle mit denselben .lproj-Ordnern (leer), derselben Entwicklungssprache und denselben
# CFBundleLocalizations wie das geprüfte Programm.
#
#   macapps/loctest.sh <loctest-Binary> <Arbeitsordner> "<Sprachen>" <Programm.app> …
#   z. B. macapps/loctest.sh ./loctest /tmp/lt "(de) (en) (de-AT) (en-GB)" /System/Applications/Music.app
#
# Ausgabe: je Programm und Sprache die Zeilen von loctest; Rückgabe 1, wenn irgendwo abweichend.
set -eu
bin=$1 work=$2 langs=$3
shift 3
rc=0
for app in "$@"; do
    name=$(basename "$app" .app | tr -c 'A-Za-z0-9\n' '_')
    b="$work/loctest-$name.app"
    rm -rf "$b"
    mkdir -p "$b/Contents/MacOS" "$b/Contents/Resources"
    cp "$bin" "$b/Contents/MacOS/loctest"
    for l in "$app"/Contents/Resources/*.lproj; do
        [ -d "$l" ] && mkdir "$b/Contents/Resources/$(basename "$l")"
    done
    plist="$b/Contents/Info.plist"
    plutil -create xml1 "$plist"
    plutil -insert CFBundleIdentifier -string "com.clokeos.loctest.$name" "$plist"
    plutil -insert CFBundleExecutable -string loctest "$plist"
    plutil -insert CFBundlePackageType -string APPL "$plist"
    dev=$(plutil -extract CFBundleDevelopmentRegion raw "$app/Contents/Info.plist" 2>/dev/null || echo en)
    plutil -insert CFBundleDevelopmentRegion -string "$dev" "$plist"
    if plutil -extract CFBundleLocalizations json -o - "$app/Contents/Info.plist" >/dev/null 2>&1; then
        plutil -insert CFBundleLocalizations -json "$(plutil -extract CFBundleLocalizations json -o - "$app/Contents/Info.plist")" "$plist"
    fi
    for lang in $langs; do
        echo "== $(basename "$app") unter AppleLanguages $lang"
        "$b/Contents/MacOS/loctest" "$app" -AppleLanguages "$lang" || rc=1
    done
done
exit $rc
