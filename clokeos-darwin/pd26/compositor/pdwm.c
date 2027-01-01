/*
 * pdwm.c - the window manager half of PureDarwin's compositor.
 *
 * Copyright (c) 2026 The PureDarwin Project
 * ClokeOS changes (c) 2026 cloke-tech: focused window geometry for the menu bar (NT mode)
 *
 * SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause
 */

/*
 * swc splits a compositor in two: libswc drives hardware, input and surfaces,
 * and a manager decides policy. Policy lives here: AppKit owns window
 * geometry and draws its own frames, so windows float with no compositor
 * border, and no Super bindings are grabbed - Super is Command, and a
 * compositor Super+Q would eat every application's quit shortcut.
 */

#define _GNU_SOURCE
#include <dlfcn.h>
#include <execinfo.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <notify.h>
#include <fcntl.h>
#include <unistd.h>
#include <wayland-server.h>
#include <swc.h>

struct screen {
	struct swc_screen *swc;
	struct wl_list windows;
};

struct window {
	struct swc_window *swc;
	struct screen *screen;
	struct wl_list link;
	bool hidden;
	bool placed; // ClokeOS
};

static struct wl_display *display;
static struct screen *active_screen;
static struct window *focused_window;

static void look_again(void);

static void
focus(struct window *window)
{
	focused_window = window;
	swc_window_focus(window ? window->swc : NULL);
	look_again();
}

// a bar that reserves its space after windows are up pushes any window it covers down below it
// ClokeOS: nicht die, die den ganzen Bildschirm füllen; ein neues Symbol im Dock schob sie sonst unter die Menüleiste
static void
screen_usable_geometry_changed(void *data)
{
	struct screen *screen = data;
	struct swc_rectangle usable = screen->swc->usable_geometry, geom;
	struct window *window;

	wl_list_for_each(window, &screen->windows, link) {
		swc_window_get_geometry(window->swc, &geom);
		if (geom.y < usable.y && !swc_window_is_fullscreen(window->swc))
			swc_window_set_position(window->swc, geom.x, usable.y);
	}
}

static const struct swc_screen_handler screen_handler = {
    .usable_geometry_changed = &screen_usable_geometry_changed,
};

/* ClokeOS: die Menüleiste am Fenster (NT-Modus) nimmt nie den Fokus, sonst verlöre das Programm die Tastatur */
static bool
no_focus(struct window *window)
{
	const char *t = window ? window->swc->title : NULL;
	return t && (strcmp(t, "com.clokeos.ntstrip") == 0 || strncmp(t, "com.clokeos.nofocus", 19) == 0);
}

// the most recently focused shown window other than this one, the list keeps focus order
static struct window *
next_focus(struct window *window)
{
	struct window *other;

	if (!window->screen)
		return NULL;
	wl_list_for_each(other, &window->screen->windows, link) {
		if (other != window && !other->hidden && !no_focus(other))
			return other;
	}
	return NULL;
}

static void
focus_front(struct window *window)
{
	if (no_focus(window)) {
		swc_window_raise(window->swc);
		return;
	}
	// the list runs from the most recently focused, so the next window to hand focus to is found first
	if (window->screen) {
		wl_list_remove(&window->link);
		wl_list_insert(&window->screen->windows, &window->link);
	}
	swc_window_raise(window->swc);
	focus(window);
}

static void
window_destroy(void *data)
{
	struct window *window = data;

	// hand focus on so the desktop never ends up with no key window while windows remain
	if (focused_window == window)
		focus(next_focus(window));
	wl_list_remove(&window->link);
	free(window);
}

// AppKit hides a window by dropping its buffer, the keyboard must not stay on it
static void
window_unmapped(void *data)
{
	struct window *window = data;

	window->hidden = true;
	if (focused_window == window)
		focus(next_focus(window));
}

/* ClokeOS: GTK- und Linux-Programme können in Wayland nicht sagen, wo ihr Fenster hinsoll, und landeten alle in der Ecke unter der
 * Menüleiste. Beim ersten Erscheinen kommt es mittig, das nächste etwas versetzt, ein Dialog über sein Fenster. */
