#!/usr/bin/env python3
"""WLAN-Korrekturen (Realtek rtw88, LinuxKPI) an einem PureDarwin-Checkout: wifi-fixes.py <pd-checkout> <debug 0|1>

Befund am HP 15s (RTL8821CE): Während eines Scans wird empfangen, nach der Auth-Nachricht kommt nur noch das ACK, und dann
steht der Empfang für immer. Ursache ist Punkt 0, gefunden mit der Diagnose am Gerät (HIMR ohne ROK, der Ring läuft voll). Die
Punkte 1 bis 6 stammen aus der Suche davor und schaden nicht.

0. Sperre: FreeBSD legt lvif_sx mit SX_RECURSE an, PureDarwins sx(9) ließ das fallen. rtw88 geht für jedes Paket die
   Schnittstellen durch (Sperre genommen) und sucht beim ersten Paket des eigenen Access Points darin die Gegenstelle, was
   dieselbe Sperre noch einmal nimmt. Der Faden, der die Pakete holt, sperrte sich so selbst aus.
1. Antenne: Der RTL8821CE teilt sie sich mit Bluetooth. Ohne laufenden Bluetooth-Teil bekommt das WLAN sie nur in kurzen
   Fenstern. Deshalb gilt er als reine WLAN-Platine, bis pdbluetoothd meldet, dass Bluetooth läuft (kern.pd_btcoex).
2. Aufwachen: Nach einem Scan schaltet rtw88 im Leerlauf (IPS) die Hardware ab und braucht ein "nicht mehr idle" von
   LinuxKPI. Das kam nur beim ersten Anlegen des Kanalkontexts; jetzt auch, wenn er schon da ist.
3. ASPM: Linux schützt den 8821CE vor PCIe-L1, wenn die Bridge darüber von Intel ist. PureDarwin zeigt den Treibern keine
   Bridges, der Schutz greift nie. Deshalb L1 und CLKREQ in beiden Stellen (PCIe-Konfiguration, Realteks LINK_CFG) ausschalten.
4. IPS/Deep-LPS: Der Chip bleibt an, statt sich zwischen Scan und Anmeldung abzuschalten.
5. Kanal: vor der Auth-Nachricht den Kanal sicher einstellen (das tat sonst nur das Aufwachen aus IPS).
6. Wächter: Alle 20 ms nachsehen, ob Empfangsdaten oder Interrupts liegen geblieben sind, und sie dann abarbeiten.

Mit debug=1 zusätzlich Meldungen von net80211, LinuxKPI und rtw88 (PD zeigt keine sysctl-Schalter der Treiber), höchstens 500
nach dem Start und 900 nach jeder Auth-Nachricht, sonst füllt eine stehende Verbindung das Protokoll, und der Zustand des
Chips in den zwei Sekunden danach.
"""
import re
import sys

top, debug = sys.argv[1], sys.argv[2] == "1"
d = f"{top}/src/Kernel/Extensions/Wireless/PDFBSDrtw88/rtw88"
lkpi = f"{top}/src/Kernel/fbsdkpi/freebsd/linuxkpi/common/src"


def patch(name, *pairs, folder=d):
    p = f"{folder}/{name}"
    s = open(p).read()
    for a, b in pairs:
        if s.count(a) != 1:
            sys.exit(f"wifi-fixes: Stelle in {name} {s.count(a)}x gefunden: {a[:70]!r}")
        s = s.replace(a, b)
    open(p, "w").write(s)


# sx(9) mit SX_RECURSE: der Besitzer darf die Sperre noch einmal nehmen. sx_recurse zählt die weiteren Male, -1 heißt: nicht erlaubt
patch("sx.h",
      ("\tuintptr_t sx_lock;\n", "\tuintptr_t sx_lock;\n\t// ClokeOS: further holds by the owner of an SX_RECURSE lock, -1 when it was made without\n"
                                "\tint sx_recurse;\n"),
      ("rw_lock_init(&(lock)->l, name); (lock)->sx_lock = 0; }", "rw_lock_init(&(lock)->l, name); (lock)->sx_lock = 0; (lock)->sx_recurse = -1; }"),
      ("#define sx_xlock(lock) do { rw_lock_write_lock(&(lock)->l); (lock)->sx_lock = (uintptr_t)curthread; } while (0)\n"
       "#define sx_xunlock(lock) do { (lock)->sx_lock = 0; rw_lock_write_unlock(&(lock)->l); } while (0)\n",
       "#define pd_sx_again(lock) ((lock)->sx_recurse >= 0 && (lock)->sx_lock == (uintptr_t)curthread)\n"
       "#define sx_xlock(lock) do { if (pd_sx_again(lock)) (lock)->sx_recurse++; else { rw_lock_write_lock(&(lock)->l); "
       "(lock)->sx_lock = (uintptr_t)curthread; } } while (0)\n"
       "#define sx_xunlock(lock) do { if ((lock)->sx_recurse > 0) (lock)->sx_recurse--; else { (lock)->sx_lock = 0; "
       "rw_lock_write_unlock(&(lock)->l); } } while (0)\n"),
      ("#define sx_try_xlock(lock) (rw_lock_try_write_lock(&(lock)->l) ?",
       "#define sx_try_xlock(lock) (pd_sx_again(lock) ? ((lock)->sx_recurse++, 1) : rw_lock_try_write_lock(&(lock)->l) ?"),
      folder=f"{top}/src/Kernel/fbsdkpi/haiku/freebsd_network/compat/sys")
