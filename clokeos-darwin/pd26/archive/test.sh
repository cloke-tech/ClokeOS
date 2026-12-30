#!/bin/bash
# Prüft clokeos-archive mit echten Archiven aller Arten, auch bösartigen. Läuft auf dem Mac (7zz aus Homebrew macht 7z und AES-ZIP).
#   pd26/archive/test.sh <clokeos-archive> <arbeitsordner> [libarchive-quellen]      die Quellen bringen rar, cab und lha mit
set -u
tool="$1"; w="$2"; src="${3:-}"
rm -rf "$w"; mkdir -p "$w/in/Ordner/Tief" "$w/a" "$w/heim/Downloads"; cd "$w" || exit 1
export HOME="$PWD/heim"     # der Ausweichort beim Auspacken ist ~/Downloads, der echte bleibt unberührt
head -c 300000 /dev/urandom > in/Ordner/zufall.bin; printf 'Hallo\n' > in/Ordner/Tief/Grüße.txt; printf '#!/bin/sh\necho ok\n' > in/Ordner/lauf.sh
chmod 755 in/Ordner/lauf.sh; ln -s Tief/Grüße.txt in/Ordner/verweis; : > in/Ordner/leer; printf 'eins\n' > in/eins.txt; printf 'zwei\n' > in/zwei.txt
good=0; bad=0
ok() { good=$((good + 1)); }
no() { bad=$((bad + 1)); echo "FEHLER $*"; }
same() { diff -r "$1" "$2" > /dev/null 2>&1; }
run() { rm -rf x; mkdir x; cp "$@" x/; }
# das Ziel des Verweises Byte für Byte: auf ext4 fände ein NFD-Ziel die Datei mit dem NFC-Namen nicht, auf dem Mac fiele es nicht auf
target() { [ "$(readlink "$1/verweis")" = "$(readlink in/Ordner/verweis)" ]; }
# <bezeichnung> <archiv> <erwarteter name>: muss den Ordner genau wiedergeben
one() { run "$2"*; out=$("$tool" expand "x/$(basename "$2")"); case "$out" in *"DONE "*"/$3") same in/Ordner "x/$3" && [ -x "x/$3/lauf.sh" -o "$1" = dos ] && [ -z "$(ls -A x | grep '^\.')" ] && target "x/$3" && ok || no "$1: Inhalt" ;; *) no "$1: $(echo "$out" | tail -1)" ;; esac; }
cd in
zip -qry ../a/mac.zip Ordner; tar -cf ../a/t.tar Ordner; tar -czf ../a/t.tar.gz Ordner; tar -czf ../a/t.tgz Ordner; tar -cjf ../a/t.tar.bz2 Ordner; tar -cJf ../a/t.tar.xz Ordner; tar -cf - Ordner | xz -9 --format=lzma > ../a/t.tar.lzma
tar --zstd -cf ../a/t.tar.zst Ordner; tar --format cpio -cf ../a/t.cpio Ordner; tar --format cpio -czf ../a/t.cpgz Ordner
command -v 7zz > /dev/null && { 7zz a -bso0 -bsp0 -snl ../a/t.7z Ordner; 7zz a -bso0 -bsp0 -snl -v100k ../a/teile.7z Ordner; 7zz a -bso0 -bsp0 -snl -tzip -mm=LZMA ../a/lzma.zip Ordner; 7zz a -bso0 -bsp0 -snl -tzip -pgeheim -mem=AES256 ../a/aes.zip Ordner; 7zz a -bso0 -bsp0 -snl -pgeheim ../a/geheim.7z Ordner; }
zip -qry -P geheim ../a/pw.zip Ordner; zip -q ../a/zwei.zip eins.txt zwei.txt; gzip -c eins.txt > ../a/eins.txt.gz; xz -c eins.txt > ../a/eins.txt.xz; zstd -q -c eins.txt > ../a/eins.txt.zst; bzip2 -c eins.txt > ../a/eins.txt.bz2
cd ..
hdiutil makehybrid -quiet -iso -joliet -o a/cd.iso in/Ordner 2> /dev/null
for f in mac.zip t.tar t.tar.gz t.tgz t.tar.bz2 t.tar.xz t.tar.lzma t.tar.zst t.cpio t.cpgz; do one "$f" "a/$f" Ordner; done
command -v 7zz > /dev/null && { one 7z a/t.7z Ordner; one lzma-zip a/lzma.zip Ordner; }
rm -rf x; mkdir x; cp a/teile.7z.* x/; "$tool" expand x/teile.7z.001 | grep -q 'DONE .*/Ordner$' && same in/Ordner x/Ordner && ok || no "geteiltes 7z"
for f in eins.txt.gz eins.txt.xz eins.txt.zst eins.txt.bz2; do run "a/$f"; "$tool" expand "x/$f" > o; cmp -s in/eins.txt x/eins.txt && [ "$(stat -f %Lp x/eins.txt 2> /dev/null || stat -c %a x/eins.txt)" = 644 ] && ok || no "$f: $(tail -1 o)"; done
# mehrere Einträge: ein Ordner mit dem Namen des Archivs; beim zweiten Mal "zwei 2"
run a/zwei.zip; "$tool" expand x/zwei.zip > o; "$tool" expand x/zwei.zip | grep -q '/zwei 2$' && cmp -s in/eins.txt x/zwei/eins.txt && [ -f "x/zwei 2/zwei.txt" ] && ok || no "zwei.zip: $(tail -1 o)"
run a/eins.txt.gz; cp in/eins.txt x/; "$tool" expand x/eins.txt.gz | grep -q '/eins 2.txt$' && ok || no "eins 2.txt"
# Kennwörter; die Verknüpfung in der AES-Datei kann libarchive nicht lesen, alles andere schon
cp -R in/Ordner ohne; rm ohne/verweis
for f in pw.zip aes.zip; do run "a/$f"; "$tool" expand "x/$f" | grep -q 'PASSWORD needed' && echo falsch | "$tool" -p expand "x/$f" | grep -q 'PASSWORD wrong' && echo geheim | "$tool" -p expand "x/$f" | grep -q DONE && rm -f x/Ordner/verweis && same ohne x/Ordner && [ "$(ls -A x | wc -l)" -eq 2 ] && ok || no "Kennwort $f"; done
run a/geheim.7z; "$tool" expand x/geheim.7z > o; grep -q -E 'ERROR encrypted|PASSWORD' o && [ "$(ls -A x | wc -l)" -eq 1 ] && ok || no "verschlüsseltes 7z: $(tail -1 o)"
run a/cd.iso; "$tool" expand x/cd.iso > o; [ -f x/cd/Tief/Grüße.txt ] && cmp -s in/Ordner/zufall.bin x/cd/zufall.bin && [ -w x/cd/zufall.bin ] && ok || no "iso: $(tail -1 o; ls x/cd)"
# Bösartiges und Kaputtes
python3 - <<'PY'
import io, tarfile, zipfile, struct
def add(t, name, data=b'x', **k):
    i=tarfile.TarInfo(name); i.size=len(data)
    for a,b in k.items(): setattr(i,a,b)
    t.addfile(i, io.BytesIO(data) if i.isreg() else None)
