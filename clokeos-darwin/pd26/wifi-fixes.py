#!/usr/bin/env python3
"""Korrekturen am rtw88-Treiber für PureDarwin (von wifi.sh aufgerufen): wifi-fixes.py <rtw88-Ordner> <debug 0|1>

Befund am HP 15s (RTL8821CE): Während eines Scans wird empfangen, nach der Auth-Nachricht kommt nur noch das ACK und dann
zwei Sekunden lang kein Interrupt, auch keine Beacons. Der Empfang steht also ganz.

1. ASPM: Linux schützt den 8821CE vor PCIe-L1, wenn die Bridge darüber von Intel ist. PureDarwin zeigt den Treibern keine
   Bridges, der Schutz greift nie. Deshalb L1 und CLKREQ in beiden Stellen (PCIe-Konfiguration, Realteks LINK_CFG) ausschalten.
2. IPS/Deep-LPS: Der Chip bleibt an, statt sich zwischen Scan und Anmeldung abzuschalten.
3. Kanal: vor der Auth-Nachricht den Kanal sicher einstellen (das tat sonst nur das Aufwachen aus IPS).
4. Wächter: Alle 20 ms nachsehen, ob Empfangsdaten oder Interrupts liegen geblieben sind, und sie dann abarbeiten.
Mit debug=1 zusätzlich: Zustand des Chips in den zwei Sekunden nach jeder Auth-Nachricht, und jede zweite Anmeldung läuft
ohne RF-Kalibrierung (sie läuft nur vor der Auth-Nachricht, nie beim Scannen).
"""
import sys

d, debug = sys.argv[1], sys.argv[2] == "1"


def patch(name, *pairs):
    p = f"{d}/{name}"
    s = open(p).read()
    for a, b in pairs:
        if s.count(a) != 1:
            sys.exit(f"wifi-fixes: Stelle in {name} {s.count(a)}x gefunden: {a[:70]!r}")
        s = s.replace(a, b)
    open(p, "w").write(s)


patch("pci.h", ("\tbool rx_no_aspm;\n",
                "\tbool rx_no_aspm;\n\tstruct delayed_work pd_poll;\t/* ClokeOS: Wächter */\n\tu8 pd_rx_stuck, pd_irq_stuck;\n"
                "\tu32 pd_rescued;\n\tint pd_dump;\t\t/* Ausgaben nach der Auth-Nachricht */\n"))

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
	if (rtwpci->running)
		schedule_delayed_work(&rtwpci->pd_poll, msecs_to_jiffies(20));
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
    new += ("\t{\n\t\tstatic unsigned int n;\n\n\t\tif (++n % 2 == 0)\n\t\t\trtwdev->need_rfk = false;\n"
            "\t\trtw_info(rtwdev, \"pd: Anmeldung #%u, Kalibrierung %d\\n\", n, (int)rtwdev->need_rfk);\n\t}\n")
new += "\trtw_chip_prepare_tx(rtwdev);\n"
if debug:
    new += "\t((struct rtw_pci *)rtwdev->priv)->pd_dump = 100;\n"
patch("mac80211.c", (prep, new))
if debug:
    s = open(f"{d}/mac80211.c").read()
    if '#include "pci.h"' not in s:
        patch("mac80211.c", ('#include "main.h"\n', '#include "main.h"\n#include <linux/pci.h>\n#include "pci.h"\n'))