# sx_init_flags selbst bleibt, wie es ist: andere Aufrufer übergeben Schalter, die es bei PureDarwin gar nicht gibt. Es ist die einzige
# Sperre mit SX_RECURSE
patch("linux_80211.c",
      ("\tsx_init_flags(&lhw->lvif_sx, \"lhw-lvif\", SX_RECURSE | SX_DUPOK);\n",
       "\tsx_init_flags(&lhw->lvif_sx, \"lhw-lvif\", SX_RECURSE | SX_DUPOK);\n\tlhw->lvif_sx.sx_recurse = 0;\t/* ClokeOS: PD's macro drops SX_RECURSE */\n"),
      folder=lkpi)

# Antenne: allein für das WLAN, solange Bluetooth aus ist. pdbluetoothd setzt kern.pd_btcoex (kernel/wakeups.patch), wenn der
# Bluetooth-Teil derselben Karte läuft; dann teilen sich beide die Zeit. Umgeschaltet wird im laufenden Betrieb, die Verbindung bleibt
patch("main.c",
      ("int rtw_power_on(struct rtw_dev *rtwdev)\n{", """/* ClokeOS: gehört die Antenne dem WLAN allein? */
extern int pd_sysctlbyname(const char *, void *, size_t *, void *, size_t) __asm__("_sysctlbyname");
static bool pd_wifi_only = true;

static bool
pd_antenna_alone(struct rtw_dev *rtwdev)
{
	int on = 0;
	size_t size = sizeof(on);

	return !(rtwdev->efuse.btcoex && pd_sysctlbyname("kern.pd_btcoex", &on, &size, NULL, 0) == 0 && on != 0);
}

static void
pd_antenna_check(struct rtw_dev *rtwdev)
{
	if (pd_antenna_alone(rtwdev) == pd_wifi_only)
		return;
	pd_wifi_only = !pd_wifi_only;
	rtw_info(rtwdev, "antenna: %s\\n", pd_wifi_only ? "Wi-Fi alone" : "shared with Bluetooth");
	rtw_coex_power_on_setting(rtwdev);
	rtw_coex_init_hw_config(rtwdev, pd_wifi_only);
	rtwdev->coex.freeze = false;
	rtw_coex_wl_status_change_notify(rtwdev, 0);
}

int rtw_power_on(struct rtw_dev *rtwdev)
{"""),
      ("\twifi_only = !rtwdev->efuse.btcoex;\n", "\twifi_only = pd_wifi_only = pd_antenna_alone(rtwdev);\n"),
      ("static void rtw_watch_dog_work(struct work_struct *work)\n{", "static void pd_antenna_check(struct rtw_dev *rtwdev);\n\n"
       "static void rtw_watch_dog_work(struct work_struct *work)\n{"),
      ("\trtw_leave_lps(rtwdev);\n\trtw_coex_wl_status_check(rtwdev);\n",
       "\trtw_leave_lps(rtwdev);\n\tpd_antenna_check(rtwdev);\n\trtw_coex_wl_status_check(rtwdev);\n"))
patch("linux_80211.c", ("\tif (vif->bss_conf.chanctx_conf == chanctx_conf) {\n\t\tif (!changed_set) {",
                        "\tif (vif->bss_conf.chanctx_conf == chanctx_conf) {\n\t\t/* ClokeOS: Chip nach IPS wieder aufwecken */\n"
                        "\t\tlkpi_hw_conf_idle(hw, false);\n\t\tif (!changed_set) {"), folder=lkpi)

