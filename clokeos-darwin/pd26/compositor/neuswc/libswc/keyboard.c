/* swc: libswc/keyboard.c
 *
 * Copyright (c) 2013-2020 Michael Forney
 *
 * Based in part upon input.c from weston, which is:
 *
 *     Copyright © 2013 Intel Corporation
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#include "keyboard.h"
#include "shield.h"
#include "menus.h"
#include "compositor.h"
#include "internal.h"
#include "linux_client.h"
#include "pointer.h"
#include "seat.h"
#include "surface.h"
#include "swc.h"
#include "util.h"
#include "window.h"

#include <assert.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon.h>

/* Keyboard repeat rate (characters per second) and delay (ms) 
 * defaults, used if compositor didnt set them.
 */
__attribute__((visibility("default")))
int32_t swc_repeat_rate = 40, swc_repeat_delay = 500;

/* Linux-Programme kennen Cmd nicht, ihre Kürzel liegen auf Strg. Der Compositor übersetzt nur auf dem Weg zum Client,
 * sein eigener Zustand behält Cmd. In einem Terminal bricht Strg+C den Befehl ab, dort heißt Kopieren Strg+Umschalt+C. */
enum { KEY_CTRL_LEFT = 29, KEY_META_LEFT = 125, KEY_META_RIGHT = 126 };

static uint32_t
key_for_client(struct keyboard *keyboard, uint32_t key)
{
	return keyboard->cmd_is_ctrl && (key == KEY_META_LEFT || key == KEY_META_RIGHT) ? KEY_CTRL_LEFT : key;
}

static bool
focus_is_terminal(struct keyboard *keyboard)
{
	static const char *const names[] = {
		"xterm", "uxterm", "foot", "footclient", "kitty", "alacritty", "konsole", "terminator", "ghostty", "urxvt",
		"wezterm", "tilix", "terminal", "ptyxis", "console", "st",
	};
	struct compositor_view *view = keyboard->focus.view;
	const char *id = view && view->window ? view->window->base.app_id : NULL, *part;

	if (!id)
		return false;
	// org.gnome.Terminal, gnome-terminal-server, xfce4-terminal
	if (strcasestr(id, "terminal"))
		return true;
	part = strrchr(id, '.') ? strrchr(id, '.') + 1 : id;
	for (size_t i = 0; i < ARRAY_LENGTH(names); i++) {
		if (strcasecmp(part, names[i]) == 0)
			return true;
	}
	return false;
}

static struct keyboard_modifier_state
modifiers_for_client(struct keyboard *keyboard, struct keyboard_modifier_state state)
{
	uint32_t cmd = 1u << keyboard->xkb.indices.super;

	if (keyboard->cmd_is_ctrl && (state.depressed & cmd)) {
		state.depressed = (state.depressed & ~cmd) | 1u << keyboard->xkb.indices.ctrl;
		if (focus_is_terminal(keyboard))
			state.depressed |= 1u << keyboard->xkb.indices.shift;
	}
	return state;
}

// keys and pointer events reach a client in the order they happened
static void
send_held_motion(void)
{
	if (swc.seat)
		pointer_send_held_motion(swc.seat->pointer);
}

static void
enter(struct input_focus_handler *handler,
      struct wl_list *resources,
      struct compositor_view *view)
{
	struct keyboard *keyboard =
	    wl_container_of(handler, keyboard, focus_handler);
	struct keyboard_modifier_state translated, *state = &translated;
	struct wl_resource *resource;
	struct wl_array keys;
	uint32_t serial, *key;

	keyboard->cmd_is_ctrl = false;
	if (!view || !view->surface)
		return;   // Fokus aufgehoben, niemand bekommt Tasten
	keyboard->cmd_is_ctrl = client_is_linux(wl_resource_get_client(view->surface->resource));
	translated = modifiers_for_client(keyboard, keyboard->modifier_state);
	wl_array_init(&keys);
	wl_array_copy(&keys, &keyboard->client_keys);
	wl_array_for_each(key, &keys)
	    *key = key_for_client(keyboard, *key);

	send_held_motion();
	serial = wl_display_next_serial(swc.display);
	wl_resource_for_each(resource, resources)
	{
		wl_keyboard_send_modifiers(resource,
		                           serial,
		                           state->depressed,
		                           state->latched,
		                           state->locked,
		                           state->group);
		wl_keyboard_send_enter(
		    resource, serial, view->surface->resource, &keys);
	}
	wl_array_release(&keys);
}

