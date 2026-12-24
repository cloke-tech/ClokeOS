/* Die Aufrufe von WebKitGTK 4.1, die der Browser benutzt.
 *
 * Das Basis-Image von PureDarwin bringt libwebkit2gtk-4.1 mit, aber keine Header. Diese Prototypen sind von Hand nach der
 * Dokumentation geschrieben (https://webkitgtk.org/reference/webkit2gtk/stable/), nur für das, was main.c wirklich ruft. */
#ifndef CLOKEOS_WEBKIT_H
#define CLOKEOS_WEBKIT_H

#include <gtk/gtk.h>

G_BEGIN_DECLS

typedef struct _WebKitWebView WebKitWebView;
typedef struct _WebKitWebContext WebKitWebContext;
typedef struct _WebKitWebsiteDataManager WebKitWebsiteDataManager;
typedef struct _WebKitCookieManager WebKitCookieManager;
typedef struct _WebKitSecurityManager WebKitSecurityManager;
typedef struct _WebKitSettings WebKitSettings;
typedef struct _WebKitFindController WebKitFindController;
typedef struct _WebKitDownload WebKitDownload;
typedef struct _WebKitNavigationAction WebKitNavigationAction;
typedef struct _WebKitPolicyDecision WebKitPolicyDecision;
typedef struct _WebKitPolicyDecision WebKitNavigationPolicyDecision;
typedef struct _WebKitPolicyDecision WebKitResponsePolicyDecision;
typedef struct _WebKitPermissionRequest WebKitPermissionRequest;
typedef struct _WebKitURIRequest WebKitURIRequest;
typedef struct _WebKitURIResponse WebKitURIResponse;
typedef struct _WebKitURISchemeRequest WebKitURISchemeRequest;
typedef struct _WebKitFaviconDatabase WebKitFaviconDatabase;
typedef struct _WebKitHitTestResult WebKitHitTestResult;
typedef struct _WebKitContextMenu WebKitContextMenu;
typedef struct _WebKitContextMenuItem WebKitContextMenuItem;
typedef struct _WebKitWebInspector WebKitWebInspector;
typedef void (*WebKitURISchemeRequestCallback)(WebKitURISchemeRequest *request, gpointer data);

typedef enum { WEBKIT_CACHE_MODEL_DOCUMENT_VIEWER, WEBKIT_CACHE_MODEL_WEB_BROWSER, WEBKIT_CACHE_MODEL_DOCUMENT_BROWSER } WebKitCacheModel;
typedef enum { WEBKIT_COOKIE_PERSISTENT_STORAGE_TEXT, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE } WebKitCookiePersistentStorage;
typedef enum { WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS, WEBKIT_COOKIE_POLICY_ACCEPT_NEVER, WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY } WebKitCookieAcceptPolicy;
typedef enum { WEBKIT_LOAD_STARTED, WEBKIT_LOAD_REDIRECTED, WEBKIT_LOAD_COMMITTED, WEBKIT_LOAD_FINISHED } WebKitLoadEvent;
typedef enum { WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION, WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION, WEBKIT_POLICY_DECISION_TYPE_RESPONSE } WebKitPolicyDecisionType;
typedef enum { WEBKIT_HARDWARE_ACCELERATION_POLICY_ON_DEMAND, WEBKIT_HARDWARE_ACCELERATION_POLICY_ALWAYS, WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER } WebKitHardwareAccelerationPolicy;
enum { WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE = 1 << 0, WEBKIT_FIND_OPTIONS_WRAP_AROUND = 1 << 4 };
enum { WEBKIT_NETWORK_ERROR_CANCELLED = 302 };
enum { WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE = 102 };
enum { WEBKIT_PLUGIN_ERROR_WILL_HANDLE_LOAD = 204 };
enum { WEBKIT_DOWNLOAD_ERROR_CANCELLED_BY_USER = 400 };
typedef enum {
    WEBKIT_WEBSITE_DATA_MEMORY_CACHE = 1 << 0,
    WEBKIT_WEBSITE_DATA_DISK_CACHE = 1 << 1,
    WEBKIT_WEBSITE_DATA_ALL = (1 << 14) - 1,
} WebKitWebsiteDataTypes;

