#!/usr/bin/env python3
"""Ergänzt UIKit beim Bauen um alles, was die Header nennen und unser Code nicht hat (docs/ios-apps.md).

    gen.py <vorverarbeitete Header> <definierte Symbole (nm)> <ausgabeordner>

Schreibt gen_const.m (Konstanten; Zeichenketten bekommen ihren eigenen Namen als Wert), gen_class.m (leere Klassen: Eigenschaften
funktionieren durch die automatische Synthese), gen_func.c und gen_table.m (Tabelle Klasse/Selektor; beim Laden bekommt jede fehlende
Methode einen Ersatz, der sich einmal meldet und 0/nil liefert). So startet ein Programm auch dann, wenn ein Teil fehlt."""
import re, sys, collections
src, have, out = sys.argv[1:4]
have = set(open(have).read().split())
ZAHL = {   # Konstanten, die keine Zeichenketten sind
 "UIEdgeInsetsZero": "double X[4] = {0,0,0,0}", "NSDirectionalEdgeInsetsZero": "double X[4] = {0,0,0,0}", "UIOffsetZero": "double X[2] = {0,0}", "UIFloatRangeZero": "double X[2] = {0,0}",
 "UIFloatRangeInfinite": "double X[2] = {-__builtin_inf(),__builtin_inf()}", "UIViewNoIntrinsicMetric": "double X = -1", "UITableViewAutomaticDimension": "double X = -1",
 "UIScrollViewDecelerationRateNormal": "double X = .998", "UIScrollViewDecelerationRateFast": "double X = .99", "UISheetPresentationControllerAutomaticDimension": "double X = 1.7976931348623157e308",
 "UISplitViewControllerAutomaticDimension": "double X = -3.4028234663852886e38", "UINavigationControllerHideShowBarDuration": "double X = .2", "UICollectionViewLayoutAutomaticDimension": "double X = -1",
 "UIFontWeightUltraLight": "double X = -.8", "UIFontWeightThin": "double X = -.6", "UIFontWeightLight": "double X = -.4", "UIFontWeightRegular": "double X = 0", "UIFontWeightMedium": "double X = .23",
 "UIFontWeightSemibold": "double X = .3", "UIFontWeightBold": "double X = .4", "UIFontWeightHeavy": "double X = .56", "UIFontWeightBlack": "double X = .62",
 "UIFontWidthCondensed": "double X = -.2", "UIFontWidthStandard": "double X = 0", "UIFontWidthExpanded": "double X = .2", "UIFontWidthCompressed": "double X = -.3",
 "UICollectionViewFlowLayoutAutomaticSize": "double X[2] = {1.7976931348623157e308,1.7976931348623157e308}", "UILayoutFittingCompressedSize": "double X[2] = {0,0}", "UILayoutFittingExpandedSize": "double X[2] = {10000,10000}",
 "UIStackViewSpacingUseDefault": "double X = 3.4028234663852886e38", "UIStackViewSpacingUseSystem": "double X = 1.1754943508222875e-38", "UIBackgroundTaskInvalid": "unsigned long X = 0",
 "UIMinimumKeepAliveTimeout": "double X = 600", "UIApplicationBackgroundFetchIntervalMinimum": "double X = 0", "UIApplicationBackgroundFetchIntervalNever": "double X = 1.7976931348623157e308",
 "UIWindowLevelNormal": "double X = 0", "UIWindowLevelAlert": "double X = 2000", "UIWindowLevelStatusBar": "double X = 1000",
 "UIKitVersionNumber": "double X = 9127", "UIKitVersionString": "char X[] = \"@(#)PROGRAM:UIKit ClokeOS\"",
}
TRAITS = "Button Link Header SearchField Image Selected PlaysSound KeyboardKey StaticText SummaryElement NotEnabled UpdatesFrequently StartsMediaSession Adjustable AllowsDirectInteraction CausesPageTurn TabBar".split()
ZAHL["UIAccessibilityTraitToggleButton"] = f"unsigned long long X = {1 << 53}"; ZAHL["UIAccessibilityTraitSupportsZoom"] = f"unsigned long long X = {1 << 54}"
ZAHL["UIAccessibilityPauseAssistiveTechnologyNotification"] = "unsigned X = 1010"; ZAHL["UIAccessibilityResumeAssistiveTechnologyNotification"] = "unsigned X = 1011"
ZAHL["UIAccessibilityTraitNone"] = "unsigned long long X = 0"
for i, t in enumerate(TRAITS): ZAHL["UIAccessibilityTrait" + t] = f"unsigned long long X = {1 << i}"
for i, t in enumerate("Announcement LayoutChanged ScreenChanged PageScrolled".split()): ZAHL[f"UIAccessibility{t}Notification"] = f"unsigned X = {1000 + i}"
WERT = {   # Zeichenketten mit festem Wert, die auch AppKit, Foundation oder gespeicherte Dateien kennen
 "NSFontAttributeName": "NSFont", "NSParagraphStyleAttributeName": "NSParagraphStyle", "NSForegroundColorAttributeName": "NSColor", "NSBackgroundColorAttributeName": "NSBackgroundColor",
 "NSLigatureAttributeName": "NSLigature", "NSKernAttributeName": "NSKern", "NSTrackingAttributeName": "CTTracking", "NSStrikethroughStyleAttributeName": "NSStrikethrough", "NSUnderlineStyleAttributeName": "NSUnderline",
 "NSStrokeColorAttributeName": "NSStrokeColor", "NSStrokeWidthAttributeName": "NSStrokeWidth", "NSShadowAttributeName": "NSShadow", "NSTextEffectAttributeName": "NSTextEffect", "NSAttachmentAttributeName": "NSAttachment",
 "NSLinkAttributeName": "NSLink", "NSBaselineOffsetAttributeName": "NSBaselineOffset", "NSUnderlineColorAttributeName": "NSUnderlineColor", "NSStrikethroughColorAttributeName": "NSStrikethroughColor",
 "NSObliquenessAttributeName": "NSObliqueness", "NSExpansionAttributeName": "NSExpansion", "NSWritingDirectionAttributeName": "NSWritingDirection", "NSVerticalGlyphFormAttributeName": "CTVerticalForms",
 "UIFontDescriptorFamilyAttribute": "NSFontFamilyAttribute", "UIFontDescriptorNameAttribute": "NSFontNameAttribute", "UIFontDescriptorFaceAttribute": "NSFontFaceAttribute", "UIFontDescriptorSizeAttribute": "NSFontSizeAttribute",
 "UIFontDescriptorTraitsAttribute": "NSCTFontTraitsAttribute", "UIFontDescriptorTextStyleAttribute": "NSCTFontUIUsageAttribute", "UIFontSymbolicTrait": "NSCTFontSymbolicTrait", "UIFontWeightTrait": "NSCTFontWeightTrait",
 "UIFontWidthTrait": "NSCTFontProportionTrait", "UIFontSlantTrait": "NSCTFontSlantTrait", "UIFontDescriptorFeatureSettingsAttribute": "NSCTFontFeatureSettingsAttribute",
 "UIKeyInputEscape": "UIKeyInputEscape", "UIKeyInputDelete": "\\x7f", "UIApplicationOpenSettingsURLString": "app-settings:", "UICollectionElementKindSectionHeader": "UICollectionElementKindSectionHeader",
}
for s, v in {"Body": "Body", "Callout": "Callout", "Caption1": "Caption1", "Caption2": "Caption2", "Footnote": "Footnote", "Headline": "Headline", "Subheadline": "Subhead", "LargeTitle": "Title0", "Title1": "Title1", "Title2": "Title2", "Title3": "Title3"}.items(): WERT["UIFontTextStyle" + s] = "UICTFontTextStyle" + v
for s, v in {"ExtraSmall": "XS", "Small": "S", "Medium": "M", "Large": "L", "ExtraLarge": "XL", "ExtraExtraLarge": "XXL", "ExtraExtraExtraLarge": "XXXL"}.items(): WERT["UIContentSizeCategory" + s] = "UICTContentSizeCategory" + v
for s, v in {"Medium": "M", "Large": "L", "ExtraLarge": "XL", "ExtraExtraLarge": "XXL", "ExtraExtraExtraLarge": "XXXL"}.items(): WERT["UIContentSizeCategoryAccessibility" + s] = "UICTContentSizeCategoryAccessibility" + v

