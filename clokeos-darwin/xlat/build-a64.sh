#!/bin/bash
# Baut a64run (arm64-Mach-O auf x86_64) und die arm64-Testprogramme.
#
#   xlat/build-a64.sh [Ausgabeordner]         Ziel: x86_64, Darwin 20 (gelinkt gegen die libSystem des x86_64-Images wie tux/build.sh)
#   A64_HOST=1 xlat/build-a64.sh [Ordner]     dasselbe, aber gegen die libSystem des Mac (nur zum schnellen Ausprobieren unter Rosetta)
#
# CPU-Kern (A64_CORE):
#   stela    Standard: Stelas ARM64->x86_64-Übersetzer (xlat/build-stela.sh; braucht rustup mit Rust 1.99.1, holt stambha in festem Stand)
#   unicorn  Unicorn (GPL-2.0) als Quellbaum in $WORK/download/unicorn/src (git clone --branch 2.1.4 unicorn-engine/unicorn); es wird
#            nur der AArch64-Kern gebaut, nach $WORK/download/unicorn/build-x86_64-a64 (danach löschen)
# A64_LIBS überschreibt den Ordner mit der libSystem.B.dylib des x86_64-Zielimages.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
export CLOKEOS_ARCH=x86_64 CLOKEOS_FLAVOR=desktop
source "$here/config.sh"
out="${1:-$WORK/out/xlat-a64}"
mkdir -p "$out"
sdk="$(xcrun --show-sdk-path)"
core="${A64_CORE:-stela}"
if [ "$core" = unicorn ]; then
uni="$WORK/download/unicorn"
[ -d "$uni/src" ] || { echo "Unicorn-Quellen fehlen: $uni/src" >&2; exit 1; }
b="${A64_UNICORN_BUILD:-$uni/build-x86_64-a64}"
if [ ! -f "$b/libunicorn-static.a" ]; then
  mkdir -p "$b"
  # Unicorn wählt das TCG-Backend nach dem Standardziel des Compilers (-dM -E), nicht nach CMAKE_OSX_ARCHITECTURES: auf einem arm64-Mac
  # gäbe das einen arm64-Code-Generator in einer x86_64-Bibliothek (Absturz im ersten Block). Deshalb ein Compiler-Wrapper mit festem Ziel.
  printf '#!/bin/sh\nexec /usr/bin/cc -target x86_64-apple-macos11.0 "$@"\n' > "$b/cc-x86_64"; chmod +x "$b/cc-x86_64"
  (cd "$b" && cmake "$uni/src" -DCMAKE_C_COMPILER="$b/cc-x86_64" -DCMAKE_BUILD_TYPE=Release -DUNICORN_ARCH="aarch64" -DBUILD_SHARED_LIBS=OFF \
    -DUNICORN_BUILD_TESTS=OFF -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 \
    -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_C_FLAGS=-fno-stack-check >/dev/null && make -j6 unicorn >/dev/null)
fi
  inc=(-I"$uni/src/include"); src=(a64run.c)
  lib=("$b/libunicorn-static.a" "$b/libaarch64-softmmu.a" "$b/libunicorn-common.a")
else
  "$here/xlat/build-stela.sh" "$out"
  inc=(-DA64_STELA -mcx16); src=(a64run.c ucstela.c); lib=("$out/libclokestela.a")
fi
cd "$here/xlat"
libs="${A64_LIBS:-$WORK/sysroot/tools-x86_64-${PD_SHA256:0:12}}"
if [ -n "${A64_HOST:-}" ]; then
  # Stela: die Gastfenster beginnen bei 8 GiB. Unter Rosetta liegt ein normal gelinktes Programm samt Laufzeit dazwischen, deshalb höher linken.
  [ "$core" = unicorn ] || lib+=(-Wl,-image_base,0x900000000 -Wl,-no_pie)
  clang -target x86_64-apple-macos11.0 -isysroot "$sdk" -O2 -Wall "${inc[@]}" -o "$out/a64run" "${src[@]}" "${lib[@]}"
else
  [ -f "$libs/libSystem.B.dylib" ] || { echo "Keine libSystem aus dem x86_64-Image: zuerst tux/build.sh x86_64 laufen lassen." >&2; exit 1; }
  clang -target x86_64-apple-macos11.0 -isysroot "$sdk" -O2 -Wall -fno-stack-check -nostdlib \
    -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains "${inc[@]}" -o "$out/a64run" "${src[@]}" "${lib[@]}" "$libs/libSystem.B.dylib"
