/* Eigene Seiten unter clokeos://: Startseite, Verlauf, Einstellungen, Fehler. Sie entstehen bei jedem Aufruf neu aus den Daten des
 * Nutzers; fremde Seiten kommen nicht an die Adressen heran (als "local" angemeldet), und Verweise auf clokeos://do/ gelten nur, wenn
 * eine eigene Seite offen ist (main.c, on_decide_policy). */
#include "web.h"
#include <string.h>
#include <time.h>

gboolean page_is_ours(const char *uri)
{
    return uri && g_str_has_prefix(uri, WEB_SCHEME "://");
}

char *page_host(const char *uri)
{
    GUri *u = uri ? g_uri_parse(uri, G_URI_FLAGS_PARSE_RELAXED, NULL) : NULL;
    const char *host = u ? g_uri_get_host(u) : NULL;
    const char *name = host && *host ? g_str_has_prefix(host, "www.") ? host + 4 : host : NULL;
    char *out = !name ? NULL : g_uri_get_port(u) > 0 ? g_strdup_printf("%s:%d", name, g_uri_get_port(u)) : g_strdup(name);

    if (u)
        g_uri_unref(u);
    return out;
}

static char *esc(const char *text)
{
    return g_markup_escape_text(text ? text : "", -1);
}

static GString *page_new(const char *title, const char *kind)
{
    GString *s = g_string_new(look_page.red < .5 ? "<!DOCTYPE html><html class=\"dark\">" : "<!DOCTYPE html><html>");
    char *name = esc(title), *path = look_resource("page.css"), *css = NULL;

    g_string_append(s, "<head><meta charset=\"utf-8\"><meta name=\"color-scheme\" content=\"light dark\"><title>");
    g_file_get_contents(path, &css, NULL, NULL);
    g_string_append_printf(s, "%s</title><style>:root{--accent:rgb(%d,%d,%d)}%s</style></head><body class=\"%s\">", name,
                           (int)(look_accent.red * 255 + .5), (int)(look_accent.green * 255 + .5), (int)(look_accent.blue * 255 + .5),
                           css ? css : "", kind);
    g_free(css);
    g_free(path);
    g_free(name);
    return s;
}

/* Kachel mit dem Zeichen der Seite; solange (oder falls nie) eins da ist, steht der erste Buchstabe auf einer festen Farbe je Seite */
static void append_icon(GString *s, const char *uri, const char *title)
{
    char *host = page_host(uri), *q = g_uri_escape_string(uri, NULL, FALSE);
    char letter[8] = { 0 };
    const char *from = title && *title && !strstr(title, "://") ? title : host ? host : "?";
    gunichar c = g_unichar_toupper(g_utf8_get_char_validated(from, -1) < 0x110000 ? g_utf8_get_char(from) : '?');
    guint hue = host ? g_str_hash(host) % 360 : 250;
    char *e;

    letter[g_unichar_to_utf8(c, letter)] = 0;
    e = esc(letter);
    g_string_append_printf(s, "<span class=\"icon\" style=\"--h:%u\"><b>%s</b><img src=\"" WEB_SCHEME "://icon/?%s\" alt=\"\" "
                           "onload=\"this.parentNode.className='icon has'\" onerror=\"this.remove()\"></span>", hue, e, q);
    g_free(e);
    g_free(q);
    g_free(host);
}

static void append_tile(GString *s, const char *uri, const char *title, const char *act, const char *tip)
{
    char *u = esc(uri), *t = esc(title && *title ? title : uri), *q = g_uri_escape_string(uri, NULL, FALSE), *h = esc(tip);

    g_string_append_printf(s, "<div class=\"tile\"><a href=\"%s\" title=\"%s\">", u, t);
    append_icon(s, uri, title);
    g_string_append_printf(s, "<span class=\"name\">%s</span></a><a class=\"x\" href=\"" WEB_DO "%s?%s\" title=\"%s\">×</a></div>", t, act, q, h);
    g_free(h);
    g_free(q);
    g_free(t);
    g_free(u);
}

static gint by_count(gconstpointer a, gconstpointer b)
{
    const Visit *x = *(Visit *const *)a, *y = *(Visit *const *)b;

    return x->count != y->count ? (x->count < y->count ? 1 : -1) : x->when < y->when ? 1 : -1;
}

