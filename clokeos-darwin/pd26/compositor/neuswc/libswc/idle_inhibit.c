/* ClokeOS: Firefox, mpv und GTK-Programme melden hier, dass eines ihrer Fenster den Bildschirm braucht (ein Film läuft). Solange es
 * eine solche Meldung gibt, liegt eine Datei in /var/run/clokeos-awake (clokeawake.h), und cloke-powerd dunkelt nicht ab. */

#include "idle_inhibit.h"
#include "clokeawake.h"
#include "surface.h"
#include "util.h"

#include "idle-inhibit-unstable-v1-server-protocol.h"
#include <stdlib.h>
#include <wayland-server.h>

struct inhibitor {
	struct wl_resource *resource;
	struct wl_listener surface_destroy;
	bool counts;
};

static int count;
static char hold[128];

static void
change(struct inhibitor *inhibitor, bool counts)
{
	if (inhibitor->counts == counts)
		return;
	inhibitor->counts = counts;
	count += counts ? 1 : -1;
	if (count > 0 && !hold[0])
		cloke_awake_hold(hold, sizeof(hold), 'd', "Video playback");
	else if (count == 0)
		cloke_awake_release(hold);
}

static void
surface_destroyed(struct wl_listener *listener, void *data)
{
	struct inhibitor *inhibitor = wl_container_of(listener, inhibitor, surface_destroy);

	(void)data;
	wl_list_remove(&inhibitor->surface_destroy.link);
	wl_list_init(&inhibitor->surface_destroy.link);
	change(inhibitor, false);
}

static void
inhibitor_gone(struct wl_resource *resource)
{
	struct inhibitor *inhibitor = wl_resource_get_user_data(resource);

	wl_list_remove(&inhibitor->surface_destroy.link);
	change(inhibitor, false);
	free(inhibitor);
}

static const struct zwp_idle_inhibitor_v1_interface inhibitor_impl = {
	.destroy = destroy_resource,
};

static void
create_inhibitor(struct wl_client *client, struct wl_resource *manager, uint32_t id, struct wl_resource *surface_resource)
{
	struct surface *surface = wl_resource_get_user_data(surface_resource);
	struct inhibitor *inhibitor = calloc(1, sizeof(*inhibitor));

	if (!inhibitor || !(inhibitor->resource = wl_resource_create(client, &zwp_idle_inhibitor_v1_interface,
	                                                             wl_resource_get_version(manager), id))) {
		free(inhibitor);
		wl_client_post_no_memory(client);
		return;
	}
	inhibitor->surface_destroy.notify = &surface_destroyed;
	wl_resource_add_destroy_listener(surface->resource, &inhibitor->surface_destroy);
	wl_resource_set_implementation(inhibitor->resource, &inhibitor_impl, inhibitor, &inhibitor_gone);
	change(inhibitor, true);
}

static const struct zwp_idle_inhibit_manager_v1_interface manager_impl = {
	.destroy = destroy_resource,
	.create_inhibitor = create_inhibitor,
};

static void
bind_manager(struct wl_client *client, void *data, uint32_t version, uint32_t id)
{
	struct wl_resource *resource = wl_resource_create(client, &zwp_idle_inhibit_manager_v1_interface, version, id);

	(void)data;
	if (!resource) {
		wl_client_post_no_memory(client);
		return;
	}
	wl_resource_set_implementation(resource, &manager_impl, NULL, NULL);
}

struct wl_global *
idle_inhibit_create(struct wl_display *display)
{
	return wl_global_create(display, &zwp_idle_inhibit_manager_v1_interface, 1, NULL, &bind_manager);
}
