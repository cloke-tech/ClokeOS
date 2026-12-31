// CLDoc.m - ClokeOS: siehe CLDoc.h
#import "CLDoc.h"

#define PROGRAM "/Library/ClokeOS/Preview/clokeos-pdf"

@interface CLDocAsk : NSObject {
@public
    NSString *line, *kind;
    void (^done)(NSArray *, NSString *);
    void (^drawn)(uint8_t *);
}
@end
@implementation CLDocAsk
- (void)dealloc
{
    [line release];
    [kind release];
    [done release];
    [drawn release];
    [super dealloc];
}
@end

@implementation CLDocTile
- (void)dealloc
{
    CGImageRelease(image);
    [super dealloc];
}
@end

static NSString *escaped(NSString *s)
{
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    return [s stringByReplacingOccurrencesOfString:@"\t" withString:@"\\t"];
}
static void drop(void *info, const void *data, size_t size) { free((void *)data); }

@implementation CLDoc
@synthesize changed;

static void *work(void *arg)
{
    [(CLDoc *)arg work];
    return NULL;
}

- (instancetype)initWithPath:(NSString *)path
{
    pthread_t t;
    pthread_attr_t a;

    if ((self = [super init]) == nil)
        return nil;
    _path = [path copy];
    _asks = [[NSMutableArray alloc] init];
    _wanted = [[NSMutableArray alloc] init];
    _clients = CFSetCreateMutable(NULL, 0, NULL);
    pthread_mutex_init(&_lock, NULL);
    pthread_cond_init(&_wake, NULL);
    [self retain];                      // gehört dem Faden, bis er endet
    pthread_attr_init(&a);
    pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&t, &a, work, self)) {
        _state = CLDocFailed;
        [self release];
    }
    pthread_attr_destroy(&a);
    return self;
}
- (void)dealloc
{
    [_path release];
    [_asks release];
    [_wanted release];
    [_sizes release];
    CFRelease(_clients);
    [changed release];
    pthread_mutex_destroy(&_lock);
    pthread_cond_destroy(&_wake);
    [super dealloc];
}

- (NSString *)path { return _path; }
- (CLDocState)state { return _state; }
- (BOOL)isPDF { return _pdf; }
- (int)pages { return (int)[_sizes count]; }
- (NSSize)sizeOfPage:(int)page { return page >= 0 && page < (int)[_sizes count] ? [_sizes[page] sizeValue] : NSZeroSize; }

- (void)close
{
    self.changed = nil;
    pthread_mutex_lock(&_lock);
    _closed = YES;
    [_asks removeAllObjects];
    [_wanted removeAllObjects];
    if (_pipe.pid)                      // hängt er an einer schweren Seite, muss niemand darauf warten
        kill(_pipe.pid, SIGTERM);
    pthread_cond_signal(&_wake);
    pthread_mutex_unlock(&_lock);
}
- (void)push:(NSString *)line kind:(NSString *)kind done:(void (^)(NSArray *, NSString *))done
{
    CLDocAsk *a = [[[CLDocAsk alloc] init] autorelease];

    a->line = [line copy];
    a->kind = [kind copy];
    a->done = [done copy];
    [self push:a];
}
- (void)push:(CLDocAsk *)a
{
    pthread_mutex_lock(&_lock);
    if (!_closed)
        [_asks addObject:a];
    pthread_cond_signal(&_wake);
    pthread_mutex_unlock(&_lock);
}
- (void)ask:(NSArray *)fields done:(void (^)(NSArray *, NSString *))done
{
    NSMutableArray *f = [NSMutableArray array];

    for (id s in fields)
        [f addObject:escaped([s description])];
    [self push:[f componentsJoinedByString:@"\t"] kind:fields[0] done:done];
}
- (void)drawPage:(int)page width:(int)w height:(int)h clear:(BOOL)clear done:(void (^)(uint8_t *px))done
{
    CLDocAsk *a = [[[CLDocAsk alloc] init] autorelease];

    a->line = [[NSString alloc] initWithFormat:@"page\t%d\t%d\t%d\t0\t0\t%d\t%d%s", page, w, h, w, h, clear ? "\tclear" : ""];
    a->kind = @"page";
    a->drawn = [done copy];
    [self push:a];
}
- (void)unlock:(NSString *)password { [self ask:@[ @"password", password ] done:nil]; }
- (void)reloadPages { [self ask:@[ @"sizes" ] done:nil]; }
- (void)want:(NSArray *)tiles for:(id<CLDocClient>)client first:(BOOL)first
{
    NSUInteger at = 0;

    if (tiles)
        CFSetAddValue(_clients, client);
    else
        CFSetRemoveValue(_clients, client);
    pthread_mutex_lock(&_lock);
    for (NSUInteger i = [_wanted count]; i-- > 0;)
        if (((CLDocTile *)_wanted[i])->client == client)
            [_wanted removeObjectAtIndex:i];
    for (CLDocTile *t in tiles) {
        t->client = client;
        if (_closed)
            break;
        if (first)
            [_wanted insertObject:t atIndex:at++];
        else
            [_wanted addObject:t];
    }
    pthread_cond_signal(&_wake);
    pthread_mutex_unlock(&_lock);
}

