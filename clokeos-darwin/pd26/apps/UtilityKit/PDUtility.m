// PDUtility.m - what the utility apps share: palette, unified toolbar, sidebars, status lines, glyphs and sheets
// Copyright (c) 2026 The PureDarwin Project, SPDX-License-Identifier: MPL-2.0 OR BSD-2-Clause

#import "PDUtility.h"
#import "CLIcons.h"
#import "CLSymbols.h"

// Kennzeichen im Kopf der Programmdatei: mit Apples SDK gebaut und wie ein Mac-Programm auf Versions/C verwiesen, aber für PDs AppKit
// (ClokeIsNativeApp in clokemacapp.h, check() in macsys/clokeos-macapp)
__attribute__((used, section("__TEXT,__clokeos"))) static const char native[] = "ClokeOS";

// AppKit's centring of the lights in a band the app draws
@interface NSWindow (PDTitlebarBand)
- (void)_pdSetTitlebarBandHeight:(CGFloat)height;
@end

BOOL PDDark(void)
{
    return [[NSAppearance currentDrawingAppearance] _isDark];
}

NSColor *PDFixed(unsigned rgb)
{
    return [NSColor colorWithCalibratedRed:(rgb >> 16) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
}

NSColor *PDColor(unsigned light, unsigned dark)
{
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        return PDFixed([a _isDark] ? dark : light);
    }];
}

NSColor *PDAlpha(NSColor *color, CGFloat alpha)
{
    return [color colorWithAlphaComponent:alpha];
}

// a weight the system lacks falls back to Inter Regular, the system font can be missing too
NSFont *PDFont(NSString *name, CGFloat size)
{
    NSFont *f = [NSFont fontWithName:name size:size];

    if (f == nil)
        f = [NSFont fontWithName:@"Inter-Regular" size:size];
    return f != nil ? f : [NSFont systemFontOfSize:size];
}

// the demo's monospace stack, whichever face the system has
NSFont *PDMono(CGFloat size)
{
    for (NSString *name in @[ @"SourceCodePro-Regular", @"JetBrainsMono-Regular", @"DejaVuSansMono", @"Menlo-Regular" ]) {
        NSFont *f = [NSFont fontWithName:name size:size];

        if (f != nil)
            return f;
    }
    return [NSFont userFixedPitchFontOfSize:size] ?: PDFont(@"Inter-Regular", size);
}

