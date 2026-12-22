/* swc: libswc/clipboard.c
 *
 * Copyright (c) 2026 cloke-tech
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

/* Unter Wayland liegt die Zwischenablage beim kopierenden Programm und verschwindet mit ihm. Auf dem Mac bleibt sie.
 * Deshalb liest der Compositor jede neue Auswahl einmal mit und bietet sie selbst an, wenn das Programm weg ist. */

#include "clipboard.h"
#include "data.h"
#include "internal.h"
#include "util.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wayland-server.h>

#define MAX_ITEM ((size_t)64 << 20)

struct item {
	struct clip *clip;
	const char *mime;
	bool text;   // unter allen Textnamen anbieten
	char *data;
	size_t length, capacity;
	bool failed;
	int fd;
	struct wl_event_source *event;
};

struct clip {
	int references;
	int pending;
	void (*ready)(void *data);
	void *ready_data;
	struct item items[6];
	int count;
};

struct transfer {
	struct item *item;
	size_t offset;
	int fd;
	struct wl_event_source *event;
};

// derselbe UTF-8-Text heißt je nach Toolkit anders
static const char *const text_names[] = {
	"text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "TEXT", "STRING",
};
static const char *const other_names[] = {
	"text/html", "text/rtf", "text/uri-list", "x-special/gnome-copied-files",
};
// ein Bild reicht, das erste, das die Quelle anbietet
static const char *const image_names[] = {
	"image/png", "image/tiff", "image/bmp", "image/jpeg",
};

static void
unref(struct clip *clip)
{
	if (--clip->references > 0)
		return;
	// ab hier läuft keine Übertragung mehr, jede hält einen Verweis
	for (int i = 0; i < clip->count; i++)
		free(clip->items[i].data);
	free(clip);
}

static bool
usable(const struct item *item)
{
	return item->length > 0 && !item->failed;
}

static void
item_done(struct item *item)
{
	struct clip *clip = item->clip;

	wl_event_source_remove(item->event);
	close(item->fd);
	item->fd = -1;
	if (--clip->pending == 0 && clip->ready)
		clip->ready(clip->ready_data);
	unref(clip);
}

static int
item_readable(int fd, uint32_t mask, void *data)
{
	struct item *item = data;
	static char waste[65536];
	ssize_t n;

	for (;;) {
		bool drop = item->failed;

		if (!drop && item->length == item->capacity) {
			size_t capacity = item->capacity ? item->capacity * 2 : 4096;
			char *grown = capacity <= MAX_ITEM ? realloc(item->data, capacity) : NULL;

			// zu groß: weiter leeren statt schließen, sonst träfe das schreibende Programm ein SIGPIPE
			if (!grown) {
				item->failed = drop = true;
			} else {
				item->data = grown;
				item->capacity = capacity;
			}
		}
		n = drop ? read(fd, waste, sizeof(waste)) : read(fd, item->data + item->length, item->capacity - item->length);
		if (n > 0) {
			if (!drop)
				item->length += (size_t)n;
			continue;
		}
		if (n < 0 && errno == EINTR)
			continue;
		if (n < 0 && errno == EAGAIN && !(mask & (WL_EVENT_HANGUP | WL_EVENT_ERROR)))
			return 0;
		if (n < 0 && errno != EAGAIN)
			item->failed = true;
		item_done(item);
		return 0;
	}
}

static void
add_item(struct clip *clip, struct wl_resource *source, const char *mime, bool text)
{
	struct item *item = &clip->items[clip->count];
	int fds[2];

	if (pipe(fds) != 0)
		return;
	fcntl(fds[0], F_SETFD, FD_CLOEXEC);
	fcntl(fds[1], F_SETFD, FD_CLOEXEC);
	fcntl(fds[0], F_SETFL, O_NONBLOCK);
	item->event = wl_event_loop_add_fd(wl_display_get_event_loop(swc.display), fds[0], WL_EVENT_READABLE, item_readable, item);
	if (!item->event) {
		close(fds[0]);
		close(fds[1]);
		return;
	}
	item->clip = clip;
	item->mime = mime;
	item->text = text;
	item->fd = fds[0];
	clip->count++;
	clip->pending++;
	clip->references++;
	wl_data_source_send_send(source, mime, fds[1]);
	close(fds[1]);
}

struct clip *
clip_new(struct wl_resource *source, void (*ready)(void *data), void *data)
{
	struct clip *clip;

	// KDE-Vereinbarung, der auch KeePassXC folgt: solche Inhalte soll niemand aufheben
	if (data_source_offers(source, "x-kde-passwordManagerHint"))
		return NULL;
	if (!(clip = calloc(1, sizeof(*clip))))
		return NULL;
	clip->references = 1;
	clip->ready = ready;
	clip->ready_data = data;
	for (size_t i = 0; i < 3; i++) {   // TEXT und STRING sind nicht sicher UTF-8
		if (data_source_offers(source, text_names[i])) {
			add_item(clip, source, text_names[i], true);
			break;
		}
	}
	for (size_t i = 0; i < ARRAY_LENGTH(other_names); i++) {
		if (data_source_offers(source, other_names[i]))
			add_item(clip, source, other_names[i], false);
	}
	for (size_t i = 0; i < ARRAY_LENGTH(image_names); i++) {
		if (data_source_offers(source, image_names[i])) {
			add_item(clip, source, image_names[i], false);
			break;
		}
	}
	if (clip->count == 0) {
		unref(clip);
		return NULL;
	}
	return clip;
}

