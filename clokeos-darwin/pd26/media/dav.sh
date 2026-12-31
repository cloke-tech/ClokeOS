#!/bin/bash
# media/dav.sh <dav1d|dav2d> [arch]: VideoLANs Decoder für AV1 und AV2 (BSD-2-Clause), unverändert, als statische Bibliothek für ffmpeg.sh.
# Ohne Meson: config.h und config.asm stehen hier, die Dateiliste liest das Skript aus src/meson.build.
#   CLOKEOS_MEDIA   Arbeitsordner, Ergebnis in dav-<arch>/ (mit .pc für pkg-config)
set -euo pipefail
n="$1" A="${2:-x86_64}"; work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; dl="${CLOKEOS_DOWNLOAD:-$HOME/ClokeOS-work/download}"
case $n in
  dav1d) v=1.5.4 sum=686616b7c69eb88d44459391ab25cac13b6647a3b288835c5784e71c1514a5c5 url=https://downloads.videolan.org/pub/videolan/dav1d/$v/dav1d-$v.tar.xz;;
  dav2d) v=0.0.1 sum=e3eec323c3b237bb15f0a44f149fd9cd644b5cf3a263df03cf79b753ea976dff url=https://code.videolan.org/videolan/dav2d/-/archive/$v/dav2d-$v.tar.bz2;;
  *) echo "dav.sh dav1d|dav2d [arch]" >&2; exit 64;;
esac
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
src="$dl/$n/$n-$v"; out="$work/dav-$A"; o="$work/build-$n-$A"
if [ ! -f "$src/meson.build" ]; then
  mkdir -p "$dl/$n"; curl -fsSL -o "$dl/$n/$(basename "$url")" "$url"
  echo "$sum  $dl/$n/$(basename "$url")" | shasum -a 256 -c - >/dev/null; tar -xf "$dl/$n/$(basename "$url")" -C "$dl/$n"
fi
mkdir -p "$o" "$out/lib/pkgconfig" "$out/include/$n"
case $A in arm64) min=11.0 arm=1 x86=0;; *) min=10.15 arm=0 x86=1;; esac
U=$(printf %s "$n" | tr a-z A-Z)
{ for d in CONFIG_8BPC CONFIG_16BPC HAVE_ASM TRIM_DSP_FUNCTIONS HAVE_CLOCK_GETTIME HAVE_SIGACTION HAVE_POSIX_MEMALIGN HAVE_DLSYM HAVE_SYS_TYPES_H HAVE_UNISTD_H \
    HAVE_PTHREAD_SETNAME_NP HAVE_C11_GENERIC HAVE_AS_ARCH_DIRECTIVE HAVE_AS_ARCHEXT_DOTPROD_DIRECTIVE HAVE_AS_ARCHEXT_I8MM_DIRECTIVE HAVE_DOTPROD HAVE_I8MM PREFIX; do echo "#define $d 1"; done
  for d in CONFIG_LOG HAVE_MEMALIGN HAVE_ALIGNED_ALLOC HAVE_IO_H HAVE_PTHREAD_NP_H HAVE_GETAUXVAL HAVE_ELF_AUX_INFO HAVE_PTHREAD_GETAFFINITY_NP HAVE_PTHREAD_SETAFFINITY_NP \
    HAVE_PTHREAD_SET_NAME_NP ENDIANNESS_BIG HAVE_AS_FUNC HAVE_AS_ARCHEXT_SVE_DIRECTIVE HAVE_AS_ARCHEXT_SVE2_DIRECTIVE HAVE_SVE HAVE_SVE2 ARCH_ARM ARCH_X86_32 ARCH_PPC64LE ARCH_RISCV \
    ARCH_RV32 ARCH_RV64 ARCH_LOONGARCH ARCH_LOONGARCH32 ARCH_LOONGARCH64; do echo "#define $d 0"; done
  echo "#define AS_ARCH_LEVEL armv8.2-a"; echo "#define ARCH_AARCH64 $arm"; echo "#define ARCH_X86 $x86"; echo "#define ARCH_X86_64 $x86"; } > "$o/config.h"
printf '%%define private_prefix %s\n%%define ARCH_X86_64 1\n%%define ARCH_X86_32 0\n%%define PIC 1\n%%define PREFIX 1\n%%define FORCE_VEX_ENCODING 0\n%%define STACK_ALIGNMENT 16\n' "$n" > "$o/config.asm"
echo "#define ${U}_VERSION \"$v\"" > "$o/vcs_version.h"
cc="$(xcrun --find clang) -arch $A -isysroot $(xcrun --show-sdk-path) -mmacosx-version-min=$min -std=c99 -O3 -DNDEBUG -fomit-frame-pointer -ffast-math -fno-stack-check -fvisibility=hidden -w -I$o -I$src -I$src/include -I$src/include/$n -I$src/src"
# Dateien wie in meson.build: allgemeine einmal, *_tmpl.c je Farbtiefe, dazu der Assembler der Architektur
{ awk '/files\(/{on=1} on&&/^\)/{exit} on' "$src/src/meson.build" | grep -o "'[a-z0-9_]*\.c'" | tr -d "'" | while read -r f; do echo "$cc -c $src/src/$f -o $o/${f%.c}.o"; done
  for f in "$src"/src/*_tmpl.c; do b=$(basename "$f" .c); for d in 8 16; do echo "$cc -DBITDEPTH=$d -c $f -o $o/$b$d.o"; done; done
  if [ $arm = 1 ]; then
    echo "$cc -c $src/src/arm/cpu.c -o $o/cpu_arm.o"
    grep -o "'arm/64/[a-z0-9_]*\.S'" "$src/src/meson.build" | tr -d "'" | sort -u | grep -v _sve | while read -r f; do echo "$cc -c $src/src/$f -o $o/$(basename "$f" .S)_S.o"; done
  else
    echo "$cc -c $src/src/x86/cpu.c -o $o/cpu_x86.o"
    grep -o "'x86/[a-z0-9_]*\.asm'" "$src/src/meson.build" | tr -d "'" | sort -u | while read -r f; do echo "nasm -f macho64 -I$src/src/ -I$o/ $src/src/$f -o $o/$(basename "$f" .asm)_a.o"; done
  fi; } | tr '\n' '\0' | xargs -0 -P "${JOBS:-6}" -n 1 sh -c 2> "$o/make.log" || { tail -20 "$o/make.log" >&2; exit 1; }
rm -f "$out/lib/lib$n.a"; ar crs "$out/lib/lib$n.a" "$o"/*.o 2>/dev/null; cp "$src/include/$n"/*.h "$out/include/$n/"; cp "$src/COPYING" "$out/$n-COPYING"
printf 'Name: %s\nDescription: %s\nVersion: %s\nLibs: -L%s/lib -l%s\nCflags: -I%s/include\n' $n $n $v "$out" $n "$out" > "$out/lib/pkgconfig/$n.pc"
echo "$n $v $A: $(ls "$o"/*.o | wc -l | tr -d ' ') Teile, $(du -sh "$out/lib/lib$n.a" | cut -f1)"