NSString *PDFitted(NSString *text, NSDictionary *attrs, CGFloat width)
{
    NSUInteger lo = 1, hi;
    NSString *best = @"…";

    if ([text sizeWithAttributes:attrs].width <= width)
        return text;
    if ([text length] < 2)
        return best;
    // the longest prefix that fits with its ellipsis, found by halving rather than a character at a time
    hi = [text length] - 1;
    while (lo <= hi && hi > 0) {
        NSUInteger mid = (lo + hi) / 2;
        NSString *cut = [[text substringToIndex:mid] stringByAppendingString:@"…"];

        if ([cut sizeWithAttributes:attrs].width <= width) {
            best = cut;
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return best;
}

// decimal units like the demo, 1.42 MB and 61.5 GB
NSString *PDBytes(double n)
{
    NSArray *units = @[ @"B", @"KB", @"MB", @"GB", @"TB" ];
    NSUInteger i = 0;

    while (n >= 1000 && i < [units count] - 1) {
        n /= 1000;
        i++;
    }
    if (i == 0)
        return [NSString stringWithFormat:@"%.0f B", n];
    return CLDecimal([NSString stringWithFormat:n < 10 ? @"%.2f %@" : n < 100 ? @"%.1f %@" : @"%.0f %@", n, units[i]]);
}

NSDictionary *PDText(NSFont *font, NSColor *color)
{
    return @{ NSFontAttributeName: font, NSForegroundColorAttributeName: color };
}

NSImage *PDResourceImage(NSString *name)
{
    static NSMutableDictionary *cache;
    // ClokeOS: erst der gemeinsame Symbolsatz, die Bilder im Bündel nur für Namen, die er nicht hat
    NSString *shared = [name hasSuffix:@"-small"] ? [name substringToIndex:[name length] - 6] : name;
    NSImage *image = CLNamedIcon(shared) ?: CLSystemAppIcon(shared);

    if (image != nil)
        return image;
    if (cache == nil)
        cache = [[NSMutableDictionary alloc] init];
    image = [cache objectForKey:name];
    if (image == nil) {
        NSString *png = [[NSBundle mainBundle] pathForResource:name ofType:@"png"];

        image = png != nil ? [[[NSImage alloc] initWithContentsOfFile:png] autorelease] : nil;
        if (image == nil)
            return nil;
        [cache setObject:image forKey:name];
    }
    return image;
}

void PDFillRounded(NSRect r, CGFloat radius, NSColor *color)
{
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
}

// glyphs on a 16 point grid, stroked like the demo's toolbar icons, the view is flipped
void PDDrawGlyph(NSString *name, NSRect r, NSColor *color)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat s = NSWidth(r) / 16, x0 = NSMinX(r), y0 = NSMinY(r);
    NSPoint (^P)(CGFloat, CGFloat) = ^NSPoint(CGFloat x, CGFloat y) { return NSMakePoint(x0 + x * s, y0 + y * s); };
    NSRect (^R)(CGFloat, CGFloat, CGFloat, CGFloat) = ^NSRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        return NSMakeRect(x0 + x * s, y0 + y * s, w * s, h * s);
    };
    BOOL fill = NO;

    if ([name isEqualToString:@"back"] || [name isEqualToString:@"forward"]) {
        CGFloat d = [name isEqualToString:@"back"] ? 1 : -1;
        [p moveToPoint:P(8 + 2 * d, 3)];
        [p lineToPoint:P(8 - 3 * d, 8)];
        [p lineToPoint:P(8 + 2 * d, 13)];
    } else if ([name isEqualToString:@"stop"] || [name isEqualToString:@"info"]) {
        [p appendBezierPathWithOvalInRect:R(2, 2, 12, 12)];
        if ([name isEqualToString:@"stop"]) {
            [p moveToPoint:P(5.8, 5.8)];
            [p lineToPoint:P(10.2, 10.2)];
            [p moveToPoint:P(10.2, 5.8)];
            [p lineToPoint:P(5.8, 10.2)];
        } else {
            [p moveToPoint:P(8, 7.2)];
            [p lineToPoint:P(8, 11.2)];
            [p moveToPoint:P(8, 4.9)];
            [p lineToPoint:P(8, 5.1)];
        }
    } else if ([name isEqualToString:@"pause"]) {
        [p moveToPoint:P(5.5, 3.5)];
        [p lineToPoint:P(5.5, 12.5)];
        [p moveToPoint:P(10.5, 3.5)];
        [p lineToPoint:P(10.5, 12.5)];
    } else if ([name isEqualToString:@"play"]) {
        [p moveToPoint:P(5, 3.5)];
        [p lineToPoint:P(12, 8)];
        [p lineToPoint:P(5, 12.5)];
        [p closePath];
    } else if ([name isEqualToString:@"clear"]) {
        [p moveToPoint:P(3, 4.5)];
        [p lineToPoint:P(13, 4.5)];
        [p moveToPoint:P(6.5, 4.5)];
        [p lineToPoint:P(6.5, 3)];
        [p lineToPoint:P(9.5, 3)];
        [p lineToPoint:P(9.5, 4.5)];
        [p moveToPoint:P(4.5, 4.5)];
        [p lineToPoint:P(5.2, 13)];
        [p lineToPoint:P(10.8, 13)];
        [p lineToPoint:P(11.5, 4.5)];
    } else if ([name isEqualToString:@"zoomin"] || [name isEqualToString:@"zoomout"] || [name isEqualToString:@"search"]) {
        [p appendBezierPathWithOvalInRect:R(2.5, 2.5, 9, 9)];
        [p moveToPoint:P(10.4, 10.4)];
        [p lineToPoint:P(14, 14)];
        if (![name isEqualToString:@"search"]) {
            [p moveToPoint:P(5, 7)];
            [p lineToPoint:P(9, 7)];
        }
        if ([name isEqualToString:@"zoomin"]) {
            [p moveToPoint:P(7, 5)];
            [p lineToPoint:P(7, 9)];
        }
    } else if ([name isEqualToString:@"fit"]) {
        for (int i = 0; i < 4; i++) {
            CGFloat cx = i & 1 ? 13.5 : 2.5, cy = i & 2 ? 13.5 : 2.5, dx = i & 1 ? -3.5 : 3.5, dy = i & 2 ? -3.5 : 3.5;
            [p moveToPoint:P(cx, cy + dy)];
            [p lineToPoint:P(cx, cy)];
            [p lineToPoint:P(cx + dx, cy)];
        }
    } else if ([name isEqualToString:@"rotl"] || [name isEqualToString:@"rotr"]) {
        BOOL left = [name isEqualToString:@"rotl"];
        [p appendBezierPathWithArcWithCenter:P(8, 8) radius:5 * s startAngle:left ? 200 : -20 endAngle:left ? -60 : 240 clockwise:!left];
        [p moveToPoint:P(left ? 3 : 13, 2.5)];
        [p lineToPoint:P(left ? 3 : 13, 5.5)];
        [p lineToPoint:P(left ? 6 : 10, 5.5)];
    } else if ([name isEqualToString:@"check"]) {
        [p moveToPoint:P(8, 13.5)];
        [p curveToPoint:P(2.5, 6.5) controlPoint1:P(8, 13.5) controlPoint2:P(2.5, 10.3)];
        [p curveToPoint:P(8, 4.6) controlPoint1:P(2.5, 3.5) controlPoint2:P(6.5, 2.5)];
        [p curveToPoint:P(13.5, 6.5) controlPoint1:P(9.5, 2.5) controlPoint2:P(13.5, 3.5)];
        [p curveToPoint:P(8, 13.5) controlPoint1:P(13.5, 10.3) controlPoint2:P(8, 13.5)];
        [p moveToPoint:P(8, 6.5)];
        [p lineToPoint:P(8, 10.5)];
        [p moveToPoint:P(6, 8.5)];
        [p lineToPoint:P(10, 8.5)];
    } else if ([name isEqualToString:@"partition"]) {
        [p appendBezierPathWithOvalInRect:R(2, 2, 12, 12)];
        [p moveToPoint:P(8, 2)];
        [p lineToPoint:P(8, 8)];
        [p lineToPoint:P(13, 11)];
    } else if ([name isEqualToString:@"erase"]) {
        [p moveToPoint:P(6.5, 13.5)];
        [p lineToPoint:P(13.5, 13.5)];
        [p moveToPoint:P(3, 10)];
        [p lineToPoint:P(9, 3.5)];
        [p lineToPoint:P(13, 7.5)];
        [p lineToPoint:P(7.5, 13.5)];
        [p lineToPoint:P(5.5, 13.5)];
        [p closePath];
    } else if ([name isEqualToString:@"eject"]) {
        [p moveToPoint:P(8, 3)];
        [p lineToPoint:P(13, 8.5)];
        [p lineToPoint:P(3, 8.5)];
        [p closePath];
        [p moveToPoint:P(3, 12.5)];
        [p lineToPoint:P(13, 12.5)];
    } else if ([name isEqualToString:@"mount"]) {
        [p moveToPoint:P(8, 13)];
        [p lineToPoint:P(8, 4)];
        [p moveToPoint:P(4.5, 7.5)];
        [p lineToPoint:P(8, 4)];
        [p lineToPoint:P(11.5, 7.5)];
        [p moveToPoint:P(3, 13.5)];
        [p lineToPoint:P(13, 13.5)];
    } else if ([name isEqualToString:@"plus"]) {
        [p moveToPoint:P(8, 3)];
        [p lineToPoint:P(8, 13)];
        [p moveToPoint:P(3, 8)];
        [p lineToPoint:P(13, 8)];
    } else if ([name isEqualToString:@"screen"]) {
        [p appendBezierPathWithRoundedRect:R(1.5, 3, 13, 9.5) xRadius:s yRadius:s];
    } else if ([name isEqualToString:@"window"]) {
        [p appendBezierPathWithRoundedRect:R(1.5, 3, 13, 9.5) xRadius:s yRadius:s];
        [p appendBezierPathWithRoundedRect:R(4.5, 5.5, 7, 4.5) xRadius:s * .6 yRadius:s * .6];
    } else if ([name isEqualToString:@"selection"]) {
        CGFloat dash[2] = { 2 * s, 1.6 * s };
        [p appendBezierPathWithRoundedRect:R(2.5, 4, 11, 8) xRadius:s * .6 yRadius:s * .6];
        [p setLineDash:dash count:2 phase:0];
    }
    if ([p isEmpty]) {          // ClokeOS: alles andere aus unserem Satz
        CLDrawSymbol(name, r, color, CLSymbolLine, 0);
        return;
    }
    [color set];
    [p setLineWidth:MAX(1, 1.5 * s)];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [p setLineJoinStyle:NSRoundLineJoinStyle];
    if (fill)
        [p fill];
    [p stroke];
}