# nur Teile aus UIKit-Headern (Zeilenmarken von clang -E)
text, keep = [], False
alle = []
for l in open(src, errors="replace"):
    m = re.match(r'# \d+ "([^"]*)"', l)
    if m: keep = "/UIKit.framework/" in m[1] or "/UIUtilities.framework/" in m[1] or "/UIFoundation" in m[1]; continue
    if l.startswith("#"): continue
    alle.append(l)
    if keep: text.append(l)
def attrs(s):   # entfernt __attribute__((...)) mit beliebiger Klammerung, merkt sich "auf iOS nicht vorhanden"
    r, i = [], 0
    while True:
        j = s.find("__attribute__", i)
        if j < 0: r.append(s[i:]); return "".join(r)
        r.append(s[i:j]); k = s.index("(", j); d = 0
        while True:
            c = s[k]
            if c == '"': k = s.index('"', k + 1)
            elif c == "(": d += 1
            elif c == ")":
                d -= 1
                if not d: break
            k += 1
        a = s[j:k + 1]
        if "availability(ios,unavailable)" in a: r.append(" IOSNEIN ")
        elif re.search(r"\(\(\s*unavailable", a): r.append(" NEIN ")
        i = k + 1
t = attrs("".join(text)); ganz = attrs("".join(alle))
t = re.sub(r"\b(_Nullable|_Nonnull|_Null_unspecified|nullable|nonnull|null_unspecified|null_resettable|__kindof|__strong|__weak|__autoreleasing|__unsafe_unretained|_Nullable_result|NS_NOESCAPE)\b", "", t)