static GString *start(void)
{
    GString *s = page_new(tr("Start Page"), "start");
    GPtrArray *often = g_ptr_array_new();
    GHashTable *hosts = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    guint shown = 0;

    g_string_append_printf(s, "<main><section><h2>%s</h2><div class=\"grid\">", tr("Favourites"));
    for (guint i = 0; i < favourites->len; i++) {
        Favourite *f = favourites->pdata[i];
        append_tile(s, f->uri, f->title, "unstar", tr("Remove from Favourites"));
    }
    if (favourites->len == 0)
        g_string_append_printf(s, "<p class=\"none\">%s</p>", tr("Click the star in the address field to add a page here."));
    g_string_append(s, "</div></section>");

    /* je Rechner nur die meistbesuchte Seite, und nur was öfter als einmal vorkam */
    for (guint i = 0; i < visits->len; i++) {
        Visit *v = visits->pdata[i];
        if (v->count > 1 && store_favourite(v->uri) < 0)
            g_ptr_array_add(often, v);
    }
    g_ptr_array_sort(often, by_count);
    for (guint i = 0; i < often->len && shown < 6; i++) {
        Visit *v = often->pdata[i];
        char *host = page_host(v->uri);
        if (!host || !g_hash_table_add(hosts, host))
            continue;
        if (shown++ == 0)
            g_string_append_printf(s, "<section><h2>%s</h2><div class=\"grid\">", tr("Frequently Visited"));
        append_tile(s, v->uri, v->title, "forget", tr("Remove from History"));
    }
    if (shown)
        g_string_append(s, "</div></section>");
    g_ptr_array_free(often, TRUE);
    g_hash_table_destroy(hosts);

    g_string_append_printf(s, "<section class=\"note\"><div><h3>%s</h3><p>%s</p></div><a class=\"button\" href=\"" WEB_DO "firefox\">%s</a></section>",
                           tr("Videos and web apps"), tr("Web is fast and light, but it cannot play video yet. Firefox can."),
                           g_file_test("/Applications/Firefox.app", G_FILE_TEST_EXISTS) ? tr("Open Firefox") : tr("Get Firefox"));
    g_string_append(s, "</main></body></html>");
    return s;
}

static char *day_name(gint64 when)
{
    GDateTime *now = g_date_time_new_now_local(), *then = g_date_time_new_from_unix_local(when), *yesterday = g_date_time_add_days(now, -1);
    char *out;

    if (!then)
        out = g_strdup("");
    else if (g_date_time_get_year(now) == g_date_time_get_year(then) && g_date_time_get_day_of_year(now) == g_date_time_get_day_of_year(then))
        out = g_strdup(tr("Today"));
    else if (g_date_time_get_year(yesterday) == g_date_time_get_year(then) && g_date_time_get_day_of_year(yesterday) == g_date_time_get_day_of_year(then))
        out = g_strdup(tr("Yesterday"));
    else
        out = g_date_time_format(then, "%x");
    if (then)
        g_date_time_unref(then);
    g_date_time_unref(yesterday);
    g_date_time_unref(now);
    return out;
}

