#ifndef SWC_OUTPUT_MANAGEMENT_H
#define SWC_OUTPUT_MANAGEMENT_H

#include <stdbool.h>

struct wl_display;
struct output;

// wlr-output-management, how clients list display modes and switch between them
bool
output_management_create(struct wl_display *display);

// the output has another list of modes, its old mode objects are finished
void
output_management_modes_replaced(struct output *output);

// an output's mode changed, clients hear the new state
void
output_management_changed(void);

#endif