static void
leave(struct input_focus_handler *handler,
      struct wl_list *resources,
      struct compositor_view *view)
{
	struct wl_resource *resource;
	uint32_t serial;

	// a view whose surface is gone has no client left to tell
	if (!view || !view->surface)
		return;
	send_held_motion();
	serial = wl_display_next_serial(swc.display);
	wl_resource_for_each(resource, resources)
	    wl_keyboard_send_leave(resource, serial, view->surface->resource);
}

static bool
client_handle_key(struct keyboard *keyboard,
                  uint32_t time,
                  struct key *key,
                  uint32_t state)
{
	uint32_t *value;
	struct wl_resource *resource;

	if (state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		if (!(value = wl_array_add(&keyboard->client_keys, sizeof(*value)))) {
			return false;
		}

		*value = key->press.value;
	} else {
		wl_array_for_each(value, &keyboard->client_keys)
		{
			if (*value == key->press.value) {
				array_remove(&keyboard->client_keys, value, sizeof(*value));
				break;
			}
		}
	}

	send_held_motion();
	wl_resource_for_each(resource, &keyboard->focus.active)
	    wl_keyboard_send_key(
	        resource, key->press.serial, time, key_for_client(keyboard, key->press.value), state);
	return true;
}

static bool
client_handle_modifiers(struct keyboard *keyboard,
                        const struct keyboard_modifier_state *state)
{
	struct keyboard_modifier_state translated = modifiers_for_client(keyboard, *state);
	struct wl_resource *resource;
	uint32_t serial;

	if (wl_list_empty(&keyboard->focus.active)) {
		return false;
	}
	state = &translated;

	send_held_motion();
	serial = wl_display_next_serial(swc.display);
	wl_resource_for_each(resource, &keyboard->focus.active)
	    wl_keyboard_send_modifiers(resource,
	                               serial,
	                               state->depressed,
	                               state->latched,
	                               state->locked,
	                               state->group);
	return true;
}

static bool
update_keymap(struct xkb *xkb)
{
	char keymap_path[PATH_MAX];
	const char *keymap_directory;
	char *keymap_string;
	int ret;

	if (!(keymap_directory = getenv("XDG_RUNTIME_DIR"))) {
		keymap_directory = "/tmp";
	}

	xkb->indices.ctrl =
	    xkb_keymap_mod_get_index(xkb->keymap.map, XKB_MOD_NAME_CTRL);
	xkb->indices.alt =
	    xkb_keymap_mod_get_index(xkb->keymap.map, XKB_MOD_NAME_ALT);
	xkb->indices.super =
	    xkb_keymap_mod_get_index(xkb->keymap.map, XKB_MOD_NAME_LOGO);
	xkb->indices.shift =
	    xkb_keymap_mod_get_index(xkb->keymap.map, XKB_MOD_NAME_SHIFT);

	/* In order to send the keymap to clients, we must first convert it to a
	 * string and then mmap it to a file. */
	keymap_string =
	    xkb_keymap_get_as_string(xkb->keymap.map, XKB_KEYMAP_FORMAT_TEXT_V1);

	if (!keymap_string) {
		WARNING("Could not get XKB keymap as a string\n");
		goto error0;
	}

	ret = snprintf(keymap_path,
	               sizeof(keymap_path),
	               "%s/swc-xkb-keymap-XXXXXX",
	               keymap_directory);
	if (ret < 0 || (size_t)ret >= sizeof(keymap_path)) {
		WARNING("Could not determine XKB keymap path\n");
		goto error1;
	}

	xkb->keymap.size = strlen(keymap_string) + 1;
	xkb->keymap.fd = mkostemp(keymap_path, O_CLOEXEC);

	if (xkb->keymap.fd == -1) {
		WARNING("Could not create XKB keymap file\n");
		goto error1;
	}

	unlink(keymap_path);

#ifdef __linux__
	/* preallocate if available */
	if (posix_fallocate(xkb->keymap.fd, 0, xkb->keymap.size) != 0 &&
	    ftruncate(xkb->keymap.fd, xkb->keymap.size) != 0) {
		WARNING("Could not resize XKB keymap file\n");
		goto error2;
	}
#else
	/* otherwise, ftruncate() is fine */
	if (ftruncate(xkb->keymap.fd, xkb->keymap.size) != 0) {
		WARNING("Could not resize XKB keymap file\n");
		goto error2;
	}
#endif

	xkb->keymap.area = mmap(NULL,
	                        xkb->keymap.size,
	                        PROT_READ | PROT_WRITE,
	                        MAP_SHARED,
	                        xkb->keymap.fd,
	                        0);

	if (xkb->keymap.area == MAP_FAILED) {
		WARNING("Could not mmap XKB keymap string\n");
		goto error2;
	}

	strcpy(xkb->keymap.area, keymap_string);
	free(keymap_string);

	return true;

error2:
	close(xkb->keymap.fd);
error1:
	free(keymap_string);
error0:
	return false;
}

