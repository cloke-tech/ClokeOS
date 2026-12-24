/*
 * main.c - Web: der Browser von ClokeOS, ein GTK3-Fenster um WebKitGTK.
 *
 * Fork von PureDarwins Web (src/Userspace/Argon/Web/main.c). Geblieben sind der Umgang mit Tabs, das Herunterladen und das Beenden der
 * WebKit-Prozesse; neu sind Fenster, Adressfeld, eigene Seiten (page.c), Favoriten und Verlauf (store.c), Menüleiste und
 * Hell/Dunkel (system.m, look.c).
 *
 * Copyright (c) 2026 The PureDarwin Project
 * Copyright (c) 2026 ClokeOS
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

#include "web.h"
#include <gio/gunixsocketaddress.h>
#include <glib-unix.h>
#include <errno.h>
#include <libproc.h>
#include <signal.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define APP_NAME "Web"

typedef struct Window Window;

typedef struct {
    Window *win;
    WebKitWebView *view;
    GtkWidget *label, *icon;
    GTlsCertificate *refused;       /* Zertifikat der Seite, die nicht geöffnet wurde */
    char *refused_uri;
    int failed;                     /* > 0: zu sehen ist (oder kommt gleich) eine Fehlerseite an der Stelle der Seite */
    char *guessed;                  /* Adresse ohne http(s) eingetippt: klappt https nicht, wird http versucht */
} Tab;

struct Window {
    GtkWidget *window, *notebook;
    GtkWidget *back, *forward;
    GtkWidget *address, *lock, *entry, *star, *star_icon, *reload_icon, *reload;
    GtkWidget *downloads, *downloads_icon, *popover, *list;
    GtkWidget *search, *search_entry, *matches;
    GtkWidget *banner, *banner_text, *banner_yes, *banner_no;
    WebKitPermissionRequest *request;
    WebKitWebContext *context;
    gboolean private_window, editing;
};

typedef struct {
    WebKitDownload *download;
    char *name, *path, *error;
    gboolean done;
    gint64 drawn;
} Download;

static GList *windows;              /* das vorderste zuerst */
static GPtrArray *downloads, *closed;
static WebKitWebContext *shared_context;
static guint publishing;
static gboolean quitting;

static Window *window_new(gboolean private_window, const char *uri);
static Tab *tab_new(Window *w, WebKitWebView *related, const char *uri, gboolean focus);
static void tab_close(Tab *t);
static void downloads_fill(Window *w);

/* was eingetippt wurde: eine Adresse, ein Rechner oder eine Suche */

/* Geräte im eigenen Netz (Router, Drucker, eigene Rechner) haben selten ein Zertifikat */
static gboolean is_local(const char *host)
{
    int b = 0;

    return g_str_has_prefix(host, "localhost") || g_str_has_prefix(host, "127.") || g_str_has_prefix(host, "10.") || g_str_has_prefix(host, "192.168.") ||
           g_str_has_prefix(host, "169.254.") || (sscanf(host, "172.%d.", &b) == 1 && b >= 16 && b <= 31) || strstr(host, ".local");
}

static char *uri_from_input(const char *text)
{
    char *t = g_strstrip(g_strdup(text)), *out = NULL;

    if (!*t)
        out = g_strdup(WEB_START);
    else if (g_uri_peek_scheme(t) && (strstr(t, "://") || g_str_has_prefix(t, "about:") || g_str_has_prefix(t, "data:")))
        out = g_strdup(t);
    else if (t[0] == '/' && g_file_test(t, G_FILE_TEST_EXISTS))
        out = g_filename_to_uri(t, NULL, NULL);
    else if (!strchr(t, ' ') && (strchr(t, '.') || g_str_has_prefix(t, "localhost")))
        out = g_strconcat(is_local(t) ? "http://" : "https://", t, NULL);
    if (!out) {
        char *q = g_uri_escape_string(t, NULL, FALSE);
        out = g_strconcat(store_engine()->url, q, NULL);
        g_free(q);
    }
    g_free(t);
    return out;
}

/* Fenster und Tabs */

static Window *front(void)
{
    return windows ? windows->data : NULL;
}

static Tab *tab_at(Window *w, int n)
{
    GtkWidget *page = n < 0 ? NULL : gtk_notebook_get_nth_page(GTK_NOTEBOOK(w->notebook), n);

    return page ? g_object_get_data(G_OBJECT(page), "web-tab") : NULL;
}

static Tab *current_tab(Window *w)
{
    return w ? tab_at(w, gtk_notebook_get_current_page(GTK_NOTEBOOK(w->notebook))) : NULL;
}

static const char *tab_title(Tab *t)
{
    const char *title = webkit_web_view_get_title(t->view), *uri = webkit_web_view_get_uri(t->view);

    if (title && *title)
        return title;
    return uri && *uri && !page_is_ours(uri) ? uri : tr("Start Page");
}

/* solange nicht getippt wird, steht im Adressfeld wie bei Safari nur der Rechner, mittig */
static void show_address(Window *w, Tab *t)
{
    const char *uri = webkit_web_view_get_uri(t->view);
    gboolean ours = !uri || page_is_ours(uri);
    char *host = ours ? NULL : page_host(uri);

    if (w->editing)
        return;
    gtk_entry_set_text(GTK_ENTRY(w->entry), ours ? "" : host ? host : uri);
    gtk_entry_set_alignment(GTK_ENTRY(w->entry), .5);
    g_free(host);
}

static void update_security(Window *w, Tab *t)
{
    const char *uri = webkit_web_view_get_uri(t->view), *tip = NULL;
    GtkStyleContext *style = gtk_widget_get_style_context(w->lock);
    GTlsCertificate *cert = NULL;
    GTlsCertificateFlags errors = 0;
    Icon icon = ICON_SEARCH;

    gtk_style_context_remove_class(style, "bad");
    /* ohne Zertifikat ist es die Fehlerseite an der Stelle der Seite */
    if (uri && g_str_has_prefix(uri, "https://") && webkit_web_view_get_tls_info(t->view, &cert, &errors)) {
        icon = ICON_LOCK;
        tip = tr("The connection to this site is encrypted");
        if (errors != 0) {
            icon = ICON_WARNING;
            tip = tr("The certificate of this site is not trusted");
        }
    } else if (uri && g_str_has_prefix(uri, "http://")) {
        icon = ICON_WARNING;
        tip = tr("Not secure: the connection is not encrypted");
    }
    if (w->editing)
        icon = ICON_SEARCH;
    if (icon == ICON_WARNING)
        gtk_style_context_add_class(style, "bad");
    icon_set(w->lock, icon);
    gtk_widget_set_tooltip_text(w->lock, tip);
}

static void update_toolbar(Window *w)
{
    Tab *t = current_tab(w);
    const char *uri;
    gboolean loading, ours;
    char *title;

    if (!t)
        return;
    uri = webkit_web_view_get_uri(t->view);
    ours = !uri || page_is_ours(uri);
    loading = webkit_web_view_is_loading(t->view);
    gtk_widget_set_sensitive(w->back, webkit_web_view_can_go_back(t->view));
    gtk_widget_set_sensitive(w->forward, webkit_web_view_can_go_forward(t->view));
    icon_set(w->reload_icon, loading ? ICON_STOP : ICON_RELOAD);
    gtk_widget_set_tooltip_text(w->reload, loading ? tr("Stop Loading") : tr("Reload Page"));
    /* unsichtbar statt weg, sonst würde das Adressfeld seine Breite wechseln */
    gtk_widget_set_opacity(w->reload, ours ? 0 : 1);
    gtk_widget_set_sensitive(w->reload, !ours);
    gtk_widget_set_opacity(w->star, ours ? 0 : 1);
    gtk_widget_set_sensitive(w->star, !ours);
    icon_set(w->star_icon, store_favourite(uri) >= 0 ? ICON_STARRED : ICON_STAR);
    gtk_widget_set_tooltip_text(w->star, store_favourite(uri) >= 0 ? tr("Remove from Favourites") : tr("Add to Favourites"));
    show_address(w, t);
    update_security(w, t);
    title = w->private_window ? g_strdup_printf("%s – %s", tab_title(t), tr("Private")) : g_strdup(tab_title(t));
    gtk_window_set_title(GTK_WINDOW(w->window), title);
    g_free(title);
    gtk_widget_queue_draw(w->address);
}

/* Ladebalken: ein Strich am unteren Rand des Adressfelds */
static gboolean on_draw_address(GtkWidget *widget, cairo_t *c, Window *w)
{
    Tab *t = current_tab(w);
    int width = gtk_widget_get_allocated_width(widget), height = gtk_widget_get_allocated_height(widget);
    double r = height / 2.0;

    if (!t || !webkit_web_view_is_loading(t->view))
        return FALSE;
    cairo_new_sub_path(c);
    cairo_arc(c, width - r, r, r, -G_PI / 2, G_PI / 2);
    cairo_arc(c, r, r, r, G_PI / 2, G_PI * 1.5);
    cairo_close_path(c);
    cairo_clip(c);
    gdk_cairo_set_source_rgba(c, &look_accent);
    cairo_rectangle(c, 0, height - 2.5, width * MAX(webkit_web_view_get_estimated_load_progress(t->view), .06), 2.5);
    cairo_fill(c);
    return FALSE;
}

/* Hinweis unter der Titelzeile, mit einem oder zwei Knöpfen */

static void banner_hide(Window *w)
{
    if (w->request) {
        webkit_permission_request_deny(w->request);
        g_clear_object(&w->request);
    }
    gtk_revealer_set_reveal_child(GTK_REVEALER(w->banner), FALSE);
}

static void banner_show(Window *w, const char *text, const char *yes, const char *no)
{
    gtk_label_set_text(GTK_LABEL(w->banner_text), text);
    gtk_widget_set_visible(w->banner_yes, yes != NULL);
    if (yes)
        gtk_button_set_label(GTK_BUTTON(w->banner_yes), yes);
    gtk_button_set_label(GTK_BUTTON(w->banner_no), no);
    gtk_revealer_set_reveal_child(GTK_REVEALER(w->banner), TRUE);
}

static void on_banner_yes(GtkButton *b, Window *w)
{
    (void)b;
    if (w->request)
        webkit_permission_request_allow(w->request);
    g_clear_object(&w->request);
    banner_hide(w);
}

static void on_banner_no(GtkButton *b, Window *w)
{
    (void)b;
    banner_hide(w);
}