klassen, methoden = collections.OrderedDict(), []
def kind(ty):
    ty = re.sub(r"\b(const|oneway|inout|in|out)\b", "", ty).strip()
    if "*" in ty or "^" in ty: return "i"
    if ty in ("CGFloat", "double", "float", "NSTimeInterval", "UILayoutPriority", "UIWindowLevel", "CFTimeInterval", "UIFontWeight", "UIScrollViewDecelerationRate"): return "d"
    if ty in ("CGPoint", "CGSize", "UIOffset", "CGVector", "UIFloatRange"): return "z"
    if ty in ("CGRect", "UIEdgeInsets", "NSDirectionalEdgeInsets"): return "r"
    if ty in ("CGAffineTransform",): return "t"
    if ty in ("NSRange",): return "n"
    return "i"
for m in re.finditer(r"@interface\s+(\w+)(\s*<[^>]*>)?\s*(?::\s*(\w+))?\s*(\([^)]*\))?(.*?)@end", t, re.S):
    n, sup, cat, body = m[1], m[3], m[4], m[5]
    vor = t[max(0, m.start() - 60):m.start()]
    if sup: klassen[n] = "IOSNEIN" not in vor.split(";")[-1].split("@end")[-1]
    body = re.sub(r"\{[^{}]*\}", "", body, count=1) if body.lstrip().startswith("{") else body
    for d in body.split(";"):
        d = d.strip()
        if "IOSNEIN" in d or " NEIN" in d: continue
        d = re.sub(r"@(optional|required)", "", d).strip()
        p = re.search(r"@property\s*(\([^)]*\))?(.*)", d, re.S)
        if p:
            a = p[1] or ""; w = re.sub(r"\s+", " ", p[2]).strip(); q = re.search(r"\(\s*\^\s*(\w+)\s*\)", w) or re.search(r"(\w+)$", w)
            if not q: continue
            name = q[1]; ty = w[:q.start()] if "^" not in w else "^"; c = "+" if re.search(r"\bclass\b", a) else "-"
            g = re.search(r"getter\s*=\s*(\w+)", a); s = re.search(r"setter\s*=\s*(\w+:)", a)
            methoden.append((n, c, g[1] if g else name, kind(ty)))
            if "readonly" not in a: methoden.append((n, c, s[1] if s else "set" + name[0].upper() + name[1:] + ":", "i"))
            continue
        p = re.search(r"(?:^|\n)\s*([-+])\s*\(", d)
        if not p: continue
        i = p.end() - 1; k = i; dep = 0
        while k < len(d):
            dep += (d[k] == "(") - (d[k] == ")"); k += 1
            if not dep: break
        ty, rest = d[i + 1:k - 1], d[k:]
        flach = ""; dep = 0
        for ch in rest:
            if ch == "(": dep += 1
            if not dep: flach += ch
            if ch == ")": dep -= 1
        teile = re.findall(r"(\w*)\s*:", flach)
        sel = "".join(x + ":" for x in teile) if teile else (re.match(r"\s*(\w+)", flach) or [None, ""])[1]
        if sel: methoden.append((n, p[1], sel, kind(ty)))

