# ClokeOS: ein kaputtes JPEG ergibt kein Bild, statt beim Freigeben abzustürzen (CFRelease(NULL); Test imi)
s/^    CFRelease\(_pixelData\);$/    if (_pixelData != NULL)\
        CFRelease(_pixelData);/
