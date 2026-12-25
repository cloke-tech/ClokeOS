/* PureDarwin 26.5: Anschluss für libWindowServer in Darlings CoreGraphics.
 *
 * PDs libWindowServer (Wayland-Client im Prozess) meldet Bildschirmgröße, Bildschirmmodi und Zeigersperre über einige Funktionen
 * aus PDs CoreGraphics (CGDirectDisplay_puredarwin.h). Lädt ein Mac-Programm Darlings CoreGraphics, braucht libWindowServer
 * sie hier; ohne sie bricht dyld schon beim Laden des WS-Backends ab. Die Werte bleiben hier liegen, das WS-Backend
 * (ws/WSDisplay.m) liest sie über ClokePDDisplayBounds und ClokePDDiscoverDisplay. */
#include <CoreGraphics/CGGeometry.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

struct CGDirectDisplayModeInfo {
    size_t width;
    size_t height;
    double refresh;
    int32_t modeID;
    bool current;
};

struct CGDirectDisplayModeProvider {
    int (*copyModes)(struct CGDirectDisplayModeInfo *modes, int max);
    bool (*setMode)(int32_t modeID);
};

struct CGDirectDisplayPointerProvider {
    bool (*associate)(bool connected);
    bool (*warp)(CGPoint point);
    void (*hide)(bool hide);
};

static CGRect pd_bounds;
static const struct CGDirectDisplayModeProvider *pd_modes;
static const struct CGDirectDisplayPointerProvider *pd_pointer;
static void (*pd_discover)(void);

__attribute__((visibility("default"))) void CGDirectDisplaySetMainDisplayBounds(CGRect bounds) { pd_bounds = bounds; }
__attribute__((visibility("default"))) void CGDirectDisplaySetModeProvider(const struct CGDirectDisplayModeProvider *p) { pd_modes = p; }
__attribute__((visibility("default"))) void CGDirectDisplaySetDiscoverer(void (*discover)(void)) { pd_discover = discover; }
__attribute__((visibility("default"))) void CGDirectDisplaySetPointerProvider(const struct CGDirectDisplayPointerProvider *p) { pd_pointer = p; }
/* seit PureDarwin 2026.12: Anordnung der Farbstreifen je Bildschirm; Darlings Onyx2D glättet Schrift ohne sie */
__attribute__((visibility("default"))) void CGDirectDisplaySetSubpixelLayout(uint32_t display, int32_t layout) { (void)display; (void)layout; }

/* Größe des Hauptbildschirms, wie libWindowServer sie gemeldet hat; leer, solange keine Verbindung besteht */
__attribute__((visibility("default"))) CGRect ClokePDDisplayBounds(void) {
    if ((pd_bounds.size.width <= 0 || pd_bounds.size.height <= 0) && pd_discover)
        pd_discover();
    return pd_bounds;
}

/* Zeiger aus- (1) oder einblenden (0) über libWindowServers Verschachtelungszähler */
__attribute__((visibility("default"))) void ClokePDHidePointer(bool hide) {
    if (pd_pointer && pd_pointer->hide) pd_pointer->hide(hide);
}
