/* ClokeOS: Sperren und Dunkelschalten des Bildschirms (shield.c) */
#ifndef SWC_SHIELD_H
#define SWC_SHIELD_H

#include <stdbool.h>
#include <stdint.h>

struct compositor_view;

enum { SHIELD_KEY = 1, SHIELD_MOTION = 2 };

void shield_initialize(void);
bool shield_dark(void);
bool shield_locked(void);

/* gesperrt, und dieses Fenster gehört nicht der Anmeldung */
bool shield_hides(struct compositor_view *view);

/* dunkel und schon schwarz: dieses Bild fällt aus */
bool shield_skip_frame(uint32_t screens);

/* eine Eingabe; true: der Bildschirm ist dunkel, sie ist damit erledigt */
bool shield_input(int kind);

#endif
