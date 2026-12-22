# ClokeOS: Einträge heutiger .icns-Dateien (ic07 bis ic14) sind fertige PNG-Bilder. Darling kannte nur die alten Formate und dekodierte PNG
# nie: Programmsymbole blieben leer (Logic Pro: ic13, ic11, ic07). Jetzt über den PNG-Leser; ARGB-Einträge (ic04/ic05) werden übergangen.
s/^#import <Onyx2D\/O2ImageSource_ICNS.h>$/&\
#import <Onyx2D\/O2ImageSource.h>/
/^- \(void\) parseIcon \{$/,/^\}$/s/^    uint32_t length = nextUnsigned32\(self\) - 8;$/&\
    if (length > 8 \&\& _position + length <= _length \&\& memcmp(_bytes + _position, "\\x89PNG", 4) == 0) {\
        NSData *png = [NSData dataWithBytes: _bytes + _position length: length];\
        O2DataProvider *clk_dp = O2DataProviderCreateWithCFData((CFDataRef) png);\
        O2ImageSource *clk_src = (O2ImageSource *) [O2ImageSource newImageSourceWithDataProvider: clk_dp options: nil];\
        O2Image *clk_img = [clk_src createImageAtIndex: 0 options: nil];\
        if (clk_img != nil) {\
            [_images addObject: clk_img];\
            O2ImageRelease(clk_img);\
        }\
        [clk_src release];\
        O2DataProviderRelease(clk_dp);\
        _position += length;\
        return;\
    }/
