/* input_conf.c - siehe input_conf.h */
#include "input_conf.h"
#include "internal.h"
#include "keyboard.h"
#include "pointer.h"
#include "seat.h"
#include "swc.h"
#include "util.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define CONF "/Library/Preferences/org.puredarwin.argon.conf"

enum { KEY_ESC = 1, KEY_LEFTCTRL = 29, KEY_LEFTALT = 56, KEY_CAPSLOCK = 58, KEY_RIGHTALT = 100, KEY_LEFTMETA = 125, KEY_RIGHTMETA = 126 };
enum { NOTHING = 0xffff }; /* gedrückt, aber abgeschaltet */

static struct {
	int repeat, delay;
	bool swap, natural, left;
	uint16_t caps;
	double scroll, size;
} conf = { .caps = KEY_CAPSLOCK, .scroll = 1, .size = 1 };

static double
between(const char *text, double low, double high, double preset)
{
	char *end;
	double v = strtod(text, &end);

	return end == text || !(v >= low) ? preset : v > high ? high : v;
}

void
input_conf_poll(uint32_t time)
{
	static bool known;
	static uint32_t checked;
	static struct timespec seen;
	static int preset_rate, preset_delay;
	struct timespec changed = { 0 };
	struct stat st;
	char line[128];
	double size = conf.size;
	int repeat = conf.repeat, delay = conf.delay;
	FILE *f;

	if (known && (uint32_t)(time - checked) < 1000)
		return;
	checked = time;
	if (stat(CONF, &st) == 0)
		changed = st.st_mtimespec;
	if (known && changed.tv_sec == seen.tv_sec && changed.tv_nsec == seen.tv_nsec)
		return;
	if (!known) {
		preset_rate = repeat = swc_repeat_rate;
		preset_delay = delay = swc_repeat_delay;
	}
	known = true;
	seen = changed;

	memset(&conf, 0, sizeof(conf));
	conf.repeat = preset_rate;
	conf.delay = preset_delay;
	conf.caps = KEY_CAPSLOCK;
	conf.scroll = conf.size = 1;
	if (changed.tv_sec != 0 && (f = fopen(CONF, "r"))) {
		while (fgets(line, sizeof(line), f)) {
			char *value = strchr(line, '=');

			if (!value)
				continue;
			*value++ = '\0';
			value[strcspn(value, "\r\n")] = '\0';
			if (strcmp(line, "KEY_REPEAT") == 0)
				conf.repeat = (int)between(value, 0, 100, preset_rate);
			else if (strcmp(line, "KEY_DELAY") == 0)
				conf.delay = (int)between(value, 100, 5000, preset_delay);
			else if (strcmp(line, "KEY_SWAP") == 0)
				conf.swap = value[0] == '1';
			else if (strcmp(line, "KEY_CAPS") == 0)
				conf.caps = strcmp(value, "ctrl") == 0 ? KEY_LEFTCTRL : strcmp(value, "esc") == 0 ? KEY_ESC : strcmp(value, "off") == 0 ? NOTHING : KEY_CAPSLOCK;
			else if (strcmp(line, "SCROLL_NATURAL") == 0)
				conf.natural = value[0] == '1';
			else if (strcmp(line, "SCROLL_SPEED") == 0)
				conf.scroll = between(value, .25, 4, 1);
			else if (strcmp(line, "POINTER_LEFT") == 0)
				conf.left = value[0] == '1';
			else if (strcmp(line, "POINTER_SIZE") == 0)
				conf.size = between(value, 1, 2.5, 1);
		}
		fclose(f);
	}
	swc_repeat_rate = conf.repeat;
	swc_repeat_delay = conf.delay;
	if (swc.seat && (conf.repeat != repeat || conf.delay != delay))
		keyboard_repeat_changed(swc.seat->keyboard);
	if (swc.seat && fabs(conf.size - size) > .001)
		pointer_size_changed(swc.seat->pointer);
}

uint16_t
input_conf_key(uint8_t usage, uint16_t key, bool down)
{
	static uint16_t held[256];
	uint16_t code = key;

	if (!down) {
		code = held[usage] ? held[usage] : key;
		held[usage] = 0;
		return code == NOTHING ? 0 : code;
	}
	if (key == KEY_CAPSLOCK)
		code = conf.caps;
	else if (conf.swap)
		code = key == KEY_LEFTALT ? KEY_LEFTMETA : key == KEY_LEFTMETA ? KEY_LEFTALT : key == KEY_RIGHTALT ? KEY_RIGHTMETA : key == KEY_RIGHTMETA ? KEY_RIGHTALT : key;
	held[usage] = code;
	return code == NOTHING ? 0 : code;
}

uint32_t
input_conf_button(unsigned bit, bool down)
{
	static uint32_t held[16];
	uint32_t button = 0x110 + bit;

	if (bit < 2 && conf.left)
		button = 0x110 + (bit ^ 1);
	if (bit >= ARRAY_LENGTH(held))
		return button;
	if (down)
		return held[bit] = button;
	if (held[bit])
		button = held[bit];
	held[bit] = 0;
	return button;
}

int
input_conf_wheel(int wheel)
{
	double v = -wheel * 120 * conf.scroll;

	return (int)lround(conf.natural ? -v : v);
}

double
input_conf_pointer_size(void)
{
	return conf.size;
}
