// vpad – simulierter Gamepad für Tests ohne Hardware (nur root; Berechtigung in vpad.entitlements).
//   vpad <ds4|generic|kbd> [fifo]     liest Befehle von stdin oder aus dem Fifo, je Zeile:
//     b <n> <0|1>   Taste n (HID, ab 1)      h <0..8>   Steuerkreuz (0 oben, im Uhrzeigersinn, 8 Mitte)
//     k <n> <0|1>   Taste n einer Tastatur (HID-Nutzung, 4 = A; nur kbd: Gegenprobe, dass Programme sie nicht mitlesen)
//     a <i> <0..255>  Achse i in der Reihenfolge des Deskriptors      s <ms>  warten      q  Ende
// Ausgabeberichte (Vibration) schreibt vpad auf stdout.
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDKeys.h>
#include <IOKit/hidsystem/IOHIDUserDevice.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// DualShock 4 (054c:09cc) über USB: Bericht 1 wie beim echten Gerät, Bericht 5 = Vibration und Licht
static const uint8_t ds4_desc[] = {
	0x05, 0x01, 0x09, 0x05, 0xa1, 0x01, 0x85, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x32, 0x09, 0x35, 0x15, 0x00, 0x26, 0xff, 0x00,
	0x75, 0x08, 0x95, 0x04, 0x81, 0x02, 0x09, 0x39, 0x15, 0x00, 0x25, 0x07, 0x35, 0x00, 0x46, 0x3b, 0x01, 0x65, 0x14, 0x75, 0x04,
	0x95, 0x01, 0x81, 0x42, 0x65, 0x00, 0x05, 0x09, 0x19, 0x01, 0x29, 0x0e, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0e, 0x81,
	0x02, 0x06, 0x00, 0xff, 0x09, 0x20, 0x75, 0x06, 0x95, 0x01, 0x15, 0x00, 0x25, 0x7f, 0x81, 0x02, 0x05, 0x01, 0x09, 0x33, 0x09,
	0x34, 0x15, 0x00, 0x26, 0xff, 0x00, 0x75, 0x08, 0x95, 0x02, 0x81, 0x02, 0x06, 0x00, 0xff, 0x09, 0x21, 0x95, 0x36, 0x81, 0x02,
	0x85, 0x05, 0x09, 0x22, 0x95, 0x1f, 0x91, 0x02, 0xc0};
// einfacher USB-Joystick ohne Berichtsnummer: 4 Achsen, Steuerkreuz, 12 Tasten
static const uint8_t gen_desc[] = {
	0x05, 0x01, 0x09, 0x04, 0xa1, 0x01, 0x15, 0x00, 0x26, 0xff, 0x00, 0x75, 0x08, 0x95, 0x04, 0x09, 0x30, 0x09, 0x31, 0x09, 0x32,
	0x09, 0x35, 0x81, 0x02, 0x09, 0x39, 0x15, 0x00, 0x25, 0x07, 0x35, 0x00, 0x46, 0x3b, 0x01, 0x65, 0x14, 0x75, 0x04, 0x95, 0x01,
	0x81, 0x42, 0x65, 0x00, 0x05, 0x09, 0x19, 0x01, 0x29, 0x0c, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0c, 0x81, 0x02, 0xc0};

// Tastatur: 8 Umschalttasten, dann 6 gedrückte Tasten
static const uint8_t kbd_desc[] = {
	0x05, 0x01, 0x09, 0x06, 0xa1, 0x01, 0x05, 0x07, 0x19, 0xe0, 0x29, 0xe7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
	0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x25, 0x65, 0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00, 0xc0};

static IOReturn set_report(void *ref, IOHIDReportType type, uint32_t id, uint8_t *r, CFIndex n)
{
	(void)ref;
	printf("Ausgabe Art %d Bericht %u:", (int)type, id);
	for (CFIndex i = 0; i < n && i < 12; i++) printf(" %02x", r[i]);
	printf("\n");
	fflush(stdout);
	return kIOReturnSuccess;
}