static void
place(struct window *window)
{
	struct swc_rectangle area, geom, over;
	struct window *other;
	int32_t x, y;
	int step = 0;

	if (window->placed || !window->screen || swc_window_places_itself(window->swc) ||
	    !swc_window_get_geometry(window->swc, &geom) || geom.width == 0)
		return;
	window->placed = true;
	area = window->screen->swc->usable_geometry;
	if (window->swc->parent && swc_window_get_geometry(window->swc->parent, &over) && over.width > 0) {
		x = over.x + ((int32_t)over.width - (int32_t)geom.width) / 2;
		y = over.y + ((int32_t)over.height - (int32_t)geom.height) / 3;
	} else {
		x = area.x + ((int32_t)area.width - (int32_t)geom.width) / 2;
		y = area.y + ((int32_t)area.height - (int32_t)geom.height) / 3;
	again:
		wl_list_for_each(other, &window->screen->windows, link) {
			if (other == window || other->hidden || step >= 6 || !swc_window_get_geometry(other->swc, &over))
				continue;
			if (abs(over.x - x) < 12 && abs(over.y - y) < 12) {
				x += 24;
				y += 24;
				step++;
				goto again;
			}
		}
	}
	if (x + (int32_t)geom.width > area.x + (int32_t)area.width)
		x = area.x + (int32_t)area.width - (int32_t)geom.width;
	if (y + (int32_t)geom.height > area.y + (int32_t)area.height)
		y = area.y + (int32_t)area.height - (int32_t)geom.height;
	swc_window_set_position(window->swc, x > area.x ? x : area.x, y > area.y ? y : area.y);
}

static void
window_mapped(void *data)
{
	struct window *window = data;
	bool was_hidden = window->hidden;

	place(window);
	window->hidden = false;
	if (was_hidden)
		focus_front(window);
}

/* ClokeOS: AppKit legt ein Fenster an und schickt seinen Namen erst danach. Sagt der, dass es keinen Fokus nimmt, geht die Tastatur
 * sofort dahin zurück, wo sie war. */
static void
window_title_changed(void *data)
{
	struct window *window = data;

	if (focused_window == window && no_focus(window))
		focus(next_focus(window));
}

static void
window_entered(void *data)
{
	focus_front(data);
}

static void
window_keep_floating(void *data)
{
	struct window *window = data;

	/* A move or resize must not promote the window back into a tiled
	 * layout: the application decides where its windows sit. */
	swc_window_set_stacked(window->swc);
}

static const struct swc_window_handler window_handler = {
    .destroy = &window_destroy,
    .title_changed = &window_title_changed,
    .entered = &window_entered,
    .move = &window_keep_floating,
    .resize = &window_keep_floating,
    .unmapped = &window_unmapped,
    .mapped = &window_mapped,
};

static void
new_screen(struct swc_screen *swc)
{
	struct screen *screen;

	screen = malloc(sizeof(*screen));
	if (!screen) {
		return;
	}
	screen->swc = swc;
	wl_list_init(&screen->windows);
	swc_screen_set_handler(swc, &screen_handler, screen);
	// new windows start on the first screen, the main display, the client then puts them where it wants
	if (!active_screen)
		active_screen = screen;
}

static void
new_window(struct swc_window *swc)
{
	struct window *window;

	window = malloc(sizeof(*window));
	if (!window) {
		return;
	}
	window->swc = swc;
	window->screen = active_screen;
	window->hidden = false;
	window->placed = false;

	swc_window_set_handler(swc, &window_handler, window);
	swc_window_set_stacked(swc);
	/* Zero width: the frame belongs to AppKit. */
	swc_window_set_border(swc, 0, 0, 0, 0);

	if (active_screen) {
		wl_list_insert(&active_screen->windows, &window->link);
	} else {
		wl_list_init(&window->link);
	}

	// start inside the usable area, below the menu bar's exclusive zone
	if (active_screen) {
		swc_window_set_position(swc, active_screen->swc->usable_geometry.x,
		                        active_screen->swc->usable_geometry.y);
	}

	swc_window_show(swc);
	if (!no_focus(window))
		focus(window);
}

