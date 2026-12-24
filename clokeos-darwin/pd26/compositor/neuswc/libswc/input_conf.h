/* input_conf.h - ClokeOS: Vorgaben der Seiten „Tastatur“, „Maus“ und „Bedienungshilfen“ der Einstellungen
 *
 * Zeilen in /Library/Preferences/org.puredarwin.argon.conf, die Datei, aus der auch POINTER_SPEED und POINTER_ACCEL kommen:
 *   KEY_REPEAT=40       Zeichen je Sekunde, 0: keine Wiederholung      KEY_DELAY=500    Millisekunden bis zur ersten
 *   KEY_SWAP=1          Alt und Windows tauschen (PC-Tastaturen)       KEY_CAPS=ctrl|esc|off
 *   SCROLL_NATURAL=1    der Inhalt folgt dem Finger                    SCROLL_SPEED=1   0,25 bis 4
 *   POINTER_LEFT=1      rechte Taste ist die Haupttaste                POINTER_SIZE=1   1 bis 2,5
 */
#ifndef SWC_INPUT_CONF_H
#define SWC_INPUT_CONF_H

#include <stdbool.h>
#include <stdint.h>

/* bei jedem Ereignis: schaut höchstens einmal je Sekunde nach, ob sich die Datei geändert hat */
void input_conf_poll(uint32_t time);

/* Linux-Tastencode nach den Vorgaben; ein Loslassen gehört immer zu dem Code, mit dem gedrückt wurde */
uint16_t input_conf_key(uint8_t usage, uint16_t key, bool down);
/* bit: 0 links, 1 rechts, 2 Mitte */
uint32_t input_conf_button(unsigned bit, bool down);
/* Rasten des Rades nach unten, in Zwanzigsteln und Hundertzwanzigsteln einer Raste */
int input_conf_wheel(int wheel);
double input_conf_pointer_size(void);

#endif
