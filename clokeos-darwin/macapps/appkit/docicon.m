/* Symbole für Dateien: -[NSWorkspace iconForFile:/iconForFileType:/iconForFiles:] (Cocotron: nicht umgesetzt) und das kleine Dokumentsymbol
 * vor dem Fenstertitel (NSWindow representedURL). Wie bei macOS bekommt ein Dokument, das ein Programm in CFBundleDocumentTypes erklärt,
 * dessen Symbol: die .icns aus CFBundleTypeIconFile oder, wenn es die nicht gibt ("system generated"), eine Seite mit dem Emblem aus
 * UTTypeIcons (sonst dem Programmsymbol) und dem Typ-Text darunter. Gefragt werden das laufende Programm und /Applications. */
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#import <objc/message.h>

static NSImage *app_icon(NSBundle *b) {
    NSString *f = [b objectForInfoDictionaryKey: @"CFBundleIconFile"];
    for (NSString *n in [NSArray arrayWithObjects: f ? f : @"AppIcon", @"AppIcon.png", @"icon.png", nil]) {
        NSString *p = [b pathForResource: [n stringByDeletingPathExtension] ofType: [[n pathExtension] length] ? [n pathExtension] : @"icns"];
        NSImage *i = p ? [[[NSImage alloc] initWithContentsOfFile: p] autorelease] : nil;
        if (i != nil && [i size].width >= 1) return i;
    }
    return nil;
}

static BOOL has(id list, NSString *ext) {
    if ([list isKindOfClass: [NSString class]]) return [list caseInsensitiveCompare: ext] == NSOrderedSame;
    if (![list isKindOfClass: [NSArray class]]) return NO;
    for (id e in list) if ([e isKindOfClass: [NSString class]] && [e caseInsensitiveCompare: ext] == NSOrderedSame) return YES;
    return NO;
}

/* Erklärung des Typs mit dieser Endung in einem Programm; *icns: fertige Datei, *icons: UTTypeIcons */
static BOOL declared(NSBundle *b, NSString *ext, NSString **icns, NSDictionary **icons) {
    NSDictionary *info = [b infoDictionary], *doc = nil;
    NSArray *types = [info objectForKey: @"CFBundleDocumentTypes"];
    if (![types isKindOfClass: [NSArray class]]) return NO;
    for (NSDictionary *t in types)
        if ([t isKindOfClass: [NSDictionary class]] && has([t objectForKey: @"CFBundleTypeExtensions"], ext)) { doc = t; break; }
    if (doc == nil) return NO;
    NSString *f = [doc objectForKey: @"CFBundleTypeIconFile"];
    /* "system generated" mit UTTypeIcons: macOS zeichnet die Seite selbst, die .icns gilt nur für alte Systeme */
    BOOL generated = [[doc objectForKey: @"CFBundleTypeIconSystemGenerated"] boolValue];
    if ([f length]) *icns = [b pathForResource: [f stringByDeletingPathExtension] ofType: [[f pathExtension] length] ? [f pathExtension] : @"icns"];
    for (NSString *k in [NSArray arrayWithObjects: @"UTExportedTypeDeclarations", @"UTImportedTypeDeclarations", nil])
        for (NSDictionary *t in [info objectForKey: k]) {
            if (![t isKindOfClass: [NSDictionary class]]) continue;
            if (!has([[t objectForKey: @"UTTypeTagSpecification"] objectForKey: @"public.filename-extension"], ext)) continue;
            if ([t objectForKey: @"UTTypeIcons"]) { *icons = [t objectForKey: @"UTTypeIcons"]; if (generated) *icns = nil; return YES; }
        }
    return YES;
}

static NSBundle *app_for_extension(NSString *ext, NSString **icns, NSDictionary **icons) {
    if (declared([NSBundle mainBundle], ext, icns, icons)) return [NSBundle mainBundle];
    static NSMutableArray *apps;
    if (apps == nil) {
        apps = [[NSMutableArray alloc] init];
        for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath: @"/Applications" error: NULL])
            if ([[n pathExtension] isEqual: @"app"]) {
                NSBundle *b = [NSBundle bundleWithPath: [@"/Applications" stringByAppendingPathComponent: n]];
                if (b) [apps addObject: b];
            }
    }
    for (NSBundle *b in apps) if (declared(b, ext, icns, icons)) return b;
    return nil;
}

