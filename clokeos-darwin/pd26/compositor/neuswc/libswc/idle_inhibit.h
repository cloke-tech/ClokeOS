/* ClokeOS: zwp_idle_inhibit_manager_v1, Filme aus Linux-Programmen halten den Bildschirm an */

#ifndef SWC_IDLE_INHIBIT_H
#define SWC_IDLE_INHIBIT_H

struct wl_display;
struct wl_global;

struct wl_global *idle_inhibit_create(struct wl_display *display);

#endif