static gboolean on_permission(WebKitWebView *view, WebKitPermissionRequest *request, Tab *t)
{
    static const struct { const char *type, *text; } known[] = {
        { "WebKitGeolocationPermissionRequest", "“%s” would like to use your location." },
        { "WebKitNotificationPermissionRequest", "“%s” would like to send you notifications." },
        { "WebKitUserMediaPermissionRequest", "“%s” would like to use your camera or microphone." },
        { "WebKitClipboardPermissionRequest", "“%s” would like to read the clipboard." },
        { "WebKitWebsiteDataAccessPermissionRequest", "“%s” would like to use cookies on other sites." },
    };
    const char *type = G_OBJECT_TYPE_NAME(request);
    char *host = page_host(webkit_web_view_get_uri(view));

    for (guint i = 0; i < G_N_ELEMENTS(known) && current_tab(t->win) == t; i++) {
        char *text;
        if (strcmp(known[i].type, type))
            continue;
        banner_hide(t->win);
        t->win->request = g_object_ref(request);
        G_GNUC_BEGIN_IGNORE_DEPRECATIONS
        text = g_strdup_printf(tr(known[i].text), host ? host : "?");
        G_GNUC_END_IGNORE_DEPRECATIONS
        banner_show(t->win, text, tr("Allow"), tr("Don’t Allow"));
        g_free(text);
        g_free(host);
        return TRUE;
    }
    g_free(host);
    webkit_permission_request_deny(request);
    return TRUE;
}

/* Signale der Seite */

static void on_title(WebKitWebView *view, GParamSpec *ps, Tab *t)
{
    const char *title = tab_title(t);

    (void)ps;
    gtk_label_set_text(GTK_LABEL(t->label), title);
    gtk_widget_set_tooltip_text(gtk_widget_get_parent(t->label), title);
    if (!t->win->private_window && !t->failed)
        store_title(webkit_web_view_get_uri(view), webkit_web_view_get_title(view));
    if (current_tab(t->win) == t)
        update_toolbar(t->win);
}

static void on_view_changed(WebKitWebView *view, GParamSpec *ps, Tab *t)
{
    (void)view;
    (void)ps;
    if (current_tab(t->win) == t)
        update_toolbar(t->win);
}

static gboolean on_draw_favicon(GtkWidget *widget, cairo_t *c, Tab *t)
{
    cairo_surface_t *image = webkit_web_view_get_favicon(t->view);

    if (!image)
        return FALSE;               /* dann malt look.c die Weltkugel */
    cairo_scale(c, gtk_widget_get_allocated_width(widget) / (double)cairo_image_surface_get_width(image),
                gtk_widget_get_allocated_height(widget) / (double)cairo_image_surface_get_height(image));
    cairo_set_source_surface(c, image, 0, 0);
    cairo_pattern_set_filter(cairo_get_source(c), CAIRO_FILTER_BEST);
    cairo_paint(c);
    return TRUE;
}

static void on_favicon(WebKitWebView *view, GParamSpec *ps, Tab *t)
{
    (void)view;
    (void)ps;
    gtk_widget_queue_draw(t->icon);
}

static void on_load_changed(WebKitWebView *view, WebKitLoadEvent event, Tab *t)
{
    static const GdkRGBA white = { 1, 1, 1, 1 };
    const char *uri = webkit_web_view_get_uri(view);

    if (event == WEBKIT_LOAD_COMMITTED) {
        /* Seiten ohne eigenen Hintergrund rechnen mit Weiß, unsere mit der Fensterfarbe (sonst blitzt es im Dunkeln) */
        webkit_web_view_set_background_color(view, page_is_ours(uri) || t->failed ? &look_page : &white);
        if (!t->win->private_window && !t->failed)
            store_visit(uri, webkit_web_view_get_title(view));
        if (current_tab(t->win) == t && t->win->request)
            banner_hide(t->win);
    }
    /* fertig melden sich nacheinander die misslungene Seite und die Fehlerseite */
    if (event == WEBKIT_LOAD_FINISHED && t->failed)
        t->failed--;
    if (current_tab(t->win) == t) {
        update_toolbar(t->win);
        web_changed();
    }
}

static gboolean on_load_failed(WebKitWebView *view, WebKitLoadEvent event, char *uri, GError *error, Tab *t)
{
    char *html;

    (void)event;
    if (g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED) ||
        g_error_matches(error, WEBKIT_POLICY_ERROR, WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE) ||
        g_error_matches(error, WEBKIT_PLUGIN_ERROR, WEBKIT_PLUGIN_ERROR_WILL_HANDLE_LOAD))
        return FALSE;
    if (t->guessed && g_str_has_prefix(uri, "https://") && !strcmp(t->guessed, uri)) {
        html = g_strconcat("http", uri + 5, NULL);
        g_clear_pointer(&t->guessed, g_free);
        webkit_web_view_load_uri(view, html);
        g_free(html);
        return TRUE;
    }
    html = page_error(uri, tr("Web can’t open this page"), error && error->message ? error->message : "", FALSE);
    t->failed = 2;
    webkit_web_view_load_alternate_html(view, html, uri, NULL);
    g_free(html);
    return TRUE;
}

static gboolean on_load_failed_tls(WebKitWebView *view, char *uri, GTlsCertificate *certificate, GTlsCertificateFlags errors, Tab *t)
{
    const char *why = errors & G_TLS_CERTIFICATE_EXPIRED ? tr("The certificate of this site has expired.")
                      : errors & G_TLS_CERTIFICATE_BAD_IDENTITY ? tr("The certificate belongs to a different site.")
                      : errors & G_TLS_CERTIFICATE_NOT_ACTIVATED ? tr("The certificate is not valid yet. Check that the date of this computer is right.")
                      : tr("Nobody this computer trusts vouches for this site.");
    char *text = g_strconcat(why, " ", tr("Someone could be pretending to be the site to steal passwords or card numbers."), NULL), *html;

    g_set_object(&t->refused, certificate);
    g_free(t->refused_uri);
    t->refused_uri = g_strdup(uri);
    html = page_error(uri, tr("This connection is not private"), text, TRUE);
    t->failed = 2;
    webkit_web_view_load_alternate_html(view, html, uri, NULL);
    g_free(html);
    g_free(text);
    return TRUE;
}

static GtkWidget *on_create(WebKitWebView *view, WebKitNavigationAction *action, Tab *t)
{
    (void)action;
    /* neue Fenster und target=_blank werden Tabs dieses Fensters */
    return GTK_WIDGET(tab_new(t->win, view, NULL, TRUE)->view);
}

static void on_ready_to_show(WebKitWebView *view, Tab *t)
{
    (void)view;
    gtk_widget_show(GTK_WIDGET(t->view));
}

static void on_close(WebKitWebView *view, Tab *t)
{
    (void)view;
    tab_close(t);
}

static void open_firefox(Tab *t)
{
    gboolean there = g_file_test("/Applications/Firefox.app", G_FILE_TEST_EXISTS);
    const char *uri = t ? webkit_web_view_get_uri(t->view) : NULL;
    const char *with[] = { "/usr/bin/open", "-a", "/Applications/Firefox.app", uri && !page_is_ours(uri) ? uri : NULL, NULL };
    const char *store[] = { "/usr/bin/open", "-a", "/System/Applications/App Store.app", NULL };

    system_run(there ? with : store);
}

static void data_cleared(GObject *manager, GAsyncResult *result, gpointer unused)
{
    Window *w = front();

    (void)manager;
    (void)result;
    (void)unused;
    if (w)
        banner_show(w, tr("The data of all sites has been removed."), NULL, tr("OK"));
}

/* Verweise auf eigenen Seiten, die etwas tun: clokeos://do/<was>?<womit> */
static void page_action(Tab *t, const char *what)
{
    const char *query = strchr(what, '?');
    char *name = query ? g_strndup(what, (gsize)(query - what)) : g_strdup(what);
    char *value = query ? g_uri_unescape_string(query + 1, NULL) : NULL;
    gboolean again = TRUE;

    if (!strcmp(name, "unstar"))
        store_remove_favourite(value);
    else if (!strcmp(name, "forget"))
        store_forget(value);
    else if (!strcmp(name, "clear"))
        store_clear_history();
    else if (!strcmp(name, "set") && value && strchr(value, '=')) {
        char **pair = g_strsplit(value, "=", 2);
        store_set(pair[0], pair[1]);
        if (!strcmp(pair[0], "thirdparty") && shared_context)
            webkit_cookie_manager_set_accept_policy(
                webkit_website_data_manager_get_cookie_manager(webkit_web_context_get_website_data_manager(shared_context)),
                *pair[1] == '1' ? WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS : WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
        g_strfreev(pair);
    } else {
        again = FALSE;
        if (!strcmp(name, "firefox"))
            open_firefox(NULL);
        else if (!strcmp(name, "data"))
            webkit_website_data_manager_clear(webkit_web_context_get_website_data_manager(t->win->context), WEBKIT_WEBSITE_DATA_ALL, 0, NULL,
                                              data_cleared, NULL);
    }
    if (again)
        webkit_web_view_reload(t->view);
    g_free(value);
    g_free(name);
}

static gboolean on_decide_policy(WebKitWebView *view, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, Tab *t)
{
    if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        if (!webkit_response_policy_decision_is_mime_type_supported(decision) &&
            webkit_response_policy_decision_is_main_frame_main_resource(decision)) {
            webkit_policy_decision_download(decision);
            return TRUE;
        }
    } else if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
        WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(decision);
        const char *uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action)), *here = webkit_web_view_get_uri(view);
        guint keys = webkit_navigation_action_get_modifiers(action);

        if (g_str_has_prefix(uri, WEB_DO)) {
            const char *what = uri + strlen(WEB_DO);
            webkit_policy_decision_ignore(decision);
            if (page_is_ours(here)) {
                page_action(t, what);
            } else if (t->refused_uri && g_strcmp0(here, t->refused_uri) == 0) {
                /* Fehlerseite zum Zertifikat: sie trägt die Adresse der Seite, an deren Stelle sie steht */
                if (!strcmp(what, "trust") && t->refused) {
                    GUri *u = g_uri_parse(t->refused_uri, G_URI_FLAGS_PARSE_RELAXED, NULL);
                    if (u) {
                        webkit_web_context_allow_tls_certificate_for_host(t->win->context, t->refused, g_uri_get_host(u));
                        webkit_web_view_load_uri(view, t->refused_uri);
                        g_uri_unref(u);
                    }
                } else if (webkit_web_view_can_go_back(view)) {
                    webkit_web_view_go_back(view);
                } else {
                    webkit_web_view_load_uri(view, WEB_START);
                }
            }
            return TRUE;
        }
        /* Befehl-, Strg- oder Mittelklick: neuer Tab dahinter */
        if (webkit_navigation_action_get_mouse_button(action) == 2 ||
            (webkit_navigation_action_get_mouse_button(action) == 1 && (keys & (GDK_CONTROL_MASK | GDK_META_MASK | GDK_SUPER_MASK)))) {
            webkit_policy_decision_ignore(decision);
            tab_new(t->win, NULL, uri, (keys & GDK_SHIFT_MASK) != 0);
            return TRUE;
        }
    }
    return FALSE;
}

/* Herunterladen */

static Window *download_window(WebKitDownload *dl)
{
    WebKitWebView *v = webkit_download_get_web_view(dl);
    GtkWidget *top = v ? gtk_widget_get_toplevel(GTK_WIDGET(v)) : NULL;
    Window *w = top ? g_object_get_data(G_OBJECT(top), "web-window") : NULL;

    return w ? w : front();
}

