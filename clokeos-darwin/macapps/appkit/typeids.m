/*
 * CGImageGetTypeID, CTFontGetTypeID … und die dazu passende Antwort der Objekte auf CFGetTypeID.
 *
 * Darling hat für diese Typen Objective-C-Klassen und gar keine oder lauter gleiche Typnummern (0). Mac-Programme unterscheiden damit aber, was
 * sie bekommen haben: `CFGetTypeID(x) == CGImageGetTypeID()` (MAGUI verwirft sonst jedes Bild und zeichnet z. B. keine Skalen). Jeder Typ
 * wird bei CoreFoundation angemeldet, die Klassen antworten über _cfTypeID.
 * Die Datei wird zweimal übersetzt: in CoreGraphics und (mit CLK_TYPEIDS_CT) in CoreText.
 */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>

typedef struct { CFIndex version; const char *className; void *f[10]; uintptr_t alignment; } ClkRuntimeClass;
extern CFTypeID _CFRuntimeRegisterClass(const ClkRuntimeClass *cls);

#define TYPE(NAME) \
    __attribute__((visibility("default"))) CFTypeID NAME##GetTypeID(void) { \
        static CFTypeID t; static dispatch_once_t once; static ClkRuntimeClass c = {0, #NAME}; \
        dispatch_once(&once, ^{ t = _CFRuntimeRegisterClass(&c); }); \
        return t; \
    }
/* Klasse kann fehlen (andere Zusammenstellung der Quellen), deshalb zur Laufzeit statt als Kategorie */
#define ANSWER(CLS, NAME) \
    static CFTypeID NAME##_of(id self, SEL c) { return NAME##GetTypeID(); } \
    __attribute__((constructor)) static void NAME##_add(void) { \
        Class k = objc_getClass(CLS); if (k) class_replaceMethod(k, sel_registerName("_cfTypeID"), (IMP) NAME##_of, "Q@:"); }
#define BOTH(NAME, CLS) TYPE(NAME) ANSWER(CLS, NAME)

#ifndef CLK_TYPEIDS_CT
BOTH(CGColor, "O2Color")
BOTH(CGColorSpace, "O2ColorSpace")
BOTH(CGPath, "O2Path")
BOTH(CGImage, "O2Image")
BOTH(CGContext, "O2Context")
BOTH(CGFont, "O2Font")
BOTH(CGLayer, "O2Layer")
BOTH(CGPattern, "O2Pattern")
BOTH(CGShading, "O2Shading")
BOTH(CGFunction, "O2Function")
BOTH(CGDataProvider, "O2DataProvider")
BOTH(CGDataConsumer, "O2DataConsumer")
BOTH(CGPDFDocument, "O2PDFDocument")
BOTH(CGPDFPage, "O2PDFPage")
BOTH(CGGradient, "ClkCGGradient")
TYPE(CGColorConversionInfo)
TYPE(CGPSConverter)
#else
BOTH(CTFont, "KTFont")
BOTH(CTLine, "ClkCTLine")
BOTH(CTRun, "ClkCTRun")
BOTH(CTFrame, "ClkCTFrame")
BOTH(CTFramesetter, "ClkCTFramesetter")
BOTH(CTParagraphStyle, "ClkCTStyle")
BOTH(CTTypesetter, "ClkCTTypesetter")
TYPE(CTFontDescriptor)
TYPE(CTFontCollection)
TYPE(CTGlyphInfo)
TYPE(CTRunDelegate)
TYPE(CTRubyAnnotation)
TYPE(CTTextTab)
#endif