#define WEBKIT_NETWORK_ERROR webkit_network_error_quark()
#define WEBKIT_POLICY_ERROR webkit_policy_error_quark()
#define WEBKIT_PLUGIN_ERROR webkit_plugin_error_quark()
#define WEBKIT_DOWNLOAD_ERROR webkit_download_error_quark()
#define WEBKIT_WEB_VIEW(o) ((WebKitWebView *)(o))
#define WEBKIT_RESPONSE_POLICY_DECISION(o) ((WebKitResponsePolicyDecision *)(o))

GQuark webkit_network_error_quark(void);
GQuark webkit_policy_error_quark(void);
GQuark webkit_plugin_error_quark(void);
GQuark webkit_download_error_quark(void);
guint webkit_get_major_version(void);
guint webkit_get_minor_version(void);
guint webkit_get_micro_version(void);

/* Kontext: Cookies, Zwischenspeicher, eigene Adressarten */
WebKitWebsiteDataManager *webkit_website_data_manager_new(const gchar *first_option_name, ...) G_GNUC_NULL_TERMINATED;
WebKitWebsiteDataManager *webkit_website_data_manager_new_ephemeral(void);
WebKitCookieManager *webkit_website_data_manager_get_cookie_manager(WebKitWebsiteDataManager *manager);
void webkit_website_data_manager_clear(WebKitWebsiteDataManager *manager, WebKitWebsiteDataTypes types, GTimeSpan timespan,
                                       GCancellable *cancellable, GAsyncReadyCallback callback, gpointer data);
void webkit_cookie_manager_set_persistent_storage(WebKitCookieManager *manager, const gchar *filename, WebKitCookiePersistentStorage storage);
void webkit_cookie_manager_set_accept_policy(WebKitCookieManager *manager, WebKitCookieAcceptPolicy policy);
WebKitWebContext *webkit_web_context_new_with_website_data_manager(WebKitWebsiteDataManager *manager);
WebKitWebsiteDataManager *webkit_web_context_get_website_data_manager(WebKitWebContext *context);
void webkit_web_context_set_cache_model(WebKitWebContext *context, WebKitCacheModel model);
void webkit_web_context_set_favicon_database_directory(WebKitWebContext *context, const gchar *path);
WebKitFaviconDatabase *webkit_web_context_get_favicon_database(WebKitWebContext *context);
void webkit_web_context_set_preferred_languages(WebKitWebContext *context, const gchar *const *languages);
void webkit_web_context_allow_tls_certificate_for_host(WebKitWebContext *context, GTlsCertificate *certificate, const gchar *host);
void webkit_web_context_register_uri_scheme(WebKitWebContext *context, const gchar *scheme, WebKitURISchemeRequestCallback callback,
                                            gpointer data, GDestroyNotify destroy);
WebKitSecurityManager *webkit_web_context_get_security_manager(WebKitWebContext *context);
void webkit_security_manager_register_uri_scheme_as_local(WebKitSecurityManager *manager, const gchar *scheme);
void webkit_favicon_database_get_favicon(WebKitFaviconDatabase *database, const gchar *page_uri, GCancellable *cancellable,
                                         GAsyncReadyCallback callback, gpointer data);
cairo_surface_t *webkit_favicon_database_get_favicon_finish(WebKitFaviconDatabase *database, GAsyncResult *result, GError **error);
const gchar *webkit_uri_scheme_request_get_uri(WebKitURISchemeRequest *request);
const gchar *webkit_uri_scheme_request_get_path(WebKitURISchemeRequest *request);
WebKitWebView *webkit_uri_scheme_request_get_web_view(WebKitURISchemeRequest *request);
void webkit_uri_scheme_request_finish(WebKitURISchemeRequest *request, GInputStream *stream, gint64 length, const gchar *type);
void webkit_uri_scheme_request_finish_error(WebKitURISchemeRequest *request, GError *error);

