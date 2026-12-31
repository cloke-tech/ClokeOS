# ClokeOS: CGColorSpaceCreateWithName kannte nur sRGB und Display P3, für alle anderen Namen kam NULL (Absturz in CGColorCreate). Die
# benannten Räume werden auf das passende Gerätemodell abgebildet (Onyx2D rechnet keine Profile um); erfundene Namen geben wie bei Apple NULL.
/^O2ColorSpaceRef O2ColorSpaceCreateWithName\(CFStringRef name\) \{$/,/^\}$/{
s/^    printf\("CALLED: O2ColorSpaceCreateWithName\\n"\);$/    if (name == NULL)\
        return NULL;/
s/^        cs->_type = kO2ColorSpaceModelRGB;$/&\
        cs->_name = kO2ColorSpaceDisplayP3;/
/^    printf\("unknown color space name\\n"\);$/d
s/^    CFShow\(name\);$/    static NSArray *rgb, *gray;\
    if (rgb == nil) {\
        gray = [[NSArray alloc] initWithObjects: @"GenericGray", @"GenericGrayGamma2_2", @"ExtendedGray", @"LinearGray", @"ExtendedLinearGray", nil];\
        rgb = [[NSArray alloc] initWithObjects: @"GenericRGB", @"GenericRGBLinear", @"AdobeRGB1998", @"ExtendedSRGB", @"LinearSRGB", @"ExtendedLinearSRGB",\
                @"DCIP3", @"ROMMRGB", @"ITUR_709", @"ITUR_2020", @"ACESCGLinear", @"DisplayP3", @"ExtendedDisplayP3", @"LinearDisplayP3",\
                @"ExtendedLinearDisplayP3", @"ExtendedITUR_2020", @"LinearITUR_2020", @"ExtendedLinearITUR_2020", @"CoreMedia709",\
                @"DisplayP3_HLG", @"DisplayP3_PQ", @"ExtendedRange", @"ITUR_2020_sRGBGamma", @"ITUR_2100_HLG", @"ITUR_2100_PQ", @"ITUR_709_HLG", @"ITUR_709_PQ", nil];\
    }\
    NSString *kind = (NSString *) name;\
    if ([kind hasPrefix: @"kCGColorSpace"])\
        kind = [kind substringFromIndex: 13];\
    O2ColorSpaceRef named = [gray containsObject: kind] ? [[O2ColorSpace alloc] initWithDeviceGray]\
            : [rgb containsObject: kind]                ? [[O2ColorSpace alloc] initWithDeviceRGB]\
            : [kind isEqualToString: @"GenericCMYK"]    ? [[O2ColorSpace alloc] initWithDeviceCMYK] : nil;\
    if ([kind isEqualToString: @"GenericLab"] || [kind isEqualToString: @"GenericXYZ"]) {\
        named = [[O2ColorSpace alloc] initWithDeviceRGB];\
        named->_type = [kind hasSuffix: @"Lab"] ? kO2ColorSpaceModelLab : 7;\
    }\
    if (named != nil) {\
        named->_name = (CFStringRef) [(NSString *) name copy];\
        return named;\
    }/
}
# Lab und XYZ haben drei Anteile
/^size_t O2ColorSpaceGetNumberOfComponents\(/,/^\}$/s/^    case kO2ColorSpaceModelRGB:$/&\
    case kO2ColorSpaceModelLab:\
    case 7:/
