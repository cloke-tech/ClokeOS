# ClokeOS: ein kaputtes JPEG ergibt kein Bild (NULL) statt eines Bildes ohne Daten (Test imi)
s/^    O2ImageDecoderRef decoder = createImageDecoderWithDataProvider\(_provider\);$/&\
    if (decoder == nil)\
        return NULL;/
