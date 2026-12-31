/* ClokeOS: Programme, die der Compositor nach einem Fehler im Protokoll trennen musste.
 *
 * So ein Programm läuft weiter, hat aber keine Fenster mehr und bekommt nie wieder welche. Trifft es das Dock, fehlen Dock und
 * Hintergrund, bis jemand den Rechner neu startet. Deshalb wird es beendet, wie bei macOS; die Sitzung startet Dock, Menüleiste
 * und Fensterrahmen dann von selbst neu.
 *
 * Der Fehler nennt nur die Nummer eines Objekts. Ins Protokoll kommt darum, welche Objekte das Programm zuletzt abgebaut und
 * was es zuletzt verlangt hat.
 */

#include "lost.h"
#include "internal.h"

#include <errno.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#include <unistd.h>
#include <wayland-server.h>

enum { GONE = 64, SAID = 32 };

struct said {
	struct wl_client *client;
	const char *type, *name;        // beide stehen fest im Programm
	uint32_t id;
};

struct guest {
	struct wl_listener destroy;
	struct wl_event_source *timer;
	struct timeval start;           // Nummern werden wiederverwendet, die Startzeit gehört dazu
	pid_t pid;
	bool asked;
	char name[MAXCOMLEN + 1];
};

static struct said gone[GONE], said[SAID];
static unsigned gone_count, said_count;

static bool
process(pid_t pid, struct kinfo_proc *info)
{
	int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
	size_t size = sizeof(*info);

	return pid > 0 && sysctl(mib, 4, info, &size, NULL, 0) == 0 && size >= sizeof(*info);
}

static void
handle_message(void *data, enum wl_protocol_logger_type type, const struct wl_protocol_logger_message *message)
{
	const char *name = message->message->name;
	struct said entry;

	(void)data;
	if (type != WL_PROTOCOL_LOGGER_REQUEST)
		return;
	entry = (struct said){wl_resource_get_client(message->resource), wl_resource_get_class(message->resource), name,
	                      wl_resource_get_id(message->resource)};
	if (strcmp(name, "destroy") == 0 || strcmp(name, "release") == 0)
		gone[gone_count++ % GONE] = entry;
	said[said_count++ % SAID] = entry;
}

// ein neues Programm bekommt oft die Adresse eines gerade gegangenen, dessen Einträge gelten nicht mehr
static void
forget(struct said *list, unsigned size, struct wl_client *client)
{
	for (unsigned i = 0; i < size; i++) {
		if (list[i].client == client)
			list[i].client = NULL;
	}
}

static void
tell(const char *what, const struct said *list, unsigned count, unsigned size, struct wl_client *client)
{
	fprintf(stderr, "swc:  %s:", what);
	for (unsigned i = count > size ? count - size : 0; i < count; i++) {
		const struct said *s = &list[i % size];

		if (s->client == client && s->name)
			fprintf(stderr, " %s#%u.%s", s->type, s->id, s->name);
	}
	fputc('\n', stderr);
}

static int
handle_timer(void *data)
{
	struct guest *guest = data;
	struct kinfo_proc info;

	if (process(guest->pid, &info) && info.kp_proc.p_stat != SZOMB && info.kp_proc.p_starttime.tv_sec == guest->start.tv_sec
	    && info.kp_proc.p_starttime.tv_usec == guest->start.tv_usec) {
		fprintf(stderr, "swc: ending %s[%d], it has no windows left\n", guest->name, guest->pid);
		if (kill(guest->pid, guest->asked ? SIGKILL : SIGTERM) == 0 && !guest->asked) {
			guest->asked = true;
			wl_event_source_timer_update(guest->timer, 3000);
			return 0;
		}
	}
	wl_event_source_remove(guest->timer);
	free(guest);
	return 0;
}

static void
handle_destroy(struct wl_listener *listener, void *data)
{
	struct guest *guest = wl_container_of(listener, guest, destroy);
	struct wl_client *client = data;
	ssize_t length;
	char byte;

	// wer von selbst geht, hat sein Ende der Leitung schon zu; ist es offen, hat der Compositor getrennt
	length = recv(wl_client_get_fd(client), &byte, 1, MSG_PEEK | MSG_DONTWAIT);
	if (guest->pid > 0 && guest->pid != getpid() && (length > 0 || (length < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)))) {
		fprintf(stderr, "swc: %s[%d] broke the protocol and was cut off\n", guest->name, guest->pid);
		tell("gone", gone, gone_count, GONE, client);
		tell("last", said, said_count, SAID, client);
		if ((guest->timer = wl_event_loop_add_timer(swc.event_loop, handle_timer, guest))) {
			wl_event_source_timer_update(guest->timer, 1000);
			return;
		}
	}
	free(guest);
}

void
lost_watch(struct wl_client *client)
{
	struct guest *guest = calloc(1, sizeof(*guest));
	struct kinfo_proc info;
	socklen_t length = sizeof(guest->pid);

	forget(gone, GONE, client);
	forget(said, SAID, client);
	if (!guest)
		return;
	if (getsockopt(wl_client_get_fd(client), SOL_LOCAL, LOCAL_PEERPID, &guest->pid, &length) != 0 || !process(guest->pid, &info)) {
		free(guest);
		return;
	}
	guest->start = info.kp_proc.p_starttime;
	snprintf(guest->name, sizeof(guest->name), "%s", info.kp_proc.p_comm);
	guest->destroy.notify = handle_destroy;
	wl_client_add_destroy_listener(client, &guest->destroy);
}

void
lost_initialize(void)
{
	wl_display_add_protocol_logger(swc.display, handle_message, NULL);
}
