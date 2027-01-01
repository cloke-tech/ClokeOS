# Farbraum-Namen, die Darling nicht kennt (Werte vom Mac), und der Name eines Farbraums
/^CGColorSpaceRef CGColorSpaceRetain\(/i\
const CFStringRef kCGColorSpaceCoreMedia709 = CFSTR("kCGColorSpaceCoreMedia709");\
const CFStringRef kCGColorSpaceDisplayP3_HLG = CFSTR("kCGColorSpaceDisplayP3_HLG");\
const CFStringRef kCGColorSpaceDisplayP3_PQ = CFSTR("kCGColorSpaceDisplayP3_PQ");\
const CFStringRef kCGColorSpaceExtendedDisplayP3 = CFSTR("kCGColorSpaceExtendedDisplayP3");\
const CFStringRef kCGColorSpaceExtendedITUR_2020 = CFSTR("kCGColorSpaceExtendedITUR_2020");\
const CFStringRef kCGColorSpaceExtendedLinearDisplayP3 = CFSTR("kCGColorSpaceExtendedLinearDisplayP3");\
const CFStringRef kCGColorSpaceExtendedLinearITUR_2020 = CFSTR("kCGColorSpaceExtendedLinearITUR_2020");\
const CFStringRef kCGColorSpaceExtendedRange = CFSTR("kCGColorSpaceExtendedRange");\
const CFStringRef kCGColorSpaceITUR_2020_sRGBGamma = CFSTR("kCGColorSpaceITUR_2020_sRGBGamma");\
const CFStringRef kCGColorSpaceITUR_2100_HLG = CFSTR("kCGColorSpaceITUR_2100_HLG");\
const CFStringRef kCGColorSpaceITUR_2100_PQ = CFSTR("kCGColorSpaceITUR_2100_PQ");\
const CFStringRef kCGColorSpaceITUR_709_HLG = CFSTR("kCGColorSpaceITUR_709_HLG");\
const CFStringRef kCGColorSpaceITUR_709_PQ = CFSTR("kCGColorSpaceITUR_709_PQ");\
const CFStringRef kCGColorSpaceLinearDisplayP3 = CFSTR("kCGColorSpaceLinearDisplayP3");\
const CFStringRef kCGColorSpaceLinearITUR_2020 = CFSTR("kCGColorSpaceLinearITUR_2020");\
const CFStringRef kCGColorSpaceDisplayP3_PQ_EOTF = CFSTR("kCGColorSpaceDisplayP3_PQ");\
const CFStringRef kCGColorSpaceITUR_2020_HLG = CFSTR("kCGColorSpaceITUR_2100_HLG");\
const CFStringRef kCGColorSpaceITUR_2020_PQ = CFSTR("kCGColorSpaceITUR_2100_PQ");\
const CFStringRef kCGColorSpaceITUR_2020_PQ_EOTF = CFSTR("kCGColorSpaceITUR_2100_PQ");\

$a\
\
@implementation O2ColorSpace (ClkName)\
/* Gerätefarbräume heißen auch bei Apple; "" steht für einen Farbraum ohne Namen (cgmore.m) */\
- (CFStringRef) clkName {\
    if (_name != NULL)\
        return CFStringGetLength(_name) != 0 ? _name : NULL;\
    if ([self class] != [O2ColorSpace class])\
        return NULL;\
    return _type == kO2ColorSpaceModelRGB ? CFSTR("kCGColorSpaceDeviceRGB") : _type == kO2ColorSpaceModelMonochrome ? CFSTR("kCGColorSpaceDeviceGray")\
            : _type == kO2ColorSpaceModelCMYK ? CFSTR("kCGColorSpaceDeviceCMYK") : NULL;\
}\
@end\
\
CFStringRef CGColorSpaceCopyName(CGColorSpaceRef space) {\
    CFStringRef n = [(O2ColorSpace *) space clkName];\
    return n ? CFRetain(n) : NULL;\
}\
\
CFStringRef CGColorSpaceGetName(CGColorSpaceRef space) {\
    return [(O2ColorSpace *) space clkName];\
}