int main(int argc, char **argv)
{
	int ds4 = argc > 1 && !strcmp(argv[1], "ds4"), kbd = argc > 1 && !strcmp(argv[1], "kbd");
	if (argc < 2 || (!ds4 && !kbd && strcmp(argv[1], "generic"))) { fprintf(stderr, "Aufruf: vpad <ds4|generic|kbd> [fifo]\n"); return 2; }
	CFMutableDictionaryRef p = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDataRef d = kbd ? CFDataCreate(NULL, kbd_desc, sizeof kbd_desc) : ds4 ? CFDataCreate(NULL, ds4_desc, sizeof ds4_desc) : CFDataCreate(NULL, gen_desc, sizeof gen_desc);
	CFDictionarySetValue(p, CFSTR(kIOHIDReportDescriptorKey), d);
	int vid = ds4 ? 0x054c : 0x0079, pid = ds4 ? 0x09cc : kbd ? 0x0007 : 0x0006, ver = ds4 ? 0x0100 : 0x0110;
	CFDictionarySetValue(p, CFSTR(kIOHIDVendorIDKey), CFNumberCreate(NULL, kCFNumberIntType, &vid));
	CFDictionarySetValue(p, CFSTR(kIOHIDProductIDKey), CFNumberCreate(NULL, kCFNumberIntType, &pid));
	CFDictionarySetValue(p, CFSTR(kIOHIDVersionNumberKey), CFNumberCreate(NULL, kCFNumberIntType, &ver));
	CFDictionarySetValue(p, CFSTR(kIOHIDTransportKey), CFSTR("USB"));
	CFDictionarySetValue(p, CFSTR(kIOHIDManufacturerKey), ds4 ? CFSTR("Sony Interactive Entertainment") : CFSTR("DragonRise Inc."));
	CFDictionarySetValue(p, CFSTR(kIOHIDProductKey), ds4 ? CFSTR("Wireless Controller") : kbd ? CFSTR("Test Keyboard") : CFSTR("Generic USB Joystick"));
	IOHIDUserDeviceRef dev = IOHIDUserDeviceCreateWithProperties(NULL, p, 0);
	if (!dev) { fprintf(stderr, "vpad: Gerät nicht angelegt (root? Berechtigung?)\n"); return 1; }
	IOHIDUserDeviceRegisterSetReportBlock(dev, ^IOReturn(IOHIDReportType t, uint32_t id, const uint8_t *r, CFIndex n) {
		return set_report(NULL, t, id, (uint8_t *)r, n);
	});
	IOHIDUserDeviceSetDispatchQueue(dev, dispatch_queue_create("vpad", NULL));
	IOHIDUserDeviceSetCancelHandler(dev, ^{});
	IOHIDUserDeviceActivate(dev);
	printf("vpad: %s bereit\n", argv[1]);
	fflush(stdout);
	uint8_t r[64] = {0};
	size_t n = ds4 ? 64 : kbd ? 8 : 6;
	uint8_t *ax = ds4 ? r + 1 : r, *bt = ds4 ? r + 5 : r + 4;   // Tasten beginnen nach den 4 Bit des Steuerkreuzes
	if (ds4) r[0] = 1;
	if (!kbd) { memset(ax, 0x80, 4); bt[0] = 8; }
	char line[128];
	do {
		FILE *in = argc > 2 ? fopen(argv[2], "r") : stdin;
		if (!in) { perror(argv[2]); return 1; }
		while (fgets(line, sizeof line, in)) {
			int x = 0, y = 0;
			char c = 0;
			sscanf(line, " %c %d %d", &c, &x, &y);
			if (c == 'q') return 0;
			else if (c == 's') { usleep((useconds_t)x * 1000); continue; }
			else if (kbd) { if (c != 'k') continue; r[2] = y ? (uint8_t)x : 0; }
			else if (c == 'b' && x >= 1 && x <= 14) { int b = x + 3; if (y) bt[b / 8] |= 1 << b % 8; else bt[b / 8] &= ~(1 << b % 8); }
			else if (c == 'h') bt[0] = (bt[0] & 0xf0) | (x & 15);
			else if (c == 'a' && x >= 0 && x < (ds4 ? 6 : 4)) { if (x < 4) ax[x] = (uint8_t)y; else r[8 + x - 4] = (uint8_t)y; }
			else continue;
			IOReturn e = IOHIDUserDeviceHandleReportWithTimeStamp(dev, mach_absolute_time(), r, (CFIndex)n);
			if (e) { printf("vpad: Bericht abgelehnt 0x%x\n", e); fflush(stdout); }
		}
		if (in != stdin) fclose(in);
	} while (argc > 2);
	return 0;
}
