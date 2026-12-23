#!/usr/bin/env python3
# Tabelle der NVIDIA-Karten für cloke-graphics aus pci.ids: Gerätekennung, Chip und Name je Zeile.
#   nvidia-cards.py <pci.ids> > nvidia-cards.txt
import re, sys

CHIP = re.compile(r"^(G[FKMPVAB]\d{2,3}[A-Z]*|TU\d{3}[A-Z]*|AD\d{3}[A-Z]*|GH100[A-Z]*|G\d{2}[A-Z]*|GT\d{3}[A-Z]*|NV\w+|C\d{2}\w*|MCP\w+)\b"
                  r"\s*(?:/\s*\w+\s*)?(.*)$")
OTHER = re.compile(r"Audio|USB|Serial|UCSI|Bridge|Controller$|SMBus|Ethernet|IDE|SATA|Memory")

print("# NVIDIA graphics cards: PCI device ID, chip, name.\n"
      "# Taken from the PCI ID Repository (https://pci-ids.ucw.cz/) by way of hwdata, under the GPL version 2 or later\n"
      "# or the 3-clause BSD licence.")
nvidia, count = False, 0
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    if re.match(r"^[0-9a-f]{4}  ", line):
        nvidia = line.startswith("10de")
    elif nvidia and re.match(r"^\t[0-9a-f]{4}  ", line):
        device, text = line.strip().split("  ", 1)
        chip = CHIP.match(text)
        if not chip:
            continue
        # der Handelsname steht in eckigen Klammern; ohne sie können es auch der Ton- oder USB-Teil der Karte sein
        name = re.search(r"\[(.+)\]", chip[2])
        if not name and OTHER.search(chip[2]):
            continue
        print(device, chip[1], (name[1] if name else chip[2]).strip() or f"NVIDIA {chip[1]}")
        count += 1
if count < 1000:
    sys.exit("nvidia-cards.py: pci.ids sieht anders aus als erwartet")
