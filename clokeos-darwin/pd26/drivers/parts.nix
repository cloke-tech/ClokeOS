# Was ClokeOS' Treiber außer dem Kernel brauchen, aus PureDarwins Quellbaum, als Ordnerbaum wie im Image (pd26/drivers/build.sh):
#   usr/bin/elftrans, elfaot       PureDarwins Schicht für einzelne Linux-Programme (nvidia-smi, cloke-nvml)
#   lib64, lib/x86_64-linux-gnu    glibc dafür
#   Library/Firmware               Firmware für WLAN (Realtek, Intel, Ralink) und ältere Radeon-Karten. Dem Basis-Image fehlt sie,
#                                  ohne sie findet kein WLAN-Treiber ein Netz
#   usr/share/licenses             die Lizenzen von alldem, wie PureDarwin sie ablegt, und in SOURCE-ClokeOS, wo der Quelltext liegt
#   pci.ids                        Namen der Grafikkarten (hwdata), daraus macht build.sh nvidia-cards.txt
# Die Firmware liegt fertig in PureDarwins Bau-Cache; ohne ihn baut Nix sie aus linux-firmware (800 MB zu laden).
{ pd }:
let
  flake = builtins.getFlake pd;
  own = flake.legacyPackages.x86_64-linux;
  pkgs = import flake.inputs.nixpkgs { system = "x86_64-linux"; };
  # die WLAN-Firmware hat im Flake keinen eigenen Namen, steckt aber im Desktop-Image
  wlan = map (n: "puredarwin-${n}-firmware") [ "rtw88" "rtw89" "rtwn" "iwn" "run" "iwlwifi" ];
  firmware = builtins.filter (p: builtins.elem p.name wlan) flake.packages.x86_64-linux.image-wayland.extraPackages
    ++ [ own.firmware.radeon-firmware ];
  elftrans = own.pd.x86_64.elftrans;
  licences = (pkgs.callPackage "${flake}/nix/licences" {
    packages = firmware ++ [ elftrans pkgs.glibc pkgs.hwdata ];
    name = "clokeos-drivers";
  }).licences;
  source = pkgs.writeText "SOURCE-ClokeOS" ''
    Source code for the GPL and LGPL components ClokeOS adds to PureDarwin

    ClokeOS ships these components as PureDarwin's Nix recipes build them (PureDarwin commit ${builtins.substring 0 40 (flake.rev or flake.dirtyRev)}).
    The addresses are the exact archives. The patches applied to them, and the scripts that build them, are beside each
    component's recipe in nixpkgs: https://github.com/NixOS/nixpkgs/tree/${flake.inputs.nixpkgs.rev}/pkgs
  '';
in
assert builtins.length firmware == builtins.length wlan + 1;
pkgs.runCommand "clokeos-driver-parts" { } ''
  mkdir -p $out/{usr/bin,usr/share/licenses,lib64,lib/x86_64-linux-gnu,Library}
  cp ${elftrans}/usr/bin/{elftrans,elfaot} $out/usr/bin/
  cp ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 $out/lib64/
  cp ${pkgs.glibc}/lib/{libc.so.6,libm.so.6,libdl.so.2,libpthread.so.0,librt.so.1} $out/lib/x86_64-linux-gnu/
  cp ${pkgs.hwdata}/share/hwdata/pci.ids $out/
  for p in ${toString firmware}; do cp -r --no-preserve=mode $p/Library/. $out/Library/; done
  # nur die Ordner der Bestandteile: NOTICE und SOURCE des Basis-Images bleiben, unsere Quellen stehen daneben
  { cat ${source}; echo; sed "1,/release's tag\.$/d" ${licences}/usr/share/licenses/SOURCE; } > $out/usr/share/licenses/SOURCE-ClokeOS
  grep -q '^glibc ' $out/usr/share/licenses/SOURCE-ClokeOS
  for d in ${licences}/usr/share/licenses/*/; do
    case $(basename $d) in common|PureDarwin) ;; *) cp -r --no-preserve=mode $d $out/usr/share/licenses/ ;; esac
  done
''
