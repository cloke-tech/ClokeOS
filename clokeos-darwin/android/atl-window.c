// atl-window: Vorlade-Bibliothek (LD_PRELOAD) für den Android Translation Layer. Sie gibt dem GTK-Fenster einer
// Android-App das Aussehen von ClokeOS, ohne ATL zu ändern (docs/android-apps.md):
//   - statt GTKs Kopfleiste ein 32 px hoher Streifen in der Farbe am oberen Rand der App, ohne Trennlinie, links die
//     Ampel, daneben der Zurück-Pfeil, solange die App "Zurück" annimmt (Ecken und Schatten zeichnet neuswc). Die Ampel
//     erscheint erst, wenn die Maus in ihrer Nähe ist oder auf sie zusteuert
//   - Esc wirkt wie Androids Zurück-Taste
//   - das Fenster passt auf den Bildschirm
//   - Hell/Dunkel folgt ClokeOS (AppleInterfaceStyle), auch während die App läuft
// Gebaut wird ohne GTK-Header mit clang und ld.lld auf dem Mac (android/build.sh), darum die Deklarationen von Hand.
typedef __SIZE_TYPE__ size_t;
#define NULL ((void *)0)
typedef int gboolean;
typedef unsigned guint;
typedef unsigned long gulong;
typedef void *P;
typedef struct { int x, y, width, height; } GdkRectangle;
typedef struct { float x, y, w, h; } graphene_rect_t;

#define RTLD_NEXT ((void *)-1l)
extern void *dlsym(void *, const char *);
extern char *getenv(const char *);
extern int unsetenv(const char *);
extern int open(const char *, int, ...), close(int), snprintf(char *, size_t, const char *, ...), strcmp(const char *, const char *);
extern long read(int, void *, size_t);
extern void *memmem(const void *, size_t, const void *, size_t);

extern gulong g_signal_connect_data(P, const char *, P, P, P, int);
extern void g_signal_emit_by_name(P, const char *, ...), g_object_unref(P), g_free(P);
extern P g_object_ref(P);
extern guint g_timeout_add(guint, P, P);
extern long g_get_monotonic_time(void);
extern P g_variant_new_uint32(guint), g_variant_ref_sink(P);
extern gulong gtk_widget_get_type(void), gtk_button_get_type(void);
extern gboolean g_type_check_instance_is_a(P, gulong);

extern P gtk_window_get_child(P), gtk_widget_get_first_child(P), gtk_widget_get_next_sibling(P), gtk_label_new(const char *);
extern void gtk_header_bar_set_title_widget(P, P), gtk_header_bar_set_decoration_layout(P, const char *);
extern void gtk_widget_add_css_class(P, const char *), gtk_widget_remove_css_class(P, const char *), gtk_widget_set_visible(P, gboolean);
extern gboolean gtk_widget_get_sensitive(P), gtk_widget_get_mapped(P);
extern int gtk_widget_get_width(P), gtk_widget_get_height(P);
extern P gtk_event_controller_key_new(void), gtk_event_controller_motion_new(void);
extern double sqrt(double);
extern void gtk_event_controller_set_propagation_phase(P, int), gtk_widget_add_controller(P, P);
extern P gtk_css_provider_new(void), gdk_display_get_default(void), gdk_display_get_monitors(P), g_list_model_get_item(P, guint);
extern void gtk_css_provider_load_from_string(P, const char *), gtk_style_context_add_provider_for_display(P, P, guint);
extern void gdk_monitor_get_geometry(P, GdkRectangle *);
extern P gtk_widget_paintable_new(P), gtk_snapshot_new(void), gtk_snapshot_free_to_node(P);
extern void gdk_paintable_snapshot(P, P, double, double), gsk_render_node_draw(P, P), gsk_render_node_unref(P);
extern P cairo_image_surface_create(int, int, int), cairo_create(P);
extern unsigned char *cairo_image_surface_get_data(P);
extern void cairo_destroy(P), cairo_surface_destroy(P), cairo_surface_flush(P), cairo_rectangle(P, double, double, double, double), cairo_clip(P);