static const struct swc_manager manager = {&new_screen, &new_window};

/* ClokeOS: wo das fokussierte Fenster liegt, für die Menüleiste im NT-Modus (Menüs am Fenster wie unter
 * Windows 11). AppKit-Programme kennen nur ihre eigenen Fenster, die Lage aller kennt nur der Compositor.
 * Über notify(3): com.clokeos.focus.geometry hält x, y, Breite, Höhe zu je 16 Bit (oben links, globale
 * Koordinaten), com.clokeos.focus.pid den Prozess des Fensters; nach einer Änderung wird
 * com.clokeos.focus.geometry gepostet. Ohne Fenster ist die Geometrie 0. Verglichen wird alle 100 ms, solange jemand
 * etwas tut, sonst jede Sekunde und bei dunklem Bild alle 5 s (swc_rest_interval, libswc/seat-darwin.c). */
extern int swc_rest_interval(void);
extern void (*swc_activity)(void);
extern void (*swc_unlocked)(pid_t login);
static int geometry_token = -1, pid_token = -1;
static uint64_t last_geometry = UINT64_MAX, last_pid = UINT64_MAX;
static struct wl_event_source *focus_timer;

/* ClokeOS: Klick auf ein laufendes Programm im Dock. PDs AppKit setzt nach "reopen" nur seinen eigenen Merker, Linux-Programme
 * (tux) kennen die Meldung nicht: alle Fenster des Programms hebt deshalb der Compositor, in ihrer Reihenfolge wie auf dem
 * Mac. X11-Fenster gehören alle xwayland-satellite, dort entscheidet die app_id (WM_CLASS). */
static bool
bundle_of(pid_t pid, char *out, size_t size, char *name, size_t name_size)
{
	static char buf[1 << 18];   // Argumente und Umgebung, der Aufruf scheitert bei zu kleinem Puffer nicht, kürzt aber
	int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
	size_t len = sizeof(buf) - 1;
	char *p, *end, *app;

	if (pid <= 0 || sysctl(mib, 3, buf, &len, NULL, 0) != 0 || len <= sizeof(int))
		return false;
	end = buf + len;
	*end = '\0';
	p = buf + sizeof(int);                 // argc, Programmpfad, Nullen, argv[0]
	p += strlen(p);
	while (p < end && !*p)
		p++;
	app = strstr(p, ".app/Contents/MacOS/");
	if (!app)
		return false;
	snprintf(out, size, "%.*s", (int)(app + 4 - p), p);
	snprintf(name, name_size, "%s", app + 20);
	return true;
}

// die Fenster des Programms, das zuletzt benutzte zuerst
static int
windows_of(pid_t pid, struct window **hits, int max, bool hidden)
{
	char app[1024], name[256], other[1024], unused[256], path[1100];
	struct window *window;
	bool linux_app = false;
	int n = 0;

	if (!active_screen || pid <= 0)
		return 0;
	if (bundle_of(pid, app, sizeof(app), name, sizeof(name))) {
		snprintf(path, sizeof(path), "%s/Contents/Resources/tux-command", app);
		linux_app = access(path, F_OK) == 0;
	}
	wl_list_for_each(window, &active_screen->windows, link) {
		const char *id = window->swc->app_id;
		pid_t owner = swc_window_get_pid(window->swc);

		if ((window->hidden && !hidden) || no_focus(window) || n == max)
			continue;
		if (owner == pid ||
		    (linux_app && ((id && strcasecmp(id, name) == 0) ||
		                   (bundle_of(owner, other, sizeof(other), unused, sizeof(unused)) && strcmp(other, app) == 0))))
			hits[n++] = window;
	}
	return n;
}