if debug:
    # LinuxKPI: TRACE, TRACEOK, SCAN, TRACE_STA, TRACE_MO, TRACE_TX(+DUMP), TRACE_RX(+DUMP) ohne Beacons; rtw88: PCI, FW, PS,
    # HW_SCAN, STATE, UNEXP. printf und hexdump der Kexte landen nicht im Log, kprintf schon
    patch("main.c", ("unsigned int rtw_debug_mask;", "unsigned int rtw_debug_mask = 0x80030411;"))
    p = f"{lkpi}/linux_80211.c"
    s = re.sub(r"(?<![A-Za-z0-9_])printf\(", "PD_SAY(", open(p).read())
    open(p, "w").write("#define LINUXKPI_DEBUG_80211 1\n"
                       "#define PD_SAY(...) do { if (pd_says > 0) { pd_says--; kprintf(__VA_ARGS__); } } while (0)\n"
                       "static int pd_says = 500;\n" + s)
    HEX = r'''#include "linux_80211.h"

static void
lkpi_dbg_hex_(const void *p, int len, const char *pre, int fl)
{
	static const char h[] = "0123456789abcdef";
	const unsigned char *b = p;
	char line[200];
	int i, n = 0;

	if (len > 64)
		len = 64;
	for (i = 0; i < len; i++) {
		line[n++] = h[b[i] >> 4];
		line[n++] = h[b[i] & 15];
		if ((i & 3) == 3)
			line[n++] = ' ';
	}
	line[n] = 0;
	PD_SAY("%s%d: %s\n", pre, len, line);
}
'''
    patch("linux_80211.c", ("int linuxkpi_debug_80211;", "int linuxkpi_debug_80211 = 0x113370;"),
          ('#include "linux_80211.h"\n', HEX),
          ('hexdump(mtod(m, const void *), m->m_len, "RAW TX (plain) ", 0);',
           'lkpi_dbg_hex_(mtod(m, const void *), m->m_len, "RAW TX (plain) ", 0);'),
          ('hexdump(mtod(m, const void *), m->m_len, "RX (raw) ", 0);',
           'lkpi_dbg_hex_(mtod(m, const void *), m->m_len, "RX (raw) ", 0);'), folder=lkpi)
    # jede Anmeldung bekommt ihre eigenen Meldungen
    s = open(p).read()
    s, n = re.subn(r"(^lkpi_sta_scan_to_auth\([^{]*\{\n)", r"\1\tpd_says = 900;\n", s, flags=re.M)
    assert n == 1
    open(p, "w").write(s)
    # der fertige Frame direkt vor dem Treiber, an beiden Stellen
    s = open(p).read()
    s = re.sub(r"^(\t+)(lkpi_80211_mo_tx\(hw, &control, skb\);)", r'\1lkpi_dbg_hex_(skb->data, skb->len, "TX skb ", 0);\n\1\2', s, flags=re.M)
    assert s.count('"TX skb "') == 2
    open(p, "w").write(s)
    patch("pci.c",
          # warum schlägt das Senden fehl (Ring voll / DMA-Fehler), und kommen Interrupts an?
          ("\t\treturn -ENOSPC;\n\n\tpkt_desc = skb_push",
           '\t\t{ rtw_info(rtwdev, "tx ring %d voll wp %u rp %u len %u\\n", (int)queue, ring->r.wp, ring->r.rp, ring->r.len); '
           "return -ENOSPC; }\n\n\tpkt_desc = skb_push"),
          ("\tif (dma_mapping_error(&rtwpci->pdev->dev, dma))\n\t\treturn -EBUSY;\n\n\t/* after this we got dma mapped",
           "\tif (dma_mapping_error(&rtwpci->pdev->dev, dma)) {\n"
           '\t\trtw_info(rtwdev, "tx dma_map fehlgeschlagen dma %llx len %u\\n", (unsigned long long)dma, (unsigned)skb->len);\n'
           "\t\treturn -EBUSY;\n\t}\n\n\t/* after this we got dma mapped"),
          ("\trtw_pci_irq_recognized(rtwdev, rtwpci, irq_status);\n\n\tif (irq_status[0] & IMR_MGNTDOK)",
           "\trtw_pci_irq_recognized(rtwdev, rtwpci, irq_status);\n"
           '\t{ static unsigned n; if (++n <= 60 || n % 100 == 0) rtw_info(rtwdev, "irq #%u st %08x %08x %08x %08x\\n", n, '
           "irq_status[0], irq_status[1], irq_status[2], irq_status[3]); }\n\n\tif (irq_status[0] & IMR_MGNTDOK)"),
          ("static irqreturn_t rtw_pci_interrupt_handler(int irq, void *dev)\n{",
           "static irqreturn_t rtw_pci_interrupt_handler(int irq, void *dev)\n{\n"
           '\t{ static unsigned h; if (++h <= 20) { struct rtw_dev *d_ = dev; rtw_info(d_, "irq-handler #%u\\n", h); } }'),
          # welche Frames liefert der Chip, und wie sieht der Deskriptor der Auth-Nachricht aus?
          ("\t\trtw_rx_query_rx_desc(rtwdev, rx_desc, &pkt_stat, &rx_status);\n",
           "\t\trtw_rx_query_rx_desc(rtwdev, rx_desc, &pkt_stat, &rx_status);\n"
           "\t\t{ static unsigned rn; u8 *q = rx_desc + pkt_desc_sz + pkt_stat.drv_info_sz + pkt_stat.shift; "
           "if (pkt_stat.pkt_len >= 2 && q[0] != 0x80 && ++rn <= 300) "
           'rtw_info(rtwdev, "rx len %u c2h %d crc %d fc %02x%02x\\n", (unsigned)pkt_stat.pkt_len, (int)pkt_stat.is_c2h, '
           "(int)pkt_stat.crc_err, q[0], q[1]); }\n"),
          ("\trtw_tx_fill_tx_desc(rtwdev, pkt_info, skb);\n\tdma = dma_map_single(",
           "\trtw_tx_fill_tx_desc(rtwdev, pkt_info, skb);\n"
           "\tif (pkt_desc[tx_pkt_desc_sz] == 0xb0) { __le32 *w = (__le32 *)pkt_desc; "
           'rtw_info(rtwdev, "txdesc %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x %08x\\n", '
           + ", ".join(f"le32_to_cpu(w[{i}])" for i in range(12)) + "); }\n\tdma = dma_map_single("))
    # Register beim Senden der Auth-Nachricht; laufen start/stop, und wird ein Frame verworfen, weil der Treiber nicht läuft?
    patch("tx.c", ("\trtw_tx_pkt_info_update(rtwdev, &pkt_info, control->sta, skb);\n",
                   '\tif (skb->len >= 2 && skb->data[0] == 0xb0) rtw_info(rtwdev, "tx auth: rcr %08x kanal %u mac %08x bssid %08x\\n", '
                   "rtw_read32(rtwdev, 0x0608), (unsigned)rtwdev->hal.current_channel, rtw_read32(rtwdev, 0x0610), "
                   "rtw_read32(rtwdev, 0x0618));\n\trtw_tx_pkt_info_update(rtwdev, &pkt_info, control->sta, skb);\n"))
    patch("mac80211.c",
          ("\tif (!test_bit(RTW_FLAG_RUNNING, rtwdev->flags)) {\n\t\tieee80211_free_txskb(hw, skb);",
           "\tif (!test_bit(RTW_FLAG_RUNNING, rtwdev->flags)) {\n"
           '\t\trtw_info(rtwdev, "tx verworfen, Treiber laeuft nicht\\n");\n\t\tieee80211_free_txskb(hw, skb);'),
          ("\tmutex_lock(&rtwdev->mutex);\n\trtw_core_stop(rtwdev);",
           '\trtw_info(rtwdev, "ops_stop\\n");\n\tmutex_lock(&rtwdev->mutex);\n\trtw_core_stop(rtwdev);'),
          ("\tmutex_lock(&rtwdev->mutex);\n\tret = rtw_core_start(rtwdev);\n\tmutex_unlock(&rtwdev->mutex);",
           "\tmutex_lock(&rtwdev->mutex);\n\tret = rtw_core_start(rtwdev);\n\tmutex_unlock(&rtwdev->mutex);\n"
           '\trtw_info(rtwdev, "ops_start ret %d\\n", ret);'))

