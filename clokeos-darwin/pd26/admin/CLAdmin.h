// CLAdmin.h - ClokeOS: nach dem Passwort eines Administrators fragen und danach ein Programm als root starten
//
// Der Dialog kommt von SecurityAgent, das Programm sieht das Passwort nie. Die Erlaubnis gilt fünf Minuten lang für diesen Prozess.
#ifndef CLADMIN_H
#define CLADMIN_H
#include <spawn.h>

typedef enum { CLAdminGranted, CLAdminCancelled, CLAdminDenied } CLAdminAnswer;

#ifdef __cplusplus
extern "C" {
#endif
// fragt, wenn es noch keine gültige Erlaubnis gibt, und antwortet auf dem Hauptfaden; root wird nie gefragt
void CLAdminAsk(void (^done)(CLAdminAnswer answer));
// wie posix_spawn, mit Rechten; argv[0] ist der ganze Pfad. fa darf die Dateinummer 9 nicht benutzen. 0 oder ein Fehler
int CLAdminSpawn(pid_t *pid, const posix_spawn_file_actions_t *fa, char *const argv[]);
#ifdef __cplusplus
}
#endif
#endif
