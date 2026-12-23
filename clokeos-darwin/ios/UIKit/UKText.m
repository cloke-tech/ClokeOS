/* Textsatz (Zeilenumbruch, Ausrichtung, Kürzen, Schriftersatz) auf CoreGraphics-Glyphen, Zeichnen von Zeichenketten, UILabel und die
 * Klassen rund um Absätze und TextKit. Ohne Unterschneidung, Ligaturen und Schreibrichtung rechts-nach-links. */
#import "UK.h"

/* --- Zeichen -> Glyphe über die cmap-Tabelle der Schrift (Format 4 und 12), je Schrift gemerkt --- */
typedef struct UKFace { CGFontRef f; const uint8_t *t; size_t n; uint32_t off4, off12; int upm; CFDataRef d; uint16_t *bmp; int *adv; int glyphs; struct UKFace *next; } UKFace;
static uint32_t b32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static uint32_t b16(const uint8_t *p) { return p[0] << 8 | p[1]; }
static UKFace *face(UIFont *u) {
    static UKFace *all; CGFontRef f = [u ukCGFont];
    for (UKFace *x = all; x; x = x->next) if (x->f == f) return x;
    UKFace *x = calloc(1, sizeof *x); x->f = f; x->upm = CGFontGetUnitsPerEm(f) ?: 1000; x->glyphs = (int)CGFontGetNumberOfGlyphs(f);
    x->d = CGFontCopyTableForTag(f, 'cmap');
    if (x->d) {
        x->t = CFDataGetBytePtr(x->d); x->n = CFDataGetLength(x->d);
        for (uint32_t i = 0, k = x->n > 4 ? b16(x->t + 2) : 0; i < k && 4 + i * 8 + 8 <= x->n; i++) {
            uint32_t o = b32(x->t + 4 + i * 8 + 4); if (o + 16 > x->n) continue; uint32_t fm = b16(x->t + o), pl = b16(x->t + 4 + i * 8);
            if (pl != 0 && pl != 3) continue;
            if (fm == 4) x->off4 = o; else if (fm == 12) x->off12 = o;
        }
    } else uk_missing("CGFontCopyTableForTag(cmap)");
    x->bmp = malloc(65536 * 2); memset(x->bmp, 0xff, 65536 * 2);
    x->adv = malloc(sizeof(int) * (x->glyphs + 1)); for (int i = 0; i <= x->glyphs; i++) x->adv[i] = INT32_MIN;
    x->next = all; all = x; return x;
}
static uint32_t cmap(UKFace *x, uint32_t c) {
    if (x->off12) {
        const uint8_t *p = x->t + x->off12; uint32_t n = b32(p + 12), a = 0, b = n; if (x->off12 + 16 + (size_t)n * 12 > x->n) return 0;
        while (a < b) { uint32_t m = (a + b) / 2; const uint8_t *g = p + 16 + m * 12; if (c < b32(g)) b = m; else if (c > b32(g + 4)) a = m + 1; else return b32(g + 8) + c - b32(g); }
        return 0;
    }
    if (x->off4 && c < 65536) {
        const uint8_t *p = x->t + x->off4, *end = x->t + x->n; uint32_t s = b16(p + 6) / 2; if (p + 16 + s * 8 > end) return 0;
        for (uint32_t i = 0; i < s; i++) { uint32_t e = b16(p + 14 + i * 2); if (c > e) continue; uint32_t st = b16(p + 16 + s * 2 + i * 2); if (c < st) return 0;
            uint32_t d = b16(p + 16 + s * 4 + i * 2); const uint8_t *r = p + 16 + s * 6 + i * 2; uint32_t ro = b16(r); if (!ro) return (c + d) & 0xffff;
            const uint8_t *q = r + ro + (c - st) * 2; if (q + 2 > end) return 0; uint32_t g = b16(q); return g ? (g + d) & 0xffff : 0; }
    }
    return 0;
}
static CGGlyph glyph(UIFont *u, uint32_t c) {
    UKFace *x = face(u); if (c < 65536 && x->bmp[c] != 0xffff) return x->bmp[c];
    uint32_t g = cmap(x, c);
    if (!g && !x->d && c < 65536) { NSUInteger k = 0; unichar h = c; id ns = [u forwardingTargetForSelector:@selector(self)]; if ([ns respondsToSelector:@selector(getGlyphs:forCharacters:length:)]) ((void (*)(id, SEL, NSUInteger *, unichar *, NSUInteger))objc_msgSend)(ns, @selector(getGlyphs:forCharacters:length:), &k, &h, 1); g = (uint32_t)k; }
    if (c < 65536) x->bmp[c] = g; return g;
}
static double advance(UIFont *u, CGGlyph g) {
    UKFace *x = face(u); if (g > x->glyphs) return 0;
    if (x->adv[g] == INT32_MIN) { int a = 0; CGFontGetGlyphAdvances(x->f, &g, 1, &a); x->adv[g] = a; }
    return x->adv[g] * u.pointSize / x->upm;
}
static NSArray<UIFont *> *fallbacks(UIFont *f) {
    static NSMutableDictionary *m; if (!m) m = [NSMutableDictionary dictionary];
    NSString *k = [NSString stringWithFormat:@"%g/%d", f.pointSize, f.ukWeight >= .3];
    NSArray *a = m[k]; if (a) return a;
    NSMutableArray *l = [NSMutableArray array];
    for (NSString *n in f.ukWeight >= .3 ? @[@"Inter-Bold", @"DejaVuSans-Bold", @"DejaVu Sans", @"Standard Symbols PS"] : @[@"Inter-Regular", @"DejaVu Sans", @"DejaVu Math TeX Gyre", @"Standard Symbols PS"]) {
        UIFont *u = ((id (*)(id, SEL, id, id, CGFloat, CGFloat, BOOL))objc_msgSend)([UIFont class], @selector(uk:name:size:weight:italic:), n, n, f.pointSize, f.ukWeight, NO); if (u) [l addObject:u];
    }
    return m[k] = l;
}

NSAttributedString *uk_attr(NSString *s, UIFont *f, UIColor *c, NSTextAlignment a, NSLineBreakMode m) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new]; p.alignment = a; p.lineBreakMode = m;
    return [[NSAttributedString alloc] initWithString:s ?: @"" attributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: p}];
}

