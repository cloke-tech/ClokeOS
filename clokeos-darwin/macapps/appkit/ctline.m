/* CTLine und CTRun für ClokeOS' CoreText (ersetzt Cocotrons CTLine.m/CTRun.m, die nur Platzhalter mit NULL-Ergebnissen hatten;
 * Logic Pros MAToolKit legt Texte so aus und stürzte bei CFArrayGetCount(NULL) ab).
 *
 * Einfach, aber echt: eine Zeile hält ihre Zeichenkette und teilt sie an Attributgrenzen in Läufe. Glyphen und Vorschübe kommen aus der
 * Schrift des Laufs (NSFont; CTFontCreateWithName liefert hier NSFonts), ohne Ligaturen. Schriftersatz, Umordnung von Hebräisch und Arabisch
 * und die arabischen Buchstabenformen kommen aus AppKit (NSMutableAttributedString, NSBidiHelper.m.sed); die Läufe einer Zeile stehen
 * wie bei Apple in der Reihenfolge auf dem Bildschirm, die Glyphen darin ebenso. Positionen sind die Summe der Vorschübe auf der Grundlinie. CTLineDraw/CTRunDraw zeichnen die Glyphen über
 * CoreGraphics in jeden Kontext (auch CGLayer- und Bitmap-Kontexte) an der Textposition, mit Textmatrix und Füllfarbe aus den Attributen,
 * wie Apples CoreText. CTFramesetter/CTFrame: Zeilen an Zeilenumbrüchen und, wo nötig, an Leerzeichen umbrochen, von oben im
 * Hüllrechteck des Pfads. AppKit wird zur Laufzeit gefunden. */
#import <Foundation/Foundation.h>
#import <CoreText/CTLine.h>
#import <CoreText/CTRun.h>
#import <CoreText/CTFont.h>
#import <CoreText/CTStringAttributes.h>
#import <CoreText/CTFrame.h>
#import <CoreText/CTFramesetter.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreText/CTParagraphStyle.h>
#import <stdio.h>
#import <stdlib.h>
#import <execinfo.h>
#import <dlfcn.h>

@interface ClkCTRun : NSObject {
@public
    NSDictionary *attrs;
    CFRange range;
    CFIndex count;
    CGGlyph *glyphs;
    CGSize *advances;
    CGPoint *positions;
    CFIndex *indices;
    CGFloat ascent, descent, leading, width;
    BOOL rtl;
}
@end
@implementation ClkCTRun
- (void) dealloc {
    [attrs release];
    free(glyphs); free(advances); free(positions); free(indices);
    [super dealloc];
}
@end

@interface ClkCTLine : NSObject {
@public
    NSAttributedString *string;
    NSArray *runs;
    CGFloat ascent, descent, leading, width;
    BOOL mixed;   /* enthält Läufe von rechts nach links */
}
@end
@implementation ClkCTLine
- (void) dealloc {
    [string release];
    [runs release];
    [super dealloc];
}
@end

static id msg(id o, const char *s) { return o ? ((id (*)(id, SEL)) objc_msgSend)(o, sel_registerName(s)) : nil; }
static CGFloat fmsg(id o, const char *s) { return o ? ((CGFloat (*)(id, SEL)) objc_msgSend)(o, sel_registerName(s)) : 0; }

static id run_font(NSDictionary *a) {
    id f = a[@"NSFont"];   /* kCTFontAttributeName und NSFontAttributeName heißen beide "NSFont" */
    if (f == nil) {
        Class nsfont = objc_getClass("NSFont");
        f = nsfont ? ((id (*)(id, SEL, CGFloat)) objc_msgSend)(nsfont, sel_registerName("systemFontOfSize:"), 12.0) : nil;
    }
    return f;
}

