// PVPicture.m - ClokeOS: siehe PVPicture.h
#import "PVPicture.h"
#import "CLPictureView.h"
#include "clpipe.h"

#define ROOM (512ll << 20)      // so viel Speicher darf der Verlauf belegen, mindestens ein Schritt geht immer
#define PROGRAM "/Library/ClokeOS/Preview/clokeos-pdf"

@interface PVState : NSObject {
@public
    CGImageRef image;           // ihm gehören die Bildpunkte
    pv_image p;
    int number, lay;            // lay: EXIF-Lage, mit der die Bilddaten der Datei so aussehen; 0: die Punkte sind andere
}
@end
@implementation PVState
- (void)dealloc
{
    CGImageRelease(image);
    [super dealloc];
}
+ (PVState *)with:(pv_image)p lay:(int)lay number:(int)n
{
    PVState *s = [[[PVState alloc] init] autorelease];

    s->p = p;
    s->image = CLImageFromReady(p.px, p.w, p.h);
    s->lay = lay;
    s->number = n;
    return s;
}
@end

// EXIF-Lage als "erst spiegeln (f), dann t Vierteldrehungen nach rechts"
static const signed char turns[9] = { 0, 0, 0, 2, 2, 3, 1, 1, 3 }, flips[9] = { 0, 0, 1, 0, 1, 1, 0, 1, 0 };
static int layOf(int t, int f)
{
    for (int i = 1; i < 9; i++)
        if (turns[i] == ((t % 4) + 4) % 4 && flips[i] == f)
            return i;
    return 1;
}
static int turned(int lay, int q) { return lay ? layOf(turns[lay] + q, flips[lay]) : 0; }
static int flipped(int lay, BOOL down) { return lay ? layOf((down ? 2 : 0) - turns[lay], !flips[lay]) : 0; }

static BOOL writeAll(int to, const void *data, size_t n)
{
    for (const char *p = data; n;) {
        ssize_t k = write(to, p, MIN(n, 1 << 20));

        if (k < 0 && errno == EINTR)
            continue;
        if (k <= 0)
            return NO;
        p += k;
        n -= (size_t)k;
    }
    return YES;
}
NSString *PVWritePixels(pv_image p, NSString *type, int quality, int dpi, NSString *path, const cl_exif *exif)
{
    char q[16], w[16], h[16], d[16], e[24];
    const char *program = getenv("CLOKE_PDF_PROGRAM") ?: PROGRAM;
    const char *argv[] = { program, "write", [type UTF8String], q, w, h, d, [path fileSystemRepresentation], e, NULL };
    size_t extra = exif && [type isEqualToString:@"jpeg"] ? exif->size : 0;
    cl_pipe c = { 0 };
    int st = 0;

    snprintf(q, sizeof q, "%d", quality);
    snprintf(w, sizeof w, "%d", p.w);
    snprintf(h, sizeof h, "%d", p.h);
    snprintf(d, sizeof d, "%d", dpi);
    snprintf(e, sizeof e, "%zu", extra);
    if (!cl_pipe_open(&c, argv))
        return NSLocalizedString(@"The file could not be written.", @"");
    writeAll(c.to, p.px, (size_t)p.w * (size_t)p.h * 4) && extra && writeAll(c.to, exif->data, extra);
    close(c.to);
    while (fgetc(c.from) != EOF)
        ;
    fclose(c.from);
    while (waitpid(c.pid, &st, 0) < 0 && errno == EINTR)
        ;
    return WIFEXITED(st) && WEXITSTATUS(st) == 0 ? nil : NSLocalizedString(@"The file could not be written.", @"");
}

@implementation PVPicture
@synthesize changed;

