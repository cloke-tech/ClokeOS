#!/bin/bash
# ClokeOS auf PureDarwin 26.5: Kernel und Treiber aus PureDarwins Quellen mit ClokeOS' Korrekturen (kernel-tree.sh sagt, welche), gebaut
# mit PureDarwins eigenem Nix-Rezept in einer Linux-VM (nix.sh).
#   pd26/kernel.sh [ausgabe]     Standard: ~/ClokeOS-work/out/pd26/kernel
# Es entstehen zwei Dateien, die nur zusammen passen; mit einer fremden Zusatzsammlung lädt der Kernel keinen Zusatztreiber:
#   <ausgabe>          Startsammlung, im Image EFI/BOOT/kernel
#   <ausgabe>.aux.kc   Grafik-, WLAN- und Netzwerktreiber, im Image /Library/KernelCollections/AuxiliaryKernelExtensions.kc
# CLOKEOS_WIFI_DEBUG=1 baut die Diagnose des WLAN-Treibers ein (nur für Teststicks)
set -euo pipefail
source "$(dirname "$0")/nix.sh"
out="${1:-$HOME/ClokeOS-work/out/pd26/kernel}"
mkdir -p "$(dirname "$out")"
nix_tree "${CLOKEOS_WIFI_DEBUG:-0}"
nix_vm "cd $nixpd; nix build -L .#legacyPackages.x86_64-linux.kc.nvidia -o ~/clokeos-kernel > ~/clokeos-kernel.log 2>&1 || { tail -30 ~/clokeos-kernel.log; exit 1; } >&2"
nix_get clokeos-kernel/kernel "$out"
nix_get clokeos-kernel/aux.kc "$out.aux.kc"
echo "Kernel Collection: $out"