// ATL startet ART immer mit -Xcheck:jni. Das prüft jeden JNI-Aufruf (Spiele werden zäh, das Log läuft voll) und bricht Apps bei
// Kleinigkeiten ab, die ein echtes Gerät hinnimmt. Die Option wird durch eine wirkungslose ersetzt; CLOKE_ANDROID_CHECKJNI=1 lässt sie.
struct vm_option { const char *str; void *extra; };
struct vm_args { int version, n; struct vm_option *opt; unsigned char ignore; };
int JNI_CreateJavaVM(P vm, P env, struct vm_args *a)
{
	int (*next)(P, P, P) = dlsym(RTLD_NEXT, "JNI_CreateJavaVM");
	for (int i = 0; i < a->n && !getenv("CLOKE_ANDROID_CHECKJNI"); i++)
		if (a->opt[i].str && !strcmp(a->opt[i].str, "-Xcheck:jni")) a->opt[i].str = "-Dclokeos=1";
	return next(vm, env, a);
}
// ATL sucht seine Klassen neben der Bibliothek, aus der JNI_CreateJavaVM stammt: das muss libart bleiben, nicht diese hier
int dladdr(const void *addr, void *info)
{
	int (*next)(const void *, P) = dlsym(RTLD_NEXT, "dladdr");
	return next(addr == (void *)JNI_CreateJavaVM ? dlsym(RTLD_NEXT, "JNI_CreateJavaVM") : addr, info);
}

// neuswc schickt nach wl_pointer.leave kein frame, und GTK wertet das Verlassen erst mit frame aus: die Maus gälte weiter als im
// Fenster. Hier folgt auf jedes leave ein frame; kommt später noch eins vom Compositor, ist es leer und schadet nicht.
struct pointer_listener { P enter; void (*leave)(P, P, guint, P); P motion, button, axis; void (*frame)(P, P); P rest[5]; };
extern const char *wl_proxy_get_class(P);
extern guint wl_proxy_get_version(P);
static const struct pointer_listener *gtk_pointer;
static struct pointer_listener own_pointer;
static void pointer_leave(P data, P pointer, guint serial, P surface)
{
	gtk_pointer->leave(data, pointer, serial, surface);
	if (gtk_pointer->frame && wl_proxy_get_version(pointer) >= 5) gtk_pointer->frame(data, pointer);
}
int wl_proxy_add_listener(P proxy, void (**impl)(void), P data)
{
	int (*next)(P, P, P) = dlsym(RTLD_NEXT, "wl_proxy_add_listener");
	if (proxy && impl && !strcmp(wl_proxy_get_class(proxy), "wl_pointer") && (!gtk_pointer || gtk_pointer == (P)impl)) {
		gtk_pointer = (P)impl;
		own_pointer = *gtk_pointer;
		own_pointer.leave = pointer_leave;
		return next(proxy, &own_pointer, data);
	}
	return next(proxy, impl, data);
}