static ClkCTRun *make_run(NSString *text, NSDictionary *a, NSRange r, CGFloat x, BOOL rtl) {
    ClkCTRun *run = [ClkCTRun new];
    run->attrs = [a copy];
    run->range = CFRangeMake(r.location, r.length);
    run->count = r.length;
    run->glyphs = calloc(r.length + 1, sizeof(CGGlyph));
    run->advances = calloc(r.length + 1, sizeof(CGSize));
    run->positions = calloc(r.length + 1, sizeof(CGPoint));
    run->indices = calloc(r.length + 1, sizeof(CFIndex));
    unichar *chars = calloc(r.length + 1, sizeof(unichar));
    [text getCharacters: chars range: r];
    id font = run_font(a);
    NSUInteger *g32 = calloc(r.length + 1, sizeof(NSUInteger));
    static void (*shape)(NSString *, NSRange, unichar *, id);
    if (rtl && shape == NULL) shape = dlsym(RTLD_DEFAULT, "ClkShapeArabic");
    if (rtl && shape && font) shape(text, r, chars, font);
    BOOL haveGlyphs = font && [font respondsToSelector: sel_registerName("getGlyphs:forCharacters:length:")];
    if (haveGlyphs)
        ((NSUInteger (*)(id, SEL, NSUInteger *, unichar *, NSUInteger)) objc_msgSend)(font, sel_registerName("getGlyphs:forCharacters:length:"), g32, chars, r.length);
    static BOOL (*clusters)(NSString *, NSRange, NSUInteger *, id);
    if (clusters == NULL) clusters = dlsym(RTLD_DEFAULT, "ClkShapeGlyphs");
    BOOL shaped = haveGlyphs && clusters && clusters(text, r, g32, font);
    CGFloat size = fmsg(font, "pointSize");
    if (size <= 0) size = 12;
    for (NSUInteger i = 0; i < r.length; i++) {
        run->glyphs[i] = haveGlyphs ? (CGGlyph) g32[i] : (CGGlyph) chars[i];
        CGSize adv = CGSizeMake(size * 0.55, 0);
        if (font && [font respondsToSelector: sel_registerName("advancementForGlyph:")]) {
            NSSize s = ((NSSize (*)(id, SEL, NSUInteger)) objc_msgSend)(font, sel_registerName("advancementForGlyph:"), (NSUInteger) run->glyphs[i]);
            if (s.width > 0 || chars[i] == ' ' || rtl || shaped) adv = CGSizeMake(s.width, s.height);
            if (i > 0 && run->glyphs[i] && [font respondsToSelector: @selector(positionOfGlyph:precededByGlyph:isNominal:)]) {   /* Unterschneidung */
                BOOL nominal;
                CGFloat k = ((NSPoint (*)(id, SEL, NSUInteger, NSUInteger, BOOL *)) objc_msgSend)(font, @selector(positionOfGlyph:precededByGlyph:isNominal:),
                        run->glyphs[i], run->glyphs[i - 1], &nominal).x - s.width;
                run->advances[i - 1].width += k;
                run->width += k;
            }
        }
        run->advances[i] = adv;
        run->positions[i] = CGPointMake(x + run->width, 0);
        run->indices[i] = r.location + i;
        run->width += adv.width;
    }
    free(chars); free(g32);
    if (rtl) {   /* auf den Bildschirm gedreht: das letzte Zeichen steht links */
        run->rtl = YES;
        for (CFIndex i = 0, j = run->count - 1; i < j; i++, j--) {
            CGGlyph g = run->glyphs[i]; run->glyphs[i] = run->glyphs[j]; run->glyphs[j] = g;
            CGSize v = run->advances[i]; run->advances[i] = run->advances[j]; run->advances[j] = v;
            CFIndex k = run->indices[i]; run->indices[i] = run->indices[j]; run->indices[j] = k;
        }
        for (CFIndex i = 0; i < run->count; i++) { run->positions[i].x = x; x += run->advances[i].width; }
    }
    run->ascent = fmsg(font, "ascender");
    run->descent = -fmsg(font, "descender");
    if (run->ascent <= 0) run->ascent = size * 0.8;
    if (run->descent < 0) run->descent = 0;
    run->leading = fmsg(font, "leading");
    return run;
}

static ClkCTLine *make_line(NSAttributedString *s) {
    ClkCTLine *line = [ClkCTLine new];
    line->string = [s copy];
    NSMutableArray *runs = [NSMutableArray array];
    NSString *text = [s string];
    NSUInteger pos = 0, n = [text length];
    /* über die lateinischen Grundzeichen hinaus kann eine Glyphe fehlen: Ersatzschrift suchen */
    for (NSUInteger i = 0; i < n; i++)
        if ([text characterAtIndex: i] > 0x17f) {
            NSMutableAttributedString *m = [[s mutableCopy] autorelease];
            SEL fix = sel_registerName("fixFontAttributeInRange:");
            if ([m respondsToSelector: fix]) { ((void (*)(id, SEL, NSRange)) objc_msgSend)(m, fix, NSMakeRange(0, n)); s = m; }
            break;
        }
    static BOOL (*bidi)(NSString *, uint8_t *, NSInteger *);
    if (bidi == NULL) bidi = dlsym(RTLD_DEFAULT, "ClkBidiLevels");
    uint8_t *levels = calloc(n + 1, 1);
    NSInteger base = 0;
    line->mixed = bidi && n && bidi(text, levels, &base);
    while (pos < n) {
        NSRange eff;
        NSDictionary *a = [s attributesAtIndex: pos effectiveRange: &eff];
        if (eff.location + eff.length > n) eff.length = n - eff.location;
        NSRange r = NSMakeRange(pos, NSMaxRange(eff) - pos);
        if (r.length == 0) break;
        if (line->mixed)
            for (NSUInteger i = pos + 1; i < NSMaxRange(r); i++)
                if (levels[i] != levels[pos]) { r.length = i - pos; break; }
        ClkCTRun *run = make_run(text, a ?: @{}, r, line->width, levels[pos] & 1);
        [runs addObject: run];
        [run release];
        line->width += run->width;
        if (run->ascent > line->ascent) line->ascent = run->ascent;
        if (run->descent > line->descent) line->descent = run->descent;
        if (run->leading > line->leading) line->leading = run->leading;
        pos = NSMaxRange(r);
    }
    if (line->mixed && [runs count] > 1) {   /* Regel L2: von der höchsten Ebene abwärts jeden zusammenhängenden Abschnitt umdrehen */
        NSUInteger count = [runs count];
        for (int level = 126; level > 0; level--)
            for (NSUInteger i = 0; i < count; i++) {
                NSUInteger j = i;
                while (j < count && levels[((ClkCTRun *) runs[j])->range.location] >= level) j++;
                for (NSUInteger p = i, q = j; p + 1 < q; p++) [runs exchangeObjectAtIndex: p withObjectAtIndex: --q];
                if (j > i) i = j;
            }
        CGFloat x = 0;
        for (ClkCTRun *run in runs)
            for (CFIndex i = 0; i < run->count; i++) { run->positions[i].x = x; x += run->advances[i].width; }
    }
    free(levels);
    line->runs = [runs copy];
    return line;
}

