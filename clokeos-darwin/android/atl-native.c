// atl-native: native Teile der Zusätze für Android-Apps (Gegenstück zu android/api/src/android/atl/ClokeNative.java): mehrzeiliges
// Textfeld (GtkTextView; ATL hat nur einzeilige), Scrollen aus dem Programm heraus, Liste der Zeichensätze, Zustand für onCreate.
// Gehört zu libclokeos-atl.so, gebaut ohne GTK- und JNI-Header (android/build.sh).
#define NULL ((void *)0)
typedef void *P;
typedef unsigned guint;
typedef unsigned long gulong;
typedef int gboolean;
typedef struct { P p[14]; } GtkTextIter;   // 80 Byte in GTK 4; mit Reserve
struct native { const char *name, *sig; P fn; };
typedef const P *const *JNI;               // Zeiger auf die Tabelle der JNI-Funktionen (Nummern aus der JNI-Spezifikation)
#define J(nr, ret, ...) ((ret (*)(JNI, ##__VA_ARGS__))(*env)[nr])
#define GetObjectClass J(31, P, P)
#define NewGlobalRef J(21, P, P)
#define GetMethodID J(33, P, P, const char *, const char *)
#define CallVoidMethod ((void (*)(JNI, P, P, ...))(*env)[61])
#define CallVoidMethodV ((void (*)(JNI, P, P, __builtin_va_list))(*env)[62])
#define ExceptionCheck J(228, unsigned char)
#define ExceptionDescribe J(16, void)
#define ExceptionClear J(17, void)
#define GetArrayLength J(171, int, P)
#define NewByteArray J(176, P, int)
#define GetByteArrayRegion J(200, void, P, int, int, char *)
#define NewLocalRef J(25, P, P)
#define RegisterNatives J(215, int, P, const struct native *, int)
#define GetIntArrayRegion J(203, void, P, int, int, int *)
#define SetByteArrayRegion J(208, void, P, int, int, const char *)

extern P dlsym(P, const char *);
extern unsigned long strlen(const char *);
extern int snprintf(char *, unsigned long, const char *, ...);
extern P g_malloc(unsigned long), g_object_ref(P), g_object_get_data(P, const char *);
extern void g_free(P), g_object_set_data(P, const char *, P), g_object_unref(P);
extern gulong g_signal_connect_data(P, const char *, P, P, P, int);
extern P gtk_text_view_new(void), gtk_text_view_get_buffer(P), gtk_label_new(const char *), gtk_css_provider_new(void), gtk_widget_get_style_context(P);
extern void gtk_text_view_set_wrap_mode(P, int), gtk_text_view_set_accepts_tab(P, gboolean), gtk_text_view_set_editable(P, gboolean),
	gtk_text_view_set_cursor_visible(P, gboolean), gtk_text_view_add_overlay(P, P, int, int), gtk_text_view_scroll_mark_onscreen(P, P);
extern void gtk_text_buffer_set_text(P, const char *, int), gtk_text_buffer_get_bounds(P, P, P), gtk_text_buffer_get_iter_at_offset(P, P, int),
	gtk_text_buffer_select_range(P, P, P);
extern char *gtk_text_buffer_get_text(P, P, P, gboolean);
extern P gtk_text_buffer_get_insert(P);
extern int gtk_text_buffer_get_char_count(P), gtk_text_iter_get_offset(P);
extern gboolean gtk_text_buffer_get_selection_bounds(P, P, P);
extern void gtk_text_buffer_get_iter_at_mark(P, P, P);
typedef struct { int x, y, width, height; } GdkRectangle;
extern gboolean gtk_text_view_get_iter_at_location(P, P, int, int);
extern void gtk_text_view_get_iter_location(P, P, GdkRectangle *);
extern P gtk_scrolled_window_new(void), gtk_viewport_new(P, P), gtk_scrolled_window_get_child(P), gtk_scrolled_window_get_hadjustment(P),
	gtk_scrolled_window_get_vadjustment(P), gtk_widget_get_parent(P);
