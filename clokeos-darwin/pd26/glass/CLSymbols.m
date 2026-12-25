// CLSymbols.m - ClokeOS: Symbole aus cl_symbols.h zeichnen (siehe CLSymbols.h). Ohne ARC.
#import "CLSymbols.h"
#import "CLGlass.h"
#include <math.h>
#include "cl_symbols.h"

static const int symbolCount = (int)(sizeof(cl_symbols) / sizeof(cl_symbols[0]));

// die Tabelle ist nach Namen sortiert
static const char *partsOf(const char *name)
{
    int lo = 0, hi = symbolCount - 1;

    while (name != NULL && lo <= hi) {
        int mid = (lo + hi) / 2, c = strcmp(name, cl_symbols[mid].name);
        if (c == 0)
            return cl_symbols[mid].parts;
        if (c < 0)
            hi = mid - 1;
        else
            lo = mid + 1;
    }
    return NULL;
}

BOOL CLHasSymbol(NSString *name)
{
    return partsOf([name UTF8String]) != NULL;
}

// eine Zahl; Zahlen dürfen in Pfaden aneinanderstoßen: "1.5.5" ist 1.5 und .5, "3-2" ist 3 und -2
static double number(const char **p, const char *end, BOOL flag)
{
    const char *s = *p;
    double sign = 1, v = 0, place = .1;

    while (s < end && (*s == ' ' || *s == ',' || *s == '\n'))
        s++;
    if (flag) {      // Schalter eines Bogens: genau ein Zeichen
        v = s < end && *s == '1';
        *p = s < end ? s + 1 : s;
        return v;
    }
    if (s < end && (*s == '-' || *s == '+'))
        sign = *s++ == '-' ? -1 : 1;
    while (s < end && *s >= '0' && *s <= '9')
        v = v * 10 + (*s++ - '0');
    if (s < end && *s == '.')
        for (s++; s < end && *s >= '0' && *s <= '9'; s++, place /= 10)
            v += (*s - '0') * place;
    if (s < end && (*s == 'e' || *s == 'E')) {
        int es = 1, e = 0;
        s++;
        if (s < end && (*s == '-' || *s == '+'))
            es = *s++ == '-' ? -1 : 1;
        while (s < end && *s >= '0' && *s <= '9')
            e = e * 10 + (*s++ - '0');
        v *= pow(10, es * e);
    }
    *p = s;
    return sign * v;
}

static BOOL more(const char *s, const char *end)
{
    while (s < end && (*s == ' ' || *s == ',' || *s == '\n'))
        s++;
    return s < end && ((*s >= '0' && *s <= '9') || *s == '-' || *s == '+' || *s == '.');
}

// Bogen eines SVG-Pfads als Bézierstücke von höchstens 90 Grad
static void arc(NSBezierPath *path, NSPoint a, double rx, double ry, double turn, BOOL large, BOOL sweep, NSPoint b)
{
    double phi = turn * M_PI / 180, co = cos(phi), si = sin(phi);
    double dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2, x1 = co * dx + si * dy, y1 = -si * dx + co * dy;

    rx = fabs(rx), ry = fabs(ry);
    if (rx < 1e-6 || ry < 1e-6 || (dx == 0 && dy == 0)) {
        [path lineToPoint:b];
        return;
    }
    double l = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry);
    if (l > 1)
        rx *= sqrt(l), ry *= sqrt(l);
    double n = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1, d = rx * rx * y1 * y1 + ry * ry * x1 * x1;
    double f = (large == sweep ? -1 : 1) * sqrt(n > 0 && d > 0 ? n / d : 0), cx1 = f * rx * y1 / ry, cy1 = -f * ry * x1 / rx;
    double cx = co * cx1 - si * cy1 + (a.x + b.x) / 2, cy = si * cx1 + co * cy1 + (a.y + b.y) / 2;
    double t0 = atan2((y1 - cy1) / ry, (x1 - cx1) / rx), t1 = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx), dt = t1 - t0;

    if (sweep && dt < 0)
        dt += 2 * M_PI;
    if (!sweep && dt > 0)
        dt -= 2 * M_PI;
    int steps = (int)ceil(fabs(dt) / (M_PI / 2) - 1e-6);
    if (steps < 1)
        steps = 1;
    double step = dt / steps, k = 4.0 / 3 * tan(step / 4);
    for (int i = 0; i < steps; i++) {
        double t = t0 + i * step, u = t + step;
        double px = rx * (cos(t) - k * sin(t)), py = ry * (sin(t) + k * cos(t)), qx = rx * (cos(u) + k * sin(u)), qy = ry * (sin(u) - k * cos(u));
        double ex = rx * cos(u), ey = ry * sin(u);
        [path curveToPoint:NSMakePoint(co * ex - si * ey + cx, si * ex + co * ey + cy)
             controlPoint1:NSMakePoint(co * px - si * py + cx, si * px + co * py + cy)
             controlPoint2:NSMakePoint(co * qx - si * qy + cx, si * qx + co * qy + cy)];
    }
}

