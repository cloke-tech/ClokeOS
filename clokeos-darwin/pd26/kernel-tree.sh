#!/bin/bash
# ClokeOS-Korrekturen an einem PureDarwin-Checkout anbringen (von kernel.sh in der Linux-VM aufgerufen):
#   kernel-tree.sh <pd-checkout> <commit> [wlan-debug 0|1]
# Setzt den Checkout auf den Commit zurück und ändert dann:
#   PDACPIPlatform  kernel/pdacpi-i2c-pci.patch   I2C-Controller als PCI-Geräte (Touchpad des HP 15s)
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
for p in "$here"/kernel/*.patch; do git apply --whitespace=nowarn "$p"; done
python3 "$here/wifi-fixes.py" "$pd" "$debug"
git add -A src     # der Flake sieht nur Dateien, die git kennt
echo "PureDarwin $(git rev-parse --short "$ref") mit ClokeOS-Korrekturen (WLAN-Debug $debug): $(git diff --cached --name-only | wc -l | tr -d ' ') Dateien"