static void downloads_changed(void)
{
    double sum = 0;
    int running = 0;

    for (guint i = 0; i < downloads->len; i++) {
        Download *d = downloads->pdata[i];
        if (!d->done) {
            sum += webkit_download_get_estimated_progress(d->download);
            running++;
        }
    }
    for (GList *l = windows; l; l = l->next) {
        Window *w = l->data;
        gtk_widget_set_visible(w->downloads, downloads->len > 0);
        icon_set_progress(w->downloads_icon, running ? sum / running : -1);
        if (gtk_widget_get_visible(w->popover))
            downloads_fill(w);
    }
}

static gboolean on_decide_destination(WebKitDownload *dl, char *suggested, Download *d)
{
    const char *folder = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD);
    char *dir = folder ? g_strdup(folder) : g_build_filename(g_get_home_dir(), "Downloads", NULL);
    char *base = g_path_get_basename(suggested && *suggested ? suggested : "download"), *path = g_build_filename(dir, base, NULL), *uri;
    const char *dot = strchr(base[0] == '.' ? base + 1 : base, '.');

    g_mkdir_with_parents(dir, 0755);
    for (int n = 2; g_file_test(path, G_FILE_TEST_EXISTS); n++) {
        char *other = dot ? g_strdup_printf("%.*s %d%s", (int)(dot - base), base, n, dot) : g_strdup_printf("%s %d", base, n);
        g_free(path);
        path = g_build_filename(dir, other, NULL);
        g_free(other);
    }
    uri = g_filename_to_uri(path, NULL, NULL);
    webkit_download_set_destination(dl, uri);
    g_free(d->name);
    g_free(d->path);
    d->name = g_path_get_basename(path);
    d->path = path;
    g_free(uri);
    g_free(base);
    g_free(dir);
    downloads_changed();
    return TRUE;
}

static void on_download_data(WebKitDownload *dl, guint64 length, Download *d)
{
    gint64 now = g_get_monotonic_time();

    (void)dl;
    (void)length;
    if (now - d->drawn < G_USEC_PER_SEC / 5)
        return;
    d->drawn = now;
    downloads_changed();
}

static void on_download_finished(WebKitDownload *dl, Download *d)
{
    d->done = TRUE;
    if (!d->error) {
        Window *w = download_window(dl);
        downloads_changed();
        if (w && gtk_window_is_active(GTK_WINDOW(w->window)))
            gtk_popover_popup(GTK_POPOVER(w->popover));
    }
    downloads_changed();
}

static void on_download_failed(WebKitDownload *dl, GError *error, Download *d)
{
    (void)dl;
    d->done = TRUE;
    g_free(d->error);
    d->error = g_strdup(g_error_matches(error, WEBKIT_DOWNLOAD_ERROR, WEBKIT_DOWNLOAD_ERROR_CANCELLED_BY_USER) ? tr("Cancelled")
                        : error ? error->message : tr("Failed"));
    downloads_changed();
}

static void on_download_started(WebKitWebContext *ctx, WebKitDownload *dl, gpointer data)
{
    Download *d = g_new0(Download, 1);

    (void)ctx;
    (void)data;
    d->download = g_object_ref(dl);
    d->name = g_strdup(tr("Download"));
    g_ptr_array_add(downloads, d);
    g_signal_connect(dl, "decide-destination", G_CALLBACK(on_decide_destination), d);
    g_signal_connect(dl, "received-data", G_CALLBACK(on_download_data), d);
    g_signal_connect(dl, "finished", G_CALLBACK(on_download_finished), d);
    g_signal_connect(dl, "failed", G_CALLBACK(on_download_failed), d);
    downloads_changed();
}

static void on_download_button(GtkButton *b, Download *d)
{
    if (!d->done) {
        webkit_download_cancel(d->download);
    } else if (d->path) {
        char *dir = g_path_get_dirname(d->path);
        const char *show[] = { "/usr/bin/open", dir, NULL };
        system_run(show);
        g_free(dir);
    }
    (void)b;
}

static void downloads_fill(Window *w)
{
    GList *old = gtk_container_get_children(GTK_CONTAINER(w->list));

    g_list_free_full(old, (GDestroyNotify)(void (*)(void))gtk_widget_destroy);
    for (int i = (int)downloads->len - 1; i >= 0 && i >= (int)downloads->len - 6; i--) {
        Download *d = downloads->pdata[i];
        GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10), *text = gtk_box_new(GTK_ORIENTATION_VERTICAL, 3), *name = gtk_label_new(d->name);
        GtkWidget *button = gtk_button_new(), *state;
        WebKitURIResponse *response = webkit_download_get_response(d->download);
        guint64 got = webkit_download_get_received_data_length(d->download), all = response ? webkit_uri_response_get_content_length(response) : 0;
        char *a = g_format_size(got), *b = g_format_size(all), *line = NULL;

        gtk_widget_set_halign(name, GTK_ALIGN_START);
        gtk_label_set_ellipsize(GTK_LABEL(name), PANGO_ELLIPSIZE_MIDDLE);
        gtk_label_set_max_width_chars(GTK_LABEL(name), 32);
        gtk_box_pack_start(GTK_BOX(text), name, FALSE, FALSE, 0);
        if (!d->done) {
            GtkWidget *bar = gtk_progress_bar_new();
            gtk_progress_bar_set_fraction(GTK_PROGRESS_BAR(bar), webkit_download_get_estimated_progress(d->download));
            gtk_box_pack_start(GTK_BOX(text), bar, FALSE, FALSE, 0);
            line = all > got ? g_strdup_printf(tr("%s of %s"), a, b) : g_strdup(a);
        } else {
            line = g_strdup(d->error ? d->error : a);
        }
        state = gtk_label_new(line);
        gtk_widget_set_halign(state, GTK_ALIGN_START);
        gtk_label_set_ellipsize(GTK_LABEL(state), PANGO_ELLIPSIZE_END);
        gtk_label_set_max_width_chars(GTK_LABEL(state), 36);
        gtk_style_context_add_class(gtk_widget_get_style_context(state), "dim");
        gtk_box_pack_start(GTK_BOX(text), state, FALSE, FALSE, 0);
        gtk_container_add(GTK_CONTAINER(button), icon_new(d->done ? ICON_FOLDER : ICON_CLOSE, 14));
        gtk_widget_set_tooltip_text(button, d->done ? tr("Show in Folder") : tr("Cancel"));
        gtk_widget_set_valign(button, GTK_ALIGN_CENTER);
        gtk_widget_set_sensitive(button, !d->done || !d->error);
        gtk_style_context_add_class(gtk_widget_get_style_context(button), "plain");
        g_signal_connect(button, "clicked", G_CALLBACK(on_download_button), d);
        gtk_box_pack_start(GTK_BOX(row), text, TRUE, TRUE, 0);
        gtk_box_pack_end(GTK_BOX(row), button, FALSE, FALSE, 0);
        gtk_style_context_add_class(gtk_widget_get_style_context(row), "download");
        gtk_box_pack_start(GTK_BOX(w->list), row, FALSE, FALSE, 0);
        g_free(line);
        g_free(a);
        g_free(b);
    }
    gtk_widget_show_all(w->list);
}

static void on_downloads_clicked(GtkButton *b, Window *w)
{
    (void)b;
    downloads_fill(w);
    gtk_popover_popup(GTK_POPOVER(w->popover));
}

/* Tabs */

static void tab_destroyed(GtkWidget *widget, Tab *t)
{
    (void)widget;
    g_clear_object(&t->refused);
    g_free(t->refused_uri);
    g_free(t->guessed);
    g_free(t);
}

static void remember_closed(Tab *t)
{
    const char *uri = webkit_web_view_get_uri(t->view);

    if (!t->win->private_window && uri && !page_is_ours(uri))
        g_ptr_array_add(closed, g_strdup(uri));
}

static void tab_close(Tab *t)
{
    Window *w = t->win;
    int n = gtk_notebook_page_num(GTK_NOTEBOOK(w->notebook), GTK_WIDGET(t->view));

    if (n < 0)
        return;
    remember_closed(t);
    if (gtk_notebook_get_n_pages(GTK_NOTEBOOK(w->notebook)) == 1)
        gtk_widget_destroy(w->window);
    else
        gtk_notebook_remove_page(GTK_NOTEBOOK(w->notebook), n);
    web_changed();
}

static void on_tab_close_clicked(GtkButton *b, Tab *t)
{
    (void)b;
    tab_close(t);
}

static gboolean on_tab_click(GtkWidget *box, GdkEventButton *event, Tab *t)
{
    (void)box;
    if (event->button != 2)
        return FALSE;
    tab_close(t);
    return TRUE;
}

