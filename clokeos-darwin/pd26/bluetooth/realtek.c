// realtek.c - Firmware für Realteks Bluetooth-Bausteine, etwa den im RTL8821CE (WLAN und Bluetooth auf einer Karte) oder in USB-Sticks
// mit RTL8761B. Sie laufen aus ihrem ROM an und bekommen danach eine Verbesserung ("epatch"), die in /usr/share/firmware/rtl_bt liegt.
// Und: Eine solche Karte hat eine Antenne für beides. Das WLAN teilt sie erst, wenn Bluetooth läuft (kern.pd_btcoex, kernel/README).
//
// Die Datei: "Realtech", Fassung (32 Bit), Anzahl n (16 Bit), dann n Bausteinfassungen (16 Bit), n Längen (16 Bit), n Orte (32 Bit), die
// Verbesserungen und am Ende die Kennung 51 04 fd 77. Davor stehen rückwärts zu lesende Einträge: Art, Länge, Inhalt; Art 0 nennt die
// Baureihe. Welche Verbesserung passt, sagt die Fassung des ROMs (Befehl fc6d) plus eins.

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

#ifndef REALTEK_TEST                       // test/realtek_test.c bringt seine eigenen Ersatzstücke mit
#include "pdbt.h"
#endif

#define LE16(p) ((uint16_t)((p)[0] | (p)[1] << 8))
#define LE32(p) ((uint32_t)LE16(p) | (uint32_t)LE16((p) + 2) << 16)
#define PIECE 252
#define BIGGEST (512 * 1024)

const char *bt_firmware_dir;               // statt der beiden Ordner unten (Option -F, für Tests)
char bt_firmware_missing[64];              // für die Einstellungen: welche Datei fehlt

static const struct chip {
	uint16_t lmp, rev;
	uint8_t version, project;
	bool config, wifi;                 // braucht die Datei _config.bin; sitzt mit dem WLAN auf einer Karte
	const char *name;
} chips[] = {
	{ 0x8723, 0x000b, 6, 1, false, true, "rtl8723b" },   { 0x8723, 0x000d, 8, 9, true, true, "rtl8723d" },
	{ 0x8821, 0x000a, 6, 2, false, true, "rtl8821a" },   { 0x8821, 0x000c, 8, 10, false, true, "rtl8821c" },
	{ 0x8761, 0x000a, 6, 3, false, false, "rtl8761a" },  { 0x8761, 0x000b, 10, 14, false, false, "rtl8761bu" },
	{ 0x8822, 0x000b, 7, 8, true, true, "rtl8822b" },    { 0x8822, 0x000c, 10, 13, false, true, "rtl8822cu" },
	{ 0x8852, 0x000a, 11, 18, false, true, "rtl8852au" },
};
static bool shares_antenna;

static const struct chip *
match(const uint8_t *v)
{
	for (size_t i = 0; i < sizeof(chips) / sizeof(chips[0]); i++)
		if (chips[i].lmp == LE16(v + 7) && chips[i].rev == LE16(v + 2) && chips[i].version == v[1])
			return &chips[i];
	return NULL;
}

static uint8_t *
read_file(const char *name, size_t *n)
{
	const char *const dirs[] = { bt_firmware_dir != NULL ? bt_firmware_dir : "/Library/Firmware", "/usr/share/firmware" };
	char path[512];
	struct stat st;
	uint8_t *b = NULL;

	*n = 0;
	for (int i = 0; b == NULL && i < (bt_firmware_dir != NULL ? 1 : 2); i++) {
		snprintf(path, sizeof(path), "%s/%s", dirs[i], name);
		int fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (fstat(fd, &st) == 0 && st.st_size > 0 && st.st_size <= BIGGEST && (b = malloc((size_t)st.st_size)) != NULL) {
			if (read(fd, b, (size_t)st.st_size) == st.st_size)
				*n = (size_t)st.st_size;
			else {
				free(b);
				b = NULL;
			}
		}
		close(fd);
	}
	return b;
}

// die Verbesserung für dieses ROM, dahinter die Einstellungen; NULL, wenn die Datei nicht passt
static uint8_t *
assemble(const uint8_t *f, size_t n, const uint8_t *config, size_t cn, const struct chip *c, uint8_t rom, size_t *out)
{
	static const uint8_t mark[4] = { 0x51, 0x04, 0xfd, 0x77 };
	size_t at = n - 4;
	int project = -1;

	if (n < 14 + 8 + 4 + 3 || memcmp(f, "Realtech", 8) != 0 || memcmp(f + at, mark, 4) != 0)
		return NULL;
	while (project < 0 && at >= 14 + 2) {
		uint8_t what = f[--at], len = f[--at];
		if (what == 0xff || len == 0 || len > at - 14)
			break;
		if (what == 0 && len == 1)
			project = f[at - 1];
		at -= len;
	}
	if (project != c->project)
		return NULL;
	uint32_t version = LE32(f + 8);
	size_t count = LE16(f + 12);
	if (count == 0 || count > (n - 14) / 8)
		return NULL;
	const uint8_t *rev = f + 14, *length = rev + 2 * count, *place = length + 2 * count;
	for (size_t i = 0; i < count; i++) {
		size_t len = LE16(length + 2 * i), from = LE32(place + 4 * i);
		if (LE16(rev + 2 * i) != rom + 1)
			continue;
		if (len < 4 || from > n || len > n - from)
			return NULL;
		uint8_t *b = malloc(len + cn);
		if (b == NULL)
			return NULL;
		memcpy(b, f + from, len);
		for (int k = 0; k < 4; k++)            // an ihrem Ende steht die Fassung der ganzen Datei
			b[len - 4 + (size_t)k] = (uint8_t)(version >> 8 * k);
		if (cn > 0)
			memcpy(b + len, config, cn);
		*out = len + cn;
		return b;
	}
	return NULL;
}

