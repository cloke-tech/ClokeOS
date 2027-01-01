#!/bin/bash
# Mac-Programme auf PureDarwin 26.5 (docs/pd26.md, "Mac programs"): was Homebrew, seine Bottles und
# Mac-Programme vom System erwarten und PD 26.5 nicht hat, in ein Image schreiben (VM aus).
#
#   pd26/macsys.sh <basis.img> <ziel.img>
#
# <basis.img> ist das unveränderte PureDarwin-Image (daraus kommen libSystem, libdyld, libffi.a), <ziel.img>
# das ClokeOS-Image, in das geschrieben wird.
#   - libclokeos_compat + libSystem.B.dylib, die sie re-exportiert (libcompat/build.sh gegen PD 26.5s
#     libSystem): fgetattrlist usw. für Homebrews Portable Ruby und Bottles; libffi.dylib für Rubys fiddle
#   - git-remote-https: PD 26.5s SystemConfiguration fehlt SCDynamicStoreCopyProxies, git bricht bei jedem
#     https-Klon ab. Das Original heißt git-remote-http.real, davor ein Skript mit libscproxy.dylib
#   - /usr/bin/flock: Homebrews Sperren (lock.sh) brauchen flock, lockf, ruby oder python
#   - macOS-Pfade: auf dem Mac liegen die Werkzeuge in /usr/bin und /usr/sbin, auf PD 26.5 fast alle nur in
#     /bin. Homebrew (und Skripte vom Mac) rufen /usr/bin/curl, /usr/bin/stat, /usr/sbin/sysctl usw. fest
#     verdrahtet auf. Für jedes Programm aus /bin, das in /usr/bin fehlt, ein Link dorthin.
#   - /usr/bin/codesign: Homebrew signiert auf Intel umgeschriebene Bottles neu; PDs Kern prüft keine Signaturen,
#     der Ersatz (pd26/macsys/codesign) meldet sie als gültig
#   - Command Line Tools: Homebrew verlangt auf Intel /Library/Developer/CommandLineTools/usr/bin/clang, dort ein Link
#     auf PDs clang
#   - PATH mit /usr/local/bin vorn (wie /etc/paths auf dem Mac), in /etc/profile und /etc/zshenv
#   - /Applications (Casks legen Programme dorthin), Gruppe staff beschreibbar
set -euo pipefail
export LC_ALL=C   # sort und comm mit derselben Ordnung
here="$(cd "$(dirname "$0")" && pwd)"
top="$(dirname "$here")"
source "$top/config.sh" >/dev/null
base="$1" img="$2"
st="${CLOKEOS_PD26_STAGE:-$HOME/ClokeOS-work/pd26/stage}/macsys"
rm -rf "$st"; mkdir -p "$st"

read -r s _ < <(gpt_part "$base" "$GUID_LINUX_FS"); bfs="$base?offset=$((s * 512))"
read -r s _ < <(gpt_part "$img" "$GUID_LINUX_FS"); ifs="$img?offset=$((s * 512))"

echo "libcompat"
A="${CLOKEOS_ARCH:-x86_64}"; MINV=10.15; [ "$A" = arm64 ] && MINV=11.0
CLOKEOS_ARCH=$A "$top/libcompat/build.sh" "$st/root" "$base" 2>&1 | grep -v -E "warning|^ld: " | tail -1

cc() { xcrun clang -arch $A -mmacosx-version-min=$MINV -O2 "$@"; }
cc -dynamiclib -install_name /usr/lib/clokeos/libscproxy.dylib -framework CoreFoundation \
  -o "$st/libscproxy.dylib" "$here/macsys/scproxy.c"
cc -o "$st/flock" "$here/macsys/flock.c"
# open (PD hat keins; Fundus öffnet Dateien darüber), .dmg auspacken (dmg/dmg.c), .pkg installieren (macapps/pkginstall.c), Archive
# (archive/archive.c mit libarchive aus nixpkgs)
cc -fobjc-arc -Wno-deprecated-declarations -Wno-unguarded-availability-new -I"$here/include" -I"$here/glass" -include "$here/include/pdprivate.h" \
  -o "$st/open" "$here"/macsys/{open,OpenPanel}.m -Wl,-force_load,"$(dirname "$st")/CLGlass.a" "$(dirname "$st")/chkstk.o" -framework AppKit -framework Foundation
