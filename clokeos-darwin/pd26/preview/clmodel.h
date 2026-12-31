// clmodel.h - ClokeOS: 3D-Dateien lesen und zeichnen (STL, OBJ, PLY, 3MF, glTF/GLB, AMF, OFF), ohne Grafikkarte
#ifndef CLMODEL_H
#define CLMODEL_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct cl_model cl_model;

struct cl_model_info {
	int64_t triangles, vertices;
	float size[3];              // Breite, Tiefe, Höhe in den Einheiten der Datei
	double volume, area;
	bool millimeters;           // Dateien für den 3D-Druck messen in Millimetern
	bool colored;
	char format[16];
};

typedef struct {
	float yaw, pitch;           // Grad: um das Teil herum, von oben (90) bis unten (-90)
	float zoom, x, y;           // 1: die Kugel um das Teil passt ins Bild; Verschiebung in Bildbreiten
	int fine;                   // 1 beim Drehen, 2 = Kanten geglättet, Ecken und Boden schattiert
	bool wire, floor;
	uint32_t color;             // 0xRRGGBB für Teile ohne eigene Farbe, 0 = Vorgabe
} cl_camera;

// Bilder für Texturen (PNG, JPEG) entpackt der Aufrufer: RGBA, malloc. Ohne bleibt es bei der Farbe des Materials
extern uint8_t *(*cl_model_picture)(const uint8_t *data, size_t length, int *w, int *h);

// error: empty, unreadable, large, memory oder compressed
cl_model *cl_model_open(const char *path, char *error, size_t size);
void cl_model_close(cl_model *m);
const struct cl_model_info *cl_model_info(const cl_model *m);
cl_camera cl_model_camera(const cl_model *m);           // schräg von vorn
void cl_model_fit(const cl_model *m, cl_camera *c, int w, int h);       // Vergrößerung und Lage so, dass es in dieser Ansicht ins Bild passt
// BGRA, Farben mit der Deckkraft malgenommen, der Hintergrund bleibt durchsichtig
void cl_model_draw(cl_model *m, const cl_camera *c, uint8_t *bgra, int w, int h, int stride);
#ifdef __cplusplus
}
#endif
#endif
