/* ClokeOS: Sperren und Dunkelschalten des Bildschirms.
 *
 * Zwei Dateien, die nur root anlegen kann, sagen, was gilt; die Meldung org.clokeos.shield heißt: nachsehen.
 *
 *   /var/run/clokeos-lock   Prozessnummer der Anmeldung. Nur ihre Fenster werden gezeichnet und bekommen Eingaben. Stürzt sie
 *                           ab, bleibt das Bild leer, bis eine neue Anmeldung die Sitzung beendet und die Datei löscht.
 *   /var/run/clokeos-dark   Bildschirm aus: ein schwarzes Bild, dann wird nichts mehr gezeichnet, und kein Programm bekommt
 *                           mehr den Takt zum Zeichnen. Die erste Eingabe geht an niemanden, sie meldet org.clokeos.wake
 *                           (Zustand 1 Taste oder Knopf, 2 Bewegung); ob das Bild wiederkommt, entscheidet cloke-powerd.
 *
 * Eine Meldung allein kann also niemand zum Entsperren benutzen.
 */

#include "shield.h"
#include "compositor.h"
#include "internal.h"
#include "pointer.h"
#include "seat.h"
#include "surface.h"
#include "keyboard.h"
#include "util.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include <wayland-server.h>

#define LOCK_FILE "/var/run/clokeos-lock"
#define DARK_FILE "/var/run/clokeos-dark"

uint32_t notify_register_file_descriptor(const char *name, int *notify_fd, int flags, int *out_token);
uint32_t notify_register_check(const char *name, int *out_token);
uint32_t notify_set_state(int token, uint64_t state);
uint32_t notify_post(const char *name);

static struct {
	bool dark;
	uint32_t black;       // Bildschirme, auf denen das schwarze Bild schon steht
	struct wl_event_source *second;
	pid_t lock;           // 0 = nicht gesperrt
	int wake_token;
	time_t told;
} shield = { .wake_token = -1 };

// eine Datei gilt nur, wenn sie root gehört und niemand sonst sie schreiben kann
static bool
root_file(const char *path, char *text, size_t size)
{
	struct stat st;
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
	ssize_t n;

	if (fd < 0)
		return false;
	if (fstat(fd, &st) != 0 || st.st_uid != 0 || !S_ISREG(st.st_mode) || (st.st_mode & 022)) {
		close(fd);
		return false;
	}
	n = read(fd, text, size - 1);
	text[n > 0 ? n : 0] = '\0';
	close(fd);
	return true;
}

// das zweite schwarze Bild: mit zwei Puffern stünde im anderen sonst noch die offene Sitzung, und genau den zeigt ein Bildschirm,
// der wieder angeht, womöglich zuerst
static int
handle_second(void *data)
{
	(void)data;
	if (shield.dark) {
		shield.black = 0;
		compositor_damage_all();
	}
	return 0;
}

EXPORT void (*swc_unlocked)(pid_t login);   // pdwm: die Sitzung bekommt die Tastatur zurück

static void
shield_read(void)
{
	char text[32];
	bool dark = root_file(DARK_FILE, text, sizeof(text));
	pid_t lock = root_file(LOCK_FILE, text, sizeof(text)) ? atoi(text) : 0;

	// eine leere oder unlesbare Sperre sperrt trotzdem, dann sieht man eben nichts
	if (lock <= 0 && access(LOCK_FILE, F_OK) == 0)
		lock = -1;
	if (lock == shield.lock && dark == shield.dark)
		return;
	if (lock != shield.lock) {
		pid_t login = shield.lock;

		fprintf(stderr, "neuswc: Sperre %d\n", (int)lock);
		shield.lock = lock;
		// was gerade die Eingabe hat, gibt sie ab
		if (shield.lock && shield_hides(swc.seat->keyboard->focus.view))
			keyboard_set_focus(swc.seat->keyboard, NULL);
		if (shield.lock && shield_hides(swc.seat->pointer->focus.view))
			pointer_set_focus(swc.seat->pointer, NULL);
		if (!shield.lock && swc_unlocked)
			swc_unlocked(login);
	}
	if (dark != shield.dark) {
		fprintf(stderr, "neuswc: Bildschirm %s\n", dark ? "aus" : "an");
		shield.dark = dark;
		pointer_show_cursor(swc.seat->pointer, !dark);
		if (dark && shield.second)
			wl_event_source_timer_update(shield.second, 60);
	}
	shield.black = 0;
	compositor_damage_all();
}

static int
handle_shield(int fd, uint32_t mask, void *data)
{
	int token;

	(void)mask;
	(void)data;
	while (read(fd, &token, sizeof(token)) == sizeof(token))
		;
	shield_read();
	return 0;
}

void
shield_initialize(void)
{
	int fd, token;

	if (notify_register_file_descriptor("org.clokeos.shield", &fd, 0, &token) != 0)
		return;
	fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
	wl_event_loop_add_fd(swc.event_loop, fd, WL_EVENT_READABLE, &handle_shield, NULL);
	shield.second = wl_event_loop_add_timer(swc.event_loop, &handle_second, NULL);
	shield_read();
}

bool
shield_dark(void)
{
	return shield.dark;
}

bool
shield_locked(void)
{
	return shield.lock != 0;
}

bool
shield_hides(struct compositor_view *view)
{
	pid_t pid = 0;
	uid_t uid = -1;
	socklen_t len = sizeof(pid);
	struct wl_client *client;

	if (!shield.lock || !view)
		return false;
	if (!view->surface || !view->surface->resource)
		return true;
	client = wl_resource_get_client(view->surface->resource);
	wl_client_get_credentials(client, NULL, &uid, NULL);
	// die Prozessnummer liefert PDs libwayland nicht mit
	if (getsockopt(wl_client_get_fd(client), SOL_LOCAL, LOCAL_PEERPID, &pid, &len) != 0)
		return true;
	return pid != shield.lock || uid != 0;
}

bool
shield_skip_frame(uint32_t screens)
{
	if (!shield.dark)
		return false;
	if ((screens & ~shield.black) == 0)
		return true;
	shield.black |= screens;
	return false;
}

bool
shield_input(int kind)
{
	time_t now;

	if (!shield.dark)
		return false;
	// Tasten und Knöpfe gleich, Bewegungen höchstens einmal je Sekunde
	now = time(NULL);
	if (kind != SHIELD_MOTION || now != shield.told) {
		shield.told = now;
		if (shield.wake_token < 0 && notify_register_check("org.clokeos.wake", &shield.wake_token) != 0)
			shield.wake_token = -1;
		if (shield.wake_token >= 0)
			notify_set_state(shield.wake_token, kind);
		notify_post("org.clokeos.wake");
	}
	return true;
}
