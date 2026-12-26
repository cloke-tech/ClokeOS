#!/bin/bash
# bash.sh <bash-5.3-quellbaum> <ausgabe>: /bin/bash für das arm64-Abbild, auf dem Mac gebaut. PureDarwins arm64-Desktop hat nur zsh;
# Homebrew und die Sitzungsskripte brauchen bash. termcap kommt aus dem Quellbaum, damit nur libSystem gebraucht wird.
set -euo pipefail
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
out="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; cd "$1"
cc="xcrun clang -arch arm64 -mmacosx-version-min=11.0 -fno-stack-check"
CC="$cc" CFLAGS="-O2 -w" am_cv_func_iconv=no am_cv_lib_iconv=no bash_cv_termcap_lib=gnutermcap \
  ./configure --prefix=/usr --without-bash-malloc --disable-nls > conf.log 2>&1
echo 'char *BC, *UP;' > bcup.c; $cc -O2 -c bcup.c -o bcup.o   # die beigelegte termcap verweist nur darauf
make -j6 LOCAL_LIBS="$PWD/bcup.o" > make.log 2>&1 || { grep -A6 -E 'error:|Undefined' make.log | head -20 >&2; exit 1; }
xcrun strip -x bash -o "$out"; codesign -f -s - "$out" 2>/dev/null; ls -la "$out"