// Klänge von Spielen (SoundPool): ATL öffnet beim Laden für jede Datei sofort eine eigene Wiedergabe, und das aus dem Ladethread der
// App. GTK verträgt das nicht (Abstürze), und Dutzende offene Tonausgänge bremsen. Hier merkt sich das Laden nur den Pfad; geöffnet
// und abgespielt wird im Hauptthread. Der MediaPlayer von ATL nutzt dieselben GTK-Funktionen und bleibt, wie er ist.
extern P g_object_new(gulong, const char *, ...), g_object_get_data(P, const char *);
extern void g_object_set_data(P, const char *, P);
extern guint g_idle_add(gboolean (*)(P), P);
extern char *g_strdup(const char *), *strstr(const char *, const char *);
extern gboolean gtk_media_stream_get_playing(P);
extern void gtk_media_stream_seek(P, long);
#define G_TYPE_OBJECT (20UL << 2)
#define SOUND "clokeos-sound"          // Pfad am Platzhalter
P gtk_media_file_new_for_filename(const char *path)
{
	P (*next)(const char *) = dlsym(RTLD_NEXT, "gtk_media_file_new_for_filename");
	struct { const char *file; P base; const char *sym; P at; } from = {0};
	if (!path || !dladdr(__builtin_return_address(0), &from) || !from.sym || !strstr(from.sym, "SoundPool")) return next(path);
	P s = g_object_new(G_TYPE_OBJECT, NULL);
	g_object_set_data(s, SOUND, g_strdup(path));
	return s;
}
static gboolean sound_play(P s)
{
	void (*play)(P) = dlsym(RTLD_NEXT, "gtk_media_stream_play");
	P (*open_file)(const char *) = dlsym(RTLD_NEXT, "gtk_media_file_new_for_filename");
	P stream = g_object_get_data(s, "stream");
	if (!stream) g_object_set_data(s, "stream", stream = open_file(g_object_get_data(s, SOUND)));
	else if (gtk_media_stream_get_playing(stream)) gtk_media_stream_seek(stream, 0);
	play(stream);
	return 0;
}
void gtk_media_stream_play(P stream)
{
	void (*next)(P) = dlsym(RTLD_NEXT, "gtk_media_stream_play");
	if (stream && g_object_get_data(stream, SOUND)) g_idle_add(sound_play, stream);
	else next(stream);
}
void gtk_media_stream_set_muted(P stream, gboolean muted)
{
	void (*next)(P, gboolean) = dlsym(RTLD_NEXT, "gtk_media_stream_set_muted");
	if (!stream || !g_object_get_data(stream, SOUND)) next(stream, muted);
}

// Nur ATL selbst: Kindprozesse (GTKs Bildlader, sh) kennen kein GTK und würden an den offenen Symbolen scheitern
__attribute__((constructor)) static void alone(void) { unsetenv("LD_PRELOAD"); }

static P win, bar, back, colors, stack_paintable, stack_of;
static unsigned last_rgb = 1u << 31;

static const char CSS[] =
	"window.cloke-android, window.cloke-android.csd { border-radius: 0; box-shadow: none; margin: 0; }"
	"window.cloke-android > headerbar { min-height: 32px; padding: 0; border: none; box-shadow: none; border-radius: 0; background-image: none; transition: background-color 150ms; }"
	"window.cloke-android > headerbar > windowhandle > box { padding: 0; min-height: 32px; }"
	"window.cloke-android windowcontrols { margin: 0 8px 0 12px; border-spacing: 0; opacity: 0; transition: opacity 220ms 300ms; }"
	"window.cloke-lights windowcontrols { opacity: 1; transition: opacity 120ms; }"
	"window.cloke-android windowcontrols > button { min-width: 12px; min-height: 12px; padding: 0; margin: 10px 8px 10px 0; border: none;"
	"  border-radius: 50%; box-shadow: inset 0 0 0 0.5px rgba(0,0,0,.18); outline: none; background-image: none; }"
	"window.cloke-android windowcontrols > button > image { -gtk-icon-size: 9px; min-width: 12px; min-height: 12px; padding: 0; margin: 0; background: none; box-shadow: none; color: transparent; }"
	"window.cloke-android windowcontrols:hover > button > image { color: rgba(0,0,0,.55); }"
	"window.cloke-android windowcontrols > button.close { background-color: #ff5f57; }"
	"window.cloke-android windowcontrols > button.minimize { background-color: #febc2e; }"
	"window.cloke-android windowcontrols > button.maximize { background-color: #28c840; }"
	"window.cloke-android:backdrop windowcontrols:not(:hover) > button { background-color: rgba(128,128,128,.38); }"
	// Apps mit dunklem Design auf einem hellen Schreibtisch (ClokeNative.followTheme)
	".cloke-dark button:not(.ATL-no-border):not(.flat) { background: rgba(255,255,255,.12); color: #fff; border-color: rgba(255,255,255,.18); text-shadow: none; box-shadow: none; }"
	".cloke-dark button:not(.ATL-no-border):not(.flat):hover { background: rgba(255,255,255,.18); }"
	".cloke-dark popover > contents, .cloke-dark popover > arrow { background: #2c2c2e; color: #fff; border-color: rgba(255,255,255,.18); }"
	".cloke-dark popover modelbutton { color: #fff; }"
	".cloke-dark popover modelbutton:hover, .cloke-dark popover modelbutton:selected { background: rgba(255,255,255,.14); }"
	"window.cloke-android .cloke-back { min-width: 24px; min-height: 22px; padding: 0; margin: 5px 0; border: none; border-radius: 6px; background: none; box-shadow: none; }"
	"window.cloke-android .cloke-back:hover { background-color: alpha(currentColor, .12); }";