cc -std=gnu11 -o "$st/clokeos-dmg" "$top/dmg/dmg.c"
# Datenträger auswerfen und einhängen, setuid root: liegt in einem eigenen Baum, damit inject.sh das Recht mitnimmt
mkdir -p "$st/su"
cc -std=gnu11 -Wall -fno-stack-check -Wl,-sectcreate,__RESTRICT,__restrict,/dev/null -o "$st/su/clokeos-volume" "$here/macsys/volume.c" -framework DiskArbitration -framework CoreFoundation -framework IOKit
chmod 4755 "$st/su/clokeos-volume"
# eingelegte Discs: Liste für Fundus und Player, Start des Players
cc -std=gnu11 -Wall -fno-stack-check -o "$st/clokeos-discs" "$here/macsys/discs.c" -framework DiskArbitration -framework CoreFoundation
# Menüs der Mac-Programme in PDs Menüleiste (Gegenstück: macapps/appkit/ws/WSMenu.m)
cc -fobjc-arc -o "$st/clokemenubridge" "$here/macsys/clokemenubridge.m" -framework Foundation
# CDs und .iso: der Treiber ist da, diskarbitrationd braucht dazu ein Programm, das sie erkennt
mkdir -p "$st/cd9660.fs/Contents/Resources"; cp "$here/macsys/cd9660.fs/Contents/Info.plist" "$st/cd9660.fs/Contents/"
cc -o "$st/cd9660.fs/Contents/Resources/cd9660.util" "$here/macsys/cd9660.util.c"
ar="$("$here/archive/libs.sh" "$A")"
cc -Wno-parentheses -I"$ar/include" -o "$st/clokeos-pkginstall" "$top/macapps/pkginstall.c" "$ar"/lib/lib{lzma,bz2}.a "$(dirname "$st")/chkstk.o" -lz
cc -std=gnu11 -I"$ar/include" -o "$st/clokeos-archive" "$here/archive/archive.c" "$ar"/lib/lib{archive,z,bz2,lzma,zstd}.a "$(dirname "$st")/chkstk.o" -framework CoreFoundation
# CoreFoundation.framework neu: PDs Datei leitet nur an libFoundation und libCoreFoundation weiter; dazu kommt
# ___NSDictionary0__struct, damit Programme mit Mindestsystem 11 und neuer laden (pd26/macsys/cfdict0.c)
cf=/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation
for f in /usr/lib/libFoundation.dylib /usr/lib/libCoreFoundation.dylib; do "$DEBUGFS" -R "dump $f $st/$(basename "$f")" "$bfs" >/dev/null 2>&1; done
cc -dynamiclib -install_name "$cf" -compatibility_version 150 -current_version 1338 -lobjc \
  -Wl,-reexport_library,"$st/libFoundation.dylib" -Wl,-reexport_library,"$st/libCoreFoundation.dylib" \
  -o "$st/CoreFoundation" "$here/macsys/cfdict0.c" 2>&1 | grep -v -E "warning|^ld: " || true
cat > "$st/git-remote-http" <<'SH'
#!/bin/sh
# ClokeOS: PureDarwin 26.5 fehlt SCDynamicStoreCopyProxies, libscproxy liefert es (pd26/macsys.sh).
# git-remote-https/ftp/ftps sind Links auf diese Datei, das Original heißt git-remote-http.real.
DYLD_INSERT_LIBRARIES=/usr/lib/clokeos/libscproxy.dylib exec /usr/libexec/git-core/git-remote-http.real "$@"
SH
chmod 755 "$st/git-remote-http"
# Original umbenennen (debugfs: neuer Name, alter weg; die Zahl der Links bleibt 1), nur beim ersten Mal
g=/usr/libexec/git-core
if ! "$DEBUGFS" -R "stat $g/git-remote-http.real" "$ifs" 2>/dev/null | grep -q Inode; then
  printf 'ln %s/git-remote-http %s/git-remote-http.real\nunlink %s/git-remote-http\n' "$g" "$g" "$g" > "$st/rename.debugfs"
  "$DEBUGFS" -w -f "$st/rename.debugfs" "$ifs" 2>&1 | grep -i -E "error|not found" || true
fi