extern void gtk_scrolled_window_set_child(P, P), gtk_scrolled_window_set_policy(P, int, int), gtk_viewport_set_child(P, P),
	gtk_adjustment_set_value(P, double);
extern double gtk_adjustment_get_value(P);
extern P gtk_widget_create_pango_layout(P, const char *), gtk_button_get_child(P);
extern void pango_layout_set_width(P, int), pango_layout_set_wrap(P, int), pango_layout_get_pixel_size(P, int *, int *), gtk_widget_set_halign(P, int);
extern gboolean gtk_widget_grab_focus(P);
extern void gtk_widget_add_css_class(P, const char *), gtk_widget_remove_css_class(P, const char *);
extern P gtk_text_buffer_get_tag_table(P), gtk_text_tag_table_lookup(P, const char *), gtk_text_buffer_create_tag(P, const char *, const char *, ...);
extern void gtk_text_buffer_remove_all_tags(P, P, P), gtk_text_buffer_apply_tag(P, P, P, P);
extern void gtk_widget_insert_before(P, P, P), gtk_popover_set_pointing_to(P, const GdkRectangle *), gtk_popover_present(P), gtk_popover_popup(P);
extern void gtk_label_set_text(P, const char *), gtk_widget_set_visible(P, gboolean), gtk_widget_set_opacity(P, double), gtk_widget_set_can_target(P, gboolean),
	gtk_css_provider_load_from_string(P, const char *), gtk_style_context_add_provider(P, P, guint), gtk_style_context_remove_provider(P, P);

// Funktionen aus ATLs nativer Bibliothek; sie ist mit RTLD_LOCAL geladen, darum über ihren Namen
extern P dlopen(const char *, int);
static P atl(const char *name)
{
	static P lib;
	if (!lib) lib = dlopen("/usr/lib/java/dex/android_translation_layer/natives/libtranslation_layer_main.so", 1);
	return lib ? dlsym(lib, name) : NULL;
}

struct field { P listener, changed, hint; gboolean quiet; };

static struct field *of(long w) { return g_object_get_data((P)w, "clokeos-field"); }

static void update_hint(long w)
{
	struct field *f = of(w);
	if (f->hint) gtk_widget_set_visible(f->hint, gtk_text_buffer_get_char_count(gtk_text_view_get_buffer((P)w)) == 0);
}

static void on_changed(P buffer, P view)
{
	(void)buffer;
	struct field *f = of((long)view);
	update_hint((long)view);
	JNI env = ((JNI (*)(void))atl("get_jni_env"))();
	CallVoidMethod(env, f->listener, f->changed);
	if (ExceptionCheck(env)) { ExceptionDescribe(env); ExceptionClear(env); }
}

long Java_android_atl_ClokeNative_create(JNI env, P cls, P view, P listener)
{
	(void)cls;
	P wrapper = g_object_ref(((P (*)(void))atl("wrapper_widget_new"))()), text = gtk_text_view_new();
	struct field *f = g_malloc(sizeof *f);
	f->listener = NewGlobalRef(env, listener);
	f->changed = GetMethodID(env, GetObjectClass(env, listener), "textChanged", "()V");
	f->hint = NULL;
	g_object_set_data(text, "clokeos-field", f);
	gtk_text_view_set_wrap_mode(text, 3);   // GTK_WRAP_WORD_CHAR
	((void (*)(P, P))atl("wrapper_widget_set_child"))(wrapper, text);
	((void (*)(P, JNI, P))atl("wrapper_widget_set_jobject"))(wrapper, env, view);
	((void (*)(P))atl("wrapper_widget_register_invalidation_listener"))(wrapper);
	g_signal_connect_data(gtk_text_view_get_buffer(text), "changed", on_changed, text, NULL, 0);
	return (long)text;
}