typedef struct { NSRange r; __unsafe_unretained UIFont *f; __unsafe_unretained NSDictionary *a; double asc, desc; __unsafe_unretained NSTextAttachment *att; CGRect ab; } UKRun;
@implementation UKLayout { UKRun *_runs; int _nr; CGGlyph *_g; NSMutableArray *_keep; double _ew; UIFont *_ef; }
- (void)dealloc { free(lines); free(adv); free(_runs); free(_g); }
static UIFont *font_of(NSDictionary *a) {
    id f = a[NSFontAttributeName]; if ([f isKindOfClass:[UIFont class]]) return f;
    if ([f respondsToSelector:@selector(fontName)]) return [UIFont fontWithName:[f fontName] size:[f pointSize]] ?: uk_font([f pointSize], 0);
    return uk_font(12, 0);
}
static BOOL breaks_after(unichar c, unichar n) {
    if (c == ' ' || c == '\t' || c == 0x200b || c == '-' || c == 0x2013 || c == 0x2014 || c == 0xad) return YES;
    if (c == '/' && n != '/' ) return NO;
    BOOL cjk = (c >= 0x2e80 && c < 0xa000) || (c >= 0xac00 && c < 0xd7a4) || (c >= 0xff00 && c < 0xffef);
    BOOL cn = (n >= 0x2e80 && n < 0xa000) || (n >= 0xac00 && n < 0xd7a4);
    return (cjk && !(n == 0x3001 || n == 0x3002 || n == 0xff0c || n == 0xff01 || n == 0xff1f)) || cn;
}
+ (instancetype)layout:(NSAttributedString *)s width:(CGFloat)w maxLines:(NSInteger)max mode:(NSLineBreakMode)mode {
    UKLayout *L = [self new]; L->text = s = [s copy] ?: [[NSAttributedString alloc] init]; L->_keep = [NSMutableArray array]; L->scale = 1;
    NSString *str = s.string; NSUInteger n = str.length, i = 0;
    if (w <= 0) w = 1e7;
    unichar *ch = malloc((n + 1) * 2); [str getCharacters:ch range:NSMakeRange(0, n)]; ch[n] = 0;
    L->adv = calloc(n + 1, sizeof(CGFloat)); L->_g = calloc(n + 1, sizeof(CGGlyph));
    int cr = 0;
#define ADDRUN(R) do { if (L->_nr == cr) L->_runs = realloc(L->_runs, sizeof(UKRun) * (cr = cr * 2 + 4)); L->_runs[L->_nr++] = (R); } while (0)
    while (i < n) {
        NSRange e; NSDictionary *a = [s attributesAtIndex:i effectiveRange:&e]; if (!a) a = @{}; [L->_keep addObject:a]; NSUInteger end = MIN(n, NSMaxRange(e)); if (end <= i) break;
        UIFont *f = font_of(a); [L->_keep addObject:f]; double kern = [a[NSKernAttributeName] doubleValue], bo = [a[NSBaselineOffsetAttributeName] doubleValue];
        NSTextAttachment *att = a[NSAttachmentAttributeName];
        UKRun r = {{i, 0}, f, a, f.ascender + bo, -f.descender - bo, nil, CGRectZero};
        for (NSUInteger j = i; j < end; j++) {
            unichar c = ch[j]; UIFont *use = f; CGGlyph g = 0; double ad = 0; int extra = 0;
            if (c == 0xfffc && att) {
                if (r.r.length) { ADDRUN(r); }
                CGRect b = att.bounds; if (CGRectIsEmpty(b)) b = (CGRect){CGPointZero, att.image.size};
                UKRun q = {{j, 1}, f, a, fmax(0, CGRectGetMaxY(b)), fmax(0, -b.origin.y), att, b}; ADDRUN(q); L->adv[j] = b.size.width + kern;
                r = (UKRun){{j + 1, 0}, f, a, f.ascender + bo, -f.descender - bo, nil, CGRectZero}; continue;
            }
            uint32_t u = c; if (c >= 0xd800 && c < 0xdc00 && j + 1 < end && ch[j + 1] >= 0xdc00 && ch[j + 1] < 0xe000) { u = 0x10000 + ((c - 0xd800) << 10) + (ch[j + 1] - 0xdc00); extra = 1; }
            if (c == 0xa0) u = ' ';
            BOOL ctl = c < 32 || c == 0x7f || c == 0x200b || c == 0x200d || c == 0x200e || c == 0x200f || c == 0x2028 || c == 0x2029 || (c >= 0xfe00 && c <= 0xfe0f) || c == 0xad || c == 0xfeff;
            if (!ctl) {
                g = glyph(f, u);
                if (!g) for (UIFont *q in fallbacks(f)) if ((g = glyph(q, u))) { use = q; break; }
                ad = advance(use, g) + kern;
            }
            if (use != r.f) { if (r.r.length) ADDRUN(r); double as = use.ascender, de = -use.descender; if (use != f) { as = fmin(as, f.ascender); de = fmin(de, -f.descender); } r = (UKRun){{j, 0}, use, a, as + bo, de - bo, nil, CGRectZero}; }
            L->_g[j] = g; L->adv[j] = ad; r.r.length += 1 + extra; j += extra;
        }
        if (r.r.length) ADDRUN(r);
        i = end;
    }
    /* Zeilen */
    double y = 0; i = 0; int run = 0; BOOL trailing = n == 0 || ch[n - 1] == '\n';
    while (i < n || (trailing && i == n)) {
        NSParagraphStyle *ps = n ? [s attribute:NSParagraphStyleAttributeName atIndex:MIN(i, n - 1) effectiveRange:NULL] : nil; if (![ps respondsToSelector:@selector(lineBreakMode)]) ps = nil;
        NSUInteger pe = i; while (pe < n && ch[pe] != '\n' && ch[pe] != '\r' && ch[pe] != 0x2029 && ch[pe] != 0x2028) pe++;
        NSUInteger next = pe < n ? pe + 1 + (ch[pe] == '\r' && ch[pe + 1] == '\n') : pe; BOOL first = YES;
        if (i > 0 && ps.paragraphSpacingBefore > 0) y += ps.paragraphSpacingBefore;
        do {
            double ind = ps ? (first ? ps.firstLineHeadIndent : ps.headIndent) : 0, tail = ps.tailIndent, room = tail > 0 ? tail - ind : w + tail - ind, x = 0; if (room < 1) room = 1;
            BOOL last = max > 0 && L->count == max - 1; NSLineBreakMode m = last || max == 1 ? mode : ps && ps.lineBreakMode <= NSLineBreakByCharWrapping ? ps.lineBreakMode : mode <= NSLineBreakByCharWrapping ? mode : NSLineBreakByWordWrapping;
            NSUInteger j = i, brk = 0; BOOL over = NO; double bx = 0;
            for (; j < pe; j++) {
                if (ch[j] == '\t') { double st = 28; NSArray<NSTextTab *> *tabs = ps.tabStops; double to = 0; for (NSTextTab *t in tabs) if (t.location > ind + x + .01) { to = t.location - ind; break; } if (!to) to = (floor((ind + x) / st + 1e-6) + 1) * st - ind; L->adv[j] = to - x; }
                if (x + L->adv[j] > room + 0.01 && j > i && ch[j] != ' ') { over = YES; break; }
                x += L->adv[j];
                if (j + 1 < pe && breaks_after(ch[j], ch[j + 1])) { brk = j + 1; bx = x; }
            }
            NSUInteger end = j; BOOL cut = NO;
            if (over) {
                if (last && max > 0 && m >= NSLineBreakByTruncatingHead) cut = YES;
                else if (last && m == NSLineBreakByClipping) end = pe;
                else if (m != NSLineBreakByCharWrapping && brk > i) { end = brk; x = bx; }
                else if (end > i && ch[end] >= 0xdc00 && ch[end] < 0xe000) { end--; x -= L->adv[end]; }
            } else if (last && next < n && m >= NSLineBreakByTruncatingHead) cut = YES;
            UKLine l = {{i, end - i}, 0, y, x, 0, 0, 0, NO};
            while (run > 0 && L->_nr && (run >= L->_nr || L->_runs[run].r.location > i)) run--;
            while (run < L->_nr && NSMaxRange(L->_runs[run].r) <= i && run + 1 < L->_nr) run++;
            for (int q = run; q < L->_nr && L->_runs[q].r.location < MAX(end, i + 1); q++) { if (NSMaxRange(L->_runs[q].r) <= i && end > i) continue; l.ascent = fmax(l.ascent, L->_runs[q].asc); l.descent = fmax(l.descent, L->_runs[q].desc); }
            if (!L->_nr || (l.ascent == 0 && l.descent == 0)) { UIFont *f = n ? font_of([s attributesAtIndex:MIN(i, n - 1) effectiveRange:NULL]) : uk_font(17, 0); l.ascent = f.ascender; l.descent = -f.descender; }
            if (cut) {
                UIFont *f = L->_nr ? L->_runs[MIN(run, L->_nr - 1)].f : uk_font(17, 0); L->_ef = f; double ew = L->_ew = advance(f, glyph(f, 0x2026));
                while (end > i && x + ew > room + .01) { end--; x -= L->adv[end]; }
                while (end > i && (ch[end - 1] == ' ' || (ch[end - 1] >= 0xd800 && ch[end - 1] < 0xdc00))) { end--; x -= L->adv[end]; }
                l.range.length = end - i; l.width = x + ew; l.cut = YES; L->truncated = YES;
            } else { NSUInteger e = end; while (e > i && ch[e - 1] == ' ' && end < pe) { e--; x -= L->adv[e]; } l.width = x; }
            double h = l.ascent + l.descent;
            if (ps) { double t = h; if (ps.lineHeightMultiple > 0) t *= ps.lineHeightMultiple; if (ps.minimumLineHeight > 0) t = fmax(t, ps.minimumLineHeight); if (ps.maximumLineHeight > 0) t = fmin(t, ps.maximumLineHeight); l.ascent += t - h; h = t; }
            l.height = h; l.x = ind;
            NSTextAlignment al = ps.alignment;
            if (w < 1e6) l.x += al == NSTextAlignmentCenter ? (room - l.width) / 2 : al == NSTextAlignmentRight ? room - l.width : 0;
            if (L->count == L->cap) L->lines = realloc(L->lines, sizeof(UKLine) * (L->cap = L->cap * 2 + 4));
            L->lines[L->count++] = l;
            L->used.width = fmax(L->used.width, w < 1e6 && al != NSTextAlignmentCenter && al != NSTextAlignmentRight ? l.x + l.width : ind + l.width); L->used.height = y + h;
            y += h; if (ps) y += ps.lineSpacing;
            first = NO; i = end;
            if (last) { i = n; break; }
            while (over && i < pe && ch[i] == ' ' && m != NSLineBreakByCharWrapping) i++;      /* Leerzeichen am Umbruch */
        } while (i < pe);
        if (max > 0 && L->count >= max) break;
        if (pe >= n) break;
        if (ps) y += ps.paragraphSpacing;
        i = next;
        if (i == n && !trailing) break;
        if (i == n && trailing) { /* leere letzte Zeile */ }
        if (i > n) break;
        if (i == n && L->count && NSMaxRange(L->lines[L->count - 1].range) == n && L->lines[L->count - 1].range.length == 0 && n > 0 && ch[n - 1] != '\n') break;
    }
    /* Shrift und Attribute leben in text und _keep */
    free(ch); return L;
}
- (void)drawAt:(CGPoint)p { [self drawAt:p range:NSMakeRange(0, text.length) background:YES]; }
static CGColorRef color_of(id c, BOOL *ok) { *ok = c != nil; if ([c isKindOfClass:[UIColor class]] || [c respondsToSelector:@selector(CGColor)]) return [c CGColor]; return c ? (__bridge CGColorRef)c : [UIColor blackColor].CGColor; }
- (void)drawAt:(CGPoint)p range:(NSRange)lim background:(BOOL)bg {
    CGContextRef c = UIGraphicsGetCurrentContext(); if (!c || !count) return;
    CGRect clip = CGContextGetClipBoundingBox(c); BOOL hasClip = !CGRectIsEmpty(clip) && !CGRectIsInfinite(clip);
    CGContextSaveGState(c); CGContextSetTextMatrix(c, CGAffineTransformMakeScale(1, -1));
    for (int k = 0; k < count; k++) {
        UKLine l = lines[k]; double x = p.x + l.x, by = p.y + l.y + l.ascent;
        if (hasClip && (p.y + l.y + l.height + 20 < clip.origin.y || p.y + l.y - 20 > CGRectGetMaxY(clip))) continue;
        NSUInteger le = NSMaxRange(l.range); int q = 0, b = _nr; while (q < b) { int m = (q + b) / 2; if (NSMaxRange(_runs[m].r) <= l.range.location) q = m + 1; else b = m; }
        NSDictionary *la = nil;
        for (; q < _nr && _runs[q].r.location < le; q++) {
            UKRun r = _runs[q]; NSUInteger s = MAX(r.r.location, l.range.location), e = MIN(NSMaxRange(r.r), le); double w = 0; for (NSUInteger j = s; j < e; j++) w += adv[j];
            la = r.a; double bo = [r.a[NSBaselineOffsetAttributeName] doubleValue], ty = by - bo; BOOL ok;
            id back = r.a[NSBackgroundColorAttributeName];
            if (back && bg) { CGContextSetFillColorWithColor(c, color_of(back, &ok)); CGContextFillRect(c, CGRectMake(x, p.y + l.y, w, l.height)); }
            id fg = r.a[NSForegroundColorAttributeName] ?: r.a[(id)kCTForegroundColorAttributeName]; if (!fg && r.a[NSLinkAttributeName]) fg = [UIColor linkColor];
            CGColorRef col = color_of(fg, &ok);
            if (r.att) {
                UIImage *im = r.att.image; CGRect f = CGRectMake(x + r.ab.origin.x, ty - CGRectGetMaxY(r.ab), r.ab.size.width, r.ab.size.height);
                if ([im ukIsTemplate:NO]) im = [im ukTinted:[UIColor colorWithCGColor:col]];
                [im drawInRect:f];
            } else {
                NSShadow *sh = r.a[NSShadowAttributeName];
                for (int pass = sh ? 0 : 1; pass < 2; pass++) {
                    CGFloat dx = pass ? 0 : sh.shadowOffset.width, dy = pass ? 0 : sh.shadowOffset.height;
                    CGColorRef use = pass ? col : color_of(sh.shadowColor ?: [UIColor colorWithWhite:0 alpha:1. / 3], &ok);
                    CGContextSetFillColorWithColor(c, use);
                    CGContextSetFont(c, [r.f ukCGFont]); CGContextSetFontSize(c, r.f.pointSize);
                    CGGlyph gb[256]; CGSize ab[256]; int gn = 0; double gx = x, cx = x;
                    for (NSUInteger j = s; j <= e; j++) {
                        if (j == e || gn == 256) { if (gn) { CGContextSetTextPosition(c, gx + dx, ty + dy); CGContextShowGlyphsWithAdvances(c, gb, ab, gn); } gn = 0; gx = cx; if (j == e) break; }
                        if (_g[j]) { gb[gn] = _g[j]; ab[gn++] = CGSizeMake(adv[j], 0); } else if (adv[j]) { if (gn) { CGContextSetTextPosition(c, gx + dx, ty + dy); CGContextShowGlyphsWithAdvances(c, gb, ab, gn); gn = 0; } gx = cx + adv[j]; }
                        cx += adv[j];
                    }
                }
                double th = fmax(1 / clkhost_scale(), r.f.pointSize / 16);
                NSInteger ul = [r.a[NSUnderlineStyleAttributeName] integerValue], st = [r.a[NSStrikethroughStyleAttributeName] integerValue];
                if (ul & 0xf) { CGContextSetFillColorWithColor(c, color_of(r.a[NSUnderlineColorAttributeName] ?: fg, &ok)); double t = (ul & 0xf) == NSUnderlineStyleThick ? th * 2 : th; CGContextFillRect(c, CGRectMake(x, uk_px(ty + r.f.pointSize * .11), w, t)); if ((ul & 0xf) == NSUnderlineStyleDouble) CGContextFillRect(c, CGRectMake(x, uk_px(ty + r.f.pointSize * .11) + 2 * t, w, t)); }
                if (st & 0xf) { CGContextSetFillColorWithColor(c, color_of(r.a[NSStrikethroughColorAttributeName] ?: fg, &ok)); CGContextFillRect(c, CGRectMake(x, uk_px(ty - r.f.xHeight / 2), w, th)); }
            }
            x += w;
        }
        if (l.cut && _ef) {
            BOOL ok; CGContextSetFillColorWithColor(c, color_of(la[NSForegroundColorAttributeName] ?: (_nr ? _runs[0].a[NSForegroundColorAttributeName] : nil), &ok)); CGContextSetFont(c, [_ef ukCGFont]); CGContextSetFontSize(c, _ef.pointSize);
            CGGlyph g = glyph(_ef, 0x2026); CGSize a = CGSizeMake(_ew, 0); CGContextSetTextPosition(c, x, by); CGContextShowGlyphsWithAdvances(c, &g, &a, 1);
        }
    }
    CGContextRestoreGState(c);
}
- (int)lineOf:(NSUInteger)i { for (int k = count - 1; k >= 0; k--) if (lines[k].range.location <= i) return k; return 0; }
- (CGRect)caretAt:(NSUInteger)i {
    if (!count) return CGRectMake(0, 0, 2, 20);
    UKLine l = lines[[self lineOf:i]]; double x = l.x; for (NSUInteger j = l.range.location; j < i && j < NSMaxRange(l.range); j++) x += adv[j];
    return CGRectMake(x, l.y, 2, l.height);
}
- (NSUInteger)indexAt:(CGPoint)p {
    if (!count) return 0; int k = 0; while (k < count - 1 && p.y >= lines[k + 1].y) k++;
    UKLine l = lines[k]; double x = l.x; NSUInteger j = l.range.location, e = NSMaxRange(l.range);
    for (; j < e; j++) { if (p.x < x + adv[j] / 2) break; x += adv[j]; }
    while (j > l.range.location && j < text.length && CFStringIsSurrogateLowCharacter([text.string characterAtIndex:j])) j--;
    if (j == e && k < count - 1 && e > l.range.location && lines[k + 1].range.location == e && [text.string characterAtIndex:e - 1] == ' ') j--;
    return j;
}
- (NSArray<NSValue *> *)rectsFor:(NSRange)r {
    NSMutableArray *a = [NSMutableArray array];
    for (int k = 0; k < count; k++) {
        UKLine l = lines[k]; NSUInteger s = MAX(r.location, l.range.location), ln = k + 1 < count ? lines[k + 1].range.location : text.length, e = MIN(NSMaxRange(r), ln); if (s >= e && !(s == e && 0)) continue;
        double x = l.x; NSUInteger j = l.range.location; for (; j < s && j < NSMaxRange(l.range); j++) x += adv[j]; double w = 0; for (; j < e && j < NSMaxRange(l.range); j++) w += adv[j];
        if (e > NSMaxRange(l.range) || w == 0) w += 5;
        [a addObject:[NSValue valueWithCGRect:CGRectMake(x, l.y, w, k + 1 < count ? lines[k + 1].y - l.y : l.height)]];
    }
    return a;
}
@end

