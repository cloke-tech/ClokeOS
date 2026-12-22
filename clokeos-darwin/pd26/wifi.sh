# Von kernel.sh eingebunden: baut PDFBSDrtw88 (WLAN Realtek 8821CE/8822xE, z. B. HP 15s) aus PureDarwins
# Entwicklungsstand, nach den Regeln von fbsdkpi.cmake (add_fbsdkpi_driver SHARED LINUXKPI). Die Schichten
# darunter (PDFreeBSDKPI, PDLinuxKPI) stehen schon im Image. Braucht FreeBSDs drm-kmod (nur Header):
#   ~/ClokeOS-work/download/drm-kmod/src, Stand c16de0f9 (wie PDs flake.nix)
# Die Firmware (linux-firmware, rtw88/rtw8821c_fw.bin) gehört ins Image nach /Library/Firmware/rtw88.
wref="${CLOKEOS_PD26_WIFI_REF:-c4928364}"
drmkmod="${CLOKEOS_DRMKMOD:-$HOME/ClokeOS-work/download/drm-kmod/src}"
[ -f "$drmkmod/linuxkpi/bsd/include/linux/pci.h" ] || [ -d "$drmkmod/linuxkpi/bsd/include" ] || { echo "drm-kmod fehlt: $drmkmod" >&2; exit 1; }
w="$tmp/wifi"; mkdir -p "$w/pd" "$w/obj" "$w/shim/IOKit/network"
d=src/Kernel/Extensions
git -C "$pd" archive "$wref" src/Kernel/fbsdkpi $d/PDFBSDrtw88 $d/IONetworkingFamily $d/IO80211Family $d/IOPCIFamily/include \
  $d/IOACPIFamily/include src/Kernel/xnu/EXTERNAL_HEADERS | tar -x -C "$w/pd"
W="$w/pd/src/Kernel/fbsdkpi"; D="$w/pd/$d"
for h in "$D"/IONetworkingFamily/IO*.h; do ln -s "$h" "$w/shim/IOKit/network/"; done

# Echte Korrektur: Der RTL8821CE teilt sich die Antenne mit Bluetooth. Ohne Bluetooth-Treiber (PD hat keinen für die Koexistenz)
# bleibt der Chip im Koexistenz-Modus und bekommt die Antenne nur in kurzen Fenstern: Beacons kommen stoßweise, Antworten auf
# die Auth-Nachricht (unicast) gar nicht. Deshalb den Chip als reine WLAN-Platine behandeln (die Antenne gehört dem WLAN).
python3 - "$D/PDFBSDrtw88/rtw88/main.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\twifi_only = !rtwdev->efuse.btcoex;\n"
b = "\twifi_only = true;\t/* ClokeOS: Antenne dem WLAN, kein Bluetooth-Koexistenz-Treiber */\n"
assert a in s; open(p, 'w').write(s.replace(a, b, 1))
PYEOF

# Fehlersuche am HP (CLOKEOS_WIFI_DEBUG=0 schaltet aus): net80211-/LinuxKPI- und rtw88-Meldungen von Anfang an, weil PD keine
# sysctl-Schalter der Treiber zeigt. LinuxKPI: TRACE, TRACEOK, SCAN, TRACE_STA, TRACE_MO, TRACE_TX(+DUMP), TRACE_RX(+DUMP) ohne Beacons; rtw88: PCI, FW, PS, HW_SCAN, STATE, UNEXP
dbg=()
if [ "${CLOKEOS_WIFI_DEBUG:-1}" = 1 ]; then
  sed -i '' 's/^unsigned int rtw_debug_mask;/unsigned int rtw_debug_mask = 0x80030411;/' "$D/PDFBSDrtw88/rtw88/main.c"
  sed -i '' 's/^int linuxkpi_debug_80211;/int linuxkpi_debug_80211 = 0x113370;/' "$W/freebsd/linuxkpi/common/src/linux_80211.c"
  grep -q "rtw_debug_mask = 0x80030411" "$D/PDFBSDrtw88/rtw88/main.c" && grep -q "linuxkpi_debug_80211 = 0x113370" "$W/freebsd/linuxkpi/common/src/linux_80211.c" \
    || { echo "wifi.sh: Debug-Schalter nicht gesetzt" >&2; exit 1; }
  dbg=(-DLINUXKPI_DEBUG_80211)
  # printf der Kexte landet nicht im Log, kprintf (KPI) schon: in linux_80211.c umleiten
  python3 - "$W/freebsd/linuxkpi/common/src/linux_80211.c" <<'PYEOF'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r'(?<![A-Za-z0-9_])printf\(', 'kprintf(', s)
