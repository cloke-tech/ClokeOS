#!/bin/bash
# preview/mupdf.sh [arch]: der Leser für PDF, EPUB, XPS, CBZ und Schriften: MuPDF (AGPL-3.0-or-later), unverändert, ohne JavaScript,
# Strichcodes, Texterkennung und Netzwerk. Nur clokeos-pdf (clpdf.c) linkt ihn, ein eigenes Programm: Eine kaputte Datei trifft nur dieses.
#   CLOKEOS_MUPDF   Quellen (sonst wird die Fassung unten geholt)    CLOKEOS_MEDIA   Arbeitsordner, Ergebnis in mupdf-<arch>/
set -euo pipefail
v=1.28.1 sum=dc94c60b2537e2ac9a2d379dd3801545f84a3a302d15c9da358362a1270707c3
A="${1:-x86_64}"; work="${CLOKEOS_MEDIA:-$HOME/ClokeOS-work/pd26/media}"; src="${CLOKEOS_MUPDF:-$HOME/ClokeOS-work/download/mupdf/mupdf-$v-source}"; b="$work/mupdf-$A"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
if [ ! -f "$src/Makefile" ]; then
  d="$(dirname "$src")"; mkdir -p "$d"
  curl -fsSL -o "$d/mupdf-$v-source.tar.gz" "https://mupdf.com/downloads/archive/mupdf-$v-source.tar.gz"
  echo "$sum  $d/mupdf-$v-source.tar.gz" | shasum -a 256 -c - >/dev/null; tar -xzf "$d/mupdf-$v-source.tar.gz" -C "$d"
fi
case $A in arm64) min=11.0;; *) min=10.15;; esac
mkdir -p "$b"
# Schriften: die 14 der PDF-Norm und eine für Chinesisch, Japanisch und Koreanisch, ohne die übrigen Noto-Schriften (tofu)
# -fno-stack-check: PDs libSystem kennt ___chkstk_darwin auf arm64 nicht
make -C "$src" -j"${JOBS:-6}" libs OUT="$b" build=release tofu=yes tofu_cjk_ext=yes mujs=no barcode=no tesseract=no HAVE_X11=no HAVE_GLUT=no HAVE_CURL=no HAVE_LIBCRYPTO=no \
  CC="$(xcrun --find clang) -arch $A -isysroot $(xcrun --show-sdk-path) -mmacosx-version-min=$min -fno-stack-check" CXX="$(xcrun --find clang++) -arch $A -isysroot $(xcrun --show-sdk-path) -mmacosx-version-min=$min -fno-stack-check" \
  XCFLAGS="-DFZ_ENABLE_OCR_OUTPUT=0 -DFZ_ENABLE_DOCX_OUTPUT=0 -DFZ_ENABLE_ODT_OUTPUT=0 -DFZ_ENABLE_HYPHEN=0" > "$b/make.log" 2>&1
echo "MuPDF $A: $(du -ch "$b"/libmupdf*.a | tail -1 | cut -f1)"