static char *utf8(JNI env, P bytes)
{
	int n = GetArrayLength(env, bytes);
	char *s = g_malloc((unsigned long)n + 1);
	GetByteArrayRegion(env, bytes, 0, n, s);
	s[n] = 0;
	return s;
}

P Java_android_atl_ClokeNative_nativeText(JNI env, P cls, long w)
{
	(void)cls;
	GtkTextIter a, b;
	P buf = gtk_text_view_get_buffer((P)w);
	gtk_text_buffer_get_bounds(buf, &a, &b);
	char *s = gtk_text_buffer_get_text(buf, &a, &b, 1);
	int n = (int)strlen(s);
	P r = NewByteArray(env, n);
	SetByteArrayRegion(env, r, 0, n, s);
	g_free(s);
	return r;
}

void Java_android_atl_ClokeNative_nativeSetText(JNI env, P cls, long w, P bytes)
{
	(void)cls;
	char *s = utf8(env, bytes);
	gtk_text_buffer_set_text(gtk_text_view_get_buffer((P)w), s, -1);
	g_free(s);
}

void Java_android_atl_ClokeNative_nativeHint(JNI env, P cls, long w, P bytes)
{
	(void)cls;
	struct field *f = of(w);
	char *s = utf8(env, bytes);
	if (!f->hint) {
		f->hint = gtk_label_new(NULL);
		gtk_widget_set_opacity(f->hint, .5);
		gtk_widget_set_can_target(f->hint, 0);
		gtk_text_view_add_overlay((P)w, f->hint, 0, 0);
	}
	gtk_label_set_text(f->hint, s);
	g_free(s);
	update_hint(w);
}

void Java_android_atl_ClokeNative_select(JNI env, P cls, long w, int start, int end)
{
	(void)env, (void)cls;
	GtkTextIter a, b;
	P buf = gtk_text_view_get_buffer((P)w);
	gtk_text_buffer_get_iter_at_offset(buf, &a, start);
	gtk_text_buffer_get_iter_at_offset(buf, &b, end);
	gtk_text_buffer_select_range(buf, &b, &a);   // Schreibmarke ans Ende
	gtk_text_view_scroll_mark_onscreen((P)w, gtk_text_buffer_get_insert(buf));
}

long Java_android_atl_ClokeNative_selection(JNI env, P cls, long w)
{
	(void)env, (void)cls;
	GtkTextIter a, b;
	P buf = gtk_text_view_get_buffer((P)w);
	if (!gtk_text_buffer_get_selection_bounds(buf, &a, &b)) {
		gtk_text_buffer_get_iter_at_mark(buf, &a, gtk_text_buffer_get_insert(buf));
		b = a;
	}
	return (long)gtk_text_iter_get_offset(&a) << 32 | gtk_text_iter_get_offset(&b);
}

void Java_android_atl_ClokeNative_style(JNI env, P cls, long w, int px, unsigned char mono, int color, unsigned char has_color, unsigned char underline)
{
	(void)env, (void)cls;
	char col[64] = "", css[500];
	if (has_color) snprintf(col, sizeof col, "color:#%06x%02x;caret-color:#%06x;", color & 0xffffff, (unsigned)color >> 24, color & 0xffffff);
	snprintf(css, sizeof css, "textview,textview text{background:none;%sfont-size:%dpx;%s}textview{%s}", col, px, mono ? "font-family:monospace;" : "",
		underline ? "padding:4px 0;box-shadow:inset 0 -1px alpha(currentColor,.45);" : "");
	P ctx = gtk_widget_get_style_context((P)w), old = g_object_get_data((P)w, "clokeos-style"), css_new = gtk_css_provider_new();
	if (old) { gtk_style_context_remove_provider(ctx, old); g_object_unref(old); }
	gtk_css_provider_load_from_string(css_new, css);
	gtk_style_context_add_provider(ctx, css_new, 700);
	g_object_set_data((P)w, "clokeos-style", css_new);
}

