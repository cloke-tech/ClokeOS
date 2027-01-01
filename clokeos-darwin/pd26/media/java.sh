#!/bin/bash
# media/java.sh [arch]: was Blu-rays brauchen, deren Menüs Java-Programme sind (BD-J): libblurays Java-Klassen, aus derselben Quelle wie die
# Bibliothek, und eine kleine Laufzeit, mit jlink aus OpenJDK 17 geschnitten: nur die Module, die solche Menüs benutzen. Ergebnis in
# disc-<arch>/java. Java 17, weil die Sandbox für die Programme der Disc den SecurityManager braucht, den neuere Fassungen nicht mehr haben.
#   CLOKEOS_JDK             ein JDK 17 für diesen Mac (javac, jar, jlink)
#   CLOKEOS_JDK_<arch>      ein JDK 17 für macOS auf <arch>, daraus kommen die Module. Ohne es gibt es nur die Klassen, und der Player nimmt
#                           ein Java, das der Nutzer installiert hat
#   CLOKEOS_DOWNLOAD        Ordner der Quellarchive    CLOKEOS_MEDIA   Arbeitsordner
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; A="${1:-x86_64}"
work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; dl="${CLOKEOS_DOWNLOAD:-$HOME/ClokeOS-work/download}"; out="$work/disc-$A/java"
jdk="${CLOKEOS_JDK:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"; v=CLOKEOS_JDK_$A; of="${!v:-$dl/openjdk/$A/Contents/Home}"
src="$dl/libbluray/libbluray-1.5.0"; b="$work/build-disc-$A/java"
[ -x "$jdk/bin/javac" ] || { echo "Java: kein JDK 17 unter $jdk (CLOKEOS_JDK), Blu-rays mit Java-Menüs zeigen dann nur den Film" >&2; exit 0; }
mark="$( (cat "$0"; cat "$jdk/release" "$of/release" 2>/dev/null || true) | shasum -a 256 | cut -c1-16)"; [ "$(cat "$out/mark" 2>/dev/null)" != "$mark" ] || exit 0
rm -rf "$b" "$out"; mkdir -p "$b/classes" "$b/src" "$out"

# Die Klassen, wie libblurays eigener Bau mit Java 17 sie übersetzt. Eine Änderung: Das Programm einer Disc bekommt keinen Zugang zum Netz
cp -R "$src/src/libbluray/bdj/"{java,java-j2se,java-build-support} "$b/src/"; cp -R "$src/contrib/asm/src" "$b/src/asm"
n="$b/src/java/org/videolan/Libbluray.java"; [ "$(grep -c '"bluray.network.connected", "YES"' "$n")" = 1 ]
sed -i '' 's/"bluray.network.connected", "YES"/"bluray.network.connected", "NO"/' "$n"
cd "$b/src"; o=(-d "$b/classes" -g:none -source 7 -target 7 -XDignore.symbol.file -Xlint:-options -Xlint:-deprecation -nowarn)
find asm -name '*.java' | sort > "$b/asm.txt"; find java java-j2se java-build-support -name '*.java' | sort > "$b/bdj.txt"
"$jdk/bin/javac" "${o[@]}" @"$b/asm.txt" 2>&1 | grep -v '^Note' || true
"$jdk/bin/javac" "${o[@]}" -cp "$b/classes" -sourcepath java:java-j2se:java-build-support @"$b/bdj.txt" 2>&1 | grep -v '^Note' || true
cd "$b/classes"; rm -f sun/awt/CausedFocusEvent*.class java/awt/event/FocusEvent*.class         # nur zum Übersetzen da
find . -type f ! -path './java/awt/*' ! -path './sun/*' | sort > "$b/main.txt"; find . -type f \( -path './java/awt/*' -o -path './sun/*' \) | sort > "$b/awt.txt"
[ "$(wc -l < "$b/main.txt")" -gt 700 ] && [ "$(wc -l < "$b/awt.txt")" -gt 20 ]
d=(--date=2026-01-01T00:00:00Z); "$jdk/bin/jar" cf /dev/null "${d[@]}" -C "$b" main.txt 2>/dev/null || d=()
"$jdk/bin/jar" cf "$out/libbluray-j2se-1.5.0.jar" ${d[@]+"${d[@]}"} @"$b/main.txt"
"$jdk/bin/jar" cf "$out/libbluray-awt-j2se-1.5.0.jar" ${d[@]+"${d[@]}"} @"$b/awt.txt"

if [ -d "$of/jmods" ]; then
  "$jdk/bin/jlink" --module-path "$of/jmods" --add-modules java.base,java.desktop,java.xml,java.rmi,java.logging,java.naming,java.prefs,jdk.unsupported,jdk.crypto.ec \
    --strip-java-debug-attributes --no-man-pages --no-header-files --compress=2 --output "$out/Java"
  for f in "$out"/Java/lib/*.dylib "$out"/Java/lib/server/*.dylib; do [ "$(lipo -archs "$f")" = "$A" ]; done
  rm -rf "$out/Java/bin"                # der Player lädt die Laufzeit als Bibliothek, gestartet wird sie nie
  chmod -R u+w "$out/Java"
else
  echo "Java: kein JDK 17 für $A unter $of, Blu-rays mit Java-Menüs brauchen dort ein Java des Nutzers"
fi
echo "$mark" > "$out/mark"
echo "Java $A: $(ls "$out" | tr '\n' ' ')$(du -sh "$out" | cut -f1)"