open(p, 'w').write(s)
PYEOF
  # hexdump() der Kexte ist im Log unsichtbar: eigene Ausgabe, und der fertige Frame direkt vor dem Treiber
  python3 - "$W/freebsd/linuxkpi/common/src/linux_80211.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
helper = ("static void\nlkpi_dbg_hex_(const void *p, int len, const char *pre, int fl)\n{\n"
          "\tconst unsigned char *b = p; char line[200]; int i, n = 0;\n"
          "\tif (len > 64) len = 64;\n"
          "\tfor (i = 0; i < len; i++) { static const char h[] = \"0123456789abcdef\"; line[n++] = h[b[i] >> 4]; line[n++] = h[b[i] & 15]; if ((i & 3) == 3) line[n++] = ' '; }\n"
          "\tline[n] = 0; kprintf(\"%s%d: %s\\n\", pre, len, line);\n}\n\n")
a = '#include "linux_80211.h"\n'
assert a in s; s = s.replace(a, a + "\n" + helper, 1)
s = s.replace("hexdump(mtod(m, const void *), m->m_len, \"RAW TX (plain) \", 0);", "lkpi_dbg_hex_(mtod(m, const void *), m->m_len, \"RAW TX (plain) \", 0);")
s = s.replace("hexdump(mtod(m, const void *), m->m_len, \"RX (raw) \", 0);", "lkpi_dbg_hex_(mtod(m, const void *), m->m_len, \"RX (raw) \", 0);")
a = "\tlkpi_80211_mo_tx(hw, &control, skb);\n"
assert a in s; s = s.replace(a, "\tlkpi_dbg_hex_(skb->data, skb->len, \"TX skb \", 0);\n" + a, 1)
open(p, 'w').write(s)
PYEOF
  # pci.c: warum schlägt das Senden fehl (Ring voll / DMA-Fehler), und kommen Interrupts an?
  python3 - "$D/PDFBSDrtw88/rtw88/pci.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\t\treturn -ENOSPC;\n\n\tpkt_desc = skb_push"
b = "\t\t{ rtw_info(rtwdev, \"tx ring %d voll wp %u rp %u len %u\\n\", (int)queue, ring->r.wp, ring->r.rp, ring->r.len); return -ENOSPC; }\n\n\tpkt_desc = skb_push"
assert a in s; s = s.replace(a, b, 1)
a = "\tif (dma_mapping_error(&rtwpci->pdev->dev, dma))\n\t\treturn -EBUSY;\n\n\t/* after this we got dma mapped"
b = "\tif (dma_mapping_error(&rtwpci->pdev->dev, dma)) {\n\t\trtw_info(rtwdev, \"tx dma_map fehlgeschlagen dma %llx len %u\\n\", (unsigned long long)dma, (unsigned)skb->len);\n\t\treturn -EBUSY;\n\t}\n\n\t/* after this we got dma mapped"
assert a in s; s = s.replace(a, b, 1)
a = "\trtw_pci_irq_recognized(rtwdev, rtwpci, irq_status);\n\n\tif (irq_status[0] & IMR_MGNTDOK)"
b = "\trtw_pci_irq_recognized(rtwdev, rtwpci, irq_status);\n\t{ static unsigned n; if (++n <= 60 || n % 100 == 0) rtw_info(rtwdev, \"irq #%u st %08x %08x %08x %08x\\n\", n, irq_status[0], irq_status[1], irq_status[2], irq_status[3]); }\n\n\tif (irq_status[0] & IMR_MGNTDOK)"
assert a in s; s = s.replace(a, b, 1)
open(p, 'w').write(s)
PYEOF
  # rx/tx-Zustand: welche Frames liefert der Chip, und wie stehen RCR, Kanal, MAC- und BSSID-Register beim Senden?
  python3 - "$D/PDFBSDrtw88/rtw88/pci.c" "$D/PDFBSDrtw88/rtw88/tx.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\t	rtw_rx_query_rx_desc(rtwdev, rx_desc, &pkt_stat, &rx_status);\n"