static GString *history(void)
{
    GString *s = page_new(tr("History"), "history");
    char *last = NULL;

    g_string_append_printf(s, "<main><header><h1>%s</h1><input id=\"q\" type=\"search\" placeholder=\"%s\" autofocus>", tr("History"), tr("Search"));
    if (visits->len)
        g_string_append_printf(s, "<span id=\"ask\"><a class=\"button\" href=\"#\" onclick=\"document.getElementById('ask').className='sure';return false\">%s</a>"
                               "<a class=\"button danger\" href=\"" WEB_DO "clear\">%s</a></span>", tr("Clear History…"), tr("Clear Now"));
    g_string_append(s, "</header>");
    if (visits->len == 0)
        g_string_append_printf(s, "<p class=\"none\">%s</p>", tr("Pages you visit appear here."));
    for (int i = (int)visits->len - 1; i >= 0 && i >= (int)visits->len - 1000; i--) {
        Visit *v = visits->pdata[i];
        char *day = day_name(v->when), *u = esc(v->uri), *t = esc(*v->title ? v->title : v->uri), *host = page_host(v->uri);
        char *q = g_uri_escape_string(v->uri, NULL, FALSE), *h = esc(host ? host : v->uri);
        GDateTime *then = g_date_time_new_from_unix_local(v->when);
        char *clock = then ? g_date_time_format(then, "%H:%M") : g_strdup("");

        if (!last || strcmp(last, day)) {
            g_string_append_printf(s, "%s<section class=\"day\"><h2>%s</h2><div class=\"list\">", last ? "</div></section>" : "", day);
            g_free(last);
            last = g_strdup(day);
        }
        g_string_append_printf(s, "<div class=\"row\"><time>%s</time><a href=\"%s\">", clock, u);
        append_icon(s, v->uri, v->title);
        g_string_append_printf(s, "<span class=\"name\">%s</span><span class=\"host\">%s</span></a><a class=\"x\" href=\"" WEB_DO "forget?%s\" title=\"%s\">×</a></div>",
                               t, h, q, tr("Remove from History"));
        if (then)
            g_date_time_unref(then);
        g_free(clock);
        g_free(h);
        g_free(q);
        g_free(host);
        g_free(t);
        g_free(u);
        g_free(day);
    }
    if (last)
        g_string_append(s, "</div></section>");
    g_free(last);
    g_string_append(s, "</main><script>var q=document.getElementById('q');q.oninput=function(){var w=q.value.toLowerCase();"
                    "document.querySelectorAll('.row').forEach(function(r){r.hidden=r.textContent.toLowerCase().indexOf(w)<0});"
                    "document.querySelectorAll('.day').forEach(function(d){d.hidden=!d.querySelector('.row:not([hidden])')})}</script></body></html>");
    return s;
}

static void append_switch(GString *s, const char *label, const char *hint, const char *key, gboolean on)
{
    g_string_append_printf(s, "<a class=\"line\" href=\"" WEB_DO "set?%s=%s\"><span><b>%s</b><small>%s</small></span><i class=\"switch%s\"></i></a>",
                           key, on ? "0" : "1", label, hint, on ? " on" : "");
}

static GString *settings(void)
{
    GString *s = page_new(tr("Settings"), "settings");
    char *restore = store_get("restore", "0"), *others = store_get("thirdparty", "0");

    g_string_append_printf(s, "<main><header><h1>%s</h1></header><h2>%s</h2><div class=\"list\">", tr("Settings"), tr("Search engine"));
    for (const Engine *e = engines; e->id; e++)
        g_string_append_printf(s, "<a class=\"line\" href=\"" WEB_DO "set?search=%s\"><span><b>%s</b></span><i class=\"radio%s\"></i></a>", e->id, e->name,
                               store_engine() == e ? " on" : "");
    g_string_append_printf(s, "</div><h2>%s</h2><div class=\"list\">", tr("General"));
    append_switch(s, tr("Reopen tabs from last time"), tr("When Web starts, it opens the pages you had open."), "restore", *restore == '1');
    g_string_append_printf(s, "</div><h2>%s</h2><div class=\"list\">", tr("Privacy"));
    append_switch(s, tr("Allow third-party cookies"), tr("Some sites need them for signing in. They can also follow you from site to site."), "thirdparty", *others == '1');
    g_string_append_printf(s, "<div class=\"line\"><span><b>%s</b><small>%s</small></span><a class=\"button\" href=\"" WEB_DO "data\">%s</a></div>"
                           "<div class=\"line\"><span><b>%s</b></span><a class=\"button\" href=\"" WEB_HISTORY "\">%s</a></div></div>",
                           tr("Website data"), tr("Cookies and stored files of all sites. You will be signed out everywhere."), tr("Remove"),
                           tr("History"), tr("Show"));
    g_string_append_printf(s, "<p class=\"foot\">WebKitGTK %u.%u.%u</p></main></body></html>",
                           webkit_get_major_version(), webkit_get_minor_version(), webkit_get_micro_version());
    g_free(restore);
    g_free(others);
    return s;
}