static NSBezierPath *parse(const char *s, const char *end)
{
    NSBezierPath *path = [NSBezierPath bezierPath];
    NSPoint at = NSZeroPoint, start = NSZeroPoint, ctrl = NSZeroPoint;
    char cmd = 'M', last = 0;

#define N() number(&s, end, NO)
    while (s < end) {
        if (*s == ' ' || *s == ',' || *s == '\n') {
            s++;
            continue;
        }
        if ((*s >= 'A' && *s <= 'Z') || (*s >= 'a' && *s <= 'z'))
            cmd = *s++;
        else if (!more(s, end))
            break;
        BOOL rel = cmd >= 'a';
        double ox = rel ? at.x : 0, oy = rel ? at.y : 0;

        switch (rel ? cmd - 32 : cmd) {
        case 'M':
            at.x = ox + N(), at.y = oy + N();
            [path moveToPoint:at];
            start = at;
            cmd = rel ? 'l' : 'L';    // weitere Punkte sind Linien
            last = 'M';
            continue;
        case 'L':
            at.x = ox + N(), at.y = oy + N();
            [path lineToPoint:at];
            break;
        case 'H':
            at.x = ox + N();
            [path lineToPoint:at];
            break;
        case 'V':
            at.y = oy + N();
            [path lineToPoint:at];
            break;
        case 'C':
        case 'S': {
            NSPoint a = { 2 * at.x - ctrl.x, 2 * at.y - ctrl.y }, b;
            if ((rel ? cmd - 32 : cmd) == 'C')
                a.x = ox + N(), a.y = oy + N();
            else if (last != 'C' && last != 'S')
                a = at;
            b.x = ox + N(), b.y = oy + N();
            at.x = ox + N(), at.y = oy + N();
            [path curveToPoint:at controlPoint1:a controlPoint2:b];
            ctrl = b;
            break;
        }
        case 'Q':
        case 'T': {
            NSPoint q = { 2 * at.x - ctrl.x, 2 * at.y - ctrl.y }, from = at;
            if ((rel ? cmd - 32 : cmd) == 'Q')
                q.x = ox + N(), q.y = oy + N();
            else if (last != 'Q' && last != 'T')
                q = at;
            at.x = ox + N(), at.y = oy + N();
            [path curveToPoint:at controlPoint1:NSMakePoint(from.x + (q.x - from.x) * 2 / 3, from.y + (q.y - from.y) * 2 / 3)
                 controlPoint2:NSMakePoint(at.x + (q.x - at.x) * 2 / 3, at.y + (q.y - at.y) * 2 / 3)];
            ctrl = q;
            break;
        }
        case 'A': {
            double rx = N(), ry = N(), turn = N();
            BOOL large = number(&s, end, YES) != 0, sweep = number(&s, end, YES) != 0;
            NSPoint to = { 0, 0 };
            to.x = ox + N(), to.y = oy + N();
            arc(path, at, rx, ry, turn, large, sweep, to);
            at = to;
            break;
        }
        case 'Z':
            [path closePath];
            at = start;
            break;
        default:
            return path;
        }
        last = rel ? cmd - 32 : cmd;
    }
#undef N
    return path;
}

