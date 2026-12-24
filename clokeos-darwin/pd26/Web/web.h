/* Web für ClokeOS: gemeinsame Teile.
 *   main.c    Fenster, Tabs, Adressfeld, Suche, Herunterladen (Fork von PureDarwins Web)
 *   page.c    eigene Seiten unter clokeos:// (Start, Verlauf, Einstellungen, Fehler)
 *   store.c   Favoriten, Verlauf, Einstellungen im Benutzerordner
 *   look.c    Farben des Systems als GTK-Stil, Zeichen der Knöpfe
 *   system.m  Menüleiste, Beenden, Hell/Dunkel und Akzentfarbe, Übersetzung */
#ifndef CLOKEOS_WEB_H
#define CLOKEOS_WEB_H

#include "webkit.h"

#define WEB_SCHEME "clokeos"
#define WEB_START "clokeos://start"
#define WEB_HISTORY "clokeos://history"
#define WEB_SETTINGS "clokeos://settings"
#define WEB_DO "clokeos://do/"          /* Verweis auf einer eigenen Seite, der etwas tut */

/* Befehle: Menüleiste, Menü im Fenster und Tasten lösen dieselben aus */
enum {
    ACT_ABOUT = 1, ACT_SETTINGS, ACT_QUIT,
    ACT_NEW_WINDOW, ACT_NEW_PRIVATE, ACT_NEW_TAB, ACT_OPEN_LOCATION, ACT_CLOSE_WINDOW, ACT_CLOSE_TAB, ACT_FIREFOX,
    ACT_UNDO, ACT_REDO, ACT_CUT, ACT_COPY, ACT_PASTE, ACT_SELECT_ALL, ACT_FIND, ACT_FIND_NEXT, ACT_FIND_PREVIOUS,
    ACT_RELOAD, ACT_RELOAD_FULL, ACT_STOP, ACT_ZOOM_RESET, ACT_ZOOM_IN, ACT_ZOOM_OUT, ACT_INSPECTOR,
    ACT_HOME, ACT_BACK, ACT_FORWARD, ACT_HISTORY, ACT_REOPEN_TAB,
    ACT_FAVOURITE, ACT_MINIMIZE, ACT_ZOOM, ACT_PREVIOUS_TAB, ACT_NEXT_TAB, ACT_DOWNLOADS,
    ACT_OPEN_FAVOURITE = 1000, ACT_OPEN_VISIT = 2000
};
void web_action(int action);
void web_changed(void);                 /* Favoriten, Verlauf oder Fenster anders: Menüs neu */
void web_look_changed(void);
void web_open(const char *uri, gboolean new_tab);

/* store.c */
typedef struct { char *uri, *title; } Favourite;
typedef struct { char *uri, *title; gint64 when; guint count; } Visit;
extern GPtrArray *favourites;           /* Favourite, in der Reihenfolge des Nutzers */
extern GPtrArray *visits;               /* Visit, der jüngste zuletzt */
void store_load(void);
void store_save(void);
char *store_dir(const char *leaf);
int store_favourite(const char *uri);   /* Stelle oder -1 */
void store_add_favourite(const char *uri, const char *title);
void store_remove_favourite(const char *uri);
void store_visit(const char *uri, const char *title);
void store_title(const char *uri, const char *title);
void store_forget(const char *uri);
void store_clear_history(void);
char *store_get(const char *key, const char *fallback);
void store_set(const char *key, const char *value);

/* Suchmaschinen: Kürzel, Name, Adresse bis zum Suchwort */
typedef struct { const char *id, *name, *url; } Engine;
extern const Engine engines[];
const Engine *store_engine(void);

/* page.c */
void page_register(WebKitWebContext *context);
gboolean page_is_ours(const char *uri);
char *page_host(const char *uri);       /* "www.example.org" ohne "www." oder NULL */
char *page_error(const char *uri, const char *title, const char *message, gboolean certificate);

/* look.c */
typedef enum {
    ICON_BACK, ICON_FORWARD, ICON_RELOAD, ICON_STOP, ICON_PLUS, ICON_MORE, ICON_LOCK, ICON_WARNING, ICON_STAR, ICON_STARRED,
    ICON_DOWNLOAD, ICON_CLOSE, ICON_SEARCH, ICON_UP, ICON_DOWN, ICON_GLOBE, ICON_PRIVATE, ICON_FOLDER
} Icon;
extern GdkRGBA look_page, look_accent;  /* Hintergrund eigener Seiten, Akzentfarbe */
void look_update(void);
char *look_resource(const char *name);
GtkWidget *icon_new(Icon icon, int size);
void icon_set(GtkWidget *widget, Icon icon);
void icon_set_progress(GtkWidget *widget, double fraction);
GtkWidget *lights_new(GtkWidget *window);

/* system.m */
const char *tr(const char *text);
gboolean system_dark(void);
void system_accent(GdkRGBA *color);
char **system_languages(void);
void system_start(const char *name);
/* Zeilen "tiefe \t art (m Menü, i Eintrag, s Strich) \t nummer \t zeichen (d aus, c Haken) \t text \t taste (z. B. shift+cmd+t)" */
void system_publish(const char *text);
void system_activate(void);
void system_run(const char *const *argv);

#endif
