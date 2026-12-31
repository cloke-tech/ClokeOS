// ClokeOS: Menüs schließen, wenn jemand daneben klickt.
//
// Ein Programm sieht nur Klicks auf seine eigenen Fenster. Für Popups (xdg_popup mit grab: Menüs von Linux-Programmen und von Fenstern
// mit PDs AppKit) sagt das Protokoll, dass der Compositor sie schließt. Menüs des Docks liegen auf einer eigenen Ebene und haben
// weder grab noch Tastatur: das Dock legt unter org.clokeos.menu.open seine Prozessnummer ab, solange eines offen ist, und hört auf
// org.clokeos.menu.dismiss. Ohne offenes Menü kostet ein Klick hier nur einen Blick in gemeinsamen Speicher (notify_check).
#include "menus.h"
#include "internal.h"

#include <errno.h>
#include <notify.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <wayland-server.h>

static int token = NOTIFY_TOKEN_INVALID;
static uint64_t owner;

void
menus_initialize(void)
{
	if (notify_register_check("org.clokeos.menu.open", &token) != NOTIFY_STATUS_OK)
		token = NOTIFY_TOKEN_INVALID;
}

static pid_t
menu_owner(void)
{
	int changed = 0;

	if (token == NOTIFY_TOKEN_INVALID)
		return 0;
	if (notify_check(token, &changed) == NOTIFY_STATUS_OK && changed && notify_get_state(token, &owner) != NOTIFY_STATUS_OK)
		owner = 0;
	// ein abgestürztes Dock hält Esc nicht fest
	if (owner != 0 && kill((pid_t)owner, 0) != 0 && errno == ESRCH)
		owner = 0;
	return (pid_t)owner;
}

void
menus_pressed(struct wl_client *client)
{
	xdg_popups_dismiss(client);
	if (menu_owner() == 0 || menus_open(client))
		return;
	notify_post("org.clokeos.menu.dismiss");
}

bool
menus_escape(void)
{
	if (menu_owner() == 0)
		return false;
	notify_post("org.clokeos.menu.dismiss");
	return true;
}

bool
menus_open(struct wl_client *client)
{
	pid_t menu = menu_owner(), pid = 0;
	socklen_t len = sizeof(pid);

	return menu != 0 && client && getsockopt(wl_client_get_fd(client), SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0 && pid == menu;
}