fi
# exec-Haken für x86_64-Hosts (derselbe Quelltext wie für arm64, Ziel hier /usr/bin/a64run)
if [ -z "${A64_HOST:-}" ]; then
  clang -target x86_64-apple-macos11.0 -isysroot "$sdk" -O1 -Wall -fno-stack-check -nostdlib -dynamiclib \
    -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains -o "$out/libxlat-exec.dylib" exechook.c "$libs/libSystem.B.dylib"
fi
# arm64-Testprogramme: freistehend (statisch) und dynamisch gegen die arm64-libSystem aus dem Image (xlat/xroot-a64.sh holt sie)
clang -target arm64-apple-macos11.0 -O2 -ffreestanding -fno-builtin -fno-stack-protector -nostdlib -static -Wl,-e,_start -o "$out/a64-sys" a64-sys.c
# Stela bildet Gastadressen 1:1 ab und das Gastfenster beginnt bei 8 GiB: statische (nicht verschiebbare) Testprogramme dorthin linken.
# Echte arm64-Mac-Programme sind immer verschiebbar (PIE), a64run lädt sie selbst ins Fenster.
[ "$core" = unicorn ] || clang -target arm64-apple-macos11.0 -O2 -ffreestanding -fno-builtin -fno-stack-protector -nostdlib -static -Wl,-e,_start \
  -Wl,-image_base,0x200000000 -o "$out/a64-sys" a64-sys.c
# Benchmark (freistehend; bei Stela wie a64-sys ins Gastfenster gelinkt)
base=(); [ "$core" = unicorn ] || base=(-Wl,-image_base,0x200000000)
clang -target arm64-apple-macos11.0 -O2 -fno-vectorize -fno-slp-vectorize -ffreestanding -fno-builtin -fno-stack-protector -nostdlib -static -Wl,-e,_start ${base[@]+"${base[@]}"} -o "$out/a64-bench" a64-bench.c
ar_="${A64_ROOT:-$WORK/a64root}/usr/lib"
if [ -f "$ar_/libSystem.B.dylib" ]; then
  # Gleitkomma/NEON und erzeugter Code
  for t in a64-fp a64-jit a64-trap a64-spawn; do
    clang -target arm64-apple-macos11.0 -isysroot "$sdk" -O1 -nostdlib -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains -Wl,-e,_main \
      -o "$out/$t" $t.c "$ar_/libSystem.B.dylib" "$ar_/libc++abi.dylib"
  done
  # Speicher (vm_allocate an fester Adresse, realloc) und Sperren unter Last; mit Apples Standard-Linkaufruf
  clang -target arm64-apple-macos11.0 -isysroot "$sdk" -O1 -o "$out/a64-vm" a64-vm.c
  clang -target arm64-apple-macos11.0 -isysroot "$sdk" -O1 -fblocks -o "$out/a64-lock" a64-lock.c
  # dispatch_sync auf umkämpften Warteschlangen (Workloops)
  clang -target arm64-apple-macos11.0 -isysroot "$sdk" -O1 -fblocks -o "$out/a64-wl" a64-wl.c
  for t in hello-dyn hello-spawn hello-sig hello-thr hello-cv hello-mtx hello-rw; do
    # die Tests gehören zu ucrun (x86_64); hello-spawn bekommt auch hier "x86_64" von uname -m, weil Programme des Systems nativ laufen; arm64-Kinder prüft a64-spawn
    # arm64 meldet eine Ganzzahl-Division durch 0 nicht (Ergebnis 0): die SIGFPE-Prüfung von hello-sig entfällt
    sed '/FPE nicht ausgel/d' $t.c > "$out/.$t.c"
    clang -target arm64-apple-macos11.0 -isysroot "$sdk" -O1 -nostdlib -Wl,-platform_version,macos,11.0,11.5 -Wl,-no_fixup_chains -Wl,-e,_main \
      -o "$out/a64-$t" "$out/.$t.c" "$ar_/libSystem.B.dylib" "$ar_/libc++abi.dylib"
    rm -f "$out/.$t.c"
  done
fi
file "$out"/*