patch("pci.h", ("\tbool rx_no_aspm;\n",
                "\tbool rx_no_aspm;\n\tstruct delayed_work pd_poll;\t/* ClokeOS: Wächter */\n\tu8 pd_rx_stuck, pd_irq_stuck;\n"
                "\tu32 pd_rescued;\n\tunsigned long pd_alert;\t/* bis dahin oft nachsehen (jiffies) */\n\tint pd_dump;\t\t/* Ausgaben nach der Auth-Nachricht */\n"))

DUMP = r'''
	if (rtwpci->pd_dump > 0) {
		u8 lcfg = 0xff;
		u16 lnk = 0xffff;

		rtwpci->pd_dump--;
		if (rtwpci->pd_dump % 10 == 0) {
			rtw_dbi_read8(rtwdev, RTK_PCIE_LINK_CFG, &lcfg);
			pcie_capability_read_word(rtwpci->pdev, PCI_EXP_LNKCTL, &lnk);
			rtw_info(rtwdev, "pd: %d himr %08x hisr %08x rxidx %08x ring %u cr %08x rcr %08x flt %08x %08x\n",
				 rtwpci->pd_dump, rtw_read32(rtwdev, RTK_PCI_HIMR0), rtw_read32(rtwdev, RTK_PCI_HISR0),
				 rtw_read32(rtwdev, RTK_PCI_RXBD_IDX_MPDUQ), nr, rtw_read32(rtwdev, 0x100),
				 rtw_read32(rtwdev, 0x608), rtw_read32(rtwdev, 0x6a0), rtw_read32(rtwdev, 0x6a4));
			rtw_info(rtwdev, "pd: link %02x lnkctl %04x igi %08x cca %08x ofdmfa %08x cckfa %08x rf18 %05x rf00 %05x rfe %08x %08x coex %08x %08x txp %08x\n",
				 lcfg, lnk, rtw_read32(rtwdev, 0xc50), rtw_read32(rtwdev, 0xf08), rtw_read32(rtwdev, 0xf48),
				 rtw_read32(rtwdev, 0xa5c), rtw_read_rf(rtwdev, RF_PATH_A, 0x18, RFREG_MASK),
				 rtw_read_rf(rtwdev, RF_PATH_A, 0x00, RFREG_MASK), rtw_read32(rtwdev, 0x64),
				 rtw_read32(rtwdev, 0xcb4), rtw_read32(rtwdev, 0x6c0), rtw_read32(rtwdev, 0x6c4),
				 rtw_read32(rtwdev, 0x520));
		}
	}
''' if debug else ""

