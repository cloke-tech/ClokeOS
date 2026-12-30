# Quellen für libs.sh, mit den Prüfsummen von nixpkgs, wie PureDarwins Flake es festlegt
{ pd }:
let flake = builtins.getFlake pd; pkgs = import flake.inputs.nixpkgs { system = "x86_64-linux"; };
in pkgs.runCommand "clokeos-archive-src" { } ''
  mkdir -p $out
  get() { mkdir -p $out/$1; if [ -d $2 ]; then cp -r --no-preserve=mode $2/. $out/$1/; else tar -xf $2 --strip-components=1 -C $out/$1; fi; echo "$1 $3" >> $out/VERSIONS; }
  get libarchive ${pkgs.libarchive.src} ${pkgs.libarchive.version}
  get zlib ${pkgs.zlib.src} ${pkgs.zlib.version}
  get bzip2 ${pkgs.bzip2.src} ${pkgs.bzip2.version}
  get xz ${pkgs.xz.src} ${pkgs.xz.version}
  get zstd ${pkgs.zstd.src} ${pkgs.zstd.version}
''