#define LINE(l) ((ClkCTLine *) (l))
#define RUN(r) ((ClkCTRun *) (r))


CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef s) {
    if (getenv("CLOKE_CT_TRACE"))   /* angelegte Zeilen (Fehlersuche: wird ein Text gebaut, aber nicht gezeichnet?) */
    {
        Dl_info clk_di; void *clk_ra = __builtin_return_address(0);
        unsigned long clk_off = dladdr(clk_ra, &clk_di) ? (unsigned long) ((char *) clk_ra - (char *) clk_di.dli_fbase) : 0;
        const char *clk_m = clk_di.dli_fname ? (strrchr(clk_di.dli_fname, '/') ? strrchr(clk_di.dli_fname, '/') + 1 : clk_di.dli_fname) : "?";
        fprintf(stderr, "[clokeos-ct] neue Zeile \"%.60s\" von %s+%#lx", s ? [[(NSAttributedString *) s string] UTF8String] ?: "" : "(NULL)", clk_m, clk_off);
        void *clk_pcs[40]; int clk_k = backtrace(clk_pcs, 40), clk_got = 0;
        for (int i = 1; i < clk_k && clk_got < 14; i++) {
            Dl_info d2;
            if (!dladdr(clk_pcs[i], &d2) || !d2.dli_fname || strstr(d2.dli_fname, "ClokeOS/MacFrameworks")) continue;
            fprintf(stderr, " %s+%#lx", strrchr(d2.dli_fname, '/') ? strrchr(d2.dli_fname, '/') + 1 : d2.dli_fname, (unsigned long) ((char *) clk_pcs[i] - (char *) d2.dli_fbase));
            clk_got++;
        }
        fprintf(stderr, "\n");
    }
    return s ? (CTLineRef) make_line((NSAttributedString *) s) : NULL;
}
/* Wie bei Apple: passt die Zeile, dieselbe zurück; passt nicht einmal das Kürzungszeichen (oder ohne Zeichen kein Buchstabe), NULL. */
CTLineRef CTLineCreateTruncatedLine(CTLineRef line, double width, CTLineTruncationType type, CTLineRef token) {
    if (!line) return NULL;
    ClkCTLine *l = LINE(line);
    if (l->width <= width) return (CTLineRef) [l retain];
    double room = width - (token ? LINE(token)->width : 0);
    if (room < 0) return NULL;
    CFIndex n = 0, head = 0, tail = 0, i = 0;   /* behaltene Zeichen vorn und hinten */
    for (ClkCTRun *r in l->runs) n += r->count;
    CGFloat *adv = calloc(n + 1, sizeof(CGFloat));
    for (ClkCTRun *r in l->runs)
        for (CFIndex k = 0; k < r->count; k++, i++) adv[l->mixed ? r->indices[k] : i] = r->advances[k].width;
    if (type == kCTLineTruncationStart) {
        while (tail < n && adv[n - 1 - tail] <= room) room -= adv[n - 1 - tail++];
    } else if (type == kCTLineTruncationMiddle) {
        for (BOOL front = YES; head + tail < n; front = !front) {
            CGFloat a = front ? adv[head] : adv[n - 1 - tail];
            if (a > room) break;
            room -= a;
            if (front) head++; else tail++;
        }
    } else {
        while (head < n && adv[head] <= room) room -= adv[head++];
    }
    free(adv);
    if (!token && head + tail == 0) return NULL;
    NSString *text = [l->string string];
    if (head > 0 && head < n) head = [text rangeOfComposedCharacterSequenceAtIndex: head].location;   /* keine halben Zeichen */
    if (tail > 0 && tail < n) {
        NSRange c = [text rangeOfComposedCharacterSequenceAtIndex: n - tail];
        if (c.location != (NSUInteger) (n - tail)) tail = n - NSMaxRange(c);
    }
    NSMutableAttributedString *m = [[NSMutableAttributedString alloc] init];
    if (head) [m appendAttributedString: [l->string attributedSubstringFromRange: NSMakeRange(0, head)]];
    if (token && LINE(token)->string) [m appendAttributedString: LINE(token)->string];
    if (tail) [m appendAttributedString: [l->string attributedSubstringFromRange: NSMakeRange(n - tail, tail)]];
    ClkCTLine *cut = make_line(m);
    [m release];
    return (CTLineRef) cut;
}
CTLineRef CTLineCreateJustifiedLine(CTLineRef line, CGFloat factor, double width) {
    return line ? (CTLineRef) [LINE(line) retain] : NULL;
}
CFIndex CTLineGetGlyphCount(CTLineRef line) {
    CFIndex n = 0;
    for (ClkCTRun *r in LINE(line)->runs) n += r->count;
    return n;
}
CFArrayRef CTLineGetGlyphRuns(CTLineRef line) { return line ? (CFArrayRef) LINE(line)->runs : (CFArrayRef) [NSArray array]; }
CFRange CTLineGetStringRange(CTLineRef line) { return CFRangeMake(0, line ? [LINE(line)->string length] : 0); }
double CTLineGetPenOffsetForFlush(CTLineRef line, CGFloat flushFactor, double flushWidth) {
    double w = line ? LINE(line)->width : 0;
    return w < flushWidth ? (flushWidth - w) * flushFactor : 0;
}
double CTLineGetTypographicBounds(CTLineRef line, CGFloat *ascent, CGFloat *descent, CGFloat *leading) {
    if (!line) { if (ascent) *ascent = 0; if (descent) *descent = 0; if (leading) *leading = 0; return 0; }
    if (ascent) *ascent = LINE(line)->ascent;
    if (descent) *descent = LINE(line)->descent;
    if (leading) *leading = LINE(line)->leading;
    return LINE(line)->width;
}
CGRect CTLineGetBoundsWithOptions(CTLineRef line, CTLineBoundsOptions options) {
    if (!line) return CGRectZero;
    return CGRectMake(0, -LINE(line)->descent, LINE(line)->width, LINE(line)->ascent + LINE(line)->descent);
}
CGRect CTLineGetImageBounds(CTLineRef line, CGContextRef context) { return CTLineGetBoundsWithOptions(line, 0); }
double CTLineGetTrailingWhitespaceWidth(CTLineRef line) {
    if (!line) return 0;
    double w = 0;
    if (LINE(line)->mixed) {
        NSString *t = [LINE(line)->string string];
        NSUInteger n = [t length], from = n;
        while (from > 0 && [t characterAtIndex: from - 1] == ' ') from--;
        for (ClkCTRun *r in LINE(line)->runs)
            for (CFIndex i = 0; i < r->count; i++) if (r->indices[i] >= (CFIndex) from) w += r->advances[i].width;
        return w;
    }
    for (ClkCTRun *r in [LINE(line)->runs reverseObjectEnumerator]) {
        NSString *t = [LINE(line)->string string];
        for (CFIndex i = r->count - 1; i >= 0; i--) {
            if ([t characterAtIndex: r->range.location + i] != ' ') return w;
            w += r->advances[i].width;
        }
    }
    return w;
}
CFIndex CTLineGetStringIndexForPosition(CTLineRef line, CGPoint p) {
    if (!line) return kCFNotFound;
    for (ClkCTRun *r in LINE(line)->runs)
        for (CFIndex i = 0; i < r->count; i++)
            if (r->rtl ? p.x < r->positions[i].x + r->advances[i].width : p.x < r->positions[i].x + r->advances[i].width / 2)
                return r->rtl && p.x < r->positions[i].x + r->advances[i].width / 2 ? r->indices[i] + 1 : r->indices[i];
    return [LINE(line)->string length];
}
CGFloat CTLineGetOffsetForStringIndex(CTLineRef line, CFIndex index, CGFloat *secondary) {
    CGFloat x = 0;
    if (line && LINE(line)->mixed) {   /* vor dem Zeichen index, am Ende hinter dem letzten; rechts vom Zeichen, wenn es nach links läuft */
        CFIndex n = [LINE(line)->string length], at = index < n ? index : n - 1;
        for (ClkCTRun *r in LINE(line)->runs)
            for (CFIndex i = 0; i < r->count; i++)
                if (r->indices[i] == at) x = r->positions[i].x + ((index < n) == r->rtl ? r->advances[i].width : 0);
    } else if (line)
        for (ClkCTRun *r in LINE(line)->runs)
            for (CFIndex i = 0; i < r->count; i++)
                if (r->range.location + i < index) x = r->positions[i].x + r->advances[i].width;
    if (secondary) *secondary = x;
    return x;
}
/* Schrift eines Laufs als CGFont (NSFonts _cgFont), Farbe aus kCTForegroundColorAttributeName (CGColor) oder NSForegroundColor (NSColor);
 * kCTForegroundColorFromContextAttributeName lässt die Füllfarbe des Kontexts stehen. Ohne Angabe schwarz, wie bei Apple. */