NSColor *PDContent(void) { return PDColor(0xffffff, 0x1e1d22); }
NSColor *PDSide(void) { return PDColor(0xeeecf2, 0x29272e); }
NSColor *PDInk(void) { return PDColor(0x1b1920, 0xecebef); }
NSColor *PDFaint(void) { return PDColor(0x7d7985, 0x98949f); }
NSColor *PDLine(void) { return PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .09 : .085); }
unsigned PDGlass(void) { return PDDark() ? CLDark : 0; }

static void line(NSRect r)
{
    [PDLine() setFill];
    NSRectFillUsingOperation(r, NSCompositeSourceOver);
}

void PDDrawToolbar(NSView *view, NSRect bar)
{
    PDDrawToolbarWithSidebar(view, bar, 0);
}

// die Leiste ist Teil des Inhalts, nur ein Haar trennt sie; Farbe hat allein das Glas der Knöpfe
void PDDrawToolbarWithSidebar(NSView *view, NSRect bar, CGFloat side)
{
    if (side > 0) {
        [PDSide() setFill];
        NSRectFill(NSMakeRect(NSMinX(bar), NSMinY(bar), side, NSHeight(bar) + 1));
        [PDContent() setFill];
        NSRectFill(NSMakeRect(NSMinX(bar) + side, NSMinY(bar), 1, NSHeight(bar) + 1));
        line(NSMakeRect(NSMinX(bar) + side, NSMinY(bar), 1, NSHeight(bar) + 1));
        side += 1;
    }
    [PDContent() setFill];
    NSRectFill(NSMakeRect(NSMinX(bar) + side, NSMinY(bar), NSWidth(bar) - side, NSHeight(bar) + 1));
    line(NSMakeRect(NSMinX(bar) + side, NSMaxY(bar), NSWidth(bar) - side, 1));
}