POLL = r'''
/* ClokeOS: holt Empfangsdaten und Interrupts nach, die zwei Runden lang liegen geblieben sind */
static void rtw_pci_pd_poll(struct work_struct *work)
{
	struct rtw_pci *rtwpci = container_of(to_delayed_work(work), struct rtw_pci, pd_poll);
	struct rtw_dev *rtwdev = container_of((void *)rtwpci, struct rtw_dev, priv);
	u32 nr, pend;

	if (!rtwpci->running)
		return;
	nr = rtw_pci_get_hw_rx_ring_nr(rtwdev, rtwpci);
	pend = rtw_read32(rtwdev, RTK_PCI_HISR0) & rtwpci->irq_mask[0];
	rtwpci->pd_rx_stuck = nr ? rtwpci->pd_rx_stuck + 1 : 0;
	rtwpci->pd_irq_stuck = pend ? rtwpci->pd_irq_stuck + 1 : 0;
	if (rtwpci->pd_irq_stuck >= 2 || rtwpci->pd_rx_stuck >= 2) {
		rtwpci->pd_alert = jiffies + msecs_to_jiffies(30000);
		if (++rtwpci->pd_rescued <= 20 || rtwpci->pd_rescued % 500 == 0)
			rtw_info(rtwdev, "pd: hole Interrupt nach #%u (hisr %08x, %u Frames)\n",
				 rtwpci->pd_rescued, pend, nr);
		if (rtwpci->pd_irq_stuck >= 2) {
			rtw_pci_disable_interrupt(rtwdev, rtwpci);
			rtw_pci_interrupt_threadfn(0, rtwdev);
		} else {
			napi_schedule(&rtwpci->napi);
		}
		rtwpci->pd_irq_stuck = rtwpci->pd_rx_stuck = 0;
	}
''' + DUMP + r'''
	/* 50 Mal in der Sekunde nur 30 s nach dem Start und nach jedem Hänger, sonst 5 Mal: das Nachsehen weckt den Prozessor.
	 * Liegt gerade etwas, entscheidet erst die nächste Runde, ob es hängt; die kommt dann schnell. */
	if (rtwpci->running)
		schedule_delayed_work(&rtwpci->pd_poll, msecs_to_jiffies(
			(long)(rtwpci->pd_alert - jiffies) > 0 || rtwpci->pd_dump > 0 || nr || pend ? 20 : 200));
}

static int rtw_pci_io_mapping(struct rtw_dev *rtwdev,'''