// in Stücken von 252 Byte; gezählt wird 0 bis 127 und dann wieder ab 1, das letzte Stück trägt das oberste Bit
static int
send_all(const uint8_t *b, size_t n)
{
	uint8_t p[1 + PIECE], r[8];
	int count = 0;

	for (size_t at = 0;; at += PIECE) {
		size_t len = n - at < PIECE ? n - at : PIECE;
		bool last = n - at < PIECE;
		p[0] = (uint8_t)(count | (last ? 0x80 : 0));
		memcpy(p + 1, b + at, len);
		int k = hci_raw_cmd(0xfc20, p, (uint8_t)(1 + len), r, sizeof(r), 2000);
		if (k == -ENXIO || k == -EOVERFLOW)
			return k;
		if (k < 1 || r[0] != 0) {
			pdbt_log("realtek: piece %zu of %zu refused (%d)\n", at / PIECE, n / PIECE + 1, k < 1 ? k : r[0]);
			return -EIO;
		}
		if (last)
			return 0;
		count = count == 0x7f ? 1 : count + 1;
	}
}

// v: Antwort auf "Read Local Version" (Status, HCI, Fassung, LMP, Hersteller, Unterfassung). Wahr ist das Ergebnis auch ohne Firmware: aus dem
// ROM allein geht ein Teil. Nur ein verschwundenes Gerät ist ein Fehler
int
realtek_setup(uint8_t *v)
{
	const struct chip *c = match(v);
	uint8_t r[16];
	char name[64];
	size_t n, cn = 0, pn = 0;

	if (c == NULL) {
		// lief schon mit Firmware (der Dienst ist neu gestartet): zurück ins ROM und von vorn
		int k = hci_raw_cmd(0xfc66, NULL, 0, r, sizeof(r), 300);
		if (k == -ENXIO || k == -EOVERFLOW)
			return k;
		usleep(200000);
		k = hci_raw_cmd(0x1001, NULL, 0, r, sizeof(r), 2000);
		if (k == -ENXIO || k == -EOVERFLOW)
			return k;
		if (k >= 9 && r[0] == 0)
			memcpy(v, r, 9);
		if ((c = match(v)) == NULL) {
			pdbt_log("realtek: unknown chip %04x rev %04x HCI %u, used as it is\n", LE16(v + 7), LE16(v + 2), v[1]);
			return 0;
		}
	}
	int k = hci_raw_cmd(0xfc6d, NULL, 0, r, sizeof(r), 2000);
	if (k == -ENXIO || k == -EOVERFLOW)
		return k;
	uint8_t rom = k >= 2 && r[0] == 0 ? r[1] : 0;
	snprintf(name, sizeof(name), "rtl_bt/%s_config.bin", c->name);
	uint8_t *config = read_file(name, &cn);
	if (config == NULL && c->config)
		snprintf(bt_firmware_missing, sizeof(bt_firmware_missing), "%s", name);
	snprintf(name, sizeof(name), "rtl_bt/%s_fw.bin", c->name);
	uint8_t *f = read_file(name, &n);
	if (f == NULL)
		snprintf(bt_firmware_missing, sizeof(bt_firmware_missing), "%s", name);
	if (bt_firmware_missing[0] != 0) {
		pdbt_log("realtek: %s needs %s, which is not installed\n", c->name, bt_firmware_missing);
		free(config);
		free(f);
		return 0;
	}
	uint8_t *b = assemble(f, n, config, cn, c, rom, &pn);
	free(config);
	free(f);
	if (b == NULL) {
		pdbt_log("realtek: %s has nothing for ROM version %u\n", name, rom);
		return 0;
	}
	k = send_all(b, pn);
	free(b);
	if (k == -ENXIO || k == -EOVERFLOW)
		return k;
	if (k == 0) {
		int m = hci_raw_cmd(0x1001, NULL, 0, r, sizeof(r), 2000);
		if (m == -ENXIO || m == -EOVERFLOW)
			return m;
		shares_antenna = c->wifi;
		pdbt_log("realtek: %s, ROM %u, %zu bytes loaded, now %04x%04x\n", c->name, rom, pn, m >= 9 ? LE16(r + 7) : 0, m >= 9 ? LE16(r + 2) : 0);
	}
	return 0;
}

// Das WLAN derselben Karte soll die Antenne teilen (rtw88 liest das alle zwei Sekunden, wifi-fixes.py). Nur wenn der Bluetooth-Teil seine
// Firmware hat und gebraucht wird: Geteilt bekommt das WLAN weniger, und wer kein Bluetooth-Gerät hat, soll davon nichts merken
void
realtek_antenna(bool needed)
{
	static int before = -1;
	int v = needed && shares_antenna;

	if (v == before)
		return;
	if (before >= 0)
		pdbt_log("realtek: antenna %s\n", v ? "shared with Wi-Fi" : "left to Wi-Fi");
	before = v;
	(void)sysctlbyname("kern.pd_btcoex", NULL, NULL, &v, sizeof(v));
}
