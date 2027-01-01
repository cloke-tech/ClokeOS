# ClokeOS: CTFontCreateWithName(AndOptions) liefert ein NSFont (bei Apple sind CTFont und NSFont dasselbe Objekt; Logic Pro reicht
# CTFonts als NSFontAttributeName weiter und NSFonts an CT-Funktionen). Wie bei Apple nie NULL: unbekannte Namen ergeben die
# Systemschrift. NSFont wird zur Laufzeit gesucht (CoreText bindet AppKit nicht); die von CTFont*-Abfragen benutzten KTFont-Methoden
# (copyName, boundingRect) ergänzt macapps/appkit/modern.m an NSFont. CTFontCopyPostScriptName nimmt fontName.
s/^(#import <CoreText\/CTFont.h>)$/\1\n#import <objc\/runtime.h>\n#import <objc\/message.h>\n#import <CoreText\/KTFont.h>\nstatic CTFontRef clk_nsfont(CFStringRef name, CGFloat size) {\n    Class nsfont = objc_getClass("NSFont");\n    if (nsfont == Nil)\n        return NULL;\n    if (size <= 0)\n        size = 12;\n    id f = name ? ((id (*)(id, SEL, id, CGFloat)) objc_msgSend)(nsfont, sel_registerName("fontWithName:size:"), (id) name, size) : nil;\n    if (f == nil)\n        f = ((id (*)(id, SEL, CGFloat)) objc_msgSend)(nsfont, sel_registerName("systemFontOfSize:"), size);\n    return (CTFontRef) CFRetain((CFTypeRef) f);\n}\nstatic KTFont *clk_ktfont(CTFontRef font) {\n    Class c = objc_getClass("NSFont");\n    void *kt = NULL;\n    if (c != Nil \&\& [(id) font isKindOfClass: c])\n        object_getInstanceVariable((id) font, "_ctFont", \&kt);\n    return kt ? (KTFont *) kt : (KTFont *) font;\n}/
/^CTFontRef CTFontCreateWithName\(CFStringRef name, CGFloat size, const CGAffineTransform \*matrix\)$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$//
s/^    return nil;$/    return clk_nsfont(name, size);/
}
/^CTFontRef CTFontCreateWithNameAndOptions\(CFStringRef name, CGFloat size,$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$//
s/^    return nil;$/    return clk_nsfont(name, size);/
}
/^CFStringRef CTFontCopyPostScriptName\(CTFontRef font\)$/,/^\}$/{
s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$//
s/^    return nil;$/    id f = (id) font;\n    if ([f respondsToSelector: sel_registerName("fontName")])\n        return (CFStringRef) [((id (*)(id, SEL)) objc_msgSend)(f, sel_registerName("fontName")) copy];\n    return [font copyName];/
}
# ClokeOS: CTFontGetBoundingRectsForGlyphs war ein Platzhalter (leere Rechtecke). Jetzt die Umrisse je Glyphe über die FreeType-Schrift
# (KTFont_FT getBoundingRects:…) und als Ergebnis ihre Vereinigung. Logic Pros Zahlenfelder (Transportanzeige, Inspektor) richten ihre
# Ziffern danach aus und blieben ohne sie leer.
/^CGRect CTFontGetBoundingRectsForGlyphs\(CTFontRef font, CTFontOrientation orientation,$/,/^\}$/s/^    printf\("STUB %s\\n", __PRETTY_FUNCTION__\);$/    CGRect clk_tmp[count > 0 ? count : 1];\
    CGRect *clk_r = boundingRects ? boundingRects : clk_tmp;\
    if (font == NULL || count <= 0 || glyphs == NULL)\
        return CGRectZero;\
    if (![(id) font respondsToSelector: @selector(getBoundingRects:forGlyphs:count:)])\
        return CGRectZero;\
    [(id) font getBoundingRects: clk_r forGlyphs: glyphs count: count];\
    CGRect clk_u = CGRectNull;\
    for (CFIndex i = 0; i < count; i++)\
        if (!CGRectIsEmpty(clk_r[i]))\
            clk_u = CGRectUnion(clk_u, clk_r[i]);\
    return CGRectIsNull(clk_u) ? CGRectZero : clk_u;/
