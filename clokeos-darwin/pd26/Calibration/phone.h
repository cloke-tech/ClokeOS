// phone.h: ein kleiner Webserver für das Handy, nur solange der Assistent läuft
//
// Er hört auf der einen Adresse, die im QR-Code steht, an einem freien Port, und antwortet nur, wenn der Pfad mit dem zufälligen
// Schlüssel (128 Bit) aus dem QR-Code beginnt. Ein Foto liegt nur im Speicher.
#ifndef CALIBRATION_PHONE_H
#define CALIBRATION_PHONE_H

#include <stddef.h>
#include <stdint.h>

struct phone;

// eine Anfrage des Handys: what ist der Pfad hinter dem Schlüssel, query der Teil hinter dem Fragezeichen. Zurück kommt JSON aus
// malloc() oder NULL (404). Läuft auf dem Faden der Verbindung.
typedef char *(^phone_answer)(const char *what, const char *query, const uint8_t *body, size_t length);

struct phone *phone_open(const char *page, phone_answer answer);        // NULL: kein Netz; page wird kopiert
const char *phone_address(const struct phone *p);                       // http://…/Schlüssel
void phone_close(struct phone *p);                                      // kehrt zurück, wenn kein Faden mehr läuft
double phone_number(const char *query, const char *name, double low, double high, double otherwise);

#endif