/* Ansicht */
GtkWidget *webkit_web_view_new_with_context(WebKitWebContext *context);
GtkWidget *webkit_web_view_new_with_related_view(WebKitWebView *view);
WebKitWebContext *webkit_web_view_get_context(WebKitWebView *view);
WebKitSettings *webkit_web_view_get_settings(WebKitWebView *view);
void webkit_settings_set_enable_developer_extras(WebKitSettings *settings, gboolean enabled);
void webkit_settings_set_javascript_can_open_windows_automatically(WebKitSettings *settings, gboolean allowed);
void webkit_settings_set_hardware_acceleration_policy(WebKitSettings *settings, WebKitHardwareAccelerationPolicy policy);
void webkit_web_view_load_uri(WebKitWebView *view, const gchar *uri);
void webkit_web_view_load_alternate_html(WebKitWebView *view, const gchar *content, const gchar *content_uri, const gchar *base_uri);
void webkit_web_view_reload(WebKitWebView *view);
void webkit_web_view_reload_bypass_cache(WebKitWebView *view);
void webkit_web_view_stop_loading(WebKitWebView *view);
gboolean webkit_web_view_is_loading(WebKitWebView *view);
gdouble webkit_web_view_get_estimated_load_progress(WebKitWebView *view);
void webkit_web_view_go_back(WebKitWebView *view);
void webkit_web_view_go_forward(WebKitWebView *view);
gboolean webkit_web_view_can_go_back(WebKitWebView *view);
gboolean webkit_web_view_can_go_forward(WebKitWebView *view);
const gchar *webkit_web_view_get_title(WebKitWebView *view);
const gchar *webkit_web_view_get_uri(WebKitWebView *view);
cairo_surface_t *webkit_web_view_get_favicon(WebKitWebView *view);
gboolean webkit_web_view_get_tls_info(WebKitWebView *view, GTlsCertificate **certificate, GTlsCertificateFlags *errors);
gdouble webkit_web_view_get_zoom_level(WebKitWebView *view);
void webkit_web_view_set_zoom_level(WebKitWebView *view, gdouble level);
void webkit_web_view_set_background_color(WebKitWebView *view, const GdkRGBA *color);
void webkit_web_view_execute_editing_command(WebKitWebView *view, const gchar *command);
WebKitWebInspector *webkit_web_view_get_inspector(WebKitWebView *view);
void webkit_web_inspector_show(WebKitWebInspector *inspector);

/* Suchen auf der Seite */
WebKitFindController *webkit_web_view_get_find_controller(WebKitWebView *view);
void webkit_find_controller_search(WebKitFindController *finder, const gchar *text, guint32 options, guint max);
void webkit_find_controller_search_next(WebKitFindController *finder);
void webkit_find_controller_search_previous(WebKitFindController *finder);
void webkit_find_controller_search_finish(WebKitFindController *finder);
void webkit_find_controller_count_matches(WebKitFindController *finder, const gchar *text, guint32 options, guint max);

/* Entscheidungen: Herunterladen, neue Tabs, Erlaubnisse */
gboolean webkit_response_policy_decision_is_mime_type_supported(WebKitResponsePolicyDecision *decision);
gboolean webkit_response_policy_decision_is_main_frame_main_resource(WebKitResponsePolicyDecision *decision);
WebKitNavigationAction *webkit_navigation_policy_decision_get_navigation_action(WebKitNavigationPolicyDecision *decision);
WebKitURIRequest *webkit_navigation_action_get_request(WebKitNavigationAction *action);
guint webkit_navigation_action_get_mouse_button(WebKitNavigationAction *action);
guint webkit_navigation_action_get_modifiers(WebKitNavigationAction *action);
const gchar *webkit_uri_request_get_uri(WebKitURIRequest *request);
void webkit_policy_decision_download(WebKitPolicyDecision *decision);
void webkit_policy_decision_ignore(WebKitPolicyDecision *decision);
void webkit_policy_decision_use(WebKitPolicyDecision *decision);
void webkit_permission_request_allow(WebKitPermissionRequest *request);
void webkit_permission_request_deny(WebKitPermissionRequest *request);

/* Herunterladen */
WebKitWebView *webkit_download_get_web_view(WebKitDownload *download);
WebKitURIResponse *webkit_download_get_response(WebKitDownload *download);
WebKitURIRequest *webkit_download_get_request(WebKitDownload *download);
guint64 webkit_uri_response_get_content_length(WebKitURIResponse *response);
const gchar *webkit_download_get_destination(WebKitDownload *download);
void webkit_download_set_destination(WebKitDownload *download, const gchar *destination);
gdouble webkit_download_get_estimated_progress(WebKitDownload *download);
guint64 webkit_download_get_received_data_length(WebKitDownload *download);
void webkit_download_cancel(WebKitDownload *download);

G_END_DECLS

#endif