// Teile eines Zeichens: abwechselnd Art (o, f, s) und Pfad im 24er-Raster, y nach unten
static NSArray *shapes(NSString *name)
{
    static NSMutableDictionary *known;
    NSArray *found = [known objectForKey:name];

    if (found != nil)
        return found;
    const char *p = partsOf([name UTF8String]);
    NSMutableArray *list = [NSMutableArray array];
    while (p != NULL && *p) {
        const char *end = strchr(p, '|');
        if (end == NULL)
            end = p + strlen(p);
        [list addObject:[NSNumber numberWithInt:*p]];
        [list addObject:parse(p + 1, end)];
        p = *end ? end + 1 : NULL;
    }
    if (known == nil)
        known = [[NSMutableDictionary alloc] init];
    [known setObject:list forKey:name];
    return list;
}

// die Pfade selbst zeichnen
static void strokeSymbol(NSString *name, NSRect r, NSColor *color, CLSymbolStyle style, CGFloat weight, BOOL flipped)
{
    CGFloat side = NSWidth(r) < NSHeight(r) ? NSWidth(r) : NSHeight(r), k = side / 24;
    NSAffineTransform *t = [NSAffineTransform transform];

    [t translateXBy:NSMidX(r) - side / 2 yBy:flipped ? NSMidY(r) - side / 2 : NSMidY(r) + side / 2];
    [t scaleXBy:k yBy:flipped ? k : -k];

    NSArray *list = shapes(name);
    for (NSUInteger i = 0; i + 1 < [list count]; i += 2) {
        int kind = [[list objectAtIndex:i] intValue];
        NSBezierPath *path = [t transformBezierPath:[list objectAtIndex:i + 1]];

        if (kind == 's' || (kind == 'f' && style == CLSymbolFill)) {
            [color setFill];
            [path fill];
            if (kind == 's')
                continue;
        } else if (kind == 'f' && style == CLSymbolDuo) {
            [[color colorWithAlphaComponent:[color alphaComponent] * .24] setFill];
            [path fill];
        }
        [path setLineWidth:weight * k];
        [path setLineCapStyle:NSRoundLineCapStyle];
        [path setLineJoinStyle:NSRoundLineJoinStyle];
        [color setStroke];
        [path stroke];
    }
}

#define KEPT 400   // so viele fertige Zeichen bleiben im Speicher

// Striche in Flächen umzurechnen ist teuer, dieselben Zeichen stehen aber bei jedem Neuzeichnen an derselben Stelle. Kleine Zeichen werden
// darum einmal je Größe und Farbe gerechnet und danach nur noch kopiert, immer auf ganze Gerätepixel gesetzt (das macht sie auch schärfer)
void CLDrawSymbol(NSString *name, NSRect r, NSColor *color, CLSymbolStyle style, CGFloat weight)
{
    static NSMutableDictionary *kept;
    NSGraphicsContext *context = [NSGraphicsContext currentContext];
    CGAffineTransform m = CGContextGetCTM([context graphicsPort]);
    CGFloat side = NSWidth(r) < NSHeight(r) ? NSWidth(r) : NSHeight(r), scale = sqrt(fabs(m.a * m.d - m.b * m.c));
    NSColor *rgb;
    int px;

    if (name == nil || color == nil || side <= 0)
        return;
    if (weight <= 0)
        weight = 1.9;
    px = (int)ceil(side * scale) + 2;
    rgb = [color colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    if (rgb == nil || px > 100 || px < 4 || fabs(m.b) > .001 || fabs(m.c) > .001) {
        strokeSymbol(name, r, color, style, weight, [context isFlipped]);
        return;
    }

    NSString *key = [NSString stringWithFormat:@"%@|%d|%d|%d|%d|%02x%02x%02x%02x", name, px, (int)(side * scale * 16), (int)style, (int)(weight * 100),
                     (int)([rgb redComponent] * 255 + .5), (int)([rgb greenComponent] * 255 + .5), (int)([rgb blueComponent] * 255 + .5),
                     (int)([rgb alphaComponent] * 255 + .5)];
    NSImage *image = [kept objectForKey:key];
    if (image == nil) {
        NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4
                                                                           hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                        bytesPerRow:px * 4 bitsPerPixel:32] autorelease];

        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
        strokeSymbol(name, NSMakeRect((px - side * scale) / 2, (px - side * scale) / 2, side * scale, side * scale), color, style, weight, NO);
        [NSGraphicsContext restoreGraphicsState];
        image = [[[NSImage alloc] initWithSize:NSMakeSize(px, px)] autorelease];
        [image addRepresentation:rep];
        if (kept == nil || [kept count] >= KEPT) {
            [kept release];
            kept = [[NSMutableDictionary alloc] init];
        }
        [kept setObject:image forKey:key];
    }
    CGFloat w = px / scale;
    NSRect to = NSMakeRect(floor((NSMidX(r) - w / 2) * scale + .5) / scale, floor((NSMidY(r) - w / 2) * scale + .5) / scale, w, w);
    [image drawInRect:to fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
}

