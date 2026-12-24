/*
 * tux-appmenu: Menüs der Linux-Programme für die ClokeOS-Menüleiste (Linux-Seite, läuft unter tux auf dem Sitzungsbus).
 *
 * GTK-Programme melden ihre Fenster über das Modul in diesem Ordner (platform.c) an org.clokeos.AppMenu. Dieses Programm liest
 * Menü (org.gtk.Menus) und Aktionen (org.gtk.Actions) des Fensters über D-Bus und spricht zeilenweise mit tux-menubar, das es
 * gestartet hat. Aus menubar/cloakmenu.c (CloakServer) entstanden, dort gibt es nur ein beobachtetes Fenster.
 *
 *   an tux-menubar:   M <pid> <fenster> <bytes>, danach <bytes> Menütext
 *                     A <pid> <fenster>     hat die Tastatur
 *                     G <pid> <fenster>     ist zu
 *   von tux-menubar:  C <pid> <fenster> <nummer>   Eintrag gewählt
 *
 * Menütext: je Zeile "<tiefe>\t<art>\t<nummer>\t<merkmale>\t<text>\t<kürzel>", art m = Untermenü, i = Eintrag, s = Trennlinie;
 * merkmale d (gesperrt), c (Haken), r (Auswahl); kürzel wie "Ctrl+Shift+n" mit GDK-Tastennamen. Wie raven/menubar.
 */
#include <gio/gio.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  char *action;
  GVariant *target;
} Act;

typedef struct {
  const char *prefix;
  GActionGroup *group;
} Group;

typedef struct {
  guint pid, id;
  char *sender, *path[4]; /* Menü, dann Aktionen unity, app, win ("" = keine) */
  GMenuModel *root;
  Group groups[3];
  GPtrArray *acts;     /* Nummer -> Act der letzten Ausgabe */
  GHashTable *watched; /* Menümodelle mit items-changed-Beobachter */
  char *last;          /* zuletzt gesendeter Text */
  guint dump_id;
} Win;

static GDBusConnection *bus;
static GList *wins;

static void act_free(gpointer p) {
  Act *a = p;
  g_free(a->action);
  if (a->target) g_variant_unref(a->target);
  g_free(a);
}

static gboolean dump(gpointer w);

static void schedule(Win *w) {
  if (!w->dump_id) w->dump_id = g_timeout_add(40, dump, w);
}

static void on_items_changed(GMenuModel *m, gint pos, gint removed, gint added, gpointer w) { schedule(w); }
static void on_action(GActionGroup *g, const char *name, gpointer w) { schedule(w); }
static void on_action_bool(GActionGroup *g, const char *name, gboolean b, gpointer w) { schedule(w); }
static void on_action_state(GActionGroup *g, const char *name, GVariant *v, gpointer w) { schedule(w); }

static void watch_model(Win *w, GMenuModel *m) {
  if (g_hash_table_contains(w->watched, m)) return;
  g_hash_table_add(w->watched, g_object_ref(m));
  g_signal_connect(m, "items-changed", G_CALLBACK(on_items_changed), w);
}

static GActionGroup *group_for(Win *w, const char *action, const char **name) {
  const char *dot = strchr(action, '.');
  if (!dot) return NULL;
  for (int i = 0; i < 3; i++)
    if (w->groups[i].group && strlen(w->groups[i].prefix) == (size_t)(dot - action) &&
        !strncmp(w->groups[i].prefix, action, dot - action)) {
      *name = dot + 1;
      return w->groups[i].group;
    }
  return NULL;
}

/* "_Datei" -> "Datei", "__" -> "_"; Tabulatoren und Zeilenumbrüche stören das Zeilenformat */
static void clean_label(const char *in, char *out, size_t n) {
  size_t k = 0;
  for (const char *p = in; *p && k + 1 < n; p++) {
    if (*p == '_') {
      if (p[1] == '_') out[k++] = '_', p++;
      continue;
    }
    out[k++] = *p == '\t' || *p == '\n' || *p == '\r' ? ' ' : *p;
  }
  out[k] = 0;
}

/* "<Primary><Shift>z" -> "Ctrl+Shift+z" */
static void accel_text(const char *accel, char *out, size_t n) {
  bool ctl = false, alt = false, shift = false, cmd = false;
  const char *p = accel;
  while (*p == '<') {
    const char *e = strchr(p, '>');
    if (!e) break;
    size_t l = e - p - 1;
    if (!strncmp(p + 1, "Primary", l) || !strncmp(p + 1, "Control", l) || !strncmp(p + 1, "Ctrl", l)) ctl = true;
    else if (!strncmp(p + 1, "Shift", l)) shift = true;
    else if (!strncmp(p + 1, "Alt", l) || !strncmp(p + 1, "Mod1", l)) alt = true;
    else if (!strncmp(p + 1, "Super", l) || !strncmp(p + 1, "Meta", l)) cmd = true;
    p = e + 1;
  }
  snprintf(out, n, "%s%s%s%s%s", *p && ctl ? "Ctrl+" : "", *p && alt ? "Alt+" : "", *p && shift ? "Shift+" : "", *p && cmd ? "Super+" : "", p);
}