void PDDrawSidebar(NSRect side)
{
    [PDSide() setFill];
    NSRectFill(side);
    [PDContent() setFill];
    NSRectFill(NSMakeRect(NSMaxX(side), NSMinY(side), 1, NSHeight(side)));
    line(NSMakeRect(NSMaxX(side), NSMinY(side), 1, NSHeight(side)));
}

void PDDrawSelection(NSRect r, BOOL strong)
{
    PDFillRounded(r, 8, strong ? CLAccent() : PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .11 : .075));
}

void PDDrawCard(NSRect r)
{
    PDFillRounded(r, PD_CARD, PDColor(0xf6f5f9, 0x29282e));
    [PDLine() setStroke];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5) xRadius:PD_CARD - .5 yRadius:PD_CARD - .5] stroke];
}

NSRect PDSearchRect(NSRect b)
{
    return NSMakeRect(NSMaxX(b) - PD_EDGE - 190, floor((PD_TOOLBAR_H - PD_CONTROL_H) / 2), 190, PD_CONTROL_H);
}

void PDDrawSearch(NSRect r, NSString *placeholder, BOOL empty, BOOL focused)
{
    NSDictionary *a = PDText(PDFont(@"Inter-Regular", 13), PDFaint());

    CLDrawGlass(r, -1, CLGlassRegular, nil, PDGlass() | (focused ? CLFocused : 0), nil);
    PDDrawGlyph(@"search", NSMakeRect(NSMinX(r) + 12, NSMidY(r) - 7, 14, 14), PDColor(0x5d5966, 0xb4b0bb));
    if (empty)
        [placeholder drawAtPoint:NSMakePoint(NSMinX(r) + 33, floor(NSMidY(r) - [placeholder sizeWithAttributes:a].height / 2)) withAttributes:a];
}

void PDDrawStatus(NSRect r, NSString *left, NSString *right)
{
    NSDictionary *attrs = PDText(PDFont(@"Inter-Regular", 11), PDFaint());
    NSSize ls = [left sizeWithAttributes:attrs], rs = [right sizeWithAttributes:attrs];

    [PDContent() setFill];
    NSRectFill(r);
    line(NSMakeRect(NSMinX(r), NSMinY(r), NSWidth(r), 1));
    if (left != nil)
        [PDFitted(left, attrs, NSWidth(r) - rs.width - 44) drawAtPoint:NSMakePoint(NSMinX(r) + 16, NSMinY(r) + floor((NSHeight(r) - ls.height) / 2)) withAttributes:attrs];
    if (right != nil)
        [right drawAtPoint:NSMakePoint(NSMaxX(r) - 16 - rs.width, NSMinY(r) + floor((NSHeight(r) - rs.height) / 2)) withAttributes:attrs];
}