int Java_android_atl_ClokeNative_textHeight(JNI env, P cls, long w, int width)
{
	(void)env, (void)cls;
	GtkTextIter a, b;
	int h;
	P buf = gtk_text_view_get_buffer((P)w);
	gtk_text_buffer_get_iter_at_offset(buf, &a, 0);
	gtk_text_buffer_get_iter_at_offset(buf, &b, 4000);   // mehr füllt jedes Fenster
	char *s = gtk_text_buffer_get_text(buf, &a, &b, 1);
	P l = gtk_widget_create_pango_layout((P)w, s);
	if (width > 0) { pango_layout_set_width(l, width * 1024); pango_layout_set_wrap(l, 2); }
	pango_layout_get_pixel_size(l, NULL, &h);
	g_object_unref(l);
	g_free(s);
	return h;
}

void Java_android_atl_ClokeNative_focus(JNI env, P cls, long w)
{
	(void)env, (void)cls;
	gtk_widget_grab_focus((P)w);
}

void Java_android_atl_ClokeNative_colors(JNI env, P cls, long w, P marks, int count)
{
	(void)cls;
	GtkTextIter a, b;
	P buf = gtk_text_view_get_buffer((P)w), table = gtk_text_buffer_get_tag_table(buf);
	gtk_text_buffer_get_bounds(buf, &a, &b);
	gtk_text_buffer_remove_all_tags(buf, &a, &b);
	for (int i = 0; i < count; i++) {
		int m[4];
		char name[16];
		GetIntArrayRegion(env, marks, i * 4, 4, m);
		snprintf(name, sizeof name, "%c%08x", m[2] ? 'b' : 'f', (unsigned)m[3]);
		P tag = gtk_text_tag_table_lookup(table, name);
		if (!tag) {
			unsigned c = (unsigned)m[3];
			float rgba[4] = { (float)(c >> 16 & 255) / 255, (float)(c >> 8 & 255) / 255, (float)(c & 255) / 255, (float)(c >> 24) / 255 };   // GdkRGBA
			tag = gtk_text_buffer_create_tag(buf, name, m[2] ? "background-rgba" : "foreground-rgba", rgba, NULL);
		}
		gtk_text_buffer_get_iter_at_offset(buf, &a, m[0]);
		gtk_text_buffer_get_iter_at_offset(buf, &b, m[1]);
		gtk_text_buffer_apply_tag(buf, tag, &a, &b);
	}
}

void Java_android_atl_ClokeNative_nativeDark(JNI env, P cls, long w, unsigned char on)
{
	(void)env, (void)cls;
	(on ? gtk_widget_add_css_class : gtk_widget_remove_css_class)((P)w, "cloke-dark");   // Regeln in atl-window.c
}

extern unsigned long gtk_label_get_type(void);
extern gboolean g_type_check_instance_is_a(P, unsigned long);
extern P gtk_widget_get_last_child(P), gtk_widget_get_prev_sibling(P);
extern void gtk_label_set_wrap(P, gboolean), gtk_label_set_lines(P, int), gtk_label_set_ellipsize(P, int), gtk_label_set_single_line_mode(P, gboolean);
void Java_android_atl_ClokeNative_lines(JNI env, P cls, long w, int max, unsigned char single, int cut)
{
	(void)env, (void)cls;
	// TextView ist eine Box mit einem Label, daneben höchstens Bilder; Knöpfe und Textfelder sind anders gebaut und bleiben, wie sie sind
	P l = gtk_widget_get_last_child((P)w);
	while (l && !g_type_check_instance_is_a(l, gtk_label_get_type())) l = gtk_widget_get_prev_sibling(l);
	if (!l) return;
	gtk_label_set_wrap(l, !single);
	gtk_label_set_single_line_mode(l, single);
	gtk_label_set_ellipsize(l, max > 0 ? cut : 0);
	gtk_label_set_lines(l, max > 0 && !single ? max : -1);
}

