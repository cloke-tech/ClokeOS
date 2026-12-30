# ClokeOS: Bildeigenschaften wie bei Apple auch unter "{TIFF}" (ImageDescription, Software, Orientation). Logic Pro liest seine
# GUI-Kataloge so: TIFF-Dateien, deren ImageDescription eine Plist mit den Bildteilen enthält.
s/^(    \[result setObject: \[NSNumber numberWithDouble: _yResolution\])$/    {\n        NSMutableDictionary *tiff = [NSMutableDictionary dictionary];\n        if (_imageDescription) [tiff setObject: _imageDescription forKey: @"ImageDescription"];\n        if (_software) [tiff setObject: _software forKey: @"Software"];\n        if (_orientation) [tiff setObject: [NSNumber numberWithUnsignedInt: _orientation] forKey: @"Orientation"];\n        [result setObject: tiff forKey: @"{TIFF}"];\n    }\n\1/
# ClokeOS: alle üblichen Arten von TIFF dekodieren (macapps/appkit/tiffpixels.m); die alte Fassung dahinter bleibt ungenutzt
s/^@implementation O2TIFFImageDirectory$/typedef struct {\
    unsigned width, height, bits, spp, format, photometric, planar, compression, predictor, rowsPerStrip, extra, strips, *offsets, *counts, mapSize, *map;\
    BOOL big;\
} ClkTIFF;\
BOOL ClkTIFFPixels(const ClkTIFF *t, NSData *file, unsigned char *out);\
\
&\
- (BOOL) _clkHasAlpha {\
    unsigned color = _photometricInterpretation == 2 ? 3 : _photometricInterpretation == 5 ? 4 : 1;\
    return _samplesPerPixel > color;\
}/
/^- \(BOOL\) getRGBAImageBytes: /,/^}$/s/^    const unsigned char \*bytes = \[data bytes\];$/    {\
        ClkTIFF t = {_imageWidth, _imageLength, _sizeOfBitsPerSample ? _bitsPerSample[0] : 1, _samplesPerPixel ?: 1, _sizeOfSampleFormats ? _sampleFormats[0] : 1,\
                     _photometricInterpretation, _planarConfiguration, _compression ?: 1, _predictor, _rowsPerStrip, _sizeOfExtraSamples ? _extraSamples[0] : 1,\
                     MIN(_sizeOfStripOffsets, _sizeOfStripByteCounts), _stripOffsets, _stripByteCounts, _sizeOfColorMap, _colorMap, [data length] > 0 \&\& *(const char *) [data bytes] == 'M'};\
        return ClkTIFFPixels(\&t, data, pixelBytes);\
    }\
&/
