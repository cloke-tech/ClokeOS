/* Fenster und Ereignisse für iOS-Apps (UIKitHost, gegen AppKit gebaut). UIKit kennt nur diese C-Schnittstelle, weil sich die Namen von
 * UIKit und AppKit überschneiden (NSLayoutConstraint, NSParagraphStyle …) und beide nicht in eine Übersetzungseinheit passen. */
#ifndef CLKHOST_H
#define CLKHOST_H
#include <stdbool.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
enum { CLK_BEGAN, CLK_MOVED, CLK_ENDED, CLK_CANCELLED };
typedef struct {
    void (*launched)(void);                                              /* NSApp läuft */
    void (*render)(uint32_t *px, int w, int h, int stride, double scale);
    void (*resized)(double w, double h);
    bool (*drags_window)(double x, double y);                            /* Klick hier verschiebt das Fenster (Statusleiste ohne Bedienelement) */
    void (*touch)(int phase, double x, double y, double time, int clicks, unsigned long mods, bool second);
    void (*scroll)(double x, double y, double dx, double dy);
    void (*hover)(double x, double y);
    bool (*key)(bool down, unsigned short code, CFStringRef chars, CFStringRef plain, unsigned long mods, bool repeat);
    void (*active)(bool on);
    void (*dark)(bool on);
    void (*open)(CFStringRef url);
    void (*command)(const char *name);                                   /* Menü: "copy", "paste", "cut", "selectAll", "undo", "redo" */
    void (*terminate)(void);
} clkhost_callbacks;
int clkhost_run(const clkhost_callbacks *cb, CFStringRef name);         /* kehrt nicht zurück */
void clkhost_open_window(double w, double h, double minw, double minh, bool resizable, CFStringRef title);
void clkhost_set_title(CFStringRef title);
void clkhost_present(void);                                              /* ein Bild malen und zeigen */
bool clkhost_dark(void);
void clkhost_dark_window(bool dark);                                     /* Ampel und Rahmen passend zum Inhalt */
void clkhost_screen(double *w, double *h);                               /* nutzbare Fläche */
double clkhost_scale(void);
bool clkhost_open_url(CFStringRef url);
void clkhost_cursor(int kind);                                           /* 0 Pfeil, 1 Text, 2 Hand */
CFTypeRef clkhost_paste_copy(CFStringRef type);                         /* "text", "png": CFString/CFData oder NULL */
void clkhost_paste_set(CFStringRef type, CFTypeRef value, bool clear);
long clkhost_paste_count(void);
void clkhost_beep(void);
CFArrayRef clkhost_choose_files(bool folders, bool multiple);           /* Öffnen-Dialog: CFURL-Liste oder NULL */
CFURLRef clkhost_save_file(CFStringRef name);
#endif