# ClokeOS: CTFontCreateUIFontForLanguage lieferte nur für Menütitel und -einträge eine Schrift, für die übrigen 25 Arten NULL. Logic Pro holt
# Schriften mit Namen "System-Regular" usw. darüber (MAFontWithNameAndSize) und lässt den Text bei NULL weg: alle Regionsnamen fehlten. Jetzt wie bei
# Apple für jede Art eine Schrift, Größe 0 heißt Standardgröße (Tabelle auf dem Mac gemessen, Arten 0-27), außerhalb NULL.
/^CTFontRef CTFontCreateUIFontForLanguage\(CTFontUIFontType uiFontType,$/i\
static id clk_msg(id o, const char *sel) {\
    SEL s = sel_registerName(sel);\
    return [o respondsToSelector: s] ? ((id (*)(id, SEL)) objc_msgSend)(o, s) : nil;\
}\
static NSString *clk_fontname(CTFontRef font) {\
    NSString *n = clk_msg((id) font, "fontName");\
    return n ? n : [(NSString *) [(id) font copyName] autorelease];\
}\
static CTFontSymbolicTraits clk_traits(CTFontRef font) {\
    NSString *n = [clk_fontname(font) lowercaseString];\
    CTFontSymbolicTraits t = 0;\
    if (n == nil)\
        return 0;\
    if ([n rangeOfString: @"bold"].location != NSNotFound || [n rangeOfString: @"heavy"].location != NSNotFound || [n rangeOfString: @"black"].location != NSNotFound)\
        t |= kCTFontBoldTrait;\
    if ([n rangeOfString: @"italic"].location != NSNotFound || [n rangeOfString: @"oblique"].location != NSNotFound)\
        t |= kCTFontItalicTrait;\
    if ([n rangeOfString: @"mono"].location != NSNotFound || [n rangeOfString: @"menlo"].location != NSNotFound || [n rangeOfString: @"courier"].location != NSNotFound)\
        t |= kCTFontMonoSpaceTrait;\
    return t;\
}\

/^CTFontRef CTFontCreateUIFontForLanguage\(CTFontUIFontType uiFontType,$/,/^\}$/{
s/^    return \(CTFontRef\)\[\[KTFont alloc\] initWithUIFontType: uiFontType$/    static const struct { unsigned char size, bold; } clk_ui[] = {\
        { 12, 0 }, { 10, 0 }, { 13, 0 }, { 13, 1 }, { 11, 0 }, { 11, 1 }, { 9, 0 }, { 9, 1 }, { 12, 0 }, { 13, 0 }, { 10, 0 }, { 13, 0 }, { 13, 0 }, { 13, 0 },\
        { 13, 0 }, { 13, 1 }, { 13, 0 }, { 11, 0 }, { 13, 1 }, { 9, 0 }, { 9, 1 }, { 11, 0 }, { 10, 0 }, { 13, 0 }, { 11, 0 }, { 11, 0 }, { 12, 0 }, { 13, 0 } };\
    unsigned clk_t = (unsigned) uiFontType;\
    if (clk_t >= sizeof clk_ui \/ sizeof *clk_ui)\
        return NULL;\
    static __thread int clk_deep;   \/* systemFontOfSize: kommt wieder hierher; ohne ladbare Schrift sonst endlos *\/\
    if (clk_deep)\
        return NULL;\
    clk_deep = 1;\
    CTFontRef clk_f = clk_nsfont(clk_t == 0 ? CFSTR("Helvetica") : clk_t == 1 ? CFSTR("Menlo") : clk_ui[clk_t].bold ? CFSTR("San Francisco Bold") : CFSTR("San Francisco"),\
                                 size > 0 ? size : clk_ui[clk_t].size);\
    clk_deep = 0;\
    if (clk_f != NULL)\
        return clk_f;\
&/
}
# ClokeOS: Kopien, Merkmale und Namen einer Schrift (waren Platzhalter mit NULL). Fett und kursiv über den Namen der Schrift.
/^CTFontRef CTFontCreateCopyWithAttributes\(CTFontRef font, CGFloat size,$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    if (font == NULL)\
        return NULL;\
    return clk_nsfont((CFStringRef) clk_fontname(font), size > 0 ? size : CTFontGetSize(font));/
}
/^CTFontRef CTFontCreateCopyWithSymbolicTraits\(CTFontRef font, CGFloat size,$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    if (font == NULL)\
        return NULL;\
    CTFontSymbolicTraits clk_want = (clk_traits(font) \& ~symTraitMask) | (symTraitValue \& symTraitMask);\
    NSString *clk_n = clk_fontname(font);\
    for (NSString *clk_s in [NSArray arrayWithObjects: @" Bold", @"-Bold", @" Italic", @"-Italic", @"Bold", @"Italic", nil])\
        clk_n = [clk_n stringByReplacingOccurrencesOfString: clk_s withString: @""];\
    if (clk_want \& (kCTFontBoldTrait | kCTFontItalicTrait))\
        clk_n = [NSString stringWithFormat: @"%@%s%s", clk_n, (clk_want \& kCTFontBoldTrait) ? " Bold" : "", (clk_want \& kCTFontItalicTrait) ? " Italic" : ""];\
    return clk_nsfont((CFStringRef) clk_n, size > 0 ? size : CTFontGetSize(font));/
}
/^CTFontRef CTFontCreateForString(WithLanguage)?\(CTFontRef currentFont, CFStringRef string,.*$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    return (CTFontRef) [(id) currentFont retain];/
}
/^CTFontSymbolicTraits CTFontGetSymbolicTraits\(CTFontRef font\)$/,/^\}$/{
/^    printf\("STUB/d
s/^    return .*;$/    return clk_traits(font);/
}
/^CFStringRef CTFontCopyFamilyName\(CTFontRef font\)$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    NSString *clk_n = clk_fontname(font);   \/* nicht -[NSFont familyName]: das braucht eine Bildschirmverbindung *\/\
    for (NSString *clk_s in [NSArray arrayWithObjects: @"Italic", @"Oblique", @"Semibold", @"SemiBold", @"Bold", @"Medium", @"Regular", nil])\
        clk_n = [clk_n stringByReplacingOccurrencesOfString: clk_s withString: @""];\
    return (CFStringRef) [[clk_n stringByTrimmingCharactersInSet: [NSCharacterSet characterSetWithCharactersInString: @" -"]] copy];/
}
/^CFStringRef CTFontCopyDisplayName\(CTFontRef font\)$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    return CTFontCopyFullName(font);/
}
/^CTFontDescriptorRef CTFontCopyFontDescriptor\(CTFontRef font\)$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    return (CTFontDescriptorRef) [clk_msg((id) font, "fontDescriptor") retain];/
}
/^CTFontRef CTFontCreateWithFontDescriptor(AndOptions)?\(CTFontDescriptorRef descriptor, CGFloat size,$/,/^\}$/{
/^    printf\("STUB/d
s/^    return nil;$/    SEL clk_s = sel_registerName("fontWithDescriptor:size:");\
    id clk_f = descriptor ? ((id (*)(id, SEL, id, CGFloat)) objc_msgSend)((id) objc_getClass("NSFont"), clk_s, (id) descriptor, size) : nil;\
    return clk_f ? (CTFontRef) [clk_f retain] : clk_nsfont(NULL, size);/
}
# ClokeOS: ein CTFont ist oft ein NSFont. Dessen Glyphen-Methoden heißen gleich, nehmen aber NSGlyph (32 Bit) statt CGGlyph (16 Bit): Breiten wurden
# aus je zwei zusammengezogenen Zeichen gelesen, getGlyphs: schrieb doppelt so viel, wie der Aufrufer Platz hat (Logic Pros Wertefelder "1 127"
# standen zu eng). Für alles mit Glyphen daher die KTFont darunter nehmen. Die Breitensumme begann mit Zufall.
/^bool CTFontGetGlyphsForCharacters\(|^double CTFontGetAdvancesForGlyphs\(|^CGRect CTFontGetBoundingRectsForGlyphs\(/,/^\}$/{
s/\[font getAdvancements: advances forGlyphs: glyphs count: count\];$/if (font == NULL || glyphs == NULL || count <= 0)\
        return 0;\
    CGSize clk_tmp[advances ? 1 : count];\
    if (advances == NULL)\
        advances = clk_tmp;\
    [clk_ktfont(font) getAdvancements: advances forGlyphs: glyphs count: count];/
s/^    double sum;$/    double sum = 0;/
s/\[font getGlyphs: glyphs forCharacters: characters length: count\];$/[clk_ktfont(font) getGlyphs: glyphs forCharacters: characters length: count];\
    for (CFIndex i = 0; i < count; i++)\
        if (glyphs[i] == 0)\
            return NO;/
s/\[\(id\) font respondsToSelector: /[clk_ktfont(font) respondsToSelector: /
s/\[\(id\) font getBoundingRects: /[clk_ktfont(font) getBoundingRects: /
}
# Platzhalter, die appkit/ctstyles.m umsetzt: unter anderem Namen (statisch, unbenutzt)
s/^(CFTypeRef CTFontCopyAttribute|CFDictionaryRef CTFontCopyTraits|CFStringRef _Nullable CTFontCopyName|CFStringRef CTFontCopyLocalizedName)\(/static __attribute__((unused)) \1_alt(/
# Typnummern vergibt appkit/typeids.m
/^CFTypeID CTFontGetTypeID\(void\)$/,/^\}$/d
# ClokeOS: Glyphen einzeln an Positionen im Textraum, Textposition und -matrix bleiben (Test txm); CGFont zur CTFont
/^void CTFontDrawGlyphs\(/,/^\}$/{
/printf\("STUB/c\
    if (font == NULL || glyphs == NULL || positions == NULL || context == NULL) return;\
    CGFontRef clk_cg = CTFontCopyGraphicsFont(font, NULL);\
    CGAffineTransform clk_tm = CGContextGetTextMatrix(context);\
    CGContextSaveGState(context);\
    CGContextSetFont(context, clk_cg);\
    CGContextSetFontSize(context, CTFontGetSize(font));\
    for (size_t i = 0; i < count; i++) {\
        CGSize none = CGSizeZero;\
        CGPoint p = CGPointApplyAffineTransform(positions[i], clk_tm);\
        CGContextSetTextPosition(context, p.x, p.y);\
        CGContextShowGlyphsWithAdvances(context, glyphs + i, &none, 1);\
    }\
    CGContextRestoreGState(context);\
    CGContextSetTextMatrix(context, clk_tm);\
    CGFontRelease(clk_cg);
}
/^CGFontRef CTFontCopyGraphicsFont\(/,/^\}$/{
/printf\("STUB/c\
    CGFontRef clk_cg = NULL;\
    KTFont *clk_kt = font ? clk_ktfont(font) : nil;\
    if (clk_kt == nil) return NULL;\
    object_getInstanceVariable(clk_kt, "_font", (void **) &clk_cg);\
    if (attributes) *attributes = CTFontCopyFontDescriptor(font);\
    return CGFontRetain(clk_cg);
/^    return nil;$/d
}