struct keyboard *
keyboard_create(struct xkb_rule_names *names)
{
	struct keyboard *keyboard;
	struct xkb *xkb;

	keyboard = malloc(sizeof(*keyboard));
	if (!keyboard) {
		goto error0;
	}

	xkb = &keyboard->xkb;
	if (!(xkb->context = xkb_context_new(0))) {
		ERROR("Could not create XKB context\n");
		goto error1;
	}

	if (!(xkb->keymap.map =
	          xkb_keymap_new_from_names(xkb->context, names, 0))) {
		ERROR("Could not create XKB keymap\n");
		goto error2;
	}

	if (!(xkb->state = xkb_state_new(xkb->keymap.map))) {
		ERROR("Could not create XKB state\n");
		goto error3;
	}

	if (!update_keymap(xkb)) {
		ERROR("Could not update XKB keymap\n");
		goto error4;
	}

	if (!input_focus_initialize(&keyboard->focus, &keyboard->focus_handler)) {
		goto error4;
	}

	keyboard->modifier_state = (struct keyboard_modifier_state){0};
	keyboard->modifiers = 0;
	keyboard->cmd_is_ctrl = false;
	keyboard->focus_handler.enter = &enter;
	keyboard->focus_handler.leave = &leave;
	keyboard->client_handler.key = &client_handle_key;
	keyboard->client_handler.modifiers = &client_handle_modifiers;
	wl_array_init(&keyboard->client_keys);
	wl_array_init(&keyboard->keys);
	wl_list_init(&keyboard->handlers);
	wl_list_insert(&keyboard->handlers, &keyboard->client_handler.link);

	return keyboard;

error4:
	xkb_state_unref(keyboard->xkb.state);
error3:
	xkb_keymap_unref(keyboard->xkb.keymap.map);
error2:
	xkb_context_unref(keyboard->xkb.context);
error1:
	free(keyboard);
error0:
	return NULL;
}

/* what the pressed keys mean, and who has to know */
static void
update_modifiers(struct keyboard *keyboard)
{
	struct keyboard_modifier_state modifier_state;
	struct xkb *xkb = &keyboard->xkb;
	struct keyboard_handler *handler;

	modifier_state.depressed =
	    xkb_state_serialize_mods(xkb->state, XKB_STATE_DEPRESSED);
	modifier_state.latched =
	    xkb_state_serialize_mods(xkb->state, XKB_STATE_LATCHED);
	modifier_state.locked =
	    xkb_state_serialize_mods(xkb->state, XKB_STATE_LOCKED);
	modifier_state.group =
	    xkb_state_serialize_layout(xkb->state, XKB_STATE_LAYOUT_EFFECTIVE);
	// ClokeOS: with Command or Control held, Cyrillic, Greek or Arabic keyboards type Latin letters, so shortcuts work as on the Mac
	if (xkb_keymap_num_layouts(xkb->keymap.map) > 1 &&
	    ((modifier_state.depressed | modifier_state.latched) &
	     (1u << xkb->indices.ctrl | 1u << xkb->indices.super)))
		modifier_state.group = 1;

	if (modifier_state.depressed != keyboard->modifier_state.depressed ||
	    modifier_state.latched != keyboard->modifier_state.latched ||
	    modifier_state.locked != keyboard->modifier_state.locked ||
	    modifier_state.group != keyboard->modifier_state.group) {
		uint32_t mods_active =
		    modifier_state.depressed | modifier_state.latched;

		/* Update keyboard modifier state. */
		keyboard->modifier_state = modifier_state;
		keyboard->modifiers = 0;
		if (mods_active & (1 << keyboard->xkb.indices.ctrl)) {
			keyboard->modifiers |= SWC_MOD_CTRL;
		}
		if (mods_active & (1 << keyboard->xkb.indices.alt)) {
			keyboard->modifiers |= SWC_MOD_ALT;
		}
		if (mods_active & (1 << keyboard->xkb.indices.super)) {
			keyboard->modifiers |= SWC_MOD_LOGO;
		}
		if (mods_active & (1 << keyboard->xkb.indices.shift)) {
			keyboard->modifiers |= SWC_MOD_SHIFT;
		}

		/* Run any modifier handlers. */
		wl_list_for_each(handler, &keyboard->handlers, link)
		{
			if (handler->modifiers) {
				handler->modifiers(keyboard, &modifier_state);
			}
		}
	}
}

