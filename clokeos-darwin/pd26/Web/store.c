/* Favoriten, Verlauf und Einstellungen: kleine Textdateien unter ~/Library/Application Support/Web, nur für den Benutzer lesbar.
 * Geschrieben wird gesammelt, drei Sekunden nach der letzten Änderung und beim Beenden. */
#include "web.h"
#include <string.h>

#define MOST_VISITS 3000

GPtrArray *favourites, *visits;
static GKeyFile *settings;
static guint saving;
static gboolean dirty_favourites, dirty_visits, dirty_settings;

const Engine engines[] = {
    { "duckduckgo", "DuckDuckGo", "https://duckduckgo.com/?q=" },
    { "startpage", "Startpage", "https://www.startpage.com/sp/search?query=" },
    { "ecosia", "Ecosia", "https://www.ecosia.org/search?q=" },
    { "google", "Google", "https://www.google.com/search?q=" },
    { "bing", "Bing", "https://www.bing.com/search?q=" },
    { NULL, NULL, NULL }
};

char *store_dir(const char *leaf)
{
    char *dir = g_build_filename(g_get_home_dir(), "Library", "Application Support", "Web", leaf, NULL);

    g_mkdir_with_parents(dir, 0700);
    return dir;
}

static char *file(const char *name)
{
    char *dir = store_dir(NULL), *path = g_build_filename(dir, name, NULL);

    g_free(dir);
    return path;
}

/* eine Zeile je Eintrag, Tabulatoren trennen: beides darf im Text nicht vorkommen */
static char *plain(const char *text)
{
    return g_strdelimit(g_strdup(text ? text : ""), "\t\r\n", ' ');
}

static void free_favourite(gpointer p)
{
    Favourite *f = p;

    g_free(f->uri);
    g_free(f->title);
    g_free(f);
}

static void free_visit(gpointer p)
{
    Visit *v = p;

    g_free(v->uri);
    g_free(v->title);
    g_free(v);
}

static void write_file(const char *name, GString *text)
{
    char *path = file(name);

    g_file_set_contents_full(path, text->str, (gssize)text->len, G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL);
    g_free(path);
    g_string_free(text, TRUE);
}

void store_save(void)
{
    if (saving) {
        g_source_remove(saving);
        saving = 0;
    }
    if (dirty_favourites) {
        GString *s = g_string_new(NULL);
        for (guint i = 0; i < favourites->len; i++) {
            Favourite *f = favourites->pdata[i];
            g_string_append_printf(s, "%s\t%s\n", f->uri, f->title);
        }
        write_file("Favourites", s);
    }
    if (dirty_visits) {
        GString *s = g_string_new(NULL);
        for (guint i = 0; i < visits->len; i++) {
            Visit *v = visits->pdata[i];
            g_string_append_printf(s, "%" G_GINT64_FORMAT "\t%u\t%s\t%s\n", v->when, v->count, v->uri, v->title);
        }
        write_file("History", s);
    }
    if (dirty_settings) {
        char *text = g_key_file_to_data(settings, NULL, NULL);
        write_file("Settings", g_string_new(text));
        g_free(text);
    }
    dirty_favourites = dirty_visits = dirty_settings = FALSE;
}

static gboolean save_now(gpointer unused)
{
    (void)unused;
    saving = 0;
    store_save();
    return G_SOURCE_REMOVE;
}

static void save_soon(void)
{
    if (saving)
        g_source_remove(saving);
    saving = g_timeout_add_seconds(3, save_now, NULL);
    web_changed();
}

static Favourite *favourite_new(const char *uri, const char *title)
{
    Favourite *f = g_new0(Favourite, 1);

    f->uri = plain(uri);
    f->title = plain(title && *title ? title : uri);
    return f;
}