static Tab *tab_new(Window *w, WebKitWebView *related, const char *uri, gboolean focus)
{
    Tab *t = g_new0(Tab, 1);
    GtkWidget *box, *close, *events;
    WebKitSettings *settings;
    int n;

    t->win = w;
    t->view = WEBKIT_WEB_VIEW(related ? webkit_web_view_new_with_related_view(related) : webkit_web_view_new_with_context(w->context));
    settings = webkit_web_view_get_settings(t->view);
    webkit_settings_set_enable_developer_extras(settings, TRUE);
    webkit_settings_set_javascript_can_open_windows_automatically(settings, FALSE);
    webkit_settings_set_hardware_acceleration_policy(settings, WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER);
    webkit_web_view_set_background_color(t->view, &look_page);

    g_object_set_data(G_OBJECT(t->view), "web-tab", t);
    g_signal_connect(t->view, "notify::title", G_CALLBACK(on_title), t);
    g_signal_connect(t->view, "notify::uri", G_CALLBACK(on_view_changed), t);
    g_signal_connect(t->view, "notify::estimated-load-progress", G_CALLBACK(on_view_changed), t);
    g_signal_connect(t->view, "notify::is-loading", G_CALLBACK(on_view_changed), t);
    g_signal_connect(t->view, "notify::favicon", G_CALLBACK(on_favicon), t);
    g_signal_connect(t->view, "load-changed", G_CALLBACK(on_load_changed), t);
    g_signal_connect(t->view, "load-failed", G_CALLBACK(on_load_failed), t);
    g_signal_connect(t->view, "load-failed-with-tls-errors", G_CALLBACK(on_load_failed_tls), t);
    g_signal_connect(t->view, "create", G_CALLBACK(on_create), t);
    g_signal_connect(t->view, "ready-to-show", G_CALLBACK(on_ready_to_show), t);
    g_signal_connect(t->view, "close", G_CALLBACK(on_close), t);
    g_signal_connect(t->view, "decide-policy", G_CALLBACK(on_decide_policy), t);
    g_signal_connect(t->view, "permission-request", G_CALLBACK(on_permission), t);
    g_signal_connect(t->view, "destroy", G_CALLBACK(tab_destroyed), t);

    /* Reiter: Schließen links (erst unter dem Zeiger), Zeichen und Titel mittig */
    events = gtk_event_box_new();
    gtk_event_box_set_visible_window(GTK_EVENT_BOX(events), FALSE);
    box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    gtk_container_add(GTK_CONTAINER(events), box);
    close = gtk_button_new();
    gtk_container_add(GTK_CONTAINER(close), icon_new(ICON_CLOSE, 9));
    gtk_widget_set_focus_on_click(close, FALSE);
    gtk_widget_set_valign(close, GTK_ALIGN_CENTER);
    gtk_widget_set_tooltip_text(close, tr("Close Tab"));
    gtk_style_context_add_class(gtk_widget_get_style_context(close), "close");
    g_signal_connect(close, "clicked", G_CALLBACK(on_tab_close_clicked), t);
    GtkWidget *middle = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    t->icon = icon_new(ICON_GLOBE, 14);
    g_signal_connect(t->icon, "draw", G_CALLBACK(on_draw_favicon), t);
    t->label = gtk_label_new(tr("Start Page"));
    gtk_label_set_ellipsize(GTK_LABEL(t->label), PANGO_ELLIPSIZE_END);
    gtk_box_pack_start(GTK_BOX(middle), t->icon, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(middle), t->label, FALSE, TRUE, 0);
    gtk_widget_set_halign(middle, GTK_ALIGN_CENTER);
    gtk_box_pack_start(GTK_BOX(box), close, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(box), middle, TRUE, TRUE, 0);
    gtk_widget_add_events(events, GDK_BUTTON_PRESS_MASK);
    g_signal_connect(events, "button-press-event", G_CALLBACK(on_tab_click), t);
    gtk_widget_show_all(events);

    gtk_widget_show(GTK_WIDGET(t->view));
    n = gtk_notebook_insert_page(GTK_NOTEBOOK(w->notebook), GTK_WIDGET(t->view), events,
                                 gtk_notebook_get_current_page(GTK_NOTEBOOK(w->notebook)) + 1);
    gtk_notebook_set_tab_reorderable(GTK_NOTEBOOK(w->notebook), GTK_WIDGET(t->view), TRUE);
    gtk_container_child_set(GTK_CONTAINER(w->notebook), GTK_WIDGET(t->view), "tab-expand", TRUE, "tab-fill", TRUE, NULL);
    if (focus)
        gtk_notebook_set_current_page(GTK_NOTEBOOK(w->notebook), n);
    if (uri)
        webkit_web_view_load_uri(t->view, uri);
    return t;
}

static void focus_address(Window *w)
{
    gtk_widget_grab_focus(w->entry);
}

static void new_tab(Window *w)
{
    tab_new(w, NULL, WEB_START, TRUE);
    focus_address(w);
}

/* Adressfeld */

static gboolean select_all(gpointer entry)
{
    if (gtk_widget_has_focus(entry))
        gtk_editable_select_region(GTK_EDITABLE(entry), 0, -1);
    g_object_unref(entry);
    return G_SOURCE_REMOVE;
}

static gboolean on_entry_focus(GtkWidget *entry, GdkEventFocus *event, Window *w)
{
    Tab *t = current_tab(w);
    const char *uri = t ? webkit_web_view_get_uri(t->view) : NULL;
    GtkStyleContext *style = gtk_widget_get_style_context(w->address);

    if (event->in) {
        if (w->editing)
            return FALSE;
        w->editing = TRUE;
        gtk_style_context_add_class(style, "editing");
        gtk_entry_set_alignment(GTK_ENTRY(entry), 0);
        gtk_entry_set_text(GTK_ENTRY(entry), uri && !page_is_ours(uri) ? uri : "");
        g_idle_add(select_all, g_object_ref(entry));       /* der Klick setzt sonst danach die Schreibmarke */
    } else {
        /* nur wenn der Fokus im Fenster weiterwandert; wechselt bloß das Fenster, bleibt das Getippte stehen */
        if (gtk_window_get_focus(GTK_WINDOW(w->window)) == entry)
            return FALSE;
        w->editing = FALSE;
        gtk_style_context_remove_class(style, "editing");
        gtk_editable_select_region(GTK_EDITABLE(entry), 0, 0);
    }
    if (t)
        update_toolbar(w);
    return FALSE;
}

static void on_entry_activate(GtkEntry *entry, Window *w)
{
    char *uri = uri_from_input(gtk_entry_get_text(entry));
    Tab *t = current_tab(w);

    if (!t)
        t = tab_new(w, NULL, NULL, TRUE);
    g_free(t->guessed);
    t->guessed = strstr(gtk_entry_get_text(entry), "://") ? NULL : g_strdup(uri);
    gtk_widget_grab_focus(GTK_WIDGET(t->view));
    webkit_web_view_load_uri(t->view, uri);
    g_free(uri);
}

/* Vorschläge aus Favoriten und Verlauf: erst Rechnernamen, die so anfangen, dann alles, worin das Getippte vorkommt */

enum { COL_TEXT, COL_URI };

static void suggest(GtkListStore *list, const char *uri, const char *title, GHashTable *seen, guint *count)
{
    char *host, *text, *u;

    if (*count >= 8 || !g_hash_table_add(seen, g_strdup(uri)))
        return;
    host = page_host(uri);
    u = g_markup_escape_text(host ? host : uri, -1);
    text = title && *title ? g_markup_printf_escaped("%s", title) : g_strdup(u);
    char *line = g_strdup_printf("%s  <span alpha=\"55%%\">%s</span>", text, u);
    gtk_list_store_insert_with_values(list, NULL, -1, COL_TEXT, line, COL_URI, uri, -1);
    (*count)++;
    g_free(line);
    g_free(text);
    g_free(u);
    g_free(host);
}

static gboolean contains(const char *text, const char *key)
{
    char *low = g_utf8_casefold(text ? text : "", -1);
    gboolean hit = strstr(low, key) != NULL;

    g_free(low);
    return hit;
}

static void on_entry_changed(GtkEntry *entry, Window *w)
{
    GtkEntryCompletion *completion = gtk_entry_get_completion(entry);
    GtkListStore *list = GTK_LIST_STORE(gtk_entry_completion_get_model(completion));
    char *key;
    GHashTable *seen;
    guint count = 0;

    if (!w->editing)
        return;
    key = g_utf8_casefold(gtk_entry_get_text(entry), -1);
    g_strstrip(key);
    gtk_list_store_clear(list);
    if (*key && !g_str_has_prefix(key, "http")) {
        seen = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
        for (int pass = 0; pass < 2; pass++) {
            for (guint i = 0; i < favourites->len; i++) {
                Favourite *f = favourites->pdata[i];
                char *host = page_host(f->uri);
                if (pass == 0 ? host && g_str_has_prefix(host, key) : contains(f->title, key) || contains(f->uri, key))
                    suggest(list, f->uri, f->title, seen, &count);
                g_free(host);
            }
            for (int i = (int)visits->len - 1; i >= 0 && count < 8; i--) {
                Visit *v = visits->pdata[i];
                char *host = page_host(v->uri);
                if (pass == 0 ? host && g_str_has_prefix(host, key) : contains(v->title, key) || contains(v->uri, key))
                    suggest(list, v->uri, v->title, seen, &count);
                g_free(host);
            }
        }
        g_hash_table_destroy(seen);
    }
    g_free(key);
}

static gboolean match_all(GtkEntryCompletion *c, const char *key, GtkTreeIter *iter, gpointer data)
{
    (void)c;
    (void)key;
    (void)iter;
    (void)data;
    return TRUE;
}

static gboolean on_match(GtkEntryCompletion *c, GtkTreeModel *model, GtkTreeIter *iter, Window *w)
{
    char *uri = NULL;

    (void)c;
    gtk_tree_model_get(model, iter, COL_URI, &uri, -1);
    if (uri && current_tab(w)) {
        gtk_widget_grab_focus(GTK_WIDGET(current_tab(w)->view));
        webkit_web_view_load_uri(current_tab(w)->view, uri);
    }
    g_free(uri);
    return TRUE;
}

/* Suchen auf der Seite */

static WebKitFindController *finder(Window *w)
{
    Tab *t = current_tab(w);

    return t ? webkit_web_view_get_find_controller(t->view) : NULL;
}

static void find_close(Window *w)
{
    Tab *t = current_tab(w);

    if (finder(w))
        webkit_find_controller_search_finish(finder(w));
    gtk_revealer_set_reveal_child(GTK_REVEALER(w->search), FALSE);
    if (t)
        gtk_widget_grab_focus(GTK_WIDGET(t->view));
}

static void find_open(Window *w)
{
    gtk_revealer_set_reveal_child(GTK_REVEALER(w->search), TRUE);
    gtk_widget_grab_focus(w->search_entry);
}

static void on_matches(WebKitFindController *f, guint count, Window *w)
{
    char *text = count == 0 ? g_strdup(tr("Not found")) : count == 1 ? g_strdup(tr("1 match")) : g_strdup_printf(tr("%u matches"), count);

    (void)f;
    gtk_label_set_text(GTK_LABEL(w->matches), text);
    g_free(text);
}

static void on_find_changed(GtkSearchEntry *e, Window *w)
{
    const guint32 options = WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE | WEBKIT_FIND_OPTIONS_WRAP_AROUND;
    const char *text = gtk_entry_get_text(GTK_ENTRY(e));
    WebKitFindController *f = finder(w);

    if (!f)
        return;
    if (!*text) {
        webkit_find_controller_search_finish(f);
        gtk_label_set_text(GTK_LABEL(w->matches), "");
        return;
    }
    g_signal_handlers_disconnect_by_func(f, on_matches, w);
    g_signal_connect(f, "counted-matches", G_CALLBACK(on_matches), w);
    webkit_find_controller_search(f, text, options, G_MAXUINT);
    webkit_find_controller_count_matches(f, text, options, 1000);
}

static void on_find_next(GtkWidget *e, Window *w)
{
    (void)e;
    if (finder(w))
        webkit_find_controller_search_next(finder(w));
}

static void on_find_previous(GtkWidget *e, Window *w)
{
    (void)e;
    if (finder(w))
        webkit_find_controller_search_previous(finder(w));
}

static void on_find_close(GtkWidget *e, Window *w)
{
    (void)e;
    find_close(w);
}

/* Befehle */

static void zoom(Tab *t, int direction)
{
    double z = webkit_web_view_get_zoom_level(t->view);

    z = direction == 0 ? 1 : direction > 0 ? z * 1.1 : z / 1.1;
    webkit_web_view_set_zoom_level(t->view, CLAMP(z, .3, 5));
}

/* Bearbeiten gilt dem Textfeld des Fensters, sonst der Seite */
static void edit(Window *w, Tab *t, const char *signal, const char *command)
{
    GtkWidget *focus = gtk_window_get_focus(GTK_WINDOW(w->window));

    if (GTK_IS_ENTRY(focus)) {
        if (!strcmp(command, "SelectAll"))
            gtk_editable_select_region(GTK_EDITABLE(focus), 0, -1);
        else if (signal)
            g_signal_emit_by_name(focus, signal);
    } else if (t) {
        webkit_web_view_execute_editing_command(t->view, command);
    }
}