NSImage *CLSymbolImage(NSString *name, CGFloat size, NSColor *color, CLSymbolStyle style)
{
    NSImage *image = [[[NSImage alloc] initWithSize:NSMakeSize(size, size)] autorelease];

    [image lockFocus];
    CLDrawSymbol(name, NSMakeRect(0, 0, size, size), color, style, 0);
    [image unlockFocus];
    return image;
}

NSColor *CLTileColor(NSString *name)
{
    static const struct { const char *name; int rgb; } table[] = {
        { "red", 0xff4b55 }, { "orange", 0xff8a1f }, { "yellow", 0xffc21a }, { "green", 0x34c266 }, { "mint", 0x1fc7a6 }, { "teal", 0x1fb4cc },
        { "blue", 0x2f8bff }, { "indigo", 0x5b62f0 }, { "purple", 0x8b5cff }, { "pink", 0xff5c9c }, { "brown", 0xa9815c }, { "gray", 0x8e8c9a },
        { "graphite", 0x4b4957 },
    };

    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++)
        if ([name isEqualToString:[NSString stringWithUTF8String:table[i].name]])
            return [NSColor colorWithCalibratedRed:(table[i].rgb >> 16 & 255) / 255.0 green:(table[i].rgb >> 8 & 255) / 255.0
                                              blue:(table[i].rgb & 255) / 255.0 alpha:1];
    return CLAccent();
}

void CLDrawTile(NSRect r, NSColor *color, NSString *symbol, unsigned state)
{
    CGFloat side = NSWidth(r) < NSHeight(r) ? NSWidth(r) : NSHeight(r);

    CLDrawGlass(r, side * .27, CLGlassProminent, color, state | CLFlat, nil);
    if (symbol != nil)
        CLDrawSymbol(symbol, NSInsetRect(r, side * .17, side * .17), [NSColor whiteColor], CLSymbolLine, 2.05);
}

// die Tastatur in Menü- und Anmeldeleiste: zwei Buchstaben in einem Rahmen
void CLDrawKeyboardMark(NSString *mark, NSRect r, NSColor *color)
{
    NSDictionary *a = @{ NSFontAttributeName: [NSFont fontWithName:@"Inter-SemiBold" size:9.5] ?: [NSFont boldSystemFontOfSize:9.5], NSForegroundColorAttributeName: color };
    NSSize s = [mark sizeWithAttributes:a];
    NSBezierPath *box = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .75, .75) xRadius:3.5 yRadius:3.5];

    [color set];
    [box setLineWidth:1.3];
    [box stroke];
    [mark drawAtPoint:NSMakePoint(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2) withAttributes:a];
}