/* Kürzel als Text, wie GTK es am Menüeintrag anzeigt ("Shift+Ctrl+N"), in dieselbe Schreibweise */
static void accel_label_text(const char *label, char *out, size_t n) {
  char buf[64];
  snprintf(buf, sizeof buf, "%s", label);
  bool ctl = false, alt = false, shift = false, cmd = false;
  char *key = buf, *plus;
  while ((plus = strchr(key, '+')) && plus[1]) {
    *plus = 0;
    if (!g_ascii_strcasecmp(key, "Ctrl") || !g_ascii_strcasecmp(key, "Control") || !g_ascii_strcasecmp(key, "Strg")) ctl = true;
    else if (!g_ascii_strcasecmp(key, "Shift") || !g_ascii_strcasecmp(key, "Umschalt")) shift = true;
    else if (!g_ascii_strcasecmp(key, "Alt")) alt = true;
    else if (!g_ascii_strcasecmp(key, "Super") || !g_ascii_strcasecmp(key, "Meta")) cmd = true;
    else {
      *plus = '+';
      break;
    }
    key = plus + 1;
  }
  char gtk[96];
  snprintf(gtk, sizeof gtk, "%s%s%s%s%s", ctl ? "<Primary>" : "", alt ? "<Alt>" : "", shift ? "<Shift>" : "",
           cmd ? "<Super>" : "", key);
  accel_text(gtk, out, n);
}

typedef struct {
  bool any;     /* auf dieser Ebene schon etwas ausgegeben */
  bool pending; /* Trennlinie vor dem nächsten Eintrag */
} Level;

static void emit(GString *o, int depth, char kind, unsigned id, const char *flags, const char *label, const char *accel) {
  g_string_append_printf(o, "%d\t%c\t%u\t%s\t%s\t%s\n", depth, kind, id, flags, label, accel);
}

static void dump_model(Win *w, GString *o, GMenuModel *m, int depth, Level *lv) {
  watch_model(w, m);
  int n = g_menu_model_get_n_items(m); /* lädt das Modell nach und nach, items-changed folgt */
  for (int i = 0; i < n; i++) {
    GMenuModel *sec = g_menu_model_get_item_link(m, i, G_MENU_LINK_SECTION);
    if (sec) {
      if (lv->any) lv->pending = true;
      dump_model(w, o, sec, depth, lv);
      if (lv->any) lv->pending = true;
      g_object_unref(sec);
      continue;
    }
    char *label = NULL, *action = NULL, *accel = NULL, *accel_label = NULL, *hidden = NULL;
    g_menu_model_get_item_attribute(m, i, G_MENU_ATTRIBUTE_LABEL, "s", &label);
    g_menu_model_get_item_attribute(m, i, G_MENU_ATTRIBUTE_ACTION, "s", &action);
    g_menu_model_get_item_attribute(m, i, "accel", "s", &accel);
    g_menu_model_get_item_attribute(m, i, "x-canonical-accel", "s", &accel_label);
    g_menu_model_get_item_attribute(m, i, "hidden-when", "s", &hidden);
    GVariant *target = g_menu_model_get_item_attribute_value(m, i, G_MENU_ATTRIBUTE_TARGET, NULL);
    GMenuModel *sub = g_menu_model_get_item_link(m, i, G_MENU_LINK_SUBMENU);

    bool disabled = false, checked = false, radio = false, missing = false;
    if (action) {
      const char *name;
      GActionGroup *g = group_for(w, action, &name);
      gboolean enabled = FALSE;
      GVariant *state = NULL;
      if (g && g_action_group_query_action(g, name, &enabled, NULL, NULL, NULL, &state)) {
        disabled = !enabled;
        if (state && target) {
          radio = true;
          checked = g_variant_equal(state, target);
        } else if (state && g_variant_is_of_type(state, G_VARIANT_TYPE_BOOLEAN)) {
          checked = g_variant_get_boolean(state);
        }
      } else {
        missing = true;
        disabled = true;
      }
      if (state) g_variant_unref(state);
    } else if (!sub) {
      disabled = true;
    }
    bool hide = hidden && ((!strcmp(hidden, "action-disabled") && disabled) ||
                           (!strcmp(hidden, "action-missing") && missing) || !strcmp(hidden, "macos-menubar"));
    if (!hide && label) {
      if (lv->pending && lv->any) emit(o, depth, 's', 0, "", "", "");
      lv->pending = false;
      lv->any = true;
      char text[256], keys[64] = "", flags[4] = "";
      clean_label(label, text, sizeof text);
      if (accel) accel_text(accel, keys, sizeof keys);
      else if (accel_label) accel_label_text(accel_label, keys, sizeof keys);
      size_t f = 0;
      if (disabled && !sub) flags[f++] = 'd';
      if (checked) flags[f++] = 'c';
      if (radio) flags[f++] = 'r';
      unsigned id = 0;
      if (action && !sub) {
        Act *a = g_new0(Act, 1);
        a->action = g_strdup(action);
        a->target = target ? g_variant_ref(target) : NULL;
        g_ptr_array_add(w->acts, a);
        id = w->acts->len - 1;
      }
      emit(o, depth, sub ? 'm' : 'i', id, flags, text, keys);
      if (sub) {
        Level inner = {0};
        dump_model(w, o, sub, depth + 1, &inner);
      }
    }
    if (sub) g_object_unref(sub);
    if (target) g_variant_unref(target);
    g_free(label);
    g_free(action);
    g_free(accel);
    g_free(accel_label);
    g_free(hidden);
  }
}