b = a + "\t	{ static unsigned rn; u8 *q = rx_desc + pkt_desc_sz + pkt_stat.drv_info_sz + pkt_stat.shift; if (pkt_stat.pkt_len >= 2 && q[0] != 0x80 && ++rn <= 300) rtw_info(rtwdev, \"rx len %u c2h %d crc %d fc %02x%02x\\n\", (unsigned)pkt_stat.pkt_len, (int)pkt_stat.is_c2h, (int)pkt_stat.crc_err, q[0], q[1]); }\n"
assert a in s; s = s.replace(a, b, 1); open(p, 'w').write(s)
p = sys.argv[2]; s = open(p).read()
a = "\trtw_tx_pkt_info_update(rtwdev, &pkt_info, control->sta, skb);\n"
b = "\tif (skb->len >= 2 && skb->data[0] == 0xb0) rtw_info(rtwdev, \"tx auth: rcr %08x kanal %u mac %08x bssid %08x\\n\", rtw_read32(rtwdev, 0x0608), (unsigned)rtwdev->hal.current_channel, rtw_read32(rtwdev, 0x0610), rtw_read32(rtwdev, 0x0618));\n" + a
assert a in s; s = s.replace(a, b, 1); open(p, 'w').write(s)
PYEOF
  # TX-Deskriptor der Auth-Nachricht (so geht sie wirklich auf die Luft)
  python3 - "$D/PDFBSDrtw88/rtw88/pci.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\trtw_tx_fill_tx_desc(rtwdev, pkt_info, skb);\n\tdma = dma_map_single("
b = "\trtw_tx_fill_tx_desc(rtwdev, pkt_info, skb);\n\tif (pkt_desc[tx_pkt_desc_sz] == 0xb0) { __le32 *w = (__le32 *)pkt_desc; rtw_info(rtwdev, \"txdesc %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x\\n\", le32_to_cpu(w[0]), le32_to_cpu(w[1]), le32_to_cpu(w[2]), le32_to_cpu(w[3]), le32_to_cpu(w[4]), le32_to_cpu(w[5]), le32_to_cpu(w[6]), le32_to_cpu(w[7]), le32_to_cpu(w[8]), le32_to_cpu(w[9]), le32_to_cpu(w[10]), le32_to_cpu(w[11])); }\n\tdma = dma_map_single("
assert a in s; open(p, 'w').write(s.replace(a, b, 1))
PYEOF
  # mac80211.c: laufen start/stop, und wird ein Frame verworfen, weil der Treiber nicht läuft?
  python3 - "$D/PDFBSDrtw88/rtw88/mac80211.c" "$D/PDFBSDrtw88/rtw88/pci.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\tif (!test_bit(RTW_FLAG_RUNNING, rtwdev->flags)) {\n\t\tieee80211_free_txskb(hw, skb);"
b = "\tif (!test_bit(RTW_FLAG_RUNNING, rtwdev->flags)) {\n\t\trtw_info(rtwdev, \"tx verworfen, Treiber laeuft nicht\\n\");\n\t\tieee80211_free_txskb(hw, skb);"
assert a in s; s = s.replace(a, b, 1)
a = "\tmutex_lock(&rtwdev->mutex);\n\trtw_core_stop(rtwdev);"
b = "\trtw_info(rtwdev, \"ops_stop\\n\");\n\tmutex_lock(&rtwdev->mutex);\n\trtw_core_stop(rtwdev);"
assert a in s; s = s.replace(a, b, 1)
a = "\tmutex_lock(&rtwdev->mutex);\n\tret = rtw_core_start(rtwdev);\n\tmutex_unlock(&rtwdev->mutex);"
b = a + "\n\trtw_info(rtwdev, \"ops_start ret %d\\n\", ret);"
assert a in s; s = s.replace(a, b, 1)
open(p, 'w').write(s)
p = sys.argv[2]; s = open(p).read()
a = "static irqreturn_t rtw_pci_interrupt_handler(int irq, void *dev)\n{"
b = a + "\n\t{ static unsigned h; if (++h <= 20) { struct rtw_dev *d_ = dev; rtw_info(d_, \"irq-handler #%u\\n\", h); } }"
assert a in s; s = s.replace(a, b, 1)
open(p, 'w').write(s)
PYEOF
fi