// swaps in a keymap built from new rule names and sends it to every bound client
bool
keyboard_set_keymap(struct keyboard *keyboard, struct xkb_rule_names *names)
{
	struct xkb next = keyboard->xkb, old = keyboard->xkb;
	struct wl_resource *resource;
	struct key *key;

	if (!(next.keymap.map = xkb_keymap_new_from_names(next.context, names, 0))) {
		WARNING("Could not create XKB keymap for layout %s\n", names->layout);
		return false;
	}
	if (!(next.state = xkb_state_new(next.keymap.map))) {
		xkb_keymap_unref(next.keymap.map);
		return false;
	}
	if (!update_keymap(&next)) {
		xkb_state_unref(next.state);
		xkb_keymap_unref(next.keymap.map);
		return false;
	}

	keyboard->xkb = next;
	keyboard->modifier_state = (struct keyboard_modifier_state){0};
	keyboard->modifiers = 0;
	/* ClokeOS: Caps Lock and the keys held down stay as they are, so holding Control and tapping Space goes through all layouts. */
	xkb_state_update_mask(next.state, 0, 0, xkb_state_serialize_mods(old.state, XKB_STATE_LOCKED), 0, 0, 0);
	wl_array_for_each(key, &keyboard->keys)
	    xkb_state_update_key(next.state, XKB_KEY(key->press.value), XKB_KEY_DOWN);
	munmap(old.keymap.area, old.keymap.size);
	close(old.keymap.fd);
	xkb_state_unref(old.state);
	xkb_keymap_unref(old.keymap.map);

	wl_resource_for_each(resource, &keyboard->focus.active)
	    wl_keyboard_send_keymap(resource, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1,
	                            next.keymap.fd, next.keymap.size);
	wl_resource_for_each(resource, &keyboard->focus.inactive)
	    wl_keyboard_send_keymap(resource, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1,
	                            next.keymap.fd, next.keymap.size);
	update_modifiers(keyboard);
	client_handle_modifiers(keyboard, &keyboard->modifier_state);
	return true;
}

void
keyboard_destroy(struct keyboard *keyboard)
{
	wl_array_release(&keyboard->client_keys);
	wl_array_release(&keyboard->keys);
	input_focus_finalize(&keyboard->focus);
	munmap(keyboard->xkb.keymap.area, keyboard->xkb.keymap.size);
	close(keyboard->xkb.keymap.fd);
	xkb_state_unref(keyboard->xkb.state);
	xkb_keymap_unref(keyboard->xkb.keymap.map);
	xkb_context_unref(keyboard->xkb.context);
	free(keyboard);
}

bool
keyboard_reset(struct keyboard *keyboard)
{
	struct key *key;
	uint32_t time = get_time();
	struct xkb_state *state;

	/* Send simulated key release events for all current key handlers. */
	wl_array_for_each(key, &keyboard->keys)
	{
		if (key->handler) {
			key->press.serial = wl_display_next_serial(swc.display);
			key->handler->key(
			    keyboard, time, key, WL_KEYBOARD_KEY_STATE_RELEASED);
			/* Don't bother updating the XKB state because we will be resetting
			 * it later on and it is unlikely that a key handler cares about the
			 * keyboard state for release events. */
		}
	}

	/* We should have removed all the client keys by calling the client key
	 * handler. */
	assert(keyboard->client_keys.size == 0);
	keyboard->keys.size = 0;
	keyboard->modifier_state = (struct keyboard_modifier_state){0};
	keyboard->modifiers = 0;

	if (!(state = xkb_state_new(keyboard->xkb.keymap.map))) {
		ERROR("Failed to allocate new XKB state\n");
		return false;
	}

	xkb_state_unref(keyboard->xkb.state);
	keyboard->xkb.state = state;

	return true;
}

/**
 * Sets the focus of the keyboard to the specified surface.
 */