static void add_css(P provider, guint prio) { gtk_style_context_add_provider_for_display(gdk_display_get_default(), provider, prio); }

// Häufigste Farbe am oberen Rand der App; -1, wenn noch nichts gezeichnet ist
static int top_color(void)
{
	P child = gtk_window_get_child(win);
	if (!child || !gtk_widget_get_mapped(child)) return -1;
	int w = gtk_widget_get_width(child), h = gtk_widget_get_height(child);
	if (w < 8 || h < 8) return -1;
	if (stack_of != child) {
		if (stack_paintable) g_object_unref(stack_paintable);
		stack_paintable = gtk_widget_paintable_new(child);
		stack_of = child;
	}
	P snap = gtk_snapshot_new();
	gdk_paintable_snapshot(stack_paintable, snap, w, h);
	P node = gtk_snapshot_free_to_node(snap);
	if (!node) return -1;
	P surf = cairo_image_surface_create(0, w, 8), cr = cairo_create(surf);   // ARGB32
	cairo_rectangle(cr, 0, 0, w, 8);
	cairo_clip(cr);
	gsk_render_node_draw(node, cr);
	cairo_destroy(cr);
	cairo_surface_flush(surf);
	const unsigned *px = (const unsigned *)cairo_image_surface_get_data(surf);
	struct { unsigned c; int n; } t[16] = {{0, 0}};
	int best = -1, bn = 0;
	for (int i = 0; px && i < 192; i++) {   // Zeilen 0, 3 und 7: ein Ladebalken oder eine Linie ganz oben soll nicht den Ausschlag geben
		static const int row[3] = {7, 3, 0};
		unsigned c = px[row[i / 64] * (long)w + (long)(i % 64) * (w - 1) / 63];
		if (c >> 24 < 250) continue;     // durchsichtig: hier zeigt die App den Fensterhintergrund
		c &= 0xffffff;
		for (int k = 0; k < 16; k++) {
			if (t[k].n && t[k].c != c) continue;
			t[k].c = c;
			if (++t[k].n > bn) { bn = t[k].n; best = (int)c; }
			break;
		}
	}
	cairo_surface_destroy(surf);
	gsk_render_node_unref(node);
	return best;
}

static void paint(void)
{
	int c = top_color();
	if (c < 0 || (unsigned)c == last_rgb) return;
	last_rgb = (unsigned)c;
	int r = c >> 16 & 255, g = c >> 8 & 255, b = c & 255;
	const char *ink = r * 299 + g * 587 + b * 114 > 150000 ? "rgba(0,0,0,.75)" : "rgba(255,255,255,.92)";
	char css[480];
	snprintf(css, sizeof css, "window.cloke-android > headerbar, window.cloke-android > headerbar:backdrop { background-color: rgb(%d,%d,%d); color: %s; }"
	    "window.cloke-android button.cloke-back, window.cloke-android button.cloke-back image { color: %s; }", r, g, b, ink, ink);
	gtk_css_provider_load_from_string(colors, css);
}