# Echte Korrektur: Nach einem Scan schaltet rtw88 im Leerlauf (IPS) die Hardware ab und braucht zum Aufwachen ein "nicht mehr
# idle" von LinuxKPI. Das kam nur beim ersten Anlegen des Kanalkontexts; war er schon da (Scan), blieb der Chip aus, und die
# Auth-Nachricht wurde verworfen. Deshalb auch im Zweig "Kanalkontext existiert schon" aufwecken.
python3 - "$W/freebsd/linuxkpi/common/src/linux_80211.c" <<'PYEOF'
import sys
p = sys.argv[1]; s = open(p).read()
a = "\tif (vif->bss_conf.chanctx_conf == chanctx_conf) {\n\t\tif (!changed_set) {"
b = "\tif (vif->bss_conf.chanctx_conf == chanctx_conf) {\n\t\t/* ClokeOS: Chip nach IPS wieder aufwecken */\n\t\tlkpi_hw_conf_idle(hw, false);\n\t\tif (!changed_set) {"
assert a in s; open(p, 'w').write(s.replace(a, b, 1))
PYEOF

# ASPM aus, Chip bleibt an, Kanal vor der Anmeldung, Wächter für liegen gebliebene Interrupts (Begründung im Skript)
python3 "$here/wifi-fixes.py" "$D/PDFBSDrtw88/rtw88" "${CLOKEOS_WIFI_DEBUG:-1}"

common=(-target x86_64-apple-macos11 -mkernel -mno-red-zone -ffreestanding -nostdlibinc -fno-common -fno-stack-protector
        -fno-builtin -fvisibility=hidden -O2 -Wno-everything -std=gnu11
        -D_KERNEL=1 -D_KERNEL_MODE=1 -D__HAIKU__=1 -D__PUREDARWIN__=1 -Dpanic=fbsd_panic)
compat=(-I"$W/haiku/freebsd_network/compat" -I"$W/pd/haiku-api" -I"$W/haiku/freebsd_network" -I"$W/pd" -I"$W"
        -I"$W/pd/haiku-headers/private-kernel" -I"$W/pd/haiku-headers" -I"$W/pd/haiku-headers/os"
        -I"$W/pd/haiku-headers/posix")
