/* ClokeOS: offene Menüs schließen bei einem Klick daneben und mit Esc (menus.c) */
#ifndef SWC_MENUS_H
#define SWC_MENUS_H

#include <stdbool.h>

struct wl_client;

void menus_initialize(void);

/* ein Klick; client ist das Programm darunter, NULL eine Titelleiste oder der leere Bildschirm */
void menus_pressed(struct wl_client *client);

/* Esc; true: es galt einem Menü ohne Tastatur und ist damit erledigt */
bool menus_escape(void);
bool menus_open(struct wl_client *client);      // dieses Programm hat ein Menü offen

/* xdg_shell.c: Popups mit xdg_popup.grab, deren Programm nicht client ist, bekommen popup_done */
void xdg_popups_dismiss(struct wl_client *client);

#endif