# PATH wie macOS' /etc/paths: /usr/local/bin vorn (Homebrew auf x86_64); PD setzt ihn in /etc/profile (Login-Shells)
# und /etc/zshenv (alle anderen zsh)
pathfiles=()
for f in profile zshenv; do
  "$DEBUGFS" -R "dump /etc/$f $st/$f" "$bfs" >/dev/null 2>&1
  [ -s "$st/$f" ] || continue
  sed -i '' -e 's#/bin:/sbin:/usr/bin:/usr/sbin#/usr/local/bin:/bin:/sbin:/usr/bin:/usr/sbin#' "$st/$f"
  pathfiles+=("$st/$f=/etc/$f")
done
# zsh: compinit fragt sonst bei jedem Start nach "insecure directories", weil /usr/local/share dem Dienstbenutzer
# _homebrew gehört (wie auf dem Mac, wo es dem Benutzer gehört); -u nimmt sie ohne Frage
"$DEBUGFS" -R "dump /etc/zshrc $st/zshrc" "$bfs" >/dev/null 2>&1
if [ -s "$st/zshrc" ]; then
  sed -i '' -e 's/^compinit -d /compinit -u -d /' "$st/zshrc"
  pathfiles+=("$st/zshrc=/etc/zshrc")
fi

r="$st/root/usr/lib"
"$here/inject.sh" "$img" ${pathfiles[@]+"${pathfiles[@]}"} \
  "$r/libSystem.B.dylib=/usr/lib/libSystem.B.dylib" "$r/libffi.dylib=/usr/lib/libffi.dylib" \
  "$r/system/libclokeos_compat.dylib=/usr/lib/system/libclokeos_compat.dylib" \
  "$r/system/libdyld.dylib=/usr/lib/system/libdyld.dylib" \
  "$st/libscproxy.dylib=/usr/lib/clokeos/libscproxy.dylib" \
  "$st/git-remote-http=/usr/libexec/git-core/git-remote-http" \
  "$st/flock=/usr/bin/flock" "$here/macsys/codesign=/usr/bin/codesign" \
  "$here/macsys/clokeos-macapp=/usr/libexec/clokeos-macapp" "$st/CoreFoundation=$cf" \
  "$st/open=/usr/bin/open" "$st/clokeos-dmg=/usr/libexec/clokeos-dmg" "@$st/su=/usr/libexec" "$st/clokeos-pkginstall=/usr/sbin/clokeos-pkginstall" \
  "$st/cd9660.fs=/System/Library/Filesystems/cd9660.fs" "$st/clokeos-archive=/usr/libexec/clokeos-archive" "$ar/licenses=/usr/share/doc/clokeos-archive" \
  "$st/clokemenubridge=/usr/libexec/clokemenubridge" "$st/clokeos-discs=/usr/libexec/clokeos-discs" | tail -1

echo "macOS-Pfade"
names() { "$DEBUGFS" -R "ls -p $1" "$ifs" 2>/dev/null | awk -F/ 'NF > 5 && $6 != "." && $6 != ".." { print $6 }' | sort -u; }
names /bin > "$st/bin.txt"; names /usr/bin > "$st/usrbin.txt"; names /usr/sbin > "$st/usrsbin.txt"
cmds="$st/links.debugfs"; : > "$cmds"
comm -23 "$st/bin.txt" "$st/usrbin.txt" | while IFS= read -r n; do echo "symlink /usr/bin/$n ../../bin/$n"; done >> "$cmds"
for n in sysctl chown; do grep -qx "$n" "$st/usrsbin.txt" || echo "symlink /usr/sbin/$n ../../bin/$n"; done >> "$cmds"
for d in /Library/Developer /Library/Developer/CommandLineTools /Library/Developer/CommandLineTools/usr \
         /Library/Developer/CommandLineTools/usr/bin; do echo "mkdir $d"; done >> "$cmds"
echo "symlink /Library/Developer/CommandLineTools/usr/bin/clang /usr/bin/clang" >> "$cmds"
echo "mkdir /Applications" >> "$cmds"; echo "mkdir /Volumes" >> "$cmds"     # Fundus beobachtet /Volumes von Anfang an
echo "sif /Applications gid 20" >> "$cmds"
echo "sif /Applications mode 040775" >> "$cmds"
"$DEBUGFS" -w -f "$cmds" "$ifs" 2>&1 | grep -i -E "error|not found" | grep -v -E "^mkdir|File exists|^debugfs: (symlink|mkdir|sif) " || true
echo "geschrieben: $(grep -c symlink "$cmds") Links nach /usr/bin und /usr/sbin"
