#!/bin/bash
# libgcc_s.1.dylib für 32-Bit-iOS-Programme (armv6, armv7) aus LLVMs Quellen: Rechenhilfen (compiler-rt builtins) und die
# SjLj-Ausnahmen (libunwind). Ersetzt die Datei aus Apples SDK, die touchHLE beilegt.
#
#   ios/touchhle/libgcc.sh <llvm-project> <iOS-3-SDK> <ausgabe.dylib>
set -euo pipefail
B="$(cd "$1/compiler-rt/lib/builtins" && pwd)"; U="$(cd "$1/libunwind" && pwd)"; S="$2"; out="$3"
o="$(mktemp -d)"; trap 'rm -rf "$o"' EXIT
mkdir -p "$o/inc/System" "$o/inc/libkern"
echo 'void sys_icache_invalidate(void *start, unsigned long len);' > "$o/inc/libkern/OSCacheControl.h"
# je Thread ein Zeiger auf die oberste Funktion mit Ausnahmebehandlung: hier über pthread statt über Apples feste Plätze
cat > "$o/inc/System/pthread_machdep.h" <<'X'
#include <pthread.h>
#define __PTK_LIBC_DYLD_Unwind_SjLj_Key 0
static pthread_key_t clk_key;
static pthread_once_t clk_once = PTHREAD_ONCE_INIT;
static void clk_init(void) { pthread_key_create(&clk_key, 0); }
#define _pthread_getspecific_direct(k) (pthread_once(&clk_once, clk_init), pthread_getspecific(clk_key))
#define _pthread_setspecific_direct(k, v) (pthread_once(&clk_once, clk_init), pthread_setspecific(clk_key, v))
X
# Tabellen für DWARF-Ausnahmen gibt es bei SjLj nicht: anmelden ist ohne Wirkung, suchen findet nichts
cat > "$o/frames.c" <<'X'
#define LEER(n) void n(void) {}
LEER(__register_frame) LEER(__register_frame_info) LEER(__register_frame_info_bases) LEER(__register_frame_info_table)
LEER(__register_frame_info_table_bases) LEER(__register_frame_table)
#define NULLP(n) void *n(void) { return 0; }
NULLP(__deregister_frame) NULLP(__deregister_frame_info) NULLP(__deregister_frame_info_bases) NULLP(_Unwind_Find_FDE) NULLP(_Unwind_FindEnclosingFunction)
int _Unwind_Backtrace(void) { return 5; /* _URC_END_OF_STACK */ }
X
# __gcc_personality_sj0 (Aufräumen in C) kommt aus compiler-rt; Rechnen mit double und float in Ganzzahlregistern, wie bei iOS üblich
F=(--target=arm-apple-ios3.0 -isysroot "$S" -I"$o/inc" -I"$U/include" -I"$B" -Os -fno-stack-protector -fno-builtin -fomit-frame-pointer -w
   -D_LIBUNWIND_BUILD_SJLJ_APIS -D_LIBUNWIND_IS_NATIVE_ONLY -DNDEBUG)
C="absvdi2 absvsi2 adddf3 addsf3 addvdi3 addvsi3 ashldi3 ashrdi3 bswapdi2 bswapsi2 clear_cache clzdi2 clzsi2 cmpdi2 comparedf2 comparesf2 ctzdi2 ctzsi2
  divdc3 divdf3 divdi3 divmoddi4 divmodsi4 divsc3 divsf3 divsi3 enable_execute_stack extendsfdf2 ffsdi2 ffssi2 fixdfdi fixdfsi fixsfdi fixsfsi fixunsdfdi
  fixunsdfsi fixunssfdi fixunssfsi floatdidf floatdisf floatsidf floatsisf floatundidf floatundisf floatunsidf floatunsisf fp_mode int_util gcc_personality_v0
  lshrdi3 moddi3 modsi3 muldc3 muldf3 muldi3 mulsc3 mulsf3 mulvdi3 mulvsi3 negdf2 negdi2 negsf2 negvdi2 negvsi2 paritydi2 paritysi2 popcountdi2
  popcountsi2 powidf2 powisf2 subdf3 subsf3 subvdi3 subvsi3 truncdfsf2 ucmpdi2 udivdi3 udivmoddi4 udivmodsi4 udivsi3 umoddi3 umodsi3"
for a in armv6 armv7; do
  mkdir "$o/$a"; objs=()
  for c in $C; do objs+=("$o/$a/$c.o"); xcrun clang -arch $a "${F[@]}" -c "$B/$c.c" -o "$o/$a/$c.o" & done
  for f in "$B"/arm/*vfp.S "$B"/arm/{save,restore}_vfp_d8_d15_regs.S "$B"/arm/switch{8,16,32,u8}.S; do
    n="arm-$(basename "$f" .S)"; objs+=("$o/$a/$n.o"); xcrun clang -arch $a -marm "${F[@]}" -c "$f" -o "$o/$a/$n.o" &
  done
  objs+=("$o/$a/sjlj.o"); xcrun clang -arch $a "${F[@]}" -c "$U/src/Unwind-sjlj.c" -o "$o/$a/sjlj.o" &
  objs+=("$o/$a/frames.o"); xcrun clang -arch $a "${F[@]}" -c "$o/frames.c" -o "$o/$a/frames.o" &
  wait
  # der Linker aus dem quelloffenen SDK: Apples heutiger kann armv6 nicht mehr
  # Ziel 4.0 wegen der neueren Umsetzungstabellen (LC_DYLD_INFO): ältere verschiebt touchHLE nicht
  "$S/usr/bin/ld" -arch $a -iphoneos_version_min 4.0 -dylib -syslibroot "$S" -install_name /usr/lib/libgcc_s.1.dylib -current_version 1 \
    -compatibility_version 1 -undefined dynamic_lookup -o "$o/$a.dylib" "$S/usr/lib/dylib1.o" "${objs[@]}" -lSystem
done
"$S/usr/bin/lipo" -create "$o/armv6.dylib" "$o/armv7.dylib" -output "$out"
