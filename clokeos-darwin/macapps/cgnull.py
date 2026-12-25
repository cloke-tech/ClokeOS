#!/usr/bin/env python3
# Filter für Darlings CoreGraphics/CG*.m: Apples Funktionen nehmen NULL als Objekt hin (compat-Test cgn: keine einzige stürzt ab), Darlings
# Hüllen reichen es an Onyx2D weiter und stürzen ab. Setzt in jede Funktion, deren erster Parameter eine CG-Referenz ist, eine Abfrage.
import re, sys
s = sys.stdin.read()
REF = r"CG(?:Color|Path|MutablePath|Image|ColorSpace|Context|DataProvider|Font|Gradient|Layer|Shading|Function|Pattern|PDFDocument|PDFPage)Ref"
# Hier ist NULL ein erlaubter Wert (Muster ohne Grundfarbraum, Verlauf ohne Farbraum …)
SKIP = {"CGColorSpaceCreatePattern", "CGColorCreateWithPattern", "CGGradientCreateWithColorComponents", "CGGradientCreateWithColors",
        "CGLayerCreateWithContext", "CGShadingCreateAxial", "CGShadingCreateRadial"}
SPECIAL = {"CGColorSpaceGetModel": "-1", "CGPathIsEmpty": "1"}
ALSO = {"CGColorCreate": "components", "CGPathAddPath": None, "CGContextSetFillColorSpace": None, "CGContextSetStrokeColorSpace": None}   # None: letzter Parameter
def guard(m):
    ret, name, first, rest = re.sub(r"^(extern|CG_EXTERN|COREGRAPHICS_EXPORT)\s+", "", m[1].strip()), m[2], m[3], m[4]
    if name in SKIP or name.endswith(("Retain", "Release")) or re.search(r"\b(static|typedef)\b", ret): return m[0]
    other = re.match(r"\s*,\s*" + REF + r"\s+(\w+)\s*\)", rest)
    if name in ALSO: first = "%s || !%s" % (first, ALSO[name] or re.search(r"(\w+)\s*\)$", rest)[1])
    if name in SPECIAL: v = " " + SPECIAL[name]
    elif re.search(r"EqualTo\w+$", name) and other: return m[0] + "\n    if (!%s || !%s) return %s == %s;" % (first, other[1], first, other[1])
    elif ret == "void": v = ""
    elif ret.endswith("*") or ret.endswith("Ref") or re.search(r"\b(bool|BOOL|Boolean|size_t|int|long|CGFloat|CGError|\w+(Mode|Style|Info|Model|Intent|Quality|Type))$", ret): v = " 0"
    elif ret.endswith("CGRect"): v = " CGRectNull"
    elif ret.endswith("CGAffineTransform"): v = " CGAffineTransformIdentity"
    else: v = " (%s) {0}" % ret
    return m[0] + "\n    if (!%s) return%s;" % (first, v)
s = re.sub(r"^([A-Za-z][\w \t]*?[\s*]+)(CG\w+)\(\s*(?:const\s+)?" + REF + r"\s+(\w+)((?:\s*,[^{};]*)?\s*\))\s*\{", guard, s, flags=re.M)
s = re.sub(r"(CGDataProviderCreateWithCFData\(\s*CFDataRef (\w+)\)\s*\{)", r"\1\n    if (!\2) return 0;", s)
sys.stdout.write(s)