// ClokeOS merkt sich das dunkle Aussehen wie macOS in .GlobalPreferences (binär oder XML)
static int dark(void)
{
	static char buf[65536];
	char path[512];
	const char *h = getenv("HOME");
	snprintf(path, sizeof path, "%s/Library/Preferences/.GlobalPreferences.plist", h ? h : "");
	int fd = open(path, 0);
	if (fd < 0) return 0;
	long n = read(fd, buf, sizeof buf);
	close(fd);
	return n > 0 && memmem(buf, (size_t)n, "AppleInterfaceStyle", 19) && memmem(buf, (size_t)n, "Dark", 4);
}

static P portal;          // XdpSettings, an dem ATL auf Änderungen hört
static int was_dark = -1;
static P scheme(void) { return g_variant_ref_sink(g_variant_new_uint32(dark() ? 1 : 2)); }

// ATL fragt das Desktop-Portal nach "color-scheme"; ein Portal gibt es hier nicht, die Antwort kommt von ClokeOS
P xdp_settings_read_value(P self, const char *ns, const char *key, P cancel, P err)
{
	if (ns && key && !strcmp(ns, "org.freedesktop.appearance") && !strcmp(key, "color-scheme")) {
		portal = self;
		was_dark = dark();
		return scheme();
	}
	P (*next)(P, const char *, const char *, P, P) = dlsym(RTLD_NEXT, "xdp_settings_read_value");
	return next ? next(self, ns, key, cancel, err) : NULL;
}

static gboolean tick(P unused)
{
	static long slow_until;
	static int n;
	long t0 = g_get_monotonic_time();
	if (back) gtk_widget_set_visible(back, gtk_widget_get_sensitive(back));
	if (t0 > slow_until) {
		paint();
		long d = g_get_monotonic_time() - t0;
		if (d > 4000) slow_until = t0 + d * 100;   // höchstens 1 % der Zeit für die Farbe ausgeben
	}
	if (++n % 8 == 0 && portal) {
		int d = dark();
		if (d != was_dark) {
			was_dark = d;
			P v = scheme();
			g_signal_emit_by_name(portal, "changed", "org.freedesktop.appearance", "color-scheme", v);
		}
	}
	return 1;
}

static gboolean on_key(P ctl, guint key, guint code, guint state, P data)
{
	if (key != 0xff1b || state & (1 | 4 | 8 | 1u << 26 | 1u << 28) || !back || !gtk_widget_get_sensitive(back)) return 0;   // Esc ohne Zusatztasten
	g_signal_emit_by_name(back, "clicked");
	return 1;
}

// Ampel nur zeigen, wenn die Maus nah ist oder sich ungefähr auf sie zubewegt; Maße in Punkten ab der oberen linken Fensterecke
#define LIGHTS_X 38
#define LIGHTS_Y 16
#define NEAR 110       // so nah bleibt sie immer sichtbar
#define FAR 340        // ab hier zählt ein Zusteuern
#define STEP 14        // kürzere Wege sagen nichts über die Richtung
static int lights;
static double from_x, from_y, closest;
static double lights_dist(double x, double y) { x -= LIGHTS_X; y -= LIGHTS_Y; return sqrt(x * x + y * y); }
static void show_lights(int on)
{
	if (on == lights) return;
	lights = on;
	(on ? gtk_widget_add_css_class : gtk_widget_remove_css_class)(win, "cloke-lights");
}
static void on_motion(P ctl, double x, double y, P data)
{
	double d = lights_dist(x, y), was = lights_dist(from_x, from_y);
	double way = sqrt((x - from_x) * (x - from_x) + (y - from_y) * (y - from_y));
	if (d < NEAR) show_lights(1);
	else if (way >= STEP && d < FAR && was - d > way * .85) show_lights(1);   // höchstens gut 30 Grad daneben
	else if (lights && d > closest + 40) show_lights(0);
	if (!lights || d < closest) closest = d;
	if (way >= STEP) { from_x = x; from_y = y; }
}
static void on_enter(P ctl, double x, double y, P data)
{
	from_x = x; from_y = y;
	closest = lights_dist(x, y);
	if (closest < NEAR) show_lights(1);
}
static void on_leave(P ctl, P data) { show_lights(0); }

