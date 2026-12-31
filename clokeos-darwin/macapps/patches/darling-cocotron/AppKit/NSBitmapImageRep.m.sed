# ClokeOS: bitmapImageRepByRetaggingWithColorSpace: gibt dieselben Pixel zurück (Farbräume verwaltet Cocotron nicht), statt nil.
# Logic Pros MAToolKit versieht seine Knopfbilder so mit sRGB; mit nil fehlten alle Knopfbilder (Ausnahmen beim Zeichnen).
/^- \(NSBitmapImageRep \*\) bitmapImageRepByRetaggingWithColorSpace: \(NSColorSpace \*\) newSpace \{$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$//
s/^    return nil;$/    return [[self retain] autorelease];/
}
# ClokeOS: initWithCGImage: mit NULL liefert nil (wie bei Apple); Bilder ohne Farbraum (Masken) haben einen Anteil je Pixel, statt
# CGColorSpaceGetNumberOfComponents(NULL) aufzurufen (Absturz, als Logic Pro nach dem Laden eines Projekts Bilder vorbereitete).
s/^(- initWithCGImage: \(CGImageRef\) cgImage \{)$/\1\n    if (cgImage == NULL) {\n        [self release];\n        return nil;\n    }/
s/^    _samplesPerPixel = CGColorSpaceGetNumberOfComponents\(colorSpace\);$/    _samplesPerPixel = colorSpace ? CGColorSpaceGetNumberOfComponents(colorSpace) : 1;/
# ClokeOS: initWithFocusedViewRect: rief captureBitmapInRect: auf, das nur die Windows-Fassung kennt (Ausnahme, auch über
# -[NSImage TIFFRepresentation] bei selbst gemalten Bildern). Jetzt kommt der Ausschnitt aus dem Bitmap des Kontexts.
s/^    \[self initWithData: \(NSData \*\) CGContextCaptureBitmap\(graphicsPort, rect\)\];$/    CGImageRef clk_whole = CGBitmapContextCreateImage(graphicsPort), clk_part = NULL;\
    if (clk_whole != NULL) {\
        CGRect clk_r = CGRectIntegral(CGContextConvertRectToDeviceSpace(graphicsPort, rect));\
        clk_part = CGImageCreateWithImageInRect(clk_whole, clk_r);\
        CGImageRelease(clk_whole);\
    }\
    self = [self initWithCGImage: clk_part];\
    CGImageRelease(clk_part);/
# ClokeOS: colorAtX:y: (Ursprung oben links) über ein 1x1-Bitmap; war nicht umgesetzt
/^- \(NSColor \*\) colorAtX: \(NSInteger\) x y: \(NSInteger\) y \{$/,/^\}$/c\
- (NSColor *) colorAtX: (NSInteger) x y: (NSInteger) y {\
    unsigned char p[4] = {0, 0, 0, 0};\
    if (x < 0 || y < 0 || x >= [self pixelsWide] || y >= [self pixelsHigh])\
        return nil;\
    CGImageRef part = CGImageCreateWithImageInRect([self CGImage], CGRectMake(x, y, 1, 1));\
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();\
    CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);\
    CGColorSpaceRelease(cs);\
    if (part != NULL \&\& c != NULL)\
        CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), part);\
    if (c != NULL)\
        CGContextRelease(c);\
    if (part != NULL)\
        CGImageRelease(part);\
    CGFloat a = p[3] / 255.0;\
    return a > 0 ? [NSColor colorWithDeviceRed: p[0] / 255.0 / a green: p[1] / 255.0 / a blue: p[2] / 255.0 / a alpha: a]\
                 : [NSColor colorWithDeviceRed: 0 green: 0 blue: 0 alpha: 0];\
}
# ClokeOS: @2x-Dateien in Punkten (siehe NSImageRep.m.sed)
/^\+ \(NSArray \*\) imageRepsWithContentsOfFile: \(NSString \*\) path \{$/i\
extern NSArray *_clkScaledReps(NSArray *reps, NSString *path);
/^\+ \(NSArray \*\) imageRepsWithContentsOfFile: \(NSString \*\) path \{$/,/^\}$/s/^        return \[self imageRepsWithData: data\];$/        return _clkScaledReps([self imageRepsWithData: data], path);/
# ClokeOS: getPixel:/setPixel: für 1 bis 16 Bit je Kanal, gemischt oder in Ebenen (Ursprung oben links; 16 Bit in der Reihenfolge des Rechners)
/^- \(void\) getPixel: \(NSUInteger\[\]\) pixel atX: \(NSInteger\) x y: \(NSInteger\) y \{$/,/^\}$/c\
- (void) _clkPixel: (NSUInteger *) pixel atX: (NSInteger) x y: (NSInteger) y write: (BOOL) write {\
    if (x < 0 || y < 0 || x >= [self pixelsWide] || y >= [self pixelsHigh])\
        return;\
    [self createBitmapIfNeeded];\
    NSInteger bits = [self bitsPerSample];\
    if (bits <= 0 || bits > 16 || _bitmapPlanes == NULL)\
        return;\
    for (int i = 0; i < _samplesPerPixel; i++) {\
        unsigned char *row = _bitmapPlanes[_isPlanar ? i : 0];\
        if (row == NULL)\
            continue;\
        row += _bytesPerRow * y;\
        NSInteger bit = _isPlanar ? x * bits : x * _bitsPerPixel + i * bits;\
        if (bits == 16) {\
            uint16_t *p = (uint16_t *) (row + bit \/ 8);\
            if (write)\
                *p = pixel[i];\
            else\
                pixel[i] = *p;\
        } else {\
            int shift = 8 - bits - bit % 8, mask = (1 << bits) - 1;\
            if (shift < 0)\
                continue;\
            unsigned char *p = row + bit \/ 8;\
            if (write)\
                *p = (*p \& ~(mask << shift)) | ((pixel[i] \& mask) << shift);\
            else\
                pixel[i] = (*p >> shift) \& mask;\
        }\
    }\
}\
\
- (void) getPixel: (NSUInteger[]) pixel atX: (NSInteger) x y: (NSInteger) y {\
    [self _clkPixel: pixel atX: x y: y write: NO];\
}
/^- \(void\) setPixel: \(NSUInteger\[\]\) pixel atX: \(NSInteger\) x y: \(NSInteger\) y \{$/,/^\}$/c\
- (void) setPixel: (NSUInteger[]) pixel atX: (NSInteger) x y: (NSInteger) y {\
    [self _clkPixel: pixel atX: x y: y write: YES];\
}
# ClokeOS: canInitWithData: stürzte bei leeren und unbekannten Daten ab (CFRelease(NULL)); Logic Pros Sampler prüft so seine Bilder.
/^\+ \(BOOL\) canInitWithData: \(NSData \*\) data \{$/,/^\}$/{
s/^    BOOL result = \(imageSource != NULL\) \? YES : NO;$/    if (imageSource == NULL)\
        return NO;\
    BOOL result = CGImageSourceGetCount(imageSource) > 0;/
}
s/^        CFRelease\(properties\);$/        if (properties != NULL)\
            CFRelease(properties);/
s/^(                )properties, (kCGImagePropertyDPI(Width|Height)\) copy\] autorelease\];)$/\1properties ?: (CFDictionaryRef) [NSDictionary dictionary], \2/