static void
raise_app(pid_t pid)
{
	struct window *hits[32];
	int n = windows_of(pid, hits, 32, false);

	// die Liste beginnt mit dem zuletzt benutzten Fenster, das soll auch wieder zuoberst liegen
	while (n > 0) {
		swc_window_show(hits[--n]->swc);   // holt auch ein minimiertes Fenster zurück (xdg_toplevel.set_minimized)
		focus_front(hits[n]);
	}
}

// entsperrt: das Anmeldefenster (eine Ebene über den Fenstern) verschwindet erst einen Augenblick später, die Tastatur gehört aber
// schon wieder dem Fenster von vorher, sonst fehlen die ersten getippten Zeichen
static void
unlocked(pid_t login)
{
	struct window *window = focused_window;

	if (!active_screen)
		return;
	if (!window || window->hidden || swc_window_get_pid(window->swc) == login) {
		wl_list_for_each(window, &active_screen->windows, link) {
			if (!window->hidden && !no_focus(window) && swc_window_get_pid(window->swc) != login)
				break;
		}
		if (&window->link == &active_screen->windows)
			return;
	}
	focus(window);
}

static int
reopen_posted(int fd, uint32_t mask, void *data)
{
	int token = *(int *)data;
	uint64_t pid = 0;
	char drain[64];

	(void)mask;
	if (read(fd, drain, sizeof(drain)) > 0 && notify_get_state(token, &pid) == NOTIFY_STATUS_OK)
		raise_app((pid_t)pid);
	return 0;
}

// "Beenden" im Menü eines Linux-Programms (tux/menu/tux-menubar.m): alle Fenster schließen wie mit dem roten Knopf, das Programm
// kann also nach dem Sichern fragen
static int
close_posted(int fd, uint32_t mask, void *data)
{
	int token = *(int *)data;
	uint64_t pid = 0;
	char drain[64];
	struct window *hits[32];

	(void)mask;
	if (read(fd, drain, sizeof(drain)) > 0 && notify_get_state(token, &pid) == NOTIFY_STATUS_OK)
		for (int n = windows_of((pid_t)pid, hits, 32, true); n > 0; n--)
			swc_window_close(hits[n - 1]->swc);
	return 0;
}

static void
listen_reopen(struct wl_event_loop *loop)
{
	static int fd, token, close_fd, close_token;

	if (notify_register_file_descriptor("org.puredarwin.appkit.reopen", &fd, 0, &token) != NOTIFY_STATUS_OK)
		return;
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	wl_event_loop_add_fd(loop, fd, WL_EVENT_READABLE, &reopen_posted, &token);
	if (notify_register_file_descriptor("com.clokeos.app.close", &close_fd, 0, &close_token) != NOTIFY_STATUS_OK)
		return;
	fcntl(close_fd, F_SETFD, FD_CLOEXEC);
	wl_event_loop_add_fd(loop, close_fd, WL_EVENT_READABLE, &close_posted, &close_token);
}

