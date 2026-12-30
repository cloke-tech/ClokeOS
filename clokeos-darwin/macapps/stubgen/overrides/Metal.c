// provides: MTLCreateSystemDefaultDevice MTLCopyAllDevices MTLCopyAllDevicesWithObserver MTLRemoveDeviceObserver OBJC_CLASS_$_MTLDepthStencilDescriptor OBJC_METACLASS_$_MTLDepthStencilDescriptor OBJC_CLASS_$_MTLFunctionConstantValues OBJC_METACLASS_$_MTLFunctionConstantValues OBJC_CLASS_$_MTLRenderPassDepthAttachmentDescriptor OBJC_METACLASS_$_MTLRenderPassDepthAttachmentDescriptor OBJC_CLASS_$_MTLRenderPassDescriptor OBJC_METACLASS_$_MTLRenderPassDescriptor OBJC_CLASS_$_MTLRenderPipelineDescriptor OBJC_METACLASS_$_MTLRenderPipelineDescriptor OBJC_CLASS_$_MTLSamplerDescriptor OBJC_METACLASS_$_MTLSamplerDescriptor OBJC_CLASS_$_MTLTextureDescriptor OBJC_METACLASS_$_MTLTextureDescriptor
// reexport: AppKit
// Keine GPU: es gibt kein Metal-Gerät. Programme, die das prüfen, nehmen ihren Software-Weg. Die Klassen (und ein Software-Gerät für einzelne
// Ansichten) stehen in macapps/appkit/swmetal.m.
#include <objc/message.h>

// leeres NSArray, über die ObjC-Laufzeit gesucht: das Stub braucht so kein Foundation beim Laden
static void *clk_empty_array(void) {
  Class c = objc_getClass("NSArray");
  return c ? ((void *(*)(Class, SEL))objc_msgSend)(c, sel_registerName("array")) : 0;
}
CLK_EXPORT void *MTLCreateSystemDefaultDevice(void) {
  clk_log("MTLCreateSystemDefaultDevice -> nil (keine GPU)");
  return 0;
}
CLK_EXPORT void *MTLCopyAllDevices(void) {
  clk_log("MTLCopyAllDevices -> leeres Array (keine GPU)");
  return clk_empty_array();
}
// Rückgabe wie bei Apple: Geräteliste (leer), *observer = nil
CLK_EXPORT void *MTLCopyAllDevicesWithObserver(void **observer, void *handler) {
  clk_log("MTLCopyAllDevicesWithObserver -> leeres Array (keine GPU)");
  if (observer) *observer = 0;
  return clk_empty_array();
}
CLK_EXPORT void MTLRemoveDeviceObserver(void *observer) {}
