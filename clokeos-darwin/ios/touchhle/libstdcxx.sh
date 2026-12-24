#!/bin/bash
# libstdc++.6.0.9.dylib für 32-Bit-iOS-Programme (armv6, armv7) aus den Quellen: GCC 4.2.1 mit den Patches, die Apple für diese
# Bibliothek veröffentlicht hat (apple-oss-distributions/libstdcxx). Ersetzt die Datei aus Apples SDK, die touchHLE beilegt.
#
#   ios/touchhle/libstdcxx.sh <libstdcxx-Quellen> <iOS-3-SDK> <libgcc_s.1.dylib> <ausgabe.dylib>
set -euo pipefail
Q="$(cd "$1" && pwd)"; S="$2"; gcc="$3"; out="$4"
o="$(mktemp -d)"; [ -n "${CLOKEOS_KEEP:-}" ] && echo "$o" || trap 'rm -rf "$o"' EXIT
mkdir -p "$o/src" "$o/lib" "$o/unwind"
tar -xjf "$Q/gcc-4.2.1.tar.bz2" -C "$o/src" --strip-components 1 'gcc-4.2.1/libstdc++-v3' 'gcc-4.2.1/config*' 'gcc-4.2.1/lt*' 'gcc-4.2.1/install-sh' \
  'gcc-4.2.1/mkinstalldirs' 'gcc-4.2.1/missing' 'gcc-4.2.1/move-if-change' 'gcc-4.2.1/include' 'gcc-4.2.1/libiberty' 'gcc-4.2.1/gcc/unwind*' \
  'gcc-4.2.1/gcc/gthr*' 'gcc-4.2.1/gcc/version.c' 'gcc-4.2.1/gcc/BASE-VER' 'gcc-4.2.1/gcc/DATESTAMP'
for p in typeinfo-abi keymgr abi-stdio-filebuf abi-setfill emergency-buffer-reduction string_compare stl_tree_system_header \
         vector_copy_no_alloc stdexcept_vis align-natural-abi; do
  # Abschnitte für ChangeLog passen nicht zu GCCs Fassung und ändern nichts am Code
  awk '/^diff /{w=($0 !~ /ChangeLog/)} /^diff /||w!=0||!d{if(w!=0||!d)print} /^diff /{d=1}' "$Q/patches-4.2.1/$p.patch" | patch -d "$o/src" -p0 -N -s
done
# clang nimmt die Erklärung wörtlich: gleiche Parameter wie in eh_call.cc
sed -i '' 's/void __cxa_call_terminate (void\*)/void __cxa_call_terminate (_Unwind_Exception*)/' "$o/src/libstdc++-v3/libsupc++/unwind-cxx.h"
cp "$o/src/gcc/unwind-generic.h" "$o/unwind/unwind.h"
cp "$gcc" "$o/lib/libgcc_s.1.dylib"
# clang kennzeichnet optimierte Schablonen als „darf versteckt werden", der Linker exportiert sie dann nicht; mit GCC gebaute Programme
# suchen sie aber in der Bibliothek (string::_S_construct). Darum über Assembler, ohne diese Kennzeichnung.
cat > "$o/c++" <<'X'
#!/bin/bash
out=; src=; prev=; c=0; a=()   # libtool ruft auch ohne -o auf: dann heißt das Ergebnis wie die Quelle
for x in "$@"; do
  if [ "$prev" = -o ]; then out="$x"; elif [ "$x" = -c ]; then c=1; a+=(-S); elif [ "$x" != -o ]; then a+=("$x"); fi
  case "$x" in *.cc|*.C|*.cpp) src="$x" ;; esac; prev="$x"
done
if [ $c = 0 ] || [ -z "$src" ] || [[ " $* " = *" -S "* ]]; then exec xcrun clang++ "$@"; fi
[ -n "$out" ] || { out="$(basename "$src")"; out="${out%.*}.o"; }
xcrun clang++ "${a[@]}" -o "$out.s" && sed -i '' 's/\.weak_def_can_be_hidden/.weak_definition/' "$out.s" && xcrun clang++ $CLK_AS -c "$out.s" -o "$out"
e=$?; rm -f "$out.s"; exit $e
X
chmod 755 "$o/c++"
one() {
  local a=$1 b="$o/$1/arm-apple-darwin9/libstdc++-v3" F
  mkdir -p "$b"; cd "$b"
  F="-arch $a --target=arm-apple-ios3.0 -isysroot $S -B$S/usr/bin -mlinker-version=253 -nodefaultlibs -fno-stack-protector -w -Wno-implicit-function-declaration -Wno-implicit-int -Wno-int-conversion -Wno-return-type"
  export CLK_AS="-arch $a --target=arm-apple-ios3.0"
  CC="xcrun clang $F" CXX="$o/c++ $F -std=gnu++98 -nostdinc++" AR=ar RANLIB=ranlib LD="$S/usr/bin/ld" LIBS="-lSystem -L$o/lib -lgcc_s.1" \
    /bin/bash "$o/src/libstdc++-v3/configure" --build=i686-apple-darwin9 --host=arm-apple-darwin9 --with-cross-host=i686-apple-darwin9 \
    --disable-multilib --disable-nls --enable-shared --disable-libstdcxx-pch
  make -j4 -C include
  # Schalter für GCC-Eigenheiten: __block als Name, Zugriffe auf private Namen. Ohne Einbinden,
  # damit auch die kleinen Methoden der Schablonen ausgegeben werden.
  F="-g0 -Os -fno-inline -I$o/unwind -fno-blocks -fno-access-control"
  make -j4 -C libsupc++ CXXFLAGS="$F" CFLAGS="-g0 -O2 -I$o/unwind"
  make -k -j4 -C src CXXFLAGS="$F" || true
  # Rest: Dateien, deren Schablonen clang erst beim Gebrauch prüfen darf. Nicht für alle, sonst fehlen Methoden.
  # Das Linken mit libtool scheitert; gelinkt wird hier selbst.
  make -k -j4 -C src CXXFLAGS="$F -fdelayed-template-parsing" || true
  local n; for n in "$o"/src/libstdc++-v3/src/*-inst.cc; do [ -f "src/.libs/$(basename "$n" .cc).o" ]; done
  # Ziel 4.0: siehe libgcc.sh
  "$S/usr/bin/ld" -arch $a -iphoneos_version_min 4.0 -dylib -syslibroot "$S" -install_name /usr/lib/libstdc++.6.dylib -current_version 7.9 \
    -compatibility_version 7 -undefined dynamic_lookup -o "$o/$a.dylib" "$S/usr/lib/dylib1.o" src/.libs/*.o libsupc++/*.o "$o/lib/libgcc_s.1.dylib" -lSystem
}
for a in armv6 armv7; do (set -e; one $a) > "$o/$a.log" 2>&1 & done
wait
for a in armv6 armv7; do [ -f "$o/$a.dylib" ] || { grep -E 'error|ld:' "$o/$a.log" | head -20 >&2; tail -5 "$o/$a.log" >&2; exit 1; }; done
"$S/usr/bin/lipo" -create "$o/armv6.dylib" "$o/armv7.dylib" -output "$out"
