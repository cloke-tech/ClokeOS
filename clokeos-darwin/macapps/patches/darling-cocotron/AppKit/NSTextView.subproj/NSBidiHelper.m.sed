# ClokeOS: die Unicode-Tabellen sind einkompiliert (bididata.h, zur Bauzeit von macapps/bididata.py erzeugt). Vorher wurden zwei Textdateien aus dem
# Bundle gelesen, die nicht mitkommen: Hebräisch und Arabisch standen in Speicherreihenfolge, also spiegelverkehrt.
/^void buildUnicharData\(\) \{$/,/^\}$/c\
#import <AppKit/NSFont.h>\
#include "bididata.h"\
void buildUnicharData() {\
    static dispatch_once_t once;\
    dispatch_once(\&once, ^{\
        NSBidiUnicodeCharInfo *info = malloc(sizeof(NSBidiUnicodeCharInfo) * 65536);\
        int n = sizeof kBidi / sizeof *kBidi, pairs = sizeof kMirror / sizeof *kMirror;\
        for (int i = 0; i < n; i++)\
            for (int c = kBidi[i][0]; c < (i + 1 < n ? kBidi[i + 1][0] : 65536); c++) {\
                info[c].bidiType = kBidi[i][1] \& 31;\
                info[c].mirrored = kBidi[i][1] >> 5;\
            }\
        sUnicharMirrorData = calloc(pairs + 1, sizeof(NSBidiUnicodeCharMirrorInfo));\
        for (int i = 0; i < pairs; i++) {\
            sUnicharMirrorData[i].from = kMirror[i][0];\
            sUnicharMirrorData[i].to = kMirror[i][1];\
        }\
        sUnicharData = info;\
    });\
}
# keine Endlosschleife, wenn eine Ebene unter der Grundebene liegt
s/^        ich \+= reorderLevel\(baselevel, pszText \+ ich, plevel \+ ich, cch - ich,$/        if (plevel[ich] < baselevel) {\
            ich++;\
            continue;\
        }\
&/
$a\
\
/* --- ClokeOS: Text von rechts nach links -------------------------------------------------------------------------------------------- */\
\
/* Kommt überhaupt ein Zeichen von rechts nach links vor? Sonst bleibt die ganze Umordnung aus. */\
BOOL ClkHasRTL(NSString *s) {\
    NSUInteger n = [s length];\
    unichar b[256];\
    for (NSUInteger i = 0; i < n; i += 256) {\
        NSUInteger k = MIN(256, n - i);\
        [s getCharacters: b range: NSMakeRange(i, k)];\
        for (NSUInteger j = 0; j < k; j++)\
            if (b[j] >= 0x590 \&\& (b[j] <= 0x8ff || b[j] == 0x200f || b[j] == 0x202b || b[j] == 0x202e || (b[j] >= 0xfb1d \&\& b[j] <= 0xfdff) || (b[j] >= 0xfe70 \&\& b[j] < 0xfeff)))\
                return YES;\
    }\
    return NO;\
}\
\
/* Ebenen der Zeichen einer Zeile; NO: alles von links nach rechts */\
BOOL ClkBidiLevels(NSString *s, uint8_t *levels, NSInteger *base) {\
    NSUInteger n = [s length];\
    if (!ClkHasRTL(s)) return NO;\
    unichar *b = malloc(n * sizeof *b);\
    [s getCharacters: b range: NSMakeRange(0, n)];\
    *base = -1;\
    NSBidiHelperParagraph(base, b, levels, n);\
    NSBidiHelperProcessLine(*base, NULL, b, levels, NO, n);\
    free(b);\
    return YES;\
}\
\
static const unsigned short *arabic(unichar c) {\
    int lo = 0, hi = sizeof kArabic / sizeof *kArabic;\
    while (lo < hi) {\
        int m = (lo + hi) / 2;\
        if (kArabic[m][0] == c) return kArabic[m];\
        if (kArabic[m][0] < c) lo = m + 1; else hi = m;\
    }\
    return NULL;\
}\
static BOOL transparent(unichar c) { return (c >= 0x610 \&\& c <= 0x61a) || (c >= 0x64b \&\& c <= 0x65f) || c == 0x670 || (c >= 0x6d6 \&\& c <= 0x6ed \&\& sUnicharData[c].bidiType == NSM); }\
/* verbindet sich c nach vorn (zum nächsten Buchstaben), nach hinten? 0x640 ist die Dehnung, 0x200d der Verbinder ohne Breite */\
static BOOL joins_next(unichar c) { const unsigned short *a = arabic(c); return c == 0x640 || c == 0x200d || (a \&\& a[3]); }\
static BOOL joins_prev(unichar c) { const unsigned short *a = arabic(c); return c == 0x640 || c == 0x200d || (a \&\& a[2]); }\
static BOOL has_glyph(NSFont *font, unichar c) {\
    NSGlyph g = 0;\
    [font getGlyphs: \&g forCharacters: \&c length: 1];\
    return g != 0;\
}\
\
/* Arabische Buchstaben ändern ihre Form nach den Nachbarn: setzt in buf (die Zeichen r von s) die Darstellungsformen U+FB50 bis U+FEFC ein, soweit\
 * font sie hat. Es bleibt bei einer Glyphe je Zeichen: von der Ligatur Lam-Alef steht das Zeichen am Lam, am Alef der Verbinder ohne Breite. */\
void ClkShapeArabic(NSString *s, NSRange r, unichar *buf, NSFont *font) {\
    NSUInteger k = 0, n = [s length];\
    while (k < r.length \&\& (buf[k] < 0x620 || buf[k] > 0x6d5)) k++;\
    if (k == r.length) return;\
    buildUnicharData();\
    for (; k < r.length; k++) {\
        NSUInteger at = r.location + k, p = at, q = at + 1;\
        unichar c = [s characterAtIndex: at];\
        const unsigned short *a = arabic(c);\
        if (!a) continue;\
        while (p > 0 \&\& transparent([s characterAtIndex: p - 1])) p--;\
        while (q < n \&\& transparent([s characterAtIndex: q])) q++;\
        unichar before = p > 0 ? [s characterAtIndex: p - 1] : 0, after = q < n ? [s characterAtIndex: q] : 0;\
        BOOL prev = a[2] \&\& joins_next(before), next = a[3] \&\& joins_prev(after);\
        const unsigned short *lig = NULL;\
        for (int i = 0; i < (int) (sizeof kLamAlef / sizeof *kLamAlef); i++)\
            if ((c == 0x644 \&\& q == at + 1 \&\& kLamAlef[i][0] == after) || (before == 0x644 \&\& p == at \&\& kLamAlef[i][0] == c)) lig = kLamAlef[i];\
        if (lig \&\& has_glyph(font, lig[1]) \&\& has_glyph(font, lig[2]) \&\& has_glyph(font, 0x200d)) {\
            buf[k] = c == 0x644 ? lig[prev ? 2 : 1] : 0x200d;\
            continue;\
        }\
        unichar form = a[prev ? (next ? 4 : 2) : next ? 3 : 1];\
        if (form \&\& has_glyph(font, form)) buf[k] = form;\
    }\
}
