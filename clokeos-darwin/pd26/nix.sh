# PureDarwins Quellen mit Nix bauen, in einer Linux-VM (Lima mit Rosetta, docs/drivers.md "Nix VM"). Wird von kernel.sh und
# drivers/build.sh eingebunden (source), nicht aufgerufen.
#   CLOKEOS_NIX_VM      Name der VM, Standard pdnix
#   CLOKEOS_NIX_PD      Checkout von PureDarwin in der VM, Standard pd-main (Ordner im Benutzerordner der VM)
#   CLOKEOS_PD26_MAIN   Commit, aus dem Kernel, Treiber, Linux-Laufzeit und Firmware entstehen. Neuer als das Basis-Image
#                       (v2026.12): PureDarwin hat dort den NVIDIA-Lader, i915 und die WLAN-Treiber weiterentwickelt
nixvm="${CLOKEOS_NIX_VM:-pdnix}"
nixpd="${CLOKEOS_NIX_PD:-pd-main}"
pdmain="${CLOKEOS_PD26_MAIN:-88547f14b2c0fd48ab4ee78cf89b6b7310d41986}"

# <befehle>: in der VM ausführen; Ein- und Ausgabe werden durchgereicht, auch Binärdaten
nix_vm() { limactl shell --workdir / "$nixvm" -- bash -c "export NIX_CONFIG='experimental-features = nix-command flakes'; set -euo pipefail; cd ~; $1"; }

# VM starten, ClokeOS' Korrekturen hineinlegen und den Checkout auf den Stand bringen: nix_tree [wlan-debug 0|1]
nix_tree() {
  local p; p="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  command -v limactl >/dev/null || { echo "Lima fehlt (brew install lima)" >&2; return 1; }
  limactl list -q 2>/dev/null | grep -qx "$nixvm" || { echo "Die Linux-VM \"$nixvm\" fehlt, siehe docs/drivers.md, \"Nix VM\"" >&2; return 1; }
  [ "$(limactl list --format '{{.Status}}' "$nixvm")" = Running ] || limactl start "$nixvm" >/dev/null 2>&1
  tar -C "$p" --no-xattrs --no-mac-metadata -cf - kernel kernel-tree.sh wifi-fixes.py drivers/parts.nix | nix_vm 'rm -rf clokeos-pd26; mkdir clokeos-pd26; tar -xf - -C clokeos-pd26'
  nix_vm "[ -d $nixpd ] || git clone -q --filter=blob:none https://github.com/PureDarwin/PureDarwin.git $nixpd; bash clokeos-pd26/kernel-tree.sh ~/$nixpd $pdmain ${1:-0}"
}

# <pfad in der VM> <ziel>: eine Datei holen und die Prüfsumme vergleichen
nix_get() {
  nix_vm "cat $1" > "$2.neu"
  [ "$(nix_vm "sha256sum $1" | cut -d' ' -f1)" = "$(shasum -a 256 "$2.neu" | cut -d' ' -f1)" ] || { echo "$1 kam beschädigt an" >&2; rm -f "$2.neu"; return 1; }
  mv "$2.neu" "$2"
}