static int
publish_focus(void *data)
{
	uint64_t g = 0, pid = 0;

	if (geometry_token < 0 && notify_register_check("com.clokeos.focus.geometry", &geometry_token) != NOTIFY_STATUS_OK)
		geometry_token = -1;
	if (pid_token < 0 && notify_register_check("com.clokeos.focus.pid", &pid_token) != NOTIFY_STATUS_OK)
		pid_token = -1;
	/* Panels, Startmenü, Suche (ohne Titel) und die eigenen Leisten zählen nicht: die Menüs bleiben am letzten
	 * richtigen Fenster */
	if (focused_window && !focused_window->hidden &&
	    (!focused_window->swc->title || !focused_window->swc->title[0] || no_focus(focused_window))) {
		wl_event_source_timer_update(focus_timer, swc_rest_interval());
		return 0;
	}
	if (focused_window && !focused_window->hidden) {
		struct swc_rectangle r;
		if (swc_window_get_geometry(focused_window->swc, &r)) {
			g = (uint64_t)(uint16_t)r.x << 48 | (uint64_t)(uint16_t)r.y << 32 | (uint64_t)(uint16_t)r.width << 16 |
			    (uint64_t)(uint16_t)r.height;
			pid = (uint64_t)swc_window_get_pid(focused_window->swc);
		}
	}
	/* Farbe der Titelleiste (rechts oben, neben keinem Knopf): die Menüleiste im Fenster übernimmt sie */
	if (focused_window && !focused_window->hidden && g) {
		static int color_token = -1;
		static uint64_t last_color = UINT64_MAX;
		uint32_t argb = 0;
		if (color_token < 0 && notify_register_check("com.clokeos.focus.titlecolor", &color_token) != NOTIFY_STATUS_OK)
			color_token = -1;
		if (swc_window_sample(focused_window->swc, (int32_t)(g >> 16 & 0xffff) - 12, 14, &argb) && color_token >= 0 &&
		    argb != last_color) {
			notify_set_state(color_token, argb);
			last_color = argb;
			last_geometry = UINT64_MAX;   // die Menüleiste neu zeichnen lassen
		}
	}
	if ((g != last_geometry || pid != last_pid) && geometry_token >= 0 && pid_token >= 0) {
		notify_set_state(pid_token, pid);
		notify_set_state(geometry_token, g);
		notify_post("com.clokeos.focus.geometry");
		last_geometry = g, last_pid = pid;
	}
	wl_event_source_timer_update(focus_timer, swc_rest_interval());
	return 0;
}

static void
look_again(void)
{
	if (focus_timer)
		wl_event_source_timer_update(focus_timer, 20);
}

// the session log gets where the compositor died, the kernel alone only reports the signal
static void
crashed(int sig, siginfo_t *info, void *context)
{
	void *frames[48];
	int count = backtrace(frames, 48);
	ucontext_t *uc = context;
	Dl_info at;
	// glibc keeps the registers in an array, Darwin in the thread state
#if defined(__linux__) && defined(__x86_64__)
	void *pc = (void *)uc->uc_mcontext.gregs[REG_RIP];
#elif defined(__APPLE__) && defined(__x86_64__)
	void *pc = (void *)uc->uc_mcontext->__ss.__rip;
#elif defined(__APPLE__) && defined(__arm64__)
	void *pc = (void *)uc->uc_mcontext->__ss.__pc;
#else
	void *pc = NULL;
#endif

	fprintf(stderr, "neuswc: signal %d at %p, pc %p\n", sig, info->si_addr, pc);
	// the handler runs on its own stack, so walk the crashed thread's frame pointers
#if defined(__APPLE__) && defined(__x86_64__)
	void **fp = (void **)uc->uc_mcontext->__ss.__rbp;
#elif defined(__linux__) && defined(__x86_64__)
	void **fp = (void **)uc->uc_mcontext.gregs[REG_RBP];
#else
	void **fp = NULL;
#endif
	for (int i = 0; fp != NULL && i < 32; i++) {
		void *ret = fp[1];

		if (dladdr(ret, &at) && at.dli_sname != NULL)
			fprintf(stderr, "  fp%-2d %s + %ld\n", i, at.dli_sname, (long)((char *)ret - (char *)at.dli_saddr));
		else
			fprintf(stderr, "  fp%-2d %p\n", i, ret);
		if ((void **)fp[0] <= fp)
			break;
		fp = (void **)fp[0];
	}
	if (pc != NULL && dladdr(pc, &at) && at.dli_sname != NULL)
		fprintf(stderr, "  pc %s + %ld (%s)\n", at.dli_sname, (long)((char *)pc - (char *)at.dli_saddr), at.dli_fname);
	for (int i = 0; i < count; i++) {
		if (dladdr(frames[i], &at) && at.dli_sname != NULL)
			fprintf(stderr, "  %2d %s + %ld (%s)\n", i, at.dli_sname, (long)((char *)frames[i] - (char *)at.dli_saddr), at.dli_fname);
		else
			fprintf(stderr, "  %2d %p\n", i, frames[i]);
	}
	fflush(stderr);
	signal(sig, SIG_DFL);
	raise(sig);
}

