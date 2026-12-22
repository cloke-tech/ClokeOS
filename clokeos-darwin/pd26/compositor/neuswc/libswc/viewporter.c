/* swc: libswc/viewporter.c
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
/*
 * wp_viewporter für die X11-Brücke: xwayland-satellite (Linux, unter tux) startet ohne dieses Protokoll nicht, setzt bei
 * Skalierung 1 aber nur die Größe, die der Puffer ohnehin hat. Der Compositor kann Puffer noch nicht skalieren oder
 * beschneiden: Werte werden geprüft und sonst übergangen. Darum sieht nur die Brücke das Global (filter); Firefox, mpv
 * oder SDL würden sich sonst auf eine Skalierung verlassen, die es nicht gibt.
 */

#include "viewporter.h"
#include "surface.h"
#include "util.h"

#include "viewporter-server-protocol.h"

#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#include <wayland-server.h>

struct viewport {
	struct wl_resource *resource;
	struct wl_resource *surface;
	struct wl_listener surface_destroy;
};

static struct wl_global *viewporter;

static void
set_source(struct wl_client *client, struct wl_resource *resource, wl_fixed_t x, wl_fixed_t y, wl_fixed_t width, wl_fixed_t height)
{
	struct viewport *viewport = wl_resource_get_user_data(resource);
	wl_fixed_t none = wl_fixed_from_int(-1);

	if (!viewport->surface) {
		wl_resource_post_error(resource, WP_VIEWPORT_ERROR_NO_SURFACE, "surface was destroyed");
		return;
	}
	if (x == none && y == none && width == none && height == none)
		return;
	if (x < 0 || y < 0 || width <= 0 || height <= 0)
		wl_resource_post_error(resource, WP_VIEWPORT_ERROR_BAD_VALUE, "invalid source rectangle");
}

static void
set_destination(struct wl_client *client, struct wl_resource *resource, int32_t width, int32_t height)
{
	struct viewport *viewport = wl_resource_get_user_data(resource);

	if (!viewport->surface) {
		wl_resource_post_error(resource, WP_VIEWPORT_ERROR_NO_SURFACE, "surface was destroyed");
		return;
	}
	if ((width != -1 || height != -1) && (width <= 0 || height <= 0))
		wl_resource_post_error(resource, WP_VIEWPORT_ERROR_BAD_VALUE, "invalid destination size");
}

static const struct wp_viewport_interface viewport_impl = {
	.destroy = destroy_resource,
	.set_source = set_source,
	.set_destination = set_destination,
};

static void
handle_surface_destroy(struct wl_listener *listener, void *data)
{
	struct viewport *viewport = wl_container_of(listener, viewport, surface_destroy);

	viewport->surface = NULL;
}

static void
destroy_viewport(struct wl_resource *resource)
{
	struct viewport *viewport = wl_resource_get_user_data(resource);

	if (viewport->surface)
		wl_list_remove(&viewport->surface_destroy.link);
	free(viewport);
}

static void
get_viewport(struct wl_client *client, struct wl_resource *resource, uint32_t id, struct wl_resource *surface)
{
	struct wl_listener *other = wl_resource_get_destroy_listener(surface, handle_surface_destroy);
	struct viewport *viewport;

	if (other) {
		wl_resource_post_error(resource, WP_VIEWPORTER_ERROR_VIEWPORT_EXISTS, "surface already has a viewport");
		return;
	}
	if (!(viewport = calloc(1, sizeof(*viewport)))) {
		wl_client_post_no_memory(client);
		return;
	}
	viewport->resource = wl_resource_create(client, &wp_viewport_interface, wl_resource_get_version(resource), id);
	if (!viewport->resource) {
		free(viewport);
		wl_client_post_no_memory(client);
		return;
	}
	viewport->surface = surface;
	viewport->surface_destroy.notify = handle_surface_destroy;
	wl_resource_add_destroy_listener(surface, &viewport->surface_destroy);
	wl_resource_set_implementation(viewport->resource, &viewport_impl, viewport, destroy_viewport);
}

static const struct wp_viewporter_interface viewporter_impl = {
	.destroy = destroy_resource,
	.get_viewport = get_viewport,
};

static void
bind_viewporter(struct wl_client *client, void *data, uint32_t version, uint32_t id)
{
	struct wl_resource *resource = wl_resource_create(client, &wp_viewporter_interface, version, id);

	if (!resource) {
		wl_client_post_no_memory(client);
		return;
	}
	wl_resource_set_implementation(resource, &viewporter_impl, NULL, NULL);
}

/* Ist der Client xwayland-satellite? Unter tux heißt der Prozess "tux", der Name steht nur in den Argumenten. */
static bool
is_x11_bridge(const struct wl_client *client)
{
	static const char name[] = "xwayland-satellite";
	int mib[3] = {CTL_KERN, KERN_PROCARGS2, 0};
	char buf[4096];
	size_t size = sizeof(buf);
	pid_t pid = 0;

	// wl_client_get_credentials liefert in PDs libwayland (arm64) die Prozessnummer 0
	getsockopt(wl_client_get_fd((struct wl_client *)client), SOL_LOCAL, LOCAL_PEERPID, &pid, &(socklen_t){sizeof(pid)});
	mib[2] = pid;
	if (pid <= 0 || sysctl(mib, 3, buf, &size, NULL, 0) != 0) {
		return false;
	}
	return memmem(buf, size, name, sizeof(name) - 1) != NULL;
}

static bool
filter(const struct wl_client *client, const struct wl_global *global, void *data)
{
	return global != viewporter || is_x11_bridge(client);
}

struct wl_global *
viewporter_create(struct wl_display *display)
{
	viewporter = wl_global_create(display, &wp_viewporter_interface, 1, NULL, &bind_viewporter);
	if (viewporter)
		wl_display_set_global_filter(display, filter, NULL);
	return viewporter;
}
