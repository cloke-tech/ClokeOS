/* Zeichen, die aus mehreren 16-Bit-Werten bestehen: Emoji, Hindi, Thai. Hier steht, welche Stellen eines Texts HarfBuzz formt (clusterglyphs.c), welche
 * Schrift sie bekommen und wo die Einfügemarke stehen darf. Eingehängt über NSLayoutManager.m.sed, NSMutableAttributedString.m.sed,
 * NSTextView.m.sed und ctline.m. */
#import <Foundation/Foundation.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSAttributedString.h>
#include "clkcluster.h"

extern FT_Face ClkFaceOfFont(NSFont *font);
extern NSFont *ClkSubstituteFont(UTF32Char c, BOOL emoji, NSFont *font);
extern BOOL ClkIsMark(unichar c);

static BOOL high(unichar c) { return (c & 0xfc00) == 0xd800; }
static BOOL low(unichar c) { return (c & 0xfc00) == 0xdc00; }
static unichar at(NSString *s, NSUInteger i) { return i < [s length] ? [s characterAtIndex: i] : 0; }
static UTF32Char full(unichar h, unichar l) { return 0x10000 + ((h & 0x3ff) << 10) + (l & 0x3ff); }
static BOOL tone(NSString *s, NSUInteger i) { unichar l = at(s, i + 1); return at(s, i) == 0xd83c && l >= 0xdffb && l <= 0xdfff; }
static BOOL flag(NSString *s, NSUInteger i) { unichar l = at(s, i + 1); return at(s, i) == 0xd83c && l >= 0xdde6 && l <= 0xddff; }
static BOOL joiner(unichar c) { return c == 0x200c || c == 0x200d || c == 0xfe0e || c == 0xfe0f || c == 0x20e3; }

/* Zeichen unter U+10000, das hier als Emoji gemeint ist */
static BOOL emoji_bmp(NSString *s, NSUInteger i) {
    unichar c = [s characterAtIndex: i];
    if (joiner(c) || (c >= 0xd800 && c < 0xe000) || (c > 0x39 && c < 0xa9) || c < 0x23) return NO;
    unichar n = at(s, i + 1);
    return n == 0xfe0f || (n == 0x20e3 && c < 0x40) || tone(s, i + 1) || (c >= 0x2190 && i > 1 && at(s, i - 1) == 0x200d && (low(at(s, i - 2)) || at(s, i - 2) == 0xfe0f));
}

/* 0: nicht formen, -1: gehört zum Nachbarn, sonst Nummer der Schriftart */
static int kind(NSString *s, NSUInteger i) {
    unichar c = [s characterAtIndex: i];
    if (c >= 0x900 && c <= 0xeff) return c == 0x964 || c == 0x965 ? -1 : c >> 7;
    if (high(c) || low(c)) return 1;
    if (joiner(c)) return -1;
    return c >= 0x23 && emoji_bmp(s, i) ? 1 : 0;
}

/* Ersetzt in glyphs (die Zeichen r von s in font) die Glyphen der zu formenden Stellen; YES, wenn es welche gab */
BOOL ClkShapeGlyphs(NSString *s, NSRange r, NSGlyph *glyphs, NSFont *font) {
    unichar buf[256];
    NSUInteger end = NSMaxRange(r), n = [s length], i = r.location;
    BOOL any = NO;
    for (NSUInteger p = i; p < end && !any; p += 256) {   /* fast jeder Text endet hier */
        NSUInteger k = MIN(256, end - p);
        [s getCharacters: buf range: NSMakeRange(p, k)];
        for (NSUInteger j = 0; j < k && !any; j++) any = (buf[j] >= 0x900 && buf[j] <= 0xeff) || (buf[j] >= 0xd800 && buf[j] < 0xe000) || buf[j] == 0xfe0f || buf[j] == 0x20e3;
    }
    FT_Face face = any ? ClkFaceOfFont(font) : NULL;
    if (face == NULL) return NO;
    while (i < end) {
        int k = kind(s, i);
        if (k == 0) { i++; continue; }
        NSUInteger from = i, to = i + 1;   /* das ganze Wort, auch über r hinaus: sonst änderten sich Formen an den Rändern */
        for (int j; from > 0 && i - from < 128 && (j = kind(s, from - 1)) != 0 && (j == -1 || k == -1 || j == k); from--) if (k == -1) k = j;
        for (int j; to < n && to - from < 256 && (j = kind(s, to)) != 0 && (j == -1 || k == -1 || j == k); to++) if (k == -1) k = j;
        if (k != -1) {
            unichar text[to - from];
            NSUInteger a = MAX(from, r.location), b = MIN(to, end);
            [s getCharacters: text range: NSMakeRange(from, to - from)];
            ClkShapeText(face, text, (int) (to - from), (int) (a - from), (int) (b - a), (unsigned long *) glyphs + (a - r.location));
        }
        i = to;
    }
    return YES;
}