static void draw_run(ClkCTRun *r, CGContextRef ctx, CGPoint origin, CFIndex from, CFIndex count) {
    if (count <= 0) return;
    id font = run_font(r->attrs);
    CGFontRef cg = NULL;
    if (font) object_getInstanceVariable(font, "_cgFont", (void **) &cg);
    static int trace = -1;
    if (trace < 0) trace = getenv("CLOKE_CT_TRACE") != NULL;
    if (trace) {
        CGAffineTransform m = CGContextGetCTM(ctx), t = CGContextGetTextMatrix(ctx);
        fprintf(stderr, "[clokeos-ct] n=%ld font=%s/%s cg=%p at %.1f,%.1f ctm=[%.2f %.2f %.2f %.2f %.1f %.1f] tm=[%.2f %.2f %.2f %.2f] keys=%s\n",
                (long) count, font ? class_getName(object_getClass(font)) : "nil",
                [font respondsToSelector: sel_registerName("fontName")] ? [[msg(font, "fontName") description] UTF8String] : "?", cg,
                origin.x, origin.y, m.a, m.b, m.c, m.d, m.tx, m.ty, t.a, t.b, t.c, t.d,
                [[[r->attrs allKeys] componentsJoinedByString: @","] UTF8String] ?: "");
    }
    if (cg == NULL) return;
    CGContextSaveGState(ctx);
    if (trace) {
        CGColorRef tc = (CGColorRef) r->attrs[@"CTForegroundColor"];
        const CGFloat *k = tc ? CGColorGetComponents(tc) : NULL;
        size_t kn = tc ? CGColorGetNumberOfComponents(tc) : 0;
        fprintf(stderr, "[clokeos-ct]   color n=%zu %.2f %.2f %.2f %.2f size=%.1f\n", kn, kn > 0 ? k[0] : -1, kn > 1 ? k[1] : -1,
                kn > 2 ? k[2] : -1, kn > 3 ? k[3] : -1, fmsg(font, "pointSize"));
        static int bts;
        if (kn == 4 && k[3] == 0 && bts++ < 3) {   /* durchsichtige Textfarbe: wer zeichnet (Bild + Versatz) */
            void *pcs[12];
            int n = backtrace(pcs, 12);
            for (int i = 1; i < n; i++) {
                Dl_info di;
                if (dladdr(pcs[i], &di) && di.dli_fname)
                    fprintf(stderr, "[clokeos-ct]     %s +%#lx %s\n", strrchr(di.dli_fname, '/') ? strrchr(di.dli_fname, '/') + 1 : di.dli_fname,
                            (unsigned long) ((char *) pcs[i] - (char *) di.dli_fbase), di.dli_sname ?: "");
            }
        }
    }
    id fromCtx = r->attrs[@"CTForegroundColorFromContext"];
    if (!(fromCtx && [fromCtx boolValue])) {
        CGColorRef c = (CGColorRef) r->attrs[@"CTForegroundColor"];
        id ns = r->attrs[@"NSColor"];
        if (c == NULL && ns && [ns respondsToSelector: sel_registerName("CGColor")]) c = (CGColorRef) msg(ns, "CGColor");
        if (c) CGContextSetFillColorWithColor(ctx, c);
        else CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
    }
    CGFloat size = fmsg(font, "pointSize");
    CGContextSetFont(ctx, cg);
    CGContextSetFontSize(ctx, size > 0 ? size : 12);
    CGAffineTransform tm = CGContextGetTextMatrix(ctx);
    if (tm.a == 1 && tm.b == 0) {
        CGContextSetTextPosition(ctx, origin.x + r->positions[from].x, origin.y + r->positions[from].y);
        CGContextShowGlyphsWithAdvances(ctx, r->glyphs + from, r->advances + from, count);
    } else   /* die Textmatrix dreht und verzerrt nur die Glyphen, ihre Abstände bleiben wie in der Zeile (Test txm) */
        for (CFIndex i = from; i < from + count; i++) {
            CGContextSetTextPosition(ctx, origin.x + r->positions[i].x, origin.y + r->positions[i].y);
            CGContextShowGlyphsWithAdvances(ctx, r->glyphs + i, r->advances + i, 1);
        }
    CGContextRestoreGState(ctx);
}

