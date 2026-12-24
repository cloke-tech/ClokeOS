#!/bin/bash
# all.sh - baut pdbluetoothd mit Speicherprüfung für den Mac und lässt alle Abschnitte nebeneinander laufen: all.sh ORDNER [Abschnitt ...]
H=$(cd "$(dirname "$0")" && pwd); O=$1; shift; T=${*:-pair incoming controls trouble garbage}
mkdir -p "$O/o"
"$H/../build.sh" "$O" -g -fsanitize=address,undefined "-DPDBT_STATE_DIR='\"state\"'" > "$O/build.txt" 2>&1 || { grep -E 'error|Undefined' -A3 "$O/build.txt" | head -20; exit 1; }
grep 'warning' "$O/build.txt" | head
for t in $T; do
    mkdir -p "$O/$t"; rm -f "$O/$t"/*.log; cp "$O/pdbluetoothd" "$O/$t/"
    (cd "$O/$t" && perl -e 'alarm shift; exec @ARGV' "${FRIST:-80}" python3 -B "$H/run.py" "$O/$t" "$t" > out.txt 2> err.txt; echo "Ende $?" >> out.txt) &
done; wait
for t in $T; do
    if [ -n "$KURZ" ]; then head -1 "$O/$t/out.txt"; grep -E 'FALSCH|Prüfungen|Ende [^0]' "$O/$t/out.txt"; else cat "$O/$t/out.txt"; fi
    grep -E '^[A-Za-z.]*(Error|Exception)' "$O/$t/err.txt" | sort | uniq -c | head -5
done
