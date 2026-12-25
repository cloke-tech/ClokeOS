#!/bin/bash
# build.sh - baut pdbluetoothd und btutil: build.sh AUSGABEORDNER [weitere Schalter für clang]
# NimBLE und Mbed TLS liegen in $BT_SRC (fetch.sh holt sie, mit geprüftem Hash). CLOKEOS_BT_CC: vollständiger Compileraufruf fürs Ziel
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); O=$1; shift
BT_SRC=${BT_SRC:-$HOME/ClokeOS-work/pd26/bt-src}; N=$BT_SRC/nimble; M=$BT_SRC/mbedtls
CC=${CLOKEOS_BT_CC:-xcrun clang}
INC="-I$H/npl/include -I$H -I$N/nimble/include -I$N/nimble/host/include -I$N/nimble/host/services/gap/include -I$N/nimble/host/services/gatt/include -I$N/nimble/host/store/config/include -I$N/nimble/host/util/include -I$N/nimble/transport/include -I$N/porting/nimble/include -I$M/include -I$M/library"
DEF="-DMBEDTLS_CONFIG_FILE=\"<pdbt_mbedtls_config.h>\""
third=()
for f in aes bignum bignum_core cipher cipher_wrap cmac constant_time ecdh ecp ecp_curves platform platform_util; do third+=("$M/library/$f.c"); done
for d in porting/nimble/src nimble/host/src nimble/host/util/src nimble/host/services/gap/src nimble/host/services/gatt/src nimble/host/store/config/src nimble/transport/src; do
    for f in "$N/$d"/*.c; do case $f in */hal_timer.c|*/os_cputime.c|*/os_cputime_pwr2.c) ;; *) third+=("$f") ;; esac; done
done
own=()
for f in main hci_dev vendor realtek store gap bondgate hogp bthid ctl hci_mux snoop cgap l2cap sdp avdtp avrcp aap sbc spatial audio api; do own+=("$H/$f.c"); done
own+=("$H/npl/npl_darwin.c")
mkdir -p "$O/o"
key=$( (echo "$CC $*"; cat "$H/pdbt_mbedtls_config.h" "$H"/npl/include/*/*.h) | shasum | cut -c1-12)
n=0
for f in "${third[@]}"; do
    o=$O/o/$key-$(echo "${f#$BT_SRC/}" | tr / _).o
    [ -f "$o" ] && continue
    eval "$CC -O2 -w $INC $DEF $* -c '$f' -o '$o'" & n=$((n+1)); [ $((n % 8)) = 0 ] && wait
done; wait
for f in "${own[@]}"; do eval "$CC -O2 -Wall -Wno-unused-function $INC $DEF $* -c '$f' -o '$O/o/own-$(basename "$f").o'" & done; wait
objs=(); for f in "${third[@]}"; do objs+=("$O/o/$key-$(echo "${f#$BT_SRC/}" | tr / _).o"); done
for f in "${own[@]}"; do objs+=("$O/o/own-$(basename "$f").o"); done
$CC "$@" -o "$O/pdbluetoothd" "${objs[@]}" -framework IOKit -framework CoreFoundation
$CC -O2 -Wall "$@" "-I$H" -o "$O/btutil" "$H/btutil.c"
