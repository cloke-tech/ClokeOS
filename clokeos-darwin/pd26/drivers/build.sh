#!/bin/bash
# Treiberteile von ClokeOS außer dem Kernel (docs/pd26.md, "Drivers"): Treiberwächter, Startoptionen, cloke-graphics mit NVIDIA auf Wunsch,
# dazu die Firmware, die dem Basis-Image fehlt.
#   pd26/drivers/build.sh <stage>     danach in <stage>/inject.args die Paare für pd26/inject.sh (eins pro Zeile)
# elftrans, glibc und die Firmware kommen aus PureDarwins Quellbaum (parts.nix, gebaut in der Linux-VM von ../nix.sh) und werden je Stand unter
# ~/ClokeOS-work/out/pd26-parts aufgehoben. CLOKEOS_NO_PARTS=1 lässt sie weg: ohne VM, aber auch ohne WLAN und NVIDIA
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
st="$1" A="${CLOKEOS_ARCH:-x86_64}"
MINV=10.15; [ "$A" = arm64 ] && MINV=11.0
rm -rf "$st"; mkdir -p "$st"
mac() { xcrun clang -arch "$A" -mmacosx-version-min=$MINV "${@:2}" "$here/$1.c" -o "$st/$1"; }
mac cloke-drivers -Os -framework IOKit -framework CoreFoundation
mac cloke-bootargs -Os -framework IOKit -framework CoreFoundation
cat > "$st/inject.args" <<I
$st/cloke-drivers=/usr/libexec/cloke-drivers
$st/cloke-bootargs=/usr/libexec/cloke-bootargs
$here/cloke-graphics=/usr/bin/cloke-graphics
$here/org.puredarwin.pdkext.plist=/System/Library/LaunchDaemons/org.puredarwin.pdkext.plist
I

# Zusatztreiber und NVIDIAs Treiber gibt es nur für x86_64
if [ "$A" = x86_64 ] && [ -z "${CLOKEOS_NO_PARTS:-}" ]; then
  source "$here/../nix.sh"
  parts="$HOME/ClokeOS-work/out/pd26-parts/${pdmain:0:9}-$(shasum "$here/parts.nix" | cut -c1-8)"
  if [ ! -d "$parts" ]; then
    nix_tree
    nix_vm "nix build --impure -o clokeos-parts -f clokeos-pd26/drivers/parts.nix --argstr pd git+file://\$HOME/$nixpd"
    rm -rf "$parts.neu"; mkdir -p "$parts.neu"
    nix_vm "tar -C clokeos-parts/ -cf - ." | tar -C "$parts.neu" -xf -
    nix_vm "cd clokeos-parts/; find . -type f -print0 | xargs -0 sha256sum" | (cd "$parts.neu" && shasum -a 256 -c --quiet)
    chmod -R u+w "$parts.neu"; mv "$parts.neu" "$parts"
  fi
  mac cloke-unzstd -O2
  python3 -I "$here/nvidia-cards.py" "$parts/pci.ids" > "$st/nvidia-cards.txt"
  # ein Linux-Programm: läuft wie nvidia-smi über elftrans, gegen dieselbe glibc
  libc="$parts/lib/x86_64-linux-gnu"
  xcrun clang -target x86_64-linux-gnu -O2 -fPIE -ffreestanding -fno-stack-protector -c "$here/cloke-nvml.c" -o "$st/cloke-nvml.o"
  "$(command -v ld.lld || echo /opt/homebrew/bin/ld.lld)" -pie --dynamic-linker /lib64/ld-linux-x86-64.so.2 -z now --hash-style=gnu \
    "$st/cloke-nvml.o" "$libc/libc.so.6" -o "$st/cloke-nvml"
  cat >> "$st/inject.args" <<I
$st/cloke-unzstd=/usr/libexec/cloke-unzstd
$st/cloke-nvml=/usr/libexec/cloke-nvml
$st/nvidia-cards.txt=/usr/share/clokeos/nvidia-cards.txt
$parts/usr/bin/elftrans=/usr/bin/elftrans
$parts/usr/bin/elfaot=/usr/bin/elfaot
$parts/lib64/ld-linux-x86-64.so.2=/lib64/ld-linux-x86-64.so.2
@$libc=/lib/x86_64-linux-gnu
@$parts/Library/Firmware=/Library/Firmware
@$parts/usr/share/licenses=/usr/share/licenses
I
  echo "Firmware und Linux-Teile: $(du -sh "$parts" | cut -f1) aus PureDarwin ${pdmain:0:9}"
fi
echo "Treiber: $(wc -l < "$st/inject.args" | tr -d ' ') Einträge"