static gboolean dump(gpointer p) {
  Win *w = p;
  w->dump_id = 0;
  g_ptr_array_set_size(w->acts, 0);
  GString *o = g_string_new(NULL);
  Level lv = {0};
  dump_model(w, o, w->root, 0, &lv);
  if (o->len && g_strcmp0(o->str, w->last)) {
    printf("M %u %u %zu\n", w->pid, w->id, (size_t)o->len);
    fwrite(o->str, 1, o->len, stdout);
    fflush(stdout);
    g_free(w->last);
    w->last = g_strdup(o->str);
  }
  g_string_free(o, TRUE);
  return G_SOURCE_REMOVE;
}

static Win *find(guint pid, guint id) {
  for (GList *i = wins; i; i = i->next)
    if (((Win *)i->data)->pid == pid && ((Win *)i->data)->id == id) return i->data;
  return NULL;
}

static void drop(Win *w, bool tell) {
  wins = g_list_remove(wins, w);
  if (tell) printf("G %u %u\n", w->pid, w->id), fflush(stdout);
  if (w->dump_id) g_source_remove(w->dump_id);
  GHashTableIter it;
  gpointer m;
  g_hash_table_iter_init(&it, w->watched);
  while (g_hash_table_iter_next(&it, &m, NULL)) g_signal_handlers_disconnect_by_data(m, w);
  g_hash_table_unref(w->watched);
  for (int i = 0; i < 3; i++)
    if (w->groups[i].group) {
      g_signal_handlers_disconnect_by_data(w->groups[i].group, w);
      g_object_unref(w->groups[i].group);
    }
  g_clear_object(&w->root);
  g_ptr_array_unref(w->acts);
  for (int i = 0; i < 4; i++) g_free(w->path[i]);
  g_free(w->sender);
  g_free(w->last);
  g_free(w);
}

/* erst laden, wenn das Fenster dran ist: ein Menübaum sind viele kleine D-Bus-Anfragen */
static void load(Win *w) {
  if (w->root) return;
  static const char *const prefix[] = {"unity", "app", "win"};
  static const char *const sigs[] = {"action-added", "action-removed", "action-enabled-changed", "action-state-changed"};
  const GCallback cbs[] = {G_CALLBACK(on_action), G_CALLBACK(on_action), G_CALLBACK(on_action_bool), G_CALLBACK(on_action_state)};
  w->root = G_MENU_MODEL(g_dbus_menu_model_get(bus, w->sender, w->path[0]));
  for (int i = 0; i < 3; i++) {
    w->groups[i].prefix = prefix[i];
    if (!*w->path[i + 1]) continue;
    GActionGroup *g = w->groups[i].group = G_ACTION_GROUP(g_dbus_action_group_get(bus, w->sender, w->path[i + 1]));
    for (int k = 0; k < 4; k++) g_signal_connect(g, sigs[k], cbs[k], w);
    g_strfreev(g_action_group_list_actions(g)); /* stößt das Laden der Aktionen an */
  }
  schedule(w);
}

