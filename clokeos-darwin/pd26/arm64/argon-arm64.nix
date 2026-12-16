# ClokeOS: PureDarwins arm64-virt-wayland-Image plus Argon-Desktop (wie image-wayland auf x86_64), alles in der arm64-Fassung
let
  f = builtins.getFlake "git+file://${builtins.getEnv "HOME"}/pd";
  sys = "x86_64-linux";
  pa = f.legacyPackages.${sys}.pd.arm64;
  base = f.packages.${sys}.image-arm64-virt-wayland;
  lib = f.inputs.nixpkgs.lib;
  want = [ "localeData" "foundation" "freetype2" "fontconfig" "libpng" "libjpeg" "zlib" "xvfbFonts" "pdsurface" "onyx2d"
    "coregraphics" "coretext" "wayland" "xkbcommonNox" "xkeyboardConfig" "neuswc" "quartzcore" "corevideo" "applicationservices"
    "windowserver" "appkit" "coredata" "cocoa" "appFrameworks" "carbon" "framework-compat" "iosurface" "audiotoolbox" "coreaudiod" "security" "openglFrameworkNox"
    "gluNox" "pdVirglShim" "terminal" "menubar" "pddecor" "loginwindow" "dock" "finder" "system-information" "calculator"
    "settings" "argon-session" "systemFonts" "shared-mime-info" "ncurses" "nano" "swiftRuntime"
    "text-editor" "textEditor" "activity" "logs" "image-viewer" "imageViewer" "screenshot" "disks" ];
  ok = n: let r = builtins.tryEval (pa ? ${n} && lib.isDerivation pa.${n} && builtins.isString pa.${n}.drvPath); in r.success && r.value;
  have = lib.filter ok want;
in {
  names = have;
  missing = lib.filter (n: !(lib.elem n have)) want;
  image = base.override (old: {
    extraPackages = lib.unique (old.extraPackages ++ map (n: pa.${n}) have);
    imageFileName = "puredarwin-argon-arm64-virt.img";
  });
}