void CTLineDraw(CTLineRef line, CGContextRef context) {
    if (!line || !context) return;
    CGPoint tp = CGContextGetTextPosition(context);
    if (getenv("CLOKE_CT_TRACE"))   /* der Text der Zeile (Fehlersuche: wer zeichnet was) */
        fprintf(stderr, "[clokeos-ct] Zeile \"%.60s\"\n", [[LINE(line)->string description] UTF8String] ?: "");
    for (ClkCTRun *r in LINE(line)->runs) draw_run(r, context, tp, 0, r->count);
    CGContextSetTextPosition(context, tp.x + LINE(line)->width, tp.y);
}

void CTRunDraw(CTRunRef run, CGContextRef context, CFRange range) {
    if (!run || !context) return;
    CFIndex n = RUN(run)->count, from = range.location, len = range.length;
    if (from < 0 || from >= n) return;
    if (len <= 0 || from + len > n) len = n - from;
    /* Positionen sind auf die Zeile bezogen; Apple zeichnet einen Lauf ebenso an Textposition + Laufposition */
    draw_run(RUN(run), context, CGContextGetTextPosition(context), from, len);
}

/* --- CTFramesetter / CTFrame ------------------------------------------------------------------------------------------------------- */
@interface ClkCTFramesetter : NSObject { @public NSAttributedString *string; } @end
@implementation ClkCTFramesetter
- (void) dealloc { [string release]; [super dealloc]; }
@end
@interface ClkCTFrame : NSObject {
@public
    NSArray *lines;
    CGPoint *origins;
    CFRange range, visible;
    CGPathRef path;
}
@end
@implementation ClkCTFrame
- (void) dealloc { [lines release]; free(origins); CGPathRelease(path); [super dealloc]; }
@end

/* Ende der Zeile, die bei [pos] beginnt (vor dem harten Umbruch *hard), mit höchstens [width] Breite (<= 0: unbegrenzt): am letzten
 * Leerzeichen, sonst (oder mit [chars] immer) mitten im Wort */