for o in "$W"/pd/haiku-headers/os/*/; do compat+=(-I"${o%/}"); done
lkpi=(-I"$W/drm/include" -I"$drmkmod/linuxkpi/bsd/include" -I"$W/pd/lkpi-override" -I"$W/freebsd/linuxkpi/common/include"
      -I"$W/freebsd/linuxkpi/dummy/include" -I"$W/pd/fbsd-extra" -I"$W/freebsd" -I"$W/freebsd/crypto/rijndael"
      -I"$W/haiku/freebsd_iflib/compat")
names=(-include "$W/pd/pd_kpi_names.h" -include "$W/pd/pd_lkpi_names.h")

wobjs=()
for c in "$D"/PDFBSDrtw88/glue.c "$D"/PDFBSDrtw88/rtw88/{main,bf,coex,debug,efuse,fw,mac,mac80211,phy,ps,regd,rx,sar,sec,tx,util,rtw8723x,rtw8723d,rtw8723d_table,rtw8821c,rtw8821c_table,rtw8822b,rtw8822b_table,rtw8822c,rtw8822c_table,pci,rtw8723de,rtw8821ce,rtw8822be,rtw8822ce}.c; do
  o="$w/obj/$(basename "$c" .c).o"
  clang "${common[@]}" -I"$D/PDFBSDrtw88/rtw88" "${lkpi[@]}" "${compat[@]}" "${names[@]}" \
    -include "$W/pd/fbsd-extra/pd_lkpi_pre.h" -Werror=implicit-function-declaration \
    -DFBSD_DRIVER=1 -D_XOPEN_SOURCE '-DKBUILD_MODNAME="rtw88"' -DLINUXKPI_VERSION=61400 -DCONFIG_RTW88_DEBUG \
    -c "$c" -o "$o"
  wobjs+=("$o")
done
clang "${common[@]}" "${compat[@]}" -include "$W/pd/pd_kpi_names.h" -include "$W/pd/pd_lkpi_names.h" \
  -c "$W/pd/pd_fbsd_driver_record.c" -o "$w/obj/record.o"
printf '#include "pd_firmware.h"\nconst struct pd_firmware_image pd_firmware_images[] = {\n    { 0, 0, 0 }\n};\nconst int pd_firmware_image_count = 0;\n' > "$w/firmware.c"
clang "${common[@]}" "${compat[@]}" -c "$w/firmware.c" -o "$w/obj/firmware.o"
wobjs+=("$w/obj/record.o" "$w/obj/firmware.o")

for c in "$W/xnu/PDFBSDEthernet.cpp" "$W/xnu/PDFBSDWlan.cpp"; do
  o="$w/obj/$(basename "$c" .cpp).o"
  clang++ "${cflags[@]}" -fapple-kext -std=gnu++14 -fno-exceptions -fno-rtti -nostdinc++ -fvisibility=hidden \
    -DTARGET_OS_OSX -D__PRIVATE_SPI__ -DPDFBSD_CLASS=PDFBSDrtw88 -DPDFBSD_WLAN=1 \
    -I"$W" -I"$W/pd" -I"$W/xnu" -I"$w/shim" -I"$D/IOPCIFamily/include" -I"$D/IOACPIFamily/include" \
    -I"$D/IO80211Family" -I"$w/pd/src/Kernel/xnu/EXTERNAL_HEADERS" -c "$c" -o "$o"
  wobjs+=("$o")
done

cat > "$w/info.c" <<'C'
extern kern_return_t _start(kmod_info_t *ki, void *data);
extern kern_return_t _stop(kmod_info_t *ki, void *data);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(org.puredarwin.driver.PDFBSDrtw88, "1.0.0", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
C
clang "${cflags[@]}" -include "$b/headers/Headers/mach/kmod.h" -c "$w/info.c" -o "$w/obj/info.o"

wk="$ext/PDFBSDrtw88.kext"; mkdir -p "$wk/Contents/MacOS"
sed -e 's/\$(EXECUTABLE_NAME)\|\${EXECUTABLE_NAME}\|\${MACOSX_BUNDLE_EXECUTABLE_NAME}/PDFBSDrtw88/g' \
    -e 's/\${MACOSX_BUNDLE_GUI_IDENTIFIER}\|\$(PRODUCT_BUNDLE_IDENTIFIER)/org.puredarwin.driver.PDFBSDrtw88/g' \
    "$D/PDFBSDrtw88/Info.plist" > "$wk/Contents/Info.plist"
clang++ -target x86_64-apple-macos11 -bundle -undefined dynamic_lookup -nostdlib -Wl,-no_fixup_chains \
  -L"$sdk/usr/lib" "${wobjs[@]}" "$w/obj/info.o" -lkmodc++ -lkmod "$b/libSystem.B.dylib" \
  -o "$wk/Contents/MacOS/PDFBSDrtw88" 2> >(grep -v 'built for newer' >&2)
! nm -u "$wk/Contents/MacOS/PDFBSDrtw88" | grep -q chkstk_darwin || { echo "PDFBSDrtw88 ruft ___chkstk_darwin" >&2; exit 1; }

# PDLinuxKPI neu aus demselben Stand: rtw88 braucht pd_lkpi_skb_limit_dma32() (Netzpuffer unter 4 GB), die im
# Release fehlt. Gegenüber v2026.12 ändert sich an dieser Schicht nur linux_skbuff (samt Header).
list() { awk -v v="set($1" 'index($0, v) && (substr($0, index($0, v) + length(v), 1) ~ /^[ )]?$/) { f = 1 } f { print } f && /\)/ { exit }' \
  "$W/fbsdkpi.cmake" | tr ' ()' '\n\n\n' | grep -E '\.c(pp)?$'; }
lsrc=()
for f in $(list FBSDKPI_LINUXKPI_SOURCES) $(list FBSDKPI_LINUXKPI_WLAN_SOURCES); do lsrc+=("$W/freebsd/linuxkpi/common/src/$f"); done
for f in $(list FBSDKPI_LINUXKPI_PD_SOURCES) $(list FBSDKPI_LINUXKPI_WLAN_PD_SOURCES); do lsrc+=("$W/pd/lkpi/$f"); done
for f in $(list FBSDKPI_NET80211_SOURCES); do lsrc+=("$W/freebsd/net80211/$f"); done
lsrc+=("$W/freebsd/crypto/rijndael/rijndael-alg-fst.c" "$W/freebsd/crypto/rijndael/rijndael-api.c" "$W/freebsd/crypto/sha1.c")
[ "${#lsrc[@]}" -gt 70 ] || { echo "linuxkpi: Quellliste unvollständig (${#lsrc[@]})" >&2; exit 1; }

# die gemeinsame Schicht exportiert ihre Namen, deshalb ohne -fvisibility=hidden
vis=(); for f in "${common[@]}"; do [ "$f" = -fvisibility=hidden ] || vis+=("$f"); done
mkdir -p "$w/lkpi"; lobjs=()
for c in "${lsrc[@]}"; do
  o="$w/lkpi/$(basename "$c" .c).o"
  clang "${vis[@]}" "${lkpi[@]}" "${compat[@]}" "${names[@]}" -include "$W/pd/fbsd-extra/pd_lkpi_pre.h" \
    -Werror=implicit-function-declaration -DFBSD_DRIVER=1 -D_XOPEN_SOURCE -DPD_FBSD_SHARED=1 -DPD_LKPI_WLAN_DEFS=1 \
    -DLINUXKPI_VERSION=61400 ${dbg[@]+"${dbg[@]}"} '-DKBUILD_MODNAME="linuxkpi"' -c "$c" -o "$o"
  lobjs+=("$o")
done
clang "${vis[@]}" -I"$W/haiku/freebsd_iflib/compat" "${compat[@]}" "${names[@]}" -DFBSD_DRIVER=1 -D_XOPEN_SOURCE \
  -DPD_FBSD_SHARED=1 -c "$W/pd/pd_lkpi_glue.c" -o "$w/lkpi/glue.o"
clang "${common[@]}" "${compat[@]}" -include "$W/pd/pd_kpi_names.h" -c "$W/pd/pd_fbsd_library.c" -o "$w/lkpi/start.o"
clang++ "${cflags[@]}" -fapple-kext -std=gnu++14 -fno-exceptions -fno-rtti -nostdinc++ -DTARGET_OS_OSX -D__PRIVATE_SPI__ \
  -DPDFBSD_CLASS=PDLinuxKPI -I"$W" -I"$W/pd" -I"$W/xnu" -I"$w/shim" -I"$D/IOPCIFamily/include" \
  -I"$D/IOACPIFamily/include" -I"$w/pd/src/Kernel/xnu/EXTERNAL_HEADERS" -c "$W/xnu/pd_lkpi_kext.cpp" -o "$w/lkpi/kext.o"
lobjs+=("$w/lkpi/glue.o" "$w/lkpi/start.o" "$w/lkpi/kext.o")
cat > "$w/lkinfo.c" <<'C'
extern kern_return_t _start(kmod_info_t *ki, void *data);
extern kern_return_t _stop(kmod_info_t *ki, void *data);
extern kern_return_t pd_fbsd_library_start(kmod_info_t *ki, void *data);
extern kern_return_t pd_fbsd_library_stop(kmod_info_t *ki, void *data);
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL(org.puredarwin.kpi.linux, "1.0.0", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = pd_fbsd_library_start;
__private_extern__ kmod_stop_func_t *_antimain = pd_fbsd_library_stop;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
C
clang "${cflags[@]}" -include "$b/headers/Headers/mach/kmod.h" -c "$w/lkinfo.c" -o "$w/lkpi/info.o"
lk="$ext/PDLinuxKPI.kext"; rm "$lk"; mkdir -p "$lk/Contents/MacOS"
cp "$b/root/Extensions/PDLinuxKPI.kext/Contents/Info.plist" "$lk/Contents/"
clang++ -target x86_64-apple-macos11 -bundle -undefined dynamic_lookup -nostdlib -Wl,-no_fixup_chains \
  -L"$sdk/usr/lib" "${lobjs[@]}" "$w/lkpi/info.o" -lkmodc++ -lkmod "$b/libSystem.B.dylib" \
  -o "$lk/Contents/MacOS/PDLinuxKPI" 2> >(grep -v 'built for newer' >&2)
