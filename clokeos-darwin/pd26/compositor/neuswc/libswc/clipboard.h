/* swc: libswc/clipboard.h
 *
 * Copyright (c) 2026 cloke-tech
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

#ifndef SWC_CLIPBOARD_H
#define SWC_CLIPBOARD_H

#include <stdbool.h>
#include <stdint.h>

struct wl_client;
struct wl_resource;
struct clip;

/* Kopiert den Inhalt einer Auswahl in den Compositor. ready läuft, sobald alles gelesen ist. NULL, wenn es nichts
 * zu behalten gibt (kein bekannter Typ, oder ein Passwortverwalter bittet darum). */
struct clip *clip_new(struct wl_resource *source, void (*ready)(void *data), void *data);
// der Halter gibt die Kopie auf, laufende Übertragungen gehen noch zu Ende
void clip_release(struct clip *clip);
// ready nicht mehr aufrufen
void clip_forget(struct clip *clip);
bool clip_ready(struct clip *clip);
struct clip *clip_retain(struct clip *clip);
// schreibt den Inhalt nach fd und schließt es; false (fd bleibt offen), wenn die Kopie diesen Typ nicht hat
bool clip_send(struct clip *clip, const char *mime, int fd);
// Angebot aus der Kopie, wie data_offer_new, wenn das Programm mit dem Original nicht mehr läuft
struct wl_resource *clip_offer_new(struct clip *clip, struct wl_client *client, struct wl_resource *data_device);

#endif
