// CLIcons.m - ClokeOS: farbige Symbole an einer Stelle, siehe CLIcons.h (ohne ARC, die Programme binden das Objekt ein)
#import "CLIcons.h"
#import "CLGlass.h"
#import "cl_doctypes.h"
#import <objc/runtime.h>
#include <math.h>

@interface NSAppearance (CLIcons)
- (BOOL)_isDark;
@end

#define SIDE 256   // Bildpunkte eines fertigen Symbols

static NSMutableDictionary *cache;

static NSString *folder(void)
{
    static NSString *path;

    if (path == nil) {
        const char *test = getenv("CLOKE_ICONS");   // Probe auf dem Mac
        path = [(test != NULL ? [NSString stringWithUTF8String:test] : @"/System/Library/ClokeOS/Icons") copy];
    }
    return path;
}

static NSString *chosenStyle(void)
{
    // ClokeIconStyle gilt für alle Programme (globale Voreinstellungen)
    const char *test = getenv("CLOKE_ICON_STYLE");
    id v = test != NULL ? [NSString stringWithUTF8String:test] : CLGlobalPref(@"ClokeIconStyle");

    return [v isKindOfClass:[NSString class]] ? v : @"default";
}

static NSString *known;

static void flush(void)
{
    [cache release];
    cache = nil;
    [known release];
    known = nil;
}

CLIconStyle CLIconStyleNow(void)
{
    static CLIconStyle style;

    if (known == nil) {
        NSString *s = chosenStyle();

        CLLookRegister(flush);
        known = [s copy];
        style = [s isEqualToString:@"dark"] ? CLIconDark : [s isEqualToString:@"clear"] ? CLIconClear : [s isEqualToString:@"tinted"] ? CLIconTinted : CLIconStandard;
    }
    if ([known isEqualToString:@"auto"]) {
        NSAppearance *a = [NSApp effectiveAppearance];
        return [a respondsToSelector:@selector(_isDark)] && [a _isDark] ? CLIconDark : CLIconStandard;
    }
    return style;
}

#pragma mark Bildpunkte

static NSBitmapImageRep *bits(int n)
{
    return [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:n * 4 bitsPerPixel:32] autorelease];
}

static NSImage *imageOf(NSBitmapImageRep *rep)
{
    NSImage *img = [[[NSImage alloc] initWithSize:NSMakeSize([rep pixelsWide], [rep pixelsHigh])] autorelease];

    [img addRepresentation:rep];
    return img;
}

// Deckung außerhalb des gerundeten Rechtecks to wegnehmen (Bilder kümmern sich nicht um addClip); gleich in allen vier Ecken
static void rounded(NSBitmapImageRep *rep, int n, NSRect to)
{
    unsigned char *px = [rep bitmapData];
    const float rad = NSWidth(to) * .2275, hx = NSWidth(to) / 2, hy = NSHeight(to) / 2;

    if (px == NULL)
        return;
    for (int y = 0; y < n; y++)
        for (int x = 0; x < n; x++) {
            float dx = fabsf(x + .5f - (float)NSMidX(to)) - (hx - rad), dy = fabsf(y + .5f - (float)NSMidY(to)) - (hy - rad);
            float d = hypotf(fmaxf(dx, 0), fmaxf(dy, 0)) + fminf(fmaxf(dx, dy), 0) - rad;   // Abstand zum Rand, innen negativ
            float a = fminf(fmaxf(.5f - d, 0), 1);
            unsigned char *p = px + ((size_t)y * n + x) * 4;

            for (int i = 0; a < 1 && i < 4; i++)   // Farben sind mit der Deckung malgenommen
                p[i] = p[i] * a + .5f;
        }
}