void
clip_forget(struct clip *clip)
{
	if (clip)
		clip->ready = NULL;
}

void
clip_release(struct clip *clip)
{
	if (!clip)
		return;
	unref(clip);
}

bool
clip_ready(struct clip *clip)
{
	if (!clip || clip->pending > 0)
		return false;
	for (int i = 0; i < clip->count; i++) {
		if (usable(&clip->items[i]))
			return true;
	}
	return false;
}

static void
transfer_end(struct transfer *transfer)
{
	if (transfer->event)
		wl_event_source_remove(transfer->event);
	close(transfer->fd);
	unref(transfer->item->clip);
	free(transfer);
}

// true, wenn nichts mehr zu schreiben ist oder der Leser fort ist
static bool
transfer_write(struct transfer *transfer)
{
	struct item *item = transfer->item;

	while (transfer->offset < item->length) {
		ssize_t n = write(transfer->fd, item->data + transfer->offset, item->length - transfer->offset);

		if (n > 0)
			transfer->offset += (size_t)n;
		else if (n < 0 && errno == EINTR)
			continue;
		else
			return !(n < 0 && errno == EAGAIN);
	}
	return true;
}

static int
transfer_writable(int fd, uint32_t mask, void *data)
{
	struct transfer *transfer = data;

	(void)fd;
	if ((mask & (WL_EVENT_HANGUP | WL_EVENT_ERROR)) || transfer_write(transfer))
		transfer_end(transfer);
	return 0;
}

static void
offer_accept(struct wl_client *client, struct wl_resource *offer, uint32_t serial, const char *mime)
{
}

struct clip *
clip_retain(struct clip *clip)
{
	if (clip)
		clip->references++;
	return clip;
}

bool
clip_send(struct clip *clip, const char *mime, int fd)
{
	struct transfer *transfer;
	struct item *item = NULL;
	bool text = false;

	for (size_t i = 0; i < ARRAY_LENGTH(text_names); i++)
		text = text || strcmp(mime, text_names[i]) == 0;
	for (int i = 0; i < clip->count && !item; i++) {
		if (usable(&clip->items[i]) && (clip->items[i].text ? text : strcmp(clip->items[i].mime, mime) == 0))
			item = &clip->items[i];
	}
	if (!item || !(transfer = calloc(1, sizeof(*transfer))))
		return false;
	transfer->item = item;
	transfer->fd = fd;
	clip->references++;
	fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
	if (transfer_write(transfer)) {
		transfer_end(transfer);
		return true;
	}
	transfer->event = wl_event_loop_add_fd(wl_display_get_event_loop(swc.display), fd, WL_EVENT_WRITABLE, transfer_writable, transfer);
	if (!transfer->event)
		transfer_end(transfer);
	return true;
}

static void
offer_receive(struct wl_client *client, struct wl_resource *offer, const char *mime, int fd)
{
	if (!clip_send(wl_resource_get_user_data(offer), mime, fd))
		close(fd);
}

static void
offer_finish(struct wl_client *client, struct wl_resource *offer)
{
}

static void
offer_set_actions(struct wl_client *client, struct wl_resource *offer, uint32_t actions, uint32_t preferred)
{
}

static const struct wl_data_offer_interface offer_impl = {
	.accept = offer_accept,
	.receive = offer_receive,
	.destroy = destroy_resource,
	.finish = offer_finish,
	.set_actions = offer_set_actions,
};

static void
offer_destroy(struct wl_resource *offer)
{
	unref(wl_resource_get_user_data(offer));
}

struct wl_resource *
clip_offer_new(struct clip *clip, struct wl_client *client, struct wl_resource *data_device)
{
	struct wl_resource *offer;

	offer = wl_resource_create(client, &wl_data_offer_interface, wl_resource_get_version(data_device), 0);
	if (!offer)
		return NULL;
	clip->references++;
	wl_resource_set_implementation(offer, &offer_impl, clip, offer_destroy);
	wl_data_device_send_data_offer(data_device, offer);
	for (int i = 0; i < clip->count; i++) {
		if (!usable(&clip->items[i]))
			continue;
		if (!clip->items[i].text) {
			wl_data_offer_send_offer(offer, clip->items[i].mime);
			continue;
		}
		for (size_t j = 0; j < ARRAY_LENGTH(text_names); j++)
			wl_data_offer_send_offer(offer, text_names[j]);
	}
	return offer;
}
