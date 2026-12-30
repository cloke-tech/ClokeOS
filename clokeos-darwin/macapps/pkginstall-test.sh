#!/bin/bash
# Prüft clokeos-pkginstall auf dem Mac mit Paketen aus pkgbuild und productbuild. Installiert wird nur in den Arbeitsordner, nie als root.
#   macapps/pkginstall-test.sh <clokeos-pkginstall> <arbeitsordner>
set -u
[ "$(id -u)" -ne 0 ] || { echo "nicht als root"; exit 1; }
tool="$1"; w="$2"; rm -rf "$w"; mkdir -p "$w/p" "$w/tmp"; cd "$w" || exit 1; w="$PWD"; export TMPDIR="$w/tmp"
good=0; bad=0
ok() { good=$((good + 1)); }
no() { bad=$((bad + 1)); echo "FEHLER $*"; }
mkdir -p wurzel/Applications/Probe.app/Contents/MacOS wurzel/usr/local/bin wurzel/usr/local/share
head -c 20000000 /dev/zero | tr '\0' 'x' > wurzel/Applications/Probe.app/Contents/gross; head -c 3000000 /dev/urandom > wurzel/Applications/Probe.app/Contents/zufall
printf '#!/bin/sh\necho probe\n' > wurzel/Applications/Probe.app/Contents/MacOS/Probe; chmod 755 wurzel/Applications/Probe.app/Contents/MacOS/Probe
ln -s ../../../Applications/Probe.app/Contents/MacOS/Probe wurzel/usr/local/bin/probe; echo Grüße > "wurzel/usr/local/share/Größe & mehr.txt"
ln "wurzel/usr/local/share/Größe & mehr.txt" wurzel/usr/local/share/hart; chmod 640 wurzel/usr/local/share/hart
mkdir skripte skriptepre skriptepost zusatz; echo zusatz > zusatz/zusatz.txt
for k in preinstall postinstall; do printf '#!/bin/bash\n{ echo "%s|$1|$2|$3|$4"; echo "$SCRIPT_NAME $DSTVOLUME $USER"; ls "$(dirname "$0")" | tr "\\n" " "; echo; [ -f "$3/Applications/Probe.app/Contents/gross" ] && echo da || echo leer; } >> "$3/spur"\necho ausgabe-%s\n' $k $k > skripte/$k; done
echo beilage > skripte/beilage.txt; chmod 755 skripte/p*; printf '#!/bin/sh\nexit 3\n' | tee skriptepre/preinstall > skriptepost/postinstall; chmod 755 skriptepre/* skriptepost/*
q() { "$@" > /dev/null 2>&1 || no "Vorbereitung: $*"; }
q pkgbuild --root wurzel --identifier org.probe.alt --version 1.2 --scripts skripte p/alt.pkg &
q pkgbuild --root wurzel --identifier org.probe.neu --version 2 --compression latest --min-os-version 10.15 p/neu.pkg &
q pkgbuild --root wurzel --identifier org.probe.neu12 --version 2 --compression latest --min-os-version 13.0 p/neu12.pkg &
q pkgbuild --root wurzel --identifier org.probe.pre --version 1 --scripts skriptepre p/pre.pkg &
q pkgbuild --root wurzel --identifier org.probe.post --version 1 --scripts skriptepost p/post.pkg &
q pkgbuild --nopayload --identifier org.probe.nur --version 1 --scripts skripte p/nur.pkg &
q pkgbuild --root zusatz --install-location /opt/zusatz --identifier org.probe.zusatz --version 1 p/zusatz.pkg &
wait
cat > dist.xml <<'X'
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2"><title>Probe</title><options customize="allow" hostArchitectures="arm64,x86_64"/>
<choices-outline><line choice="default"><line choice="haupt"/><line choice="extra"/></line></choices-outline>
<!-- <choice id="auskommentiert"><pkg-ref id="org.probe.zusatz"/></choice> -->
<choice id="default"/><choice id="haupt" visible="true" title="Haupt"><pkg-ref id="org.probe.alt"/></choice>
<choice id="extra" title="Extra" start_selected="false"><pkg-ref id="org.probe.zusatz"/></choice>
<pkg-ref id="org.probe.alt" version="1.2" onConclusion="none">alt.pkg</pkg-ref><pkg-ref id="org.probe.zusatz" version="1">zusatz.pkg</pkg-ref></installer-gui-script>
X
q productbuild --distribution dist.xml --package-path p p/produkt.pkg
q productbuild --package p/alt.pkg --package p/zusatz.pkg p/beide.pkg
# dieselbe Payload mit bzip2, xz, ungepackt und als gzip in zwei Teilen
for k in bz2 xz roh zwei; do
  (q pkgutil --expand p/zusatz.pkg x-$k; gunzip -c < x-$k/Payload > c-$k || cp x-$k/Payload c-$k
  case $k in bz2) bzip2 -c c-$k ;; xz) xz -c c-$k ;; roh) cat c-$k ;; zwei) { head -c 100 c-$k | gzip; tail -c +101 c-$k | gzip; } ;; esac > x-$k/Payload; q pkgutil --flatten x-$k p/p-$k.pkg) &
done; wait
inst() { rm -rf z; mkdir z; "$tool" -target "$w/z" -progress "p/$1.pkg" > o 2> e; }
for n in alt neu neu12; do inst $n; rm -rf z/var z/spur; diff -r wurzel z > d 2>&1 && [ "$(tail -1 o)" = DONE ] && [ "$(stat -f '%Lp %l' z/usr/local/share/hart)" = "640 2" ] && [ -L z/usr/local/bin/probe ] && ok || no "$n: $(tail -1 o) $(tail -1 e) $(head -2 d)"; done
inst alt; r=$(cat z/spur); [ "$(echo "$r" | sed -n 1p)" = "preinstall|$w/p/alt.pkg|$w/z|$w/z|/" ] && [ "$(echo "$r" | sed -n 2p)" = "preinstall $w/z $(id -un)" ] && [ "$(echo "$r" | sed -n 4p)" = leer ] && [ "$(echo "$r" | sed -n 8p)" = da ] && echo "$r" | grep -q beilage.txt && grep -q ausgabe-postinstall z/var/log/install.log && [ -f z/var/db/receipts/org.probe.alt.plist ] && ok || no "Skripte: $r"
[ -z "$(find tmp -name "clokeos-pkg.*")" ] && ok || no "Ordner der Skripte bleibt liegen"
q plutil -lint z/var/db/receipts/org.probe.alt.plist; [ "$(wc -l < z/var/db/receipts/org.probe.alt.files)" -ge 8 ] && ok || no Quittung
inst pre; [ "$(tail -1 o)" = "ERROR script" ] && [ ! -e z/Applications ] && [ ! -e z/var/db/receipts/org.probe.pre.plist ] && ok || no "preinstall: $(tail -1 o)"
inst post; grep -q '^SCRIPT org.probe.post' o && [ "$(tail -1 o)" = DONE ] && [ -e z/Applications/Probe.app ] && ok || no "postinstall: $(tail -1 o)"
inst nur; [ "$(tail -1 o)" = DONE ] && grep -q '^postinstall|' z/spur && [ -f z/var/db/receipts/org.probe.nur.plist ] && ok || no "ohne Payload: $(tail -1 o) $(tail -1 e)"
inst produkt; [ -e z/Applications/Probe.app ] && [ ! -e z/opt ] && ok || no "Auswahl: $(tail -1 o) $(ls z)"
inst beide; [ -e z/Applications/Probe.app ] && [ -e z/opt/zusatz/zusatz.txt ] && ok || no "beide Teile: $(tail -1 o) $(ls z)"
"$tool" -info p/beide.pkg > o; [ "$(grep -c '^PACKAGE' o)" = 2 ] && grep -q '^SCRIPTS 1' o && [ "$(sed -n 's/^SIZE //p' o)" -gt 20000000 ] && ok || no "-info: $(cat o)"
for k in bz2 xz roh zwei; do inst p-$k; cmp -s zusatz/zusatz.txt z/opt/zusatz/zusatz.txt && ok || no "Payload $k: $(tail -1 o) $(tail -1 e)"; done
head -c 2000000 p/alt.pkg > p/kurz.pkg; inst kurz; [ "$(tail -1 o)" = "ERROR damaged" ] && [ ! -e z/var/db/receipts/org.probe.alt.plist ] && ok || no "abgeschnitten: $(tail -1 o) $(tail -1 e)"
echo "kein Paket, nur Text und noch mehr Text" > p/text.pkg; inst text; [ "$(tail -1 o)" = "ERROR unsupported" ] && ok || no "Text: $(tail -1 o)"
echo "bestanden $good, Fehler $bad; Payloads: $(for n in alt neu neu12; do rm -rf y; pkgutil --expand p/$n.pkg y; head -c 4 y/Payload | xxd -p | tr '\n' ' '; done)"
[ "$bad" -eq 0 ]