// Bild eingepasst in r eines leeren Quadrats der Seite n; clip rundet es wie die Grundform
static NSBitmapImageRep *drawn(NSImage *img, int n, NSRect r, NSImage *under, BOOL clip)
{
    NSBitmapImageRep *rep = bits(n);
    NSSize s = [img size];

    if (rep == nil)
        return nil;
    memset([rep bitmapData], 0, (size_t)n * n * 4);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
    if (under != nil)
        [under drawInRect:NSMakeRect(0, 0, n, n) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    if (s.width > 0 && s.height > 0) {
        CGFloat k = MIN(NSWidth(r) / s.width, NSHeight(r) / s.height);
        NSRect to = NSMakeRect(NSMidX(r) - s.width * k / 2, NSMidY(r) - s.height * k / 2, s.width * k, s.height * k);

        [img drawInRect:to fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
        if (clip) {
            [[NSGraphicsContext currentContext] flushGraphics];
            rounded(rep, n, to);
        }
    }
    [[NSGraphicsContext currentContext] flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
}

typedef enum { FreeShape, BaseShape, RoundShape, SquareShape } Shape;

// Hat ein fremdes Symbol schon die Grundform (mit oder ohne Rand), füllt es das ganze Quadrat, oder steht es frei?
static Shape shapeOf(NSImage *img)
{
    enum { N = 64 };
    NSBitmapImageRep *rep = drawn(img, N, NSMakeRect(0, 0, N, N), nil, NO);
    const unsigned char *px = [rep bitmapData];
    static const float mid[4][2] = { { .5, .5 }, { .3, .5 }, { .7, .5 }, { .5, .5 } };
    int corner = 0, edge = 0, inner = 0, tips = 0;

#define A(x, y) px[((int)((y) * (N - 1) + .5f) * N + (int)((x) * (N - 1) + .5f)) * 4 + 3]
    if (px == NULL)
        return FreeShape;
    for (int i = 0; i < 4; i++) {
        float cx = i & 1 ? 1 : 0, cy = i & 2 ? 1 : 0;

        corner += A(fabsf(cx - .01f), fabsf(cy - .01f)) > 220;   // ganz außen in der Ecke
        tips += A(fabsf(cx - .125f), fabsf(cy - .125f)) > 90;    // Ecke des Quadrats, das die Grundform umgibt
    }
    for (int i = 0; i < 3; i++) {
        float t = mid[i][0];

        edge += (A(t, .02f) > 200) + (A(t, .98f) > 200) + (A(.02f, t) > 200) + (A(.98f, t) > 200);
        inner += (A(t, .125f) > 200) + (A(t, .87f) > 200) + (A(.125f, t) > 200) + (A(.87f, t) > 200);
    }
#undef A
    if (corner == 4 && edge == 12)
        return SquareShape;
    if (inner >= 11 && edge >= 11)
        return RoundShape;
    return inner >= 11 && tips == 0 ? BaseShape : FreeShape;
}

// Grauwerte in Tönen der Akzentfarbe: dunkel bleibt dunkel, hell wird fast weiß
static NSBitmapImageRep *tinted(NSBitmapImageRep *rep, NSColor *tint)
{
    NSColor *c = [tint colorUsingColorSpaceName:NSDeviceRGBColorSpace] ?: tint;
    unsigned char *px = [rep bitmapData], map[256][3];
    CGFloat rgb[3] = { [c redComponent], [c greenComponent], [c blueComponent] };
    size_t n = (size_t)[rep pixelsWide] * [rep pixelsHigh];

    for (int i = 0; i < 256; i++) {
        CGFloat l = i / 255., up = MAX(0, (l - .42) / .58), k = MIN(1, l / .55);

        for (int j = 0; j < 3; j++) {
            CGFloat v = (rgb[j] * .82 + .10) * k;
            v += (1 - v) * up * up * .92;
            map[i][j] = (unsigned char)(MIN(1, v) * 255 + .5);
        }
    }
    for (size_t i = 0; i < n; i++, px += 4) {
        int a = px[3], l;

        if (a == 0)
            continue;
        l = (px[0] * 77 + px[1] * 150 + px[2] * 29) >> 8;
        l = MIN(255, l * 255 / a);
        for (int j = 0; j < 3; j++)
            px[j] = map[l][j] * a / 255;
    }
    return rep;
}

// helles, durchscheinendes Symbol aus einem farbigen: helle Stellen decken, dunkle lassen den Hintergrund durch
static NSBitmapImageRep *cleared(NSBitmapImageRep *rep)
{
    unsigned char *px = [rep bitmapData];
    size_t n = (size_t)[rep pixelsWide] * [rep pixelsHigh];

    for (size_t i = 0; i < n; i++, px += 4) {
        int a = px[3], l, o;

        if (a == 0)
            continue;
        l = MIN(255, ((px[0] * 77 + px[1] * 150 + px[2] * 29) >> 8) * 255 / a);
        o = a * (64 + l * 178 / 255) / 255;
        px[0] = px[1] = px[2] = px[3] = o;
    }
    return rep;
}

#pragma mark Der Satz von ClokeOS

NSString *CLSystemAppName(NSString *identifier)
{
    static NSDictionary *names;

    if (identifier == nil)
        return nil;
    if (names == nil) {
        names = [@{ @"org.puredarwin.Activity": @"activity", @"org.puredarwin.Calculator": @"calculator", @"org.puredarwin.Disks": @"disks",
                    @"org.puredarwin.ImageViewer": @"imageviewer", @"org.puredarwin.Installer": @"package", @"com.clokeos.Installer": @"installer",
                    @"org.puredarwin.Logs": @"logs", @"org.puredarwin.Maps": @"maps", @"org.puredarwin.Screenshot": @"screenshot",
                    @"org.puredarwin.Settings": @"settings", @"org.puredarwin.SystemInformation": @"sysinfo", @"org.puredarwin.Terminal": @"terminal",
                    @"org.puredarwin.TextEditor": @"texteditor", @"org.puredarwin.Web": @"web", @"org.puredarwin.Finder": @"files",
                    @"com.clokeos.fundus": @"files", @"com.clokeos.launchpad": @"launchpad", @"com.clokeos.appstore": @"appstore",
                    @"org.clokeos.raven": @"raven", @"com.clokeos.hallo": @"hallo", @"org.clokeos.Music": @"music", @"org.clokeos.Player": @"player",
                    @"org.clokeos.Preview": @"preview", @"org.puredarwin.SecurityAgent": @"security", @"org.puredarwin.loginwindow": @"security",
                    @"org.puredarwin.DiskImageMounter": @"disks", @"org.puredarwin.Dock": @"launchpad", @"org.puredarwin.MenuBar": @"settings" } retain];
    }
    return names[identifier];
}

static NSImage *remembered(NSString *key)
{
    id hit = cache[key];

    return hit;
}

static NSImage *remember(NSString *key, NSImage *img)
{
    if (cache == nil) {
        cache = [[NSMutableDictionary alloc] init];
        CLLookRegister(flush);
    }
    if (img != nil)
        cache[key] = img;
    return img;
}

static NSImage *load(NSString *file)
{
    NSString *path = [[folder() stringByAppendingPathComponent:file] stringByAppendingPathExtension:@"png"];

    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? [[[NSImage alloc] initWithContentsOfFile:path] autorelease] : nil;
}

NSImage *CLNamedIcon(NSString *name)
{
    NSString *key = [@"items/" stringByAppendingString:name ?: @""];

    return name == nil ? nil : remembered(key) ?: remember(key, load(key));
}

NSImage *CLSystemAppIcon(NSString *name)
{
    return CLSystemAppIconIn(name, CLIconStyleNow());
}

NSImage *CLSystemAppIconIn(NSString *name, CLIconStyle style)
{
    static NSString *const dirs[] = { @"apps", @"apps-dark", @"apps-clear", @"apps-mono" };
    NSString *file = [dirs[style] stringByAppendingPathComponent:name ?: @""], *key = file;
    NSImage *img;

    if (style == CLIconTinted)
        key = [file stringByAppendingFormat:@"/%@", [CLAccent() description]];
    if ((img = remembered(key)) != nil)
        return img;
    if ((img = load(file)) != nil && style == CLIconTinted)
        img = imageOf(tinted(drawn(img, SIDE, NSMakeRect(0, 0, SIDE, SIDE), nil, NO), CLAccent()));
    return remember(key, img);
}

#pragma mark Fremde Programme

// Bilddatei eines Bündels. -[NSWorkspace iconForFile:] hängt auf PureDarwin 26.5 bei Bündeln ohne Symbol, darum selbst suchen
static NSImage *bundleImage(NSString *bundle)
{
    NSString *res = [bundle stringByAppendingPathComponent:@"Contents/Resources"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSMutableArray *names = [NSMutableArray array];
    NSString *file = info[@"CFBundleIconFile"];

    if ([file isKindOfClass:[NSString class]] && [file length] > 0) {
        [names addObject:file];
        if ([[file pathExtension] length] == 0) {
            [names addObject:[file stringByAppendingPathExtension:@"icns"]];
            [names addObject:[file stringByAppendingPathExtension:@"png"]];
        }
    }
    [names addObjectsFromArray:@[ @"AppIcon.icns", @"AppIcon.png", @"icon.png", @"icon.icns" ]];
    for (NSString *n in names) {
        NSString *path = [res stringByAppendingPathComponent:n];
        BOOL dir = NO;
        NSImage *img = [fm fileExistsAtPath:path isDirectory:&dir] && !dir ? [[[NSImage alloc] initWithContentsOfFile:path] autorelease] : nil;

        if (img != nil && [img size].width >= 1 && [img size].height >= 1)
            return img;
    }
    return nil;
}

// Programm ohne Symbol: Anfangsbuchstabe auf der Glasplatte
static NSImage *letterImage(NSString *name)
{
    NSString *c = [name length] > 0 ? [[name substringToIndex:1] uppercaseString] : @"?";
    NSBitmapImageRep *rep = bits(SIDE);
    CLIconStyle style = CLIconStyleNow();
    // klar und getönt rechnen nur mit der Helligkeit: weiß deckt am stärksten
    NSColor *color = style == CLIconStandard ? CLAccent() : style == CLIconDark ? [CLAccent() blendedColorWithFraction:.4 ofColor:[NSColor whiteColor]] : [NSColor whiteColor];
    NSDictionary *at = @{ NSFontAttributeName: CLFont(116, 700), NSForegroundColorAttributeName: color ?: CLAccent() };
    NSSize s = [c sizeWithAttributes:at];

    memset([rep bitmapData], 0, SIDE * SIDE * 4);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [c drawAtPoint:NSMakePoint((SIDE - s.width) / 2, (SIDE - s.height) / 2) withAttributes:at];
    [[NSGraphicsContext currentContext] flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    return imageOf(rep);
}

// ein Bild (nil: Anfangsbuchstabe von name) in die Form der Programmsymbole bringen, im gewählten Stil
static NSImage *framed(NSImage *img, NSString *name)
{
    CLIconStyle style = CLIconStyleNow();
    const CGFloat m = SIDE * 100 / 1024., in = SIDE - 2 * m;   // Rand der Grundform
    Shape shape = img != nil ? shapeOf(img) : FreeShape;
    NSImage *plate = nil;
    NSBitmapImageRep *rep;

    if (img == nil)
        img = letterImage(name);
    if (shape == FreeShape) {
        static NSString *const plates[] = { @"apps/plate", @"apps-dark/plate", @"apps-clear/plate", @"apps-mono/plate" };
        plate = load(plates[style]);
    }
    if (shape == BaseShape)
        rep = drawn(img, SIDE, NSMakeRect(0, 0, SIDE, SIDE), nil, NO);
    else if (shape == RoundShape || shape == SquareShape)
        rep = drawn(img, SIDE, NSMakeRect(m, m, in, in), nil, shape == SquareShape);
    else
        rep = drawn(img, SIDE, NSInsetRect(NSMakeRect(m, m, in, in), in * .15, in * .15), nil, NO);
    if (rep == nil)
        return img;
    if (style == CLIconClear)
        cleared(rep);
    else if (style == CLIconTinted)
        tinted(rep, CLAccent());
    if (plate != nil) {
        if (style == CLIconTinted)
            plate = imageOf(tinted(drawn(plate, SIDE, NSMakeRect(0, 0, SIDE, SIDE), nil, NO), CLAccent()));
        rep = drawn(imageOf(rep), SIDE, NSMakeRect(0, 0, SIDE, SIDE), plate, NO);
    }
    return imageOf(rep);
}

static NSString *styled(NSString *key)
{
    CLIconStyle style = CLIconStyleNow();

    return [NSString stringWithFormat:@"%@|%d%@", key, style, style == CLIconTinted ? [CLAccent() description] : @""];
}

NSImage *CLAppIcon(NSString *bundle)
{
    NSString *key = styled(bundle), *own;
    NSImage *img = remembered(key);

    if (img != nil)
        return img;
    own = CLSystemAppName([NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleIdentifier"]);
    if (own != nil && (img = CLSystemAppIcon(own)) != nil)
        return remember(key, img);
    return remember(key, framed(bundleImage(bundle), [[bundle lastPathComponent] stringByDeletingPathExtension]));
}

NSImage *CLFramedIcon(NSImage *image, NSString *name)
{
    NSString *key = styled([@"bild:" stringByAppendingString:name ?: @""]);

    return remembered(key) ?: remember(key, framed(image, name));
}

NSImage *CLLetterIcon(NSString *name)
{
    NSString *key = styled([@"name:" stringByAppendingString:name ?: @""]);

    return remembered(key) ?: remember(key, framed(nil, name));
}

#pragma mark Ordner und Dateien

NSImage *CLFileTypeIcon(NSString *ext)
{
    const char *type = cl_doctype([ext UTF8String]);
    NSImage *img = type != NULL ? CLNamedIcon([@"document-" stringByAppendingString:[NSString stringWithUTF8String:type]]) : nil;

    return img ?: CLNamedIcon(@"document");
}

NSImage *CLPathIcon(NSString *path)
{
    static NSDictionary *home, *fixed;
    NSString *std = [path stringByStandardizingPath], *name = nil, *base = NSHomeDirectory();
    BOOL dir = NO;

    if ([[std pathExtension] isEqualToString:@"app"])
        return CLAppIcon(std);
    if (home == nil) {
        home = [@{ @"Desktop": @"user-desktop", @"Documents": @"folder-documents", @"Downloads": @"folder-download", @"Music": @"folder-music",
                   @"Pictures": @"folder-pictures", @"Movies": @"folder-videos", @"Library": @"folder-library", @"Public": @"folder-public",
                   @"Applications": @"folder-applications", @".Trash": @"trash" } retain];
        fixed = [@{ @"/": @"volume", @"/Applications": @"folder-applications", @"/System/Applications": @"folder-applications",
                    @"/Applications/Utilities": @"folder-utilities", @"/Library": @"folder-library", @"/System/Library": @"folder-library",
                    @"/Users": @"folder-public", @"/Developer": @"folder-developer", @"/Library/Fonts": @"folder-fonts",
                    @"/System/Library/Fonts": @"folder-fonts", @"/Network": @"folder-network" } retain];
    }
    if ([std isEqualToString:base])
        name = @"user-home";
    else if ((name = fixed[std]) == nil && [[std stringByDeletingLastPathComponent] isEqualToString:base])
        name = home[[std lastPathComponent]];
    else if (name == nil && [[std stringByDeletingLastPathComponent] isEqualToString:@"/Volumes"])
        name = @"volume-external";
    if (name == nil && [[NSFileManager defaultManager] fileExistsAtPath:std isDirectory:&dir] && dir && [[std pathExtension] length] == 0)
        name = @"folder";
    return (name != nil ? CLNamedIcon(name) : nil) ?: CLFileTypeIcon([std pathExtension]);
}

#pragma mark Zeichnen

// Fassungen mit halber Seite (128, 64, 32): beim Verkleinern in einem Schritt gingen feine Linien verloren
static NSImage *level(NSImage *img, CGFloat side)
{
    static char key;
    NSMutableArray *levels;
    int n = SIDE, want = 0;

    while (n / 2 >= side && n > 32)
        n /= 2, want++;
    if (want == 0)
        return img;
    levels = objc_getAssociatedObject(img, &key);
    if (levels == nil) {
        levels = [NSMutableArray array];
        objc_setAssociatedObject(img, &key, levels, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    while ((int)[levels count] < want) {
        int half = SIDE >> ([levels count] + 1), full = half * 2;
        NSBitmapImageRep *to = bits(half);
        NSBitmapImageRep *from = [levels count] > 0 ? (NSBitmapImageRep *)[[[levels lastObject] representations] objectAtIndex:0]
                                                    : drawn(img, SIDE, NSMakeRect(0, 0, SIDE, SIDE), nil, NO);
        const unsigned char *s = [from bitmapData];
        unsigned char *d = [to bitmapData];

        if (s == NULL || d == NULL)
            return img;
        for (int y = 0; y < half; y++) {
            for (int x = 0; x < half * 4; x++) {
                const unsigned char *p = s + (size_t)y * 2 * full * 4 + (x / 4) * 8 + (x & 3);
                d[(size_t)y * half * 4 + x] = (p[0] + p[4] + p[full * 4] + p[full * 4 + 4] + 2) / 4;
            }
        }
        [levels addObject:imageOf(to)];
    }
    return levels[want - 1];
}

void CLDrawIcon(NSImage *icon, NSRect r, CGFloat alpha)
{
    CGAffineTransform m = CGContextGetCTM([[NSGraphicsContext currentContext] graphicsPort]);
    CGFloat side = MAX(NSWidth(r), NSHeight(r)) * MAX(1, sqrt(fabs(m.a * m.d - m.b * m.c)));

    if (icon == nil || NSIsEmptyRect(r))
        return;
    if (fabs([icon size].width - [icon size].height) < .5)
        icon = level(icon, side);
    [icon drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:alpha respectFlipped:YES hints:nil];
}