extern P gdk_pixbuf_get_from_texture(P);
extern gboolean gdk_pixbuf_save_to_bufferv(P, char **, unsigned long *, const char *, char **, char **, P *);
extern void g_object_unref(P), g_free(P), g_clear_error(P *);
P Java_android_atl_ClokeNative_jpeg(JNI env, P cls, long texture, int quality)
{
	(void)cls;
	P pixbuf = texture ? gdk_pixbuf_get_from_texture((P)texture) : 0, error = 0, result = 0;
	if (!pixbuf) return 0;
	quality = quality < 0 ? 0 : quality > 100 ? 100 : quality;
	char num[4] = {(char)('0' + quality / 100), (char)('0' + quality / 10 % 10), (char)('0' + quality % 10), 0}, *data = 0;
	char *keys[] = {"quality", 0}, *values[] = {num, 0};
	unsigned long size = 0;
	if (gdk_pixbuf_save_to_bufferv(pixbuf, &data, &size, "jpeg", keys, values, &error) && (result = J(176, P, int)(env, (int)size)))   // NewByteArray
		J(208, void, P, int, int, const char *)(env, result, 0, (int)size, data);   // SetByteArrayRegion
	g_clear_error(&error);
	g_free(data);
	g_object_unref(pixbuf);
	return result;
}

void Java_android_atl_ClokeNative_centerButton(JNI env, P cls, long w)
{
	(void)env, (void)cls;
	P box = gtk_button_get_child((P)w);
	if (box) gtk_widget_set_halign(box, 3);
}

void Java_android_atl_ClokeNative_editable(JNI env, P cls, long w, unsigned char on)
{
	(void)env, (void)cls;
	gtk_text_view_set_editable((P)w, on);
	gtk_text_view_set_cursor_visible((P)w, on);
}

void Java_android_atl_ClokeNative_wrap(JNI env, P cls, long w, unsigned char on)
{
	(void)env, (void)cls;
	gtk_text_view_set_wrap_mode((P)w, on ? 3 : 0);
}

// Stelle im Text an einem Punkt und Lage einer Stelle (oben << 32 | Höhe), in den Koordinaten des Feldes
int Java_android_atl_ClokeNative_offsetAt(JNI env, P cls, long w, int x, int y)
{
	(void)env, (void)cls;
	GtkTextIter i;
	gtk_text_view_get_iter_at_location((P)w, &i, x, y);
	return gtk_text_iter_get_offset(&i);
}

long Java_android_atl_ClokeNative_place(JNI env, P cls, long w, int offset)
{
	(void)env, (void)cls;
	GtkTextIter i;
	GdkRectangle r;
	gtk_text_buffer_get_iter_at_offset(gtk_text_view_get_buffer((P)w), &i, offset);
	gtk_text_view_get_iter_location((P)w, &i, &r);
	return (long)r.y << 32 | r.height;
}

// --- Scrollen: w ist immer ein GtkScrolledWindow

struct scroller { P listener, scrolled, h, v; };

static void on_scrolled(P adjustment, struct scroller *c)
{
	(void)adjustment;
	JNI env = ((JNI (*)(void))atl("get_jni_env"))();
	CallVoidMethod(env, c->listener, c->scrolled, (int)gtk_adjustment_get_value(c->h), (int)gtk_adjustment_get_value(c->v));
	if (ExceptionCheck(env)) { ExceptionDescribe(env); ExceptionClear(env); }
}

// ATLs HorizontalScrollView scrollt nicht
long Java_android_atl_ClokeNative_horizontalScroller(JNI env, P cls)
{
	(void)env, (void)cls;
	P wrapper = g_object_ref(((P (*)(void))atl("wrapper_widget_new"))()), w = gtk_scrolled_window_new(), port = gtk_viewport_new(NULL, NULL);
	gtk_scrolled_window_set_policy(w, 1, 2);   // waagerecht bei Bedarf, senkrecht nie
	gtk_scrolled_window_set_child(w, port);
	((void (*)(P, P))atl("wrapper_widget_set_child"))(wrapper, w);
	return (long)w;
}