static void about(Window *w)
{
    char *text = g_strdup_printf(tr("The browser of ClokeOS, built on WebKitGTK %u.%u.%u.\nBased on Web from the PureDarwin Project."),
                                 webkit_get_major_version(), webkit_get_minor_version(), webkit_get_micro_version());

    if (w)
        banner_show(w, text, NULL, tr("OK"));
    g_free(text);
}

void web_open(const char *uri, gboolean new)
{
    Window *w = front();
    Tab *t = current_tab(w);
    const char *here = t ? webkit_web_view_get_uri(t->view) : NULL;

    if (!w) {
        window_new(FALSE, uri);
        return;
    }
    if (!t || (new && here && !page_is_ours(here)))
        tab_new(w, NULL, uri, TRUE);
    else
        webkit_web_view_load_uri(t->view, uri);
}

void web_action(int action)
{
    Window *w = front();
    Tab *t = current_tab(w);

    switch (action) {
    case ACT_QUIT: quitting = TRUE; gtk_main_quit(); return;
    case ACT_NEW_WINDOW: window_new(FALSE, WEB_START); return;
    case ACT_NEW_PRIVATE: window_new(TRUE, WEB_START); return;
    default: break;
    }
    if (!w || !t)
        return;
    if (action >= ACT_OPEN_VISIT) {
        guint i = (guint)(action - ACT_OPEN_VISIT);
        if (i < visits->len)
            web_open(((Visit *)visits->pdata[visits->len - 1 - i])->uri, FALSE);
        return;
    }
    if (action >= ACT_OPEN_FAVOURITE) {
        guint i = (guint)(action - ACT_OPEN_FAVOURITE);
        if (i < favourites->len)
            web_open(((Favourite *)favourites->pdata[i])->uri, FALSE);
        return;
    }
    switch (action) {
    case ACT_ABOUT: about(w); break;
    case ACT_SETTINGS: web_open(WEB_SETTINGS, TRUE); break;
    case ACT_NEW_TAB: new_tab(w); break;
    case ACT_OPEN_LOCATION: focus_address(w); gtk_editable_select_region(GTK_EDITABLE(w->entry), 0, -1); break;
    case ACT_CLOSE_WINDOW: gtk_window_close(GTK_WINDOW(w->window)); break;
    case ACT_CLOSE_TAB: tab_close(t); break;
    case ACT_FIREFOX: open_firefox(t); break;
    case ACT_UNDO: edit(w, t, NULL, "Undo"); break;
    case ACT_REDO: edit(w, t, NULL, "Redo"); break;
    case ACT_CUT: edit(w, t, "cut-clipboard", "Cut"); break;
    case ACT_COPY: edit(w, t, "copy-clipboard", "Copy"); break;
    case ACT_PASTE: edit(w, t, "paste-clipboard", "Paste"); break;
    case ACT_SELECT_ALL: edit(w, t, NULL, "SelectAll"); break;
    case ACT_FIND: find_open(w); break;
    case ACT_FIND_NEXT: on_find_next(NULL, w); break;
    case ACT_FIND_PREVIOUS: on_find_previous(NULL, w); break;
    case ACT_RELOAD: webkit_web_view_reload(t->view); break;
    case ACT_RELOAD_FULL: webkit_web_view_reload_bypass_cache(t->view); break;
    case ACT_STOP: webkit_web_view_stop_loading(t->view); break;
    case ACT_ZOOM_RESET: zoom(t, 0); break;
    case ACT_ZOOM_IN: zoom(t, 1); break;
    case ACT_ZOOM_OUT: zoom(t, -1); break;
    case ACT_INSPECTOR: webkit_web_inspector_show(webkit_web_view_get_inspector(t->view)); break;
    case ACT_HOME: webkit_web_view_load_uri(t->view, WEB_START); break;
    case ACT_BACK: webkit_web_view_go_back(t->view); break;
    case ACT_FORWARD: webkit_web_view_go_forward(t->view); break;
    case ACT_HISTORY: web_open(WEB_HISTORY, TRUE); break;
    case ACT_REOPEN_TAB:
        if (closed->len) {
            char *uri = g_ptr_array_steal_index(closed, closed->len - 1);
            web_open(uri, TRUE);
            g_free(uri);
        }
        break;
    case ACT_FAVOURITE: {
        const char *uri = webkit_web_view_get_uri(t->view);
        if (page_is_ours(uri))
            break;
        if (store_favourite(uri) >= 0)
            store_remove_favourite(uri);
        else
            store_add_favourite(uri, webkit_web_view_get_title(t->view));
        update_toolbar(w);
        break;
    }
    case ACT_MINIMIZE: gtk_window_iconify(GTK_WINDOW(w->window)); break;
    case ACT_ZOOM:
        if (gtk_window_is_maximized(GTK_WINDOW(w->window)))
            gtk_window_unmaximize(GTK_WINDOW(w->window));
        else
            gtk_window_maximize(GTK_WINDOW(w->window));
        break;
    case ACT_PREVIOUS_TAB: case ACT_NEXT_TAB: {
        GtkNotebook *nb = GTK_NOTEBOOK(w->notebook);
        int n = gtk_notebook_get_n_pages(nb), c = gtk_notebook_get_current_page(nb);
        gtk_notebook_set_current_page(nb, (c + (action == ACT_NEXT_TAB ? 1 : n - 1)) % n);
        break;
    }
    case ACT_DOWNLOADS: on_downloads_clicked(NULL, w); break;
    default: break;
    }
}

/* Menüs in der Leiste oben; Aufbau der Zeilen siehe web.h */

static void item(GString *s, int depth, int action, const char *flags, const char *text, const char *key)
{
    char *clean = g_strdelimit(g_strdup(text), "\t\r\n", ' ');

    if (g_utf8_strlen(clean, -1) > 60) {
        char *cut = g_utf8_offset_to_pointer(clean, 58);
        *cut = 0;
        char *longer = g_strconcat(clean, "…", NULL);
        g_free(clean);
        clean = longer;
    }
    g_string_append_printf(s, "%d\t%s\t%d\t%s\t%s\t%s\n", depth, action ? "i" : "m", action, flags, clean, key);
    g_free(clean);
}

static void rule(GString *s)
{
    g_string_append(s, "1\ts\t0\t\t\t\n");
}

static gboolean publish(gpointer unused)
{
    GString *s = g_string_new(NULL);
    Window *w = front();
    Tab *t = current_tab(w);
    const char *uri = t ? webkit_web_view_get_uri(t->view) : NULL, *off = t ? "" : "d";

    (void)unused;
    publishing = 0;
    item(s, 0, 0, "", APP_NAME, "");
    item(s, 1, ACT_ABOUT, off, tr("About Web"), "");
    rule(s);
    item(s, 1, ACT_SETTINGS, off, tr("Settings…"), "cmd+,");
    rule(s);
    item(s, 1, ACT_QUIT, "", tr("Quit Web"), "cmd+q");

    item(s, 0, 0, "", tr("File"), "");
    item(s, 1, ACT_NEW_WINDOW, "", tr("New Window"), "cmd+n");
    item(s, 1, ACT_NEW_PRIVATE, "", tr("New Private Window"), "shift+cmd+n");
    item(s, 1, ACT_NEW_TAB, off, tr("New Tab"), "cmd+t");
    item(s, 1, ACT_OPEN_LOCATION, off, tr("Open Location…"), "cmd+l");
    rule(s);
    item(s, 1, ACT_CLOSE_WINDOW, off, tr("Close Window"), "shift+cmd+w");
    item(s, 1, ACT_CLOSE_TAB, off, tr("Close Tab"), "cmd+w");
    rule(s);
    item(s, 1, ACT_FIREFOX, off, g_file_test("/Applications/Firefox.app", G_FILE_TEST_EXISTS) ? tr("Open Page in Firefox") : tr("Get Firefox…"), "");

    item(s, 0, 0, "", tr("Edit"), "");
    item(s, 1, ACT_UNDO, off, tr("Undo"), "cmd+z");
    item(s, 1, ACT_REDO, off, tr("Redo"), "shift+cmd+z");
    rule(s);
    item(s, 1, ACT_CUT, off, tr("Cut"), "cmd+x");
    item(s, 1, ACT_COPY, off, tr("Copy"), "cmd+c");
    item(s, 1, ACT_PASTE, off, tr("Paste"), "cmd+v");
    item(s, 1, ACT_SELECT_ALL, off, tr("Select All"), "cmd+a");
    rule(s);
    item(s, 1, ACT_FIND, off, tr("Find…"), "cmd+f");
    item(s, 1, ACT_FIND_NEXT, off, tr("Find Next"), "cmd+g");
    item(s, 1, ACT_FIND_PREVIOUS, off, tr("Find Previous"), "shift+cmd+g");

    item(s, 0, 0, "", tr("View"), "");
    item(s, 1, ACT_RELOAD, off, tr("Reload Page"), "cmd+r");
    item(s, 1, ACT_RELOAD_FULL, off, tr("Reload Without Cache"), "shift+cmd+r");
    item(s, 1, ACT_STOP, t && webkit_web_view_is_loading(t->view) ? "" : "d", tr("Stop Loading"), "cmd+.");
    rule(s);
    item(s, 1, ACT_ZOOM_RESET, off, tr("Actual Size"), "cmd+0");
    item(s, 1, ACT_ZOOM_IN, off, tr("Zoom In"), "cmd+plus");
    item(s, 1, ACT_ZOOM_OUT, off, tr("Zoom Out"), "cmd+-");
    rule(s);
    item(s, 1, ACT_INSPECTOR, off, tr("Web Inspector"), "alt+cmd+i");

    item(s, 0, 0, "", tr("History"), "");
    item(s, 1, ACT_HISTORY, off, tr("Show All History"), "cmd+y");
    rule(s);
    item(s, 1, ACT_BACK, t && webkit_web_view_can_go_back(t->view) ? "" : "d", tr("Back"), "cmd+[");
    item(s, 1, ACT_FORWARD, t && webkit_web_view_can_go_forward(t->view) ? "" : "d", tr("Forward"), "cmd+]");
    item(s, 1, ACT_HOME, off, tr("Start Page"), "shift+cmd+h");
    item(s, 1, ACT_REOPEN_TAB, closed->len ? "" : "d", tr("Reopen Last Closed Tab"), "shift+cmd+t");
    for (guint i = 0; i < 12 && i < visits->len; i++) {
        Visit *v = visits->pdata[visits->len - 1 - i];
        if (i == 0)
            rule(s);
        item(s, 1, ACT_OPEN_VISIT + (int)i, off, *v->title ? v->title : v->uri, "");
    }

    item(s, 0, 0, "", tr("Favourites"), "");
    item(s, 1, ACT_FAVOURITE, t && !page_is_ours(uri) ? "" : "d", store_favourite(uri) >= 0 ? tr("Remove from Favourites") : tr("Add to Favourites"), "cmd+d");
    for (guint i = 0; i < 40 && i < favourites->len; i++) {
        if (i == 0)
            rule(s);
        item(s, 1, ACT_OPEN_FAVOURITE + (int)i, off, ((Favourite *)favourites->pdata[i])->title, "");
    }

    item(s, 0, 0, "", tr("Window"), "");
    item(s, 1, ACT_MINIMIZE, off, tr("Minimize"), "cmd+m");
    item(s, 1, ACT_ZOOM, off, tr("Zoom"), "");
    rule(s);
    item(s, 1, ACT_PREVIOUS_TAB, off, tr("Show Previous Tab"), "ctrl+shift+tab");
    item(s, 1, ACT_NEXT_TAB, off, tr("Show Next Tab"), "ctrl+tab");
    rule(s);
    item(s, 1, ACT_DOWNLOADS, downloads->len && t ? "" : "d", tr("Downloads"), "alt+cmd+l");
    system_publish(s->str);
    g_string_free(s, TRUE);
    return G_SOURCE_REMOVE;
}