static NSUInteger line_end(NSAttributedString *s, NSUInteger pos, NSUInteger end, CGFloat width, BOOL chars, NSUInteger *hard) {
    NSString *t = [s string];
    NSUInteger h = pos;
    while (h < end && [t characterAtIndex: h] != '\n' && [t characterAtIndex: h] != '\r' && [t characterAtIndex: h] != 0x2028) h++;
    if (hard) *hard = h;
    if (width <= 0 || h == pos) return h;
    ClkCTLine *probe = make_line([s attributedSubstringFromRange: NSMakeRange(pos, h - pos)]);
    NSUInteger stop = h;
    if (probe->width > width) {
        CFIndex fit = CTLineGetStringIndexForPosition((CTLineRef) probe, CGPointMake(width, 0));
        NSUInteger cut = pos + (fit > 0 ? (NSUInteger) fit : 1), sp = cut;
        while (!chars && sp > pos && [t characterAtIndex: sp - 1] != ' ') sp--;
        stop = sp > pos ? sp : cut;
    }
    [probe release];
    return stop;
}
/* Zeile aus einem Teil des Textes; die Indizes der Läufe beziehen sich auf den ganzen Text */
static ClkCTLine *part_line(NSAttributedString *s, NSRange lr) {
    ClkCTLine *line = make_line([s attributedSubstringFromRange: lr]);
    for (ClkCTRun *r in line->runs) {
        r->range.location += lr.location;
        for (CFIndex k = 0; k < r->count; k++) r->indices[k] += lr.location;
    }
    return line;
}
static NSUInteger range_end(NSAttributedString *s, CFRange range) {
    NSUInteger n = [s length], end = range.length > 0 ? range.location + range.length : n;
    return end > n ? n : end;
}
/* Zeilen von [range] mit höchstens [width] Breite */
static NSArray *break_lines(NSAttributedString *s, CFRange range, CGFloat width, NSMutableArray *ranges) {
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger end = range_end(s, range), pos = range.location;
    while (pos < end) {
        NSUInteger hard, stop = line_end(s, pos, end, width, NO, &hard);
        NSRange lr = NSMakeRange(pos, stop - pos);
        ClkCTLine *line = part_line(s, lr);
        [out addObject: line];
        [line release];
        [ranges addObject: [NSValue valueWithRange: lr]];
        pos = stop;
        if (pos == hard && pos < end) pos++;   /* Zeilenumbruch selbst überspringen */
    }
    return out;
}
/* Ausrichtung (CoreText-Zählung) und Zeilenabstand aus dem Absatzstil an Stelle [pos] */
static CGFloat paragraph(NSAttributedString *s, NSUInteger pos, CGFloat *spacing) {
    id p = pos < [s length] ? [s attribute: @"NSParagraphStyle" atIndex: pos effectiveRange: NULL] : nil;
    uint8_t al = 0; CGFloat sp = 0;
    if (p) {
        CTParagraphStyleGetValueForSpecifier((CTParagraphStyleRef) p, kCTParagraphStyleSpecifierAlignment, sizeof al, &al);
        CTParagraphStyleGetValueForSpecifier((CTParagraphStyleRef) p, 10, sizeof sp, &sp);   /* lineSpacing */
    }
    if (spacing) *spacing = sp;
    return al == 1 ? 1 : al == 2 ? 0.5 : 0;
}

/* --- CTTypesetter: dasselbe Objekt wie der Framesetter (beide tragen nur den Text) ---------------------------------------------------- */
#define TEXT(o) (((ClkCTFramesetter *) (o))->string)
@interface ClkCTTypesetter : ClkCTFramesetter @end   // eigene Klasse nur wegen CTTypesetterGetTypeID
@implementation ClkCTTypesetter @end
CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef s) {
    id t = (id) CTFramesetterCreateWithAttributedString(s);
    if (t) object_setClass(t, [ClkCTTypesetter class]);
    return (CTTypesetterRef) t;
}
CTTypesetterRef CTTypesetterCreateWithAttributedStringAndOptions(CFAttributedStringRef s, CFDictionaryRef o) { return CTTypesetterCreateWithAttributedString(s); }
CTLineRef CTTypesetterCreateLineWithOffset(CTTypesetterRef t, CFRange r, double offset) {
    if (!t || r.location < 0 || (NSUInteger) r.location > [TEXT(t) length]) return NULL;
    return (CTLineRef) part_line(TEXT(t), NSMakeRange(r.location, range_end(TEXT(t), r) - r.location));
}
CTLineRef CTTypesetterCreateLine(CTTypesetterRef t, CFRange r) { return CTTypesetterCreateLineWithOffset(t, r, 0); }
/* Anzahl Zeichen der Zeile ab [start], einschließlich des harten Umbruchs (wie bei Apple) */
static CFIndex suggest(CTTypesetterRef t, CFIndex start, double width, BOOL chars) {
    if (!t || start < 0 || (NSUInteger) start >= [TEXT(t) length]) return 0;
    NSUInteger end = [TEXT(t) length], hard, stop = line_end(TEXT(t), start, end, width > 0 ? width : 1e-3, chars, &hard);
    return (CFIndex) (stop == hard && stop < end ? stop + 1 : stop) - start;
}
CFIndex CTTypesetterSuggestLineBreakWithOffset(CTTypesetterRef t, CFIndex start, double width, double offset) { return suggest(t, start, width, NO); }
CFIndex CTTypesetterSuggestLineBreak(CTTypesetterRef t, CFIndex start, double width) { return suggest(t, start, width, NO); }
CFIndex CTTypesetterSuggestClusterBreakWithOffset(CTTypesetterRef t, CFIndex start, double width, double offset) { return suggest(t, start, width, YES); }
CFIndex CTTypesetterSuggestClusterBreak(CTTypesetterRef t, CFIndex start, double width) { return suggest(t, start, width, YES); }

CTFramesetterRef CTFramesetterCreateWithAttributedString(CFAttributedStringRef s) {
    if (getenv("CLOKE_CT_TRACE")) {
        Dl_info clk_di; void *clk_ra = __builtin_return_address(0);
        unsigned long clk_off = dladdr(clk_ra, &clk_di) ? (unsigned long) ((char *) clk_ra - (char *) clk_di.dli_fbase) : 0;
        fprintf(stderr, "[clokeos-ct] Framesetter \"%.60s\" von +%#lx\n", s ? [[(NSAttributedString *) s string] UTF8String] ?: "" : "(NULL)", clk_off);
    }
    if (!s) return NULL;
    ClkCTFramesetter *f = [ClkCTFramesetter new];
    f->string = [(NSAttributedString *) s copy];
    return (CTFramesetterRef) f;
}
CTFramesetterRef CTFramesetterCreateWithTypesetter(CTTypesetterRef typesetter) { return (CTFramesetterRef) [(id) typesetter retain]; }
CTTypesetterRef CTFramesetterGetTypesetter(CTFramesetterRef framesetter) { return (CTTypesetterRef) framesetter; }

