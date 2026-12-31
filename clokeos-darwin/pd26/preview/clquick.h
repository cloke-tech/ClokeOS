// clquick.h - ClokeOS: das Vorschaufenster der Leertaste. Fundus und seine Öffnen-Dialoge sagen, was es zeigt; gezeichnet wird es
// vom Hilfsprogramm QuickLook.app (pd26/QuickLook), das beim ersten Mal startet und nach einer Weile ohne Arbeit wieder geht.
//
// Reines C, damit es in PureDarwins und im Mac-AppKit gleich läuft. Gesprochen wird über ~/Library/Caches/com.clokeos.quicklook/s,
// zeilenweise, Felder mit Tabulator getrennt (Texte mit \n, \t und \\):
//   hin      show PFAD X Y B H NUMMER ANZAHL     (Rahmen des fragenden Fensters, von unten links; NUMMER von 1 unter ANZAHL Gewählten)
//            hide
//   zurück   closed          der Benutzer hat das Fenster geschlossen, oder ein anderes Programm zeigt jetzt etwas
//            open            er will das Gezeigte öffnen
//            step 1|-1       weiter oder zurück unter den Gewählten
#ifndef CLQUICK_H
#define CLQUICK_H
#include <stdbool.h>
#include <stddef.h>

typedef struct cl_quick cl_quick;

bool cl_quick_there(void);              // gibt es das Hilfsprogramm in diesem System?
// said kommt aus einem eigenen Faden, mit jeder Zeile von drüben; "closed" auch, wenn es nicht antwortet
cl_quick *cl_quick_open(void (*said)(void *who, const char *line), void *who);
void cl_quick_show(cl_quick *q, const char *path, double x, double y, double w, double h, int number, int count);
void cl_quick_close(cl_quick *q);       // Fenster zu; danach kommt nichts mehr an

// für beide Seiten
bool cl_quick_place(char *path, size_t size, bool make);        // Ort der Verbindung, mit make samt Ordner
char *cl_quick_escape(const char *text);                        // free
char *cl_quick_field(char **line);                              // nächstes Feld, an Ort und Stelle entziffert; NULL am Ende
#endif
