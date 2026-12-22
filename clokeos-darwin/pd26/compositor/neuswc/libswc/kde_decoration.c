/* swc: libswc/kde_decoration.c
 *
 * Copyright (c) 2020 Michael Forney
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

#include "kde_decoration.h"
#include "pd_decoration.h"
#include "surface.h"
#include "xdg_shell.h"
#include "util.h"

#include "server-decoration-server-protocol.h"
#include <stdbool.h>
#include <stdlib.h>
#include <wayland-server.h>

struct kde_decoration {
	struct wl_resource *resource;
	struct surface *surface;
	struct wl_listener surface_destroy_listener;
	bool server;
	struct wl_list link;
};

static struct wl_list decorations = {&decorations, &decorations};

static void
request_mode(struct wl_client *client, struct wl_resource *resource,
             uint32_t mode)
{
	struct kde_decoration *decoration = wl_resource_get_user_data(resource);
	struct window *window;

	/* Server is required to send back the mode requested by the client. */
	org_kde_kwin_server_decoration_send_mode(resource, mode);

	// GTK 3 asks this way, for the server's title bar unless the program draws a header bar itself. It may ask before
	// the surface is a toplevel, then kde_decoration_adopt gets it
	decoration->server = mode == ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER;
	if (!decoration->server || !decoration->surface)
		return;
	window = xdg_toplevel_window(decoration->surface->role);
	if (window)
		pd_decoration_window_wanted(window);
}

void
kde_decoration_adopt(struct surface *surface, struct window *window)
{
	struct kde_decoration *decoration;

	wl_list_for_each(decoration, &decorations, link)
	{
		if (decoration->surface == surface && decoration->server) {
			pd_decoration_window_wanted(window);
			return;
		}
	}
}

static const struct org_kde_kwin_server_decoration_interface decoration_impl = {
    .release = destroy_resource,
    .request_mode = request_mode,
};

static void
handle_surface_destroy(struct wl_listener *listener, void *data)
{
	struct kde_decoration *decoration =
	    wl_container_of(listener, decoration, surface_destroy_listener);

	wl_list_remove(&decoration->surface_destroy_listener.link);
	decoration->surface = NULL;
}

static void
decoration_destroy(struct wl_resource *resource)
{
	struct kde_decoration *decoration = wl_resource_get_user_data(resource);

	if (decoration->surface)
		wl_list_remove(&decoration->surface_destroy_listener.link);
	wl_list_remove(&decoration->link);
	free(decoration);
}

static void
create(struct wl_client *client, struct wl_resource *resource, uint32_t id,
       struct wl_resource *surface_resource)
{
	struct kde_decoration *decoration;

	decoration = calloc(1, sizeof(*decoration));
	if (!decoration) {
		wl_resource_post_no_memory(resource);
		return;
	}
	decoration->resource =
	    wl_resource_create(client, &org_kde_kwin_server_decoration_interface,
	                       wl_resource_get_version(resource), id);
	if (!decoration->resource) {
		free(decoration);
		wl_resource_post_no_memory(resource);
		return;
	}
	decoration->surface = wl_resource_get_user_data(surface_resource);
	decoration->surface_destroy_listener.notify = handle_surface_destroy;
	wl_resource_add_destroy_listener(surface_resource,
	                                 &decoration->surface_destroy_listener);
	wl_list_insert(&decorations, &decoration->link);
	wl_resource_set_implementation(decoration->resource, &decoration_impl,
	                               decoration, decoration_destroy);
	org_kde_kwin_server_decoration_send_mode(
	    decoration->resource, ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER);
}

static const struct org_kde_kwin_server_decoration_manager_interface
    decoration_manager_impl = {
        .create = create,
};

static void
bind_decoration_manager(struct wl_client *client, void *data, uint32_t version,
                        uint32_t id)
{
	struct wl_resource *resource;

	resource = wl_resource_create(
	    client, &org_kde_kwin_server_decoration_manager_interface, version, id);
	if (!resource) {
		wl_client_post_no_memory(client);
		return;
	}
	wl_resource_set_implementation(resource, &decoration_manager_impl, NULL,
	                               NULL);
	org_kde_kwin_server_decoration_manager_send_default_mode(
	    resource, ORG_KDE_KWIN_SERVER_DECORATION_MANAGER_MODE_SERVER);
}

struct wl_global *
kde_decoration_manager_create(struct wl_display *display)
{
	return wl_global_create(display,
	                        &org_kde_kwin_server_decoration_manager_interface,
	                        1, NULL, &bind_decoration_manager);
}
