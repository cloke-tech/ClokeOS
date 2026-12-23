// Gemeinsam für tux-input (Dienst) und tux (input.c): Aufbau von <Laufzeitordner>/tux-input
//   dev/event<N>     Unix-Socket, liefert struct input_event (24 Bytes) wie /dev/input/event<N>
//   caps/event<N>    struct tux_input_caps, vom Dienst laufend nachgeführt (EVIOCG*)
//   sys/, udev/      erscheinen im Linux-Programm als /sys und /run/udev
//   mon/<pid>-<fd>   Datagramm-Sockets der Programme, die auf udev-Meldungen warten (Netlink); Absender ist udevd
#pragma once
#include <stdint.h>

#define TUX_INPUT_MAGIC 0x31495854u   // "TXI1"
#define TUX_INPUT_MINOR 64            // /dev/input/event0 ist 13:64

struct tux_input_event { int64_t sec, usec; uint16_t type, code; int32_t value; };
struct tux_input_abs { int32_t value, min, max, fuzz, flat, res; };
struct tux_input_caps {
	uint32_t magic;
	uint16_t bus, vendor, product, version;
	char name[128], phys[64], uniq[64];
	uint8_t ev[8], key[96], abs[8], ff[16];
	uint8_t state[96];                 // gedrückte Tasten
	struct tux_input_abs ai[64];
};

// Nachrichten von tux an den Dienst, im Strom der input_event (Linux benutzt diese Typen nicht)
enum { TUX_EV_UPLOAD = 0x7f0, TUX_EV_ERASE, TUX_EV_CLOCK };   // UPLOAD: code = Kennung, value = stark<<16 | schwach, sec = Dauer in ms