void
keyboard_set_focus(struct keyboard *keyboard, struct compositor_view *view)
{
	struct compositor_view *old = keyboard->focus.view;

	/* ClokeOS: gesperrt behält die Anmeldung die Tastatur. Ging dahinter das letzte Fenster zu, bekam sie sonst niemand, und das
	 * Kennwort ließ sich nicht mehr eingeben. Wer sie nach dem Entsperren bekommt, weiß pdwm (unlocked) */
	if (!view && old && shield_locked() && !shield_hides(old)) {
		return;
	}
	input_focus_set(&keyboard->focus, view);
	// ClokeOS: der Schatten zeigt, welches Fenster vorn ist
	if (old != view) {
		compositor_restyle_window(old);
		compositor_restyle_window(view);
	}
}

static const struct wl_keyboard_interface keyboard_impl = {
    .release = destroy_resource,
};

static void
unbind(struct wl_resource *resource)
{
	struct keyboard *keyboard = wl_resource_get_user_data(resource);
	input_focus_remove_resource(&keyboard->focus, resource);
}

struct wl_resource *
keyboard_bind(struct keyboard *keyboard,
              struct wl_client *client,
              uint32_t version,
              uint32_t id)
{
	struct wl_resource *client_resource;

	client_resource =
	    wl_resource_create(client, &wl_keyboard_interface, version, id);
	if (!client_resource) {
		return NULL;
	}
	wl_resource_set_implementation(
	    client_resource, &keyboard_impl, keyboard, &unbind);

	wl_keyboard_send_keymap(client_resource,
	                        WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1,
	                        keyboard->xkb.keymap.fd,
	                        keyboard->xkb.keymap.size);

	input_focus_add_resource(&keyboard->focus, client_resource);

	if (version >= 4) {
		wl_keyboard_send_repeat_info(
		    client_resource, swc_repeat_rate, swc_repeat_delay);
	}

	return client_resource;
}

// neue Wiederholrate aus den Einstellungen, für alle laufenden Programme (input_conf.c)
void
keyboard_repeat_changed(struct keyboard *keyboard)
{
	struct wl_list *lists[] = { &keyboard->focus.active, &keyboard->focus.inactive };
	struct wl_resource *resource;

	for (size_t i = 0; i < ARRAY_LENGTH(lists); i++) {
		wl_resource_for_each(resource, lists[i]) {
			if (wl_resource_get_version(resource) >= 4)
				wl_keyboard_send_repeat_info(resource, swc_repeat_rate, swc_repeat_delay);
		}
	}
}

void
keyboard_handle_key(struct keyboard *keyboard,
                    uint32_t time,
                    uint32_t value,
                    uint32_t state)
{
	struct key *key;
	enum xkb_key_direction direction;
	struct xkb *xkb = &keyboard->xkb;
	struct keyboard_handler *handler;
	uint32_t serial;

	serial = wl_display_next_serial(swc.display);

	/* First handle key release events associated with a particular handler. */
	wl_array_for_each(key, &keyboard->keys)
	{
		if (key->press.value == value) {
			/* Ignore repeat events. */
			if (state == WL_KEYBOARD_KEY_STATE_PRESSED) {
				return;
			}

			if (key->handler) {
				key->press.serial = serial;
				key->handler->key(keyboard, time, key, state);
			}

			array_remove(&keyboard->keys, key, sizeof(*key));
			goto update_xkb_state;
		}
	}

	/* If we get a unpaired release event, just ignore it. */
	if (state == WL_KEYBOARD_KEY_STATE_RELEASED) {
		return;
	}

	/* Bildschirm aus: der Tastendruck weckt nur (shield.c), sein Loslassen fällt oben heraus */
	if (shield_input(SHIELD_KEY)) {
		return;
	}
	if (value == 1 /* KEY_ESC */ && menus_escape()) {
		return;
	}

	if (!(key = wl_array_add(&keyboard->keys, sizeof(*key)))) {
		goto update_xkb_state;
	}

	key->press.value = value;
	key->press.serial = serial;
	key->handler = NULL;

	/* Go through handlers to see if any will accept this key event. */
	wl_list_for_each(handler, &keyboard->handlers, link)
	{
		if (handler->key && handler->key(keyboard, time, key, state)) {
			key->handler = handler;
			break;
		}
	}

	/* Update XKB state. */
update_xkb_state:
	direction =
	    state == WL_KEYBOARD_KEY_STATE_PRESSED ? XKB_KEY_DOWN : XKB_KEY_UP;
	xkb_state_update_key(xkb->state, XKB_KEY(value), direction);

	update_modifiers(keyboard);
}