// ---- im Faden ----

- (NSString *)line
{
    char *l = NULL;
    size_t room = 0;
    ssize_t n = getline(&l, &room, _pipe.from);
    NSString *s = nil;

    if (n > 0) {
        if (l[n - 1] == '\n')
            l[n - 1] = 0;
        s = [NSString stringWithUTF8String:l] ?: [NSString stringWithCString:l encoding:NSISOLatin1StringEncoding];
    }
    free(l);
    return s;
}
- (BOOL)send:(NSString *)line
{
    NSData *d = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    const char *p = [d bytes];

    for (size_t left = [d length]; left;) {
        ssize_t n = write(_pipe.to, p, left);

        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return NO;
        p += n;
        left -= (size_t)n;
    }
    return YES;
}
- (void)tell:(void (^)(void))block { dispatch_async(dispatch_get_main_queue(), block); }

- (BOOL)readPages               // der Anfang und die Antwort auf "sizes" und "password"
{
    NSMutableArray *sizes = [NSMutableArray array];
    BOOL pdf = NO;
    CLDocState state = CLDocFailed;
    NSString *l;

    while ((l = [self line]) != nil) {
        NSArray *f = [l componentsSeparatedByString:@" "];

        if ([l isEqualToString:@"kind pdf"])
            pdf = YES;
        else if ([f count] == 3 && [f[0] isEqualToString:@"size"])
            [sizes addObject:[NSValue valueWithSize:NSMakeSize([f[1] doubleValue], [f[2] doubleValue])]];
        else if ([l isEqualToString:@"ready"] || [l isEqualToString:@"locked"] || [l isEqualToString:@"failed"]) {
            state = [l isEqualToString:@"ready"] && [sizes count] ? CLDocReady : [l isEqualToString:@"locked"] ? CLDocLocked : CLDocFailed;
            break;
        }
    }
    [self tell:^{
        [_sizes release];
        _sizes = [sizes copy];
        _pdf = pdf;
        _state = state;
        if (self.changed)
            self.changed();
    }];
    return l != nil;
}
- (BOOL)pixels:(uint8_t **)px width:(int *)w height:(int *)h    // NO: der Prozess ist weg; ohne Bild: "none" oder "error"
{
    NSString *l = [self line];

    *px = NULL;
    if (l && sscanf([l UTF8String], "image %d %d", w, h) == 2 && *w > 0 && *h > 0 && *w <= 65536 && *h <= 65536) {
        size_t n = (size_t)*w * (size_t)*h * 4;

        *px = malloc(n);
        if (*px == NULL || fread(*px, 1, n, _pipe.from) != n) {
            free(*px);
            *px = NULL;
            return NO;
        }
    }
    return l != nil;
}
- (BOOL)draw:(CLDocTile *)t
{
    int w = 0, h = 0;
    uint8_t *px;

    if (![self send:[NSString stringWithFormat:@"page\t%d\t%d\t%d\t%d\t%d\t%d\t%d", t->page, t->w, t->h, t->x, t->y, t->tw, t->th]] || ![self pixels:&px width:&w height:&h])
        return NO;
    if (px) {
        size_t n = (size_t)w * (size_t)h * 4;
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef data = CGDataProviderCreateWithData(NULL, px, n, drop);
        t->image = CGImageCreate(w, h, 8, 32, (size_t)w * 4, rgb, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, data, NULL, false, kCGRenderingIntentDefault);
        CGDataProviderRelease(data);
        CGColorSpaceRelease(rgb);
    }
    [self tell:^{                       // hat er sich inzwischen abgemeldet, gibt es ihn vielleicht nicht mehr
        if (CFSetContainsValue(_clients, t->client))
            [t->client tileDrawn:t];
    }];
    return YES;
}
- (BOOL)answer:(CLDocAsk *)a
{
    static NSSet *counted;
    NSMutableArray *lines = [NSMutableArray array];
    NSString *l;

    if (counted == nil)
        counted = [[NSSet alloc] initWithObjects:@"quads", @"hits", @"links", @"outline", @"objects", @"info", nil];
    if (![self send:a->line])
        return NO;
    if (a->drawn) {
        int w, h;
        uint8_t *px;
        BOOL ok = [self pixels:&px width:&w height:&h];

        [self tell:^{ a->drawn(px); }];
        return ok;
    }
    if ([a->kind isEqualToString:@"sizes"] || [a->kind isEqualToString:@"password"])
        return [self readPages];
    if ((l = [self line]) == nil)
        return NO;
    NSArray *f = [l componentsSeparatedByString:@" "];
    if ([f count] == 2 && [counted containsObject:f[0]]) {
        int n = [f[1] intValue];

        for (int i = 0; i < n; i++) {
            NSString *one = [self line];

            if (one == nil)
                return NO;
            [lines addObject:one];
        }
        if ([f[0] isEqualToString:@"quads"] && (l = [self line]) == nil)
            return NO;
    }
    if (a->done)
        [self tell:^{ a->done(lines, l); }];
    return YES;
}
- (void)work
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    const char *program = getenv("CLOKE_PDF_PROGRAM") ?: PROGRAM;
    const char *argv[] = { program, "session", [_path fileSystemRepresentation], NULL };
    BOOL alive = cl_pipe_open(&_pipe, argv) && [self readPages];

    [pool release];
    while (alive) {
        CLDocAsk *a = nil;
        CLDocTile *t = nil;

        pool = [[NSAutoreleasePool alloc] init];
        pthread_mutex_lock(&_lock);
        while (!_closed && ![_asks count] && ![_wanted count])
            pthread_cond_wait(&_wake, &_lock);
        if (_closed)
            alive = NO;
        else if ([_asks count]) {
            a = [[_asks[0] retain] autorelease];
            [_asks removeObjectAtIndex:0];
        } else {
            t = [[_wanted[0] retain] autorelease];
            [_wanted removeObjectAtIndex:0];
        }
        pthread_mutex_unlock(&_lock);
        if (alive && !(a ? [self answer:a] : [self draw:t])) {
            alive = NO;
            if (a && a->done)
                [self tell:^{ a->done(nil, nil); }];
        }
        [pool release];
    }
    pthread_mutex_lock(&_lock);         // close darf keinen fremden Prozess treffen
    cl_pipe p = _pipe;
    _pipe.pid = 0;
    BOOL closed = _closed;
    pthread_mutex_unlock(&_lock);
    cl_pipe_close(&p);
    if (!closed)
        [self tell:^{
            _state = CLDocFailed;
            if (self.changed)
                self.changed();
        }];
    [self performSelectorOnMainThread:@selector(release) withObject:nil waitUntilDone:NO];
}
@end