void store_load(void)
{
    static const char *const first[][2] = {
        { "https://github.com/cloke-tech/ClokeOS", "ClokeOS" }, { "https://www.wikipedia.org/", "Wikipedia" },
        { "https://duckduckgo.com/", "DuckDuckGo" }, { "https://www.openstreetmap.org/", "OpenStreetMap" },
        { "https://github.com/", "GitHub" }, { "https://www.puredarwin.org/", "PureDarwin" },
    };
    char *path = file("Favourites"), *text = NULL;

    favourites = g_ptr_array_new_with_free_func(free_favourite);
    visits = g_ptr_array_new_with_free_func(free_visit);
    settings = g_key_file_new();
    if (g_file_get_contents(path, &text, NULL, NULL)) {
        char **lines = g_strsplit(text, "\n", -1);
        for (char **l = lines; *l; l++) {
            char **part = g_strsplit(*l, "\t", 2);
            if (part[0] && *part[0])
                g_ptr_array_add(favourites, favourite_new(part[0], part[1]));
            g_strfreev(part);
        }
        g_strfreev(lines);
        g_free(text);
    } else {
        for (guint i = 0; i < G_N_ELEMENTS(first); i++)
            g_ptr_array_add(favourites, favourite_new(first[i][0], first[i][1]));
    }
    g_free(path);
    path = file("History");
    if (g_file_get_contents(path, &text, NULL, NULL)) {
        char **lines = g_strsplit(text, "\n", -1);
        for (char **l = lines; *l; l++) {
            char **part = g_strsplit(*l, "\t", 4);
            if (g_strv_length(part) == 4 && *part[2]) {
                Visit *v = g_new0(Visit, 1);
                v->when = g_ascii_strtoll(part[0], NULL, 10);
                v->count = (guint)g_ascii_strtoull(part[1], NULL, 10);
                v->uri = g_strdup(part[2]);
                v->title = g_strdup(part[3]);
                g_ptr_array_add(visits, v);
            }
            g_strfreev(part);
        }
        g_strfreev(lines);
        g_free(text);
    }
    g_free(path);
    path = file("Settings");
    g_key_file_load_from_file(settings, path, G_KEY_FILE_NONE, NULL);
    g_free(path);
}

int store_favourite(const char *uri)
{
    for (guint i = 0; uri && i < favourites->len; i++)
        if (strcmp(((Favourite *)favourites->pdata[i])->uri, uri) == 0)
            return (int)i;
    return -1;
}

void store_add_favourite(const char *uri, const char *title)
{
    if (!uri || !*uri || store_favourite(uri) >= 0)
        return;
    g_ptr_array_add(favourites, favourite_new(uri, title));
    dirty_favourites = TRUE;
    save_soon();
}

void store_remove_favourite(const char *uri)
{
    int i = store_favourite(uri);

    if (i < 0)
        return;
    g_ptr_array_remove_index(favourites, (guint)i);
    dirty_favourites = TRUE;
    save_soon();
}

static int visit_index(const char *uri)
{
    for (int i = (int)visits->len - 1; uri && i >= 0; i--)
        if (strcmp(((Visit *)visits->pdata[i])->uri, uri) == 0)
            return i;
    return -1;
}

void store_visit(const char *uri, const char *title)
{
    int i = visit_index(uri);
    Visit *v;

    if (!uri || !(g_str_has_prefix(uri, "http://") || g_str_has_prefix(uri, "https://")))
        return;
    if (i >= 0) {
        v = g_ptr_array_steal_index(visits, (guint)i);
    } else {
        v = g_new0(Visit, 1);
        v->uri = plain(uri);
        v->title = plain(title);
    }
    v->when = g_get_real_time() / G_USEC_PER_SEC;
    v->count++;
    g_ptr_array_add(visits, v);
    if (visits->len > MOST_VISITS)
        g_ptr_array_remove_index(visits, 0);
    dirty_visits = TRUE;
    save_soon();
}

void store_title(const char *uri, const char *title)
{
    int i = visit_index(uri);
    Visit *v;

    if (i < 0 || !title || !*title)
        return;
    v = visits->pdata[i];
    if (strcmp(v->title, title) == 0)
        return;
    g_free(v->title);
    v->title = plain(title);
    dirty_visits = TRUE;
    save_soon();
}

void store_forget(const char *uri)
{
    int i = visit_index(uri);

    if (i < 0)
        return;
    g_ptr_array_remove_index(visits, (guint)i);
    dirty_visits = TRUE;
    save_soon();
}

void store_clear_history(void)
{
    g_ptr_array_set_size(visits, 0);
    dirty_visits = TRUE;
    save_soon();
    store_save();
}

char *store_get(const char *key, const char *fallback)
{
    char *value = g_key_file_get_string(settings, "Web", key, NULL);

    return value ? value : g_strdup(fallback);
}

void store_set(const char *key, const char *value)
{
    g_key_file_set_string(settings, "Web", key, value);
    dirty_settings = TRUE;
    save_soon();
}

const Engine *store_engine(void)
{
    char *id = store_get("search", "duckduckgo");
    const Engine *e = engines;

    for (const Engine *i = engines; i->id; i++)
        if (strcmp(i->id, id) == 0)
            e = i;
    g_free(id);
    return e;
}