static P find_button(P w)
{
	if (g_type_check_instance_is_a(w, gtk_button_get_type())) return w;
	for (P c = gtk_widget_get_first_child(w); c; c = gtk_widget_get_next_sibling(c)) {
		P f = find_button(c);
		if (f) return f;
	}
	return NULL;
}

void gtk_window_set_titlebar(P window, P titlebar)
{
	void (*next)(P, P) = dlsym(RTLD_NEXT, "gtk_window_set_titlebar");
	if (win || !titlebar) { next(window, titlebar); return; }
	win = window;
	bar = titlebar;
	back = find_button(titlebar);          // vor set_decoration_layout: danach gäbe es auch die Ampelknöpfe
	gtk_header_bar_set_decoration_layout(titlebar, "close,minimize,maximize:");
	gtk_header_bar_set_title_widget(titlebar, gtk_label_new(""));   // der Name steht in Dock und Menüleiste
	if (back) { gtk_widget_add_css_class(back, "cloke-back"); gtk_widget_set_visible(back, 0); }
	gtk_widget_add_css_class(window, "cloke-android");
	P p = gtk_css_provider_new();
	gtk_css_provider_load_from_string(p, CSS);
	add_css(p, 900);                        // über Thema, Einstellungen und ATLs eigenem Stil
	colors = gtk_css_provider_new();
	add_css(colors, 901);
	P k = gtk_event_controller_key_new();
	gtk_event_controller_set_propagation_phase(k, 1);
	g_signal_connect_data(k, "key-pressed", on_key, NULL, NULL, 0);
	gtk_widget_add_controller(window, k);
	P m = gtk_event_controller_motion_new();
	gtk_event_controller_set_propagation_phase(m, 1);
	g_signal_connect_data(m, "motion", on_motion, NULL, NULL, 0);
	g_signal_connect_data(m, "enter", on_enter, NULL, NULL, 0);
	g_signal_connect_data(m, "leave", on_leave, NULL, NULL, 0);
	gtk_widget_add_controller(window, m);
	next(window, titlebar);
	g_timeout_add(250, tick, NULL);
}

// ATL öffnet immer in der verlangten Größe, auch wenn der Bildschirm kleiner ist (Menüleiste und Dock abgezogen)
void gtk_window_set_default_size(P window, int w, int h)
{
	void (*next)(P, int, int) = dlsym(RTLD_NEXT, "gtk_window_set_default_size");
	P list = gdk_display_get_monitors(gdk_display_get_default()), m = list ? g_list_model_get_item(list, 0) : NULL;
	if (m) {
		GdkRectangle g = {0, 0, 0, 0};
		gdk_monitor_get_geometry(m, &g);
		g_object_unref(m);
		if (g.height > 300 && h > g.height - 130) h = g.height - 130;
		if (g.width > 300 && w > g.width - 40) w = g.width - 40;
	}
	next(window, w, h);
}

// Dialoge richten sich nach ihrem Inhalt, auch wenn er später wächst; das macht GTK nur bei Fenstern fester Größe
extern P gtk_window_get_transient_for(P);
extern void gtk_window_set_resizable(P, gboolean);
void gtk_window_present(P window)
{
	void (*next)(P) = dlsym(RTLD_NEXT, "gtk_window_present");
	if (gtk_window_get_transient_for(window)) gtk_window_set_resizable(window, 0);
	next(window);
}
