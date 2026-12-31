// qr.h: ein QR-Code aus einem kurzen Text (Bytes, Fehlerkorrektur M, Versionen 1 bis 6)
#ifndef CALIBRATION_QR_H
#define CALIBRATION_QR_H

#include <stdint.h>

enum { QR_MOST = 41 };          // Kante der größten Version

// modules[y * QR_MOST + x] = 1 für schwarz; zurück kommt die Kante, 0 = Text zu lang
int qr_make(const char *text, uint8_t modules[QR_MOST * QR_MOST]);

#endif
