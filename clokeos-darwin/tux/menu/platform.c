/*
 * platform.c für appmenu-gtk-module unter tux (ersetzt src/platform.c, LGPL-3 wie das Modul).
 *
 * Das Original hängt die D-Bus-Pfade der Menüs an das X-Fenster oder gibt sie über gtk_shell1 dem Compositor. Hier meldet das
 * Programm seine Fenster selbst an tux-appmenu (Name org.clokeos.AppMenu auf dem Sitzungsbus), unter Wayland und X11 gleich:
 *
 *   Window(pid, nummer, menü, unity-aktionen, app-aktionen, fenster-aktionen)   das Fenster hat ein Menü ("" = gibt es nicht)
 *   Focus(pid, nummer)                                                         es hat die Tastatur bekommen
 *   Gone(pid, nummer)                                                          es ist zu
 *
 * Fenster ohne Menü (Dialoge) meldet es nicht, dann bleibt wie auf dem Mac das Menü des Programms stehen.
 */
#include <unistd.h>

#include "consts.h"
#include "datastructs-private.h"
#include "datastructs.h"
#include "platform.h"

#define NAME "org.clokeos.AppMenu"
#define PATH "/org/clokeos/AppMenu"

typedef struct
{
	GtkWindow *window;
	WindowData *data;
	char *path;
	guint idle;
	bool known; /* tux-appmenu kennt das Fenster */
} Entry;

static GList *entries;

static GDBusConnection *session(void)
{
	return g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL); /* immer dieselbe Verbindung, NULL ohne Bus */
}

static void tell(const char *method, GVariant *args)
{
	GDBusConnection *bus = session();

	if (bus == NULL)
	{
		g_variant_unref(g_variant_ref_sink(args));
		return;
	}
	g_dbus_connection_call(bus, NAME, PATH, NAME, method, args, NULL, G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, NULL, NULL, NULL);
	g_object_unref(bus);
}

static void tell_focus(Entry *e)
{
	if (e->known && gtk_window_is_active(e->window))
		tell("Focus", g_variant_new("(uu)", (guint)getpid(), e->data->window_id));
}

static gboolean announce(gpointer p)
{
	Entry *e = p;
	GtkApplication *app = gtk_window_get_application(e->window);
	const char *app_path = "";
	char *win_path = NULL;

	e->idle = 0;
	if (g_menu_model_get_n_items(G_MENU_MODEL(e->data->menu_model)) == 0)
	{
		if (e->known)
			tell("Gone", g_variant_new("(uu)", (guint)getpid(), e->data->window_id));
		e->known = false;
		return G_SOURCE_REMOVE;
	}
	if (app != NULL && g_application_get_dbus_object_path(G_APPLICATION(app)) != NULL)
	{
		app_path = g_application_get_dbus_object_path(G_APPLICATION(app));
		if (GTK_IS_APPLICATION_WINDOW(e->window))
			win_path = g_strdup_printf("%s/window/%u",
			                           app_path,
			                           gtk_application_window_get_id(GTK_APPLICATION_WINDOW(e->window)));
	}
	tell("Window",
	     g_variant_new("(uussss)", (guint)getpid(), e->data->window_id, e->path, e->path, app_path, win_path ? win_path : ""));
	g_free(win_path);
	e->known = true;
	tell_focus(e);
	return G_SOURCE_REMOVE;
}

static void schedule(Entry *e)
{
	if (e->idle == 0)
		e->idle = g_idle_add(announce, e);
}

static void on_items_changed(GMenuModel *model, gint pos, gint removed, gint added, gpointer e)
{
	schedule(e);
}

static void on_active(GObject *window, GParamSpec *pspec, gpointer e)
{
	tell_focus(e);
}

/* tux-appmenu ist (wieder) da: alle Fenster noch einmal melden */
G_GNUC_INTERNAL void clokeos_announce_all(void)
{
	for (GList *i = entries; i != NULL; i = i->next)
		schedule(i->data);
}

static void entry_free(gpointer p)
{
	for (GList *i = entries; i != NULL; i = i->next)
	{
		Entry *e = i->data;

		if (e->data != p)
			continue;
		entries = g_list_delete_link(entries, i);
		if (e->known)
			tell("Gone", g_variant_new("(uu)", (guint)getpid(), e->data->window_id));
		if (e->idle != 0)
			g_source_remove(e->idle);
		g_signal_handlers_disconnect_by_data(e->window, e);
		g_signal_handlers_disconnect_by_data(e->data->menu_model, e);
		g_free(e->path);
		g_free(e);
		break;
	}
	window_data_free(p);
}

static WindowData *get_window_data(GtkWindow *window)
{
	static guint window_id;
	WindowData *data;
	GDBusConnection *bus;
	GtkApplication *app;
	Entry *e;

	g_return_val_if_fail(GTK_IS_WINDOW(window), NULL);
	data = g_object_get_qdata(G_OBJECT(window), window_data_quark());
	if (data != NULL)
		return data;
	bus = session();
	if (bus == NULL)
		return NULL;

	data               = window_data_new();
	data->window_id    = ++window_id;
	data->menu_model   = g_menu_new();
	data->action_group = unity_gtk_action_group_new(NULL);
	/* Programme mit gtk_application_set_menubar: GTK blendet deren Leiste mit gtk-shell-shows-menubar selbst aus */
	app = gtk_window_get_application(window);
	if (GTK_IS_APPLICATION_WINDOW(window) && app != NULL && gtk_application_get_menubar(app) != NULL)
	{
		data->old_model = g_object_ref(gtk_application_get_menubar(app));
		g_menu_append_section(data->menu_model, NULL, data->old_model);
	}

	e         = g_new0(Entry, 1);
	e->window = window;
	e->data   = data;
	e->path   = g_strdup_printf(OBJECT_PATH "/%u", data->window_id);
	entries   = g_list_prepend(entries, e);
	data->menu_model_export_id =
	    g_dbus_connection_export_menu_model(bus, e->path, G_MENU_MODEL(data->menu_model), NULL);
	data->action_group_export_id =
	    g_dbus_connection_export_action_group(bus, e->path, G_ACTION_GROUP(data->action_group), NULL);
	g_signal_connect(data->menu_model, "items-changed", G_CALLBACK(on_items_changed), e);
	g_signal_connect(window, "notify::is-active", G_CALLBACK(on_active), e);
	g_object_set_qdata_full(G_OBJECT(window), window_data_quark(), data, entry_free);
	schedule(e);
	g_object_unref(bus);
	return data;
}

G_GNUC_INTERNAL WindowData *gtk_x11_window_get_window_data(GtkWindow *window)
{
	return get_window_data(window);
}

G_GNUC_INTERNAL WindowData *gtk_wayland_window_get_window_data(GtkWindow *window)
{
	return get_window_data(window);
}
