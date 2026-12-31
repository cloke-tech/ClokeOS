# ClokeOS: Versalhöhe und x-Höhe aus der OS/2-Tabelle der Schrift (sCapHeight, sxHeight) wie bei Apple; Cocotron setzte beide auf
# face->height (die ganze Zeilenhöhe, etwa 1,2 em). Fehlt die Tabelle oder ihr Wert (alte OS/2-Fassung < 2), 0,7 em bzw. 0,5 em.
# Logic Pro richtet die Ziffern seiner Zahlenfelder (Transportanzeige, Inspektor) an diesen Maßen aus.
s/^    _capHeight = face->height;$/    {\
        TT_OS2 *clk_os2 = (TT_OS2 *) FT_Get_Sfnt_Table(face, FT_SFNT_OS2);\
        _capHeight = (clk_os2 \&\& clk_os2->version >= 2 \&\& clk_os2->sCapHeight > 0) ? clk_os2->sCapHeight : face->units_per_EM * 0.7;\
        _xHeight = (clk_os2 \&\& clk_os2->version >= 2 \&\& clk_os2->sxHeight > 0) ? clk_os2->sxHeight : face->units_per_EM * 0.5;\
    }/
/^    _xHeight = face->height;$/d
s/^#import <Onyx2D\/O2Font_freetype.h>$/#import <Onyx2D\/O2Font_freetype.h>\
#include <ft2build.h>\
#include FT_TRUETYPE_TABLES_H/
# ClokeOS: Apples Systemschrift heißt hier "San Francisco", ".SFNS…", ".AppleSystemUIFont", "SF Pro…"; fontconfig kennt keinen der Namen und nahm
# DejaVu Sans (rund 15 % breiter: Beschriftungen in Mac-Programmen waren abgeschnitten). Jetzt Inter, die Oberflächenschrift von ClokeOS
# (/System/Library/Fonts/Inter), mit fast denselben Maßen wie SF; Strichstärke und Kursiv aus dem Namen. Ohne Inter wie bisher.
/^\+ \(NSString \*\) filenameForPattern: \(NSString \*\) pattern \{$/i\
/* Datei und Nummer der Schrift mit genau diesem PostScript-Namen (auch vom Programm angemeldete); "Name-Schnitt" versteht FcNameParse falsch */\
static NSString *clkFileForPostscript(NSString *name, int *index) {\
    if ([name length] == 0 || [name rangeOfString: @":"].location != NSNotFound) return nil;\
    FcPattern *p = FcPatternBuild(NULL, "postscriptname", FcTypeString, [name UTF8String], NULL);\
    FcObjectSet *o = FcObjectSetBuild(FC_FILE, FC_INDEX, NULL);\
    FcFontSet *s = FcFontList(O2FontSharedFontConfig(), p, o);\
    NSString *r = nil;\
    FcChar8 *file = NULL;\
    int i = 0;\
    /* dieselbe Schrift kann aus mehreren Ordnern angemeldet sein; über 0xffff: Schnitt einer variablen Schrift (NotoSansCJKjp-Bold),\
     * den nimmt FT_New_Face mit demselben Index; eine eigene Datei geht vor */\
    for (int k = 0, n = s != NULL ? s->nfont : 0; r == nil && k < 2 * n; k++) {\
        if (FcPatternGetInteger(s->fonts[k % n], FC_INDEX, 0, &i) != FcResultMatch) i = 0;\
        if (i >= 0 && (i <= 0xffff || k >= n) && FcPatternGetString(s->fonts[k % n], FC_FILE, 0, &file) == FcResultMatch) { *index = i; r = [NSString stringWithUTF8String: (char *) file]; }\
    }\
    if (s != NULL) FcFontSetDestroy(s);\
    FcObjectSetDestroy(o);\
    FcPatternDestroy(p);\
    return r;\
}\
\
static NSString *clkSystemFontPattern(NSString *name) {\
    NSString *n = [[[name lowercaseString] stringByReplacingOccurrencesOfString: @" " withString: @""]\
            stringByReplacingOccurrencesOfString: @"-" withString: @""];\
    if ([n hasPrefix: @"."])\
        n = [n substringFromIndex: 1];\
    if (!([n hasPrefix: @"sanfrancisco"] || [n hasPrefix: @"sfns"] || [n hasPrefix: @"sfpro"] || [n hasPrefix: @"sfcompact"] ||\
          [n hasPrefix: @"sfui"] || [n hasPrefix: @"applesystemui"] || [n hasPrefix: @"lucidagrande"]))\
        return name;\
    if ([n hasPrefix: @"sfnsmono"])\
        return @"Source Code Pro";\
    NSString *w = @"";\
    static NSString *const map[][2] = { { @"semibold", @":semibold" }, { @"demi", @":semibold" }, { @"extrabold", @":extrabold" },\
        { @"heavy", @":extrabold" }, { @"black", @":black" }, { @"bold", @":bold" }, { @"emphasized", @":bold" }, { @"medium", @":medium" },\
        { @"ultralight", @":thin" }, { @"thin", @":extralight" }, { @"light", @":light" } };\
    for (int i = 0; i < (int) (sizeof map / sizeof *map); i++)\
        if ([n rangeOfString: map[i][0]].location != NSNotFound) {\
            w = map[i][1];\
            break;\
        }\
    BOOL italic = [n rangeOfString: @"italic"].location != NSNotFound || [n rangeOfString: @"oblique"].location != NSNotFound;\
    return [NSString stringWithFormat: @"Inter%@%@", w, italic ? @":italic" : @""];\
}\

s/^    FcPattern \*pat = FcNameParse\(\(unsigned char \*\) \[pattern UTF8String\]\);$/    pattern = clkSystemFontPattern(pattern);\
&/
# ClokeOS: Inter mit den Zeilenmaßen von Apples SF (NSFont ascender/descender am Mac: 0,9668/-0,2109 em): Beschriftungen aus Nibs sind genau so hoch, mit Inters
# eigenen Maßen (0,969/-0,241 em) war z. B. das "g" in Logic Pros Startfenster unten abgeschnitten.
/^    _leading = 0;$/a\
    if (face->family_name \&\& strncmp(face->family_name, "Inter", 5) == 0) {\
        _ascent = face->units_per_EM * 0.9668;\
        _descent = -face->units_per_EM * 0.2109;\
    }
# Schrifttabellen (CGFontCopyTableForTag): die Methode gab es nur als abstrakte
/^- \(FT_Face\) face \{$/i\
- (NSData *) copyTableForTag: (uint32_t) tag {\
    FT_ULong n = 0;\
    if (FT_Load_Sfnt_Table(_face, tag, 0, NULL, \&n) != 0 || n == 0) return nil;\
    NSMutableData *d = [[NSMutableData alloc] initWithLength: n];\
    if (FT_Load_Sfnt_Table(_face, tag, 0, [d mutableBytes], \&n) != 0) { [d release]; return nil; }\
    return d;\
}\

# Zeichenvorrat der Schrift: die Methode gab es nur als abstrakte (nil). AppKit hielt damit jedes Zeichen für fehlend und öffnete auf der Suche
# nach Ersatz beim ersten Text alle installierten Schriften, ohne je eine zu finden. Nur die BMP, AppKit fragt mit unichar.
/^- \(FT_Face\) face \{$/i\
- (NSCharacterSet *) coveredCharacterSet {\
    static NSMutableDictionary *cache = nil;\
    NSString *key = [NSString stringWithFormat: @"%s|%s|%ld|%ld", _face->family_name ? _face->family_name : "", _face->style_name ? _face->style_name : "",\
            (long) _face->num_glyphs, (long) _face->face_index];\
    @synchronized([O2Font_freetype class]) {\
        NSCharacterSet *set = [cache objectForKey: key];\
        if (set != nil) return [[set retain] autorelease];\
        FT_CharMap old = _face->charmap;\
        if (FT_Select_Charmap(_face, FT_ENCODING_UNICODE) != 0) return nil;\
        NSMutableData *bits = [NSMutableData dataWithLength: 8192];\
        uint8_t *b = [bits mutableBytes];\
        FT_UInt glyph = 0;\
        for (FT_ULong c = FT_Get_First_Char(_face, \&glyph); glyph != 0 \&\& c < 0x10000; c = FT_Get_Next_Char(_face, c, \&glyph))\
            b[c >> 3] |= 1 << (c \& 7);\
        if (old != NULL) FT_Set_Charmap(_face, old);\
        set = [NSCharacterSet characterSetWithBitmapRepresentation: bits];\
        if (cache == nil) cache = [[NSMutableDictionary alloc] init];\
        if (set != nil) [cache setObject: set forKey: key];\
        return set;\
    }\
}\

# Glyphenbreiten aus der Schrifttabelle statt durch Laden jeder einzelnen Glyphe (Inter: knapp 3000 je Schnitt). Gleiche Werte: an 322047 Glyphen
# der mitgelieferten Schriften geprüft. Schriften ohne solche Tabelle gehen weiter den alten Weg.
s/(#include FT_TRUETYPE_TABLES_H)$/\1\
#include FT_ADVANCES_H/
/^    for \(O2Glyph glyph = 0; glyph < _numberOfGlyphs; glyph\+\+\) \{$/i\
    FT_Fixed *clk_adv = malloc(sizeof(FT_Fixed) * (_numberOfGlyphs ? _numberOfGlyphs : 1));\
    if (clk_adv != NULL \&\& FT_Get_Advances(_face, 0, _numberOfGlyphs, FT_LOAD_NO_SCALE, clk_adv) == 0) {\
        for (size_t g = 0; g < _numberOfGlyphs; g++) _advances[g] = clk_adv[g];\
        free(clk_adv);\
        return;\
    }\
    free(clk_adv);\

# ClokeOS: Systemschrift (San Francisco -> Inter) an der FreeType-Schrift vermerken, damit sie Apples Breiten bekommt (appkit/sysfontmetrics.m)
/^- \(instancetype\) initWithFontName: \(NSString \*\) name \{$/,/^\}$/s/^    return \[self initWithFace: face\];$/    if (name != nil \&\& [clkSystemFontPattern(name) hasPrefix: @"Inter"] \&\& ![name hasPrefix: @"Inter"])\
        ClkFaceSetSystem(face, [name UTF8String]);\
    return [self initWithFace: face];/
s/^@implementation O2Font_freetype$/extern double ClkFaceScale(FT_Face face);\
extern void ClkFaceSetSystem(FT_Face face, const char *requested);\
&/
# Versal- und x-Höhe der Systemschrift wie bei SF (Inter wird dazu passend verkleinert gezeichnet, ClkFaceScale)
s/^    _italicAngle = 0;$/    if (ClkFaceScale(face) != 1) {\
        _capHeight = face->units_per_EM * 0.7046;\
        _xHeight = face->units_per_EM * 0.5262;\
    }\
&/

# PostScript-Name zuerst, mit der richtigen Schrift aus einer Sammlung (.ttc)
s/^    NSString \*filename = \[\[self class\] filenameForPattern: name\];$/    int clkIndex = 0;\
    NSString *filename = clkFileForPostscript(name, \&clkIndex);\
    if (filename == nil) filename = [[self class] clkFilenameForPattern: name index: \&clkIndex];/
s/^        filename = \[\[self class\] filenameForPattern: @""\];$/        filename = [[self class] clkFilenameForPattern: @"" index: \&clkIndex];/
s/^                                 \[filename fileSystemRepresentation\], 0, &face\);$/                                 [filename fileSystemRepresentation], clkIndex, \&face);/
# ClokeOS: Schrift und Schnitt innerhalb der Datei: fontconfig nennt neben der Datei einen Index (untere 16 Bit die Schrift einer Sammlung, darüber der
# benannte Schnitt einer variablen Schrift, so nimmt ihn auch FT_New_Face). Vorher galt immer der erste Eintrag: aus NotoSansCJK-VF.otf.ttc
# stets die japanische Schrift in der dünnsten Strichstärke.
/^\+ \(NSString \*\) filenameForPattern: \(NSString \*\) pattern \{$/,/^\}$/{
s/^\+ \(NSString \*\) filenameForPattern: \(NSString \*\) pattern \{$/+ (NSString *) filenameForPattern: (NSString *) pattern {\
    return [self clkFilenameForPattern: pattern index: NULL];\
}\
\
+ (NSString *) clkFilenameForPattern: (NSString *) pattern index: (int *) clkIndex {/
s/^    FcConfigSubstitute\(config, pat, FcMatchPattern\);$/    FcBool clk_var;\
    if (FcPatternGetBool(pat, FC_VARIABLE, 0, \&clk_var) != FcResultMatch)\
        FcPatternAddBool(pat, FC_VARIABLE, FcFalse);   \/* die benannten Schnitte, nicht die variable Schrift als Ganzes *\/\
&/
s/^    FcPatternGetString\(match, FC_FILE, 0, &filename\);$/&\
    int clk_n = 0;\
    if (clkIndex != NULL)\
        *clkIndex = FcPatternGetInteger(match, FC_INDEX, 0, \&clk_n) != FcResultMatch ? 0 : (clk_n \& 0x80000000) ? (clk_n \& 0xffff) : clk_n;/
}
s/^@implementation O2Font_freetype$/@interface O2Font_freetype (ClkIndex)\
+ (NSString *) clkFilenameForPattern: (NSString *) pattern index: (int *) clkIndex;\
@end\
\
&/
# ClokeOS: große Schriften (CJK: 65535 Glyphen, variabel): Vorschübe erst, wenn sie gebraucht werden (O2Font.m.sed), sonst stand das erste Zeichnen still
/^- \(void\) fetchAdvances \{$/a\
    if (_numberOfGlyphs > 8192) {\
        _advances = NSZoneMalloc(NULL, sizeof(NSInteger) * _numberOfGlyphs);\
        for (size_t g = 0; g < _numberOfGlyphs; g++) _advances[g] = NSIntegerMin;\
        return;\
    }
$a\
\
NSInteger ClkLazyAdvance(O2Font *font, O2Glyph glyph) {\
    FT_Fixed a = 0;\
    FT_Get_Advance([(O2Font_freetype *) font face], glyph, FT_LOAD_NO_SCALE, \&a);\
    return a;\
}