// Titel, darunter klein, worum es geht
void PDDrawTitle(NSString *title, NSString *subtitle, NSPoint at, CGFloat maxWidth, BOOL onDark)
{
    NSDictionary *bold = PDText(PDFont(@"Inter-SemiBold", 14), onDark ? PDFixed(0xf2f1f5) : PDInk());
    NSDictionary *thin = PDText(PDFont(@"Inter-Regular", 11), onDark ? PDFixed(0xa09ca8) : PDFaint());
    NSSize ts = [title sizeWithAttributes:bold];

    title = PDFitted(title, bold, maxWidth);
    if ([subtitle length] == 0) {
        [title drawAtPoint:NSMakePoint(at.x, floor(at.y - ts.height / 2)) withAttributes:bold];
        return;
    }
    [title drawAtPoint:NSMakePoint(at.x, floor(at.y - 1 - ts.height + 2)) withAttributes:bold];
    [PDFitted(subtitle, thin, maxWidth) drawAtPoint:NSMakePoint(at.x, floor(at.y + 2)) withAttributes:thin];
}

void PDDrawSectionHeading(NSString *text, NSPoint at)
{
    [text drawAtPoint:at withAttributes:PDText(PDFont(@"Inter-SemiBold", 11), PDFaint())];
}

@implementation PDToolButton

+ (instancetype)buttonWithGlyph:(NSString *)glyph label:(NSString *)label target:(id)target action:(SEL)action
{
    PDToolButton *b = [[[PDToolButton alloc] init] autorelease];

    b->glyph = [glyph copy];
    b->label = [label copy];
    b->target = target;
    b->action = action;
    b->enabled = YES;
    return b;
}

- (void)dealloc
{
    [glyph release];
    [label release];
    [super dealloc];
}

- (CGFloat)width
{
    CGFloat w = glyph != nil ? 16 : 0;

    if (label != nil)
        w += (glyph != nil ? 6 : 0) + ceil([label sizeWithAttributes:PDText(PDFont(@"Inter-Medium", 12.5), [NSColor blackColor])].width);
    return w + (label != nil ? 20 : 18);
}

- (void)drawAt:(NSPoint)origin height:(CGFloat)h onDark:(BOOL)onDark
{
    BOOL dark = onDark || PDDark();
    // im Dunkeln eine hellere Fassung der Akzentfarbe, sonst steht Lila auf Dunkellila
    NSColor *lit = dark ? [[CLAccent() colorUsingColorSpaceName:NSCalibratedRGBColorSpace] blendedColorWithFraction:.5 ofColor:[NSColor whiteColor]] ?: CLAccent() : CLAccent();
    NSColor *ink = !enabled ? (dark ? PDFixed(0x6b6873) : PDFixed(0xb9b6bf)) : on ? lit : dark ? PDFixed(0xe9e8ec) : PDFixed(0x2b2831);
    CGFloat x = origin.x + (label != nil ? 10 : 9);

    frame = NSMakeRect(origin.x, origin.y, [self width], h);
    if (hidden)
        return;
    if (on)
        PDFillRounded(NSInsetRect(frame, 1, 3), (h - 6) / 2, PDAlpha(CLAccent(), dark ? .36 : .16));
    if (glyph != nil) {
        PDDrawGlyph(glyph, NSMakeRect(x, NSMidY(frame) - 8, 16, 16), ink);
        x += 22;
    }
    if (label != nil) {
        NSDictionary *attrs = PDText(PDFont(@"Inter-Medium", 12.5), ink);
        NSSize sz = [label sizeWithAttributes:attrs];
        [label drawAtPoint:NSMakePoint(x, floor(NSMidY(frame) - sz.height / 2)) withAttributes:attrs];
    }
}

@end

CGFloat PDLayoutButtons(NSArray *buttons, CGFloat right, CGFloat barH, BOOL onDark)
{
    CGFloat x = right - 4, w = 0, y = floor((barH - PD_CONTROL_H) / 2);

    for (PDToolButton *b in buttons)
        w += b->hidden ? 0 : [b width];
    if (w == 0)
        return right;
    // eine Kapsel für alle, die Knöpfe liegen ohne eigenes Glas darin
    CLDrawGlass(NSMakeRect(right - w - 8, y, w + 8, PD_CONTROL_H), -1, CLGlassRegular, nil, onDark ? CLDark : PDGlass(), nil);
    for (PDToolButton *b in [buttons reverseObjectEnumerator]) {
        if (b->hidden)
            continue;
        x -= [b width];
        [b drawAt:NSMakePoint(x, y) height:PD_CONTROL_H onDark:onDark];
    }
    return x - 4;
}

PDToolButton *PDButtonAt(NSArray *buttons, NSPoint p)
{
    for (PDToolButton *b in buttons) {
        if (!b->hidden && NSPointInRect(p, b->frame))
            return b;
    }
    return nil;
}