t=tarfile.open('a/boese.tar','w'); add(t,'gut.txt'); add(t,'../draussen'); add(t,'/tmp/clokeos-boese'); add(t,'a/../../draussen2')
add(t,'l',b'',type=tarfile.SYMTYPE,linkname='/tmp'); add(t,'l/clokeos-boese'); add(t,'suid',mode=0o6777); add(t,'geraet',b'',type=tarfile.CHRTYPE,devmajor=1,devminor=3)
add(t,'h',b'',type=tarfile.LNKTYPE,linkname='../../in/eins.txt'); t.close()
z=zipfile.ZipFile('a/dos.zip','w')
n='Übergröße.txt'.encode('cp437'); z.writestr('AAAAAAAAAAAAA', b'dos\n'); z.writestr('__MACOSX/._x', b'x'); z.writestr('b/._y', b'x'); z.close()
d=open('a/dos.zip','rb').read(); assert len(n)==13; open('a/dos.zip','wb').write(d.replace(b'A'*13,n))
d=open('a/mac.zip','rb').read(); open('a/kaputt.zip','wb').write(d[:20000]); d=open('a/t.tar.gz','rb').read(); open('a/kaputt.tar.gz','wb').write(d[:len(d)//2]); open('a/text.zip','w').write('das ist kein Archiv\n'*50)
PY
rm -f /tmp/clokeos-boese; run a/boese.tar; "$tool" expand x/boese.tar > o; { [ ! -e draussen ] && [ ! -e draussen2 ] && [ ! -e x/draussen ] && [ ! -e x/draussen2 ] && [ ! -e /tmp/clokeos-boese ] && [ "$(cat in/eins.txt)" = eins ]; } && ok || no "Ausbruch: $(tail -1 o)"
f=x/boese/suid; [ ! -e "$f" ] || [ ! -u "$f" ] && ok || no setuid
run a/dos.zip; "$tool" expand x/dos.zip > o; [ "$(cat x/Übergröße.txt 2> /dev/null)" = dos ] && ok || no "DOS-Name: $(tail -1 o; ls x)"
for f in kaputt.zip kaputt.tar.gz text.zip; do run "a/$f"; "$tool" expand "x/$f" > o; grep -q '^ERROR' o && [ "$(ls -A x | wc -l)" -eq 1 ] && ok || no "$f: $(tail -1 o; ls -A x)"; done
# Abbrechen hinterlässt nichts
rm -rf x; mkdir x; head -c 40000000 /dev/urandom | bzip2 -1 > x/gross.bin.bz2; "$tool" expand x/gross.bin.bz2 > o & p=$!; sleep .3; kill -TERM $p; wait $p; grep -q 'ERROR stopped' o && [ "$(ls -A x | wc -l)" -eq 1 ] && ok || no "Abbruch: $(tail -1 o; ls -A x)"
# Packen und wieder auspacken
rm -rf x; mkdir x; "$tool" compress Ordner "$PWD/in/Ordner" > o; mv in/Ordner.zip x/ && "$tool" expand x/Ordner.zip > /dev/null && same in/Ordner x/Ordner && [ -L x/Ordner/verweis ] && [ -x x/Ordner/lauf.sh ] && ok || no "Packen: $(tail -1 o)"
command -v unzip > /dev/null && { rm -rf y; mkdir y; unzip -q -d y x/Ordner.zip && [ -f y/Ordner/zufall.bin ] && ok || no "unzip liest es nicht"; }
"$tool" compress Archiv "$PWD/in/eins.txt" "$PWD/in/Ordner/Tief/Grüße.txt" > o; "$tool" list in/Archiv.zip | tr '\n' ' ' | grep -q 'eins.txt Grüße.txt' && ok || no "Auswahl: $(tail -1 o; "$tool" list in/Archiv.zip)"
if [ -n "$src" ]; then
  for f in rar rar_unicode rar5_compressed rar5_stored cab_1 cab_3 lha_lh5 zip_ppmd8 zip_lzma 7zip_ppmd; do u=$(ls "$src"/libarchive/test/test_read_format_$f.*.uu 2> /dev/null | head -1); [ -n "$u" ] || { echo "ohne Beispiel: $f"; continue; }
    rm -rf x; mkdir x; e=${u%.uu}; uudecode -p "$u" > "x/$(basename "$e")"; "$tool" expand "x/$(basename "$e")" > o; grep -q DONE o && ok || no "$f: $(tail -1 o)"; done
fi
[ -z "$(ls -A heim/Downloads)" ] || no "in Downloads gelandet: $(ls heim/Downloads | tr '\n' ' ')"
echo "bestanden $good, Fehler $bad"
[ "$bad" -eq 0 ]