patch("pci.c",
      # Wächter an- und abmelden
      ("static int rtw_pci_start(struct rtw_dev *rtwdev)\n{",
       "static irqreturn_t rtw_pci_interrupt_threadfn(int irq, void *dev);\n"
       "static int rtw_dbi_read8(struct rtw_dev *rtwdev, u16 addr, u8 *value);\nstatic void rtw_pci_pd_poll(struct work_struct *work);\n\n"
       "static int rtw_pci_start(struct rtw_dev *rtwdev)\n{"),
      ("\trtw_pci_enable_interrupt(rtwdev, rtwpci, false);\n\tspin_unlock_bh(&rtwpci->irq_lock);\n\n\treturn 0;\n}",
       "\trtw_pci_enable_interrupt(rtwdev, rtwpci, false);\n\tspin_unlock_bh(&rtwpci->irq_lock);\n"
       "\trtwpci->pd_alert = jiffies + msecs_to_jiffies(30000);\n"
       "\tschedule_delayed_work(&rtwpci->pd_poll, msecs_to_jiffies(20));\n\n\treturn 0;\n}"),
      ("\tsynchronize_irq(pdev->irq);\n\trtw_pci_napi_stop(rtwdev);\n",
       "\tcancel_delayed_work_sync(&rtwpci->pd_poll);\n\tsynchronize_irq(pdev->irq);\n\trtw_pci_napi_stop(rtwdev);\n"),
      ("\tnetif_napi_add(rtwpci->netdev, &rtwpci->napi, rtw_pci_napi_poll);\n",
       "\tnetif_napi_add(rtwpci->netdev, &rtwpci->napi, rtw_pci_napi_poll);\n\tINIT_DELAYED_WORK(&rtwpci->pd_poll, rtw_pci_pd_poll);\n"),
      ("\nstatic int rtw_pci_io_mapping(struct rtw_dev *rtwdev,", POLL),
      # ASPM/CLKREQ aus; link_ctrl ohne die Bits, damit link_ps() L1 nie wieder anschaltet
      ("\tif (link_ctrl & PCI_EXP_LNKCTL_CLKREQ_EN)\n\t\trtw_pci_clkreq_set(rtwdev, true);\n",
       "\trtw_info(rtwdev, \"pd: PCIe-Link %04x, schalte ASPM und CLKREQ aus\\n\", link_ctrl);\n"
       "\tpcie_capability_clear_word(pdev, PCI_EXP_LNKCTL, PCI_EXP_LNKCTL_ASPMC | PCI_EXP_LNKCTL_CLKREQ_EN);\n"
       "\trtw_pci_clkreq_set(rtwdev, false);\n\trtw_pci_aspm_set(rtwdev, false);\n"
       "\tlink_ctrl &= ~(PCI_EXP_LNKCTL_ASPMC | PCI_EXP_LNKCTL_CLKREQ_EN);\n"))

patch("main.c", ("bool rtw_disable_lps_deep_mode;\n", "bool rtw_disable_lps_deep_mode = true;\t/* ClokeOS */\n"))
patch("ps.c", ("int rtw_enter_ips(struct rtw_dev *rtwdev)\n{\n",
               "int rtw_enter_ips(struct rtw_dev *rtwdev)\n{\n\treturn 0;\t/* ClokeOS: Chip bleibt an */\n\n"))

prep = "\trtw_coex_connect_notify(rtwdev, COEX_ASSOCIATE_START);\n\trtw_chip_prepare_tx(rtwdev);\n"
new = "\trtw_set_channel(rtwdev);\t/* ClokeOS */\n\trtw_coex_connect_notify(rtwdev, COEX_ASSOCIATE_START);\n"
if debug:
    new += ("\t{\n\t\tstatic unsigned int n;\n\n"
            "\t\trtw_info(rtwdev, \"pd: Anmeldung #%u, Kalibrierung %d\\n\", ++n, (int)rtwdev->need_rfk);\n\t}\n")
new += "\trtw_chip_prepare_tx(rtwdev);\n"
if debug:
    new += "\t((struct rtw_pci *)rtwdev->priv)->pd_dump = 100;\n"
patch("mac80211.c", (prep, new))
if debug:
    s = open(f"{d}/mac80211.c").read()
    if '#include "pci.h"' not in s:
        patch("mac80211.c", ('#include "main.h"\n', '#include "main.h"\n#include <linux/pci.h>\n#include "pci.h"\n'))