enum { PX = 128 };

/* Seite mit umgeknickter Ecke, 128 Punkte: Emblem in der Mitte, Text unten */
static NSBitmapImageRep *page(NSImage *badge, NSString *text) {
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: PX pixelsHigh: PX bitsPerSample: 8
        samplesPerPixel: 4 hasAlpha: YES isPlanar: NO colorSpaceName: NSDeviceRGBColorSpace bytesPerRow: PX * 4 bitsPerPixel: 32] autorelease];
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep: r];
    if (g == nil) return nil;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext: g];
    const CGFloat l = 17, b = 6, w = 94, h = 116, k = 28, q = 7;   /* Rahmen, Knick, Rundung */
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint: NSMakePoint(l + q, b)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(l + w, b) toPoint: NSMakePoint(l + w, b + q) radius: q];
    [p lineToPoint: NSMakePoint(l + w, b + h - k)];
    [p lineToPoint: NSMakePoint(l + w - k, b + h)];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(l, b + h) toPoint: NSMakePoint(l, b + h - q) radius: q];
    [p appendBezierPathWithArcFromPoint: NSMakePoint(l, b) toPoint: NSMakePoint(l + q, b) radius: q];
    [p closePath];
    [[NSColor colorWithCalibratedWhite: 0.98 alpha: 1] setFill];
    [p fill];
    [[NSColor colorWithCalibratedWhite: 0.72 alpha: 1] setStroke];
    [p setLineWidth: 1];
    [p stroke];
    NSBezierPath *f = [NSBezierPath bezierPath];
    [f moveToPoint: NSMakePoint(l + w - k, b + h)];
    [f lineToPoint: NSMakePoint(l + w - k, b + h - k + 4)];
    [f appendBezierPathWithArcFromPoint: NSMakePoint(l + w - k, b + h - k) toPoint: NSMakePoint(l + w - k + 4, b + h - k) radius: 4];
    [f lineToPoint: NSMakePoint(l + w, b + h - k)];
    [f closePath];
    [[NSColor colorWithCalibratedWhite: 0.86 alpha: 1] setFill];
    [f fill];
    if (badge != nil) {
        [g setImageInterpolation: NSImageInterpolationHigh];
        [badge drawInRect: NSMakeRect(l + w / 2 - 29, b + ([text length] ? 26 : 22), 58, 58) fromRect: NSZeroRect operation: NSCompositeSourceOver fraction: 1];
    }
    if ([text length]) {
        NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys: [NSFont boldSystemFontOfSize: 14], NSFontAttributeName,
            [NSColor colorWithCalibratedWhite: 0.45 alpha: 1], NSForegroundColorAttributeName, nil];
        NSSize s = [text sizeWithAttributes: a];
        [text drawAtPoint: NSMakePoint(l + floor((w - s.width) / 2), b + 7) withAttributes: a];
    }
    [g flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    return r;
}

/* auf ein Viertel, Achtel … verkleinern (Flächenmittel; vormultiplizierte Werte) */
static NSBitmapImageRep *shrink(NSBitmapImageRep *src, int n) {
    NSBitmapImageRep *r = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes: NULL pixelsWide: n pixelsHigh: n bitsPerSample: 8
        samplesPerPixel: 4 hasAlpha: YES isPlanar: NO colorSpaceName: NSDeviceRGBColorSpace bytesPerRow: n * 4 bitsPerPixel: 32] autorelease];
    const unsigned char *s = [src bitmapData];
    unsigned char *d = [r bitmapData];
    NSInteger sb = [src bytesPerRow], f = PX / n;
    for (int y = 0; y < n; y++)
        for (int x = 0; x < n; x++)
            for (int c = 0; c < 4; c++) {
                unsigned v = 0;
                for (int j = 0; j < f; j++) for (int i = 0; i < f; i++) v += s[(y * f + j) * sb + (x * f + i) * 4 + c];
                d[(y * n + x) * 4 + c] = (unsigned char) ((v + f * f / 2) / (f * f));
            }
    return r;
}