BOOL PDClickButtons(NSArray *buttons, NSPoint p)
{
    PDToolButton *b = PDButtonAt(buttons, p);

    if (b == nil)
        return NO;
    if (b->enabled && b->action != NULL)
        [NSApp sendAction:b->action to:b->target from:b];
    return YES;
}

@implementation PDSegments

- (void)dealloc
{
    [labels release];
    [super dealloc];
}

- (void)drawCenteredIn:(NSRect)r
{
    CGFloat w = 6;
    NSMutableArray *widths = [NSMutableArray array];

    for (NSString *l in labels) {
        CGFloat lw = ceil([l sizeWithAttributes:PDText(PDFont(@"Inter-SemiBold", 12.5), PDInk())].width) + 26;
        [widths addObject:@(lw)];
        w += lw;
    }
    frame = NSMakeRect(floor(NSMidX(r) - w / 2), floor(NSMidY(r) - PD_CONTROL_H / 2), w, PD_CONTROL_H);
    CLDrawGlass(frame, -1, CLGlassRegular, nil, PDGlass(), nil);
    CGFloat x = NSMinX(frame) + 3;
    for (NSUInteger i = 0; i < [labels count]; i++) {
        CGFloat lw = [widths[i] doubleValue];
        BOOL sel = (NSInteger)i == selected;
        NSRect seg = NSMakeRect(x, NSMinY(frame) + 3, lw, PD_CONTROL_H - 6);
        NSDictionary *attrs = PDText(PDFont(sel ? @"Inter-SemiBold" : @"Inter-Medium", 12.5), PDInk());
        NSSize sz = [labels[i] sizeWithAttributes:attrs];

        if (sel)
            PDFillRounded(seg, NSHeight(seg) / 2, PDAlpha(PDColor(0x000000, 0xffffff), PDDark() ? .17 : .095));
        [labels[i] drawAtPoint:NSMakePoint(floor(NSMidX(seg) - sz.width / 2), floor(NSMidY(seg) - sz.height / 2)) withAttributes:attrs];
        x += lw;
    }
}

- (NSInteger)segmentAt:(NSPoint)p
{
    if (!NSPointInRect(p, frame))
        return -1;
    return MIN((NSInteger)[labels count] - 1, (NSInteger)((p.x - NSMinX(frame)) / (NSWidth(frame) / [labels count])));
}

@end

@implementation PDSheet

