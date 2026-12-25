#!/bin/bash
# all.sh - baut pdbluetoothd mit Speicherprüfung für den Mac und lässt alle Abschnitte nebeneinander laufen: all.sh ORDNER [Abschnitt ...]
H=$(cd "$(dirname "$0")" && pwd); O=$1; shift; T=${*:-pair incoming controls trouble output outputs firmware sound garbage}
mkdir -p "$O/o"
"$H/../build.sh" "$O" -g -fsanitize=address,undefined "-DPDBT_STATE_DIR='\"state\"'" "-DkPDAudioServerName='getenv(\"PDAUDIO\")'" > "$O/build.txt" 2>&1 || { grep -E 'error|Undefined' -A3 "$O/build.txt" | head -20; exit 1; }
grep 'warning' "$O/build.txt" | head
${CC:-xcrun clang} -O1 -g -fsanitize=address,undefined -Wall -Wno-deprecated-declarations -DPDAUDIO_TEST '-DPREFS_DIR="prefs"' '-DkPDAudioServerName=getenv("PDAUDIO")' -o "$O/coreaudiod" \
    "$H/../../coreaudiod/coreaudiod.c" -framework IOKit -framework CoreFoundation || exit 1
${CC:-xcrun clang} -O2 -Wall -Wno-deprecated-declarations '-DkPDAudioServerName=getenv("PDAUDIO")' -o "$O/play" "$H/play.c" || exit 1
# verfälschte Firmware-Dateien, neben den Abschnitten her
case " $T " in *" firmware "*) ${CC:-xcrun clang} -O1 -g -fsanitize=address,undefined -Wall "$H/realtek_test.c" -o "$O/realtek_test" && "$O/realtek_test" || echo "  FALSCH  realtek_test";; esac
case " $T " in *" sound "*) for f in sbc spatial; do ${CC:-xcrun clang} -O2 -g -fsanitize=address,undefined -Wall "$H/${f}_test.c" "$H/../$f.c" -o "$O/${f}_test" || exit 1; done;; esac
for t in $T; do
    mkdir -p "$O/$t"; rm -f "$O/$t"/*.log
    (cd "$O/$t" && BIN=$O perl -e 'alarm shift; exec @ARGV' "${FRIST:-80}" python3 -B "$H/$([ $t = sound ] && echo sound || echo run).py" "$([ $t = sound ] && echo "$O" || echo "$O/$t")" "$t" > out.txt 2> err.txt; echo "Ende $?" >> out.txt) &
done; wait
for t in $T; do
    if [ -n "$KURZ" ]; then head -1 "$O/$t/out.txt"; grep -E 'FALSCH|Prüfungen|Ende [^0]' "$O/$t/out.txt"; else cat "$O/$t/out.txt"; fi
    grep -E '^[A-Za-z.]*(Error|Exception)' "$O/$t/err.txt" | sort | uniq -c | head -5
done