# Konstanten und Funktionen
konst, funk = [], []
for d in re.split(r"[;{}]", re.sub(r"@(interface|protocol).*?@end", lambda m: ";".join(x for x in m[0].split(";") if re.search(r"(^|\n)\s*extern ", x)) + ";", t, flags=re.S)):
    d = re.sub(r"#.*", "", d).strip()
    if not d.startswith("extern") or "IOSNEIN" in d or " NEIN" in d: continue
    f = re.match(r"extern\s+(.*?)\b(\w+)\s*\((.*)\)\s*$", d, re.S)
    if f and f[2].startswith(("UI", "NS")) and "(" not in f[1]: funk.append((f[2], kind(f[1]))); continue
    k = re.search(r"(\w+)\s*(?:\[\])?\s*$", d)
    if k and k[1].startswith(("UI", "NS")) and k[1] not in klassen and k[1] != "NSObject" and "(" not in d: konst.append((k[1], d))
strtyp = set(re.findall(r"typedef\s+NSString\s*\*\s*(\w+)", ganz)) | set(re.findall(r"typedef\s+NSString\s*\*\s*(\w+)", t))
c, fehl = ["// erzeugt von ios/gen.py\n#import <Foundation/Foundation.h>\n#define E extern __attribute__((visibility(\"default\")))\n"], []
schon = set()
for n, d in konst:
    if n in schon or "_" + n in have: continue
    schon.add(n)
    if n in ZAHL: x = ZAHL[n].replace(" X", " " + n, 1); c.append(f"E const {re.sub(' =.*', '', x) if '[]' not in x else x.split(' =')[0]}; const {x};\n")
    elif "NSString" in d or any(re.search(r"\b" + s + r"\b", d.rsplit(n, 1)[0]) for s in strtyp): c.append(f'E NSString *const {n}; NSString *const {n} = @"{WERT.get(n, n)}";\n')
    else: fehl.append(n); c.append(f"E const double {n}[8]; const double {n}[8] = {{0}};\n")
for n, v in ZAHL.items():
    if n not in schon and "_" + n not in have and n.startswith("UIKitVersion"): pass
open(out + "/gen_const.m", "w").write("".join(c))
neu = [k for k, ok in klassen.items() if ok and "_OBJC_CLASS_$_" + k not in have]
open(out + "/gen_class.m", "w").write("// erzeugt von ios/gen.py\n#import <UIKit/UIKit.h>\n#import <UIKit/UIGestureRecognizerSubclass.h>\n#pragma clang diagnostic ignored \"-Weverything\"\n" + "".join(f"@implementation {k} @end\n" for k in neu))
R = {"i": ("long", "0"), "d": ("double", "0"), "z": ("Z", "(Z){0}"), "r": ("R", "(R){0}"), "t": ("T", "(T){1,0,0,1,0,0}"), "n": ("N", "(N){0}")}
g = ["// erzeugt von ios/gen.py\ntypedef struct { double a, b; } Z; typedef struct { double a, b, c, d; } R; typedef struct { double a, b, c, d, e, f; } T; typedef struct { long a, b; } N; extern void uk_missing(const char *);\n"]
gf = []
for n, k in dict(funk).items():
    if "_" + n in have: continue
    gf.append(n); g.append(f'__attribute__((visibility("default"))) {R[k][0]} {n}(void) {{ uk_missing("{n}()"); return {R[k][1]}; }}\n')
open(out + "/gen_func.c", "w").write("".join(g))
gut = [m for m in dict.fromkeys(methoden) if klassen.get(m[0], True) and not m[0].startswith("NSObject")]
open(out + "/gen_table.m", "w").write("// erzeugt von ios/gen.py\n#include \"UKMissing.h\"\nconst uk_entry uk_table[] = {\n" + "".join(f'{{"{n}", "{s}", \'{c}\', \'{k}\'}},\n' for n, c, s, k in gut) + "{0}};\n")
print(f"  ergänzt: {len(c) - 1} Konstanten, {len(neu)} Klassen, {len(gf)} Funktionen; Tabelle mit {len(gut)} Methoden")
if fehl: print("  Konstanten unbekannten Typs (0):", " ".join(fehl))
open(out + "/gen_neu.txt", "w").write("\n".join(neu + gf) + "\n")