+ (PDSheet *)showInView:(NSView *)host icon:(NSString *)icon title:(NSString *)title message:(NSString *)message
                  field:(NSString *)field mono:(NSString *)mono buttons:(NSArray *)buttons styles:(NSArray *)styles
                   done:(void (^)(NSInteger index, NSString *field))done
{
    PDSheet *s = [[[PDSheet alloc] initWithFrame:[host bounds]] autorelease];

    s->_icon = [icon copy];
    s->_title = [title copy];
    s->_message = [message copy];
    s->_mono = [mono copy];
    s->_buttons = [buttons copy];
    s->_styles = [styles copy];
    s->_done = [done copy];
    s->_rects = [[NSMutableArray alloc] init];
    [s setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    if (field != nil) {
        s->_field = [[NSTextField alloc] initWithFrame:NSZeroRect];
        [s->_field setStringValue:field];
        [s->_field setFont:PDFont(@"Inter-Regular", 12.5)];
        [s->_field setTarget:s];
        [s->_field setAction:@selector(fieldDone:)];
        [s addSubview:s->_field];
    }
    [host addSubview:s];
    [s placeField];
    if (s->_field != nil) {
        [[host window] makeFirstResponder:s->_field];
        [[s->_field currentEditor] selectAll:nil];
    } else {
        // ClokeOS: Esc und Eingabetaste gelten dem Blatt, nicht dem Text darunter
        s->_before = [[[host window] firstResponder] retain];
        [[host window] makeFirstResponder:s];
    }
    return s;
}

- (void)dealloc
{
    [_icon release];
    [_title release];
    [_message release];
    [_mono release];
    [_buttons release];
    [_styles release];
    [_field release];
    [_rects release];
    [_done release];
    [_before release];
    [super dealloc];
}

- (BOOL)isFlipped
{
    return YES;
}

- (NSRect)panelRect
{
    NSRect b = [self bounds];
    CGFloat w = MIN(440, NSWidth(b) - 24), h = 136 + (_field != nil ? 34 : 0) + (_mono != nil ? 132 : 0);
    NSDictionary *msg = PDText(PDFont(@"Inter-Regular", 12), [NSColor blackColor]);
    NSRect text = [_message boundingRectWithSize:NSMakeSize(w - 102, 1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:msg];

    h += MAX(0, NSHeight(text) - 16);
    return NSMakeRect(floor(NSMidX(b) - w / 2), PD_TOOLBAR_H + 6, w, h);
}

- (void)placeField
{
    NSRect p = [self panelRect];

    if (_field != nil)
        [_field setFrame:NSMakeRect(NSMinX(p) + 82, NSMaxY(p) - 58 - 34 - (_mono != nil ? 132 : 0), NSWidth(p) - 102, 24)];
}

- (void)resizeWithOldSuperviewSize:(NSSize)old
{
    [super resizeWithOldSuperviewSize:old];
    [self placeField];
}

- (void)drawRect:(NSRect)dirty
{
    NSRect p = [self panelRect];
    NSDictionary *head = PDText(PDFont(@"Inter-SemiBold", 13), PDInk());
    NSDictionary *msg = PDText(PDFont(@"Inter-Regular", 12), PDColor(0x5f5b67, 0xb0acb8));
    NSImage *icon = PDResourceImage(_icon);
    CGFloat x, y = NSMinY(p) + 20;

    // das Fenster tritt zurück, das Blatt schwebt darüber
    [PDAlpha([NSColor blackColor], PDDark() ? .30 : .14) setFill];
    NSRectFillUsingOperation([self bounds], NSCompositeSourceOver);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [[[NSShadow alloc] init] autorelease];
    [shadow setShadowBlurRadius:26];
    [shadow setShadowOffset:NSMakeSize(0, -9)];
    [shadow setShadowColor:PDAlpha([NSColor blackColor], .32)];
    [shadow set];
    PDFillRounded(p, 20, PDColor(0xfaf9fc, 0x302e35));
    [NSGraphicsContext restoreGraphicsState];
    [PDAlpha(PDColor(0xffffff, 0xffffff), PDDark() ? .13 : .9) setStroke];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(p, .5, .5) xRadius:19.5 yRadius:19.5] stroke];

    CLDrawIcon(icon, NSMakeRect(NSMinX(p) + 16, y - 4, 56, 56), 1);
    [_title drawAtPoint:NSMakePoint(NSMinX(p) + 82, y) withAttributes:head];
    [_message drawInRect:NSMakeRect(NSMinX(p) + 82, y + 22, NSWidth(p) - 102, 200) withAttributes:msg];

    if (_mono != nil) {
        NSRect box = NSMakeRect(NSMinX(p) + 82, NSMaxY(p) - 58 - 124, NSWidth(p) - 102, 116);
        PDFillRounded(box, 10, PDFixed(0x1f1e24));
        [_mono drawInRect:NSInsetRect(box, 9, 7) withAttributes:PDText(PDMono(11), PDFixed(0xd8d8d8))];
    }

    [_rects removeAllObjects];
    x = NSMaxX(p) - 20;
    for (NSInteger i = [_buttons count] - 1; i >= 0; i--) {
        NSString *style = i < (NSInteger)[_styles count] ? _styles[i] : @"";
        CGFloat bw = MAX(76, CLButtonWidth(_buttons[i], 30));
        NSRect r = NSMakeRect(x - bw, NSMaxY(p) - 48, bw, 30);
        BOOL danger = [style isEqualToString:@"danger"];

        if (danger) {
            NSDictionary *attrs = PDText(PDFont(@"Inter-SemiBold", 13), [NSColor whiteColor]);
            NSSize sz = [_buttons[i] sizeWithAttributes:attrs];

            CLDrawGlass(r, -1, CLGlassProminent, PDFixed(0xd23f38), PDGlass(), nil);
            [_buttons[i] drawAtPoint:NSMakePoint(floor(NSMidX(r) - sz.width / 2), floor(NSMidY(r) - sz.height / 2)) withAttributes:attrs];
        } else
            CLDrawButton(r, _buttons[i], [style length] > 0 ? CLGlassProminent : CLGlassRegular, PDGlass(), nil);
        [_rects insertObject:[NSValue valueWithRect:r] atIndex:0];
        x = NSMinX(r) - 8;
    }
}

- (void)finish:(NSInteger)i
{
    void (^done)(NSInteger, NSString *) = [[_done retain] autorelease];
    NSString *value = _field != nil ? [[[_field stringValue] copy] autorelease] : nil;

    [[self retain] autorelease];
    [self dismiss];
    if (done != nil)
        done(i, value);
}