void web_changed(void)
{
    if (!publishing && !quitting)
        publishing = g_timeout_add(250, publish, NULL);
}

void web_look_changed(void)
{
    look_update();
    for (GList *l = windows; l; l = l->next) {
        Window *w = l->data;
        for (int i = 0; i < gtk_notebook_get_n_pages(GTK_NOTEBOOK(w->notebook)); i++) {
            Tab *t = tab_at(w, i);
            if (page_is_ours(webkit_web_view_get_uri(t->view))) {
                webkit_web_view_set_background_color(t->view, &look_page);
                webkit_web_view_reload(t->view);
            }
        }
        gtk_widget_queue_draw(w->window);
    }
}

/* Fenster */

static void on_reload_clicked(GtkButton *b, Window *w)
{
    Tab *t = current_tab(w);

    (void)b;
    if (t)
        web_action(webkit_web_view_is_loading(t->view) ? ACT_STOP : ACT_RELOAD);
}

static void on_action_clicked(GtkButton *b, gpointer action)
{
    (void)b;
    web_action(GPOINTER_TO_INT(action));
}

/* läuft einmal: als GSourceFunc gerufen gäbe update_toolbar einen zufälligen Wert zurück und bliebe womöglich für immer am Laufen */
static gboolean update_toolbar_once(gpointer data)
{
    if (g_list_find(windows, data))
        update_toolbar(data);
    return G_SOURCE_REMOVE;
}

static void on_switch_page(GtkNotebook *nb, GtkWidget *page, guint n, Window *w)
{
    (void)nb;
    (void)page;
    (void)n;
    /* in diesem Signal gilt noch die alte Seite als die aktuelle */
    g_idle_add_full(G_PRIORITY_HIGH_IDLE, update_toolbar_once, w, NULL);
    web_changed();
}

static void on_page_count(GtkNotebook *nb, GtkWidget *child, guint n, Window *w)
{
    (void)child;
    (void)n;
    (void)w;
    gtk_notebook_set_show_tabs(nb, gtk_notebook_get_n_pages(nb) > 1);
}

static gboolean on_key(GtkWidget *widget, GdkEventKey *event, Window *w)
{
    static const struct { guint key; gboolean shift, alt; int action; } keys[] = {
        { GDK_KEY_t, 0, 0, ACT_NEW_TAB }, { GDK_KEY_t, 1, 0, ACT_REOPEN_TAB }, { GDK_KEY_n, 0, 0, ACT_NEW_WINDOW }, { GDK_KEY_n, 1, 0, ACT_NEW_PRIVATE },
        { GDK_KEY_w, 0, 0, ACT_CLOSE_TAB }, { GDK_KEY_w, 1, 0, ACT_CLOSE_WINDOW }, { GDK_KEY_l, 0, 0, ACT_OPEN_LOCATION }, { GDK_KEY_l, 0, 1, ACT_DOWNLOADS },
        { GDK_KEY_r, 0, 0, ACT_RELOAD }, { GDK_KEY_r, 1, 0, ACT_RELOAD_FULL }, { GDK_KEY_period, 0, 0, ACT_STOP }, { GDK_KEY_f, 0, 0, ACT_FIND },
        { GDK_KEY_g, 0, 0, ACT_FIND_NEXT }, { GDK_KEY_g, 1, 0, ACT_FIND_PREVIOUS }, { GDK_KEY_d, 0, 0, ACT_FAVOURITE }, { GDK_KEY_y, 0, 0, ACT_HISTORY },
        { GDK_KEY_h, 1, 0, ACT_HOME }, { GDK_KEY_i, 0, 1, ACT_INSPECTOR }, { GDK_KEY_m, 0, 0, ACT_MINIMIZE }, { GDK_KEY_q, 0, 0, ACT_QUIT },
        { GDK_KEY_comma, 0, 0, ACT_SETTINGS }, { GDK_KEY_bracketleft, 0, 0, ACT_BACK }, { GDK_KEY_bracketright, 0, 0, ACT_FORWARD },
        { GDK_KEY_0, 0, 0, ACT_ZOOM_RESET }, { GDK_KEY_KP_0, 0, 0, ACT_ZOOM_RESET }, { GDK_KEY_KP_Add, 0, 0, ACT_ZOOM_IN }, { GDK_KEY_minus, 0, 0, ACT_ZOOM_OUT },
        { GDK_KEY_KP_Subtract, 0, 0, ACT_ZOOM_OUT },
    };
    /* ⌘ kommt als Super an, bei Strg erledigen GTK und die Seite Kopieren und Einsetzen selbst */
    static const struct { guint key; gboolean shift; int action; } edits[] = {
        { GDK_KEY_c, 0, ACT_COPY }, { GDK_KEY_v, 0, ACT_PASTE }, { GDK_KEY_x, 0, ACT_CUT }, { GDK_KEY_a, 0, ACT_SELECT_ALL }, { GDK_KEY_z, 0, ACT_UNDO },
        { GDK_KEY_z, 1, ACT_REDO },
    };
    GdkModifierType mods = event->state & gtk_accelerator_get_default_mod_mask();
    gboolean super = (mods & (GDK_META_MASK | GDK_SUPER_MASK | GDK_MOD4_MASK)) != 0, cmd = super || (mods & GDK_CONTROL_MASK), shift = (mods & GDK_SHIFT_MASK) != 0,
             alt = (mods & GDK_MOD1_MASK) != 0;
    guint key = gdk_keyval_to_lower(event->keyval);

    (void)widget;
    if (key == GDK_KEY_Escape) {
        Tab *t = current_tab(w);
        if (gtk_revealer_get_reveal_child(GTK_REVEALER(w->search))) {
            find_close(w);
            return TRUE;
        }
        if (w->editing && t) {
            gtk_widget_grab_focus(GTK_WIDGET(t->view));
            return TRUE;
        }
        return FALSE;
    }
    if (!cmd && alt && !shift && (key == GDK_KEY_Left || key == GDK_KEY_Right) && !w->editing) {
        web_action(key == GDK_KEY_Left ? ACT_BACK : ACT_FORWARD);
        return TRUE;
    }
    if (key == GDK_KEY_F5) {
        web_action(ACT_RELOAD);
        return TRUE;
    }
    if (!cmd)
        return FALSE;
    if (key == GDK_KEY_Tab || key == GDK_KEY_ISO_Left_Tab) {
        web_action(shift || key == GDK_KEY_ISO_Left_Tab ? ACT_PREVIOUS_TAB : ACT_NEXT_TAB);
        return TRUE;
    }
    if (key == GDK_KEY_plus || key == GDK_KEY_equal) {
        web_action(ACT_ZOOM_IN);
        return TRUE;
    }
    for (guint i = 0; i < G_N_ELEMENTS(keys); i++) {
        if (keys[i].key == key && keys[i].shift == shift && keys[i].alt == alt) {
            web_action(keys[i].action);
            return TRUE;
        }
    }
    for (guint i = 0; super && !alt && i < G_N_ELEMENTS(edits); i++) {
        if (edits[i].key == key && edits[i].shift == shift) {
            web_action(edits[i].action);
            return TRUE;
        }
    }
    if (key >= GDK_KEY_1 && key <= GDK_KEY_9 && !shift && !alt) {
        GtkNotebook *nb = GTK_NOTEBOOK(w->notebook);
        int n = gtk_notebook_get_n_pages(nb), i = key == GDK_KEY_9 ? n - 1 : (int)(key - GDK_KEY_1);
        if (i < n)
            gtk_notebook_set_current_page(nb, i);
        return TRUE;
    }
    return FALSE;
}

static void on_active(GtkWidget *window, GParamSpec *ps, Window *w)
{
    (void)ps;
    if (!gtk_window_is_active(GTK_WINDOW(window))) {
        gtk_popover_popdown(GTK_POPOVER(w->popover));
        return;
    }
    windows = g_list_remove(windows, w);
    windows = g_list_prepend(windows, w);
    system_activate();
    web_changed();
}

/* beim Start wieder öffnen, was offen war (Einstellung "restore"): je Zeile eine Seite, leere Zeile zwischen Fenstern */
static void save_session(void)
{
    char *dir = store_dir(NULL), *path = g_build_filename(dir, "Session", NULL), *wanted = store_get("restore", "0");
    GString *s = g_string_new(NULL);

    for (GList *l = g_list_last(windows); l; l = l->prev) {
        Window *w = l->data;
        if (w->private_window)
            continue;
        for (int i = 0; i < gtk_notebook_get_n_pages(GTK_NOTEBOOK(w->notebook)); i++) {
            const char *uri = webkit_web_view_get_uri(tab_at(w, i)->view);
            if (uri && !page_is_ours(uri))
                g_string_append_printf(s, "%s\n", uri);
        }
        g_string_append_c(s, '\n');
    }
    if (*wanted == '1')
        g_file_set_contents_full(path, s->str, (gssize)s->len, G_FILE_SET_CONTENTS_CONSISTENT, 0600, NULL);
    else
        unlink(path);
    g_string_free(s, TRUE);
    g_free(wanted);
    g_free(path);
    g_free(dir);
}

static gboolean restore_session(void)
{
    char *dir = store_dir(NULL), *path = g_build_filename(dir, "Session", NULL), *wanted = store_get("restore", "0"), *text = NULL;
    gboolean any = FALSE;

    if (*wanted == '1' && g_file_get_contents(path, &text, NULL, NULL)) {
        char **lines = g_strsplit(text, "\n", -1);
        Window *w = NULL;
        for (char **l = lines; *l; l++) {
            if (!**l) {
                w = NULL;
                continue;
            }
            if (w)
                tab_new(w, NULL, *l, FALSE);
            else
                w = window_new(FALSE, *l);
            any = TRUE;
        }
        g_strfreev(lines);
        g_free(text);
    }
    g_free(wanted);
    g_free(path);
    g_free(dir);
    return any;
}

