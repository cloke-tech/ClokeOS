/* Aussehen: die Farben des Systems (Hell/Dunkel, Akzentfarbe) als GTK-Stil, die Zeichen der Knöpfe und die Ampel.
 * GTK bekommt web.css mit vorangestellten Farbnamen; ändert sich das System, wird nur dieser Teil neu geladen. */
#include "web.h"
#include <mach-o/dyld.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

GdkRGBA look_page, look_accent;
static GtkCssProvider *provider;

char *look_resource(const char *name)
{
    static char *folder;

    if (!folder) {
        char exe[PATH_MAX], real[PATH_MAX];
        uint32_t size = sizeof(exe);

        /* Contents/MacOS/Web -> Contents/Resources */
        if (_NSGetExecutablePath(exe, &size) == 0 && realpath(exe, real)) {
            char *dir = g_path_get_dirname(real), *contents = g_path_get_dirname(dir);
            folder = g_build_filename(contents, "Resources", NULL);
            g_free(contents);
            g_free(dir);
        } else {
            folder = g_strdup("/Applications/Web.app/Contents/Resources");
        }
    }
    return g_build_filename(folder, name, NULL);
}

void look_update(void)
{
    gboolean dark = system_dark();
    char *path = look_resource("web.css"), *css = NULL, *all;
    GError *error = NULL;

    system_accent(&look_accent);
    gdk_rgba_parse(&look_page, dark ? "#1e1d22" : "#f6f5f9");
    g_file_get_contents(path, &css, NULL, NULL);
    /* Farben wie im Baukasten der anderen Programme (glass/CLGlass.m, theme/CLTheme.m) */
    all = g_strdup_printf("@define-color accent rgb(%d,%d,%d);\n"
                          "@define-color bar %s;\n@define-color ink %s;\n@define-color dim %s;\n@define-color line %s;\n"
                          "@define-color field %s;\n@define-color glass %s;\n@define-color rim %s;\n@define-color lift %s;\n"
                          "@define-color menu %s;\n@define-color shade %s;\n%s",
                          (int)(look_accent.red * 255 + .5), (int)(look_accent.green * 255 + .5), (int)(look_accent.blue * 255 + .5),
                          dark ? "#1e1d22" : "#f6f5f9", dark ? "#eeedf2" : "#232128", dark ? "#9a97a3" : "#77737f",
                          dark ? "rgba(255,255,255,.09)" : "rgba(0,0,0,.09)", dark ? "rgba(255,255,255,.08)" : "rgba(0,0,0,.055)",
                          dark ? "rgba(255,255,255,.10)" : "rgba(255,255,255,.85)", dark ? "rgba(255,255,255,.20)" : "rgba(0,0,0,.10)",
                          dark ? "rgba(255,255,255,.17)" : "#ffffff", dark ? "#2b2a30" : "#fdfcff", dark ? "rgba(0,0,0,.35)" : "rgba(60,40,90,.12)",
                          css ? css : "");
    if (!provider) {
        provider = gtk_css_provider_new();
        gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
    if (!gtk_css_provider_load_from_data(provider, all, -1, &error)) {
        g_printerr("Web: web.css: %s\n", error->message);
        g_clear_error(&error);
    }
    g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", dark, NULL);
    g_free(all);
    g_free(css);
    g_free(path);
}

/* Zeichen: 16 x 16, runde Striche wie die Symbole der Einstellungen, in der Farbe des Textes */

typedef struct { Icon icon; double progress; } IconData;

static void draw_icon(cairo_t *c, Icon icon)
{
    switch (icon) {
    case ICON_BACK: cairo_move_to(c, 10, 3.2); cairo_line_to(c, 5.2, 8); cairo_line_to(c, 10, 12.8); break;
    case ICON_FORWARD: cairo_move_to(c, 6, 3.2); cairo_line_to(c, 10.8, 8); cairo_line_to(c, 6, 12.8); break;
    case ICON_UP: cairo_move_to(c, 3.2, 10); cairo_line_to(c, 8, 5.2); cairo_line_to(c, 12.8, 10); break;
    case ICON_DOWN: cairo_move_to(c, 3.2, 6); cairo_line_to(c, 8, 10.8); cairo_line_to(c, 12.8, 6); break;
    case ICON_RELOAD:
        cairo_arc(c, 8, 8, 5.2, -.35, G_PI * 1.62);
        cairo_stroke(c);
        cairo_move_to(c, 13.4, 2.9); cairo_line_to(c, 13.1, 6.3); cairo_line_to(c, 9.8, 5.9);
        break;
    case ICON_STOP: case ICON_CLOSE:
        cairo_move_to(c, 4, 4); cairo_line_to(c, 12, 12); cairo_move_to(c, 12, 4); cairo_line_to(c, 4, 12);
        break;
    case ICON_PLUS: cairo_move_to(c, 8, 2.8); cairo_line_to(c, 8, 13.2); cairo_move_to(c, 2.8, 8); cairo_line_to(c, 13.2, 8); break;
    case ICON_MORE:
        for (int i = 0; i < 3; i++) {
            cairo_new_sub_path(c);
            cairo_arc(c, 3.2 + 4.8 * i, 8, 1.35, 0, 2 * G_PI);
        }
        cairo_fill(c);
        return;
    case ICON_LOCK:
        cairo_arc(c, 8, 5.6, 2.7, G_PI, 0);
        cairo_line_to(c, 10.7, 7.4); cairo_move_to(c, 5.3, 5.6); cairo_line_to(c, 5.3, 7.4);
        cairo_stroke(c);
        cairo_rectangle(c, 3.9, 7.3, 8.2, 6);
        cairo_fill_preserve(c);
        break;
    case ICON_WARNING:
        cairo_move_to(c, 8, 2.6); cairo_line_to(c, 14, 13); cairo_line_to(c, 2, 13); cairo_close_path(c);
        cairo_move_to(c, 8, 6.4); cairo_line_to(c, 8, 9.2); cairo_move_to(c, 8, 11.1); cairo_line_to(c, 8, 11.2);
        break;
    case ICON_STAR: case ICON_STARRED:
        for (int i = 0; i < 10; i++) {
            double r = i % 2 ? 2.7 : 6.3, a = -G_PI / 2 + i * G_PI / 5;
            cairo_line_to(c, 8 + r * cos(a), 8.5 + r * sin(a));
        }
        cairo_close_path(c);
        if (icon == ICON_STARRED)
            cairo_fill_preserve(c);
        break;
    case ICON_DOWNLOAD:
        cairo_move_to(c, 8, 2.6); cairo_line_to(c, 8, 9.8); cairo_move_to(c, 4.8, 6.8); cairo_line_to(c, 8, 10); cairo_line_to(c, 11.2, 6.8);
        cairo_move_to(c, 3, 13.2); cairo_line_to(c, 13, 13.2);
        break;
    case ICON_SEARCH: cairo_arc(c, 7, 7, 4.2, 0, 2 * G_PI); cairo_move_to(c, 10.2, 10.2); cairo_line_to(c, 13.4, 13.4); break;
    case ICON_GLOBE:
        cairo_arc(c, 8, 8, 5.8, 0, 2 * G_PI);
        cairo_move_to(c, 2.2, 8); cairo_line_to(c, 13.8, 8);
        cairo_move_to(c, 8, 2.2); cairo_curve_to(c, 4.6, 5.4, 4.6, 10.6, 8, 13.8);
        cairo_move_to(c, 8, 2.2); cairo_curve_to(c, 11.4, 5.4, 11.4, 10.6, 8, 13.8);
        break;
    case ICON_PRIVATE:
        cairo_move_to(c, 1.8, 8); cairo_curve_to(c, 4.6, 3.2, 11.4, 3.2, 14.2, 8); cairo_curve_to(c, 11.4, 12.8, 4.6, 12.8, 1.8, 8);
        cairo_move_to(c, 3, 13.4); cairo_line_to(c, 13, 2.6);
        break;
    case ICON_FOLDER:
        cairo_move_to(c, 2.2, 12.4); cairo_line_to(c, 2.2, 3.8); cairo_line_to(c, 6.2, 3.8); cairo_line_to(c, 7.6, 5.4); cairo_line_to(c, 13.8, 5.4);
        cairo_line_to(c, 13.8, 12.4); cairo_close_path(c);
        break;
    }
    cairo_stroke(c);
}

static gboolean on_draw_icon(GtkWidget *widget, cairo_t *c, gpointer unused)
{
    IconData *d = g_object_get_data(G_OBJECT(widget), "icon");
    GtkStyleContext *style = gtk_widget_get_style_context(widget);
    int w = gtk_widget_get_allocated_width(widget), h = gtk_widget_get_allocated_height(widget), size = w < h ? w : h;
    GdkRGBA ink;

    (void)unused;
    gtk_style_context_get_color(style, gtk_style_context_get_state(style), &ink);
    cairo_translate(c, (w - size) / 2, (h - size) / 2);
    cairo_scale(c, size / 16.0, size / 16.0);
    cairo_set_line_width(c, 1.5);
    cairo_set_line_cap(c, CAIRO_LINE_CAP_ROUND);
    cairo_set_line_join(c, CAIRO_LINE_JOIN_ROUND);
    gdk_cairo_set_source_rgba(c, &ink);
    if (d->progress < 0) {
        draw_icon(c, d->icon);
    } else {
        /* Ring statt Zeichen, solange etwas läuft */
        cairo_set_source_rgba(c, ink.red, ink.green, ink.blue, ink.alpha * .25);
        cairo_arc(c, 8, 8, 6, 0, 2 * G_PI);
        cairo_stroke(c);
        gdk_cairo_set_source_rgba(c, &look_accent);
        cairo_arc(c, 8, 8, 6, -G_PI / 2, -G_PI / 2 + 2 * G_PI * MAX(d->progress, .04));
        cairo_stroke(c);
    }
    return TRUE;
}

GtkWidget *icon_new(Icon icon, int size)
{
    GtkWidget *widget = gtk_drawing_area_new();
    IconData *d = g_new0(IconData, 1);

    d->icon = icon;
    d->progress = -1;
    g_object_set_data_full(G_OBJECT(widget), "icon", d, g_free);
    gtk_widget_set_size_request(widget, size, size);
    gtk_widget_set_halign(widget, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(widget, GTK_ALIGN_CENTER);
    g_signal_connect_after(widget, "draw", G_CALLBACK(on_draw_icon), NULL);     /* danach: ein Tab malt zuerst das Zeichen der Seite */
    gtk_widget_show(widget);
    return widget;
}

void icon_set(GtkWidget *widget, Icon icon)
{
    IconData *d = g_object_get_data(G_OBJECT(widget), "icon");

    if (d->icon != icon) {
        d->icon = icon;
        gtk_widget_queue_draw(widget);
    }
}

void icon_set_progress(GtkWidget *widget, double fraction)
{
    IconData *d = g_object_get_data(G_OBJECT(widget), "icon");

    if (d->progress != fraction) {
        d->progress = fraction;
        gtk_widget_queue_draw(widget);
    }
}

/* Ampel: gleiche Farben, Größe und Zeichen wie in den Fenstern der anderen Programme (theme/CLTheme.m, light()) */

typedef struct { GtkWidget *window; gboolean over; int pressed; } Lights;
enum { LIGHT = 14, STEP = 22 };

static gboolean on_draw_lights(GtkWidget *widget, cairo_t *c, Lights *l)
{
    static const double tint[3][3] = { { 1, .37, .345 }, { 1, .74, .18 }, { .19, .80, .29 } };
    gboolean front = gtk_window_is_active(GTK_WINDOW(l->window)), dark = look_page.red < .5;
    double y = gtk_widget_get_allocated_height(widget) / 2.0;

    for (int i = 0; i < 3; i++) {
        double x = LIGHT / 2.0 + i * STEP, r = LIGHT / 2.0, g = dark ? .36 : .80;
        double red = front || l->over ? tint[i][0] : g, green = front || l->over ? tint[i][1] : g, blue = front || l->over ? tint[i][2] : g;
        cairo_pattern_t *dome = cairo_pattern_create_linear(0, y - r, 0, y + r);

        if (l->pressed == i)
            red *= .8, green *= .8, blue *= .8;
        cairo_pattern_add_color_stop_rgb(dome, 0, red + (1 - red) * .30, green + (1 - green) * .30, blue + (1 - blue) * .30);
        cairo_pattern_add_color_stop_rgb(dome, .55, red, green, blue);
        cairo_pattern_add_color_stop_rgb(dome, 1, red + (1 - red) * .18, green + (1 - green) * .18, blue + (1 - blue) * .18);
        cairo_arc(c, x, y, r, 0, 2 * G_PI);
        cairo_set_source(c, dome);
        cairo_fill(c);
        cairo_pattern_destroy(dome);
        cairo_arc(c, x, y, r - .5, 0, 2 * G_PI);
        cairo_set_line_width(c, 1);
        cairo_set_source_rgba(c, 1, 1, 1, front ? .28 : .10);
        cairo_stroke(c);
        if (!l->over)
            continue;
        cairo_set_source_rgba(c, tint[i][0] * .42, tint[i][1] * .30, tint[i][2] * .22, .95);
        cairo_set_line_width(c, 1.5);
        cairo_set_line_cap(c, CAIRO_LINE_CAP_ROUND);
        if (i == 0) {
            cairo_move_to(c, x - 2.5, y - 2.5); cairo_line_to(c, x + 2.5, y + 2.5);
            cairo_move_to(c, x + 2.5, y - 2.5); cairo_line_to(c, x - 2.5, y + 2.5);
        } else {
            cairo_move_to(c, x - 3, y); cairo_line_to(c, x + 3, y);
            if (i == 2) {
                cairo_move_to(c, x, y - 3); cairo_line_to(c, x, y + 3);
            }
        }
        cairo_stroke(c);
    }
    return TRUE;
}

static int light_at(GtkWidget *widget, double x, double y)
{
    double middle = gtk_widget_get_allocated_height(widget) / 2.0;

    for (int i = 0; i < 3; i++)
        if (hypot(x - (LIGHT / 2.0 + i * STEP), y - middle) <= LIGHT / 2.0 + 2)
            return i;
    return -1;
}

static gboolean on_lights_event(GtkWidget *widget, GdkEvent *event, Lights *l)
{
    GtkWindow *window = GTK_WINDOW(l->window);

    switch (event->type) {
    case GDK_ENTER_NOTIFY: l->over = TRUE; break;
    case GDK_LEAVE_NOTIFY: l->over = FALSE; break;
    case GDK_BUTTON_PRESS:
        l->pressed = event->button.button == 1 ? light_at(widget, event->button.x, event->button.y) : -1;
        if (l->pressed < 0)
            return FALSE;       /* daneben: das Fenster ziehen */
        break;
    case GDK_BUTTON_RELEASE: {
        int hit = l->pressed;
        l->pressed = -1;
        gtk_widget_queue_draw(widget);
        if (hit < 0 || light_at(widget, event->button.x, event->button.y) != hit)
            return TRUE;
        if (hit == 0)
            gtk_window_close(window);
        else if (hit == 1)
            gtk_window_iconify(window);
        else if (gtk_window_is_maximized(window))
            gtk_window_unmaximize(window);
        else
            gtk_window_maximize(window);
        return TRUE;
    }
    default: return FALSE;
    }
    gtk_widget_queue_draw(widget);
    return TRUE;
}

GtkWidget *lights_new(GtkWidget *window)
{
    GtkWidget *widget = gtk_event_box_new(), *area = gtk_drawing_area_new();
    Lights *l = g_new0(Lights, 1);

    l->window = window;
    l->pressed = -1;
    gtk_event_box_set_visible_window(GTK_EVENT_BOX(widget), FALSE);
    gtk_container_add(GTK_CONTAINER(widget), area);
    gtk_widget_set_size_request(widget, 2 * STEP + LIGHT, 28);
    gtk_widget_set_valign(widget, GTK_ALIGN_CENTER);
    gtk_widget_add_events(widget, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK);
    g_object_set_data_full(G_OBJECT(widget), "lights", l, g_free);
    g_signal_connect(area, "draw", G_CALLBACK(on_draw_lights), l);
    g_signal_connect(widget, "event", G_CALLBACK(on_lights_event), l);
    g_signal_connect_swapped(window, "notify::is-active", G_CALLBACK(gtk_widget_queue_draw), area);
    return widget;
}