/* Schrift für ein Zeichen, das nicht allein in 16 Bit passt oder zum vorigen gehört. Liefert die Zahl der erledigten Zeichen, 0: gewöhnliches Zeichen */
int ClkFixCluster(NSMutableAttributedString *m, NSUInteger i, NSFont *font) {
    NSString *s = [m string];
    unichar c = [s characterAtIndex: i];
    if (c < 0x23) return 0;
    if (joiner(c)) {
        NSFont *before = i > 0 ? [m attribute: NSFontAttributeName atIndex: i - 1 effectiveRange: NULL] : nil;
        if (before && before != font) [m addAttribute: NSFontAttributeName value: before range: NSMakeRange(i, 1)];
        return 1;
    }
    if (low(c)) return 1;
    BOOL pair = high(c) && low(at(s, i + 1)), emoji = emoji_bmp(s, i);
    if (high(c) && !pair) return 1;
    if (!pair && !emoji) return 0;
    UTF32Char u = pair ? full(c, [s characterAtIndex: i + 1]) : c;
    FT_Face face = ClkFaceOfFont(font);
    if (pair && face && FT_Get_Char_Index(face, u)) return 2;
    NSFont *f = ClkSubstituteFont(u, emoji || (u >= 0x1f000 && u < 0x20000), font);
    if (f) [m addAttribute: NSFontAttributeName value: f range: NSMakeRange(i, pair ? 2 : 1)];
    return pair ? 2 : 1;
}

/* Darf die Einfügemarke vor dem Zeichen i stehen? Regeln wie Unicode UAX 29, für die hier gezeigten Schriften */
static BOOL boundary(NSString *s, NSUInteger i) {
    if (i == 0 || i >= [s length]) return YES;
    unichar a = [s characterAtIndex: i - 1], b = [s characterAtIndex: i];
    if (a < 0x20) return YES;
    if (b < 0x300) return YES;
    if (high(a) && low(b)) return NO;
    if (joiner(b) || ClkIsMark(b) || b == 0x903 || (b >= 0x93b && b <= 0x94f && b != 0x93d)) return NO;
    if (tone(s, i)) return NO;
    if (a == 0x200d && (high(b) || (b >= 0x2190 && b < 0x2c00))) return NO;
    if (((b >= 0x915 && b <= 0x939) || (b >= 0x958 && b <= 0x95f)) && (a == 0x94d || (a == 0x200d && i > 1 && [s characterAtIndex: i - 2] == 0x94d))) return NO;
    if (flag(s, i)) {
        NSUInteger k = 0;
        while (i >= 2 * (k + 1) && flag(s, i - 2 * (k + 1))) k++;
        return k % 2 == 0;
    }
    return YES;
}
NSUInteger ClkStep(NSString *s, NSUInteger i, BOOL forward) {
    NSUInteger n = [s length];
    if (forward) { if (i < n) i++; while (i < n && !boundary(s, i)) i++; }
    else { if (i > 0) i--; while (i > 0 && !boundary(s, i)) i--; }
    return i;
}
/* Rückschritt: ein Emoji ganz, sonst wie am Mac nur das letzte Zeichen (in Hindi und Thai das Vokalzeichen allein) */
NSUInteger ClkDeleteStart(NSString *s, NSUInteger i) {
    NSUInteger from = ClkStep(s, i, NO);
    for (NSUInteger k = from; k < i; k++) {
        unichar c = [s characterAtIndex: k];
        if (high(c) || c == 0xfe0f || c == 0x20e3) return from;
    }
    return i > 0 ? i - 1 : 0;
}
/* Auswahl, die mitten in einer Gruppe beginnt oder endet (Mausklick), an deren Ende schieben */
NSRange ClkSnapRange(NSString *s, NSRange r) {
    NSUInteger n = [s length], a = r.location, b = NSMaxRange(r);
    if (a == NSNotFound || b > n) return r;
    while (b < n && !boundary(s, b)) b++;
    if (r.length == 0) return NSMakeRange(b, 0);
    while (a > 0 && !boundary(s, a)) a--;
    return NSMakeRange(a, b - a);
}