CTFrameRef CTFramesetterCreateFrame(CTFramesetterRef fs, CFRange range, CGPathRef path, CFDictionaryRef attrs) {
    if (!fs) return NULL;
    CGRect box = path ? CGPathGetBoundingBox(path) : CGRectMake(0, 0, 1e6, 1e6);
    NSMutableArray *ranges = [NSMutableArray array];
    NSArray *lines = break_lines(((ClkCTFramesetter *) fs)->string, range, box.size.width, ranges);
    ClkCTFrame *f = [ClkCTFrame new];
    f->origins = calloc([lines count] + 1, sizeof(CGPoint));
    CGFloat y = CGRectGetMaxY(box);
    NSUInteger shown = 0;
    for (ClkCTLine *l in lines) {
        y -= l->ascent;
        if (y - l->descent < CGRectGetMinY(box) - 0.5 && shown > 0) break;
        CGFloat spacing, flush = path ? paragraph(((ClkCTFramesetter *) fs)->string, [ranges[shown] rangeValue].location, &spacing) : (spacing = 0);
        f->origins[shown++] = CGPointMake(box.origin.x + CTLineGetPenOffsetForFlush((CTLineRef) l, flush, box.size.width), y);
        y -= l->descent + l->leading + spacing;
    }
    f->lines = [[lines subarrayWithRange: NSMakeRange(0, shown)] retain];
    f->path = path ? CGPathRetain(path) : NULL;
    NSUInteger n = [[((ClkCTFramesetter *) fs)->string string] length];
    f->range = CFRangeMake(range.location, range.length > 0 ? range.length : (CFIndex) (n - range.location));
    NSRange last = shown ? [ranges[shown - 1] rangeValue] : NSMakeRange(range.location, 0);
    f->visible = CFRangeMake(range.location, (CFIndex) (NSMaxRange(last) - range.location));
    return (CTFrameRef) f;
}

CGSize CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterRef fs, CFRange range, CFDictionaryRef attrs, CGSize constraints, CFRange *fitRange) {
    if (!fs) { if (fitRange) *fitRange = CFRangeMake(0, 0); return CGSizeZero; }
    NSMutableArray *ranges = [NSMutableArray array];
    NSArray *lines = break_lines(((ClkCTFramesetter *) fs)->string, range, constraints.width < 1e5 ? constraints.width : 0, ranges);
    CGFloat w = 0, h = 0;
    NSUInteger shown = 0;
    for (ClkCTLine *l in lines) {
        CGFloat spacing; paragraph(((ClkCTFramesetter *) fs)->string, [ranges[shown] rangeValue].location, &spacing);
        CGFloat lh = l->ascent + l->descent + l->leading + spacing;
        if (constraints.height > 0 && constraints.height < 1e5 && h + lh > constraints.height + 0.5 && shown > 0) break;
        h += lh; if (l->width > w) w = l->width; shown++;
    }
    if (fitRange) {
        NSRange last = shown ? [ranges[shown - 1] rangeValue] : NSMakeRange(range.location, 0);
        *fitRange = CFRangeMake(range.location, (CFIndex) (NSMaxRange(last) - range.location));
    }
    return CGSizeMake(ceil(w), ceil(h));
}

CFRange CTFrameGetStringRange(CTFrameRef f) { return f ? ((ClkCTFrame *) f)->range : CFRangeMake(0, 0); }
CFRange CTFrameGetVisibleStringRange(CTFrameRef f) { return f ? ((ClkCTFrame *) f)->visible : CFRangeMake(0, 0); }
CGPathRef CTFrameGetPath(CTFrameRef f) { return f ? ((ClkCTFrame *) f)->path : NULL; }
CFDictionaryRef CTFrameGetFrameAttributes(CTFrameRef f) { return NULL; }
CFArrayRef CTFrameGetLines(CTFrameRef f) { return f ? (CFArrayRef) ((ClkCTFrame *) f)->lines : (CFArrayRef) [NSArray array]; }
void CTFrameGetLineOrigins(CTFrameRef f, CFRange range, CGPoint origins[]) {
    if (!f || !origins) return;
    CFIndex n = [((ClkCTFrame *) f)->lines count];
    CFIndex len = range.length > 0 ? range.length : n - range.location;
    for (CFIndex i = 0; i < len && range.location + i < n; i++) origins[i] = ((ClkCTFrame *) f)->origins[range.location + i];
}
void CTFrameDraw(CTFrameRef f, CGContextRef ctx) {
    if (!f || !ctx) return;
    ClkCTFrame *fr = (ClkCTFrame *) f;
    CFIndex i = 0;
    for (ClkCTLine *l in fr->lines) {
        CGContextSetTextPosition(ctx, fr->origins[i].x, fr->origins[i].y);
        CTLineDraw((CTLineRef) l, ctx);
        i++;
    }
}

