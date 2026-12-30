// hardware.h - ClokeOS: welche Codecs die Grafikkarte dieses Rechners decodiert (hardware.c), nur für clmedia.c und cmedia.c
#ifndef CL_HARDWARE_H
#define CL_HARDWARE_H
#include <libavcodec/avcodec.h>
#include <stdbool.h>

// Weg: 0 = CPU, 1 = Vulkan Video (AMD, Intel), 2 = VideoToolbox (NVIDIA über pdvideod)
enum { CL_CPU, CL_VULKAN, CL_VIDEOTOOLBOX, CL_WAYS };

int cl_way_for(const AVCodecParameters *par);           // der geprüfte Weg für diesen Film, sonst 0
enum AVPixelFormat cl_way_format(int way);
AVBufferRef *cl_way_device(int way);                    // neuer Verweis oder NULL
const char *cl_way_name(int way);
const AVCodec *cl_way_decoder(int way, enum AVCodecID id);

// "cmedia hardware": jeden Weg mit kleinen Filmen prüfen und das Ergebnis merken. Läuft in einem eigenen Prozess; stürzt er oder der
// Rechner dabei ab, bleibt "testing" stehen, und die Grafikkarte wird für Filme nicht mehr benutzt, bis sich Kernel oder Treiber ändern.
int cl_hardware_test(bool talk);
#endif