// ClokeOS: Esc ist „Abbrechen“, wo immer es steht; bei „Nicht sichern, Abbrechen, Sichern“ wäre der erste Knopf der falsche
- (NSInteger)cancelIndex
{
    NSUInteger i = [_buttons indexOfObject:NSLocalizedString(@"Cancel", @"")];

    return i == NSNotFound ? 0 : (NSInteger)i;
}

- (void)cancelOperation:(id)sender
{
    [self finish:[self cancelIndex]];
}

- (void)fieldDone:(id)sender
{
    // return in the field presses the last button, the default one
    [self finish:[_buttons count] - 1];
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];

    for (NSUInteger i = 0; i < [_rects count]; i++) {
        if (NSPointInRect(p, [_rects[i] rectValue])) {
            [self finish:i];
            return;
        }
    }
}

- (void)keyDown:(NSEvent *)event
{
    NSString *c = [event charactersIgnoringModifiers];

    if ([c isEqualToString:@"\e"])
        [self finish:[self cancelIndex]];
    else if ([c isEqualToString:@"\r"])
        [self finish:[_buttons count] - 1];
    else
        [super keyDown:event];
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)dismiss
{
    NSWindow *w = [self window];

    [self removeFromSuperview];
    if ([_before isKindOfClass:[NSView class]] && [(NSView *)_before window] == w)
        [w makeFirstResponder:_before];
    else
        [w makeFirstResponder:[w contentView]];
}

@end

NSMenuItem *PDAddItem(NSMenu *menu, NSString *title, SEL action, NSString *key, NSUInteger mods)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];

    if (mods != 0)
        [item setKeyEquivalentModifierMask:mods];
    [menu addItem:item];
    [item release];
    return item;
}

NSMenu *PDAddMenu(NSMenu *main, NSString *title)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];

    [PDAddItem(main, title, NULL, @"", 0) setSubmenu:menu];
    [menu release];
    return menu;
}

// the app menu with About and Quit, and the Window menu, the caller adds its own menus between
NSMenu *PDStandardMenus(NSString *appName, NSMenu **windowMenu)
{
    NSMenu *main = [[[NSMenu alloc] initWithTitle:@"MainMenu"] autorelease];
    NSMenu *app = PDAddMenu(main, appName);

    [PDAddItem(app, [NSString stringWithFormat:NSLocalizedString(@"About %@", @""), appName], NULL, @"", 0) setEnabled:NO];
    [app addItem:[NSMenuItem separatorItem]];
    PDAddItem(app, [NSString stringWithFormat:NSLocalizedString(@"Hide %@", @""), appName], @selector(hide:), @"h", 0);
    PDAddItem(app, [NSString stringWithFormat:NSLocalizedString(@"Quit %@", @""), appName], @selector(terminate:), @"q", 0);
    if (windowMenu != NULL) {
        NSMenu *window = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"Window", @"")] autorelease];

        PDAddItem(window, NSLocalizedString(@"Minimize", @""), @selector(performMiniaturize:), @"m", 0);
        PDAddItem(window, NSLocalizedString(@"Zoom", @""), @selector(performZoom:), @"", 0);
        *windowMenu = window;
    }
    return main;
}

NSWindow *PDMakeWindow(NSSize size, NSSize minSize, CGFloat offset, id delegate)
{
    NSRect screen = [[NSScreen mainScreen] visibleFrame];
    NSRect frame = NSMakeRect(0, 0, MIN(size.width, NSWidth(screen) - 32), MIN(size.height, NSHeight(screen) - 80));
    NSWindow *window;

    frame.origin.x = floor(NSMidX(screen) - NSWidth(frame) / 2 + offset);
    frame.origin.y = floor(NSMidY(screen) - NSHeight(frame) / 2 + 40 - offset);
    window = [[NSWindow alloc] initWithContentRect:frame
                                         styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask |
                                                   NSResizableWindowMask | NSFullSizeContentViewWindowMask
                                           backing:NSBackingStoreBuffered
                                             defer:NO];
    [window setTitlebarAppearsTransparent:YES];
    [window setTitleVisibility:NSWindowTitleHidden];
    [window setToolbarStyle:NSWindowToolbarStyleUnified];
    // the lights centre in the toolbar band these apps draw themselves
    if ([window respondsToSelector:@selector(_pdSetTitlebarBandHeight:)])
        [window _pdSetTitlebarBandHeight:PD_TOOLBAR_H];
    [window setMinSize:minSize];
    [window setDelegate:delegate];
    [window setReleasedWhenClosed:NO];
    return [window autorelease];
}
