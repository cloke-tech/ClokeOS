// clpdf.h - ClokeOS: gemeinsam für clpdf.c und clsession.c (Programm clokeos-pdf, AGPL wegen MuPDF)
#ifndef CLPDF_H
#define CLPDF_H
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#include <stdbool.h>

extern fz_context *ctx;
fz_document *open_file(const char *path, const char *password);     // wirft; "password", wenn es eines braucht
bool is_font(const char *path);
fz_pixmap *draw_font(const char *path, int w, int h, bool sheet, fz_colorspace *cs);
int session(const char *path);
int write_picture(char **args);

// clsession.c: gebraucht von cledit.c
extern pdf_document *pdf;
extern bool blackened;                  // cledit.c: es wurde etwas geschwärzt
char *field(char **line);
float num(char **line);
char *plain(char *s);
void say(const char *s);
fz_rect rect(const char *s);
fz_rect bounds(int page);
void forget(int page);
void needs_pdf(void);
fz_stext_page *words(int page, fz_rect *r);
void line_at(char *line);
void retype(char *line);
void redact(char *line);
void crop(char *line);
void extract(char *line);
#endif