void Java_android_atl_ClokeNative_scrollerChild(JNI env, P cls, long w, long child)
{
	(void)env, (void)cls;
	gtk_viewport_set_child(gtk_scrolled_window_get_child((P)w), child ? gtk_widget_get_parent((P)child) : NULL);
}

void Java_android_atl_ClokeNative_watchScroll(JNI env, P cls, long w, P listener)
{
	(void)cls;
	struct scroller *c = g_malloc(sizeof *c);
	c->listener = NewGlobalRef(env, listener);
	c->scrolled = GetMethodID(env, GetObjectClass(env, listener), "scrolled", "(II)V");
	c->h = gtk_scrolled_window_get_hadjustment((P)w);
	c->v = gtk_scrolled_window_get_vadjustment((P)w);
	g_signal_connect_data(c->h, "value-changed", on_scrolled, c, NULL, 0);
	g_signal_connect_data(c->v, "value-changed", on_scrolled, c, NULL, 0);
}

void Java_android_atl_ClokeNative_scrollTo(JNI env, P cls, long w, int x, int y)
{
	(void)env, (void)cls;
	gtk_adjustment_set_value(gtk_scrolled_window_get_hadjustment((P)w), x);
	gtk_adjustment_set_value(gtk_scrolled_window_get_vadjustment((P)w), y);
}

// Menü an einem Ausschnitt der Ansicht zeigen, etwa rechts an der Aktionsleiste
void Java_android_atl_ClokeNative_showPopover(JNI env, P cls, long popover, long anchor, int x, int y, int w, int h)
{
	(void)env, (void)cls;
	GdkRectangle r = { x, y, w, h };
	gtk_widget_insert_before((P)popover, gtk_widget_get_parent((P)anchor), NULL);
	gtk_popover_set_pointing_to((P)popover, &r);
	gtk_popover_present((P)popover);
	gtk_popover_popup((P)popover);
}

// Ersatz für libcore.icu.NativeConverter.getAvailableCharsetNames (ClokeNative.fixCharsets)
static P charset_names;
static P get_charset_names(JNI env, P cls) { (void)cls; return NewLocalRef(env, charset_names); }

void Java_android_atl_ClokeNative_nativeCharsets(JNI env, P cls, P converter, P names)
{
	(void)cls;
	struct native m = { "getAvailableCharsetNames", "()[Ljava/lang/String;", get_charset_names };
	charset_names = NewGlobalRef(env, names);
	RegisterNatives(env, converter, &m, 1);
}

// ATL ruft onCreate immer mit null. Damit eine App nach recreate() ihren Zustand wiederbekommt, liegt für diesen einen Aufruf eine
// Tabelle der JNI-Funktionen bereit, in der CallVoidMethod den Zustand einsetzt.
static P jni_table[256], on_create, saved_state;
static const P *jni_real;

static void create_with_state(JNI env, P obj, P method, ...)
{
	if (method == on_create && saved_state) {
		P state = saved_state;
		saved_state = NULL;
		*(const P **)env = jni_real;
		CallVoidMethod(env, obj, method, state);
		return;
	}
	__builtin_va_list a;
	__builtin_va_start(a, method);
	CallVoidMethodV(env, obj, method, a);
	__builtin_va_end(a);
}

void Java_android_atl_ClokeNative_startActivity(JNI env, P cls, P activity_class, P activity, P state)
{
	(void)cls;
	void (*start)(JNI, P, P) = atl("Java_android_app_Activity_nativeStartActivity");
	on_create = GetMethodID(env, activity_class, "onCreate", "(Landroid/os/Bundle;)V");
	saved_state = state;
	jni_real = *env;
	for (int i = 0; i < 233; i++) jni_table[i] = jni_real[i];   // JNI 1.6 hat 233 Einträge
	jni_table[61] = create_with_state;
	*(const P **)env = jni_table;
	start(env, activity_class, activity);
	*(const P **)env = jni_real;
	saved_state = NULL;
}