static gboolean on_delete(GtkWidget *widget, GdkEvent *event, Window *w)
{
    (void)widget;
    (void)event;
    if (g_list_length(windows) == 1)
        save_session();
    for (int i = 0; i < gtk_notebook_get_n_pages(GTK_NOTEBOOK(w->notebook)); i++)
        remember_closed(tab_at(w, i));
    return FALSE;
}

static void on_window_destroy(GtkWidget *widget, Window *w)
{
    (void)widget;
    windows = g_list_remove(windows, w);
    if (w->private_window)
        g_object_unref(w->context);
    g_clear_object(&w->request);
    g_free(w);
    if (!windows)
        gtk_main_quit();
    else
        web_changed();
}

static GtkWidget *tool(Icon icon, const char *tip, GCallback clicked, gpointer data)
{
    GtkWidget *b = gtk_button_new();

    gtk_container_add(GTK_CONTAINER(b), icon_new(icon, 16));
    gtk_widget_set_tooltip_text(b, tip);
    gtk_widget_set_focus_on_click(b, FALSE);
    gtk_widget_set_valign(b, GTK_ALIGN_CENTER);
    if (clicked)
        g_signal_connect(b, "clicked", clicked, data);
    return b;
}

static void style(GtkWidget *widget, const char *name)
{
    gtk_style_context_add_class(gtk_widget_get_style_context(widget), name);
}

/* das Menü hinter den drei Punkten: das Nötigste, alles Weitere steht in der Leiste oben */

static void on_menu_item(GtkMenuItem *i, gpointer action)
{
    (void)i;
    web_action(GPOINTER_TO_INT(action));
}

static void menu_add(GtkWidget *menu, const char *text, int action)
{
    GtkWidget *i = action ? gtk_menu_item_new_with_label(text) : gtk_separator_menu_item_new();

    if (action)
        g_signal_connect(i, "activate", G_CALLBACK(on_menu_item), GINT_TO_POINTER(action));
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), i);
}

static GtkWidget *build_menu(void)
{
    GtkWidget *menu = gtk_menu_new();

    menu_add(menu, tr("New Window"), ACT_NEW_WINDOW);
    menu_add(menu, tr("New Private Window"), ACT_NEW_PRIVATE);
    menu_add(menu, tr("Reopen Last Closed Tab"), ACT_REOPEN_TAB);
    menu_add(menu, NULL, 0);
    menu_add(menu, tr("Find…"), ACT_FIND);
    menu_add(menu, tr("Zoom In"), ACT_ZOOM_IN);
    menu_add(menu, tr("Zoom Out"), ACT_ZOOM_OUT);
    menu_add(menu, tr("Actual Size"), ACT_ZOOM_RESET);
    menu_add(menu, NULL, 0);
    menu_add(menu, tr("Show All History"), ACT_HISTORY);
    menu_add(menu, g_file_test("/Applications/Firefox.app", G_FILE_TEST_EXISTS) ? tr("Open Page in Firefox") : tr("Get Firefox…"), ACT_FIREFOX);
    menu_add(menu, NULL, 0);
    menu_add(menu, tr("Settings…"), ACT_SETTINGS);
    gtk_widget_show_all(menu);
    return menu;
}

/* ein Kontext mit bleibenden Daten für alle normalen Fenster, für jedes private ein eigener, der nichts aufhebt */
static WebKitWebContext *make_context(gboolean ephemeral)
{
    WebKitWebsiteDataManager *mgr;
    WebKitWebContext *ctx;
    char **languages = system_languages(), *others = store_get("thirdparty", "0");

    if (ephemeral) {
        mgr = webkit_website_data_manager_new_ephemeral();
    } else {
        char *data = store_dir("Data"), *cache = store_dir("Cache"), *cookies = g_build_filename(data, "cookies.sqlite", NULL);
        mgr = webkit_website_data_manager_new("base-data-directory", data, "base-cache-directory", cache, NULL);
        webkit_cookie_manager_set_persistent_storage(webkit_website_data_manager_get_cookie_manager(mgr), cookies, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
        g_free(cookies);
        g_free(cache);
        g_free(data);
    }
    webkit_cookie_manager_set_accept_policy(webkit_website_data_manager_get_cookie_manager(mgr),
                                            *others == '1' && !ephemeral ? WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS : WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
    ctx = webkit_web_context_new_with_website_data_manager(mgr);
    g_object_unref(mgr);
    webkit_web_context_set_cache_model(ctx, WEBKIT_CACHE_MODEL_WEB_BROWSER);
    webkit_web_context_set_preferred_languages(ctx, (const char *const *)languages);
    if (!ephemeral) {
        char *icons = store_dir("Icons");
        webkit_web_context_set_favicon_database_directory(ctx, icons);
        g_free(icons);
    } else {
        webkit_web_context_set_favicon_database_directory(ctx, NULL);
    }
    page_register(ctx);
    g_signal_connect(ctx, "download-started", G_CALLBACK(on_download_started), NULL);
    g_strfreev(languages);
    g_free(others);
    return ctx;
}

static GtkWidget *build_bar(Window *w)
{
    GtkWidget *bar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8), *pill = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0), *menu = gtk_menu_button_new(), *plus;
    GtkEntryCompletion *completion = gtk_entry_completion_new();
    GtkListStore *list = gtk_list_store_new(2, G_TYPE_STRING, G_TYPE_STRING);
    GtkCellRenderer *cell = gtk_cell_renderer_text_new();

    style(bar, "bar");
    if (w->private_window)
        style(bar, "private");
    gtk_box_pack_start(GTK_BOX(bar), lights_new(w->window), FALSE, FALSE, 0);

    style(pill, "pill");
    gtk_widget_set_valign(pill, GTK_ALIGN_CENTER);
    w->back = tool(ICON_BACK, tr("Back"), G_CALLBACK(on_action_clicked), GINT_TO_POINTER(ACT_BACK));
    w->forward = tool(ICON_FORWARD, tr("Forward"), G_CALLBACK(on_action_clicked), GINT_TO_POINTER(ACT_FORWARD));
    gtk_box_pack_start(GTK_BOX(pill), w->back, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(pill), w->forward, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(bar), pill, FALSE, FALSE, 0);
    if (w->private_window) {
        GtkWidget *mark = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 5);
        gtk_box_pack_start(GTK_BOX(mark), icon_new(ICON_PRIVATE, 14), FALSE, FALSE, 0);
        gtk_box_pack_start(GTK_BOX(mark), gtk_label_new(tr("Private")), FALSE, FALSE, 0);
        gtk_widget_set_tooltip_text(mark, tr("Nothing from this window is kept after it closes"));
        gtk_widget_set_valign(mark, GTK_ALIGN_CENTER);
        style(mark, "mark");
        gtk_box_pack_start(GTK_BOX(bar), mark, FALSE, FALSE, 0);
    }

    /* Adressfeld: Schloss, Text, Stern, neu laden in einer Kapsel */
    w->address = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
    style(w->address, "address");
    gtk_widget_set_valign(w->address, GTK_ALIGN_CENTER);
    w->lock = icon_new(ICON_SEARCH, 14);
    style(w->lock, "lock");
    w->entry = gtk_entry_new();
    gtk_entry_set_has_frame(GTK_ENTRY(w->entry), FALSE);
    gtk_entry_set_placeholder_text(GTK_ENTRY(w->entry), tr("Search or enter an address"));
    gtk_entry_set_input_purpose(GTK_ENTRY(w->entry), GTK_INPUT_PURPOSE_URL);
    gtk_entry_set_width_chars(GTK_ENTRY(w->entry), 14);
    gtk_entry_set_max_width_chars(GTK_ENTRY(w->entry), 62);
    w->star = tool(ICON_STAR, NULL, G_CALLBACK(on_action_clicked), GINT_TO_POINTER(ACT_FAVOURITE));
    w->star_icon = gtk_bin_get_child(GTK_BIN(w->star));
    w->reload = tool(ICON_RELOAD, NULL, G_CALLBACK(on_reload_clicked), w);
    w->reload_icon = gtk_bin_get_child(GTK_BIN(w->reload));
    gtk_box_pack_start(GTK_BOX(w->address), w->lock, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(w->address), w->entry, TRUE, TRUE, 0);
    gtk_box_pack_start(GTK_BOX(w->address), w->star, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(w->address), w->reload, FALSE, FALSE, 0);
    gtk_box_set_center_widget(GTK_BOX(bar), w->address);
    g_signal_connect_after(w->address, "draw", G_CALLBACK(on_draw_address), w);
    g_signal_connect(w->entry, "focus-in-event", G_CALLBACK(on_entry_focus), w);
    g_signal_connect(w->entry, "focus-out-event", G_CALLBACK(on_entry_focus), w);
    g_signal_connect(w->entry, "activate", G_CALLBACK(on_entry_activate), w);
    g_signal_connect(w->entry, "changed", G_CALLBACK(on_entry_changed), w);
    gtk_entry_completion_set_model(completion, GTK_TREE_MODEL(list));
    gtk_cell_layout_pack_start(GTK_CELL_LAYOUT(completion), cell, TRUE);
    gtk_cell_layout_add_attribute(GTK_CELL_LAYOUT(completion), cell, "markup", COL_TEXT);
    g_object_set(cell, "ellipsize", PANGO_ELLIPSIZE_END, "ypad", 5, "xpad", 8, NULL);
    gtk_entry_completion_set_match_func(completion, match_all, NULL, NULL);
    gtk_entry_completion_set_minimum_key_length(completion, 1);
    g_signal_connect(completion, "match-selected", G_CALLBACK(on_match), w);
    gtk_entry_set_completion(GTK_ENTRY(w->entry), completion);
    g_object_unref(completion);
    g_object_unref(list);

    style(menu, "round");
    gtk_container_add(GTK_CONTAINER(menu), icon_new(ICON_MORE, 16));
    gtk_menu_button_set_popup(GTK_MENU_BUTTON(menu), build_menu());
    gtk_widget_set_valign(menu, GTK_ALIGN_CENTER);
    gtk_widget_set_focus_on_click(menu, FALSE);
    gtk_widget_set_tooltip_text(menu, tr("More"));
    plus = tool(ICON_PLUS, tr("New Tab"), G_CALLBACK(on_action_clicked), GINT_TO_POINTER(ACT_NEW_TAB));
    style(plus, "round");
    w->downloads = tool(ICON_DOWNLOAD, tr("Downloads"), G_CALLBACK(on_downloads_clicked), w);
    w->downloads_icon = gtk_bin_get_child(GTK_BIN(w->downloads));
    style(w->downloads, "round");
    gtk_box_pack_end(GTK_BOX(bar), menu, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(bar), plus, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(bar), w->downloads, FALSE, FALSE, 0);
    w->popover = gtk_popover_new(w->downloads);
    w->list = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    gtk_container_add(GTK_CONTAINER(w->popover), w->list);
    return bar;
}

