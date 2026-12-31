/* ClokeOS: Programme, deren Verbindung nach einem Fehler getrennt wurde (lost.c) */
#ifndef SWC_LOST_H
#define SWC_LOST_H

struct wl_client;

void lost_initialize(void);
void lost_watch(struct wl_client *client);

#endif
