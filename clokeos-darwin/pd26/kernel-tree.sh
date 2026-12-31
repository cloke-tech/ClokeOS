#!/bin/bash
# ClokeOS-Korrekturen an einem PureDarwin-Checkout anbringen (von kernel.sh in der Linux-VM aufgerufen):
#   kernel-tree.sh <pd-checkout> <commit> [wlan-debug 0|1]
# Setzt den Checkout auf den Commit zurück, holt jüngere Korrekturen von PureDarwin nach, die dieser Stand noch nicht hat
# (kernel/upstream, unverändert; den Ordner gibt es nur, wenn etwas nachzuholen ist), und ändert dann:
#   RavynAHCIPort   kernel/ahci-signature.patch  SATA-Platten, die die Firmware beim Start nicht angefasst hat
#   PDACPIPlatform  kernel/pdacpi-i2c-pci.patch   I2C-Controller als PCI-Geräte (Touchpad des HP 15s)
#   PDACPIPlatform  kernel/pdacpi-power.patch     Leerlauf mit MWAIT und HWP (sysctl machdep.power.*), Deckel am Notebook
#   USB, I2C, seriell kernel/wakeups.patch       Weniger Aufwachen im Leerlauf: Reserveabfragen seltener, Touchpad schläft mit
#   USB             kernel/usb-optical.patch     CD-, DVD- und Blu-ray-Laufwerke bekommen einen eigenen Treiber:
#                   kernel/optical               ClokeOptical, von optical.py in die Quellen und Listen eingetragen
#   IOGOPFramebuffer kernel/iogopfb-handover.patch  Übergabe des Bildschirms an den Grafiktreiber
#   PDDRMFramebuffer kernel/pddrm-hdr.patch    Bildschirmdaten (EDID) und HDR10 für den Compositor: 10 Bit, ST 2084, BT.2020
#   PDNVLoader      kernel/pdnvloader-rtx.patch   NVIDIA 580 als Option (pdnv=1), RTX-Karten ohne GSP (pdnv=2)
#   rtw88, LinuxKPI wifi-fixes.py                 WLAN Realtek 8821CE/8822xE
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pd="$1"; ref="$2"; debug="${3:-0}"
cd "$pd"
git cat-file -e "$ref^{commit}" 2>/dev/null || git fetch -q origin "$ref"
git reset -q --hard "$ref"
git clean -qfd src
git submodule update -q --init external/corecrypto
shopt -s nullglob
for p in "$here"/kernel/upstream/*.patch "$here"/kernel/*.patch; do git apply --whitespace=nowarn "$p"; done
python3 "$here/kernel/optical/optical.py" "$pd"
python3 "$here/wifi-fixes.py" "$pd" "$debug"
git add -A src     # der Flake sieht nur Dateien, die git kennt
echo "PureDarwin $(git rev-parse --short "$ref") mit ClokeOS-Korrekturen (WLAN-Debug $debug): $(git diff --cached --name-only | wc -l | tr -d ' ') Dateien"