- (instancetype)initWithPath:(NSString *)path
{
    if ((self = [super init])) {
        _path = [path copy];
        _undo = [[NSMutableArray alloc] init];
        _redo = [[NSMutableArray alloc] init];
        _waiting = [[NSMutableArray alloc] init];
    }
    return self;
}
- (instancetype)initWithPixels:(pv_image)p
{
    if ((self = [self initWithPath:nil])) {
        _now = [[PVState with:p lay:0 number:0] retain];
        _saved = -1;
    }
    return self;
}
- (void)dealloc
{
    [_path release];
    [_now release];
    [_undo release];
    [_redo release];
    [_waiting release];
    [changed release];
    [super dealloc];
}
- (NSString *)path { return _path; }
- (BOOL)loaded { return _now != nil; }
- (CGImageRef)image { return _now ? _now->image : NULL; }
- (pv_image)pixels { return _now ? _now->p : (pv_image){ 0 }; }
- (void)load:(void (^)(BOOL ok))done
{
    if (_now || _path == nil) {
        done(_now != nil);
        return;
    }
    [_waiting addObject:[[done copy] autorelease]];
    if (_loading)
        return;
    _loading = YES;
    NSString *path = _path;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSString *e = [[path pathExtension] lowercaseString];
        BOOL vector = [e isEqualToString:@"svg"] || [e isEqualToString:@"svgz"];
        cl_exif x = { 0 };
        pv_image p = { 0 };
        int lay = 0;

        p.px = CLReadPicture(path, vector ? 2048 : 32768, &p.w, &p.h);
        if (p.px)
            CLPremultiply(p.px, p.w, p.h);
        if ([e isEqualToString:@"jpg"] || [e isEqualToString:@"jpeg"]) {
            lay = 1;
            if (cl_exif_read([path fileSystemRepresentation], &x))
                lay = cl_exif_orientation(&x);
            free(x.data);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray *all = [[_waiting copy] autorelease];

            [_waiting removeAllObjects];
            _loading = NO;
            _lay = lay;
            if (p.px)
                _now = [[PVState with:p lay:lay number:0] retain];
            for (void (^d)(BOOL) in all)
                d(p.px != NULL);
        });
        [pool release];
    });
}
- (BOOL)take:(pv_image)p lay:(int)lay
{
    long long used = 0;

    if (p.px == NULL) {
        NSBeep();
        return NO;
    }
    [_redo removeAllObjects];
    [_undo addObject:_now];
    [_now release];
    _now = [[PVState with:p lay:lay number:++_count] retain];
    for (NSUInteger i = [_undo count]; i-- > 0;) {
        PVState *s = _undo[i];

        used += (long long)s->p.w * s->p.h * 4;
        if (used > ROOM && i + 1 < [_undo count]) {
            [_undo removeObjectsInRange:NSMakeRange(0, i + 1)];
            break;
        }
    }
    if (changed)
        changed();
    return YES;
}
- (void)turn:(int)q { [self take:pv_turn(_now->p, q) lay:turned(_now->lay, q)]; }
- (void)flip:(BOOL)down { [self take:pv_flip(_now->p, down) lay:flipped(_now->lay, down)]; }
- (void)cut:(NSRect)r
{
    pv_image p = _now->p;
    int x = (int)lrint(NSMinX(r) * p.w), y = (int)lrint(NSMinY(r) * p.h);

    [self take:pv_cut(p, x, y, MAX(1, (int)lrint(NSMaxX(r) * p.w) - x), MAX(1, (int)lrint(NSMaxY(r) * p.h) - y)) lay:0];
}
- (BOOL)scaleTo:(NSSize)s { return [self take:pv_scale(_now->p, (int)s.width, (int)s.height) lay:0]; }
- (void)adjust:(const pv_look *)look { [self take:pv_adjust(_now->p, look) lay:0]; }
- (void)paint:(uint8_t *)px
{
    pv_image p = { px, _now->p.w, _now->p.h };
    const uint8_t *old = _now->p.px;
    BOOL other = NO;

    // durchscheinende Punkte kommen gerundet zurück: wo nichts gemalt wurde, gilt der alte Wert
    for (size_t i = 0, n = (size_t)p.w * (size_t)p.h * 4; i < n; i += 4) {
        BOOL far = NO;

        for (int k = 0; k < 4; k++)
            far |= abs(px[i + k] - old[i + k]) > 2;
        if (far)
            other = YES;
        else
            memcpy(px + i, old + i, 4);
    }
    if (other)
        [self take:p lay:0];
    else
        free(px);
}
- (BOOL)canUndo { return [_undo count] > 0; }
- (BOOL)canRedo { return [_redo count] > 0; }
- (void)step:(NSMutableArray *)from other:(NSMutableArray *)to
{
    if (![from count])
        return;
    [to addObject:_now];
    [_now release];
    _now = [[from lastObject] retain];
    [from removeLastObject];
    if (changed)
        changed();
}
- (void)undo { [self step:_undo other:_redo]; }
- (void)redo { [self step:_redo other:_undo]; }
- (BOOL)dirty { return _now && _now->number != _saved; }

static NSDictionary *writable(void) { return @{ @"png": @"png", @"jpg": @"jpeg", @"jpeg": @"jpeg", @"tif": @"tiff", @"tiff": @"tiff", @"bmp": @"bmp", @"jp2": @"jp2", @"pdf": @"pdf" }; }
+ (NSString *)typeOf:(NSString *)path { return writable()[[[path pathExtension] lowercaseString]]; }
+ (NSArray *)endings { return [writable() allKeys]; }
- (void)saveTo:(NSString *)path type:(NSString *)type quality:(int)quality exact:(BOOL)exact own:(BOOL)own done:(void (^)(NSString *))done
{
    PVState *now = [[_now retain] autorelease];
    NSString *from = _path;
    BOOL jpeg = [type isEqualToString:@"jpeg"];

    [self retain];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSString *part = [path stringByAppendingFormat:@".%d.part", getpid()], *error = nil;
        cl_exif x = { 0 };
        BOOL kept = NO;

        if (exact && jpeg && now->lay && from)          // nur gedreht: die Bilddaten bleiben, wie sie sind
            kept = cl_exif_turned([from fileSystemRepresentation], [part fileSystemRepresentation], now->lay) && !rename([part fileSystemRepresentation], [path fileSystemRepresentation]);
        if (!kept) {
            if (jpeg && from && cl_exif_read([from fileSystemRepresentation], &x)) {
                if (x.size > 60000)     // passt nicht in einen Abschnitt der Datei
                    x.size = 0;
                else
                    cl_exif_refit(&x, now->p.w, now->p.h);
            }
            error = [PVWritePixels(now->p, type, quality, 72, path, &x) retain];
            free(x.data);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error == nil && own) {
                if (!kept) {            // in der Datei stehen jetzt andere Bilddaten
                    for (NSArray *a in @[ _undo, _redo ])
                        for (PVState *s in a)
                            s->lay = 0;
                    now->lay = jpeg ? 1 : 0;
                }
                _saved = now->number;
                NSString *old = _path;
                _path = [path copy];
                [old release];
            }
            done(error);
            [error release];
            [self release];
        });
        [pool release];
    });
}
@end