// shutdown and logout stop the compositor with a signal: the handler only wakes the event loop, which
// leaves wl_display_run so swc_finalize closes the framebuffer and the kernel console gets the display back
static int stop_pipe[2] = { -1, -1 };

static void
stop_signal(int sig)
{
	unsigned char byte = (unsigned char)sig;

	(void)write(stop_pipe[1], &byte, 1);
}

static int
stop_requested(int fd, uint32_t mask, void *data)
{
	unsigned char byte = 0;

	(void)mask;
	(void)data;
	(void)read(fd, &byte, 1);
	fprintf(stderr, "neuswc: signal %d, giving the display back\n", byte);
	wl_display_terminate(display);
	return 0;
}

int
main(int argc, char *argv[])
{
	const char *socket;

	(void)argc;
	(void)argv;

	// a client that quits mid-write must not take the compositor with it
	signal(SIGPIPE, SIG_IGN);

	struct sigaction action = { 0 };
	stack_t altstack = { .ss_sp = malloc(1 << 16), .ss_size = 1 << 16 };

	sigaltstack(&altstack, NULL);
	action.sa_sigaction = crashed;
	action.sa_flags = SA_SIGINFO | SA_ONSTACK;
	sigaction(SIGSEGV, &action, NULL);
	sigaction(SIGBUS, &action, NULL);
	sigaction(SIGILL, &action, NULL);
	sigaction(SIGABRT, &action, NULL);
	sigaction(SIGFPE, &action, NULL);

	display = wl_display_create();
	if (!display) {
		return EXIT_FAILURE;
	}

	socket = wl_display_add_socket_auto(display);
	if (!socket) {
		return EXIT_FAILURE;
	}
	setenv("WAYLAND_DISPLAY", socket, 1);

	if (!swc_initialize(display, NULL, &manager)) {
		return EXIT_FAILURE;
	}

	/* Deliberately no swc_add_binding calls: every key belongs to the
	 * focused application. */

	// a pipe and a plain handler, not wl_event_loop_add_signal: that blocks the signal, and the
	// signalfd PureDarwin's epoll shim offers only hears signals that are delivered
	struct wl_event_source *stop_source = NULL;
	if (pipe(stop_pipe) == 0) {
		for (int i = 0; i < 2; i++) {
			fcntl(stop_pipe[i], F_SETFD, FD_CLOEXEC);
			fcntl(stop_pipe[i], F_SETFL, fcntl(stop_pipe[i], F_GETFL) | O_NONBLOCK);
		}
		stop_source = wl_event_loop_add_fd(wl_display_get_event_loop(display), stop_pipe[0],
		                                   WL_EVENT_READABLE, stop_requested, NULL);
	}
	if (stop_source) {
		struct sigaction stop = { 0 };

		stop.sa_handler = stop_signal;
		sigemptyset(&stop.sa_mask);
		sigaction(SIGTERM, &stop, NULL);
		sigaction(SIGINT, &stop, NULL);
		sigaction(SIGHUP, &stop, NULL);
	}
	{
		int t;
		// für die Menüleiste: dieser Compositor meldet die Lage des fokussierten Fensters
		if (notify_register_check("com.clokeos.compositor", &t) == NOTIFY_STATUS_OK) {
			notify_set_state(t, 1);
			notify_post("com.clokeos.compositor");
		}
	}
	listen_reopen(wl_display_get_event_loop(display));
	focus_timer = wl_event_loop_add_timer(wl_display_get_event_loop(display), &publish_focus, NULL);
	if (focus_timer)
		wl_event_source_timer_update(focus_timer, swc_rest_interval());
	swc_activity = &look_again;
	swc_unlocked = &unlocked;
	wl_display_run(display);
	if (stop_source) {
		signal(SIGTERM, SIG_DFL);
		signal(SIGINT, SIG_DFL);
		signal(SIGHUP, SIG_DFL);
		wl_event_source_remove(stop_source);
	}
	swc_finalize();
	wl_display_destroy(display);

	return EXIT_SUCCESS;
}