static Window *window_new(gboolean private_window, const char *uri)
{
    Window *w = g_new0(Window, 1);
    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0), *bar, *row, *b;
    GdkMonitor *monitor = gdk_display_get_monitor(gdk_display_get_default(), 0);
    GdkRectangle screen = { 0, 0, 1280, 800 };

    w->private_window = private_window;
    if (!private_window && !shared_context)
        shared_context = make_context(FALSE);
    w->context = private_window ? make_context(TRUE) : shared_context;

    w->window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    g_object_set_data(G_OBJECT(w->window), "web-window", w);
    /* zwischen Menüleiste und Dock; die Titelzeile (52) zählt bei GTK nicht mit */
    if (monitor)
        gdk_monitor_get_geometry(monitor, &screen);
    gtk_window_set_default_size(GTK_WINDOW(w->window), CLAMP(screen.width - 160, 600, 1240), CLAMP(screen.height - 126, 420, 860) - 52);
    windows = g_list_prepend(windows, w);
    bar = build_bar(w);
    gtk_window_set_titlebar(GTK_WINDOW(w->window), bar);
    gtk_container_add(GTK_CONTAINER(w->window), vbox);
    g_signal_connect(w->window, "delete-event", G_CALLBACK(on_delete), w);
    g_signal_connect(w->window, "destroy", G_CALLBACK(on_window_destroy), w);
    g_signal_connect(w->window, "key-press-event", G_CALLBACK(on_key), w);
    g_signal_connect(w->window, "notify::is-active", G_CALLBACK(on_active), w);

    /* Hinweis */
    w->banner = gtk_revealer_new();
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    style(row, "banner");
    w->banner_text = gtk_label_new("");
    gtk_label_set_line_wrap(GTK_LABEL(w->banner_text), TRUE);
    gtk_label_set_xalign(GTK_LABEL(w->banner_text), 0);
    w->banner_yes = gtk_button_new_with_label("");
    style(w->banner_yes, "main");
    w->banner_no = gtk_button_new_with_label("");
    gtk_widget_set_valign(w->banner_yes, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(w->banner_no, GTK_ALIGN_CENTER);
    g_signal_connect(w->banner_yes, "clicked", G_CALLBACK(on_banner_yes), w);
    g_signal_connect(w->banner_no, "clicked", G_CALLBACK(on_banner_no), w);
    gtk_box_pack_start(GTK_BOX(row), w->banner_text, TRUE, TRUE, 0);
    gtk_box_pack_end(GTK_BOX(row), w->banner_yes, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(row), w->banner_no, FALSE, FALSE, 0);
    gtk_container_add(GTK_CONTAINER(w->banner), row);
    gtk_box_pack_start(GTK_BOX(vbox), w->banner, FALSE, FALSE, 0);

    /* Suchen auf der Seite */
    w->search = gtk_revealer_new();
    row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    style(row, "find");
    w->search_entry = gtk_search_entry_new();
    gtk_entry_set_width_chars(GTK_ENTRY(w->search_entry), 28);
    gtk_entry_set_placeholder_text(GTK_ENTRY(w->search_entry), tr("Find on this page"));
    w->matches = gtk_label_new("");
    style(w->matches, "dim");
    g_signal_connect(w->search_entry, "search-changed", G_CALLBACK(on_find_changed), w);
    g_signal_connect(w->search_entry, "activate", G_CALLBACK(on_find_next), w);
    b = tool(ICON_CLOSE, tr("Done"), G_CALLBACK(on_find_close), w);
    gtk_box_pack_end(GTK_BOX(row), b, FALSE, FALSE, 0);
    b = tool(ICON_DOWN, tr("Find Next"), G_CALLBACK(on_find_next), w);
    gtk_box_pack_end(GTK_BOX(row), b, FALSE, FALSE, 0);
    b = tool(ICON_UP, tr("Find Previous"), G_CALLBACK(on_find_previous), w);
    gtk_box_pack_end(GTK_BOX(row), b, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(row), w->search_entry, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(row), w->matches, FALSE, FALSE, 0);
    gtk_container_add(GTK_CONTAINER(w->search), row);
    gtk_box_pack_start(GTK_BOX(vbox), w->search, FALSE, FALSE, 0);

    w->notebook = gtk_notebook_new();
    gtk_notebook_set_scrollable(GTK_NOTEBOOK(w->notebook), TRUE);
    gtk_notebook_set_show_border(GTK_NOTEBOOK(w->notebook), FALSE);
    g_signal_connect(w->notebook, "switch-page", G_CALLBACK(on_switch_page), w);
    g_signal_connect(w->notebook, "page-added", G_CALLBACK(on_page_count), w);
    g_signal_connect(w->notebook, "page-removed", G_CALLBACK(on_page_count), w);
    gtk_box_pack_start(GTK_BOX(vbox), w->notebook, TRUE, TRUE, 0);

    gtk_widget_show_all(bar);
    gtk_widget_show_all(vbox);
    gtk_widget_set_visible(w->downloads, downloads->len > 0);
    tab_new(w, NULL, uri, TRUE);
    update_toolbar(w);
    gtk_widget_show(w->window);
    if (page_is_ours(uri))
        focus_address(w);
    else
        gtk_widget_grab_focus(GTK_WIDGET(current_tab(w)->view));
    return w;
}

/* ein zweiter Aufruf (Verweis aus einem anderen Programm) gibt seine Adressen an das laufende Web weiter */

static char *instance_path(void)
{
    /* unter /tmp und nicht im Benutzerordner: der Pfad eines Unix-Sockets darf nur 104 Zeichen haben */
    return g_strdup_printf("/tmp/org.clokeos.web.%d", (int)getuid());
}

static gboolean hand_over(int argc, char **argv)
{
    char *path = instance_path();
    GSocketAddress *address = g_unix_socket_address_new(path);
    GSocketClient *client = g_socket_client_new();
    GSocketConnection *connection = g_socket_client_connect(client, G_SOCKET_CONNECTABLE(address), NULL, NULL);
    GString *s = g_string_new(NULL);

    for (int i = 1; connection && i < argc; i++) {
        char *uri = argv[i][0] == '-' ? NULL : uri_from_input(argv[i]);
        if (uri)
            g_string_append_printf(s, "%s\n", uri);
        g_free(uri);
    }
    if (connection) {
        g_string_append_c(s, '\n');
        g_output_stream_write_all(g_io_stream_get_output_stream(G_IO_STREAM(connection)), s->str, s->len, NULL, NULL, NULL);
        g_object_unref(connection);
    }
    g_string_free(s, TRUE);
    g_object_unref(client);
    g_object_unref(address);
    g_free(path);
    return connection != NULL;
}

static void read_line(GObject *stream, GAsyncResult *result, gpointer connection)
{
    char *line = g_data_input_stream_read_line_finish_utf8(G_DATA_INPUT_STREAM(stream), result, NULL, NULL);

    if (line && *line) {
        web_open(line, TRUE);
        g_data_input_stream_read_line_async(G_DATA_INPUT_STREAM(stream), G_PRIORITY_DEFAULT, NULL, read_line, connection);
    } else {
        if (front())
            gtk_window_present(GTK_WINDOW(front()->window));
        g_object_unref(connection);
        g_object_unref(stream);
    }
    g_free(line);
}

static gboolean on_incoming(GSocketService *service, GSocketConnection *connection, GObject *source, gpointer unused)
{
    GDataInputStream *in = g_data_input_stream_new(g_io_stream_get_input_stream(G_IO_STREAM(connection)));

    (void)service;
    (void)source;
    (void)unused;
    g_data_input_stream_read_line_async(in, G_PRIORITY_DEFAULT, NULL, read_line, g_object_ref(connection));
    return TRUE;
}

static void listen_for_others(void)
{
    GSocketService *service = g_socket_service_new();
    char *path = instance_path();
    GSocketAddress *address = g_unix_socket_address_new(path);

    unlink(path);
    if (g_socket_listener_add_address(G_SOCKET_LISTENER(service), address, G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_DEFAULT, NULL, NULL, NULL)) {
        g_signal_connect(service, "incoming", G_CALLBACK(on_incoming), NULL);
        g_socket_service_start(service);
    }
    g_object_unref(address);
    g_free(path);
}

/*
 * WebKitGTK's network and web processes notice the UI process going away when
 * their IPC socket reports a hangup. On xnu that socket is a datagram pair
 * (AF_UNIX has no SOCK_SEQPACKET), which never reports one, so they would live
 * on, reparented to launchd. Quitting ends them here instead.
 */
static void end_children(void)
{
    pid_t pids[64];
    int n = proc_listchildpids(getpid(), pids, sizeof(pids)), i, tries;

    if (n <= 0)
        return;
    if (n > (int)G_N_ELEMENTS(pids))
        n = G_N_ELEMENTS(pids);
    for (i = 0; i < n; i++)
        kill(pids[i], SIGTERM);
    for (tries = 0; tries < 20; tries++) {
        int left = 0;
        for (i = 0; i < n; i++) {
            if (!pids[i])
                continue;
            if (waitpid(pids[i], NULL, WNOHANG) != 0 || (kill(pids[i], 0) && errno == ESRCH))
                pids[i] = 0;
            else
                left++;
        }
        if (!left)
            return;
        g_usleep(50000);
    }
    for (i = 0; i < n; i++)
        if (pids[i])
            kill(pids[i], SIGKILL);
}

static gboolean on_quit_signal(gpointer data)
{
    (void)data;
    web_action(ACT_QUIT);
    return G_SOURCE_CONTINUE;
}

int main(int argc, char **argv)
{
    gboolean any = FALSE;
    char *path;

    store_load();
    if (hand_over(argc, argv))
        return 0;
    gtk_init(&argc, &argv);
    g_set_application_name(APP_NAME);
    g_set_prgname("org.puredarwin.Web");
    /* ohne Auflösung (gtk-xft-dpi = -1, es gibt hier keinen Einstellungsdienst für GTK) rechnet WebKit mit -1/96 als Vergrößerung und
       quetscht jede Seite auf nichts zusammen */
    g_object_set(gtk_settings_get_default(), "gtk-xft-dpi", 96 * 1024, "gtk-font-name", "Inter 10", "gtk-titlebar-right-click", "none",
                 "gtk-enable-animations", TRUE, NULL);
    downloads = g_ptr_array_new();
    closed = g_ptr_array_new_with_free_func(g_free);
    look_update();
    system_start(APP_NAME);
    listen_for_others();
    g_unix_signal_add(SIGTERM, on_quit_signal, NULL);
    g_unix_signal_add(SIGINT, on_quit_signal, NULL);
    g_unix_signal_add(SIGHUP, on_quit_signal, NULL);

    any = restore_session();
    for (int i = 1; i < argc; i++) {
        char *uri;
        if (argv[i][0] == '-')
            continue;
        uri = uri_from_input(argv[i]);
        web_open(uri, TRUE);
        g_free(uri);
        any = TRUE;
    }
    if (!any)
        window_new(FALSE, WEB_START);

    gtk_main();
    if (windows)
        save_session();
    store_save();
    path = instance_path();
    unlink(path);
    g_free(path);
    end_children();
    return 0;
}
