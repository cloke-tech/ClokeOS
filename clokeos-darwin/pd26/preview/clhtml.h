// clhtml.h - ClokeOS: RTF und Tabellen (CSV, TSV) als HTML, damit clokeos-pdf sie als Seiten zeigen kann
#ifndef CLHTML_H
#define CLHTML_H
#include <stdbool.h>
#include <stddef.h>

bool cl_html_kind(const char *path);                    // nach der Endung
char *cl_html_from(const char *path, size_t *length);   // mit malloc, NULL wenn es nicht geht
#endif