char *page_error(const char *uri, const char *title, const char *message, gboolean certificate)
{
    GString *s = page_new(title, "error");
    char *u = esc(uri), *t = esc(title), *m = esc(message), *host = page_host(uri), *h = esc(host ? host : uri);

    g_string_append_printf(s, "<main><div class=\"sign\">!</div><h1>%s</h1><p>%s</p><p class=\"host\">%s</p><p class=\"buttons\">", t, m, h);
    if (certificate)
        g_string_append_printf(s, "<a class=\"button\" href=\"" WEB_DO "trust\">%s</a><a class=\"button main\" href=\"" WEB_DO "back\">%s</a>",
                               tr("Visit Anyway"), tr("Go Back"));
    else
        g_string_append_printf(s, "<a class=\"button main\" href=\"%s\">%s</a>", u, tr("Try Again"));
    g_string_append(s, "</p></main></body></html>");
    g_free(h);
    g_free(host);
    g_free(m);
    g_free(t);
    g_free(u);
    return g_string_free(s, FALSE);
}

/* Zeichen der Seiten: aus WebKits Sammlung, als PNG */

typedef struct { WebKitURISchemeRequest *request; char *second; } IconJob;

static cairo_status_t collect(void *to, const unsigned char *data, unsigned int length)
{
    g_byte_array_append(to, data, length);
    return CAIRO_STATUS_SUCCESS;
}

static void icon_ready(GObject *database, GAsyncResult *result, gpointer data)
{
    IconJob *job = data;
    cairo_surface_t *image = webkit_favicon_database_get_favicon_finish((WebKitFaviconDatabase *)database, result, NULL);

    if (!image && job->second) {
        char *uri = job->second;
        job->second = NULL;
        webkit_favicon_database_get_favicon((WebKitFaviconDatabase *)database, uri, NULL, icon_ready, job);
        g_free(uri);
        return;
    }
    if (image) {
        GByteArray *png = g_byte_array_new();
        GInputStream *stream;
        cairo_surface_write_to_png_stream(image, collect, png);
        cairo_surface_destroy(image);
        gsize length = png->len;
        GBytes *bytes = g_byte_array_free_to_bytes(png);
        stream = g_memory_input_stream_new_from_bytes(bytes);
        webkit_uri_scheme_request_finish(job->request, stream, (gint64)length, "image/png");
        g_object_unref(stream);
        g_bytes_unref(bytes);
    } else {
        GError *none = g_error_new_literal(G_IO_ERROR, G_IO_ERROR_NOT_FOUND, "no icon");
        webkit_uri_scheme_request_finish_error(job->request, none);
        g_error_free(none);
    }
    g_object_unref(job->request);
    g_free(job->second);
    g_free(job);
}

static void send_icon(WebKitURISchemeRequest *request, WebKitWebContext *context, const char *query)
{
    WebKitFaviconDatabase *database = webkit_web_context_get_favicon_database(context);
    char *uri = g_uri_unescape_string(query, NULL), *host = page_host(uri);
    IconJob *job = g_new0(IconJob, 1);

    job->request = g_object_ref(request);
    /* ein Favorit wird oft umgeleitet (example.org nach www.example.org/de); dann gilt das Zeichen der zuletzt besuchten Seite dort */
    for (int i = (int)visits->len - 1; host && i >= 0; i--) {
        Visit *v = visits->pdata[i];
        char *other = page_host(v->uri);
        gboolean same = g_strcmp0(other, host) == 0;
        g_free(other);
        if (same) {
            job->second = g_strdup(v->uri);
            break;
        }
    }
    webkit_favicon_database_get_favicon(database, uri ? uri : "", NULL, icon_ready, job);
    g_free(host);
    g_free(uri);
}

static void on_request(WebKitURISchemeRequest *request, gpointer context)
{
    const char *uri = webkit_uri_scheme_request_get_uri(request), *query = strchr(uri, '?');
    GInputStream *stream;
    GString *s;

    if (g_str_has_prefix(uri, WEB_SCHEME "://icon")) {
        send_icon(request, context, query ? query + 1 : "");
        return;
    }
    s = g_str_has_prefix(uri, WEB_HISTORY) ? history() : g_str_has_prefix(uri, WEB_SETTINGS) ? settings() : start();
    gsize length = s->len;
    stream = g_memory_input_stream_new_from_data(g_string_free(s, FALSE), (gssize)length, g_free);
    webkit_uri_scheme_request_finish(request, stream, (gint64)length, "text/html");
    g_object_unref(stream);
}

void page_register(WebKitWebContext *context)
{
    webkit_web_context_register_uri_scheme(context, WEB_SCHEME, on_request, context, NULL);
    webkit_security_manager_register_uri_scheme_as_local(webkit_web_context_get_security_manager(context), WEB_SCHEME);
}