CFIndex CTRunGetGlyphCount(CTRunRef run) { return run ? RUN(run)->count : 0; }
CFDictionaryRef CTRunGetAttributes(CTRunRef run) { return run ? (CFDictionaryRef) RUN(run)->attrs : NULL; }
CTRunStatus CTRunGetStatus(CTRunRef run) { return run && RUN(run)->rtl ? kCTRunStatusRightToLeft : kCTRunStatusNoStatus; }
const CGGlyph *CTRunGetGlyphsPtr(CTRunRef run) { return run ? RUN(run)->glyphs : NULL; }
const CGPoint *CTRunGetPositionsPtr(CTRunRef run) { return run ? RUN(run)->positions : NULL; }
const CGSize *CTRunGetAdvancesPtr(CTRunRef run) { return run ? RUN(run)->advances : NULL; }
const CFIndex *CTRunGetStringIndicesPtr(CTRunRef run) { return run ? RUN(run)->indices : NULL; }
static CFRange clamp(CTRunRef run, CFRange r) {
    CFIndex n = run ? RUN(run)->count : 0;
    if (r.length == 0) r = CFRangeMake(r.location, n - r.location);   /* Länge 0 = bis zum Ende */
    if (r.location < 0) r.location = 0;
    if (r.location > n) r.location = n;
    if (r.location + r.length > n) r.length = n - r.location;
    return r;
}
void CTRunGetGlyphs(CTRunRef run, CFRange range, CGGlyph *buf) {
    range = clamp(run, range);
    if (buf && range.length > 0) memcpy(buf, RUN(run)->glyphs + range.location, range.length * sizeof *buf);
}
void CTRunGetPositions(CTRunRef run, CFRange range, CGPoint *buf) {
    range = clamp(run, range);
    if (buf && range.length > 0) memcpy(buf, RUN(run)->positions + range.location, range.length * sizeof *buf);
}
void CTRunGetAdvances(CTRunRef run, CFRange range, CGSize *buf) {
    range = clamp(run, range);
    if (buf && range.length > 0) memcpy(buf, RUN(run)->advances + range.location, range.length * sizeof *buf);
}
void CTRunGetStringIndices(CTRunRef run, CFRange range, CFIndex *buf) {
    range = clamp(run, range);
    if (buf && range.length > 0) memcpy(buf, RUN(run)->indices + range.location, range.length * sizeof *buf);
}
CFRange CTRunGetStringRange(CTRunRef run) { return run ? RUN(run)->range : CFRangeMake(0, 0); }
double CTRunGetTypographicBounds(CTRunRef run, CFRange range, CGFloat *ascent, CGFloat *descent, CGFloat *leading) {
    range = clamp(run, range);
    if (ascent) *ascent = run ? RUN(run)->ascent : 0;
    if (descent) *descent = run ? RUN(run)->descent : 0;
    if (leading) *leading = run ? RUN(run)->leading : 0;
    double w = 0;
    for (CFIndex i = 0; i < range.length; i++) w += RUN(run)->advances[range.location + i].width;
    return w;
}
CGRect CTRunGetImageBounds(CTRunRef run, CGContextRef context, CFRange range) {
    CGFloat a, d;
    double w = CTRunGetTypographicBounds(run, range, &a, &d, NULL);
    return CGRectMake(0, -d, w, a + d);
}
CGAffineTransform CTRunGetTextMatrix(CTRunRef run) { return CGAffineTransformIdentity; }
void CTRunGetBaseAdvancesAndOrigins(CTRunRef run, CFRange range, CGSize *adv, CGPoint *origins) {
    CTRunGetAdvances(run, range, adv);
    range = clamp(run, range);
    if (origins) for (CFIndex i = 0; i < range.length; i++) origins[i] = CGPointZero;
}

/* Mehrere Schriftdateien anmelden; die Einzelanmeldung (CTFontManager.m.sed) trägt sie in fontconfig ein. Die Platzhalter aus usr/lib/sov
 * (Trap-Marken, nicht ausführbar) ließen Logic Pro abstürzen; eigene Funktionen im CoreText selbst gehen den Re-Exporten vor. Logic meldet so
 * die Symbolschrift seiner Plug-in-Fenster an. Der Block bekommt am Mac ein leeres Feld und "fertig" (compat-Test sfr). */
bool CTFontManagerRegisterFontsForURL(CFURLRef url, uint32_t scope, CFErrorRef *error);
static CFArrayRef register_all(CFArrayRef urls, int scope) {
    CFMutableArrayRef bad = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0, n = urls ? CFArrayGetCount(urls) : 0; i < n; i++) {
        CFErrorRef e = NULL;
        if (CTFontManagerRegisterFontsForURL((CFURLRef) CFArrayGetValueAtIndex(urls, i), scope, &e) || e == NULL) continue;
        CFArrayAppendValue(bad, e);
        CFRelease(e);
    }
    return bad;
}
bool clk_ct_regurls(CFArrayRef urls, int scope, bool enabled, bool (^handler)(CFArrayRef, bool)) __asm("_CTFontManagerRegisterFontURLs");
bool clk_ct_regurls(CFArrayRef urls, int scope, bool enabled, bool (^handler)(CFArrayRef, bool)) {
    CFArrayRef bad = register_all(urls, scope);
    if (handler) handler(bad, true);
    CFRelease(bad);
    return true;
}
bool clk_ct_regforurls(CFArrayRef urls, int scope, CFArrayRef *errors) __asm("_CTFontManagerRegisterFontsForURLs");
bool clk_ct_regforurls(CFArrayRef urls, int scope, CFArrayRef *errors) {
    CFArrayRef bad = register_all(urls, scope);
    BOOL ok = CFArrayGetCount(bad) == 0;
    if (errors) *errors = ok ? NULL : (CFArrayRef) CFRetain(bad);
    CFRelease(bad);
    return ok;
}
