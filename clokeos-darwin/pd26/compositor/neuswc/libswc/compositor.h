/* swc: libswc/compositor.h
 *
 * Copyright (c) 2013, 2014 Michael Forney
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#ifndef SWC_COMPOSITOR_H
#define SWC_COMPOSITOR_H

#include "view.h"

#include <pixman.h>
#include <stdbool.h>
#include <wayland-server.h>

struct screen;
struct wld_buffer;
struct wld_font;

struct decor_part_buffer {
	void *data;
	struct wld_buffer *buffer;
	struct wld_buffer *tiled_buffer;
	uint32_t width, height, stride;
	uint32_t tiled_width, tiled_height;
	bool opaque;
};

struct swc_compositor {
	struct pointer_handler *const pointer_handler;
	struct {
		/**
		 * Emitted when a new surface is created.
		 *
		 * The data argument of the signal refers to the surface that has been
		 * created.
		 */
		struct wl_signal new_surface;
	} signal;
};

bool
compositor_initialize(void);
void
compositor_finalize(void);
void
compositor_damage_all(void);
void
compositor_schedule_present(void);

// how app windows are drawn, matching macOS's window shape and shadow
// ClokeOS: 16 wie windowCornerRadius im Thema (pd26/theme/Info.plist), beide Werte gehören zusammen
#define WINDOW_CORNER_RADIUS 16
// das Fenster mit dem Tastaturfokus schwebt höher, alle anderen liegen flacher auf dem Schreibtisch
#define WINDOW_SHADOW_BLUR 38
#define WINDOW_SHADOW_OFFSET 14
#define WINDOW_SHADOW_ALPHA 112
#define WINDOW_SHADOW_BLUR_BACK 22
#define WINDOW_SHADOW_OFFSET_BACK 7
#define WINDOW_SHADOW_ALPHA_BACK 72
// dünne dunkle Kontur um jedes Fenster, damit helle Fenster auf hellem Grund eine Kante haben
#define WINDOW_OUTLINE_ALPHA 58

struct compositor_view;
void compositor_apply_window_style(struct compositor_view *view);
// Fokus gewechselt: der Schatten des Fensters wird neu bemessen und beide Umrisse neu gezeichnet
void compositor_restyle_window(struct compositor_view *view);

struct compositor_view {
	struct view base;
	struct surface *surface;
	// a killed client's wl_surface goes before the role that owns this view, so it clears surface
	struct wl_listener surface_destroy_listener;
	struct wld_buffer *buffer;
	bool buffer_opaque_valid;
	bool buffer_opaque;
	struct window *window;
	struct compositor_view *parent;
	int32_t buffer_offset_x;
	int32_t buffer_offset_y;

	/* Whether or not the view is visible (mapped). */
	bool visible;

	/* Whether or not to make it always be on top of other windows */
	bool always_top;
	// a layer surface that asked for keyboard focus on demand gets it when clicked
	bool focus_on_click;
	// app windows get rounded corners and a drop shadow drawn around them, like macOS
	uint32_t corner_radius;
	uint32_t shadow;
	// ClokeOS: Maße des Schattens, abhängig vom Fokus
	uint32_t shadow_blur, shadow_offset;
	uint8_t shadow_alpha;

	// ClokeOS: the screen edge Dock and menu bar reserve room at (layer shell anchor), 0 for everything else, and
	// whether a window that fills the screen keeps them away
	uint32_t bar_edge;
	bool covered;

	/* Global stacking layer for this view */
	uint32_t stack_layer;
	// the AppKit window level a client reported, panels at modal or floating levels stay above their app
	int32_t pd_level;
	// ClokeOS: the client places this window itself (pd_window_position, AppKit), everything else is placed by the manager
	bool pd_places_itself;

	/* The box that the surface covers (including it's border). */
	pixman_box32_t extents;

	/* The region that is covered by opaque regions of surfaces above this
	 * surface. */
	pixman_region32_t clip;

	// ClokeOS: Rechteck im Fenster, in dem die Deckkraft sagt, wie hell ein HDR-Film ist (color_stage.c), ohne Breite keines
	struct swc_rectangle glow, glow_next; // next: ab dem nächsten Bild des Fensters
	int glow_owner;

	struct {
		uint32_t outwidth;
		uint32_t outcolor;

		bool damaged_border1;

		/* sir, a second border has hit the compositor! */
		uint32_t inwidth;
		uint32_t incolor;

		bool damaged_border2;
	} border;

	struct {
		uint32_t color;
		uint32_t top, right, bottom, left;
		struct swc_decor_text text;
		const struct swc_decor_parts *parts_key;
		struct decor_part_buffer parts[8];
		char *string;
		char *font_name;
		struct wld_font *font;
		bool damaged;
	} decor;

	struct wl_list link;
	struct wl_signal destroy_signal;
};

struct compositor_view *
compositor_create_view(struct surface *surface);

void
compositor_view_destroy(struct compositor_view *view);

/**
 * Returns view as a compositor_view, or NULL if view is not a compositor_view.
 */
struct compositor_view *
compositor_view(struct view *view);

void
compositor_view_set_parent(struct compositor_view *view,
                           struct compositor_view *parent);
void
compositor_view_restack(struct compositor_view *view,
                        struct compositor_view *sibling, bool above);

void
compositor_view_show(struct compositor_view *view);
void
compositor_view_hide(struct compositor_view *view);

void
compositor_view_set_border_color(struct compositor_view *view,
                                 uint32_t outcolor, uint32_t incolor);
void
compositor_view_set_border_width(struct compositor_view *view,
                                 uint32_t outwidth, uint32_t inwidth);
void
compositor_view_set_decor(struct compositor_view *view,
                           const struct swc_decor *decor);
void
compositor_view_damage_decor(struct compositor_view *view);

/**
 * get the current composited buffer for a screen for screenshots.
 * returns null if no buffer
 */
struct wld_buffer *
compositor_get_buffer(struct screen *screen);

/**
 * render the compositor scene into a shm buffer
 * caller must free with wld_buffer_unreference()
 */
struct wld_buffer *
compositor_render_to_shm(struct screen *screen);

// ClokeOS: in welchem Fenster des Programms pid der Film läuft, sein Bildschirm oder -1. Ohne Breite vergisst es das Rechteck
int
compositor_set_glow(int owner, pid_t pid, const char *title, uint32_t width, uint32_t height, const struct swc_rectangle *glow);
void
compositor_end_glow(int owner);

void
raise_window(struct compositor_view *view);
void
cascade_position(struct compositor_view *view, int32_t *x, int32_t *y);
void
raise_window_top(struct compositor_view *view);

enum compositor_stack_layer {
	STACK_LAYER_BACKGROUND = 0,
	STACK_LAYER_BOTTOM = 1,
	STACK_LAYER_NORMAL = 2,
	STACK_LAYER_TOP = 3,
	STACK_LAYER_OVERLAY = 4,
};

void
compositor_view_set_stack_layer(struct compositor_view *view, uint32_t layer,
	                            bool raise);

struct compositor_view *
compositor_view_at(int32_t x, int32_t y);

struct screen;
// the screen changed size, its render target is rebuilt at the new size
void
compositor_screen_resized(struct screen *screen);

#endif