/* Symbol eines Dokuments mit dieser Endung oder nil, wenn kein Programm sie erklärt (auch FundusKit fragt hier) */
NSImage *ClkDocumentIcon(NSString *ext) {
    static NSMutableDictionary *cache;
    ext = [ext lowercaseString];
    if (![ext length]) return nil;
    if (cache == nil) cache = [[NSMutableDictionary alloc] init];
    id c = [cache objectForKey: ext];
    if (c) return c == [NSNull null] ? nil : c;
    NSString *icns = nil;
    NSDictionary *icons = nil;
    NSBundle *b = app_for_extension(ext, &icns, &icons);
    NSImage *img = nil;
    if (icns) img = [[[NSImage alloc] initWithContentsOfFile: icns] autorelease];
    if (b != nil && [img size].width < 1) {
        NSString *name = [icons objectForKey: @"UTTypeIconBadgeName"];
        NSImage *badge = nil;
        if ([name length] && ![name isEqual: @"AppIcon"] && [b respondsToSelector: @selector(imageForResource:)])
            badge = [(id) b imageForResource: name];
        if (badge == nil) badge = app_icon(b);
        NSBitmapImageRep *r = page(badge, [icons objectForKey: @"UTTypeIconText"]), *plain = page(badge, nil);
        if (r != nil && plain != nil) {
            img = [[[NSImage alloc] initWithSize: NSMakeSize(32, 32)] autorelease];
            [img addRepresentation: r];
            [img addRepresentation: shrink(plain, 64)];
            [img addRepresentation: shrink(plain, 32)];
            [img addRepresentation: shrink(plain, 16)];
        }
    }
    [cache setObject: img ? (id) img : (id) [NSNull null] forKey: ext];
    return img;
}

/* Fundus' Symbole für alles andere (Ordner, Bilder, Programme …) */
static NSImage *fundus_icon(NSString *path) {
    static Class fk;
    static BOOL tried;
    if (!tried) {
        tried = YES;
        if (dlopen("/Library/ClokeOS/MacFrameworks/FundusKit.framework/Versions/A/FundusKit", RTLD_NOW | RTLD_GLOBAL)) fk = objc_getClass("FKPanel");
        if (![(id) fk respondsToSelector: sel_registerName("fk_iconForPath:")]) fk = Nil;
    }
    return fk ? ((id (*)(id, SEL, id)) objc_msgSend)((id) fk, sel_registerName("fk_iconForPath:"), path) : nil;
}

NSImage *ClkIconForFile(NSString *path) {
    if (![path length]) return nil;
    NSString *ext = [path pathExtension];
    NSImage *i = [ext isEqual: @"app"] ? nil : ClkDocumentIcon(ext);
    if (i == nil) i = fundus_icon(path);
    i = [[i copy] autorelease];
    [i setSize: NSMakeSize(32, 32)];
    return i;
}

@implementation NSWorkspace (ClkIcons)
- (NSImage *) _clkIconForFile: (NSString *) path { return ClkIconForFile(path); }
- (NSImage *) _clkIconForFiles: (NSArray *) paths { return ClkIconForFile([paths count] ? [paths objectAtIndex: 0] : nil); }
- (NSImage *) _clkIconForFileType: (NSString *) type {
    if ([type hasPrefix: @"."]) type = [type substringFromIndex: 1];
    return ClkIconForFile([@"/x" stringByAppendingPathExtension: type]);
}
+ (void) load {
    Class mw = objc_getClass("MacWorkspace");
    const char *s[][2] = {{"iconForFile:", "_clkIconForFile:"}, {"iconForFiles:", "_clkIconForFiles:"}, {"iconForFileType:", "_clkIconForFileType:"}};
    for (int i = 0; i < 3; i++) {
        IMP m = class_getMethodImplementation(self, sel_registerName(s[i][1]));
        class_replaceMethod(self, sel_registerName(s[i][0]), m, "@@:@");
        if (mw) class_replaceMethod(mw, sel_registerName(s[i][0]), m, "@@:@");
    }
}
@end