static void on_call(GDBusConnection *c, const char *sender, const char *path, const char *iface, const char *method, GVariant *args,
                    GDBusMethodInvocation *inv, gpointer unused) {
  guint pid, id;
  if (!strcmp(method, "Window")) {
    const char *p[4];
    g_variant_get(args, "(uu&s&s&s&s)", &pid, &id, &p[0], &p[1], &p[2], &p[3]);
    Win *w = find(pid, id);
    bool same = w && !strcmp(w->sender, sender);
    for (int i = 0; same && i < 4; i++) same = !strcmp(w->path[i], p[i]);
    bool ok = g_variant_is_object_path(p[0]);
    for (int i = 1; i < 4; i++) ok = ok && (!*p[i] || g_variant_is_object_path(p[i]));
    if (!same && ok) {
      if (w) drop(w, false);
      w = g_new0(Win, 1);
      w->pid = pid;
      w->id = id;
      w->sender = g_strdup(sender);
      for (int i = 0; i < 4; i++) w->path[i] = g_strdup(p[i]);
      w->acts = g_ptr_array_new_with_free_func(act_free);
      w->watched = g_hash_table_new_full(g_direct_hash, g_direct_equal, g_object_unref, NULL);
      wins = g_list_prepend(wins, w);
    }
  } else {
    g_variant_get(args, "(uu)", &pid, &id);
    Win *w = find(pid, id);
    if (w && !strcmp(method, "Focus")) {
      printf("A %u %u\n", pid, id);
      fflush(stdout);
      load(w);
    } else if (w && !strcmp(method, "Gone")) {
      drop(w, true);
    }
  }
  g_dbus_method_invocation_return_value(inv, NULL);
}

/* ein Programm hat den Bus verlassen */
static void on_owner(GDBusConnection *c, const char *sender, const char *path, const char *iface, const char *signal, GVariant *args,
                     gpointer unused) {
  const char *name, *old, *new;
  g_variant_get(args, "(&s&s&s)", &name, &old, &new);
  if (*new) return;
  for (GList *i = wins, *next; i; i = next) {
    next = i->next;
    if (!strcmp(((Win *)i->data)->sender, name)) drop(i->data, true);
  }
}

static void command(char *line) {
  guint pid, id, nr;
  if (sscanf(line, "C %u %u %u", &pid, &id, &nr) == 3) {
    Win *w = find(pid, id);
    if (!w || nr >= w->acts->len) return;
    Act *a = w->acts->pdata[nr];
    const char *name;
    GActionGroup *g = group_for(w, a->action, &name);
    if (g) g_action_group_activate_action(g, name, a->target);
  }
}

static gboolean on_stdin(GIOChannel *ch, GIOCondition cond, gpointer loop) {
  char *line = NULL;
  gsize len;
  GIOStatus st = g_io_channel_read_line(ch, &line, &len, NULL, NULL);
  if (st == G_IO_STATUS_EOF || st == G_IO_STATUS_ERROR) {
    g_main_loop_quit(loop); /* tux-menubar ist weg: ohne den Namen auf dem Bus zeigen die Programme ihr Menü wieder selbst */
    return G_SOURCE_REMOVE;
  }
  if (line) command(line);
  g_free(line);
  return G_SOURCE_CONTINUE;
}

static void on_lost(GDBusConnection *c, const char *name, gpointer loop) { g_main_loop_quit(loop); }

static const char xml[] =
  "<node><interface name='org.clokeos.AppMenu'>"
  "<method name='Window'><arg type='u' direction='in'/><arg type='u' direction='in'/><arg type='s' direction='in'/>"
  "<arg type='s' direction='in'/><arg type='s' direction='in'/><arg type='s' direction='in'/></method>"
  "<method name='Focus'><arg type='u' direction='in'/><arg type='u' direction='in'/></method>"
  "<method name='Gone'><arg type='u' direction='in'/><arg type='u' direction='in'/></method>"
  "</interface></node>";

int main(void) {
  GError *err = NULL;
  bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
  if (!bus) {
    fprintf(stderr, "tux-appmenu: kein Sitzungsbus: %s\n", err ? err->message : "?");
    return 1;
  }
  GMainLoop *loop = g_main_loop_new(NULL, FALSE);
  static const GDBusInterfaceVTable vtable = {on_call, NULL, NULL, {0}};
  GDBusNodeInfo *node = g_dbus_node_info_new_for_xml(xml, NULL);
  g_dbus_connection_register_object(bus, "/org/clokeos/AppMenu", node->interfaces[0], &vtable, NULL, NULL, NULL);
  g_dbus_connection_signal_subscribe(bus, "org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged", "/org/freedesktop/DBus", NULL,
                                     G_DBUS_SIGNAL_FLAGS_NONE, on_owner, NULL, NULL);
  g_bus_own_name_on_connection(bus, "org.clokeos.AppMenu", G_BUS_NAME_OWNER_FLAGS_NONE, NULL, on_lost, loop, NULL);
  GIOChannel *ch = g_io_channel_unix_new(0);
  g_io_add_watch(ch, G_IO_IN | G_IO_HUP | G_IO_ERR, on_stdin, loop);
  g_main_loop_run(loop);
  return 0;
}