#pragma mark - Absatz, Schatten, Anhang

@implementation NSParagraphStyle { @public CGFloat _v[12]; NSInteger _al, _lb, _wd, _st; float _hy; BOOL _ti; NSArray *_tabs, *_lists; }
+ (NSParagraphStyle *)defaultParagraphStyle { static id p; if (!p) p = [NSParagraphStyle new]; return p; }
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(NSString *)l { return NSWritingDirectionLeftToRight; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { if ((self = [super init])) { _al = NSTextAlignmentNatural; _wd = -1; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { if ((self = [self init])) { _al = [c containsValueForKey:@"NSAlignment"] ? [c decodeIntegerForKey:@"NSAlignment"] : NSTextAlignmentNatural; _v[0] = [c decodeDoubleForKey:@"NSLineSpacing"]; _v[1] = [c decodeDoubleForKey:@"NSParagraphSpacing"]; _v[2] = [c decodeDoubleForKey:@"NSHeadIndent"]; _v[3] = [c decodeDoubleForKey:@"NSTailIndent"]; _v[4] = [c decodeDoubleForKey:@"NSFirstLineHeadIndent"]; _lb = [c decodeIntegerForKey:@"NSLineBreakMode"]; _v[5] = [c decodeDoubleForKey:@"NSMinLineHeight"]; _v[6] = [c decodeDoubleForKey:@"NSMaxLineHeight"]; _v[7] = [c decodeDoubleForKey:@"NSLineHeightMultiple"]; } return self; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_al forKey:@"NSAlignment"]; [c encodeInteger:_lb forKey:@"NSLineBreakMode"]; [c encodeDouble:_v[0] forKey:@"NSLineSpacing"]; }
- (id)copyInto:(NSParagraphStyle *)p { memcpy(p->_v, _v, sizeof _v); p->_al = _al; p->_lb = _lb; p->_wd = _wd; p->_st = _st; p->_hy = _hy; p->_ti = _ti; p->_tabs = _tabs; p->_lists = _lists; return p; }
- (id)copyWithZone:(NSZone *)z { return [self copyInto:[NSParagraphStyle new]]; }
- (id)mutableCopyWithZone:(NSZone *)z { return [self copyInto:[NSMutableParagraphStyle new]]; }
- (BOOL)isEqual:(id)o { if (o == self) return YES; if (![o isKindOfClass:[NSParagraphStyle class]]) return NO; NSParagraphStyle *p = o; return !memcmp(p->_v, _v, sizeof _v) && p->_al == _al && p->_lb == _lb && (p->_tabs == _tabs || [p->_tabs isEqual:_tabs]); }
- (NSUInteger)hash { return (NSUInteger)(_v[0] * 7 + _v[2] * 31 + _al * 101 + _lb); }
#define PG(t, get, set, i) - (t)get { return _v[i]; }
- (CGFloat)lineSpacing { return _v[0]; } - (CGFloat)paragraphSpacing { return _v[1]; } - (CGFloat)headIndent { return _v[2]; } - (CGFloat)tailIndent { return _v[3]; } - (CGFloat)firstLineHeadIndent { return _v[4]; }
- (CGFloat)minimumLineHeight { return _v[5]; } - (CGFloat)maximumLineHeight { return _v[6]; } - (CGFloat)lineHeightMultiple { return _v[7]; } - (CGFloat)paragraphSpacingBefore { return _v[8]; } - (CGFloat)defaultTabInterval { return _v[9]; }
- (NSTextAlignment)alignment { return _al; } - (NSLineBreakMode)lineBreakMode { return _lb; } - (NSWritingDirection)baseWritingDirection { return _wd; } - (float)hyphenationFactor { return _hy; }
- (BOOL)usesDefaultHyphenation { return NO; } - (NSArray *)tabStops { return _tabs ?: @[]; } - (BOOL)allowsDefaultTighteningForTruncation { return _ti; } - (NSLineBreakStrategy)lineBreakStrategy { return _st; } - (NSArray *)textLists { return _lists ?: @[]; }
@end
@implementation NSMutableParagraphStyle
@dynamic lineSpacing, paragraphSpacing, headIndent, tailIndent, firstLineHeadIndent, minimumLineHeight, maximumLineHeight, lineHeightMultiple, paragraphSpacingBefore, defaultTabInterval, alignment, lineBreakMode, baseWritingDirection, hyphenationFactor, usesDefaultHyphenation, tabStops, allowsDefaultTighteningForTruncation, lineBreakStrategy, textLists;
- (void)setLineSpacing:(CGFloat)x { _v[0] = x; } - (void)setParagraphSpacing:(CGFloat)x { _v[1] = x; } - (void)setHeadIndent:(CGFloat)x { _v[2] = x; } - (void)setTailIndent:(CGFloat)x { _v[3] = x; } - (void)setFirstLineHeadIndent:(CGFloat)x { _v[4] = x; }
- (void)setMinimumLineHeight:(CGFloat)x { _v[5] = x; } - (void)setMaximumLineHeight:(CGFloat)x { _v[6] = x; } - (void)setLineHeightMultiple:(CGFloat)x { _v[7] = x; } - (void)setParagraphSpacingBefore:(CGFloat)x { _v[8] = x; } - (void)setDefaultTabInterval:(CGFloat)x { _v[9] = x; }
- (void)setAlignment:(NSTextAlignment)x { _al = x; } - (void)setLineBreakMode:(NSLineBreakMode)x { _lb = x; } - (void)setBaseWritingDirection:(NSWritingDirection)x { _wd = x; } - (void)setHyphenationFactor:(float)x { _hy = x; }
- (void)setUsesDefaultHyphenation:(BOOL)x {} - (void)setTabStops:(NSArray *)x { _tabs = [x copy]; } - (void)setAllowsDefaultTighteningForTruncation:(BOOL)x { _ti = x; } - (void)setLineBreakStrategy:(NSLineBreakStrategy)x { _st = x; } - (void)setTextLists:(NSArray *)x { _lists = [x copy]; }
- (void)addTabStop:(NSTextTab *)t { _tabs = [(_tabs ?: @[]) arrayByAddingObject:t]; } - (void)removeTabStop:(NSTextTab *)t { NSMutableArray *a = [_tabs mutableCopy]; [a removeObject:t]; _tabs = a; }
- (void)setParagraphStyle:(NSParagraphStyle *)p { [p copyInto:self]; }
@end
@implementation NSTextTab { NSTextAlignment _a; CGFloat _l; NSDictionary *_o; }
- (instancetype)initWithTextAlignment:(NSTextAlignment)a location:(CGFloat)l options:(NSDictionary *)o { if ((self = [super init])) { _a = a; _l = l; _o = o ?: @{}; } return self; }
- (NSTextAlignment)alignment { return _a; } - (CGFloat)location { return _l; } - (NSDictionary *)options { return _o; }
- (id)copyWithZone:(NSZone *)z { return self; } - (instancetype)initWithCoder:(NSCoder *)c { return [self initWithTextAlignment:0 location:[c decodeDoubleForKey:@"NSLocation"] options:nil]; } - (void)encodeWithCoder:(NSCoder *)c {}
+ (BOOL)supportsSecureCoding { return YES; }
@end
@implementation NSShadow
- (id)copyWithZone:(NSZone *)z { NSShadow *s = [[self class] new]; s.shadowOffset = self.shadowOffset; s.shadowBlurRadius = self.shadowBlurRadius; s.shadowColor = self.shadowColor; return s; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {} + (BOOL)supportsSecureCoding { return YES; }
@end
@implementation NSTextAttachment { NSString *_type; }
+ (NSTextAttachment *)textAttachmentWithImage:(UIImage *)i { NSTextAttachment *t = [self new]; t.image = i; return t; }
- (instancetype)initWithData:(NSData *)d ofType:(NSString *)t { if ((self = [super init])) { self.contents = d; _type = t; if (d) self.image = [UIImage imageWithData:d]; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {} + (BOOL)supportsSecureCoding { return YES; }
@end
@implementation NSAttributedString (UKAttachment)
+ (NSAttributedString *)attributedStringWithAttachment:(NSTextAttachment *)a { return [[NSAttributedString alloc] initWithString:@"\ufffc" attributes:@{NSAttachmentAttributeName: a}]; }
+ (NSAttributedString *)attributedStringWithAttachment:(NSTextAttachment *)a attributes:(NSDictionary *)d { NSMutableDictionary *m = [d mutableCopy]; m[NSAttachmentAttributeName] = a; return [[NSAttributedString alloc] initWithString:@"\ufffc" attributes:m]; }
- (BOOL)containsAttachmentsInRange:(NSRange)r { return [self.string rangeOfString:@"\ufffc" options:0 range:r].location != NSNotFound; }
@end
@implementation NSStringDrawingContext @end

#pragma mark - Zeichenketten zeichnen

static UKLayout *lay(NSAttributedString *s, CGSize z, NSStringDrawingOptions o) {
    NSParagraphStyle *p = s.length ? [s attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil; NSLineBreakMode m = p ? p.lineBreakMode : NSLineBreakByWordWrapping;
    BOOL one = !(o & NSStringDrawingUsesLineFragmentOrigin);
    UKLayout *l = [UKLayout layout:s width:z.width > 0 ? z.width : 0 maxLines:one && m >= NSLineBreakByClipping ? 1 : 0 mode:m];
    if ((o & NSStringDrawingTruncatesLastVisibleLine) && z.height > 0 && l->used.height > z.height + .5 && l->count > 1) { int n = 0; while (n < l->count && l->lines[n].y + l->lines[n].height <= z.height + .5) n++; l = [UKLayout layout:s width:z.width maxLines:MAX(1, n) mode:NSLineBreakByTruncatingTail]; }
    return l;
}
@implementation NSAttributedString (UKDrawing)
- (CGSize)size { UKLayout *l = [UKLayout layout:self width:0 maxLines:0 mode:0]; return l->used; }
- (void)drawAtPoint:(CGPoint)p { [[UKLayout layout:self width:0 maxLines:0 mode:0] drawAt:p]; }
- (void)drawInRect:(CGRect)r { [self drawWithRect:r options:NSStringDrawingUsesLineFragmentOrigin context:nil]; }
- (void)drawWithRect:(CGRect)r options:(NSStringDrawingOptions)o context:(NSStringDrawingContext *)x { UKLayout *l = lay(self, r.size, o); [l drawAt:CGPointMake(r.origin.x, o & NSStringDrawingUsesLineFragmentOrigin ? r.origin.y : r.origin.y - (l->count ? l->lines[0].ascent : 0))]; }
- (CGRect)boundingRectWithSize:(CGSize)z options:(NSStringDrawingOptions)o context:(NSStringDrawingContext *)x { UKLayout *l = lay(self, z, o); return CGRectMake(0, o & NSStringDrawingUsesLineFragmentOrigin || !l->count ? 0 : -l->lines[0].ascent, l->used.width, l->used.height); }
@end
static NSAttributedString *mk(NSString *s, NSDictionary *a) { return [[NSAttributedString alloc] initWithString:s attributes:a ?: @{}]; }
@implementation NSString (UKDrawing)
- (CGSize)sizeWithAttributes:(NSDictionary *)a { return [mk(self, a) size]; }
- (void)drawAtPoint:(CGPoint)p withAttributes:(NSDictionary *)a { [mk(self, a) drawAtPoint:p]; }
- (void)drawInRect:(CGRect)r withAttributes:(NSDictionary *)a { [mk(self, a) drawInRect:r]; }
- (void)drawWithRect:(CGRect)r options:(NSStringDrawingOptions)o attributes:(NSDictionary *)a context:(NSStringDrawingContext *)x { [mk(self, a) drawWithRect:r options:o context:x]; }
- (CGRect)boundingRectWithSize:(CGSize)z options:(NSStringDrawingOptions)o attributes:(NSDictionary *)a context:(NSStringDrawingContext *)x { return [mk(self, a) boundingRectWithSize:z options:o context:x]; }
/* bis iOS 6 */
- (CGSize)sizeWithFont:(UIFont *)f { return [self sizeWithAttributes:@{NSFontAttributeName: f}]; }
- (CGSize)sizeWithFont:(UIFont *)f constrainedToSize:(CGSize)z lineBreakMode:(NSLineBreakMode)m { UKLayout *l = [UKLayout layout:uk_attr(self, f, [UIColor blackColor], 0, m) width:z.width maxLines:0 mode:m]; return CGSizeMake(l->used.width, fmin(l->used.height, z.height)); }
- (CGSize)sizeWithFont:(UIFont *)f constrainedToSize:(CGSize)z { return [self sizeWithFont:f constrainedToSize:z lineBreakMode:NSLineBreakByWordWrapping]; }
- (CGSize)sizeWithFont:(UIFont *)f forWidth:(CGFloat)w lineBreakMode:(NSLineBreakMode)m { CGSize z = [self sizeWithFont:f]; z.width = fmin(z.width, w); return z; }
static UIColor *fill(void) { return [UIColor blackColor]; }
- (CGSize)drawAtPoint:(CGPoint)p withFont:(UIFont *)f { NSAttributedString *a = uk_attr(self, f, fill(), 0, 0); [a drawAtPoint:p]; return a.size; }
- (CGSize)drawInRect:(CGRect)r withFont:(UIFont *)f lineBreakMode:(NSLineBreakMode)m alignment:(NSTextAlignment)al { UKLayout *l = [UKLayout layout:uk_attr(self, f, fill(), al, m) width:r.size.width maxLines:0 mode:m]; [l drawAt:r.origin]; return l->used; }
- (CGSize)drawInRect:(CGRect)r withFont:(UIFont *)f lineBreakMode:(NSLineBreakMode)m { return [self drawInRect:r withFont:f lineBreakMode:m alignment:0]; }
- (CGSize)drawInRect:(CGRect)r withFont:(UIFont *)f { return [self drawInRect:r withFont:f lineBreakMode:0 alignment:0]; }
@end

#pragma mark - TextKit (nur, was Programme an UITextView abfragen)

@implementation NSTextStorage { NSMutableAttributedString *_s; NSMutableArray *_lm; int _ed; }
- (instancetype)init { if ((self = [super init])) { _s = [[NSMutableAttributedString alloc] init]; _lm = [NSMutableArray array]; } return self; }
- (instancetype)initWithString:(NSString *)s { return [self initWithString:s attributes:@{}]; }
- (instancetype)initWithString:(NSString *)s attributes:(NSDictionary *)a { if ((self = [self init])) [_s setAttributedString:mk(s ?: @"", a)]; return self; }
- (instancetype)initWithAttributedString:(NSAttributedString *)a { if ((self = [self init])) [_s setAttributedString:a]; return self; }
- (NSString *)string { return _s.string; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)i effectiveRange:(NSRangePointer)r { return [_s attributesAtIndex:i effectiveRange:r]; }
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s { [_s replaceCharactersInRange:r withString:s]; [self edited:NSTextStorageEditedCharacters range:r changeInLength:(NSInteger)s.length - (NSInteger)r.length]; }
- (void)setAttributes:(NSDictionary *)a range:(NSRange)r { [_s setAttributes:a range:r]; [self edited:NSTextStorageEditedAttributes range:r changeInLength:0]; }
- (NSArray *)layoutManagers { return _lm; }
- (void)addLayoutManager:(NSLayoutManager *)l { [_lm addObject:l]; l.textStorage = self; }
- (void)removeLayoutManager:(NSLayoutManager *)l { [_lm removeObject:l]; }
- (void)beginEditing { _ed++; }
- (void)endEditing { if (_ed > 0 && --_ed == 0) [self processEditing]; }
- (void)edited:(NSTextStorageEditActions)m range:(NSRange)r changeInLength:(NSInteger)d { _editedMask |= m; _editedRange = NSMakeRange(r.location, r.length + d); _changeInLength = d; if (!_ed) [self processEditing]; }
@synthesize editedMask = _editedMask, editedRange = _editedRange, changeInLength = _changeInLength;
- (void)processEditing {
    if (!_editedMask) return; NSTextStorageEditActions m = _editedMask; NSRange r = _editedRange; NSInteger d = _changeInLength; _ed++;
    if ([self.delegate respondsToSelector:@selector(textStorage:willProcessEditing:range:changeInLength:)]) [self.delegate textStorage:self willProcessEditing:m range:r changeInLength:d];
    if ([self.delegate respondsToSelector:@selector(textStorage:didProcessEditing:range:changeInLength:)]) [self.delegate textStorage:self didProcessEditing:m range:r changeInLength:d];
    _ed--; _editedMask = 0; [[NSNotificationCenter defaultCenter] postNotificationName:@"UKTextStorageChanged" object:self];
}
@end
@implementation NSTextContainer
- (instancetype)initWithSize:(CGSize)z { if ((self = [super init])) { self.size = z; self.lineFragmentPadding = 5; self.widthTracksTextView = NO; } return self; }
- (instancetype)init { return [self initWithSize:CGSizeMake(1e7, 1e7)]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {} + (BOOL)supportsSecureCoding { return YES; }
@end
@implementation NSLayoutManager { NSMutableArray *_tc; UKLayout *_l; NSAttributedString *_for; CGFloat _w; __weak NSTextStorage *_ts; }
- (instancetype)init { if ((self = [super init])) _tc = [NSMutableArray array]; return self; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; } - (void)encodeWithCoder:(NSCoder *)c {} + (BOOL)supportsSecureCoding { return YES; }
- (NSArray *)textContainers { return _tc; } - (void)addTextContainer:(NSTextContainer *)c { [_tc addObject:c]; ((void (*)(id, SEL, id))objc_msgSend)(c, @selector(setLayoutManager:), self); }
- (NSTextStorage *)textStorage { return _ts; } - (void)setTextStorage:(NSTextStorage *)s { _ts = s; _l = nil; }
- (UKLayout *)lay { NSTextContainer *c = _tc.firstObject; CGFloat w = c.size.width - 2 * c.lineFragmentPadding; if (!_l || w != _w || ![_for isEqualToAttributedString:_ts]) { _w = w; _for = [_ts copy]; _l = [UKLayout layout:_for width:w maxLines:c.maximumNumberOfLines mode:c.lineBreakMode]; } return _l; }
- (NSUInteger)numberOfGlyphs { return _ts.length; }
- (CGRect)usedRectForTextContainer:(NSTextContainer *)c { UKLayout *l = [self lay]; return CGRectMake(0, 0, l->used.width + 2 * c.lineFragmentPadding, l->used.height); }
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)c { return NSMakeRange(0, _ts.length); }
- (void)ensureLayoutForTextContainer:(NSTextContainer *)c { [self lay]; }
- (void)ensureLayoutForCharacterRange:(NSRange)r { [self lay]; } - (void)ensureLayoutForGlyphRange:(NSRange)r { [self lay]; }
- (void)invalidateLayoutForCharacterRange:(NSRange)r actualCharacterRange:(NSRangePointer)a { _l = nil; } - (void)invalidateDisplayForCharacterRange:(NSRange)r {} - (void)invalidateDisplayForGlyphRange:(NSRange)r {}
- (NSRange)glyphRangeForCharacterRange:(NSRange)r actualCharacterRange:(NSRangePointer)a { if (a) *a = r; return r; }
- (NSRange)characterRangeForGlyphRange:(NSRange)r actualGlyphRange:(NSRangePointer)a { if (a) *a = r; return r; }
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)i { return i; } - (NSUInteger)characterIndexForGlyphAtIndex:(NSUInteger)i { return i; }
- (CGRect)boundingRectForGlyphRange:(NSRange)r inTextContainer:(NSTextContainer *)c { CGRect u = CGRectNull; for (NSValue *v in [[self lay] rectsFor:r]) u = CGRectUnion(u, v.CGRectValue); return CGRectIsNull(u) ? CGRectZero : CGRectOffset(u, c.lineFragmentPadding, 0); }
- (NSUInteger)glyphIndexForPoint:(CGPoint)p inTextContainer:(NSTextContainer *)c { p.x -= c.lineFragmentPadding; return MIN([[self lay] indexAt:p], _ts.length ? _ts.length - 1 : 0); }
- (NSUInteger)glyphIndexForPoint:(CGPoint)p inTextContainer:(NSTextContainer *)c fractionOfDistanceThroughGlyph:(CGFloat *)f { if (f) *f = 0; return [self glyphIndexForPoint:p inTextContainer:c]; }
- (NSUInteger)characterIndexForPoint:(CGPoint)p inTextContainer:(NSTextContainer *)c fractionOfDistanceBetweenInsertionPoints:(CGFloat *)f { if (f) *f = 0; return [self glyphIndexForPoint:p inTextContainer:c]; }
- (CGRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)i effectiveRange:(NSRangePointer)r { UKLayout *l = [self lay]; if (!l->count) return CGRectZero; UKLine k = l->lines[[l lineOf:i]]; if (r) *r = k.range; return CGRectMake(0, k.y, [_tc.firstObject size].width, k.height); }
- (CGRect)lineFragmentUsedRectForGlyphAtIndex:(NSUInteger)i effectiveRange:(NSRangePointer)r { UKLayout *l = [self lay]; if (!l->count) return CGRectZero; UKLine k = l->lines[[l lineOf:i]]; if (r) *r = k.range; return CGRectMake(k.x, k.y, k.width, k.height); }
- (void)enumerateLineFragmentsForGlyphRange:(NSRange)r usingBlock:(void (^)(CGRect, CGRect, NSTextContainer *, NSRange, BOOL *))b { UKLayout *l = [self lay]; BOOL stop = NO; NSTextContainer *c = _tc.firstObject; for (int i = 0; i < l->count && !stop; i++) { UKLine k = l->lines[i]; if (NSMaxRange(k.range) < r.location || k.range.location >= NSMaxRange(r)) continue; b(CGRectMake(0, k.y, c.size.width, k.height), CGRectMake(k.x, k.y, k.width, k.height), c, k.range, &stop); } }
- (void)drawGlyphsForGlyphRange:(NSRange)r atPoint:(CGPoint)p { NSTextContainer *c = _tc.firstObject; [[self lay] drawAt:CGPointMake(p.x + c.lineFragmentPadding, p.y) range:r background:NO]; }
- (void)drawBackgroundForGlyphRange:(NSRange)r atPoint:(CGPoint)p {}
@end

#pragma mark - UILabel

@interface UILabel () { NSString *_text; NSAttributedString *_attr; UIFont *_font; UIColor *_color; NSTextAlignment _al; NSLineBreakMode _lb; NSInteger _nl; UKLayout *_lay; CGFloat _layW; BOOL _hl, _off; UIColor *_hc; CGFloat _pmw; BOOL _dimmed; }
@end
@implementation UILabel
@synthesize shadowColor = _shadowColor, shadowOffset = _shadowOffset, minimumScaleFactor = _minScale, adjustsFontSizeToFitWidth = _fit;
- (void)ukSetup { _al = NSTextAlignmentNatural; _lb = NSLineBreakByTruncatingTail; _nl = 1; _shadowOffset = CGSizeMake(0, -1); self.contentMode = UIViewContentModeRedraw; }
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) { [self ukSetup]; self.userInteractionEnabled = NO; self.backgroundColor = nil; } return self; }
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        [self ukSetup]; _text = [c decodeObjectForKey:@"UIText"]; _font = [c decodeObjectForKey:@"UIFont"]; _color = [c decodeObjectForKey:@"UITextColor"]; _hc = [c decodeObjectForKey:@"UIHighlightedColor"];
        if ([c containsValueForKey:@"UITextAlignment"]) _al = [c decodeIntegerForKey:@"UITextAlignment"]; if ([c containsValueForKey:@"UILineBreakMode"]) _lb = [c decodeIntegerForKey:@"UILineBreakMode"];
        if ([c containsValueForKey:@"UINumberOfLines"]) _nl = [c decodeIntegerForKey:@"UINumberOfLines"]; _fit = [c decodeBoolForKey:@"UIAdjustsFontSizeToFit"]; _minScale = [c decodeDoubleForKey:@"UIMinimumScaleFactor"];
        NSAttributedString *a = [c containsValueForKey:@"UIAttributedText"] ? [c decodeObjectForKey:@"UIAttributedText"] : nil; if (a) { _attr = a; _text = a.string; }
        if ([c containsValueForKey:@"UIEnabled"]) _off = ![c decodeBoolForKey:@"UIEnabled"];
    }
    return self;
}
- (BOOL)ukDrawsSelf { return YES; }
- (void)ukChanged { _lay = nil; [self setNeedsDisplay]; [self invalidateIntrinsicContentSize]; }
- (NSString *)text { return _text; }
- (void)setText:(NSString *)t { if ((t == _text || [t isEqualToString:_text]) && !_attr) return; _text = [t copy]; _attr = nil; [self ukChanged]; }
- (NSAttributedString *)attributedText { return _attr ?: _text ? uk_attr(_text, self.font, self.textColor, _al, _lb) : nil; }
- (void)setAttributedText:(NSAttributedString *)a { _attr = [a copy]; _text = a.string; [self ukChanged]; }
- (UIFont *)font { if (!_font) _font = uk_font(17, 0); return _font; }
- (void)setFont:(UIFont *)f { if (f == _font) return; _font = f; if (_attr && f) { NSMutableAttributedString *m = [_attr mutableCopy]; [m addAttribute:NSFontAttributeName value:f range:NSMakeRange(0, m.length)]; _attr = m; } [self ukChanged]; }
- (UIColor *)textColor { return _color ?: [UIColor labelColor]; }
- (void)setTextColor:(UIColor *)c { _color = c; if (_attr && c) { NSMutableAttributedString *m = [_attr mutableCopy]; [m addAttribute:NSForegroundColorAttributeName value:c range:NSMakeRange(0, m.length)]; _attr = m; } _lay = nil; [self setNeedsDisplay]; }
- (UIColor *)highlightedTextColor { return _hc; } - (void)setHighlightedTextColor:(UIColor *)c { _hc = c; if (_hl) { _lay = nil; [self setNeedsDisplay]; } }
- (BOOL)isHighlighted { return _hl; } - (void)setHighlighted:(BOOL)h { if (h == _hl) return; _hl = h; if (_hc) { _lay = nil; [self setNeedsDisplay]; } }
- (BOOL)isEnabled { return !_off; } - (void)setEnabled:(BOOL)e { _off = !e; _lay = nil; [self setNeedsDisplay]; }
- (NSTextAlignment)textAlignment { return _al; } - (void)setTextAlignment:(NSTextAlignment)a { if (a == _al) return; _al = a; if (_attr.length) { NSMutableAttributedString *m = [_attr mutableCopy]; NSMutableParagraphStyle *p = [[m attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] mutableCopy] ?: [NSMutableParagraphStyle new]; p.alignment = a; [m addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, m.length)]; _attr = m; } _lay = nil; [self setNeedsDisplay]; }
- (NSLineBreakMode)lineBreakMode { return _lb; } - (void)setLineBreakMode:(NSLineBreakMode)m { if (m == _lb) return; _lb = m; [self ukChanged]; }
- (NSInteger)numberOfLines { return _nl; } - (void)setNumberOfLines:(NSInteger)n { if (n == _nl) return; _nl = n; [self ukChanged]; }
- (CGFloat)preferredMaxLayoutWidth { return _pmw; } - (void)setPreferredMaxLayoutWidth:(CGFloat)w { if (w == _pmw) return; _pmw = w; [self invalidateIntrinsicContentSize]; }
- (void)setShadowColor:(UIColor *)c { _shadowColor = c; [self setNeedsDisplay]; }
- (NSAttributedString *)ukStyled {
    UIColor *c = _hl && _hc ? _hc : _off ? [UIColor tertiaryLabelColor] : self.textColor;
    if (!_attr) return uk_attr(_text ?: @"", self.font, c, _al, _nl == 1 ? _lb : _lb >= NSLineBreakByClipping ? NSLineBreakByWordWrapping : _lb);
    NSMutableAttributedString *m = [_attr mutableCopy]; NSRange all = NSMakeRange(0, m.length); __block NSMutableArray *add = nil;
    [_attr enumerateAttributesInRange:all options:0 usingBlock:^(NSDictionary *a, NSRange r, BOOL *stop) {
        if (!a[NSFontAttributeName]) [m addAttribute:NSFontAttributeName value:self.font range:r];
        if ((!a[NSForegroundColorAttributeName] && !a[NSLinkAttributeName]) || (self->_hl && self->_hc)) [m addAttribute:NSForegroundColorAttributeName value:c range:r];
        if (!a[NSParagraphStyleAttributeName]) { NSMutableParagraphStyle *p = [NSMutableParagraphStyle new]; p.alignment = self->_al; p.lineBreakMode = self->_nl == 1 || self->_lb < NSLineBreakByClipping ? self->_lb : 0; [m addAttribute:NSParagraphStyleAttributeName value:p range:r]; }
    }];
    (void)add; return m;
}
- (UKLayout *)ukLayout:(CGFloat)w {
    if (_lay && fabs(w - _layW) < .01) return _lay;
    NSAttributedString *s = [self ukStyled]; UKLayout *l = [UKLayout layout:s width:w maxLines:_nl mode:_lb];
    if (_fit && _nl == 1 && w > 0 && l->truncated) {
        CGFloat full = [UKLayout layout:s width:0 maxLines:1 mode:_lb]->used.width, k = fmax(w / full, _minScale > 0 ? _minScale : .5); NSMutableAttributedString *m = [s mutableCopy];
        for (int i = 0; i < 6; i++) { [s enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, s.length) options:0 usingBlock:^(UIFont *f, NSRange r, BOOL *st) { [m addAttribute:NSFontAttributeName value:[f fontWithSize:f.pointSize * k] range:r]; }]; l = [UKLayout layout:m width:w maxLines:1 mode:_lb]; if (!l->truncated) break; k *= .985; }
    }
    _lay = l; _layW = w; return l;
}
- (CGRect)textRectForBounds:(CGRect)b limitedToNumberOfLines:(NSInteger)n {
    UKLayout *l; if (n == _nl) l = [self ukLayout:b.size.width]; else l = [UKLayout layout:[self ukStyled] width:b.size.width maxLines:n mode:_lb];
    CGFloat h = fmin(uk_ceil(l->used.height), b.size.height); return CGRectMake(b.origin.x, b.origin.y + (b.size.height - h) / 2, fmin(uk_ceil(l->used.width), b.size.width), h);
}
- (void)drawTextInRect:(CGRect)r {
    if (!_text.length) return; UKLayout *l = [self ukLayout:r.size.width]; CGFloat h = l->used.height; int n = l->count;
    if (h > r.size.height + 1 && n > 1) { while (n > 1 && l->lines[n - 1].y + l->lines[n - 1].height > r.size.height + 1) n--; if (n < l->count) { l = [UKLayout layout:[self ukStyled] width:r.size.width maxLines:n mode:_lb < NSLineBreakByClipping ? NSLineBreakByTruncatingTail : _lb]; h = l->used.height; } }
    CGPoint o = CGPointMake(r.origin.x, uk_px(r.origin.y + (r.size.height - h) / 2));
    if (_shadowColor) { NSMutableAttributedString *m = [[self ukStyled] mutableCopy]; [m addAttribute:NSForegroundColorAttributeName value:_shadowColor range:NSMakeRange(0, m.length)]; [[UKLayout layout:m width:r.size.width maxLines:_nl mode:_lb] drawAt:CGPointMake(o.x + _shadowOffset.width, o.y + _shadowOffset.height)]; }
    [l drawAt:o];
}
- (void)drawRect:(CGRect)r { [self drawTextInRect:self.bounds]; }
- (CGSize)sizeThatFits:(CGSize)z { if (!_text.length) return CGSizeZero; CGRect r = [self textRectForBounds:CGRectMake(0, 0, z.width > 0 && _nl != 1 ? z.width : 1e6, 1e6) limitedToNumberOfLines:_nl]; return r.size; }
- (CGSize)intrinsicContentSize {
    if (!_text.length) return CGSizeZero; CGFloat w = _pmw > 0 ? _pmw : self.ukWrapWidth;
    CGRect r = [self textRectForBounds:CGRectMake(0, 0, _nl != 1 && w > 0 ? w : 1e6, 1e6) limitedToNumberOfLines:_nl]; return r.size;
}
- (void)layoutSubviews { [super layoutSubviews]; }
- (void)ukTraitsChanged:(UITraitCollection *)o { _lay = nil; [super ukTraitsChanged:o]; }
- (CGFloat)ukBaseline:(BOOL)last { UIFont *f = _attr.length ? [_attr attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: self.font : self.font; return last ? -f.descender : f.ascender; }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitStaticText; }
- (NSString *)accessibilityLabel { return [super accessibilityLabel] ?: _text; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; frame = %@; text = '%@'>", NSStringFromClass([self class]), self, NSStringFromCGRect(self.frame), _text]; }
@end
